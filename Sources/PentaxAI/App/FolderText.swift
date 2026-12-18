import Foundation

/// Folders as the screen shows them: "~/Pictures/PentaxAI" for one in your
/// home folder, or the whole path for one elsewhere, such as a card.
enum FolderText {
    static func short(_ folder: URL) -> String {
        let path = folder.standardizedFileURL.path
        let home = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL.path
        if path == home { return "~" }
        if path.hasPrefix(home + "/") { return "~" + path.dropFirst(home.count) }
        return path
    }
}
