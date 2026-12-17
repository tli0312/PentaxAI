import AIClient
import Foundation

/// A PDF in the Manuals folder.
public struct FolderFile: Sendable, Equatable, Identifiable {
    public var id: String { name }
    public var name: String
    public var url: URL
    public var size: Int64
    /// Seconds since 1970, from the file's modification date.
    public var modified: Double

    public init(name: String, url: URL, size: Int64, modified: Double) {
        self.name = name
        self.url = url
        self.size = size
        self.modified = modified
    }
}

public enum ManualFolder {
    /// The PDFs directly in a folder, by name. Hidden files and partial
    /// downloads are left out.
    public static func scan(_ folder: URL) -> [FolderFile] {
        let keys: [URLResourceKey] = [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey]
        let urls = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys,
                                                                 options: [.skipsHiddenFiles])) ?? []
        return urls.compactMap { url -> FolderFile? in
            guard url.pathExtension.lowercased() == "pdf" else { return nil }
            let values = try? url.resourceValues(forKeys: Set(keys))
            guard values?.isRegularFile ?? false else { return nil }
            return FolderFile(name: url.lastPathComponent, url: url, size: Int64(values?.fileSize ?? 0),
                              modified: values?.contentModificationDate?.timeIntervalSince1970 ?? 0)
        }
        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}

/// A manual in the index.
public struct IndexedFile: Sendable, Equatable, Identifiable {
    public var id: String { name }
    public var name: String
    public var body: String
    public var size: Int64
    public var modified: Double
    public var pages: Int
    public var chunks: Int
    /// The embedding model its vectors came from; empty when it has none,
    /// so only keyword search finds it.
    public var embedModel: String
    public var indexedAt: Date

    public init(name: String, body: String, size: Int64, modified: Double, pages: Int, chunks: Int,
                embedModel: String, indexedAt: Date) {
        self.name = name
        self.body = body
        self.size = size
        self.modified = modified
        self.pages = pages
        self.chunks = chunks
        self.embedModel = embedModel
        self.indexedAt = indexedAt
    }

    public var hasMeaningSearch: Bool { !embedModel.isEmpty }

    /// Whether the file in the folder is the one that was indexed.
    public func matches(_ file: FolderFile) -> Bool {
        size == file.size && abs(modified - file.modified) < 1
    }
}

/// A chunk that search found.
public struct ManualHit: Sendable, Equatable, Identifiable {
    public var id: Int64
    public var fileName: String
    public var body: String
    /// The page in the PDF, from 1; the preview opens this one.
    public var page: Int
    /// The number printed on the page, when it was found.
    public var printed: Int?
    public var heading: String
    public var text: String

    public init(id: Int64, fileName: String, body: String, page: Int, printed: Int?, heading: String, text: String) {
        self.id = id
        self.fileName = fileName
        self.body = body
        self.page = page
        self.printed = printed
        self.heading = heading
        self.text = text
    }

    /// "p. 87", or "PDF p. 89" when the printed number isn't known.
    public var pageLabel: String { printed.map { "p. \($0)" } ?? "PDF p. \(page)" }
}

public struct ManualSearchResult: Sendable, Equatable {
    public var hits: [ManualHit]
    /// Whether meaning search (the embedding model) took part.
    public var usedMeaning: Bool
    /// Why meaning search didn't take part, when it should have.
    public var note: String?
}

/// Turns manual text into vectors with a search model: the one downloaded to
/// this Mac in the app, or a fake in tests.
public struct Embedder: Sendable {
    public let client: any EmbeddingAnswering
    public let model: String
    public static let batchSize = 32
    public static let timeout: TimeInterval = 60

    public init(client: any EmbeddingAnswering, model: String) {
        self.client = client
        self.model = model
    }

    /// Vectors for manual chunks, in batches, each scaled to length 1.
    public func passages(_ texts: [String], progress: (@Sendable (Int) -> Void)? = nil) async throws -> [[Float]] {
        var out: [[Float]] = []
        var start = 0
        while start < texts.count {
            try Task.checkCancellation()
            let end = min(texts.count, start + Self.batchSize)
            let vectors = try await client.embed(Array(texts[start..<end]), model: model, timeout: Self.timeout)
            out += vectors.map(Self.normalized)
            start = end
            progress?(end)
        }
        return out
    }

    /// The vector for a question. BGE models find passages better when a
    /// short question carries their search instruction.
    public func query(_ question: String) async throws -> [Float] {
        let vectors = try await client.embed([Self.queryText(question, model: model)], model: model, timeout: 15)
        guard let first = vectors.first else { throw AIError.badReply("no vector") }
        return Self.normalized(first)
    }

    public static func queryText(_ question: String, model: String) -> String {
        model.lowercased().contains("bge") ? "Represent this sentence for searching relevant passages: " + question : question
    }

    static func normalized(_ vector: [Double]) -> [Float] {
        let length = vector.reduce(0) { $0 + $1 * $1 }.squareRoot()
        guard length > 0 else { return vector.map { Float($0) } }
        return vector.map { Float($0 / length) }
    }
}

/// The search index of the Manuals folder, in one SQLite file on this Mac:
/// each chunk's text, its page, and its vector from the embedding model,
/// plus a full-text index (FTS5) that is exact on menu names. Search mixes
/// the two; with no embedding model, keyword search alone still works.
public actor ManualSearchIndex {
    public static let schemaVersion = "3"

    private let db: SQLiteDB
    /// FTS5 where this Mac's SQLite has it (macOS does), FTS4 otherwise.
    public let usesFTS5: Bool
    /// Vectors by body ("" for every body), read once and kept.
    private var vectorCache: [String: [(id: Int64, vector: [Float])]] = [:]

    /// Opens or creates the index. Pass ":memory:" for one that isn't saved.
    public init(path: String) throws {
        if path != ":memory:" {
            try FileManager.default.createDirectory(at: URL(fileURLWithPath: path).deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
        }
        let db = try SQLiteDB(path: path)
        usesFTS5 = try Self.setUp(db)
        self.db = db
    }

    private static func setUp(_ db: SQLiteDB) throws -> Bool {
        try db.execute("PRAGMA journal_mode=WAL")
        try db.execute("CREATE TABLE IF NOT EXISTS meta(key TEXT PRIMARY KEY, value TEXT NOT NULL)")
        let read = try db.prepare("SELECT value FROM meta WHERE key = ?")
        let schema = try read.rows([.text("schema")]) { $0.text(0) }.first
        var fts = try read.rows([.text("fts")]) { $0.text(0) }.first
        if schema != schemaVersion {
            // An index from another version is rebuilt from the PDFs.
            try db.execute("DROP TABLE IF EXISTS chunks_fts; DROP TABLE IF EXISTS chunks; DROP TABLE IF EXISTS files;")
            fts = nil
        }
        try db.execute("""
            CREATE TABLE IF NOT EXISTS files(
                id INTEGER PRIMARY KEY,
                name TEXT NOT NULL UNIQUE,
                body TEXT NOT NULL,
                size INTEGER NOT NULL,
                modified REAL NOT NULL,
                pages INTEGER NOT NULL,
                embed_model TEXT NOT NULL DEFAULT '',
                indexed_at REAL NOT NULL);
            CREATE TABLE IF NOT EXISTS chunks(
                id INTEGER PRIMARY KEY,
                file_id INTEGER NOT NULL,
                page INTEGER NOT NULL,
                printed INTEGER,
                heading TEXT NOT NULL,
                text TEXT NOT NULL,
                vector BLOB);
            CREATE INDEX IF NOT EXISTS chunks_by_file ON chunks(file_id);
            """)
        if fts == nil {
            try db.execute("DROP TABLE IF EXISTS chunks_fts")
            do {
                try db.execute("CREATE VIRTUAL TABLE chunks_fts USING fts5(heading, text, tokenize='porter unicode61 remove_diacritics 2')")
                fts = "fts5"
            } catch {
                try db.execute("CREATE VIRTUAL TABLE chunks_fts USING fts4(heading, text, tokenize=porter)")
                fts = "fts4"
            }
        }
        let write = try db.prepare("INSERT OR REPLACE INTO meta(key, value) VALUES(?, ?)")
        try write.run([.text("schema"), .text(schemaVersion)])
        try write.run([.text("fts"), .text(fts ?? "fts5")])
        return fts == "fts5"
    }

    // MARK: Files

    public func files() throws -> [IndexedFile] {
        let statement = try db.prepare("""
            SELECT f.name, f.body, f.size, f.modified, f.pages, f.embed_model, f.indexed_at,
                   (SELECT COUNT(*) FROM chunks c WHERE c.file_id = f.id)
            FROM files f ORDER BY f.name
            """)
        return try statement.rows { row in
            IndexedFile(name: row.text(0), body: row.text(1), size: row.int(2), modified: row.double(3),
                        pages: Int(row.int(4)), chunks: Int(row.int(7)), embedModel: row.text(5),
                        indexedAt: Date(timeIntervalSince1970: row.double(6)))
        }
    }

    /// Indexes a manual's pages, replacing whatever the index had for that
    /// file. When the embedding model doesn't answer, the chunks are still
    /// saved for keyword search, and `problem` says why there are no vectors.
    public func add(_ file: FolderFile, body: String, pages: [ManualPage], embedder: Embedder?,
                    progress: (@Sendable (Int, Int) -> Void)? = nil) async throws -> (chunks: Int, problem: String?) {
        let chunks = Chunker.chunks(of: pages)
        var vectors: [[Float]]?
        var problem: String?
        if let embedder, !chunks.isEmpty {
            do {
                let total = chunks.count
                vectors = try await embedder.passages(chunks.map(\.text)) { done in progress?(done, total) }
            } catch is CancellationError {
                throw CancellationError()
            } catch let error as AIError {
                problem = error.description
            } catch {
                problem = error.localizedDescription
            }
        }
        try replace(file, body: body, pages: pages.count, chunks: chunks, vectors: vectors,
                    embedModel: vectors == nil ? "" : embedder?.model ?? "")
        return (chunks.count, problem)
    }

    private func replace(_ file: FolderFile, body: String, pages: Int, chunks: [ManualChunk], vectors: [[Float]]?,
                         embedModel: String) throws {
        try db.transaction {
            try deleteFile(named: file.name)
            try db.prepare("""
                INSERT INTO files(name, body, size, modified, pages, embed_model, indexed_at) VALUES(?, ?, ?, ?, ?, ?, ?)
                """).run([.text(file.name), .text(body), .int(file.size), .double(file.modified), .int(Int64(pages)),
                          .text(embedModel), .double(Date().timeIntervalSince1970)])
            let fileID = db.lastInsertID
            let insertChunk = try db.prepare("""
                INSERT INTO chunks(file_id, page, printed, heading, text, vector) VALUES(?, ?, ?, ?, ?, ?)
                """)
            let insertText = try db.prepare("INSERT INTO chunks_fts(rowid, heading, text) VALUES(?, ?, ?)")
            for (i, chunk) in chunks.enumerated() {
                let vector: SQLValue = vectors.map { SQLValue.blob(Self.blob($0[i])) } ?? SQLValue.null
                try insertChunk.run([.int(fileID), .int(Int64(chunk.page)), chunk.printed.map { SQLValue.int(Int64($0)) } ?? SQLValue.null,
                                     .text(chunk.heading), .text(chunk.text), vector])
                let chunkID = db.lastInsertID
                try insertText.run([.int(chunkID), .text(chunk.heading), .text(chunk.text)])
            }
        }
        vectorCache = [:]
    }

    /// Gives an indexed manual vectors from a new embedding model, without
    /// reading the PDF again.
    public func reembed(_ fileName: String, embedder: Embedder, progress: (@Sendable (Int, Int) -> Void)? = nil) async throws {
        let select = try db.prepare("""
            SELECT c.id, c.text FROM chunks c JOIN files f ON f.id = c.file_id WHERE f.name = ? ORDER BY c.id
            """)
        let rows = try select.rows([.text(fileName)]) { (id: $0.int(0), text: $0.text(1)) }
        let total = rows.count
        let vectors = try await embedder.passages(rows.map { $0.text }) { done in progress?(done, total) }
        try db.transaction {
            let update = try db.prepare("UPDATE chunks SET vector = ? WHERE id = ?")
            for (row, vector) in zip(rows, vectors) {
                try update.run([.blob(Self.blob(vector)), .int(row.id)])
            }
            try db.prepare("UPDATE files SET embed_model = ? WHERE name = ?").run([.text(embedder.model), .text(fileName)])
        }
        vectorCache = [:]
    }

    public func remove(_ fileName: String) throws {
        try db.transaction { try deleteFile(named: fileName) }
        vectorCache = [:]
    }

    /// Changes which body a manual is for.
    public func setBody(_ body: String, for fileName: String) throws {
        try db.prepare("UPDATE files SET body = ? WHERE name = ?").run([.text(body), .text(fileName)])
        vectorCache = [:]
    }

    private func deleteFile(named name: String) throws {
        let file = "(SELECT id FROM files WHERE name = ?)"
        try db.prepare("DELETE FROM chunks_fts WHERE rowid IN (SELECT id FROM chunks WHERE file_id = \(file))").run([.text(name)])
        try db.prepare("DELETE FROM chunks WHERE file_id = \(file)").run([.text(name)])
        try db.prepare("DELETE FROM files WHERE name = ?").run([.text(name)])
    }

    // MARK: Search

    /// The chunks that best answer a question: meaning search and keyword
    /// search, each up to 20 results, merged by rank. `body` limits it to
    /// one camera's manuals; empty means every manual.
    public func search(_ question: String, body: String, embedder: Embedder?, limit: Int = 8) async throws -> ManualSearchResult {
        let keyword = try keywordSearch(question, body: body, limit: 20)
        var meaning: [Int64] = []
        var usedMeaning = false
        var note: String?
        if let embedder {
            let stored = try vectors(body: body, model: embedder.model)
            if stored.isEmpty {
                note = "These manuals aren't ready for search by meaning yet, so only keyword search was used. They get ready while the app indexes them."
            } else {
                do {
                    let q = try await embedder.query(question)
                    meaning = Self.nearest(q, in: stored, limit: 20)
                    usedMeaning = true
                } catch let error as AIError {
                    note = "Meaning search was skipped (\(error.description)), so only keyword search was used."
                }
            }
        }
        let ids = Self.fuse([meaning, keyword], limit: limit)
        return ManualSearchResult(hits: try hits(ids), usedMeaning: usedMeaning, note: note)
    }

    /// Chunk IDs from the full-text index, best first.
    public func keywordSearch(_ question: String, body: String, limit: Int) throws -> [Int64] {
        guard let query = FTSQuery.make(question) else { return [] }
        if usesFTS5 {
            let statement = try db.prepare("""
                SELECT c.id, bm25(chunks_fts, 2.0, 1.0) AS score
                FROM chunks_fts JOIN chunks c ON c.id = chunks_fts.rowid JOIN files f ON f.id = c.file_id
                WHERE chunks_fts MATCH ? AND (? = '' OR f.body = ? COLLATE NOCASE)
                ORDER BY score LIMIT ?
                """)
            return try statement.rows([.text(query), .text(body), .text(body), .int(Int64(limit))]) { $0.int(0) }
        }
        // FTS4 has no ranking of its own: rank by how many of the words a chunk holds.
        let statement = try db.prepare("""
            SELECT c.id, c.text FROM chunks_fts JOIN chunks c ON c.id = chunks_fts.rowid JOIN files f ON f.id = c.file_id
            WHERE chunks_fts MATCH ? AND (? = '' OR f.body = ? COLLATE NOCASE) LIMIT 400
            """)
        let words = FTSQuery.words(question)
        let found = try statement.rows([.text(query), .text(body), .text(body)]) { row -> (Int64, Int) in
            let text = row.text(1).lowercased()
            return (row.int(0), words.filter { text.contains($0) }.count)
        }
        return found.sorted { $0.1 > $1.1 || ($0.1 == $1.1 && $0.0 < $1.0) }.prefix(limit).map { $0.0 }
    }

    /// The stored vectors from one model. Vectors from another model are
    /// left out, even of the same length, since their numbers mean something else.
    private func vectors(body: String, model: String) throws -> [(id: Int64, vector: [Float])] {
        let key = model + "\n" + body.lowercased()
        if let cached = vectorCache[key] { return cached }
        let statement = try db.prepare("""
            SELECT c.id, c.vector FROM chunks c JOIN files f ON f.id = c.file_id
            WHERE c.vector IS NOT NULL AND f.embed_model = ? AND (? = '' OR f.body = ? COLLATE NOCASE)
            """)
        let rows = try statement.rows([.text(model), .text(body), .text(body)]) { row -> (id: Int64, vector: [Float]) in
            (row.int(0), Self.floats(row.blob(1) ?? Data()))
        }
        vectorCache[key] = rows
        return rows
    }

    /// The chunks themselves, in the order given.
    public func hits(_ ids: [Int64]) throws -> [ManualHit] {
        guard !ids.isEmpty else { return [] }
        let list = ids.map(String.init).joined(separator: ",")
        let statement = try db.prepare("""
            SELECT c.id, f.name, f.body, c.page, c.printed, c.heading, c.text
            FROM chunks c JOIN files f ON f.id = c.file_id WHERE c.id IN (\(list))
            """)
        let found = try statement.rows { row in
            ManualHit(id: row.int(0), fileName: row.text(1), body: row.text(2), page: Int(row.int(3)),
                      printed: row.isNull(4) ? nil : Int(row.int(4)), heading: row.text(5), text: row.text(6))
        }
        let byID = Dictionary(found.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return ids.compactMap { byID[$0] }
    }

    // MARK: Ranking

    /// The closest vectors to a question's, best first. Vectors of another
    /// length (from another model) are skipped.
    static func nearest(_ query: [Float], in stored: [(id: Int64, vector: [Float])], limit: Int) -> [Int64] {
        var scored: [(Int64, Float)] = []
        scored.reserveCapacity(stored.count)
        for item in stored where item.vector.count == query.count {
            var dot: Float = 0
            for i in 0..<query.count { dot += query[i] * item.vector[i] }
            scored.append((item.id, dot))
        }
        return scored.sorted { $0.1 > $1.1 }.prefix(limit).map { $0.0 }
    }

    /// Reciprocal rank fusion: each list gives 1/(60 + rank) to its
    /// results, so a chunk near the top of both lists wins.
    public static func fuse(_ lists: [[Int64]], k: Double = 60, limit: Int) -> [Int64] {
        var score: [Int64: Double] = [:]
        var firstSeen: [Int64: Int] = [:]
        var order = 0
        for list in lists {
            for (rank, id) in list.enumerated() {
                score[id, default: 0] += 1 / (k + Double(rank + 1))
                if firstSeen[id] == nil {
                    firstSeen[id] = order
                    order += 1
                }
            }
        }
        return score.keys.sorted {
            let a = score[$0]!, b = score[$1]!
            return a != b ? a > b : firstSeen[$0]! < firstSeen[$1]!
        }
        .prefix(limit).map { $0 }
    }

    static func blob(_ vector: [Float]) -> Data {
        vector.withUnsafeBufferPointer { Data(buffer: $0) }
    }

    static func floats(_ data: Data) -> [Float] {
        let count = data.count / MemoryLayout<Float>.size
        var out = [Float](repeating: 0, count: count)
        _ = out.withUnsafeMutableBytes { data.copyBytes(to: $0) }
        return out
    }
}

/// What the index needs to match the Manuals folder.
public struct IndexPlan: Sendable, Equatable {
    /// New or changed files: read and indexed from the start.
    public var toRead: [FolderFile]
    /// Unchanged files whose vectors came from another embedding model (or
    /// none): given new vectors without reading the PDF again.
    public var toReembed: [String]
    /// Files no longer in the folder.
    public var toRemove: [String]

    public var isEmpty: Bool { toRead.isEmpty && toReembed.isEmpty && toRemove.isEmpty }

    /// The work for a folder. `embedModel` is the embedding model in
    /// Settings, empty when there is none; switching it re-embeds everything.
    public static func make(folder: [FolderFile], indexed: [IndexedFile], embedModel: String) -> IndexPlan {
        let model = embedModel.trimmingCharacters(in: .whitespaces)
        var plan = IndexPlan(toRead: [], toReembed: [], toRemove: [])
        for file in folder {
            guard let known = indexed.first(where: { $0.name == file.name }), known.matches(file) else {
                plan.toRead.append(file)
                continue
            }
            if !model.isEmpty && known.embedModel != model && known.chunks > 0 {
                plan.toReembed.append(file.name)
            }
        }
        let names = Set(folder.map(\.name))
        plan.toRemove = indexed.map(\.name).filter { !names.contains($0) }
        return plan
    }
}
