import Foundation

/// One manual the app can download: which body it's for, and Ricoh's
/// address for the PDF. The list is yours to edit in the Manuals screen, so
/// a new body or a moved link needs no code change.
public struct ManualDownload: Codable, Sendable, Equatable, Identifiable {
    public var id: UUID
    /// The body name the camera reports over USB, such as "K-1".
    public var body: String
    /// What the list shows, such as "K-1 operating manual".
    public var title: String
    /// Ricoh's address for the PDF. Only https addresses on Ricoh's own
    /// sites are downloaded (see DownloadPolicy).
    public var url: String
    /// About how big the file is, for the download offer. Optional.
    public var approxMB: Double?

    public init(id: UUID = UUID(), body: String, title: String, url: String, approxMB: Double? = nil) {
        self.id = id
        self.body = body
        self.title = title
        self.url = url
        self.approxMB = approxMB
    }

    /// The name the PDF gets in the Manuals folder, such as "K-1 manual.pdf".
    /// A second entry for the same body (a wireless guide) keeps the name of
    /// Ricoh's file after the body, so the two don't overwrite each other.
    public var fileName: String {
        let safeBody = ManualCatalog.safeFileName(body.isEmpty ? "Camera" : body)
        let last = URL(string: url)?.deletingPathExtension().lastPathComponent ?? ""
        if title.lowercased().contains("operating manual") || last.isEmpty {
            return "\(safeBody) manual.pdf"
        }
        return "\(safeBody) \(ManualCatalog.safeFileName(last)).pdf"
    }

    private enum CodingKeys: String, CodingKey {
        case id, body, title, url, approxMB
    }

    // Hand-edited files may leave fields out.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        body = try c.decodeIfPresent(String.self, forKey: .body) ?? ""
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        url = try c.decodeIfPresent(String.self, forKey: .url) ?? ""
        approxMB = try c.decodeIfPresent(Double.self, forKey: .approxMB)
    }
}

/// The download list. The app starts with the built-in list and saves your
/// edits on this Mac; nothing about it lives in a file in the repository
/// except these public addresses.
public struct ManualCatalog: Codable, Sendable, Equatable {
    public var version: Int
    public var downloads: [ManualDownload]

    public init(downloads: [ManualDownload]) {
        version = 1
        self.downloads = downloads
    }

    /// Ricoh's page that lists every manual, for when a link stops working.
    public static let ricohManualPage = URL(string: "https://www.ricoh-imaging.co.jp/english/support/download_manual.html")!

    /// The English operating manuals, checked against Ricoh's manual page on
    /// Dec 15, 2026. Ricoh's manuals are the launch editions; they aren't
    /// updated for later firmware.
    public static let builtIn = ManualCatalog(downloads: [
        ManualDownload(id: UUID(uuidString: "6B1F0C9E-0D1A-4F0E-9C1A-00000000000A")!, body: "KP",
                       title: "KP operating manual",
                       url: "https://www.ricoh-imaging.co.jp/english/support/man-pdf/kP.pdf", approxMB: 14.2),
        ManualDownload(id: UUID(uuidString: "6B1F0C9E-0D1A-4F0E-9C1A-00000000000B")!, body: "K-1",
                       title: "K-1 operating manual",
                       url: "https://www.ricoh-imaging.co.jp/english/support/man-pdf/k-1.pdf", approxMB: 14.1),
        ManualDownload(id: UUID(uuidString: "6B1F0C9E-0D1A-4F0E-9C1A-00000000000C")!, body: "K-1 Mark II",
                       title: "K-1 Mark II operating manual",
                       url: "https://www.ricoh-imaging.co.jp/english/support/man-pdf/k-1-2.pdf", approxMB: 13.6),
        ManualDownload(id: UUID(uuidString: "6B1F0C9E-0D1A-4F0E-9C1A-00000000000D")!, body: "K-3 Mark III",
                       title: "K-3 Mark III operating manual",
                       url: "https://www.ricoh-imaging.co.jp/english/support/man-pdf/k-3-3.pdf", approxMB: 17.1),
    ])

    /// The entries for a body, matched the way the camera names itself.
    public func entries(for body: String) -> [ManualDownload] {
        downloads.filter { ManualCatalog.sameBody($0.body, body) }
    }

    /// The entry whose file this is, if any.
    public func entry(forFileName name: String) -> ManualDownload? {
        downloads.first { $0.fileName.caseInsensitiveCompare(name) == .orderedSame }
    }

    /// Whether two body names mean the same camera: "PENTAX K-1" and "K-1"
    /// do, "K-1" and "K-1 Mark II" don't.
    public static func sameBody(_ a: String, _ b: String) -> Bool {
        normalized(a) == normalized(b) && !normalized(a).isEmpty
    }

    static func normalized(_ name: String) -> String {
        var text = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if text.hasPrefix("pentax ") { text = String(text.dropFirst("pentax ".count)) }
        return text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    static func safeFileName(_ text: String) -> String {
        let allowed = text.map { $0.isLetter || $0.isNumber || $0 == "-" || $0 == " " || $0 == "_" || $0 == "." ? $0 : "_" }
        return String(allowed).trimmingCharacters(in: .whitespaces)
    }

    // MARK: Saving

    public func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(self)
    }

    public static func decode(_ data: Data) throws -> ManualCatalog {
        try JSONDecoder().decode(ManualCatalog.self, from: data)
    }

    private enum CodingKeys: String, CodingKey {
        case version, downloads
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decodeIfPresent(Int.self, forKey: .version) ?? 1
        downloads = try c.decodeIfPresent([ManualDownload].self, forKey: .downloads) ?? []
    }
}

/// Where manuals may be downloaded from: Ricoh's own sites, over https.
public enum DownloadPolicy {
    public static let ricohDomains = ["ricoh-imaging.co.jp", "ricoh-imaging.com", "ricoh-imaging.eu", "ricoh.com", "ricoh.co.jp"]

    public enum Problem: Error, Equatable, CustomStringConvertible {
        case notAURL
        case notHTTPS
        case notRicoh(String)

        public var description: String {
            switch self {
            case .notAURL: return "The link isn't a web address."
            case .notHTTPS: return "The link must start with https://."
            case .notRicoh(let host): return "\(host) isn't one of Ricoh's sites, so the app won't download from it."
            }
        }
    }

    public static func check(_ text: String) -> Result<URL, Problem> {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed), let scheme = url.scheme?.lowercased(),
              let host = url.host?.lowercased(), !host.isEmpty else { return .failure(.notAURL) }
        guard scheme == "https" else { return .failure(.notHTTPS) }
        guard isRicoh(host: host) else { return .failure(.notRicoh(host)) }
        return .success(url)
    }

    public static func isRicoh(host: String) -> Bool {
        let h = host.lowercased()
        return ricohDomains.contains { h == $0 || h.hasSuffix("." + $0) }
    }
}
