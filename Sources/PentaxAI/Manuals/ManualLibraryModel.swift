import AIClient
import AppKit
import Foundation
import ManualIndex
import PTPKit

/// The Manuals folder, the download list, the search index and the
/// download offer when a camera connects.
@MainActor
final class ManualLibraryModel: ObservableObject {
    /// "This body's manual isn't here; download it?"
    struct Offer: Identifiable, Equatable {
        var id: UUID { entry.id }
        var body: String
        var entry: ManualDownload
    }

    struct DownloadFailure: Identifiable {
        let id = UUID()
        let entry: ManualDownload
        let problem: DownloadProblem
    }

    @Published private(set) var folder: URL
    /// True when you chose the folder; false for the project's Manuals folder.
    @Published private(set) var folderIsChosen: Bool
    @Published private(set) var catalog: ManualCatalog
    @Published private(set) var files: [FolderFile] = []
    @Published private(set) var indexed: [IndexedFile] = []
    @Published private(set) var records: [DownloadRecord] = []
    @Published private(set) var downloading: Set<UUID> = []
    @Published var failure: DownloadFailure?
    /// What indexing is doing now, or nil when it's idle.
    @Published private(set) var progress: String?
    /// The last indexing problem, such as the embedding model not answering.
    @Published private(set) var note: String?
    @Published var offer: Offer?
    /// The body of the connected camera, such as "K-1".
    @Published private(set) var connectedBody: String?

    let settings: AISettingsStore
    private(set) var index: ManualSearchIndex?
    private(set) var indexProblem: String?
    private var declined: Set<String> = []
    private var work: Task<Void, Never>?
    private var again = false
    private var embedModelSeen: String?
    private var started = false

    private static let folderKey = "manualsFolder"
    private static let bodiesKey = "manualBodies"

    private let support: URL
    private let downloadRecords: DownloadRecords

    init(settings: AISettingsStore) {
        self.settings = settings
        support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("PentaxAI", isDirectory: true)
        downloadRecords = DownloadRecords(file: support.appendingPathComponent("downloaded-manuals.json"))
        if let chosen = UserDefaults.standard.string(forKey: Self.folderKey), !chosen.isEmpty {
            folder = URL(fileURLWithPath: chosen, isDirectory: true)
            folderIsChosen = true
        } else {
            folder = Self.defaultFolder()
            folderIsChosen = false
        }
        if let data = try? Data(contentsOf: support.appendingPathComponent("manual-downloads.json")),
           let saved = try? ManualCatalog.decode(data) {
            catalog = saved
        } else {
            catalog = .builtIn
        }
        do {
            index = try ManualSearchIndex(path: support.appendingPathComponent("ManualIndex/index.sqlite").path)
        } catch {
            indexProblem = "\(error)"
        }
    }

    /// The Manuals folder of this project: the app is built into
    /// <project>/build, so the folder is found from where the app is. An app
    /// copied somewhere else uses a Manuals folder in its support folder
    /// until you choose one.
    static func defaultFolder() -> URL {
        var dir = Bundle.main.bundleURL
        for _ in 0..<6 {
            dir = dir.deletingLastPathComponent()
            let marker = dir.appendingPathComponent("Sources/ManualIndex").path
            if FileManager.default.fileExists(atPath: dir.appendingPathComponent("Package.swift").path),
               FileManager.default.fileExists(atPath: marker) {
                return dir.appendingPathComponent("Manuals", isDirectory: true)
            }
        }
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("PentaxAI/Manuals", isDirectory: true)
    }

    func start() {
        guard !started else { return }
        started = true
        embedModelSeen = embedModel
        refresh()
    }

    // MARK: Bodies

    /// Every body name the app knows: the cameras the engine knows and the download list.
    var knownBodies: [String] {
        var names = PentaxModel.all.map(\.name)
        for body in catalog.downloads.map(\.body) where !body.isEmpty && !names.contains(body) { names.append(body) }
        return names
    }

    /// The bodies that have an indexed manual, for the body picker.
    var bodies: [String] {
        var out: [String] = []
        for body in indexed.map(\.body) where !body.isEmpty && !out.contains(body) { out.append(body) }
        return out.sorted()
    }

    /// Which body a file in the folder is for.
    func body(of name: String) -> String {
        if let known = indexed.first(where: { $0.name == name }) { return known.body }
        return BodyTagger.tag(fileName: name, firstPagesText: "", catalog: catalog, override: overrides[name],
                              knownBodies: knownBodies)
    }

    func hasManual(for body: String) -> Bool {
        files.contains { ManualCatalog.sameBody(self.body(of: $0.name), body) }
    }

    private var overrides: [String: String] {
        (UserDefaults.standard.dictionary(forKey: Self.bodiesKey) as? [String: String]) ?? [:]
    }

    /// Corrects which body a manual is for.
    func setBody(_ body: String, for name: String) {
        var all = overrides
        all[name] = body
        UserDefaults.standard.set(all, forKey: Self.bodiesKey)
        Task {
            try? await index?.setBody(body, for: name)
            await reload()
        }
    }

    // MARK: Camera

    /// Offers the connected body's manual when it isn't in the folder.
    /// Nothing downloads until you press Download.
    func cameraConnected(_ summary: CameraSummary) {
        var name = summary.model?.name ?? summary.deviceModel
        if name.uppercased().hasPrefix("PENTAX ") { name = String(name.dropFirst("PENTAX ".count)) }
        name = name.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        connectedBody = name
        Task {
            await reload()
            guard !hasManual(for: name), !declined.contains(name.lowercased()),
                  let entry = catalog.entries(for: name).first,
                  !downloading.contains(entry.id) else { return }
            offer = Offer(body: name, entry: entry)
        }
    }

    /// "Not Now": no offer for this body again until the app restarts.
    func declineOffer(_ declinedOffer: Offer) {
        declined.insert(declinedOffer.body.lowercased())
        if offer == declinedOffer { offer = nil }
    }

    // MARK: Downloads

    func download(_ entry: ManualDownload) {
        offer = nil
        guard !downloading.contains(entry.id) else { return }
        downloading.insert(entry.id)
        let folder = folder
        Task {
            do {
                let record = try await ManualDownloader().download(entry, into: folder)
                downloadRecords.add(record)
            } catch let problem as DownloadProblem {
                failure = DownloadFailure(entry: entry, problem: problem)
            } catch {
                failure = DownloadFailure(entry: entry, problem: .network(error.localizedDescription))
            }
            downloading.remove(entry.id)
            refresh()
        }
    }

    func record(for entry: ManualDownload) -> DownloadRecord? {
        records.first { $0.fileName.caseInsensitiveCompare(entry.fileName) == .orderedSame }
    }

    func isInFolder(_ entry: ManualDownload) -> Bool {
        files.contains { $0.name.caseInsensitiveCompare(entry.fileName) == .orderedSame }
    }

    func openRicohPage() {
        NSWorkspace.shared.open(ManualCatalog.ricohManualPage)
    }

    // MARK: Download list

    func saveCatalog(_ updated: ManualCatalog) {
        catalog = updated
        try? FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        if let data = try? updated.encoded() {
            try? data.write(to: support.appendingPathComponent("manual-downloads.json"), options: .atomic)
        }
    }

    func resetCatalog() {
        try? FileManager.default.removeItem(at: support.appendingPathComponent("manual-downloads.json"))
        catalog = .builtIn
    }

    // MARK: Folder

    func chooseFolder(_ url: URL) {
        UserDefaults.standard.set(url.path, forKey: Self.folderKey)
        folder = url
        folderIsChosen = true
        refresh()
    }

    func useProjectFolder() {
        UserDefaults.standard.removeObject(forKey: Self.folderKey)
        folder = Self.defaultFolder()
        folderIsChosen = false
        refresh()
    }

    func showFolder() {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        NSWorkspace.shared.activateFileViewerSelecting([folder])
    }

    func show(_ name: String) {
        NSWorkspace.shared.activateFileViewerSelecting([folder.appendingPathComponent(name)])
    }

    func url(of name: String) -> URL {
        folder.appendingPathComponent(name)
    }

    // MARK: Indexing

    /// The embedding model of the active server, empty when there is none.
    var embedModel: String {
        settings.active?.embeddingModel.trimmingCharacters(in: .whitespaces) ?? ""
    }

    func embedder() -> Embedder? {
        guard !embedModel.isEmpty, case .success(let (client, _)) = settings.makeClient() else { return nil }
        return Embedder(client: client, model: embedModel)
    }

    /// Called when the AI server settings change: a new embedding model
    /// means new vectors for every manual.
    func settingsChanged() {
        guard started, embedModel != embedModelSeen else { return }
        embedModelSeen = embedModel
        refresh()
    }

    /// Reads the folder again and brings the index up to date with it.
    func refresh() {
        if work != nil {
            again = true
            return
        }
        work = Task {
            repeat {
                again = false
                await reload()
                await bringIndexUpToDate()
            } while again
            await reload()
            progress = nil
            work = nil
        }
    }

    /// Reads every manual again from the start.
    func reindexAll() {
        Task {
            for file in indexed { try? await index?.remove(file.name) }
            refresh()
        }
    }

    private func reload() async {
        files = ManualFolder.scan(folder)
        records = downloadRecords.load()
        if let index {
            indexed = (try? await index.files()) ?? []
        }
    }

    private func bringIndexUpToDate() async {
        guard let index else {
            note = "The manual index couldn't be opened: \(indexProblem ?? "unknown problem")."
            return
        }
        let plan = IndexPlan.make(folder: files, indexed: indexed, embedModel: embedModel)
        guard !plan.isEmpty else { return }
        var problems: [String] = []
        for name in plan.toRemove {
            try? await index.remove(name)
        }
        let embedder = embedder()
        for file in plan.toRead {
            progress = "Reading \(file.name)…"
            let url = file.url
            let pages = await Task.detached(priority: .userInitiated) { PageReader.pages(of: url) }.value
            guard let pages, !pages.isEmpty else {
                problems.append("\(file.name) couldn't be read as a PDF.")
                continue
            }
            let first = pages.prefix(4).map(\.text).joined(separator: "\n")
            let body = BodyTagger.tag(fileName: file.name, firstPagesText: first, catalog: catalog,
                                      override: overrides[file.name], knownBodies: knownBodies)
            progress = "Indexing \(file.name)…"
            do {
                let result = try await index.add(file, body: body, pages: pages, embedder: embedder) { [weak self] done, total in
                    Task { @MainActor in self?.progress = "Indexing \(file.name): \(done) of \(total) pieces" }
                }
                if let problem = result.problem {
                    problems.append("\(file.name) is searched by keywords only for now: \(problem)")
                }
            } catch {
                problems.append("\(file.name) couldn't be indexed: \(error)")
            }
        }
        if let embedder {
            for name in plan.toReembed {
                progress = "Updating search for \(name)…"
                do {
                    try await index.reembed(name, embedder: embedder) { [weak self] done, total in
                        Task { @MainActor in self?.progress = "Updating search for \(name): \(done) of \(total) pieces" }
                    }
                } catch let error as AIError {
                    problems.append("\(name) is searched by keywords only for now: \(error.description)")
                } catch {
                    problems.append("\(name): \(error)")
                }
            }
        }
        note = problems.isEmpty ? nil : problems.joined(separator: "\n")
    }
}
