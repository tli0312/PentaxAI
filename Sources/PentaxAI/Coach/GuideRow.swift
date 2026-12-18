import AppKit
import Coach
import Foundation
import SwiftUI

extension CoachGuideLibrary {
    /// The app's guides: your copies in the support folder first, then the
    /// ones scripts/build-app.sh puts in the app, then, while developing
    /// with `swift run`, the project's own Resources/Guides.
    static var app: CoachGuideLibrary {
        let yours = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("PentaxAI/Guides", isDirectory: true)
        var builtIn: [URL] = []
        if let resources = Bundle.main.resourceURL {
            builtIn.append(resources.appendingPathComponent("Guides", isDirectory: true))
        }
        if let project = projectFolder() {
            builtIn.append(project.appendingPathComponent("Resources/Guides", isDirectory: true))
        }
        return CoachGuideLibrary(yours: yours, builtIn: builtIn)
    }

    /// This project's folder, found from where the app runs.
    private static func projectFolder() -> URL? {
        var dir = Bundle.main.bundleURL
        for _ in 0..<6 {
            dir = dir.deletingLastPathComponent()
            if FileManager.default.fileExists(atPath: dir.appendingPathComponent("Package.swift").path),
               FileManager.default.fileExists(atPath: dir.appendingPathComponent("Sources/Coach").path) {
                return dir
            }
        }
        return nil
    }
}

/// One line under the shooting choice when that kind of photography has a
/// guide: which copy the coach uses, Edit Guide to open your own copy in a
/// text editor, and Use Built-in to go back to the app's.
struct GuideRow: View {
    let mode: ShootingMode
    /// Bumped after a change, so the row reads the files again.
    @State private var changes = 0
    @State private var problem: String?

    var body: some View {
        let library = CoachGuideLibrary.app
        let _ = changes
        if library.hasGuide(for: mode) {
            HStack(spacing: 8) {
                Image(systemName: "text.book.closed").foregroundStyle(.secondary)
                // The label carries the file's version, such as "Studio guide v1, built in".
                Text((try? library.guide(for: mode))?.label
                     ?? (library.hasYourCopy(for: mode) ? "\(mode.name) guide, your copy" : "\(mode.name) guide, built in"))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    .help("The coach gets this guide with every \(mode.name) tip and review. Edits count from the next one on.")
                Button("Edit Guide") { edit(library) }
                    .controlSize(.small)
                    .help("Opens your own copy of the guide in a text editor, made from the built-in one the first time.")
                if library.hasYourCopy(for: mode) {
                    Button("Use Built-in") { useBuiltIn(library) }
                        .controlSize(.small)
                        .help("Moves your copy to the Trash, so the app's own guide is used again.")
                }
                if let problem {
                    Text(problem).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
        }
    }

    private func edit(_ library: CoachGuideLibrary) {
        do {
            let url = try library.makeYourCopy(for: mode)
            problem = nil
            changes += 1
            // TextEdit opens Markdown as plain text; any editor that owns .md files is fine too.
            let textEdit = URL(fileURLWithPath: "/System/Applications/TextEdit.app")
            if NSWorkspace.shared.urlForApplication(toOpen: url) != nil {
                NSWorkspace.shared.open(url)
            } else {
                NSWorkspace.shared.open([url], withApplicationAt: textEdit, configuration: NSWorkspace.OpenConfiguration(),
                                        completionHandler: nil)
            }
        } catch {
            problem = "Couldn't make your copy: \(error.localizedDescription)"
        }
    }

    private func useBuiltIn(_ library: CoachGuideLibrary) {
        do {
            try library.removeYourCopy(for: mode)
            problem = nil
        } catch {
            problem = "Couldn't move your copy to the Trash: \(error.localizedDescription)"
        }
        changes += 1
    }
}
