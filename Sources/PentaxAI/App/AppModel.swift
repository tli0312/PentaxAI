import AppKit
import CameraKit
import Foundation
import PTPKit
import ToolKit

/// Everything the window shows: the camera link from the shared engine,
/// the AI server settings and status, and the reports.
@MainActor
final class AppModel: ObservableObject {
    static let shared = AppModel()

    /// The four sections in the sidebar. The first three are the main
    /// features; Settings sits apart at the bottom.
    enum Section: String, CaseIterable, Identifiable {
        // The AI Coach keeps the raw value "liveView" it had as Live View,
        // so the section remembered from 0.6 still opens.
        case aiCoach = "liveView", cameraReport, manualHelper, settings
        var id: String { rawValue }

        var title: String {
            switch self {
            case .aiCoach: return "AI Coach"
            case .cameraReport: return "Camera Report"
            case .manualHelper: return "Manual Helper"
            case .settings: return "Settings"
            }
        }

        /// The short line under the title in the sidebar.
        var caption: String {
            switch self {
            case .aiCoach: return "Live view, photo review"
            case .cameraReport: return "AI summaries"
            case .manualHelper: return "Ask the manual"
            case .settings: return "AI server, manuals, lenses"
            }
        }

        var icon: String {
            switch self {
            case .aiCoach: return "camera.viewfinder"
            case .cameraReport: return "doc.text.magnifyingglass"
            case .manualHelper: return "book"
            case .settings: return "gearshape"
            }
        }

        static let features: [Section] = [.aiCoach, .cameraReport, .manualHelper]
    }

    /// The tabs under AI Coach, picked in the toolbar. Settings Check, Lens
    /// Pick and Shoot Plan come last: they're used before a shoot, not
    /// during it.
    enum CoachPage: String, CaseIterable, Identifiable {
        // "coach" is the live view coach's raw value from 0.6, kept so the
        // tab remembered then still opens.
        case liveView = "coach", photoReview, settingsCheck, lensPick, shootPlan
        var id: String { rawValue }
        var title: String {
            switch self {
            case .liveView: return "Live View"
            case .photoReview: return "Photo Review"
            case .settingsCheck: return "Settings Check"
            case .lensPick: return "Lens Pick"
            case .shootPlan: return "Shoot Plan"
            }
        }
    }

    /// The reports under Camera Report, picked in the toolbar.
    enum ReportPage: String, CaseIterable, Identifiable {
        case hotPixels, fineTune, lensTest, starFocus, health
        var id: String { rawValue }
        var title: String {
            switch self {
            case .hotPixels: return "Hot Pixels"
            case .fineTune: return "AF Fine-Tune"
            case .lensTest: return "Lens Test"
            case .starFocus: return "Star Focus"
            case .health: return "Camera Health"
            }
        }
    }

    /// The pages under Settings, picked in the toolbar.
    enum SettingsPage: String, CaseIterable, Identifiable {
        case aiServer, manuals, thresholds, lenses
        var id: String { rawValue }
        var title: String {
            switch self {
            case .aiServer: return "AI Server"
            case .manuals: return "Manuals"
            case .thresholds: return "Thresholds"
            case .lenses: return "Lenses"
            }
        }
    }

    // The section and the page in each are remembered between launches.
    // The app opens on the AI Coach's Live View the first time.
    @Published var section: Section = AppModel.stored("nav.section", .aiCoach) {
        didSet { UserDefaults.standard.set(section.rawValue, forKey: "nav.section") }
    }
    @Published var coachPage: CoachPage = AppModel.stored("nav.liveViewPage", .liveView) {
        didSet { UserDefaults.standard.set(coachPage.rawValue, forKey: "nav.liveViewPage") }
    }
    @Published var reportPage: ReportPage = AppModel.stored("nav.reportPage", .hotPixels) {
        didSet { UserDefaults.standard.set(reportPage.rawValue, forKey: "nav.reportPage") }
    }
    @Published var settingsPage: SettingsPage = AppModel.stored("nav.settingsPage", .aiServer) {
        didSet { UserDefaults.standard.set(settingsPage.rawValue, forKey: "nav.settingsPage") }
    }

    nonisolated private static func stored<T: RawRepresentable>(_ key: String, _ fallback: T) -> T where T.RawValue == String {
        UserDefaults.standard.string(forKey: key).flatMap(T.init(rawValue:)) ?? fallback
    }

    /// Opens a page under Settings, such as AI Server from the toolbar's AI dot.
    func openSettings(_ page: SettingsPage) {
        settingsPage = page
        section = .settings
    }

    let settings: AISettingsStore
    let status: AIStatusMonitor
    let link: CameraLink
    let hotPixels: HotPixelReportModel
    let fineTune: RunReportModel
    let lensTest: RunReportModel
    let starFocus: RunReportModel
    let health: RunReportModel
    let manuals: ManualLibraryModel
    let manualHelper: ManualHelperModel
    let settingsCheck: SettingsCheckModel
    let coach: CoachModel
    let photoReview: PhotoReviewModel
    /// Your lenses (Settings > Lenses) and the lens on the camera.
    let lenses: LensLibraryModel
    let lensPick: LensPickModel
    let shootPlan: ShootPlanModel
    /// Where Take Picture saves photos. Photo Review opens it unless you
    /// pick another folder there.
    @Published private(set) var captureFolder: URL
    private var started = false

    /// Pictures/PentaxAI, until you choose another folder.
    static var defaultCaptureFolder: URL {
        FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("PentaxAI", isDirectory: true)
    }
    static let captureFolderKey = "Capture.folderPath"

    private init() {
        let settings = AISettingsStore()
        self.settings = settings
        status = AIStatusMonitor(settings: settings)

        // Photos the tools take are working files: they stay in this app's
        // cache. Photos you take with Take Picture in the live view coach are
        // your own, so they go to the capture folder: Pictures/PentaxAI
        // unless you chose another.
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("PentaxAI", isDirectory: true)
        let capture = UserDefaults.standard.string(forKey: Self.captureFolderKey)
            .flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0, isDirectory: true) } ?? Self.defaultCaptureFolder
        captureFolder = capture
        link = CameraLink(saveFolder: capture,
                          sideShotFolder: caches.appendingPathComponent("Tool Photos", isDirectory: true))
        hotPixels = HotPixelReportModel(settings: settings)
        hotPixels.link = link
        fineTune = RunReportModel(source: .fineTune, settings: settings)
        lensTest = RunReportModel(source: .lensTest, settings: settings)
        starFocus = RunReportModel(source: .starFocus, settings: settings)
        health = RunReportModel(source: .health, settings: settings)
        manuals = ManualLibraryModel(settings: settings)
        manualHelper = ManualHelperModel(library: manuals, settings: settings)
        manualHelper.link = link
        settingsCheck = SettingsCheckModel(helper: manualHelper, settings: settings, link: link)
        coach = CoachModel(link: link, helper: manualHelper, settings: settings)
        photoReview = PhotoReviewModel(link: link, helper: manualHelper, settings: settings, coach: coach,
                                       captureFolder: capture)
        lenses = LensLibraryModel(helper: manualHelper, link: link, captureFolder: capture)
        lensPick = LensPickModel(lenses: lenses, settings: settings, link: link)
        shootPlan = ShootPlanModel(lenses: lenses, settings: settings, link: link)

        link.onSideShot = { [weak self] kind, url in
            guard let self else { return }
            switch kind {
            case .darkFrame:
                self.hotPixels.arrived(url)
            default:
                break
            }
        }
        // Live view frames go to the coach, which shows them and works out
        // the readings. Live view only runs while the coach has it on.
        link.onLiveViewFrame = { [weak self] data in
            self?.coach.receive(data)
        }
        // Photos from Take Picture: the coach shows the last one's name,
        // and Photo Review lists it if it shows that folder.
        link.onPhotoSaved = { [weak self] url in
            self?.coach.photoSaved(url)
            self?.photoReview.photoSaved(url)
        }
        // A camera without its manual in the folder gets a download offer;
        // nothing downloads until you press Download.
        link.onConnected = { [weak self] summary in
            self?.manuals.cameraConnected(summary)
        }
    }

    func start() {
        guard !started else { return }
        started = true
        link.record("PentaxAI \(AppInfo.versionText)")
        link.start()
        status.start()
        manuals.start()
    }

    // MARK: Capture folder

    /// Whether the capture folder can change now: not while live view runs
    /// or a picture is on its way, since the camera link restarts for it.
    var canChangeCaptureFolder: Bool {
        !link.liveViewActive && link.captureState == .idle
    }

    func chooseCaptureFolder() {
        guard canChangeCaptureFolder else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = captureFolder
        panel.prompt = "Use Folder"
        panel.message = "Photos you take with Take Picture are saved here. Photo Review opens this folder."
        if panel.runModal() == .OK, let url = panel.url {
            setCaptureFolder(url)
        }
    }

    func useDefaultCaptureFolder() {
        setCaptureFolder(Self.defaultCaptureFolder)
    }

    /// The camera engine takes its save folder when it connects, so a
    /// connected camera is reconnected for the new folder to take effect.
    func setCaptureFolder(_ url: URL) {
        let url = url.standardizedFileURL
        guard url.path != captureFolder.standardizedFileURL.path, canChangeCaptureFolder else { return }
        captureFolder = url
        UserDefaults.standard.set(url.path == Self.defaultCaptureFolder.standardizedFileURL.path ? "" : url.path,
                                  forKey: Self.captureFolderKey)
        link.saveFolder = url
        link.record("Take Picture now saves to the folder chosen in PentaxAI")
        photoReview.captureFolderChanged(url)
        lenses.captureFolder = url
        if link.hasCamera { link.reconnect() }
    }

    func revealCaptureFolder() {
        try? FileManager.default.createDirectory(at: captureFolder, withIntermediateDirectories: true)
        NSWorkspace.shared.activateFileViewerSelecting([captureFolder])
    }

    /// The Review button after Take Picture: opens the photo in Photo Review.
    func reviewPhoto(_ url: URL) {
        photoReview.show(url)
        coachPage = .photoReview
        section = .aiCoach
    }

    func revealLogs() {
        let logs = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Logs/PentaxAI", isDirectory: true)
        NSWorkspace.shared.activateFileViewerSelecting([logs])
    }
}
