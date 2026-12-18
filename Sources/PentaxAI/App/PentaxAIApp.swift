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
            CommandMenu("Camera") {
                Button("Reconnect") { app.link.reconnect() }
                    .keyboardShortcut("r")
                    .disabled(!app.link.hasCamera)
                Button("Disconnect") { app.link.disconnect() }
                    .disabled(!app.link.hasCamera)
                Divider()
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
