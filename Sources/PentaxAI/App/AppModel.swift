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
        case liveView, cameraReport, manualHelper, settings
        var id: String { rawValue }

        var title: String {
            switch self {
            case .liveView: return "Live View"
            case .cameraReport: return "Camera Report"
            case .manualHelper: return "Manual Helper"
            case .settings: return "Settings"
            }
        }

        /// The short line under the title in the sidebar.
        var caption: String {
            switch self {
            case .liveView: return "AI coaching"
            case .cameraReport: return "AI summaries"
            case .manualHelper: return "Ask the manual"
            case .settings: return "AI server, manuals"
            }
        }

        var icon: String {
            switch self {
            case .liveView: return "camera.viewfinder"
            case .cameraReport: return "doc.text.magnifyingglass"
            case .manualHelper: return "book"
            case .settings: return "gearshape"
            }
        }

        static let features: [Section] = [.liveView, .cameraReport, .manualHelper]
    }

    /// The pages under Live View, picked in the toolbar.
    enum LiveViewPage: String, CaseIterable, Identifiable {
        case coach, settingsCheck
        var id: String { rawValue }
        var title: String {
            switch self {
            case .coach: return "Coach"
            case .settingsCheck: return "Settings Check"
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
        case aiServer, manuals, thresholds
        var id: String { rawValue }
        var title: String {
            switch self {
            case .aiServer: return "AI Server"
            case .manuals: return "Manuals"
            case .thresholds: return "Thresholds"
            }
        }
    }

    // The section and the page in each are remembered between launches.
    // The app opens on Live View the first time.
    @Published var section: Section = AppModel.stored("nav.section", .liveView) {
        didSet { UserDefaults.standard.set(section.rawValue, forKey: "nav.section") }
    }
    @Published var liveViewPage: LiveViewPage = AppModel.stored("nav.liveViewPage", .coach) {
        didSet { UserDefaults.standard.set(liveViewPage.rawValue, forKey: "nav.liveViewPage") }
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
    private var started = false

    private init() {
        let settings = AISettingsStore()
        self.settings = settings
        status = AIStatusMonitor(settings: settings)

        // Photos the tools take are working files: they stay in this app's
        // cache. Photos you take with Take Picture in the live view coach are
        // your own, so they go to Pictures/PentaxAI.
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("PentaxAI", isDirectory: true)
        let pictures = FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask)[0]
        link = CameraLink(saveFolder: pictures.appendingPathComponent("PentaxAI", isDirectory: true),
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
        settingsCheck = SettingsCheckModel(helper: manualHelper, settings: settings)
        coach = CoachModel(link: link, helper: manualHelper, settings: settings)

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
        // Photos from Take Picture: the coach shows the last one's name.
        link.onPhotoSaved = { [weak self] url in
            self?.coach.photoSaved(url)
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
        link.start()
        status.start()
        manuals.start()
    }

    func revealLogs() {
        let logs = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Logs/PentaxAI", isDirectory: true)
        NSWorkspace.shared.activateFileViewerSelecting([logs])
    }
}
