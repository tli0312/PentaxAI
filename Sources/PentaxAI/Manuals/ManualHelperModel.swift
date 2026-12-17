import AIClient
import AppKit
import Foundation
import ManualIndex
import PDFKit
import PTPKit
import ToolKit

/// Questions and answers in the Manual Helper, and the page preview.
@MainActor
final class ManualHelperModel: ObservableObject {
    enum State: Equatable {
        case searching
        case answering(model: String)
        case answered(ManualReply)
        /// No answer from the AI server; the closest pages show instead.
        case pagesOnly(why: String, hits: [ManualHit])
        case failed(String)
    }

    struct Entry: Identifiable, Equatable {
        let id = UUID()
        var question: String
        var body: String
        var state: State
        /// Said when meaning search couldn't take part.
        var searchNote: String?
        /// The connected camera's settings when the question was asked.
        var camera: CameraSnapshot?
    }

    struct Preview: Equatable {
        var url: URL
        var page: Int
        var title: String
    }

    struct TestRow: Identifiable {
        let id = UUID()
        var question: TestQuestion
        var state: State
        var passed: Bool?
        var why: String
    }

    @Published var question = ""
    /// The body to search, such as "K-1"; empty for every manual.
    @Published var body = ""
    @Published private(set) var entries: [Entry] = []
    @Published var preview: Preview?
    @Published private(set) var testRows: [TestRow] = []
    @Published private(set) var testsRunning = false
    @Published private(set) var testsNote: String?
    /// Read the connected camera's settings for each question. Read only:
    /// the helper never changes a setting.
    @Published var useCamera: Bool {
        didSet { UserDefaults.standard.set(useCamera, forKey: Self.useCameraKey) }
    }
    /// The camera's settings as last read, for the settings list.
    @Published private(set) var lastSnapshot: CameraSnapshot?
    @Published private(set) var readingCamera = false
    /// What changed in the status block since the read before, for checking
    /// which offset a setting changed on the camera lives at.
    @Published private(set) var blockChanges: [PentaxStatusBlock.Change] = []

    let library: ManualLibraryModel
    let settings: AISettingsStore
    /// The camera connection, set by the app.
    weak var link: CameraLink?

    private static let useCameraKey = "ManualHelper.useCamera"
    /// How long a question waits for the camera to answer the settings read.
    static let cameraWait: TimeInterval = 2

    init(library: ManualLibraryModel, settings: AISettingsStore) {
        self.library = library
        self.settings = settings
        useCamera = UserDefaults.standard.object(forKey: Self.useCameraKey) as? Bool ?? true
    }

    var isBusy: Bool {
        entries.contains { entry in
            switch entry.state {
            case .searching, .answering: return true
            default: return false
            }
        }
    }

    // MARK: Asking

    func ask() {
        let text = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        question = ""
        let entry = Entry(question: text, body: body, state: .searching)
        entries.insert(entry, at: 0)
        let id = entry.id
        Task {
            let camera = await readCamera(for: entry.body)
            update(id) { $0.camera = camera }
            let (state, note) = await answer(text, body: entry.body, camera: camera) { [weak self] state in
                self?.update(id) { $0.state = state }
            }
            update(id) {
                $0.state = state
                $0.searchNote = note
            }
        }
    }

    func clear() {
        entries.removeAll()
    }

    private func update(_ id: UUID, _ change: (inout Entry) -> Void) {
        guard let i = entries.firstIndex(where: { $0.id == id }) else { return }
        change(&entries[i])
    }

    /// Finds the manual page for a question, without a camera note: for the
    /// Settings Check, which searches with the setting's own words in the
    /// manual (`searchFor`) and asks how to change it.
    func lookUp(_ question: String, searchFor: String, body: String, progress: (State) -> Void) async -> State {
        await answer(question, searchFor: searchFor, body: body, progress: progress).0
    }

    /// Searches the manuals and asks the quick model. `progress` hears when
    /// the model is being asked. `searchFor` is what to search with when it
    /// isn't the question itself.
    private func answer(_ question: String, searchFor: String? = nil, body: String, camera: CameraSnapshot? = nil,
                        progress: (State) -> Void) async -> (State, String?) {
        guard let index = library.index else {
            return (.failed("The manual index couldn't be opened: \(library.indexProblem ?? "unknown problem")."), nil)
        }
        if library.indexed.isEmpty {
            return (.failed("No manuals are indexed yet. Add them under Manuals."), nil)
        }
        if let missing = missingManual(for: body) {
            return (.failed(missing), nil)
        }
        let result: ManualSearchResult
        do {
            result = try await index.search(searchFor ?? question, body: body, embedder: library.embedder())
        } catch {
            return (.failed("\(error)"), nil)
        }
        let made = settings.makeClient()
        guard case .success(let (client, profile)) = made else {
            var why = "No AI server is set up, so here are the closest pages."
            if case .failure(let error) = made { why = "\(error.description) Here are the closest pages." }
            let state: State = result.hits.isEmpty ? State.answered(Self.nothingFound(question, camera: camera))
                : State.pagesOnly(why: why, hits: result.hits)
            return (state, result.note)
        }
        let model = profile.quickModel.trimmingCharacters(in: .whitespaces)
        if model.isEmpty && !result.hits.isEmpty {
            return (.pagesOnly(why: "No quick model is chosen under Settings > AI Server, so here are the closest pages.", hits: result.hits),
                    result.note)
        }
        if !result.hits.isEmpty { progress(.answering(model: model)) }
        let images = await pageImages(for: result.hits, longEdge: profile.imageLongEdge)
        let outcome = await ManualAnswerer.answer(question: question, body: body, sources: result.hits, images: images,
                                                  camera: camera, model: model, client: client,
                                                  timeout: AIClient.quickTimeout)
        switch outcome {
        case .answered(let reply):
            return (.answered(reply), result.note)
        case .unavailable(let why):
            return (.pagesOnly(why: why + " Here are the closest pages.", hits: result.hits), result.note)
        }
    }

    /// Why a camera's questions can't be answered: its manual isn't indexed.
    /// Without this, its search finds nothing and reads as "not in the manual".
    private func missingManual(for body: String) -> String? {
        guard !body.isEmpty, !library.indexed.contains(where: { ManualCatalog.sameBody($0.body, body) }) else { return nil }
        if library.progress != nil {
            return "The \(body) manual isn't indexed yet. Indexing is still running; ask again when it's done."
        }
        return "No \(body) manual is indexed. Download it or add the PDF under Manuals."
    }

    private static func nothingFound(_ question: String, camera: CameraSnapshot?) -> ManualReply {
        ManualReply(question: question,
                    answer: ManualAnswer(answer: "The manual doesn't cover this: no page matched the question.",
                                         steps: [], citations: [], unsure: true),
                    sources: [], model: "", seconds: 0, camera: camera)
    }

    // MARK: The camera's settings

    /// The body of the camera in Pentax control mode, such as "K-1".
    var connectedBody: String? {
        guard let link, link.isTethered else { return nil }
        return library.connectedBody
    }

    /// Reads the connected camera's settings for a question about `body`:
    /// nil when the switch is off (unless `always`), no camera is in control
    /// mode, or the question is about another camera. Waits up to
    /// `cameraWait` for the camera; if it doesn't answer in time, the
    /// settings read last are used.
    func readCamera(for body: String, always: Bool = false) async -> CameraSnapshot? {
        guard useCamera || always, let link, let connected = connectedBody else { return nil }
        guard body.isEmpty || ManualCatalog.sameBody(body, connected) else { return nil }
        let asked = Date()
        readingCamera = true
        defer { readingCamera = false }
        if link.readSettings(properties: CameraSnapshot.propertyCodes) {
            let deadline = asked.addingTimeInterval(Self.cameraWait)
            while Date() < deadline, (link.settingsReadAt ?? .distantPast) < asked {
                try? await Task.sleep(nanoseconds: 100_000_000)
            }
        }
        guard link.isTethered else { return nil }
        let snapshot = Self.snapshot(of: link, body: connected)
        if let old = lastSnapshot, ManualCatalog.sameBody(old.body, snapshot.body) {
            blockChanges = PentaxStatusBlock.changes(from: old.statusBlock, to: snapshot.statusBlock)
        } else {
            blockChanges = []
        }
        lastSnapshot = snapshot
        return snapshot
    }

    /// Reads the settings for the settings list, without a question.
    func refreshCamera() {
        Task { _ = await readCamera(for: "") }
    }

    static func snapshot(of link: CameraLink, body: String) -> CameraSnapshot {
        let exposure: [ExposureReading] = link.controls.map { control in
            let key: CameraSetting.Key
            switch control.kind {
            case .aperture: key = .aperture
            case .shutter: key = .shutter
            case .iso: key = .iso
            case .exposureComp: key = .exposureComp
            }
            return ExposureReading(key: key, label: control.currentLabel)
        }
        let properties = link.properties.mapValues(\.current)
        return CameraSnapshot.make(body: body, exposure: exposure, conditions: link.conditions,
                                   properties: properties, readAt: link.settingsReadAt ?? Date())
    }

    /// Pictures of pages whose text can't say everything: pages that are
    /// mostly a picture (a menu screen or a diagram), and pages with button
    /// icons, so the model can name the button. At most two, best first.
    private func pageImages(for hits: [ManualHit], longEdge: Int) async -> [Int: Data] {
        var wanted: [(number: Int, url: URL, page: Int)] = []
        for (i, hit) in hits.enumerated() where wanted.count < 2 {
            let words = hit.text.split(whereSeparator: \.isWhitespace).count
            if words < 60 || hit.text.contains(IconFonts.marker) { wanted.append((number: i + 1, url: library.url(of: hit.fileName), page: hit.page)) }
        }
        guard !wanted.isEmpty else { return [:] }
        let edge = CGFloat(max(512, min(2048, longEdge)))
        return await Task.detached(priority: .userInitiated) {
            var out: [Int: Data] = [:]
            for item in wanted {
                if let data = PageImage.jpeg(url: item.url, page: item.page, longEdge: edge) { out[item.number] = data }
            }
            return out
        }.value
    }

    // MARK: Preview

    func open(_ hit: ManualHit) {
        preview = Preview(url: library.url(of: hit.fileName), page: hit.page,
                          title: "\(hit.body.isEmpty ? hit.fileName : hit.body) \(hit.pageLabel)")
    }

    // MARK: Test questions

    var testFile: URL { library.folder.appendingPathComponent(TestQuestion.fileName) }

    /// Writes a starting test-questions.json into the Manuals folder, if
    /// there isn't one, and shows it.
    func makeTestFile() {
        if !FileManager.default.fileExists(atPath: testFile.path) {
            try? FileManager.default.createDirectory(at: library.folder, withIntermediateDirectories: true)
            try? Data(TestQuestion.exampleFile.utf8).write(to: testFile, options: .atomic)
        }
        NSWorkspace.shared.activateFileViewerSelecting([testFile])
    }

    /// Asks every test question and checks the pages each answer cites.
    func runTests() {
        guard !testsRunning else { return }
        let questions: [TestQuestion]
        do {
            questions = try TestQuestion.load(Data(contentsOf: testFile))
        } catch {
            testsNote = FileManager.default.fileExists(atPath: testFile.path)
                ? "\(TestQuestion.fileName) couldn't be read: \(error.localizedDescription)"
                : "There's no \(TestQuestion.fileName) in the Manuals folder yet. Use Make Test File to start one."
            return
        }
        testsRunning = true
        testsNote = nil
        testRows = questions.map { TestRow(question: $0, state: .searching, passed: nil, why: "") }
        Task {
            for (i, q) in questions.enumerated() {
                var row = testRows[i]
                if let missing = missingManual(for: q.body ?? "") {
                    row.state = .failed(missing)
                    row.why = "Not checked: " + missing
                    testRows[i] = row
                    continue
                }
                let (state, _) = await answer(q.question, body: q.body ?? "") { _ in }
                row.state = state
                switch state {
                case .answered(let reply):
                    let verdict = q.judge(reply)
                    row.passed = verdict.passed
                    row.why = verdict.why
                case .pagesOnly(let why, _), .failed(let why):
                    row.passed = false
                    row.why = why
                default:
                    break
                }
                testRows[i] = row
            }
            let judged = testRows.compactMap(\.passed)
            let unchecked = testRows.count - judged.count
            testsNote = "\(judged.filter { $0 }.count) of \(judged.count) passed"
                + (unchecked > 0 ? "; \(unchecked) not checked (see why below)." : ".")
            testsRunning = false
        }
    }
}

/// A page of a PDF as a JPEG, for the model to look at.
enum PageImage {
    static func jpeg(url: URL, page: Int, longEdge: CGFloat) -> Data? {
        guard let document = PDFDocument(url: url), let pdfPage = document.page(at: page - 1) else { return nil }
        let bounds = pdfPage.bounds(for: .mediaBox)
        guard bounds.width > 0, bounds.height > 0 else { return nil }
        let scale = longEdge / max(bounds.width, bounds.height)
        let image = pdfPage.thumbnail(of: NSSize(width: bounds.width * scale, height: bounds.height * scale), for: .mediaBox)
        guard let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) else { return nil }
        return rep.representation(using: .jpeg, properties: [.compressionFactor: 0.8])
    }
}
