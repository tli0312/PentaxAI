import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// A manual the app downloaded: where from, when and how big. Kept on this
/// Mac next to the app's other settings, never in the repository.
public struct DownloadRecord: Codable, Sendable, Equatable {
    public var fileName: String
    public var body: String
    public var url: String
    public var bytes: Int64
    public var pages: Int
    public var downloadedAt: Date

    public init(fileName: String, body: String, url: String, bytes: Int64, pages: Int, downloadedAt: Date) {
        self.fileName = fileName
        self.body = body
        self.url = url
        self.bytes = bytes
        self.pages = pages
        self.downloadedAt = downloadedAt
    }
}

public enum DownloadProblem: Error, Equatable, CustomStringConvertible {
    case notAllowed(DownloadPolicy.Problem)
    case movedAway(String)
    case http(Int)
    case notAPDF
    case tooSmall(Int64)
    case tooLarge(Int64)
    case unreadable
    case network(String)

    public var description: String {
        switch self {
        case .notAllowed(let problem):
            return problem.description
        case .movedAway(let host):
            return "The link now leads to \(host), which isn't one of Ricoh's sites, so nothing was saved."
        case .http(404), .http(410):
            return "Ricoh's site says that file isn't there any more. The link may have moved."
        case .http(let status):
            return "Ricoh's site answered with error \(status)."
        case .notAPDF:
            return "What came back isn't a PDF, so nothing was saved. The link may have moved."
        case .tooSmall(let bytes):
            return "The file is only \(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)), too small for a camera manual, so nothing was saved."
        case .tooLarge(let bytes):
            return "The file is \(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)), too large for a camera manual, so nothing was saved."
        case .unreadable:
            return "The PDF couldn't be opened, so nothing was saved."
        case .network(let detail):
            return "The download didn't finish (\(detail))."
        }
    }

    /// Whether opening Ricoh's manual page might help.
    public var linkMayHaveMoved: Bool {
        switch self {
        case .http, .notAPDF, .movedAway, .tooSmall: return true
        default: return false
        }
    }
}

/// Downloads a manual from Ricoh and saves it in the Manuals folder, only
/// after checking that it came from Ricoh over https, is a PDF, has a
/// sensible size, and opens.
public struct ManualDownloader: Sendable {
    /// A camera manual is a few megabytes at least, and well under this.
    public static let smallest: Int64 = 1_000_000
    public static let largest: Int64 = 300_000_000

    private let session: URLSession
    /// Returns the page count of a PDF, or nil when it doesn't open. The
    /// real one uses PDFKit; tests pass their own.
    private let pageCount: @Sendable (URL) -> Int?

    public init(session: URLSession = .shared, pageCount: @escaping @Sendable (URL) -> Int? = { PageReader.pageCount($0) }) {
        self.session = session
        self.pageCount = pageCount
    }

    public func download(_ entry: ManualDownload, into folder: URL) async throws -> DownloadRecord {
        let url: URL
        switch DownloadPolicy.check(entry.url) {
        case .success(let checked): url = checked
        case .failure(let problem): throw DownloadProblem.notAllowed(problem)
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 60
        let temporary: URL
        let response: URLResponse
        do {
            (temporary, response) = try await session.download(for: request)
        } catch let error as URLError {
            throw DownloadProblem.network(error.localizedDescription)
        } catch is CancellationError {
            throw DownloadProblem.network("cancelled")
        }
        defer { try? FileManager.default.removeItem(at: temporary) }

        // A redirect to somewhere that isn't Ricoh is refused.
        if let final = response.url, let host = final.host, final.scheme?.lowercased() != "https" || !DownloadPolicy.isRicoh(host: host) {
            throw DownloadProblem.movedAway(host)
        }
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw DownloadProblem.http(http.statusCode)
        }
        let attributes = (try? FileManager.default.attributesOfItem(atPath: temporary.path)) ?? [:]
        let bytes = (attributes[.size] as? NSNumber)?.int64Value ?? 0
        guard Self.startsAsPDF(temporary) else { throw DownloadProblem.notAPDF }
        if bytes < Self.smallest { throw DownloadProblem.tooSmall(bytes) }
        if bytes > Self.largest { throw DownloadProblem.tooLarge(bytes) }
        guard let pages = pageCount(temporary), pages > 0 else { throw DownloadProblem.unreadable }

        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let destination = folder.appendingPathComponent(entry.fileName)
        // Copy next to the destination first, then swap, so a failed copy
        // never leaves half a manual in the folder.
        let partial = folder.appendingPathComponent("." + entry.fileName + ".partial")
        try? FileManager.default.removeItem(at: partial)
        try FileManager.default.copyItem(at: temporary, to: partial)
        if FileManager.default.fileExists(atPath: destination.path) {
            _ = try FileManager.default.replaceItemAt(destination, withItemAt: partial)
        } else {
            try FileManager.default.moveItem(at: partial, to: destination)
        }
        return DownloadRecord(fileName: entry.fileName, body: entry.body, url: url.absoluteString, bytes: bytes,
                              pages: pages, downloadedAt: Date())
    }

    /// Whether a file starts with the PDF signature.
    static func startsAsPDF(_ url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        let head = (try? handle.read(upToCount: 1024)) ?? Data()
        // The signature may follow a few bytes of junk, which readers allow.
        return head.range(of: Data("%PDF-".utf8)) != nil
    }
}

/// Saved download records, one file in the app's support folder.
public struct DownloadRecords: Sendable {
    public let file: URL

    public init(file: URL) { self.file = file }

    public func load() -> [DownloadRecord] {
        guard let data = try? Data(contentsOf: file) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode([DownloadRecord].self, from: data)) ?? []
    }

    public func save(_ records: [DownloadRecord]) {
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(records) { try? data.write(to: file, options: .atomic) }
    }

    /// Adds or replaces the record for a file.
    public func add(_ record: DownloadRecord) {
        var records = load().filter { $0.fileName.caseInsensitiveCompare(record.fileName) != .orderedSame }
        records.append(record)
        save(records)
    }
}
