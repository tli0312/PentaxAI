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

    enum Screen: String, CaseIterable, Identifiable {
        case hotPixels = "Hot Pixel Report"
        case fineTune = "AF Fine-Tune Report"
        case lensTest = "Lens Test Report"
        case starFocus = "Star Focus Report"
        case health = "Camera Health Report"
        case manualHelper = "Manual Helper"
        case settingsCheck = "Settings Check"
        case liveViewCoach = "Live View Coach"
        case manuals = "Manuals"
        case aiServer = "AI Server"
        var id: String { rawValue }

        var icon: String {
            switch self {
            case .hotPixels: return "sparkles"
            case .fineTune: return "scope"
            case .lensTest: return "camera.aperture"
            case .starFocus: return "star"
            case .health: return "heart.text.square"
            case .manualHelper: return "book"
            case .settingsCheck: return "checklist"
            case .liveViewCoach: return "camera.viewfinder"
            case .manuals: return "books.vertical"
            case .aiServer: return "server.rack"
            }
        }
    }

    @Published var screen: Screen = .hotPixels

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
            .appendingPathComponent("Logs/PentaxUtility", isDirectory: true)
        NSWorkspace.shared.activateFileViewerSelecting([logs])
    }
}
