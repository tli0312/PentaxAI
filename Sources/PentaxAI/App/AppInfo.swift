import AppKit

/// The app's version and build, as `scripts/build-app.sh` stamps them into
/// the app: the version from Resources/Info.plist, the build number (the
/// number of commits) and the commit it was built from, with "+" when the
/// folder had changes that weren't committed.
enum AppInfo {
    private static var info: [String: Any] { Bundle.main.infoDictionary ?? [:] }

    /// "0.12", or "dev" when run without the app bundle.
    static var version: String { info["CFBundleShortVersionString"] as? String ?? "dev" }

    /// "build 143, 65dee87", or "build 12" for a build not made by the script.
    static var buildText: String {
        let number = info["CFBundleVersion"] as? String ?? "0"
        guard let commit = info["PentaxAIBuildCommit"] as? String, !commit.isEmpty else { return "build \(number)" }
        return "build \(number), \(commit)"
    }

    /// "0.12 (build 143, 65dee87)", for the log.
    static var versionText: String { "\(version) (\(buildText))" }

    /// The standard About window, with the build in place of the plain build number.
    @MainActor
    static func showAbout() {
        NSApp.orderFrontStandardAboutPanel(options: [
            .applicationVersion: version,
            .version: buildText,
        ])
        NSApp.activate(ignoringOtherApps: true)
    }
}
