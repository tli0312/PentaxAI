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
        case aiServer = "AI Server"
        var id: String { rawValue }

        var icon: String {
            switch self {
            case .hotPixels: return "sparkles"
            case .fineTune: return "scope"
            case .lensTest: return "camera.aperture"
            case .starFocus: return "star"
            case .health: return "heart.text.square"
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
    private var started = false

    private init() {
        let settings = AISettingsStore()
        self.settings = settings
        status = AIStatusMonitor(settings: settings)

        // Photos the tools take are working files: they stay in this app's
        // cache, apart from your own photos.
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("PentaxAI", isDirectory: true)
        link = CameraLink(saveFolder: caches.appendingPathComponent("Photos", isDirectory: true),
                          sideShotFolder: caches.appendingPathComponent("Tool Photos", isDirectory: true))
        hotPixels = HotPixelReportModel(settings: settings)
        hotPixels.link = link
        fineTune = RunReportModel(source: .fineTune, settings: settings)
        lensTest = RunReportModel(source: .lensTest, settings: settings)
        starFocus = RunReportModel(source: .starFocus, settings: settings)
        health = RunReportModel(source: .health, settings: settings)

        link.onSideShot = { [weak self] kind, url in
            guard let self else { return }
            switch kind {
            case .darkFrame:
                self.hotPixels.arrived(url)
            default:
                break
            }
        }
    }

    func start() {
        guard !started else { return }
        started = true
        link.start()
        status.start()
    }

    func revealLogs() {
        let logs = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Logs/PentaxUtility", isDirectory: true)
        NSWorkspace.shared.activateFileViewerSelecting([logs])
    }
}
