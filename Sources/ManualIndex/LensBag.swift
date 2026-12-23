import Foundation

/// A lens in your collection: one from the list, or one you added by hand.
public struct BagLens: Codable, Equatable, Sendable, Identifiable {
    /// The list's id for a listed lens, or "own-" and a UUID for one added by hand.
    public var id: String
    /// The list's id, or nil for a lens added by hand.
    public var catalogID: String?
    public var name: String
    public var details: LensDetails
    /// True once you've corrected the details: a list update then keeps yours.
    public var edited: Bool
    /// The "In my bag" toggle. A listed lens you edited keeps its details
    /// when you turn it off.
    public var inBag: Bool

    public init(id: String, catalogID: String?, name: String, details: LensDetails, edited: Bool = false, inBag: Bool = true) {
        self.id = id
        self.catalogID = catalogID
        self.name = name
        self.details = details
        self.edited = edited
        self.inBag = inBag
    }

    public var isOwn: Bool { catalogID == nil }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        catalogID = try c.decodeIfPresent(String.self, forKey: .catalogID)
        name = try c.decode(String.self, forKey: .name)
        details = try c.decodeIfPresent(LensDetails.self, forKey: .details) ?? LensNameParser.parse(name)
        edited = try c.decodeIfPresent(Bool.self, forKey: .edited) ?? false
        inBag = try c.decodeIfPresent(Bool.self, forKey: .inBag) ?? true
    }
}

/// A teleconverter you own, and the lenses it fits.
public struct Teleconverter: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var name: String
    /// How much it multiplies focal length and f-number, such as 1.4.
    public var factor: Double
    /// The ids of the lenses it fits.
    public var fits: [String]

    public init(id: String = "tc-" + UUID().uuidString, name: String? = nil, factor: Double = 1.4, fits: [String] = []) {
        self.id = id
        self.factor = factor
        self.name = name ?? "\(LensDetails.trim(factor))x teleconverter"
        self.fits = fits
    }

    /// Light lost, in stops: a 1.4x costs one, a 2x two.
    public var stopsLost: Double { 2 * log2(factor) }

    public func fitsLens(_ lensID: String) -> Bool { fits.contains(lensID) }
}

/// Your lens collection, with your adapters and teleconverters, as saved in
/// Lenses.json.
public struct LensBag: Codable, Equatable, Sendable {
    public static let currentVersion = 1

    public var version: Int
    public var lenses: [BagLens]
    public var teleconverters: [Teleconverter]
    /// Whether you own an M42 adapter. M42 lenses are offered only with it.
    public var m42Adapter: Bool

    public init(lenses: [BagLens] = [], teleconverters: [Teleconverter] = [], m42Adapter: Bool = false) {
        version = Self.currentVersion
        self.lenses = lenses
        self.teleconverters = teleconverters
        self.m42Adapter = m42Adapter
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decodeIfPresent(Int.self, forKey: .version) ?? Self.currentVersion
        lenses = try c.decodeIfPresent([BagLens].self, forKey: .lenses) ?? []
        teleconverters = try c.decodeIfPresent([Teleconverter].self, forKey: .teleconverters) ?? []
        m42Adapter = try c.decodeIfPresent(Bool.self, forKey: .m42Adapter) ?? false
    }

    /// The lenses toggled "In my bag".
    public var owned: [BagLens] { lenses.filter(\.inBag) }

    public var isEmpty: Bool { owned.isEmpty }

    public func lens(id: String) -> BagLens? { lenses.first { $0.id == id } }

    public func isInBag(_ catalogID: String) -> Bool { lens(id: catalogID)?.inBag ?? false }

    /// The "In my bag" toggle for a listed lens.
    public mutating func setInBag(_ lens: CatalogLens, _ on: Bool) {
        if let i = lenses.firstIndex(where: { $0.id == lens.id }) {
            if on || lenses[i].edited {
                lenses[i].inBag = on
            } else {
                lenses.remove(at: i)
                for t in teleconverters.indices { teleconverters[t].fits.removeAll { $0 == lens.id } }
            }
        } else if on {
            lenses.append(BagLens(id: lens.id, catalogID: lens.id, name: lens.name, details: lens.details))
        }
    }

    /// Adds a lens the list lacks. It goes straight into the bag.
    @discardableResult
    public mutating func addOwn(name: String, details: LensDetails) -> BagLens {
        let lens = BagLens(id: "own-" + UUID().uuidString, catalogID: nil,
                           name: name.trimmingCharacters(in: .whitespacesAndNewlines), details: details, edited: true)
        lenses.append(lens)
        return lens
    }

    /// Saves corrected details (and, for your own lenses, the name). A
    /// listed lens is marked edited so a list update keeps the details.
    public mutating func update(_ lens: BagLens) {
        var lens = lens
        if !lens.isOwn, let listed = LensCatalog.lens(id: lens.id) {
            lens.name = listed.name
            lens.edited = lens.details != listed.details
        } else {
            lens.edited = true
        }
        if let i = lenses.firstIndex(where: { $0.id == lens.id }) {
            lenses[i] = lens
        } else {
            lenses.append(lens)
        }
    }

    /// Puts a listed lens's details back to the list's.
    public mutating func resetToList(_ id: String) {
        guard let i = lenses.firstIndex(where: { $0.id == id }), let listed = LensCatalog.lens(id: id) else { return }
        lenses[i].details = listed.details
        lenses[i].name = listed.name
        lenses[i].edited = false
    }

    /// Removes a lens you added by hand, or forgets a listed lens's edits.
    public mutating func remove(_ id: String) {
        lenses.removeAll { $0.id == id }
        for t in teleconverters.indices { teleconverters[t].fits.removeAll { $0 == id } }
    }

    /// After the list changes: listed lenses you didn't edit take the list's
    /// name and details, so a fix to the list reaches them. Edited lenses and
    /// lenses no longer in the list keep what was saved.
    public mutating func refreshFromList() {
        for i in lenses.indices where !lenses[i].edited {
            guard let id = lenses[i].catalogID, let listed = LensCatalog.lens(id: id) else { continue }
            lenses[i].name = listed.name
            lenses[i].details = listed.details
        }
    }

    // MARK: Teleconverters

    @discardableResult
    public mutating func addTeleconverter(factor: Double = 1.4) -> Teleconverter {
        let tc = Teleconverter(factor: factor)
        teleconverters.append(tc)
        return tc
    }

    public mutating func removeTeleconverter(_ id: String) {
        teleconverters.removeAll { $0.id == id }
    }

    public mutating func setFits(_ tcID: String, lens lensID: String, _ on: Bool) {
        guard let i = teleconverters.firstIndex(where: { $0.id == tcID }) else { return }
        teleconverters[i].fits.removeAll { $0 == lensID }
        if on { teleconverters[i].fits.append(lensID) }
    }

    /// The owned lenses a lens kind code could mean: the K or M lenses for
    /// "K or M Lens", and so on. M42 lenses count only with the adapter.
    public func ownedLenses(of kind: LensKind) -> [BagLens] {
        if kind == .m42, !m42Adapter { return [] }
        return owned.filter { $0.details.kind == kind }
    }
}

/// Reads and writes Lenses.json.
public enum LensBagStore {
    public struct Loaded: Sendable {
        public var bag: LensBag
        /// Set when the file couldn't be read: it was kept beside the new one.
        public var note: String?
    }

    /// Reads the bag. A missing file is an empty bag. A damaged one is moved
    /// aside as "Lenses (damaged <date>).json", never deleted, and the bag
    /// starts empty.
    public static func load(_ url: URL, now: Date = Date()) -> Loaded {
        guard FileManager.default.fileExists(atPath: url.path) else { return Loaded(bag: LensBag(), note: nil) }
        do {
            var bag = try JSONDecoder().decode(LensBag.self, from: Data(contentsOf: url))
            bag.refreshFromList()
            return Loaded(bag: bag, note: nil)
        } catch {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
            let base = url.deletingPathExtension().lastPathComponent
            let aside = url.deletingLastPathComponent()
                .appendingPathComponent("\(base) (damaged \(formatter.string(from: now))).json")
            try? FileManager.default.moveItem(at: url, to: aside)
            return Loaded(bag: LensBag(),
                          note: "Your lens list couldn't be read, so it starts empty. The old file was kept as \(aside.lastPathComponent).")
        }
    }

    public static func save(_ bag: LensBag, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(bag).write(to: url, options: .atomic)
    }
}
