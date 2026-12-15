import AIClient
import Foundation
import ImageKit
import PTPKit
import Reports
import ToolKit

/// The Hot Pixel Report: takes or reads a dark frame, measures it with the
/// same engine as PentaxUtility, saves the check into the shared history,
/// works out the verdict from the thresholds, and asks the AI server for a
/// plain-English summary of the numbers.
@MainActor
final class HotPixelReportModel: ObservableObject {
    enum Phase: Equatable {
        case idle
        case waitingForCamera
        case measuring(String)
    }

    enum SummaryState: Equatable {
        case none
        case writing(model: String)
        case written(SavedSummary)
        case unavailable(String)
    }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var latest: HotPixelRecord?
    @Published private(set) var comparison: HotPixelComparison?
    @Published private(set) var input: HotPixelReportInput?
    @Published private(set) var summary: SummaryState = .none
    @Published private(set) var history: [HotPixelRecord] = []
    @Published private(set) var message: String?
    @Published private(set) var litWarning = false
    @Published var sensitivity: HotPixelFinder.Sensitivity {
        didSet { UserDefaults.standard.set(sensitivity.rawValue, forKey: "hotPixelSensitivity") }
    }

    weak var link: CameraLink?
    private let settings: AISettingsStore
    private let summaries = SummaryStore(kind: "hot-pixels", promptVersion: HotPixelPrompt.version)
    private var rawWait: Task<Void, Never>?
    private var work: Task<Void, Never>?
    private var writing: Task<Void, Never>?

    /// The same history PentaxUtility keeps, so both apps see every check.
    static let store = HotPixelHistoryStore.pentaxUtility

    init(settings: AISettingsStore) {
        self.settings = settings
        let stored = UserDefaults.standard.object(forKey: "hotPixelSensitivity") as? Int
        sensitivity = stored.flatMap { HotPixelFinder.Sensitivity(rawValue: $0) } ?? .medium
        reloadHistory()
    }

    // MARK: Taking a dark frame

    func takeDarkFrame() {
        guard let link else { return }
        message = nil
        litWarning = false
        if link.takeSideShot(.darkFrame, autofocus: false) {
            phase = .waitingForCamera
        }
    }

    func cancelWaiting() {
        rawWait?.cancel()
        if phase == .waitingForCamera { phase = .idle }
    }

    /// A dark frame from the camera. With RAW+JPEG the RAW file is measured,
    /// since the camera's JPEG processing can hide or add bright pixels.
    func arrived(_ url: URL) {
        rawWait?.cancel()
        if ImageFormats.isRaw(url) {
            measure(url)
            return
        }
        rawWait = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            guard !Task.isCancelled else { return }
            self?.measure(url)
        }
    }

    // MARK: Measuring

    /// Measures a dark frame from the camera, or one you drop or choose.
    func measure(_ url: URL) {
        work?.cancel()
        writing?.cancel()
        message = nil
        litWarning = false
        phase = .measuring(url.lastPathComponent)
        let sensitivity = self.sensitivity
        work = Task { @MainActor [weak self] in
            let outcome = await Task.detached(priority: .userInitiated) { () -> HotPixelCheck.Outcome in
                HotPixelCheck.measure(url, sensitivity: sensitivity)
            }.value
            guard let self, !Task.isCancelled else { return }
            self.finish(outcome, url: url)
        }
    }

    private func finish(_ outcome: HotPixelCheck.Outcome, url: URL) {
        phase = .idle
        guard let scan = outcome.scan else {
            message = outcome.error ?? "Couldn't measure \(url.lastPathComponent)."
            return
        }
        let record = HotPixelCheck.record(scan: scan, facts: outcome.facts, photoName: url.lastPathComponent,
                                          sensitivity: sensitivity)
        if scan.looksLit {
            // A lit photo would fill the history with false spots.
            latest = record
            comparison = nil
            input = nil
            summary = .none
            litWarning = true
            link?.record("Hot pixel report: \(url.lastPathComponent) looks lit, not saved")
            return
        }
        do {
            try Self.store.save(record)
        } catch {
            message = "The check couldn't be saved to the history: \(error.localizedDescription)"
        }
        reloadHistory()
        link?.record("Hot pixel report: \(record.summaryLine)")
        show(record, writeSummary: true)
    }

    // MARK: Showing a check

    /// Shows a check, compared with the one before it of the same body.
    /// A saved summary is shown if there is one; otherwise one is written
    /// when `writeSummary` is set.
    func show(_ record: HotPixelRecord, writeSummary: Bool = false) {
        writing?.cancel()
        latest = record
        litWarning = false
        let directory = BodySalt.loadBodies()
        // Earlier checks of the same body. Frames too short to show hot
        // pixels aren't used for comparisons.
        let older = history.filter {
            $0.date < record.date && $0.fileStem != record.fileStem
                && HotPixelCheck.sameBody(record, $0, directory: directory)
                && settings.thresholds.longEnough($0.exposure)
        }
        let previous = older.first
        let canJudge = settings.thresholds.longEnough(record.exposure)
        comparison = canJudge ? previous.map { before in
            // Compared from the higher counting level, as in the report.
            let level = HotPixelReportInput.comparedLevel(record.threshold, before.threshold)
            var now = record, then = before
            now.pixels = now.pixels.filter { $0.level >= level }
            then.pixels = then.pixels.filter { $0.level >= level }
            return HotPixelCheck.compare(now, with: then)
        } : nil
        let built = HotPixelReportInput.make(
            camera: directory.name(model: record.model, bodyID: record.bodyID),
            date: record.date, exposure: record.exposure, iso: record.iso, temperature: record.temperature,
            shutterCount: record.shutterCount, width: record.width, height: record.height,
            sensitivity: record.sensitivity, threshold: record.threshold, pixels: record.pixels,
            truncated: record.truncated,
            previous: (canJudge ? previous : nil).map {
                (date: $0.date, exposure: $0.exposure, iso: $0.iso, temperature: $0.temperature, threshold: $0.threshold,
                 pixels: $0.pixels)
            },
            earlier: (canJudge ? Array(older.dropFirst().prefix(3)) : []).map {
                (date: $0.date, exposure: $0.exposure, pixels: $0.pixels, temperature: $0.temperature)
            },
            thresholds: settings.thresholds)
        input = built

        let model = settings.active?.quickModel ?? ""
        if let saved = summaries.load(stem: record.fileStem, model: model) ?? summaries.newest(stem: record.fileStem),
           saved.verdict == built.verdict.rawValue {
            summary = .written(saved.saved)
        } else if writeSummary {
            writeAgain()
        } else {
            summary = .none
        }
    }

    /// Asks the AI server for the summary of the check on screen.
    func writeAgain() {
        guard let record = latest, let input else { return }
        writing?.cancel()
        let made = settings.makeClient()
        guard case .success(let (client, profile)) = made else {
            if case .failure(let error) = made { summary = .unavailable(error.description) }
            return
        }
        let model = profile.quickModel
        summary = .writing(model: model)
        let messages = HotPixelPrompt.messages(for: input, schemaInWords: false)
        let fallback = HotPixelPrompt.messages(for: input, schemaInWords: true)
        let store = summaries
        writing = Task { @MainActor [weak self] in
            let outcome = await ReportWriter.write(messages: messages, fallbackMessages: fallback, model: model,
                                                   kind: "hot-pixels", client: client, timeout: AIClient.quickTimeout)
            guard let self, !Task.isCancelled, self.latest?.fileStem == record.fileStem else { return }
            switch outcome {
            case .written(let saved):
                store.save(saved, stem: record.fileStem, verdict: input.verdict.rawValue)
                self.summary = .written(saved)
            case .unavailable(let why):
                self.summary = .unavailable(why)
                self.link?.record("Hot pixel report: no AI summary (\(why))")
            }
        }
    }

    /// The thresholds changed: the verdict on screen may have too.
    func thresholdsChanged() {
        if let latest { show(latest) }
    }

    func reloadHistory() {
        history = Self.store.load()
    }

    /// The name to show for a check's camera: its nickname from
    /// PentaxUtility if it has one, otherwise the model.
    func cameraName(_ record: HotPixelRecord) -> String {
        BodySalt.loadBodies().name(model: record.model, bodyID: record.bodyID)
    }

    var historyFolder: URL { Self.store.folder }
}

/// AI summaries this app wrote, kept apart from the shared check history
/// so PentaxUtility's files stay as they are. One file per check and model.
struct SummaryStore: Sendable {
    struct Entry: Codable, Sendable {
        var saved: SavedSummary
        /// The verdict the summary explained; a summary for a verdict that
        /// has since changed (new thresholds) isn't shown.
        var verdict: String
        /// The prompt version it was written with; one written for an older
        /// prompt isn't shown. Missing in summaries from before version 2.
        var promptVersion: Int?
    }

    let folder: URL
    let promptVersion: Int

    init(kind: String, promptVersion: Int) {
        self.promptVersion = promptVersion
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        folder = base.appendingPathComponent("PentaxAI/Summaries/\(kind)", isDirectory: true)
    }

    private func url(stem: String, model: String) -> URL {
        let safeModel = model.map { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "." ? $0 : "_" }
        return folder.appendingPathComponent("\(stem)--\(String(safeModel)).json")
    }

    func save(_ saved: SavedSummary, stem: String, verdict: String) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(Entry(saved: saved, verdict: verdict, promptVersion: promptVersion)) {
            try? data.write(to: url(stem: stem, model: saved.model), options: .atomic)
        }
    }

    func load(stem: String, model: String) -> Entry? {
        guard !model.isEmpty else { return nil }
        return read(url(stem: stem, model: model))
    }

    /// The newest summary of a check by any model.
    func newest(stem: String) -> Entry? {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.lastPathComponent.hasPrefix(stem + "--") }
            .compactMap(read)
            .max { $0.saved.createdAt < $1.saved.createdAt }
    }

    private func read(_ url: URL) -> Entry? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let entry = try? decoder.decode(Entry.self, from: data), entry.promptVersion == promptVersion else {
            return nil
        }
        return entry
    }
}
