import AIClient
import AppKit
import Coach
import CoreGraphics
import Foundation
import ImageIO
import ManualIndex
import PTPKit
import ToolKit
import Vision

/// The live view coach: shows live view, works out the readings and the
/// pre-filter's badges (sharpness against recent frames, eyes, whether the
/// view changed) a few times a second, and asks the quick model for one tip
/// when you press Coach Now or, with auto tips on, when the view has been
/// steady and something changed.
/// The camera's settings change only when you press Apply on a tip or pick
/// a value in the exposure controls under live view, focus moves only on the
/// focus buttons, and the shutter fires only on Take Picture.
@MainActor
final class CoachModel: ObservableObject {
    enum TipState: Equatable {
        case idle
        case asking(model: String, auto: Bool)
        case shown(CoachTip)
        case failed(String)
    }

    @Published private(set) var frame: CGImage?
    @Published private(set) var readings: LiveReadings?
    @Published private(set) var warnings: [CoachWarning] = []
    /// The pre-filter's badges under the picture, worked out on the Mac.
    @Published private(set) var badges: [PreFilterBadge] = []
    @Published private(set) var framesPerSecond: Double = 0
    @Published private(set) var tipState: TipState = .idle
    /// Said when a tip was dropped because the view moved while it was on its way.
    @Published private(set) var note: String?
    @Published private(set) var session: CoachSession?
    /// What the last Apply or control change did, such as "Shutter speed set to 1/50".
    @Published private(set) var cameraNote: String?

    /// What the last focus press or photo did, such as "Focus moved nearer 2 steps".
    @Published private(set) var shotNote: String?
    /// The last photo Take Picture saved, in `photoFolder`.
    @Published private(set) var lastPhoto: URL?

    /// Swaps near and far on the focus buttons, for a body that turns the other way.
    @Published var reverseFocus: Bool {
        didSet {
            UserDefaults.standard.set(reverseFocus, forKey: Keys.reverseFocus)
            link.reverseFocus = reverseFocus
        }
    }
    /// Take Picture autofocuses first. Off keeps focus where the buttons put it.
    @Published var autofocusOnShot: Bool {
        didSet { UserDefaults.standard.set(autofocusOnShot, forKey: Keys.autofocusOnShot) }
    }

    @Published var mode: ShootingMode {
        didSet { UserDefaults.standard.set(mode.rawValue, forKey: Keys.mode) }
    }
    @Published var autoTips: Bool {
        didSet { UserDefaults.standard.set(autoTips, forKey: Keys.auto) }
    }
    /// The owner's own notes for the model, such as "I underexpose on purpose for astro".
    @Published var preferences: String {
        didSet { UserDefaults.standard.set(preferences, forKey: Keys.preferences) }
    }

    let link: CameraLink
    let helper: ManualHelperModel
    let settings: AISettingsStore
    let history: CoachHistoryStore

    private enum Keys {
        static let mode = "Coach.mode"
        static let auto = "Coach.autoTips"
        static let preferences = "Coach.preferences"
        static let reverseFocus = "Coach.reverseFocus"
        static let autofocusOnShot = "Coach.autofocusOnShot"
    }

    private var scheduler = CoachScheduler()
    private var sharpness = SharpnessTracker()
    private var analysing = false
    private var lastAnalysis = Date.distantPast
    private var signature: FrameSignature?
    /// The tips since live view started, each with its frame, so the next
    /// prompt can say whether the view changed and gets only this view's tips.
    private var tipMemory = CoachTipMemory()
    private var frameTimes: [Date] = []
    private var request: Task<Void, Never>?
    private var requestID = UUID()
    private var lastSettingsRead = Date.distantPast
    /// While live view runs, the settings are read again this often, so a
    /// dial turned on the camera shows in the controls and the next tip.
    static let settingsRefresh: TimeInterval = 3
    /// Readings are worked out at most this often; frames come about 15 times a second.
    static let analysisGap: TimeInterval = 0.25
    /// How long a tip waits for the camera to answer a settings read.
    static let settingsWait: TimeInterval = 1

    init(link: CameraLink, helper: ManualHelperModel, settings: AISettingsStore) {
        self.link = link
        self.helper = helper
        self.settings = settings
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("PentaxAI/Coach Sessions", isDirectory: true)
        history = CoachHistoryStore(folder: support)
        let defaults = UserDefaults.standard
        mode = ShootingMode(rawValue: defaults.string(forKey: Keys.mode) ?? "") ?? .general
        autoTips = defaults.object(forKey: Keys.auto) as? Bool ?? true
        preferences = defaults.string(forKey: Keys.preferences) ?? ""
        reverseFocus = defaults.bool(forKey: Keys.reverseFocus)
        autofocusOnShot = defaults.object(forKey: Keys.autofocusOnShot) as? Bool ?? true
        link.reverseFocus = reverseFocus
    }

    var body: String? { helper.connectedBody }
    var isAsking: Bool { if case .asking = tipState { return true } else { return false } }

    // MARK: Live view

    func startLiveView() {
        link.record("Coach: Start Live View pressed")
        guard let body else {
            link.record("Coach: live view not started, no camera body known yet")
            cameraNote = "The camera's model isn't known yet. Try again in a moment, or turn the camera off and on again."
            return
        }
        guard link.setLiveView(true) else {
            link.record("Coach: live view not started, the camera isn't in Pentax control mode")
            return
        }
        note = nil
        scheduler.reset()
        sharpness.reset()
        signature = nil
        tipMemory.reset()
        // The exposure controls and white balance, so the first tip has them.
        link.readSettings(properties: CameraSnapshot.propertyCodes)
        if session == nil || session?.body != body {
            session = CoachSession(started: Date(), body: body)
        }
    }

    func stopLiveView() {
        cancelRequest()
        if link.liveViewActive { link.setLiveView(false) }
        frame = nil
        readings = nil
        warnings = []
        badges = []
        framesPerSecond = 0
        frameTimes = []
        signature = nil
        tipMemory.reset()
        sharpness.reset()
        saveSession()
    }

    /// Each live view frame from the camera.
    func receive(_ data: Data) {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return }
        frame = image
        let now = Date()
        frameTimes.append(now)
        frameTimes.removeAll { now.timeIntervalSince($0) > 2 }
        if frameTimes.count > 1, let first = frameTimes.first {
            framesPerSecond = Double(frameTimes.count - 1) / max(0.001, now.timeIntervalSince(first))
        }
        guard !analysing, now.timeIntervalSince(lastAnalysis) >= Self.analysisGap else { return }
        analysing = true
        lastAnalysis = now
        let box = ImageBox(image)
        let previous = signature
        let stars = mode == .astro
        let tilt = mode == .general || mode == .landscape || mode == .astro
        let eyes = EyeCheck.checks(mode)
        Task.detached(priority: .userInitiated) {
            let result = FrameAnalyser.analyse(box.image, previous: previous, tilt: tilt, stars: stars, eyes: eyes)
            await MainActor.run { self.analysed(result) }
        }
    }

    private func analysed(_ result: FrameAnalyser.Result?) {
        analysing = false
        guard let result, frame != nil else { return }
        let r = result.readings, sig = result.signature
        readings = r
        signature = sig
        warnings = CoachWarnings.make(r, mode: mode, studioLight: studioLight)
        let verdict = r.sharpness.map { sharpness.add($0, signature: sig) }
        let same = scheduler.sameAsLastAsk(r, signature: sig, settings: settingsKey(), mode: mode)
        badges = [
            PreFilter.changeBadge(sameAsLastTip: same && !isAsking, autoTips: autoTips),
            PreFilter.sharpnessBadge(verdict, compared: .recentFrames),
            PreFilter.eyesBadge(result.faces.map(EyeCheck.read)),
        ].compactMap { $0 }
        let now = Date()
        if !isAsking, now.timeIntervalSince(lastSettingsRead) >= Self.settingsRefresh {
            lastSettingsRead = now
            link.readSettings(properties: [CameraSnapshot.whiteBalanceCode])
        }
        scheduler.observe(r, at: now)
        if case .asking(_, let auto) = tipState, auto, !scheduler.isSteady(r) {
            // The view moved: the tip on its way would be about another scene.
            cancelRequest()
            note = "The view moved, so the tip on its way was dropped."
        }
        if autoTips, !isAsking, link.liveViewActive,
           scheduler.shouldAsk(r, signature: sig, settings: settingsKey(), mode: mode, at: now) {
            ask(auto: true)
        }
    }

    // MARK: Tips

    /// Coach Now: asks for a tip now, even when the view hasn't changed since
    /// the last one. A tip already on its way is cancelled.
    func coach() {
        ask(auto: false)
    }

    private func ask(auto: Bool) {
        guard let r = readings, let body, let image = frame else { return }
        cancelRequest()
        note = nil
        let made = settings.makeClient()
        guard case .success(let (client, profile)) = made else {
            // Readings still show; auto tips wait for the next change.
            scheduler.asked(r, signature: signature, settings: settingsKey(), mode: mode, at: Date())
            if !auto {
                var why = "No AI server is set up, so the coach shows the readings only. Add one under Settings > AI Server."
                if case .failure(let error) = made { why = error.description }
                tipState = .failed(why)
            }
            return
        }
        let model = profile.quickModel.trimmingCharacters(in: .whitespaces)
        let id = UUID()
        requestID = id
        tipState = .asking(model: model, auto: auto)
        // Same view or a new one, against the frame of the last tip: the
        // readings alone can look alike in two different scenes. Only the
        // tips about this view go with it.
        let view = tipMemory.view(now: signature)
        let recent = tipMemory.recentTips(now: signature)
        let askedSignature = signature
        link.record(Self.askLine(auto: auto, view: view, moved: tipMemory.moved(now: signature),
                                 earlierTips: recent.count, problems: warnings.count))
        scheduler.asked(r, signature: signature, settings: settingsKey(), mode: mode, at: Date())
        let mode = self.mode
        let preferences = self.preferences
        // Read again for every tip, so an edit to the guide counts at once.
        var guide: CoachGuide?
        do {
            guide = try CoachGuideLibrary.app.guide(for: mode)
        } catch {
            note = "The tip came without the guide: \(error)."
        }
        let box = ImageBox(image)
        let longEdge = profile.imageLongEdge
        request = Task {
            let snapshot = await freshSettings(body: body)
            guard requestID == id, !Task.isCancelled else { return }
            let frameJPEG = await Task.detached { FrameAnalyser.jpeg(box.image, longEdge: longEdge, quality: 0.75) }.value
            let input = CoachInput(body: body, mode: mode, readings: r, settings: Self.coachSettings(snapshot),
                                   controls: Self.controls(of: link), recentTips: Array(recent),
                                   preferences: preferences, frame: frameJPEG, guide: guide, view: view)
            let outcome = await CoachTipper.ask(input, model: model, client: client, timeout: AIClient.quickTimeout)
            guard requestID == id, !Task.isCancelled else { return }
            switch outcome {
            case .tip(let tip):
                tipState = .shown(tip)
                tipMemory.add(tip.tip, signature: askedSignature)
                link.record(Self.tipLine(tip))
                let thumb = await Task.detached { FrameAnalyser.jpeg(box.image, longEdge: 240, quality: 0.6) }.value
                record(tip, readings: r, settings: input.settings.filter(\.known).map { "\($0.name): \($0.value)" }, thumbnail: thumb)
            case .unavailable(let why):
                tipState = .failed(why)
                link.record("Coach: no tip: \(why)")
            }
        }
    }

    /// One line in the log for each tip asked, so a log shows how the view
    /// was judged without the picture itself.
    static func askLine(auto: Bool, view: ViewSinceLastTip?, moved: Double?, earlierTips: Int, problems: Int) -> String {
        let who = auto ? "auto tip" : "Coach Now"
        let how: String
        switch view {
        case .same?: how = "same view"
        case .changed?: how = "new view"
        case nil: how = "first tip"
        }
        let by = moved.map { String(format: " (moved %.3f)", $0) } ?? ""
        return "Coach: \(who) asked, \(how)\(by), \(earlierTips) earlier tips sent, \(problems) problems found"
    }

    static func tipLine(_ tip: CoachTip) -> String {
        let seen = tip.sawPicture ? "with the picture" : "readings only"
        let time = String(format: "%.1f", tip.seconds)
        return "Coach: tip in \(time) s, \(seen), \(tip.priority.rawValue): \(tip.tip)"
    }

    private func cancelRequest() {
        request?.cancel()
        request = nil
        requestID = UUID()
        if isAsking { tipState = .idle }
    }

    /// Reads the settings again (live view doesn't refresh the exposure
    /// controls on its own), waiting up to a second for the camera.
    private func freshSettings(body: String) async -> CameraSnapshot {
        let asked = Date()
        if link.readSettings(properties: CameraSnapshot.propertyCodes) {
            while Date().timeIntervalSince(asked) < Self.settingsWait, (link.settingsReadAt ?? .distantPast) < asked {
                try? await Task.sleep(nanoseconds: 50_000_000)
            }
        }
        return ManualHelperModel.snapshot(of: link, body: body)
    }

    /// The settings that matter for a live view tip.
    static func coachSettings(_ snapshot: CameraSnapshot) -> [CameraSetting] {
        let wanted: Set<CameraSetting.Key> = [.exposureMode, .aperture, .shutter, .iso, .exposureComp, .whiteBalance,
                                              .whiteBalanceAdjust, .focus, .metering, .shakeReduction, .bracketing,
                                              .lens, .focalLength, .lensApertures]
        return snapshot.settings.filter { wanted.contains($0.key) }
    }

    /// What the coach may suggest changing, with the camera's own lists.
    static func controls(of link: CameraLink) -> [CoachControl] {
        var out: [CoachControl] = link.controls.map { c in
            let key: CoachControl.Key
            switch c.kind {
            case .aperture: key = .aperture
            case .shutter: key = .shutter
            case .iso: key = .iso
            case .exposureComp: key = .exposureComp
            }
            let options = zip(c.allowed, c.labels).map { CoachControl.Option(value: $0, label: $1) }
            return CoachControl(key: key, code: c.code, current: c.current, options: options, changeable: c.changeable)
        }
        if let wb = link.properties[CameraSnapshot.whiteBalanceCode],
           let control = CoachControl.whiteBalance(current: wb.current, allowed: wb.allowed, writable: wb.writable) {
            out.append(control)
        }
        return out
    }

    /// How the studio is lit, from the camera's exposure mode; nil outside Studio.
    var studioLight: StudioLight? {
        guard mode == .studio else { return nil }
        return StudioLight.from(settings: Self.coachSettings(ManualHelperModel.snapshot(of: link, body: body ?? "")))
    }

    /// The settings as one string, so the scheduler sees a change on the camera.
    private func settingsKey() -> String {
        link.controls.map(\.currentLabel).joined(separator: "|")
            + "|" + (link.properties[CameraSnapshot.whiteBalanceCode].map { String($0.current) } ?? "")
    }

    // MARK: Changing the camera

    /// The settings shown under live view, with the camera's own lists.
    var controls: [CoachControl] { Self.controls(of: link) }

    /// Sets one exposure setting or white balance to a value from the
    /// camera's own list. Only called from your press: a picked value in the
    /// controls, or Apply on a tip.
    @discardableResult
    func set(_ key: CoachControl.Key, to value: Int64) -> Bool {
        let (sent, note) = Self.send(key, to: value, link: link)
        if let note { cameraNote = note }
        return sent
    }

    /// Sends one exposure setting or white balance to the camera, after
    /// checking the camera lists the value and its mode lets it change.
    /// Shared by the live view coach and Photo Review; only called from a
    /// press. Returns whether it was sent (or already set), and what to say.
    static func send(_ key: CoachControl.Key, to value: Int64, link: CameraLink) -> (sent: Bool, note: String?) {
        guard link.isTethered else {
            return (false, "The camera isn't in Pentax control mode, so nothing was changed.")
        }
        guard let control = controls(of: link).first(where: { $0.key == key }),
              let option = control.options.first(where: { $0.value == value }) else {
            return (false, "\(key.name) can't be set to that: it isn't on the camera's list.")
        }
        guard control.changeable else {
            return (false, "The camera's current mode doesn't let \(key.lowerName) change from the Mac.")
        }
        guard value != control.current else { return (true, nil) }
        if key == .whiteBalance {
            guard link.writeProperty(control.code, value: value) else { return (false, nil) }
        } else {
            guard let exposure = link.controls.first(where: { $0.code == control.code }) else { return (false, nil) }
            link.set(exposure, to: value)
        }
        let label = key == .exposureComp ? option.label.replacingOccurrences(of: "-", with: "−") + " EV" : option.label
        return (true, "Sent \(key.lowerName) \(label) to the camera. The control shows what the camera reports back.")
    }

    /// Apply on a tip: sets its one suggested value, if it is still on the
    /// camera's list, and notes it in the session.
    func apply(_ tip: CoachTip) {
        guard let change = tip.change else { return }
        if let problem = CoachChanges.problem(applying: change, controls: controls) {
            cameraNote = "Nothing was changed: \(problem.description)."
            return
        }
        guard set(change.key, to: change.option.value) else { return }
        guard var s = session, let i = s.entries.firstIndex(where: { $0.id == tip.id }) else { return }
        s.entries[i].appliedAt = Date()
        session = s
        saveSession()
    }

    func applied(_ tipID: UUID) -> Bool {
        session?.entries.first { $0.id == tipID }?.appliedAt != nil
    }

    /// Whether Apply can set this tip's change now.
    func canApply(_ tip: CoachTip) -> Bool {
        guard let change = tip.change, link.isTethered else { return false }
        return CoachChanges.problem(applying: change, controls: controls) == nil
    }

    // MARK: Focus and Take Picture

    /// Where Take Picture's photos go (the camera keeps its own copy on the card).
    var photoFolder: URL { link.saveFolder }

    /// The camera is busy with a photo, so the buttons wait.
    var isTakingPicture: Bool { link.captureState != .idle }

    /// A focus button: positive steps farther, negative nearer. Only on your press.
    func focus(steps: Int) {
        guard link.isTethered else {
            shotNote = "The camera isn't in Pentax control mode, so focus didn't move."
            return
        }
        guard link.liveViewActive else {
            shotNote = "Focus moves need live view on."
            return
        }
        guard link.focus(steps: steps) else { return }
        shotNote = CoachText.focusMove(steps: steps) + ". The camera and lens need AF for this; in MF, turn the focus ring."
    }

    /// AF: the camera focuses without taking a photo. Only on your press.
    func autofocus() {
        guard link.isTethered else {
            shotNote = "The camera isn't in Pentax control mode, so it didn't focus."
            return
        }
        guard link.autofocus() else { return }
        shotNote = "Asked the camera to autofocus."
    }

    /// Take Picture: the one place the coach fires the shutter, only on your press.
    func takePicture() {
        guard link.isTethered else {
            shotNote = "The camera isn't in Pentax control mode, so no photo was taken."
            return
        }
        guard !isTakingPicture else { return }
        guard link.takePhoto(autofocus: autofocusOnShot) else { return }
        shotNote = autofocusOnShot ? "Taking a picture, with autofocus first…" : "Taking a picture…"
    }

    /// Called by the app for each photo saved from the camera.
    func photoSaved(_ url: URL) {
        lastPhoto = url
        shotNote = "Saved \(url.lastPathComponent) to \(FolderText.short(url.deletingLastPathComponent())). It's on the camera's card too."
    }

    func revealLastPhoto() {
        guard let lastPhoto else { return }
        NSWorkspace.shared.activateFileViewerSelecting([lastPhoto])
    }

    // MARK: History and ratings

    private func record(_ tip: CoachTip, readings: LiveReadings, settings: [String], thumbnail: Data?) {
        guard var s = session else { return }
        var entry = CoachSession.Entry(tip: tip, readings: readings, settings: settings)
        if let thumbnail { entry.thumbnail = try? history.saveThumbnail(thumbnail, for: s, tip: tip.id) }
        s.entries.append(entry)
        session = s
        saveSession()
    }

    /// Thumbs up (true), down (false), or neither (nil). Pressing the same
    /// thumb again takes the rating off.
    func rate(_ tipID: UUID, useful: Bool) {
        guard var s = session, let i = s.entries.firstIndex(where: { $0.id == tipID }) else { return }
        s.entries[i].useful = s.entries[i].useful == useful ? nil : useful
        session = s
        saveSession()
    }

    func rating(of tipID: UUID) -> Bool? {
        session?.entries.first { $0.id == tipID }?.useful
    }

    private func saveSession() {
        guard let session, !session.entries.isEmpty else { return }
        try? history.save(session)
    }

    func revealSessions() {
        try? FileManager.default.createDirectory(at: history.folder, withIntermediateDirectories: true)
        NSWorkspace.shared.activateFileViewerSelecting([history.folder])
    }
}

extension CoachControl.Key {
    /// "shutter speed", but "ISO", for the middle of a sentence.
    var lowerName: String { self == .iso ? name : name.lowercased() }
}

/// Carries a CGImage, which is never changed after it is made, into a background task.
struct ImageBox: @unchecked Sendable {
    let image: CGImage
    init(_ image: CGImage) { self.image = image }
}

/// The CoreGraphics and Vision half of the readings: the frame's RGBA bytes,
/// the horizon, the faces' eyes, and JPEGs for the model and the history.
/// The counting is in the Coach module, where the tests cover it.
enum FrameAnalyser {
    struct Result: Sendable {
        var readings: LiveReadings
        var signature: FrameSignature
        /// Nil when the eyes weren't looked for.
        var faces: [FaceEyes]?
    }

    /// `eyes` looks for faces in `image`; `eyesIn` looks in that picture
    /// instead, such as a photo's bigger preview.
    static func analyse(_ image: CGImage, previous: FrameSignature?, tilt: Bool, stars: Bool, eyes: Bool = false,
                        eyesIn: CGImage? = nil) -> Result? {
        let width = image.width, height = image.height
        // Live view frames are 720 × 480; refuse anything absurd.
        guard width > 2, height > 2, width * height <= 4_000_000, let rgba = rgbaBytes(image) else { return nil }
        let (readings, signature) = LiveAnalysis.analyse(rgba: rgba, width: width, height: height, previous: previous,
                                                         tiltDegrees: tilt ? horizon(image) : nil, stars: stars)
        return Result(readings: readings, signature: signature,
                      faces: eyes ? FaceEyesDetector.detect(eyesIn ?? image) : nil)
    }

    /// Degrees, positive when the right side of the horizon is lower. Vision
    /// gives the horizon's angle counterclockwise, so a horizon that drops to
    /// the right has a negative angle.
    static func horizon(_ image: CGImage) -> Double? {
        let request = VNDetectHorizonRequest()
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        guard (try? handler.perform([request])) != nil, let observation = request.results?.first else { return nil }
        return -Double(observation.angle) * 180 / .pi
    }

    static func rgbaBytes(_ image: CGImage) -> [UInt8]? {
        let width = image.width, height = image.height
        guard let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = bytes.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height,
                                          bitsPerComponent: 8, bytesPerRow: width * 4, space: space,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return drawn ? bytes : nil
    }

    /// A JPEG no longer than `longEdge` on its long side, made fresh from the
    /// pixels, so it carries none of the camera's metadata.
    static func jpeg(_ image: CGImage, longEdge: Int, quality: Double) -> Data? {
        var source = image
        let edge = max(image.width, image.height)
        if edge > longEdge, longEdge > 0 {
            let scale = Double(longEdge) / Double(edge)
            let w = max(1, Int(Double(image.width) * scale)), h = max(1, Int(Double(image.height) * scale))
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                          bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
            context.interpolationQuality = .high
            context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            guard let scaled = context.makeImage() else { return nil }
            source = scaled
        }
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, "public.jpeg" as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, source, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return data as Data
    }
}
