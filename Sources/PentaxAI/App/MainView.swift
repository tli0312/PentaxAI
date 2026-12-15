import AIClient
import SwiftUI
import ToolKit

struct MainView: View {
    @ObservedObject var app: AppModel
    @ObservedObject var link: CameraLink
    @ObservedObject var status: AIStatusMonitor

    var body: some View {
        NavigationSplitView {
            List(AppModel.Screen.allCases, selection: Binding<AppModel.Screen?>(get: { app.screen }, set: { if let s = $0 { app.screen = s } })) { screen in
                Label(screen.rawValue, systemImage: screen.icon).tag(screen)
            }
            .navigationSplitViewColumnWidth(min: 180, ideal: 200)
            .safeAreaInset(edge: .bottom) { cameraStatus }
        } detail: {
            switch app.screen {
            case .hotPixels:
                HotPixelReportView(model: app.hotPixels, link: link, settings: app.settings)
            case .fineTune:
                RunReportView(model: app.fineTune, settings: app.settings).id(AppModel.Screen.fineTune)
            case .lensTest:
                RunReportView(model: app.lensTest, settings: app.settings).id(AppModel.Screen.lensTest)
            case .starFocus:
                RunReportView(model: app.starFocus, settings: app.settings).id(AppModel.Screen.starFocus)
            case .health:
                RunReportView(model: app.health, settings: app.settings).id(AppModel.Screen.health)
            case .aiServer:
                AISettingsView(store: app.settings, status: status)
            }
        }
        .toolbar {
            ToolbarItem(placement: .automatic) {
                AIStatusDot(status: status) { app.screen = .aiServer }
            }
        }
        .alert("Camera", isPresented: Binding(get: { link.problem != nil }, set: { if !$0 { link.dismissProblem() } })) {
            Button("OK") { link.dismissProblem() }
        } message: {
            Text(link.problem ?? "")
        }
        .onChange(of: app.settings.revision) {
            Task { await status.checkNow() }
        }
    }

    private var cameraStatus: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(link.isTethered ? Color.green : (link.hasCamera ? Color.yellow : Color.secondary))
                .frame(width: 8, height: 8)
            Text(link.camera.map { "\($0.displayName): \(link.statusText)" } ?? link.statusText)
                .font(.caption)
                .lineLimit(2)
                .foregroundStyle(.secondary)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The toolbar dot: green online, yellow slow, red offline, grey not set up.
struct AIStatusDot: View {
    @ObservedObject var status: AIStatusMonitor
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            HStack(spacing: 6) {
                Circle().fill(color).frame(width: 9, height: 9)
                Text("AI").font(.caption.weight(.medium))
            }
        }
        .help(status.state.help)
    }

    private var color: Color {
        switch status.state {
        case .notSetUp: return .secondary
        case .checking: return .secondary.opacity(0.5)
        case .online: return .green
        case .slow: return .yellow
        case .offline: return .red
        }
    }
}
