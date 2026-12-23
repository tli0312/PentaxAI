import AppKit
import SwiftUI

@main
struct PentaxAIApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var app = AppModel.shared

    var body: some Scene {
        Window("PentaxAI", id: "main") {
            MainView(app: app, link: app.link, status: app.status, manuals: app.manuals)
                .task { app.start() }
        }
        .defaultSize(width: 1180, height: 860)
        .commands {
            // About shows the build too, so a test can name the exact build.
            CommandGroup(replacing: .appInfo) {
                Button("About PentaxAI") { AppInfo.showAbout() }
            }
            // Reconnect is left out for now: the camera engine can't let go
            // of the camera and take it again, so the camera's power switch
            // does both. It comes back once the engine can.
            CommandMenu("Camera") {
                Button("Show Log Files") { app.revealLogs() }
            }
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    /// Gives the camera back in its normal mode before quitting.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        MainActor.assumeIsolated {
            AppModel.shared.link.shutdown {
                NSApp.reply(toApplicationShouldTerminate: true)
            }
        }
        return .terminateLater
    }
}
