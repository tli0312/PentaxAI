import AIClient
import AppKit
import Coach
import CoreGraphics
import CoreImage
import Foundation
import ImageIO
import ImageKit
import ManualIndex
import ToolKit

/// Photo Review: coaches any photo on this Mac, not just one just taken.
/// Lists a folder (the capture folder unless you pick another), shows the
/// picked photo with the settings from its file and readings worked out on
/// the Mac, and asks the quick model for a summary and up to five tips for
/// the next shot. A RAW file is read from the preview the camera put inside
/// it, not decoded. A tip's setting is advice; it becomes an Apply button
/// only when the camera the photo came from is connected, and the camera
/// changes only when you press it.
@MainActor
final class PhotoReviewModel: ObservableObject {
    enum State: Equatable {
        case idle
        /// `attempt` counts from 1; above 1 the server had a problem and
        /// the app is asking again by itself.
        case asking(model: String, attempt: Int)
        case shown
        case failed(String)
    }

    @Published private(set) var folder: URL
    /// True while the folder is the capture folder (it then follows it).
    @Published private(set) var followsCaptureFolder: Bool
    @Published private(set) var captureFolder: URL
    @Published private(set) var photos: [PhotoFile] = []
    @Published var selection: URL? {
        didSet { if selection != oldValue { open(selection) } }
    }

    @Published private(set) var preview: CGImage?
    @Published private(set) var exif: PhotoExif?
    @Published private(set) var readings: LiveReadings?
    @Published private(set) var warnings: [CoachWarning] = []
    /// The pre-filter's badges (sharpness against nearby photos, eyes),
    /// worked out on the Mac before any AI call.
    @Published private(set) var badges: [PreFilterBadge] = []
    @Published private(set) var rawFrames = 0
    /// Where the picture came from, such as the camera's preview inside a PEF.
    @Published private(set) var previewNote: String?
    @Published private(set) var loading = false
    @Published private(set) var loadProblem: String?
    @Published private(set) var state: State = .idle
    /// The review on screen, with its ratings and what was applied.
    @Published private(set) var record: PhotoReviewRecord?
    /// What the last Apply did.
    @Published private(set) var cameraNote: String?

    @Published var mode: ShootingMode {
        didSet {
            UserDefaults.standard.set(mode.rawValue, forKey: Keys.mode)
            if mode != oldValue { analyse() }
        }
    }

    let link: CameraLink
    let helper: ManualHelperModel
    let settings: AISettingsStore
    /// For the owner's notes, shared with the live view coach.
    let coach: CoachModel
    let store: PhotoReviewStore

    private enum Keys {
        static let mode = "PhotoReview.mode"
        static let folder = "PhotoReview.folderPath"
    }

    private var file: PhotoFile?
    /// Sharpness of photos already measured, so moving through a folder
    /// doesn't measure the same photo twice.
    private var measured: [URL: MeasuredPhoto] = [:]
    private var loadTask: Task<Void, Never>?
    private var request: Task<Void, Never>?
    private var requestID = UUID()

    /// Long edge of the picture kept on screen and sent on (scaled again to
    /// the server's picture size).
    static let previewEdge = 1600
    /// How long one request may take: a review is longer than a live view tip.
    static let timeout: TimeInterval = AIClient.quickTimeout * 2
    /// When the server has a problem, the app asks again by itself, waiting
    /// a little longer each time, up to this many tries in all (about six
    /// minutes of waiting), then shows what went wrong.
    static let maxAttempts = 10
    static func wait(before attempt: Int) -> TimeInterval { min(60, 5 * pow(2, Double(attempt - 2))) }

    init(link: CameraLink, helper: ManualHelperModel, settings: AISettingsStore, coach: CoachModel, captureFolder: URL) {
        self.link = link
        self.helper = helper
        self.settings = settings
        self.coach = coach
        self.captureFolder = captureFolder
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("PentaxAI/Photo Reviews", isDirectory: true)
        store = PhotoReviewStore(folder: support)
        let defaults = UserDefaults.standard
        mode = ShootingMode(rawValue: defaults.string(forKey: Keys.mode) ?? "") ?? .general
        if let path = defaults.string(forKey: Keys.folder), !path.isEmpty {
            folder = URL(fileURLWithPath: path, isDirectory: true)
            followsCaptureFolder = false
        } else {
            folder = captureFolder
            followsCaptureFolder = true
        }
    }

    var isAsking: Bool { if case .asking = state { return true } else { return false } }
    var review: PhotoReview? { record?.review }

    // MARK: Folder

    /// Lists the folder again. Like a tether viewer, it shows the newest
    /// photo when none is picked yet or a new one has arrived since the last
    /// look, such as one Take Picture just saved; otherwise the photo on
    /// screen stays.
    func refresh() {
        let folder = self.folder
        Task {
            let list = await Task.detached(priority: .userInitiated) { PhotoFile.list(folder) }.value
            guard folder == self.folder else { return }
            let known = Set(photos.map(\.url))
            let hadList = !photos.isEmpty
            photos = list
            guard let newest = list.first else { return }
            if selection != newest.url, selection == nil || (hadList && !known.contains(newest.url)) {
                selection = newest.url
            }
        }
    }

    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.directoryURL = folder
        panel.prompt = "Review This Folder"
        panel.message = "Pick a folder of photos to review. It can be anywhere on this Mac, or a card."
        if panel.runModal() == .OK, let url = panel.url {
            setFolder(url)
        }
    }

    func setFolder(_ url: URL) {
        let follows = url.standardizedFileURL.path == captureFolder.standardizedFileURL.path
        UserDefaults.standard.set(follows ? "" : url.path, forKey: Keys.folder)
        followsCaptureFolder = follows
        guard url.standardizedFileURL.path != folder.standardizedFileURL.path else { return refresh() }
        folder = url
        photos = []
        selection = nil
        refresh()
    }

    func useCaptureFolder() { setFolder(captureFolder) }

    func revealFolder() {
        NSWorkspace.shared.activateFileViewerSelecting([folder])
    }

    func revealPhoto() {
        guard let url = selection else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    /// The capture folder changed in the live view coach.
    func captureFolderChanged(_ url: URL) {
        captureFolder = url
        if followsCaptureFolder {
            folder = url
            photos = []
            selection = nil
            refresh()
        }
    }

    /// A photo Take Picture just saved: listed at the top if this folder shows it.
    func photoSaved(_ url: URL) {
        if url.deletingLastPathComponent().standardizedFileURL.path == folder.standardizedFileURL.path { refresh() }
    }

    /// Opens one photo, such as the one Review after Take Picture names. It
    /// needn't be in the folder listed.
    func show(_ url: URL) {
        if selection == url { open(url) } else { selection = url }
        photoSaved(url)
    }

    // MARK: Opening a photo

    private func open(_ url: URL?) {
        loadTask?.cancel()
        cancelRequest()
        preview = nil
        exif = nil
        readings = nil
        warnings = []
        badges = []
        rawFrames = 0
        previewNote = nil
        loadProblem = nil
        record = nil
        cameraNote = nil
        state = .idle
        file = nil
        guard let url else { loading = false; return }
        loading = true
        let edge = Self.previewEdge
        loadTask = Task {
            let loaded = await Task.detached(priority: .userInitiated) { PhotoLoader.load(url, longEdge: edge) }.value
            guard !Task.isCancelled, selection == url else { return }
            loading = false
            switch loaded {
            case .success(let photo):
                preview = photo.image
                exif = photo.exif
                rawFrames = photo.rawFrames
                previewNote = photo.note
                file = photo.file
                analyse()
                if let saved = store.load(path: photo.file.url.path, size: photo.file.size, modified: photo.file.modified) {
                    record = saved
                    state = .shown
                }
            case .failure(let problem):
                loadProblem = "\(url.lastPathComponent) \(problem.message)"
            }
        }
    }

    /// What the clipping was measured on, for its label.
    var clippingSource: ClippingSource {
        (file?.isRaw ?? false) ? .rawPreview : .jpegPhoto
    }

    /// Readings from a copy the size of a live view frame, so the coach's
    /// limits mean the same here; the eyes from the bigger preview; then the
    /// sharpness against photos of the same scene taken just before and after.
    private func analyse() {
        guard let image = preview else { return }
        let box = ImageBox(image)
        let mode = self.mode
        let tilt = mode == .general || mode == .landscape || mode == .astro
        let stars = mode == .astro
        let eyes = EyeCheck.checks(mode)
        let url = selection
        let nearby = url.map { PhotoSharpness.nearby(photos, around: $0) } ?? []
        Task {
            let result = await Task.detached(priority: .userInitiated) { () -> FrameAnalyser.Result? in
                guard let small = PhotoLoader.scaled(box.image, longEdge: PhotoReviewPrompt.readingsEdge) else { return nil }
                return FrameAnalyser.analyse(small, previous: nil, tilt: tilt, stars: stars, eyes: eyes, eyesIn: box.image)
            }.value
            guard selection == url, self.mode == mode else { return }
            readings = result?.readings
            warnings = result.map { CoachWarnings.make($0.readings, mode: mode) } ?? []
            let eyesBadge = PreFilter.eyesBadge(result?.faces.map(EyeCheck.read))
            guard let result, let score = result.readings.sharpness else {
                badges = [eyesBadge].compactMap { $0 }
                return
            }
            badges = [
                PreFilterBadge(kind: .sharpness, tone: .info, text: "Sharpness: comparing with photos taken just before and after…",
                               help: "Measured on your Mac against photos of the same scene taken within a few minutes."),
                eyesBadge,
            ].compactMap { $0 }
            var others: [(score: Double, signature: FrameSignature)] = []
            for photo in nearby {
                guard let m = await measure(photo) else { continue }
                guard selection == url, self.mode == mode else { return }
                if let s = m.score { others.append((s, m.signature)) }
            }
            guard selection == url, self.mode == mode else { return }
            let verdict = PhotoSharpness.judge(score: score, signature: result.signature, nearby: others)
            badges = [PreFilter.sharpnessBadge(verdict, compared: .nearbyPhotos), eyesBadge].compactMap { $0 }
        }
    }

    /// One nearby photo's sharpness, measured the same way as the photo on
    /// screen: its preview at `previewEdge`, then a `readingsEdge` copy.
    private func measure(_ photo: PhotoFile) async -> MeasuredPhoto? {
        if let m = measured[photo.url], m.modified == photo.modified { return m }
        let url = photo.url
        let edge = Self.previewEdge
        let m = await Task.detached(priority: .utility) { () -> MeasuredPhoto? in
            guard case .success(let loaded) = PhotoLoader.load(url, longEdge: edge),
                  let small = PhotoLoader.scaled(loaded.image, longEdge: PhotoReviewPrompt.readingsEdge),
                  let result = FrameAnalyser.analyse(small, previous: nil, tilt: false, stars: false) else { return nil }
            return MeasuredPhoto(modified: loaded.file.modified, score: result.readings.sharpness, signature: result.signature)
        }.value
        if let m { measured[url] = m }
        return m
    }

    // MARK: Review

    /// Why Review can't run yet, or nil.
    var cannotReview: String? {
        if selection == nil { return "Pick a photo." }
        if loading { return "Opening the photo…" }
        if preview == nil || readings == nil { return loadProblem ?? "Working out the readings…" }
        return nil
    }

    func reviewNow() {
        guard cannotReview == nil, let image = preview, let r = readings, let exif, let file else { return }
        cancelRequest()
        let made = settings.makeClient()
        guard case .success(let (client, profile)) = made else {
            var why = "No AI server is set up, so only the settings and readings show. Add one under Settings > AI Server."
            if case .failure(let error) = made { why = error.description }
            state = .failed(why)
            return
        }
        // The quick model: a thinking model's fuller answer took too long to
        // wait for. The prompt asks for the fuller review either way.
        let model = profile.quickModel.trimmingCharacters(in: .whitespaces)
        let id = UUID()
        requestID = id
        state = .asking(model: model, attempt: 1)
        cameraNote = nil
        let mode = self.mode
        let frames = rawFrames
        let preferences = coach.preferences
        // Read again for every review, so an edit to the guide counts at once.
        var guide: CoachGuide?
        do {
            guide = try CoachGuideLibrary.app.guide(for: mode)
        } catch {
            cameraNote = "The review came without the guide: \(error)."
        }
        let box = ImageBox(image)
        let longEdge = profile.imageLongEdge
        request = Task {
            var controls: [CoachControl] = []
            var connected: String?
            if let body = helper.connectedBody, exif.body.map({ ManualCatalog.sameBody($0, body) }) ?? true {
                // Fresh lists from the camera, so Apply offers only what it takes now.
                _ = await helper.readCamera(for: body, always: true)
                guard requestID == id, !Task.isCancelled else { return }
                controls = CoachModel.controls(of: link)
                connected = body
            }
            let jpeg = await Task.detached { FrameAnalyser.jpeg(box.image, longEdge: longEdge, quality: 0.8) }.value
            let input = PhotoReviewInput(fileKind: file.kind, exif: exif, mode: mode, readings: r, rawFrames: frames,
                                         controls: controls, connectedBody: connected, preferences: preferences, picture: jpeg,
                                         guide: guide)
            var outcome = await PhotoReviewer.ask(input, model: model, client: client, timeout: Self.timeout)
            var attempt = 1
            // A server or connection problem: ask again quietly until a good
            // review comes or the tries run out.
            while case .tryAgain = outcome, attempt < Self.maxAttempts {
                guard requestID == id, !Task.isCancelled else { return }
                attempt += 1
                state = .asking(model: model, attempt: attempt)
                try? await Task.sleep(nanoseconds: UInt64(Self.wait(before: attempt) * 1_000_000_000))
                guard requestID == id, !Task.isCancelled else { return }
                outcome = await PhotoReviewer.ask(input, model: model, client: client, timeout: Self.timeout)
            }
            guard requestID == id, !Task.isCancelled else { return }
            switch outcome {
            case .review(let review):
                let saved = PhotoReviewRecord(path: file.url.path, fileSize: file.size, modified: file.modified, review: review)
                record = saved
                try? store.save(saved)
                state = .shown
            case .unavailable(let why), .tryAgain(let why):
                state = record == nil ? .failed(why) : .shown
                if record != nil { cameraNote = "The new review didn't come: \(why)" }
            }
        }
    }

    private func cancelRequest() {
        request?.cancel()
        request = nil
        requestID = UUID()
        if isAsking { state = record == nil ? .idle : .shown }
    }

    // MARK: Apply and ratings

    /// Whether the connected camera is the one this photo came from (or the
    /// photo doesn't say), so its settings can be set for the next shot.
    var cameraMatches: Bool {
        guard let body = helper.connectedBody else { return false }
        return exif?.body.map { ManualCatalog.sameBody($0, body) } ?? true
    }

    /// Why tips are advice only right now, for the line under the review.
    var adviceOnlyReason: String? {
        guard let connected = helper.connectedBody else {
            return "No camera is connected, so settings are advice for next time. Connect the camera and press Review Again to get Apply buttons."
        }
        if !cameraMatches, let body = exif?.body {
            return "This photo is from a \(body) and the connected camera is a \(connected), so settings are advice only."
        }
        if review?.cameraConnected == false {
            return "The camera connected after this review. Press Review Again to get Apply buttons."
        }
        return nil
    }

    func canApply(_ s: PhotoSuggestion) -> Bool {
        guard let change = s.change, link.isTethered, cameraMatches else { return false }
        return CoachChanges.problem(applying: change, controls: CoachModel.controls(of: link)) == nil
    }

    func applied(_ s: PhotoSuggestion) -> Bool { record?.applied.contains(s.id) ?? false }

    /// Apply: sets the tip's one value on the connected camera, for the next shot.
    func apply(_ s: PhotoSuggestion) {
        guard let change = s.change else { return }
        guard cameraMatches else {
            cameraNote = "The connected camera isn't the one this photo came from, so nothing was changed."
            return
        }
        if let problem = CoachChanges.problem(applying: change, controls: CoachModel.controls(of: link)) {
            cameraNote = "Nothing was changed: \(problem.description)."
            return
        }
        let (sent, note) = CoachModel.send(change.key, to: change.option.value, link: link)
        if let note { cameraNote = note }
        guard sent, var r = record else { return }
        if !r.applied.contains(s.id) { r.applied.append(s.id) }
        record = r
        try? store.save(r)
    }

    /// Thumbs up (true) or down (false) for the whole review; the same thumb again takes it off.
    func rate(useful: Bool) {
        guard var r = record else { return }
        r.useful = r.useful == useful ? nil : useful
        record = r
        try? store.save(r)
    }

    func revealReviews() {
        try? FileManager.default.createDirectory(at: store.folder, withIntermediateDirectories: true)
        NSWorkspace.shared.activateFileViewerSelecting([store.folder])
    }
}

/// A nearby photo's sharpness, kept while the app runs.
struct MeasuredPhoto: Sendable {
    var modified: Date
    var score: Double?
    var signature: FrameSignature
}

/// Opening photos off the main thread with ImageIO: the settings from the
/// file, and a picture no bigger than needed. For a RAW file the picture is
/// the camera's own JPEG preview inside it, found by walking the file
/// (RawFileContents), then ImageIO's; the RAW is decoded only when the file
/// has no usable preview.
enum PhotoLoader {
    struct Loaded: @unchecked Sendable {
        let image: CGImage
        let exif: PhotoExif
        let rawFrames: Int
        let note: String?
        let file: PhotoFile
    }

    struct Problem: Error {
        let message: String
    }

    /// Previews smaller than this are only used when nothing bigger is there.
    static let usableEdge = 640

    static func load(_ url: URL, longEdge: Int) -> Result<Loaded, Problem> {
        let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
        let file = PhotoFile(url: url, modified: values?.contentModificationDate ?? .distantPast,
                             size: Int64(values?.fileSize ?? 0))
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              CGImageSourceGetCount(source) > 0 else {
            return .failure(Problem(message: "couldn't be read as a photo."))
        }
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any] ?? [:]
        let exif = PhotoExif(properties: properties)

        guard ImageFormats.isRaw(url) else {
            guard let image = thumbnail(source, maxPixel: longEdge, fromFullImage: true) else {
                return .failure(Problem(message: "couldn't be opened."))
            }
            return .success(Loaded(image: image, exif: exif, rawFrames: 0, note: nil, file: file))
        }

        // RAW: the camera's preview inside the file, without decoding the RAW.
        var frames = 0
        if let data = try? Data(contentsOf: url, options: .alwaysMapped) {
            let contents = RawFileContents.read(data)
            frames = contents.rawFrames
            if let p = contents.largest, p.longEdge >= usableEdge, p.offset + p.length <= data.count,
               let image = decodePreview(Data(data[p.offset..<(p.offset + p.length)]), longEdge: longEdge,
                                         orientation: exif.orientation ?? 1) {
                return .success(Loaded(image: image, exif: exif, rawFrames: frames,
                                       note: "From the camera's \(p.width) × \(p.height) preview inside the file; the RAW wasn't decoded.",
                                       file: file))
            }
        }
        if let image = thumbnail(source, maxPixel: longEdge, fromFullImage: false),
           max(image.width, image.height) >= usableEdge {
            return .success(Loaded(image: image, exif: exif, rawFrames: frames,
                                   note: "From the preview macOS found in the file.", file: file))
        }
        guard let image = thumbnail(source, maxPixel: longEdge, fromFullImage: true) else {
            return .failure(Problem(message: "couldn't be opened: macOS can't read this RAW file and it has no preview inside."))
        }
        return .success(Loaded(image: image, exif: exif, rawFrames: frames,
                               note: "The file had no preview big enough, so the RAW was decoded, which is slower.", file: file))
    }

    /// The small picture in the photo list.
    static func listThumbnail(_ url: URL, size: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              CGImageSourceGetCount(source) > 0 else { return nil }
        return thumbnail(source, maxPixel: size, fromFullImage: false)
    }

    /// The JPEG preview from inside a RAW, turned upright. A preview with
    /// its own orientation uses it; otherwise the RAW file's applies.
    static func decodePreview(_ jpeg: Data, longEdge: Int, orientation: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(jpeg as CFData, nil), CGImageSourceGetCount(source) > 0 else { return nil }
        let own = (CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any])?["Orientation"] != nil
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: longEdge,
            kCGImageSourceCreateThumbnailWithTransform: own,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return own ? image : oriented(image, orientation: orientation)
    }

    private static func thumbnail(_ source: CGImageSource, maxPixel: Int, fromFullImage: Bool) -> CGImage? {
        var options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailWithTransform: true, // the camera's orientation
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        if fromFullImage {
            options[kCGImageSourceCreateThumbnailFromImageAlways] = true
        } else {
            options[kCGImageSourceCreateThumbnailFromImageIfAbsent] = true
        }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    private static let context = CIContext(options: [.cacheIntermediates: false])

    /// Turns a picture upright by its EXIF orientation (1 to 8).
    static func oriented(_ image: CGImage, orientation: Int) -> CGImage? {
        guard orientation != 1, (2...8).contains(orientation) else { return image }
        let turned = CIImage(cgImage: image).oriented(forExifOrientation: Int32(orientation))
        return context.createCGImage(turned, from: turned.extent) ?? image
    }

    /// A copy no longer than `longEdge` on its long side.
    static func scaled(_ image: CGImage, longEdge: Int) -> CGImage? {
        let edge = max(image.width, image.height)
        guard edge > longEdge, longEdge > 0 else { return image }
        let scale = Double(longEdge) / Double(edge)
        let w = max(1, Int(Double(image.width) * scale)), h = max(1, Int(Double(image.height) * scale))
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return context.makeImage()
    }
}
