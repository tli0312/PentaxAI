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

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var latest: HotPixelRecord?
    @Published private(set) var comparison: HotPixelComparison?
    @Published private(set) var input: HotPixelReportInput?
    /// Visible and all hot pixels over time, for this body.
    @Published private(set) var trend: ReportChart?
    @Published private(set) var history: [HotPixelRecord] = []
    @Published private(set) var message: String?
    @Published private(set) var litWarning = false
    @Published var sensitivity: HotPixelFinder.Sensitivity {
        didSet { UserDefaults.standard.set(sensitivity.rawValue, forKey: "hotPixelSensitivity") }
    }

    weak var link: CameraLink?
    private let settings: AISettingsStore
    /// The quick summary and the in-depth explanation of the check on screen.
    let summaries: SummaryController
    private var rawWait: Task<Void, Never>?
    private var work: Task<Void, Never>?

    /// The same history PentaxUtility keeps, so both apps see every check.
    static let store = HotPixelHistoryStore.pentaxUtility

    init(settings: AISettingsStore) {
        self.settings = settings
        summaries = SummaryController(kind: "hot-pixels", promptVersion: HotPixelPrompt.version, settings: settings)
        let stored = UserDefaults.standard.object(forKey: "hotPixelSensitivity") as? Int
        sensitivity = stored.flatMap { HotPixelFinder.Sensitivity(rawValue: $0) } ?? .medium
        reloadHistory()
        summaries.note = { [weak self] line in self?.link?.record("Hot pixel report: \(line)") }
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
            trend = nil
            summaries.clear()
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
        let camera = directory.name(model: record.model, bodyID: record.bodyID)
        let thresholds = settings.thresholds
        func make(_ limit: Int) -> HotPixelReportInput {
            HotPixelReportInput.make(
                camera: camera,
                date: record.date, exposure: record.exposure, iso: record.iso, temperature: record.temperature,
                shutterCount: record.shutterCount, width: record.width, height: record.height,
                sensitivity: record.sensitivity, threshold: record.threshold, pixels: record.pixels,
                truncated: record.truncated,
                previous: (canJudge ? previous : nil).map {
                    (date: $0.date, exposure: $0.exposure, iso: $0.iso, temperature: $0.temperature,
                     threshold: $0.threshold, pixels: $0.pixels)
                },
                earlier: (canJudge ? Array(older.dropFirst().prefix(limit)) : []).map {
                    (date: $0.date, exposure: $0.exposure, pixels: $0.pixels, temperature: $0.temperature)
                },
                thresholds: thresholds, earlierLimit: limit)
        }
        let built = make(ReportContext.quickEarlier)
        let inDepth = make(ReportContext.carefulEarlier)
        input = built
        trend = Self.trend(record, older: older)
        summaries.show(stem: record.fileStem, verdict: built.verdict.rawValue, writeQuick: writeSummary) { depth, inWords in
            HotPixelPrompt.messages(for: depth == .careful ? inDepth : built, schemaInWords: inWords, depth: depth)
        }
    }

    /// Asks the AI server for the quick summary of the check on screen again.
    func writeAgain() {
        summaries.write(.quick)
    }

    /// Visible and all hot pixels in this body's checks over time. Only
    /// frames long enough to judge; counts from very different levels aren't
    /// a fair comparison, which the note says.
    static func trend(_ record: HotPixelRecord, older: [HotPixelRecord]) -> ReportChart? {
        let checks = ([record] + older.prefix(ReportContext.carefulEarlier)).reversed()
        let chart = ReportChart(
            title: "Hot pixels over time", xTitle: "Date", yTitle: "Hot pixels", xIsDate: true,
            series: [
                ReportChart.Series(name: "Visible in photos (200+)", points: checks.map {
                    ReportChart.Point(x: $0.date.timeIntervalSince1970, y: Double(HotPixelBands($0.pixels).bright),
                                      isCurrent: $0.fileStem == record.fileStem)
                }),
                ReportChart.Series(name: "All levels", points: checks.map {
                    ReportChart.Point(x: $0.date.timeIntervalSince1970, y: Double($0.pixels.count),
                                      isCurrent: $0.fileStem == record.fileStem)
                }),
            ],
            note: "This body's checks long enough to judge. All-level counts move with exposure, heat and the counting level.")
        return chart.hasLine ? chart : nil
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
