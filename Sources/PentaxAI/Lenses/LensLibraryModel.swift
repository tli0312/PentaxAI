import Coach
import Combine
import Foundation
import ImageIO
import ManualIndex
import ToolKit

/// Your lens collection (Settings > Lenses) and the lens on the camera.
/// The collection is one file, Application Support/PentaxAI/Lenses.json.
/// The lens on the camera is read from the status block over USB where
/// its place is known (the K-1 and K-1 Mark II built in, other bodies once
/// the app has learned it from two photos with different lenses, or the lens
/// finder has found it), otherwise from the newest photo this camera took
/// since it connected. What was read is forgotten when the camera changes.
/// Nothing on the camera changes.
@MainActor
final class LensLibraryModel: ObservableObject {
    enum MakerFilter: String, CaseIterable, Identifiable {
        case all, pentax, others
        var id: String { rawValue }
        var title: String {
            switch self {
            case .all: return "All makers"
            case .pentax: return "Pentax"
            case .others: return "Third party"
            }
        }
    }

    enum FormatFilter: String, CaseIterable, Identifiable {
        case all, fullFrame, apsc
        var id: String { rawValue }
        var title: String {
            switch self {
            case .all: return "All formats"
            case .fullFrame: return "Full frame"
            case .apsc: return "APS-C"
            }
        }
    }

    /// The lens on the camera as last read.
    struct Mounted: Equatable {
        var lens: MountedLens
        /// The code the camera reported, or nil when it came from a photo.
        var code: UInt32?
        /// Where it came from, in words.
        var source: String
        var readAt: Date
    }

    /// Two status block reads, one per lens, for finding where an unmapped
    /// body keeps the lens code.
    struct Finder: Equatable {
        var body: String
        var first: [UInt8]
        var second: [UInt8]?
        var candidates: [LensOffsets] = []
    }

    @Published private(set) var bag: LensBag
    /// A problem reading or saving Lenses.json.
    @Published private(set) var note: String?
    @Published var search = ""
    @Published var maker: MakerFilter = .all
    @Published var format: FormatFilter = .all
    @Published var onlyInBag = false
    @Published private(set) var mounted: Mounted?
    @Published private(set) var readingMounted = false
    @Published private(set) var finder: Finder?
    @Published private(set) var finderNote: String?

    let helper: ManualHelperModel
    let link: CameraLink
    /// The folder Take Picture saves to: the newest photo there names the
    /// lens when the body's status block isn't mapped.
    var captureFolder: URL
    let url: URL

    private static let choiceKey = "Lenses.manualChoice"
    private static let offsetsKeyPrefix = "Lenses.statusBlockOffsets."
    private static let learningKeyPrefix = "Lenses.learning."
    /// When the camera on the link connected, so only photos it took since
    /// then can name its lens.
    private var connectedAt: Date?
    private var cancellables: Set<AnyCancellable> = []

    init(helper: ManualHelperModel, link: CameraLink, captureFolder: URL) {
        self.helper = helper
        self.link = link
        self.captureFolder = captureFolder
        url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("PentaxAI", isDirectory: true)
            .appendingPathComponent("Lenses.json")
        let loaded = LensBagStore.load(url)
        bag = loaded.bag
        note = loaded.note
        // A new camera, or none: what was read about the last one no longer holds.
        link.$camera
            .removeDuplicates()
            .sink { [weak self] summary in
                Task { @MainActor in self?.cameraChanged(connected: summary != nil) }
            }
            .store(in: &cancellables)
    }

    private func cameraChanged(connected: Bool) {
        mounted = nil
        finder = nil
        finderNote = nil
        connectedAt = connected ? Date() : nil
    }

    // MARK: The list

    /// The list rows the search and filters leave.
    var visible: [CatalogLens] {
        let words = search.lowercased().split(separator: " ").map(String.init)
        return LensCatalog.lenses.filter { lens in
            switch maker {
            case .all: break
            case .pentax: if !lens.isPentax { return false }
            case .others: if lens.isPentax { return false }
            }
            let shownFormat = bag.lens(id: lens.id)?.details.format ?? lens.details.format
            switch format {
            case .all: break
            case .fullFrame: if shownFormat != .fullFrame { return false }
            case .apsc: if shownFormat != .apsc { return false }
            }
            if onlyInBag, !bag.isInBag(lens.id) { return false }
            let name = lens.name.lowercased()
            return words.allSatisfy { name.contains($0) }
        }
    }

    func isInBag(_ lens: CatalogLens) -> Bool { bag.isInBag(lens.id) }

    /// The details a row shows: your edits if any, else the list's.
    func details(of lens: CatalogLens) -> LensDetails { bag.lens(id: lens.id)?.details ?? lens.details }

    func setInBag(_ lens: CatalogLens, _ on: Bool) {
        bag.setInBag(lens, on)
        changed()
    }

    func addOwn(name: String, details: LensDetails) {
        bag.addOwn(name: name, details: details)
        changed()
    }

    func update(_ lens: BagLens) {
        bag.update(lens)
        changed()
    }

    func resetToList(_ id: String) {
        bag.resetToList(id)
        changed()
    }

    func remove(_ id: String) {
        bag.remove(id)
        changed()
    }

    // MARK: Adapters and teleconverters

    func setM42Adapter(_ on: Bool) {
        bag.m42Adapter = on
        changed()
    }

    func addTeleconverter() {
        bag.addTeleconverter(factor: 1.4)
        changed()
    }

    func removeTeleconverter(_ id: String) {
        bag.removeTeleconverter(id)
        changed()
    }

    func setFactor(_ tcID: String, _ factor: Double) {
        guard let i = bag.teleconverters.firstIndex(where: { $0.id == tcID }) else { return }
        bag.teleconverters[i].factor = factor
        bag.teleconverters[i].name = "\(LensDetails.trim(factor))x teleconverter"
        changed()
    }

    func setFits(_ tcID: String, lens lensID: String, _ on: Bool) {
        bag.setFits(tcID, lens: lensID, on)
        changed()
    }

    /// The lenses a teleconverter can go on: K-mount lenses in your bag.
    var teleconverterLenses: [BagLens] { bag.owned.filter { $0.details.kind != .m42 } }

    private func changed() {
        do {
            try LensBagStore.save(bag, to: url)
            if note?.hasPrefix("Your lenses couldn't be saved") == true { note = nil }
        } catch {
            note = "Your lenses couldn't be saved: \(error.localizedDescription)"
        }
        // The lens on the camera may now be in the bag, or out of it.
        if let m = mounted, let code = m.code {
            mounted?.lens = MountedLens.resolve(code: code, bag: bag, remembered: rememberedChoice(for: code))
        }
    }

    // MARK: The lens on the camera

    var connectedBody: String? { helper.connectedBody }

    /// Where the connected body keeps its lens code: built in, or found
    /// with the lens finder on this Mac.
    func lensOffsets(for body: String) -> LensOffsets? {
        PentaxStatusBlock.builtInLensOffsets(body: body) ?? savedOffsets(for: body)
    }

    /// Whether the lens finder is worth showing: a body whose lens code has
    /// no known place.
    var finderNeeded: Bool {
        guard let body = connectedBody else { return false }
        return lensOffsets(for: body) == nil
    }

    /// The finder's offsets for a body other than the K-1, if any.
    var savedOffsetsForConnectedBody: LensOffsets? {
        guard let body = connectedBody, PentaxStatusBlock.builtInLensOffsets(body: body) == nil else { return nil }
        return savedOffsets(for: body)
    }

    /// The catalog id of the lens on the camera, for the list's badge.
    var mountedCatalogID: String? {
        guard let lens = mounted?.lens else { return nil }
        switch lens {
        case .inBag(let lens, _): return lens.catalogID
        case .notInBag(let listed): return listed.id
        default: return nil
        }
    }

    /// Reads which lens is on the camera.
    @discardableResult
    func readMounted() async -> Mounted? {
        guard link.isTethered else {
            mounted = nil
            return nil
        }
        readingMounted = true
        defer { readingMounted = false }
        lastBlock = nil
        if let snapshot = await helper.readCamera(for: "", always: true) {
            lastBlock = snapshot.statusBlock.isEmpty ? nil : snapshot.statusBlock
            if let offsets = lensOffsets(for: snapshot.body),
               let code = PentaxStatusBlock.lensCode(snapshot.statusBlock, offsets: offsets) {
                forgetChoiceUnless(code)
                mounted = Mounted(lens: MountedLens.resolve(code: code, bag: bag, remembered: rememberedChoice(for: code)),
                                  code: code, source: "Read from the \(snapshot.body) over USB", readAt: Date())
                return mounted
            }
        }
        // The status block doesn't say yet: a photo this camera took since it
        // connected may, and it teaches the app where the block keeps the lens.
        let body = connectedBody ?? ""
        if let found = newestPhotoFromThisCamera(body: body) {
            let (photo, name) = found
            let lens = MountedLens.resolve(photoLens: name, bag: bag) ?? .unknown(name)
            var source = "From \(photo.name), the newest photo this camera took."
            if let block = lastBlock, let listed = lens.catalogLens, learn(block: block, lens: listed, body: body) {
                source += " The app has now learned where the \(body) reports its lens, so from the next read it comes over USB."
            } else {
                source += " Take a photo with another lens too, and the app learns to read this body's lens over USB."
            }
            mounted = Mounted(lens: lens, code: nil, source: source, readAt: Date())
            return mounted
        }
        mounted = Mounted(lens: .unknown("Not known yet: the app can't read this body's lens over USB until it has learned where to look. Take a picture and the lens comes from the photo."),
                          code: nil, source: "", readAt: Date())
        return mounted
    }

    /// The status block from the last read, for learning the lens place.
    private var lastBlock: [UInt8]?

    /// The newest photo in the capture folder taken by this camera since it
    /// connected, with the lens name in its EXIF. An older photo, or one from
    /// another body, may show a lens that's no longer on the camera.
    private func newestPhotoFromThisCamera(body: String) -> (PhotoFile, String)? {
        guard let since = connectedAt?.addingTimeInterval(-2) else { return nil }
        for photo in PhotoFile.list(captureFolder).prefix(20) where photo.modified >= since {
            guard let exif = Self.exif(of: photo.url), let name = exif.lens?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !name.isEmpty else { continue }
            if let model = exif.model, !body.isEmpty, !ManualCatalog.sameBody(model, body) { continue }
            return (photo, name)
        }
        return nil
    }

    /// Adds a read to what the app has learned about this body's lens place.
    /// True when the place is now known and kept.
    private func learn(block: [UInt8], lens: CatalogLens, body: String) -> Bool {
        guard !body.isEmpty, PentaxStatusBlock.builtInLensOffsets(body: body) == nil, savedOffsets(for: body) == nil else { return false }
        let key = Self.learningKeyPrefix + Self.bodyKey(body)
        var learning = UserDefaults.standard.data(forKey: key)
            .flatMap { try? JSONDecoder().decode(LensPlaceLearning.self, from: $0) } ?? LensPlaceLearning()
        let place = learning.add(block: block, lens: lens)
        if let place {
            UserDefaults.standard.set([place.series, place.model], forKey: Self.offsetsKeyPrefix + Self.bodyKey(body))
            UserDefaults.standard.removeObject(forKey: key)
            link.record("Lens place learned from photos: \(body) keeps its lens code at status block offsets \(place.series) and \(place.model)")
            return true
        }
        if let data = try? JSONEncoder().encode(learning) { UserDefaults.standard.set(data, forKey: key) }
        link.record("Learning the \(body)'s lens place: \(learning.places.count) places match, after \(learning.lenses.count) lens(es)")
        return false
    }

    /// For a manual lens kind you own several of: which one is on the camera.
    /// Remembered until the camera reports another code.
    func chooseManual(_ lens: BagLens) {
        guard let code = mounted?.code ?? lens.details.kind.sharedCode else { return }
        let choice: [String: Any] = ["code": Int(code), "lens": lens.id]
        UserDefaults.standard.set(choice, forKey: Self.choiceKey)
        mounted?.lens = .inBag(lens, sharedCode: false)
    }

    private func rememberedChoice(for code: UInt32) -> String? {
        guard let saved = UserDefaults.standard.dictionary(forKey: Self.choiceKey),
              (saved["code"] as? Int) == Int(code) else { return nil }
        return saved["lens"] as? String
    }

    private func forgetChoiceUnless(_ code: UInt32) {
        if let saved = UserDefaults.standard.dictionary(forKey: Self.choiceKey), (saved["code"] as? Int) != Int(code) {
            UserDefaults.standard.removeObject(forKey: Self.choiceKey)
        }
    }

    /// A photo's EXIF.
    nonisolated static func exif(of url: URL) -> PhotoExif? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any] else { return nil }
        return PhotoExif(properties: properties)
    }

    // MARK: The lens finder

    private static func bodyKey(_ body: String) -> String {
        body.lowercased().filter { $0.isLetter || $0.isNumber }
    }

    private func savedOffsets(for body: String) -> LensOffsets? {
        guard let pair = UserDefaults.standard.array(forKey: Self.offsetsKeyPrefix + Self.bodyKey(body)) as? [Int],
              pair.count == 2 else { return nil }
        return LensOffsets(series: pair[0], model: pair[1])
    }

    /// The first read, with one lens on the camera.
    func finderReadFirst() async {
        finderNote = nil
        guard let snapshot = await helper.readCamera(for: "", always: true), !snapshot.statusBlock.isEmpty else {
            finderNote = "The camera's status block couldn't be read. Check that it's in Pentax control mode."
            return
        }
        finder = Finder(body: snapshot.body, first: snapshot.statusBlock)
    }

    /// The second read, after you've swapped to another autofocus lens.
    func finderReadSecond() async {
        guard var f = finder else { return }
        finderNote = nil
        guard let snapshot = await helper.readCamera(for: "", always: true), ManualCatalog.sameBody(snapshot.body, f.body),
              snapshot.statusBlock.count == f.first.count else {
            finderNote = "The second read didn't come from the same camera. Start again."
            finder = nil
            return
        }
        f.second = snapshot.statusBlock
        f.candidates = PentaxStatusBlock.lensCandidates(before: f.first, after: snapshot.statusBlock)
        finder = f
        if f.candidates.isEmpty {
            finderNote = "No place in the status block changed to a known lens. Check that both lenses are autofocus lenses from the list, then start again. Until then the lens comes from the newest photo."
        }
    }

    /// The lens names a candidate place gives for the two reads.
    func finderNames(_ offsets: LensOffsets) -> (first: String, second: String) {
        func name(_ raw: [UInt8]?) -> String {
            guard let raw, let code = PentaxStatusBlock.lensCode(raw, offsets: offsets) else { return "?" }
            switch LensCatalog.meaning(of: code) {
            case .lens(let lens): return lens.name
            case .shared(let kind): return kind.name
            case .unknown(let text): return text
            }
        }
        return (name(finder?.first), name(finder?.second))
    }

    /// Keeps the place for this body on this Mac, and reads the lens with it.
    func useFinderOffsets(_ offsets: LensOffsets) async {
        guard let f = finder else { return }
        UserDefaults.standard.set([offsets.series, offsets.model], forKey: Self.offsetsKeyPrefix + Self.bodyKey(f.body))
        link.record("Lens finder: \(f.body) keeps its lens code at status block offsets \(offsets.series) and \(offsets.model)")
        finder = nil
        await readMounted()
    }

    func cancelFinder() {
        finder = nil
        finderNote = nil
    }

    /// Forgets the finder's place for the connected body.
    func forgetSavedOffsets() async {
        guard let body = connectedBody else { return }
        UserDefaults.standard.removeObject(forKey: Self.offsetsKeyPrefix + Self.bodyKey(body))
        UserDefaults.standard.removeObject(forKey: Self.learningKeyPrefix + Self.bodyKey(body))
        await readMounted()
    }
}
