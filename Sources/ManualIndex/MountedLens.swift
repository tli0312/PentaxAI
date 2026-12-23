import Foundation

/// Where in a body's status block the lens's two numbers are.
public struct LensOffsets: Codable, Equatable, Hashable, Sendable {
    /// The lens series (only its low four bits count).
    public var series: Int
    /// The lens model number.
    public var model: Int

    public init(series: Int, model: Int) {
        self.series = series
        self.model = model
    }

    public var text: String { "\(series) and \(model)" }
}

extension PentaxStatusBlock {
    /// The lens offsets built into the app: the K-1 and K-1 Mark II for now.
    /// Other bodies get theirs from the lens finder in Settings > Lenses
    /// until they're checked and built in.
    public static func builtInLensOffsets(body: String) -> LensOffsets? {
        isMapped(body: body) ? LensOffsets(series: Offset.lensSeries, model: Offset.lensModel) : nil
    }

    /// The lens code (series << 16 | model) at these offsets, or nil when the
    /// words there can't be a lens code.
    public static func lensCode(_ raw: [UInt8], offsets: LensOffsets) -> UInt32? {
        guard let s = u32(raw, offsets.series), let m = u32(raw, offsets.model), s <= 0xFF, m <= 0xFFFF else { return nil }
        return (s & 0x0F) << 16 | m
    }

    /// For a body whose block isn't mapped: the places the lens code could
    /// be, from two reads with a different lens mounted for each. A place
    /// counts when both reads give a code in the lens list and the codes
    /// differ. The K-1 keeps its series 12 bytes before the model; other
    /// bodies are tried with the two words 4 to 16 bytes apart.
    public static func lensCandidates(before: [UInt8], after: [UInt8]) -> [LensOffsets] {
        guard before.count == after.count, before.count >= 8 else { return [] }
        var out: [LensOffsets] = []
        var offset = 0
        while offset + 8 <= before.count {
            if !restless.contains(offset) {
                for gap in [12, 4, 8, 16] where offset + gap + 4 <= before.count && !restless.contains(offset + gap) {
                    let place = LensOffsets(series: offset, model: offset + gap)
                    guard let a = lensCode(before, offsets: place), let b = lensCode(after, offsets: place), a != b,
                          PentaxLenses.names[a] != nil, PentaxLenses.names[b] != nil,
                          // Both zero-model codes would be any small number pair.
                          a & 0xFFFF != 0 || b & 0xFFFF != 0 else { continue }
                    out.append(place)
                }
            }
            offset += 4
        }
        return out
    }
}

extension PentaxStatusBlock {
    /// The places in one read where the lens code is one of `codes`: the
    /// codes of a lens known from a photo taken just before. Codes with
    /// model 0 (the shared manual-lens codes) never count.
    public static func lensPlaces(in raw: [UInt8], codes: [UInt32]) -> [LensOffsets] {
        let wanted = Set(codes.filter { $0 & 0xFFFF != 0 })
        guard !wanted.isEmpty, raw.count >= 8 else { return [] }
        var out: [LensOffsets] = []
        var offset = 0
        while offset + 8 <= raw.count {
            if !restless.contains(offset) {
                for gap in [12, 4, 8, 16] where offset + gap + 4 <= raw.count && !restless.contains(offset + gap) {
                    let place = LensOffsets(series: offset, model: offset + gap)
                    if let code = lensCode(raw, offsets: place), wanted.contains(code) { out.append(place) }
                }
            }
            offset += 4
        }
        return out
    }
}

/// Learns where a body whose status block isn't mapped keeps its lens code,
/// from reads made while a photo just taken names the lens. A place is
/// trusted only once two different lenses were both found there, and it
/// was the only place left that matched every read.
public struct LensPlaceLearning: Codable, Equatable, Sendable {
    /// The places that matched every read so far.
    public var places: [LensOffsets] = []
    /// The lenses (list ids) those reads were made with.
    public var lenses: [String] = []

    public init() {}

    /// Adds a read made with `lens` on the camera. Returns the place once
    /// it's sure; until then, nil.
    public mutating func add(block: [UInt8], lens: CatalogLens) -> LensOffsets? {
        let found = PentaxStatusBlock.lensPlaces(in: block, codes: lens.codes)
        guard !found.isEmpty else { return nil }
        let kept = places.isEmpty ? found : places.filter { found.contains($0) }
        if kept.isEmpty {
            // Nothing in common with the earlier reads: start again from this one.
            places = found
            lenses = [lens.id]
            return nil
        }
        places = kept
        if !lenses.contains(lens.id) { lenses.append(lens.id) }
        return lenses.count >= 2 && places.count == 1 ? places[0] : nil
    }
}

/// The lens on the camera, matched to your bag.
public enum MountedLens: Sendable, Equatable {
    /// A lens in your bag.
    case inBag(BagLens, sharedCode: Bool)
    /// A listed lens you haven't marked as yours.
    case notInBag(CatalogLens)
    /// A manual lens of a kind you own several of: the app asks which.
    case askWhich(LensKind, [BagLens])
    /// A manual lens of a kind you own none of.
    case noneOfKind(LensKind)
    /// The camera reports no lens, or one the list doesn't name.
    case unknown(String)

    /// The listed lens this means, if any, for learning where a body keeps
    /// its lens code.
    public var catalogLens: CatalogLens? {
        switch self {
        case .inBag(let lens, _): return lens.catalogID.flatMap { LensCatalog.lens(id: $0) }
        case .notInBag(let listed): return listed
        default: return nil
        }
    }

    /// The bag lens this means, if any.
    public var bagLens: BagLens? {
        if case .inBag(let lens, _) = self { return lens }
        return nil
    }

    /// Plain words for the Lenses page and Lens Pick.
    public var text: String {
        switch self {
        case .inBag(let lens, let shared):
            return shared ? "\(lens.name) (another lens reports the same code, so it may be that one)" : lens.name
        case .notInBag(let lens):
            return "\(lens.name), not marked as yours yet"
        case .askWhich(let kind, _):
            return "A \(kind.name) lens: which one?"
        case .noneOfKind(let kind):
            switch kind {
            case .m42: return "No lens reported: an M42 lens on the adapter, or no lens"
            default: return "A \(kind.name) lens, and you have none in your bag. Add it by hand under Settings > Lenses."
            }
        case .unknown(let name):
            return name
        }
    }

    /// What the camera's lens code means for your bag. `remembered` is the
    /// manual lens you picked last time for this code, if any.
    public static func resolve(code: UInt32, bag: LensBag, remembered: String? = nil) -> MountedLens {
        switch LensCatalog.meaning(of: code) {
        case .lens(let listed):
            if let lens = bag.lens(id: listed.id), lens.inBag { return .inBag(lens, sharedCode: listed.sharedCode) }
            return .notInBag(listed)
        case .shared(let kind):
            let owned = bag.ownedLenses(of: kind)
            if owned.count == 1 { return .inBag(owned[0], sharedCode: false) }
            if let id = remembered, let lens = owned.first(where: { $0.id == id }) { return .inBag(lens, sharedCode: false) }
            if owned.isEmpty { return .noneOfKind(kind) }
            return .askWhich(kind, owned)
        case .unknown(let name):
            return .unknown(name)
        }
    }

    /// The lens a photo's EXIF names, matched to your bag: your own lenses by
    /// name first, then the list. Nil when the name matches nothing.
    public static func resolve(photoLens name: String, bag: LensBag) -> MountedLens? {
        let simple = LensCatalog.simplified(name)
        guard !simple.isEmpty else { return nil }
        if let own = bag.owned.first(where: { LensCatalog.simplified($0.name) == simple }) {
            return .inBag(own, sharedCode: false)
        }
        guard let listed = LensCatalog.match(name: name) else { return nil }
        if let lens = bag.lens(id: listed.id), lens.inBag { return .inBag(lens, sharedCode: false) }
        return .notInBag(listed)
    }
}
