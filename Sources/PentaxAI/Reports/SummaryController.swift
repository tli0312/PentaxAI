import AIClient
import Foundation
import Reports

/// Where an AI summary stands.
enum SummaryState: Equatable {
    case none
    case writing(model: String)
    case written(SavedSummary)
    case unavailable(String)
}

/// The AI summaries of the report on screen: the quick one, written on the
/// quick model, and the in-depth one, written on the careful model only when
/// asked for. Both are saved, and shown again while the verdict and the
/// prompt are unchanged.
@MainActor
final class SummaryController: ObservableObject {
    @Published private(set) var quick: SummaryState = .none
    @Published private(set) var careful: SummaryState = .none

    private let settings: AISettingsStore
    private let stores: [ReportDepth: SummaryStore]
    private var stem: String?
    private var verdict: String?
    private var messages: ((ReportDepth, Bool) -> [ChatMessage])?
    private var tasks: [ReportDepth: Task<Void, Never>] = [:]
    /// Called with a line for the camera log when a summary can't be written.
    var note: ((String) -> Void)?

    init(kind: String, promptVersion: Int, settings: AISettingsStore) {
        self.settings = settings
        stores = [
            .quick: SummaryStore(kind: kind, promptVersion: promptVersion, depth: .quick),
            .careful: SummaryStore(kind: kind, promptVersion: promptVersion, depth: .careful),
        ]
    }

    /// Shows the saved summaries of a report, if they explain the same
    /// verdict; otherwise writes a quick one when `writeQuick` is set.
    /// `messages` gives the prompt for a depth, with the schema in words or not.
    func show(stem: String, verdict: String, writeQuick: Bool,
              messages: @escaping (ReportDepth, Bool) -> [ChatMessage]) {
        let same = self.stem == stem && self.verdict == verdict
        if !same { cancelAll() }
        self.stem = stem
        self.verdict = verdict
        self.messages = messages
        for depth in ReportDepth.allCases {
            if same, case .writing = state(depth) { continue }
            if let saved = saved(depth, stem: stem, verdict: verdict) {
                set(depth, .written(saved))
            } else {
                set(depth, .none)
            }
        }
        if writeQuick, quick == .none { write(.quick) }
    }

    /// Nothing on screen to summarise.
    func clear() {
        cancelAll()
        stem = nil
        verdict = nil
        messages = nil
        quick = .none
        careful = .none
    }

    func state(_ depth: ReportDepth) -> SummaryState {
        depth == .quick ? quick : careful
    }

    /// Asks the AI server for a summary: quick, or in depth on the careful model.
    func write(_ depth: ReportDepth) {
        guard let stem, let verdict, let messages else { return }
        tasks[depth]?.cancel()
        let made = settings.makeClient()
        guard case .success(let (client, profile)) = made else {
            if case .failure(let error) = made { set(depth, .unavailable(error.description)) }
            return
        }
        let model = (depth == .quick ? profile.quickModel : profile.carefulModel).trimmingCharacters(in: .whitespaces)
        guard !model.isEmpty else {
            set(depth, .unavailable(depth == .quick ? "No quick model is chosen in Settings."
                                    : "No careful model is chosen. Choose one under Settings > AI Server to explain in depth."))
            return
        }
        set(depth, .writing(model: model))
        let prompt = messages(depth, false)
        let fallback = messages(depth, true)
        let store = stores[depth]!
        let timeout = depth == .quick ? AIClient.quickTimeout : AIClient.carefulTimeout
        tasks[depth] = Task { @MainActor [weak self] in
            let outcome = await ReportWriter.write(messages: prompt, fallbackMessages: fallback, model: model,
                                                   kind: depth.rawValue, client: client, timeout: timeout,
                                                   depth: depth)
            guard let self, !Task.isCancelled, self.stem == stem, self.verdict == verdict else { return }
            switch outcome {
            case .written(let saved):
                store.save(saved, stem: stem, verdict: verdict)
                self.set(depth, .written(saved))
            case .unavailable(let why):
                self.set(depth, .unavailable(why))
                self.note?("no \(depth == .quick ? "AI summary" : "in-depth explanation") (\(why))")
            }
        }
    }

    private func saved(_ depth: ReportDepth, stem: String, verdict: String) -> SavedSummary? {
        let store = stores[depth]!
        let model = depth == .quick ? settings.active?.quickModel ?? "" : settings.active?.carefulModel ?? ""
        let entry = store.load(stem: stem, model: model) ?? store.newest(stem: stem)
        guard let entry, entry.verdict == verdict else { return nil }
        return entry.saved
    }

    private func set(_ depth: ReportDepth, _ state: SummaryState) {
        if depth == .quick { quick = state } else { careful = state }
    }

    private func cancelAll() {
        for task in tasks.values { task.cancel() }
        tasks = [:]
    }
}

/// AI summaries this app wrote, kept apart from PentaxUtility's files so
/// those stay as they are. One file per run, depth and model; quick ones
/// keep the names they've always had.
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
    let depth: ReportDepth

    init(kind: String, promptVersion: Int, depth: ReportDepth = .quick) {
        self.promptVersion = promptVersion
        self.depth = depth
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        folder = base.appendingPathComponent("PentaxAI/Summaries/\(kind)", isDirectory: true)
    }

    private var prefixMark: String { depth == .careful ? "--careful--" : "--" }

    private func url(stem: String, model: String) -> URL {
        let safeModel = model.map { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "." ? $0 : "_" }
        return folder.appendingPathComponent("\(stem)\(prefixMark)\(String(safeModel)).json")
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

    /// The newest summary of a run, at this depth, by any model.
    func newest(stem: String) -> Entry? {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        let careful = stem + "--careful--"
        return files.filter {
            let name = $0.lastPathComponent
            return depth == .careful ? name.hasPrefix(careful) : (name.hasPrefix(stem + "--") && !name.hasPrefix(careful))
        }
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
