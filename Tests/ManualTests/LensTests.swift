import Foundation
import ManualIndex

/// A listed lens by its exact name, for the tests.
func listedLens(_ name: String) -> CatalogLens {
    guard let lens = LensCatalog.lenses.first(where: { $0.name == name }) else {
        fatalError("\(name) isn't in the lens list")
    }
    return lens
}

final class LensCatalogTests: XCTestCase {
    func testEveryListedLensParses() {
        let lenses = LensCatalog.lenses
        // 265 entries in ExifTool 3.65: 218 codes make 189 K-mount lenses;
        // the other 47 are 645, Q and GR lenses and codes that name no one lens.
        XCTAssertEqual(lenses.count, 189)
        XCTAssertEqual(lenses.reduce(0) { $0 + $1.codes.count }, 218)
        XCTAssertEqual(LensCatalog.hidden.count, 47)
        XCTAssertEqual(Set(lenses.map(\.id)).count, lenses.count, "every lens has its own id")
        for lens in lenses {
            let d = lens.details
            XCTAssertTrue(d.focalMin != nil, "\(lens.name): no focal length")
            XCTAssertTrue(d.apertureWide != nil, "\(lens.name): no aperture")
            XCTAssertTrue(d.format != .unknown, "\(lens.name): no format")
            XCTAssertTrue((d.focalMax ?? 0) >= (d.focalMin ?? 0), "\(lens.name): focal range backwards")
            XCTAssertTrue((d.apertureWideLong ?? 0) >= (d.apertureWide ?? 0), "\(lens.name): aperture range backwards")
            XCTAssertFalse(lens.name.contains("645"), lens.name)
            XCTAssertFalse(lens.name.contains(" or "), lens.name)
            XCTAssertFalse(lens.name.contains("SDM unused"), lens.name)
        }
        let hiddenNames = LensCatalog.hidden.map { $0.name }
        for name in ["K or M Lens", "A Series Lens", "M-42 or No Lens", "Sigma Lens (3 255)", "Tamron Lens (4 45)",
                     "smc PENTAX-FA 645 75mm F2.8", "01 Standard Prime 8.5mm F1.9", "smc PENTAX-F 1.7X AF ADAPTER"] {
            XCTAssertTrue(hiddenNames.contains(name), "\(name) should be hidden")
        }
        // Pentax lenses come first.
        XCTAssertTrue(lenses.first?.isPentax == true)
    }

    func testNamedLensesGiveTheirDetails() {
        struct Expected {
            var name: String
            var focal: (Double, Double)
            var aperture: (Double, Double)
            var format: LensFormat
            var macro = false
            var sealed = false
            var fisheye = false
            var kind: LensKind = .autofocus
        }
        let cases: [Expected] = [
            Expected(name: "HD PENTAX-DA 16-85mm F3.5-5.6 ED DC WR", focal: (16, 85), aperture: (3.5, 5.6), format: .apsc, sealed: true),
            // On a Pentax lens DC is the motor, not the format.
            Expected(name: "HD PENTAX-D FA 150-450mm F4.5-5.6 ED DC AW", focal: (150, 450), aperture: (4.5, 5.6), format: .fullFrame, sealed: true),
            Expected(name: "HD PENTAX-D FA* 70-200mm F2.8 ED DC AW", focal: (70, 200), aperture: (2.8, 2.8), format: .fullFrame, sealed: true),
            Expected(name: "smc PENTAX-D FA 100mm F2.8 Macro", focal: (100, 100), aperture: (2.8, 2.8), format: .fullFrame, macro: true),
            Expected(name: "smc PENTAX-D FA Macro 100mm F2.8 WR", focal: (100, 100), aperture: (2.8, 2.8), format: .fullFrame, macro: true, sealed: true),
            // A zoom that says Macro only focuses close.
            Expected(name: "Tamron AF 70-300mm F4-5.6 LD Macro 1:2", focal: (70, 300), aperture: (4, 5.6), format: .fullFrame),
            Expected(name: "Sigma 17-70mm F2.8-4.0 DC Macro OS HSM", focal: (17, 70), aperture: (2.8, 4), format: .apsc),
            Expected(name: "Sigma 30mm F1.4 DC HSM | A", focal: (30, 30), aperture: (1.4, 1.4), format: .apsc),
            Expected(name: "Sigma 35mm F1.4 DG HSM", focal: (35, 35), aperture: (1.4, 1.4), format: .fullFrame),
            Expected(name: "Sigma 4.5mm F2.8 EX DC Fisheye", focal: (4.5, 4.5), aperture: (2.8, 2.8), format: .apsc, fisheye: true),
            Expected(name: "Tamron SP AF 17-50mm F2.8 XR Di II", focal: (17, 50), aperture: (2.8, 2.8), format: .apsc),
            Expected(name: "Tamron AF 17-50mm F2.8 XR Di-II LD (Model A16)", focal: (17, 50), aperture: (2.8, 2.8), format: .apsc),
            Expected(name: "Tamron SP AF 28-75mm F2.8 XR Di LD Aspherical [IF] Macro", focal: (28, 75), aperture: (2.8, 2.8), format: .fullFrame),
            Expected(name: "Samsung/Schneider D-XENON 100mm F2.8 Macro", focal: (100, 100), aperture: (2.8, 2.8), format: .fullFrame, macro: true),
            Expected(name: "Samsung/Schneider D-XENON 18-55mm F3.5-5.6", focal: (18, 55), aperture: (3.5, 5.6), format: .apsc),
            Expected(name: "smc PENTAX-FA 28-70mm F4 AL", focal: (28, 70), aperture: (4, 4), format: .fullFrame),
            Expected(name: "HD PENTAX DA* 16-50mm F2.8 ED PLM AW", focal: (16, 50), aperture: (2.8, 2.8), format: .apsc, sealed: true),
            Expected(name: "smc PENTAX-DA FISH-EYE 10-17mm F3.5-4.5 ED[IF]", focal: (10, 17), aperture: (3.5, 4.5), format: .apsc, fisheye: true),
            Expected(name: "smc PENTAX-F* 300mm F4.5 ED[IF]", focal: (300, 300), aperture: (4.5, 4.5), format: .fullFrame),
            Expected(name: "HD PENTAX-FA 43mm F1.9 Limited", focal: (43, 43), aperture: (1.9, 1.9), format: .fullFrame),
            Expected(name: "smc PENTAX-DA 40mm F2.8 XS", focal: (40, 40), aperture: (2.8, 2.8), format: .apsc),
            Expected(name: "smc PENTAX-FA J 18-35mm F4-5.6 AL", focal: (18, 35), aperture: (4, 5.6), format: .fullFrame),
            Expected(name: "Irix 15mm F2.4", focal: (15, 15), aperture: (2.4, 2.4), format: .fullFrame, kind: .manualWithContacts),
        ]
        for c in cases {
            let d = listedLens(c.name).details
            XCTAssertEqual(d.focalMin, c.focal.0, c.name)
            XCTAssertEqual(d.focalMax, c.focal.1, c.name)
            XCTAssertEqual(d.apertureWide, c.aperture.0, c.name)
            XCTAssertEqual(d.apertureWideLong, c.aperture.1, c.name)
            XCTAssertEqual(d.format, c.format, c.name)
            XCTAssertEqual(d.macro, c.macro, c.name)
            XCTAssertEqual(d.sealed, c.sealed, c.name)
            XCTAssertEqual(d.fisheye, c.fisheye, c.name)
            XCTAssertEqual(d.kind, c.kind, c.name)
        }
        // A name typed by hand parses too, leaving the format to you.
        let typed = LensNameParser.parse("SMC Takumar 50mm F1.4")
        XCTAssertEqual(typed.focalMin, 50)
        XCTAssertEqual(typed.apertureWide, 1.4)
        XCTAssertEqual(typed.format, .unknown)
        XCTAssertEqual(typed.summary, "50mm · F1.4")
        XCTAssertEqual(listedLens("HD PENTAX-DA 16-85mm F3.5-5.6 ED DC WR").details.summary,
                       "16-85mm · F3.5-5.6 · APS-C · weather sealed")
    }

    func testSharedAndGenericCodes() {
        XCTAssertEqual(LensCatalog.meaning(of: 0x010000), .shared(.kOrM))
        XCTAssertEqual(LensCatalog.meaning(of: 0x020000), .shared(.aSeries))
        XCTAssertEqual(LensCatalog.meaning(of: 0x000000), .shared(.m42))
        XCTAssertEqual(LensCatalog.meaning(of: 0x0300FF), .unknown("Sigma Lens (3 255)"))
        XCTAssertEqual(LensCatalog.meaning(of: 0x09ABCD), .unknown("Lens code 9 43981"))
        // A code two lenses share is listed under its first lens, marked.
        guard case .lens(let shared) = LensCatalog.meaning(of: 0x030017) else { return XCTFail("0x030017") }
        XCTAssertEqual(shared.name, "smc PENTAX-F 100-300mm F4.5-5.6")
        XCTAssertTrue(shared.sharedCode)
        // A lens that reports two codes is one row.
        guard case .lens(let star) = LensCatalog.meaning(of: 0x0700E2) else { return XCTFail("0x0700E2") }
        XCTAssertEqual(star.name, "smc PENTAX-DA* 55mm F1.4 SDM")
        XCTAssertEqual(star.codes, [0x0700E2, 0x0800E2])
        XCTAssertFalse(star.sharedCode)
        XCTAssertEqual(LensCatalog.lens(id: star.id), star)
    }

    func testPhotoNamesMatchListRows() {
        XCTAssertEqual(LensCatalog.match(name: "HD PENTAX-D FA 24-70mm F2.8 ED SDM WR")?.name, "HD PENTAX-D FA 24-70mm F2.8 ED SDM WR")
        // Without "smc", in another case, or with the old SDM note.
        XCTAssertEqual(LensCatalog.match(name: "PENTAX-DA 35mm F2.4 AL")?.name, "smc PENTAX-DA 35mm F2.4 AL")
        XCTAssertEqual(LensCatalog.match(name: "smc PENTAX-DA* 55mm F1.4 SDM (SDM unused)")?.name, "smc PENTAX-DA* 55mm F1.4 SDM")
        // Same numbers, fewer words: the lens sharing the most words wins...
        XCTAssertEqual(LensCatalog.match(name: "D FA 150-450mm F4.5-5.6 AW")?.name, "HD PENTAX-D FA 150-450mm F4.5-5.6 ED DC AW")
        // ...unless two share as many.
        XCTAssertNil(LensCatalog.match(name: "DA 21mm F3.2 Limited"))
        XCTAssertNil(LensCatalog.match(name: "Canon EF 50mm"))
        XCTAssertNil(LensCatalog.match(name: ""))
    }
}

final class LensBagTests: XCTestCase {
    private func temporaryFile() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("PentaxAI-lens-tests-\(UUID().uuidString)", isDirectory: true)
            .appendingPathComponent("Lenses.json")
    }

    func testTogglesEditsAndARoundTrip() throws {
        let da35 = listedLens("smc PENTAX-DA 35mm F2.4 AL")
        let star300 = listedLens("smc PENTAX-DA* 300mm F4 ED [IF] SDM")
        var bag = LensBag()
        bag.setInBag(da35, true)
        bag.setInBag(star300, true)
        bag.setInBag(da35, true)
        XCTAssertEqual(bag.owned.map(\.name), [da35.name, star300.name])
        let takumar = bag.addOwn(name: " SMC Takumar 50mm F1.4 ",
                                 details: LensDetails(focalMin: 50, apertureWide: 1.4, format: .fullFrame, kind: .m42))
        XCTAssertEqual(takumar.name, "SMC Takumar 50mm F1.4")
        XCTAssertTrue(takumar.isOwn)
        bag.m42Adapter = true
        let tc = bag.addTeleconverter()
        XCTAssertEqual(tc.name, "1.4x teleconverter")
        XCTAssertEqual(tc.stopsLost.rounded(), 1)
        bag.setFits(tc.id, lens: star300.id, true)

        // Correcting a listed lens marks it edited; putting it back clears that.
        var corrected = try XCTUnwrap(bag.lens(id: star300.id))
        corrected.details.apertureNarrowest = 32
        bag.update(corrected)
        XCTAssertTrue(bag.lens(id: star300.id)?.edited == true)

        let url = temporaryFile()
        try LensBagStore.save(bag, to: url)
        let loaded = LensBagStore.load(url)
        XCTAssertNil(loaded.note)
        XCTAssertEqual(loaded.bag, bag)

        // Turning off an edited lens keeps its edits; an unedited one goes.
        bag.setInBag(star300, false)
        XCTAssertEqual(bag.lens(id: star300.id)?.inBag, false)
        XCTAssertEqual(bag.lens(id: star300.id)?.details.apertureNarrowest, 32)
        bag.setInBag(da35, false)
        XCTAssertNil(bag.lens(id: da35.id))
        bag.resetToList(star300.id)
        XCTAssertEqual(bag.lens(id: star300.id)?.details, star300.details)
        XCTAssertEqual(bag.lens(id: star300.id)?.edited, false)
        // Removing a lens takes it off the teleconverter.
        bag.remove(star300.id)
        XCTAssertEqual(bag.teleconverters.first?.fits, [])
        // Manual lenses are found by kind, M42 only with the adapter.
        XCTAssertEqual(bag.ownedLenses(of: .m42).map(\.name), ["SMC Takumar 50mm F1.4"])
        bag.m42Adapter = false
        XCTAssertTrue(bag.ownedLenses(of: .m42).isEmpty)
    }

    func testADamagedFileStartsEmptyAndIsKept() throws {
        let url = temporaryFile()
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("{ not json".utf8).write(to: url)
        let loaded = LensBagStore.load(url, now: Date(timeIntervalSince1970: 0))
        XCTAssertTrue(loaded.bag.isEmpty)
        XCTAssertTrue(loaded.note?.contains("couldn't be read") == true)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        let kept = try FileManager.default.contentsOfDirectory(atPath: url.deletingLastPathComponent().path)
        XCTAssertEqual(kept.count, 1)
        XCTAssertTrue(kept.first?.hasPrefix("Lenses (damaged ") == true)
        // A missing file is just an empty bag.
        let missing = LensBagStore.load(temporaryFile())
        XCTAssertTrue(missing.bag.isEmpty)
        XCTAssertNil(missing.note)
    }

    func testEditsSurviveAListUpdateAndOldFilesRead() throws {
        let da35 = listedLens("smc PENTAX-DA 35mm F2.4 AL")
        let fa43 = listedLens("smc PENTAX-FA 43mm F1.9 Limited")
        // Saved before a list update: the unedited lens has stale details,
        // the edited one has your own. An older file lacks newer fields.
        let json = """
            {"lenses": [
              {"id": "\(da35.id)", "catalogID": "\(da35.id)", "name": "old name", "edited": false, "inBag": true,
               "details": {"focalMin": 999, "apertureWide": 9, "format": "fullFrame", "kind": "autofocus"}},
              {"id": "\(fa43.id)", "catalogID": "\(fa43.id)", "name": "\(fa43.name)", "edited": true, "inBag": true,
               "details": {"focalMin": 43, "apertureWide": 1.9, "apertureNarrowest": 22, "format": "fullFrame"}},
              {"id": "own-1", "name": "Helios 44-2 58mm F2"}
            ]}
            """
        let url = temporaryFile()
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(json.utf8).write(to: url)
        let bag = LensBagStore.load(url).bag
        XCTAssertEqual(bag.lens(id: da35.id)?.details, da35.details)
        XCTAssertEqual(bag.lens(id: da35.id)?.name, da35.name)
        XCTAssertEqual(bag.lens(id: fa43.id)?.details.apertureNarrowest, 22)
        let helios = try XCTUnwrap(bag.lens(id: "own-1"))
        XCTAssertTrue(helios.inBag)
        XCTAssertEqual(helios.details.focalMin, 58)
        XCTAssertEqual(helios.details.apertureWide, 2)
        XCTAssertFalse(bag.m42Adapter)
        XCTAssertEqual(bag.version, LensBag.currentVersion)
    }
}

final class MountedLensTests: XCTestCase {
    private func block(_ words: [Int: UInt32], count: Int = 600) -> [UInt8] {
        var raw = [UInt8](repeating: 0, count: count)
        for (offset, value) in words {
            for i in 0..<4 { raw[offset + i] = UInt8((value >> (8 * UInt32(i))) & 0xFF) }
        }
        return raw
    }

    func testTheK1StatusBlockGivesTheLensCode() throws {
        let offsets = try XCTUnwrap(PentaxStatusBlock.builtInLensOffsets(body: "K-1 Mark II"))
        XCTAssertEqual(offsets, LensOffsets(series: 404, model: 416))
        XCTAssertNil(PentaxStatusBlock.builtInLensOffsets(body: "KP"))
        XCTAssertNil(PentaxStatusBlock.builtInLensOffsets(body: "K-3 Mark III"))
        let raw = block([404: 7, 416: 0xD6])
        XCTAssertEqual(PentaxStatusBlock.lensCode(raw, offsets: offsets), 0x0700D6)
        guard case .lens(let lens) = LensCatalog.meaning(of: 0x0700D6) else { return XCTFail() }
        XCTAssertEqual(lens.name, "smc PENTAX-DA 35mm F2.4 AL")
        // Words that can't be a lens code give none.
        XCTAssertNil(PentaxStatusBlock.lensCode(block([404: 7, 416: 0x12345]), offsets: offsets))
        XCTAssertNil(PentaxStatusBlock.lensCode([1, 2, 3], offsets: offsets))
    }

    func testListedLensesInAndOutOfTheBag() {
        let shared = listedLens("smc PENTAX-F 100-300mm F4.5-5.6")
        var bag = LensBag()
        XCTAssertEqual(MountedLens.resolve(code: 0x030017, bag: bag), .notInBag(shared))
        bag.setInBag(shared, true)
        guard case .inBag(let lens, let isShared) = MountedLens.resolve(code: 0x030017, bag: bag) else { return XCTFail() }
        XCTAssertEqual(lens.id, shared.id)
        XCTAssertTrue(isShared)
        XCTAssertTrue(MountedLens.resolve(code: 0x030017, bag: bag).text.contains("may be that one"))
        XCTAssertEqual(MountedLens.resolve(code: 0x0300FF, bag: bag), .unknown("Sigma Lens (3 255)"))
    }

    func testManualLensesAreFoundByKind() {
        var bag = LensBag()
        XCTAssertEqual(MountedLens.resolve(code: 0x010000, bag: bag), .noneOfKind(.kOrM))
        let m50 = bag.addOwn(name: "smc PENTAX-M 50mm F1.7", details: LensDetails(focalMin: 50, apertureWide: 1.7, format: .fullFrame, kind: .kOrM))
        // One K or M lens: that's it.
        XCTAssertEqual(MountedLens.resolve(code: 0x010000, bag: bag).bagLens?.id, m50.id)
        // Two: ask, unless you picked one for this code before.
        let k28 = bag.addOwn(name: "SMC PENTAX 28mm F3.5", details: LensDetails(focalMin: 28, apertureWide: 3.5, format: .fullFrame, kind: .kOrM))
        guard case .askWhich(.kOrM, let both) = MountedLens.resolve(code: 0x010000, bag: bag) else { return XCTFail() }
        XCTAssertEqual(both.map(\.id), [m50.id, k28.id])
        XCTAssertEqual(MountedLens.resolve(code: 0x010000, bag: bag, remembered: k28.id).bagLens?.id, k28.id)
        XCTAssertEqual(MountedLens.resolve(code: 0x010000, bag: bag, remembered: "gone").bagLens?.id, nil)
        // An A lens isn't a K or M lens.
        XCTAssertEqual(MountedLens.resolve(code: 0x020000, bag: bag), .noneOfKind(.aSeries))
        // M42 lenses count only with the adapter.
        let takumar = bag.addOwn(name: "SMC Takumar 50mm F1.4", details: LensDetails(focalMin: 50, apertureWide: 1.4, format: .fullFrame, kind: .m42))
        XCTAssertEqual(MountedLens.resolve(code: 0, bag: bag), .noneOfKind(.m42))
        bag.m42Adapter = true
        XCTAssertEqual(MountedLens.resolve(code: 0, bag: bag).bagLens?.id, takumar.id)
    }

    func testThePhotosLensNameIsMatchedToTheBag() {
        var bag = LensBag()
        let takumar = bag.addOwn(name: "SMC Takumar 50mm F1.4", details: LensDetails(focalMin: 50, apertureWide: 1.4, kind: .m42))
        XCTAssertEqual(MountedLens.resolve(photoLens: "smc takumar 50mm f1.4", bag: bag)?.bagLens?.id, takumar.id)
        let d24 = listedLens("HD PENTAX-D FA 24-70mm F2.8 ED SDM WR")
        XCTAssertEqual(MountedLens.resolve(photoLens: "HD PENTAX-D FA 24-70mm F2.8 ED SDM WR", bag: bag), .notInBag(d24))
        bag.setInBag(d24, true)
        XCTAssertEqual(MountedLens.resolve(photoLens: "HD PENTAX-D FA 24-70mm F2.8 ED SDM WR", bag: bag)?.bagLens?.id, d24.id)
        XCTAssertNil(MountedLens.resolve(photoLens: "Canon EF 50mm", bag: bag))
    }

    func testTheLensPlaceIsLearnedFromTwoPhotosWithDifferentLenses() throws {
        let d2470 = listedLens("HD PENTAX-D FA 24-70mm F2.8 ED SDM WR")
        let d85 = listedLens("HD PENTAX-D FA 85mm F1.4 ED SDM AW")
        // With the 24-70 on, its code (8, 62) is at 500/512, and by chance
        // also at 200/212.
        let first = block([200: 8, 212: 0x3E, 500: 8, 512: 0x3E], count: 700)
        var learning = LensPlaceLearning()
        XCTAssertNil(learning.add(block: first, lens: d2470))
        XCTAssertEqual(learning.places.count, 2)
        // The same lens again teaches nothing new.
        XCTAssertNil(learning.add(block: first, lens: d2470))
        // A read where the lens isn't found at all changes nothing.
        XCTAssertNil(learning.add(block: block([:], count: 700), lens: d85))
        XCTAssertEqual(learning.lenses, [d2470.id])
        // With the 85 on, only 500/512 still matches: that's the place.
        let second = block([200: 8, 212: 0x3E, 500: 8, 512: 0x42], count: 700)
        XCTAssertEqual(learning.add(block: second, lens: d85), LensOffsets(series: 500, model: 512))
        // A read that shares no place with the earlier ones starts again.
        var other = LensPlaceLearning()
        _ = other.add(block: first, lens: d2470)
        XCTAssertNil(other.add(block: block([400: 8, 412: 0x42], count: 700), lens: d85))
        XCTAssertEqual(other.places, [LensOffsets(series: 400, model: 412)])
        XCTAssertEqual(other.lenses, [d85.id])
        // It round-trips, since the app keeps it between reads.
        let data = try JSONEncoder().encode(other)
        XCTAssertEqual(try JSONDecoder().decode(LensPlaceLearning.self, from: data), other)
        // A photo's lens maps to its list row.
        var bag = LensBag()
        bag.setInBag(d85, true)
        XCTAssertEqual(MountedLens.resolve(code: 0x080042, bag: bag).catalogLens, d85)
        XCTAssertEqual(MountedLens.notInBag(d2470).catalogLens, d2470)
        XCTAssertNil(MountedLens.unknown("x").catalogLens)
    }

    func testTheLensFinderFindsWhereAnotherBodyKeepsTheCode() throws {
        // A made-up block with the lens at 500 and 512, read with the D FA
        // 24-70 (8, 62) and then the D FA 85 (8, 66). Other words change too.
        let before = block([100: 5, 300: 1234, 500: 8, 512: 0x3E], count: 700)
        let after = block([100: 9, 300: 4321, 500: 8, 512: 0x42], count: 700)
        let found = PentaxStatusBlock.lensCandidates(before: before, after: after)
        let place = try XCTUnwrap(found.first)
        XCTAssertEqual(place, LensOffsets(series: 500, model: 512))
        XCTAssertEqual(PentaxStatusBlock.lensCode(before, offsets: place), 0x08003E)
        XCTAssertEqual(PentaxStatusBlock.lensCode(after, offsets: place), 0x080042)
        // One read with a lens known from a photo finds where its code is.
        let d2470 = listedLens("HD PENTAX-D FA 24-70mm F2.8 ED SDM WR")
        XCTAssertEqual(PentaxStatusBlock.lensPlaces(in: before, codes: d2470.codes).first, place)
        XCTAssertTrue(PentaxStatusBlock.lensPlaces(in: before, codes: [0x010000]).isEmpty, "shared manual codes never count")
        // The same lens twice, or reads of different sizes, find nothing.
        XCTAssertTrue(PentaxStatusBlock.lensCandidates(before: before, after: before).isEmpty)
        XCTAssertTrue(PentaxStatusBlock.lensCandidates(before: before, after: Array(after.prefix(400))).isEmpty)
    }
}
