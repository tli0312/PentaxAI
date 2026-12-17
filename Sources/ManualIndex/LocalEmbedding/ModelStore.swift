import CryptoKit
import Foundation

/// One file of a downloadable model, with what it must be.
public struct LocalModelFile: Sendable, Equatable {
    public enum Check: Sendable, Equatable {
        /// The file's SHA-256, as Hugging Face lists it for large files.
        case sha256(String)
        /// Git's blob SHA-1, as Hugging Face lists it for small files.
        case gitBlob(String)
    }

    public var name: String
    public var bytes: Int64
    public var check: Check

    public init(name: String, bytes: Int64, check: Check) {
        self.name = name
        self.bytes = bytes
        self.check = check
    }
}

/// A model the app can download: where from, at which version, and the
/// exact files. Nothing else is fetched.
public struct LocalModelSpec: Sendable, Equatable {
    /// The model's name: its folder, and the name the index records with
    /// each manual's vectors.
    public var name: String
    /// Who made it, for Settings.
    public var maker: String
    public var licence: String
    /// The Hugging Face repository, such as "BAAI/bge-small-en-v1.5".
    public var repository: String
    /// The commit the files are fetched at, so they can't change under us.
    public var revision: String
    public var files: [LocalModelFile]

    public init(name: String, maker: String, licence: String, repository: String, revision: String, files: [LocalModelFile]) {
        self.name = name
        self.maker = maker
        self.licence = licence
        self.repository = repository
        self.revision = revision
        self.files = files
    }

    public var totalBytes: Int64 { files.reduce(0) { $0 + $1.bytes } }

    /// The model's page on Hugging Face.
    public var page: URL { URL(string: "https://huggingface.co/\(repository)")! }

    public func url(of file: LocalModelFile) -> URL {
        URL(string: "https://huggingface.co/\(repository)/resolve/\(revision)/\(file.name)")!
    }

    /// BAAI's bge-small-en-v1.5 (MIT): 384 numbers per vector, made for
    /// finding passages. Sizes and checksums are from Hugging Face's file
    /// list at this commit.
    public static let bgeSmall = LocalModelSpec(
        name: "bge-small-en-v1.5",
        maker: "BAAI",
        licence: "MIT",
        repository: "BAAI/bge-small-en-v1.5",
        revision: "5c38ec7c405ec4b44b94cc5a9bb96e735b38267a",
        files: [
            LocalModelFile(name: "config.json", bytes: 743,
                           check: .gitBlob("3992bf890728a92476c700e6e657fd696eb94160")),
            LocalModelFile(name: "vocab.txt", bytes: 231_508,
                           check: .gitBlob("fb140275c155a9c7c5a3b3e0e77a9e839594a938")),
            LocalModelFile(name: "model.safetensors", bytes: 133_466_304,
                           check: .sha256("3c9f31665447c8911517620762200d2245a2518d6e7208acc78cd9db317e21ad")),
        ])
}

public enum ModelDownloadProblem: Error, Equatable, CustomStringConvertible {
    case network(String)
    case http(Int)
    case movedAway(String)
    case wrongSize(file: String, expected: Int64, found: Int64)
    case wrongChecksum(file: String)
    case disk(String)
    case cancelled

    public var description: String {
        switch self {
        case .network(let detail):
            return "The download didn't finish (\(detail))."
        case .http(let status):
            return "Hugging Face answered with error \(status)."
        case .movedAway(let host):
            return "The download was sent on to \(host), which isn't Hugging Face, so nothing was saved."
        case .wrongSize(let file, let expected, let found):
            return "\(file) came back as \(found) bytes instead of \(expected), so nothing was saved."
        case .wrongChecksum(let file):
            return "\(file) isn't the published file (its checksum differs), so nothing was saved."
        case .disk(let detail):
            return "The model couldn't be saved on this Mac (\(detail))."
        case .cancelled:
            return "The download was cancelled."
        }
    }
}

/// Where a downloaded model lives on this Mac, and its download and delete.
/// Files go to a hidden folder first and move into place only when every
/// file has the published size and checksum.
public struct LocalModelStore: Sendable {
    public let spec: LocalModelSpec
    /// The models folder, such as ~/Library/Application Support/PentaxAI/Models.
    public let root: URL

    public init(root: URL, spec: LocalModelSpec = .bgeSmall) {
        self.root = root
        self.spec = spec
    }

    /// The model's own folder.
    public var folder: URL { root.appendingPathComponent(spec.name, isDirectory: true) }

    private var partialFolder: URL { root.appendingPathComponent("." + spec.name + ".partial", isDirectory: true) }

    /// Whether every file is there at its published size. The checksums were
    /// checked when it downloaded.
    public var isInstalled: Bool {
        spec.files.allSatisfy { Self.size(of: folder.appendingPathComponent($0.name)) == $0.bytes }
    }

    /// What the model's folder takes on disk.
    public var bytesOnDisk: Int64 {
        spec.files.reduce(0) { $0 + max(0, Self.size(of: folder.appendingPathComponent($1.name))) }
    }

    public func delete() throws {
        if FileManager.default.fileExists(atPath: folder.path) {
            try FileManager.default.removeItem(at: folder)
        }
        try? FileManager.default.removeItem(at: partialFolder)
    }

    /// Downloads every file, checks it and moves the model into place.
    /// `progress` hears the bytes done so far, of `spec.totalBytes`.
    public func download(configuration: URLSessionConfiguration = .default,
                         progress: @escaping @Sendable (Int64) -> Void = { _ in }) async throws {
        let manager = FileManager.default
        do {
            try? manager.removeItem(at: partialFolder)
            try manager.createDirectory(at: partialFolder, withIntermediateDirectories: true)
        } catch {
            throw ModelDownloadProblem.disk(error.localizedDescription)
        }
        do {
            var done: Int64 = 0
            for file in spec.files {
                try Task.checkCancellation()
                let before = done
                let temporary = try await FileDownload.fetch(spec.url(of: file), configuration: configuration,
                                                             isAllowed: { LocalModelStore.isAllowed($0) }) { written in
                    progress(before + min(written, file.bytes))
                }
                defer { try? manager.removeItem(at: temporary) }
                let found = Self.size(of: temporary)
                guard found == file.bytes else {
                    throw ModelDownloadProblem.wrongSize(file: file.name, expected: file.bytes, found: found)
                }
                guard try Self.passes(file.check, temporary, bytes: found) else {
                    throw ModelDownloadProblem.wrongChecksum(file: file.name)
                }
                do {
                    try manager.moveItem(at: temporary, to: partialFolder.appendingPathComponent(file.name))
                } catch {
                    throw ModelDownloadProblem.disk(error.localizedDescription)
                }
                done += file.bytes
                progress(done)
            }
            do {
                if manager.fileExists(atPath: folder.path) { try manager.removeItem(at: folder) }
                try manager.moveItem(at: partialFolder, to: folder)
            } catch {
                throw ModelDownloadProblem.disk(error.localizedDescription)
            }
        } catch {
            try? manager.removeItem(at: partialFolder)
            if error is CancellationError { throw ModelDownloadProblem.cancelled }
            throw error
        }
    }

    /// Only https from Hugging Face, whose large files come from its own
    /// download hosts.
    public static func isAllowed(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https", let host = url.host?.lowercased() else { return false }
        return ["huggingface.co", "hf.co"].contains { host == $0 || host.hasSuffix("." + $0) }
    }

    static func size(of url: URL) -> Int64 {
        let attributes = (try? FileManager.default.attributesOfItem(atPath: url.path)) ?? [:]
        return (attributes[.size] as? NSNumber)?.int64Value ?? -1
    }

    static func passes(_ check: LocalModelFile.Check, _ url: URL, bytes: Int64) throws -> Bool {
        switch check {
        case .sha256(let expected):
            var hasher = SHA256()
            try read(url) { hasher.update(data: $0) }
            return hex(hasher.finalize()) == expected.lowercased()
        case .gitBlob(let expected):
            var hasher = Insecure.SHA1()
            hasher.update(data: Data("blob \(bytes)\0".utf8))
            try read(url) { hasher.update(data: $0) }
            return hex(hasher.finalize()) == expected.lowercased()
        }
    }

    private static func read(_ url: URL, _ use: (Data) -> Void) throws {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty {
            use(chunk)
        }
    }

    private static func hex<D: Sequence>(_ digest: D) -> String where D.Element == UInt8 {
        digest.map { String(format: "%02x", $0) }.joined()
    }
}

/// One file's download, with progress, refusing redirects to other hosts.
/// The file is moved out of URLSession's temporary place before it's
/// deleted, and the caller removes it when done.
private final class FileDownload: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<URL, Error>?
    private var saved: URL?
    private var refusedHost: String?
    private var lastReported: Int64 = 0
    private let isAllowed: @Sendable (URL) -> Bool
    private let progress: @Sendable (Int64) -> Void

    private init(isAllowed: @escaping @Sendable (URL) -> Bool, progress: @escaping @Sendable (Int64) -> Void) {
        self.isAllowed = isAllowed
        self.progress = progress
    }

    static func fetch(_ url: URL, configuration: URLSessionConfiguration, isAllowed: @escaping @Sendable (URL) -> Bool,
                      progress: @escaping @Sendable (Int64) -> Void) async throws -> URL {
        guard isAllowed(url) else { throw ModelDownloadProblem.movedAway(url.host ?? url.absoluteString) }
        let delegate = FileDownload(isAllowed: isAllowed, progress: progress)
        let session = URLSession(configuration: configuration, delegate: delegate, delegateQueue: nil)
        // The session holds its delegate until it's told to finish.
        defer { session.finishTasksAndInvalidate() }
        var request = URLRequest(url: url)
        request.timeoutInterval = 60
        let task = session.downloadTask(with: request)
        try Task.checkCancellation()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<URL, Error>) in
                delegate.lock.lock()
                delegate.continuation = continuation
                delegate.lock.unlock()
                task.resume()
            }
        } onCancel: {
            task.cancel()
        }
    }

    private func finish(_ result: Result<URL, Error>) {
        lock.lock()
        let continuation = self.continuation
        self.continuation = nil
        lock.unlock()
        continuation?.resume(with: result)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        lock.lock()
        let report = totalBytesWritten - lastReported >= 1_000_000
        if report { lastReported = totalBytesWritten }
        lock.unlock()
        if report { progress(totalBytesWritten) }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        if let url = request.url, isAllowed(url) {
            completionHandler(request)
        } else {
            lock.lock()
            refusedHost = request.url?.host ?? "another site"
            lock.unlock()
            completionHandler(nil)
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        // Moved now: URLSession deletes its file when this returns.
        let kept = FileManager.default.temporaryDirectory.appendingPathComponent("PentaxAI-model-\(UUID().uuidString)")
        do {
            try FileManager.default.moveItem(at: location, to: kept)
            lock.lock()
            saved = kept
            lock.unlock()
        } catch {
            finish(.failure(ModelDownloadProblem.disk(error.localizedDescription)))
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        lock.lock()
        let saved = self.saved
        var refused = refusedHost
        lock.unlock()
        // Checked again at the end, in case the redirect check wasn't asked.
        if refused == nil, let final = task.currentRequest?.url, !isAllowed(final) {
            refused = final.host ?? "another site"
        }
        let status = (task.response as? HTTPURLResponse)?.statusCode ?? 200
        if let error {
            if let saved { try? FileManager.default.removeItem(at: saved) }
            if (error as? URLError)?.code == .cancelled {
                finish(.failure(ModelDownloadProblem.cancelled))
            } else {
                finish(.failure(ModelDownloadProblem.network(error.localizedDescription)))
            }
        } else if let refused {
            if let saved { try? FileManager.default.removeItem(at: saved) }
            finish(.failure(ModelDownloadProblem.movedAway(refused)))
        } else if !(200..<300).contains(status) {
            if let saved { try? FileManager.default.removeItem(at: saved) }
            finish(.failure(ModelDownloadProblem.http(status)))
        } else if let saved {
            finish(.success(saved))
        } else {
            finish(.failure(ModelDownloadProblem.network("no file came back")))
        }
    }
}
