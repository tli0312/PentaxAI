import AIClient
import Foundation
import ManualIndex

// The manual helper without a PDF, a network or an AI server: the download
// list, finding the body and page numbers, the index and search, and the
// checks on the model's answer.

final class ManualCatalogTests: XCTestCase {
    func testBuiltInListNamesAndFinds() throws {
        let list = ManualCatalog.builtIn
        XCTAssertEqual(list.downloads.map(\.body), ["KP", "K-1", "K-1 Mark II", "K-3 Mark III"])
        XCTAssertEqual(list.entries(for: "PENTAX K-1").first?.url, "https://www.ricoh-imaging.co.jp/english/support/man-pdf/k-1.pdf")
        XCTAssertEqual(list.entries(for: "k-1 mark ii").first?.fileName, "K-1 Mark II manual.pdf")
        XCTAssertTrue(list.entries(for: "K-3").isEmpty)
        XCTAssertEqual(list.entry(forFileName: "kp MANUAL.pdf")?.body, "KP")
        for entry in list.downloads {
            if case .failure(let problem) = DownloadPolicy.check(entry.url) { XCTFail("\(entry.body): \(problem)") }
        }
        // Saved and read back the same; a hand-edited file may leave fields out.
        XCTAssertEqual(try ManualCatalog.decode(try list.encoded()), list)
        let edited = try ManualCatalog.decode(Data(#"{"downloads": [{"body": "K-70", "url": "https://www.ricoh-imaging.co.jp/english/support/man-pdf/k-70.pdf"}]}"#.utf8))
        XCTAssertEqual(edited.downloads.first?.body, "K-70")
        XCTAssertEqual(edited.downloads.first?.title, "")
        XCTAssertEqual(edited.downloads.first?.fileName, "K-70 k-70.pdf")
    }

    func testOnlyRicohOverHTTPSIsDownloaded() {
        let allowed = ["https://www.ricoh-imaging.co.jp/english/support/man-pdf/k-1.pdf",
                       "https://ricoh-imaging.com/manual.pdf", "https://www.ricoh-imaging.eu/x.pdf"]
        for text in allowed {
            if case .failure(let problem) = DownloadPolicy.check(text) { XCTFail("\(text): \(problem)") }
        }
        XCTAssertEqual(DownloadPolicy.check("http://www.ricoh-imaging.co.jp/k-1.pdf").failure, .notHTTPS)
        XCTAssertEqual(DownloadPolicy.check("not a link").failure, .notAURL)
        XCTAssertEqual(DownloadPolicy.check("https://ricoh-imaging.co.jp.example.com/k-1.pdf").failure,
                       .notRicoh("ricoh-imaging.co.jp.example.com"))
        XCTAssertEqual(DownloadPolicy.check("https://notricoh-imaging.co.jp/k-1.pdf").failure, .notRicoh("notricoh-imaging.co.jp"))
    }
}

final class ManualReadingTests: XCTestCase {
    private let bodies = ["K-1", "K-1 Mark II", "K-3", "K-3 Mark III", "KP", "K-70"]

    func testBodyComesFromTheFileOrItsFirstPages() {
        let list = ManualCatalog.builtIn
        func tag(_ name: String, _ text: String = "", override: String? = nil) -> String {
            BodyTagger.tag(fileName: name, firstPagesText: text, catalog: list, override: override, knownBodies: bodies)
        }
        XCTAssertEqual(tag("K-1 manual.pdf"), "K-1")
        XCTAssertEqual(tag("k-1-2.pdf"), "K-1 Mark II")
        XCTAssertEqual(tag("kP.pdf"), "KP")
        XCTAssertEqual(tag("My K-3 Mark III notes.pdf"), "K-3 Mark III")
        XCTAssertEqual(tag("K-1_Mark_II.pdf"), "K-1 Mark II")
        XCTAssertEqual(tag("K-10D.pdf"), "")
        XCTAssertEqual(tag("manual.pdf", "PENTAX KP\nOperating Manual"), "KP")
        XCTAssertEqual(tag("manual.pdf", "PENTAX K-1 Mark II Operating Manual"), "K-1 Mark II")
        XCTAssertEqual(tag("K-1 manual.pdf", override: "K-1 Mark II"), "K-1 Mark II")
    }

    func testPrintedPageNumbersAndHeadings() {
        // Two cover pages without numbers, then pages numbered from 1.
        var raw = ["PENTAX K-1\nOperating Manual", "Contents\nIntroduction 1"]
        for n in 1...6 {
            raw.append("Shooting Settings\nSet the mode dial to M and turn the e-dial.\nPress OK to confirm.\n\(n)")
        }
        raw.append("Playback\nPress the playback button.") // no number read on this page
        let pages = PageReader.build(raw: raw)
        XCTAssertEqual(pages.count, 9)
        XCTAssertEqual(pages.map(\.printed), [nil, nil, 1, 2, 3, 4, 5, 6, 7])
        XCTAssertEqual(pages[3].heading, "Shooting Settings")
        XCTAssertFalse(pages[3].text.hasSuffix("2"))
        XCTAssertEqual(pages[8].heading, "Playback")

        // A PDF whose page labels give the printed numbers.
        let labelled = PageReader.build(raw: ["a page", "b page", "c page", "d page"], labels: ["i", "ii", "1", "2"])
        XCTAssertEqual(labelled.map(\.printed), [nil, nil, 1, 2])

        // Too few pages agree: only pages with their own number get one.
        let few = PageReader.build(raw: ["Cover", "Intro text\n5", "More text"])
        XCTAssertEqual(few.map(\.printed), [nil, 5, nil])
    }

    func testChunksStayOnTheirPageAndKeepTheHeading() {
        let words = (1...700).map { "word\($0)" }.joined(separator: " ")
        let page = ManualPage(index: 12, printed: 10, heading: "Astrotracer", text: "Astrotracer\n" + words)
        let chunks = Chunker.chunks(of: [page])
        XCTAssertTrue(chunks.count >= 3)
        XCTAssertTrue(chunks.allSatisfy { $0.page == 12 && $0.printed == 10 && $0.text.hasPrefix("Astrotracer") })
        // Pieces overlap, so a sentence cut at the end of one starts the next.
        XCTAssertTrue(chunks[1].text.contains("word260"))
        XCTAssertTrue(chunks[0].text.contains("word260"))
        XCTAssertTrue(chunks.last!.text.contains("word700"))
        XCTAssertTrue(Chunker.chunks(of: [ManualPage(index: 1, printed: nil, heading: "", text: "")]).isEmpty)
    }

    func testButtonIconsAreMarked() {
        var runs: [FontRun] = []
        for icon in ["E", "4", "F", "D", "3", "w", "E", "4", "F", "D", "E", "4"] {
            runs.append(FontRun(font: "Helvetica", text: "Press the "))
            runs.append(FontRun(font: "ABCDEF+PentaxIcons", text: icon))
            runs.append(FontRun(font: "Helvetica", text: " button to confirm the setting.\n"))
        }
        for page in 1...12 { runs.append(FontRun(font: "PageNumbers", text: "\(page)")) }
        runs.append(FontRun(font: "Helvetica-Bold", text: "AF"))
        let icons = IconFonts.find(in: runs)
        XCTAssertEqual(icons, ["PentaxIcons"])
        let page = [FontRun(font: "Helvetica", text: "Press "), FontRun(font: "GHIJKL+PentaxIcons", text: "E "),
                    FontRun(font: "Helvetica", text: "to confirm."), FontRun(font: "PentaxIcons", text: "•"),
                    FontRun(font: "PageNumbers", text: "\n75")]
        XCTAssertEqual(IconFonts.text(of: page, icons: icons), "Press [icon] to confirm.•\n75")
        // A manual without an icon font is left as it is.
        XCTAssertTrue(IconFonts.find(in: [FontRun(font: "Helvetica", text: "E")]).isEmpty)
    }

    /// Some manuals put the icons in a font that also holds page numbers,
    /// step numbers and labels such as ISO, so no font looks like an icon
    /// font. A lone letter outside the body font is still an icon.
    func testLoneLettersOutsideBodyFontAreIcons() {
        var runs: [FontRun] = []
        for step in 1...12 {
            runs.append(FontRun(font: "Helvetica", text: "\(step)"))
            runs.append(FontRun(font: "ArialMT", text: " Press the "))
            runs.append(FontRun(font: "Helvetica", text: ["E", "R", "e", "ISO", "w"][step % 5]))
            runs.append(FontRun(font: "ArialMT", text: " button to choose a setting on the menu.\n"))
            runs.append(FontRun(font: "Helvetica", text: "Note below\n"))
        }
        XCTAssertTrue(IconFonts.find(in: runs).isEmpty)
        let body = IconFonts.bodyFont(in: runs)
        XCTAssertEqual(body, "ArialMT")
        let page = [FontRun(font: "Helvetica", text: "2"), FontRun(font: "ArialMT", text: " Press "),
                    FontRun(font: "Helvetica", text: "E "), FontRun(font: "ArialMT", text: "to confirm, or "),
                    FontRun(font: "Helvetica", text: "ISO"), FontRun(font: "ArialMT", text: " for a value. Choose a"),
                    FontRun(font: "Arial-BoldMT", text: "F F")]
        XCTAssertEqual(IconFonts.text(of: page, icons: [], body: body),
                       "2 Press [icon] to confirm, or ISO for a value. Choose aF F")
        // Without a body font, nothing changes.
        XCTAssertEqual(IconFonts.text(of: page, icons: []), "2 Press E to confirm, or ISO for a value. Choose aF F")
    }

    func testKeywordQueryKeepsMenuNamesWhole() {
        XCTAssertEqual(FTSQuery.make("How do I set AF.S on the K-1?"), #""AF.S" OR "K-1""#)
        XCTAssertEqual(FTSQuery.make(#"What does "Custom Image" change?"#), #""Custom Image" OR "change""#)
        XCTAssertNil(FTSQuery.make("how do I use it?"))
    }

    func testShortNamesAreSpelledOut() {
        XCTAssertEqual(FTSQuery.make("How do I turn on MF?"), #""turn" OR "MF" OR "manual focus" OR "focus mode""#)
        XCTAssertEqual(FTSQuery.make("WB for tungsten"), #""WB" OR "tungsten" OR "white balance""#)
        // A spelled-out name already in the question isn't added twice.
        XCTAssertEqual(FTSQuery.make(#"AF or "focus mode""#), #""focus mode" OR "AF" OR "autofocus""#)
    }
}

/// An embedding model for the tests: one number for each topic word, so
/// "stars" and "Astrotracer" land near each other.
private struct TopicEmbedder: EmbeddingAnswering {
    static let topics: [[String]] = [["astro", "star", "night sky"], ["shutter", "bulb", "exposure"], ["wifi", "wireless", "smartphone"]]

    func embed(_ texts: [String], model: String, timeout: TimeInterval) async throws -> [[Double]] {
        texts.map { text in
            let lower = text.lowercased()
            return Self.topics.map { words in words.contains { lower.contains($0) } ? 1 : 0.01 }
        }
    }
}

private struct BrokenEmbedder: EmbeddingAnswering {
    func embed(_ texts: [String], model: String, timeout: TimeInterval) async throws -> [[Double]] {
        throw AIError.unreachable("no server")
    }
}

private func file(_ name: String) -> FolderFile {
    FolderFile(name: name, url: URL(fileURLWithPath: "/tmp/\(name)"), size: 1000, modified: 100)
}

private let k1Pages = [
    ManualPage(index: 90, printed: 87, heading: "Astrotracer",
               text: "Astrotracer\nThe O-GPS1 is not needed. The camera moves the image sensor to follow the night sky.\nSelect Astrotracer in the A1 menu."),
    ManualPage(index: 60, printed: 57, heading: "Focus mode",
               text: "Focus mode\nAF.S Single focuses once when the shutter release button is pressed halfway.\nAF.C Continuous keeps focusing."),
    ManualPage(index: 70, printed: 67, heading: "Bulb",
               text: "Bulb\nThe shutter stays open while the shutter release button is held."),
]

private let kpPages = [
    ManualPage(index: 80, printed: 78, heading: "Astrotracer",
               text: "Astrotracer\nKP needs the O-GPS1 unit to track stars."),
]

final class ManualSearchTests: XCTestCase {
    func testKeywordSearchIsExactAndLimitedToTheBody() async throws {
        let index = try ManualSearchIndex(path: ":memory:")
        _ = try await index.add(file("K-1 manual.pdf"), body: "K-1", pages: k1Pages, embedder: nil)
        _ = try await index.add(file("KP manual.pdf"), body: "KP", pages: kpPages, embedder: nil)

        let afs = try await index.search("What does AF.S do?", body: "", embedder: nil)
        XCTAssertEqual(afs.hits.first?.printed, 57)
        XCTAssertFalse(afs.usedMeaning)

        let k1 = try await index.search("astrotracer", body: "k-1", embedder: nil)
        XCTAssertEqual(k1.hits.map(\.body), ["K-1"])
        XCTAssertEqual(k1.hits.first?.pageLabel, "p. 87")
        let both = try await index.search("astrotracer", body: "", embedder: nil)
        XCTAssertEqual(Set(both.hits.map(\.body)), ["K-1", "KP"])

        let files = try await index.files()
        XCTAssertEqual(files.map(\.name).sorted(), ["K-1 manual.pdf", "KP manual.pdf"])
        XCTAssertEqual(files.first { $0.name == "K-1 manual.pdf" }?.chunks, 3)
        XCTAssertFalse(files[0].hasMeaningSearch)

        // Indexing a file again replaces it; removing it takes it out of search.
        _ = try await index.add(file("KP manual.pdf"), body: "KP", pages: kpPages, embedder: nil)
        let again = try await index.search("astrotracer", body: "KP", embedder: nil)
        XCTAssertEqual(again.hits.count, 1)
        try await index.remove("KP manual.pdf")
        let gone = try await index.search("astrotracer", body: "KP", embedder: nil)
        XCTAssertTrue(gone.hits.isEmpty)

        // Correcting the body moves the manual under the other camera.
        try await index.setBody("K-1 Mark II", for: "K-1 manual.pdf")
        let moved = try await index.search("bulb", body: "K-1 Mark II", embedder: nil)
        XCTAssertEqual(moved.hits.first?.printed, 67)
    }

    func testShortNamesFindThePageThatSpellsThemOut() async throws {
        let index = try ManualSearchIndex(path: ":memory:")
        let pages = [
            ManualPage(index: 48, printed: 48, heading: "Turning the Camera On and Off",
                       text: "Turning the Camera On and Off\nTurn the main switch to ON. Turn it to OFF when you finish. The camera turns off by itself after a while."),
            ManualPage(index: 51, printed: 51, heading: "Setting the Focus Method",
                       text: "Setting the Focus Method\nSlide the focus mode switch on the front of the camera to choose autofocus or manual focus."),
            ManualPage(index: 99, printed: 99, heading: "Catch-in Focus",
                       text: "Catch-in Focus\nWith a manual lens, set MF and the shutter is released when the subject comes into focus."),
        ]
        _ = try await index.add(file("K-1 manual.pdf"), body: "K-1", pages: pages, embedder: nil)
        let mf = try await index.search("How do I turn on MF?", body: "K-1", embedder: nil)
        XCTAssertEqual(mf.hits.first?.printed, 51)
    }

    func testMeaningSearchFindsWhatKeywordsMiss() async throws {
        let index = try ManualSearchIndex(path: ":memory:")
        let embedder = Embedder(client: TopicEmbedder(), model: "bge-test")
        let added = try await index.add(file("K-1 manual.pdf"), body: "K-1", pages: k1Pages, embedder: embedder)
        XCTAssertNil(added.problem)
        // No word of this question is in the Astrotracer page, but its meaning is.
        let result = try await index.search("photograph stars without trails", body: "K-1", embedder: embedder)
        XCTAssertTrue(result.usedMeaning)
        XCTAssertEqual(result.hits.first?.printed, 87)
        XCTAssertTrue(Embedder.queryText("q", model: "bge-base-embed").hasPrefix("Represent this sentence"))
        XCTAssertEqual(Embedder.queryText("q", model: "other"), "q")
    }

    func testEmbeddingProblemsLeaveKeywordSearch() async throws {
        let index = try ManualSearchIndex(path: ":memory:")
        let broken = Embedder(client: BrokenEmbedder(), model: "bge-test")
        let added = try await index.add(file("K-1 manual.pdf"), body: "K-1", pages: k1Pages, embedder: broken)
        XCTAssertEqual(added.chunks, 3)
        XCTAssertTrue(added.problem != nil)
        let files = try await index.files()
        XCTAssertFalse(files[0].hasMeaningSearch)
        let result = try await index.search("bulb", body: "", embedder: broken)
        XCTAssertEqual(result.hits.first?.printed, 67)
        XCTAssertFalse(result.usedMeaning)
        XCTAssertTrue(result.note != nil)

        // Later, with the model answering, the vectors are added without reading the PDF.
        try await index.reembed("K-1 manual.pdf", embedder: Embedder(client: TopicEmbedder(), model: "bge-test"))
        let fixed = try await index.files()
        XCTAssertEqual(fixed[0].embedModel, "bge-test")
    }

    func testFusionRewardsBothLists() {
        XCTAssertEqual(ManualSearchIndex.fuse([[1, 2, 3], [3, 4]], limit: 3), [3, 1, 2])
        XCTAssertEqual(ManualSearchIndex.fuse([[], [7, 8]], limit: 5), [7, 8])
    }

    func testIndexPlanFollowsTheFolder() {
        let same = file("K-1 manual.pdf")
        let changed = FolderFile(name: "KP manual.pdf", url: URL(fileURLWithPath: "/tmp/KP manual.pdf"), size: 2000, modified: 100)
        let added = file("K-3 Mark III manual.pdf")
        let indexed = [
            IndexedFile(name: "K-1 manual.pdf", body: "K-1", size: 1000, modified: 100.4, pages: 400, chunks: 900,
                        embedModel: "old-embed", indexedAt: Date()),
            IndexedFile(name: "KP manual.pdf", body: "KP", size: 1000, modified: 100, pages: 300, chunks: 700,
                        embedModel: "bge-base-embed", indexedAt: Date()),
            IndexedFile(name: "Old manual.pdf", body: "", size: 1, modified: 1, pages: 1, chunks: 1, embedModel: "", indexedAt: Date()),
        ]
        let plan = IndexPlan.make(folder: [same, changed, added], indexed: indexed, embedModel: "bge-base-embed")
        XCTAssertEqual(plan.toRead.map(\.name), ["KP manual.pdf", "K-3 Mark III manual.pdf"])
        XCTAssertEqual(plan.toReembed, ["K-1 manual.pdf"])
        XCTAssertEqual(plan.toRemove, ["Old manual.pdf"])
        // No embedding model: nothing to re-embed.
        XCTAssertTrue(IndexPlan.make(folder: [same], indexed: indexed, embedModel: "").toReembed.isEmpty)
    }

    func testOnlyTheCurrentModelsVectorsAreUsed() async throws {
        let index = try ManualSearchIndex(path: ":memory:")
        let old = Embedder(client: TopicEmbedder(), model: "old-server-embed")
        _ = try await index.add(file("K-1 manual.pdf"), body: "K-1", pages: k1Pages, embedder: old)
        // Vectors from another model mean something else, even at the same length.
        let local = Embedder(client: TopicEmbedder(), model: "bge-small-en-v1.5")
        let before = try await index.search("photograph stars without trails", body: "K-1", embedder: local)
        XCTAssertFalse(before.usedMeaning)
        XCTAssertTrue(before.note != nil)
        // Once the manual is given vectors from the new model, they're used.
        let plan = IndexPlan.make(folder: [file("K-1 manual.pdf")], indexed: try await index.files(), embedModel: local.model)
        XCTAssertEqual(plan.toReembed, ["K-1 manual.pdf"])
        try await index.reembed("K-1 manual.pdf", embedder: local)
        let after = try await index.search("photograph stars without trails", body: "K-1", embedder: local)
        XCTAssertTrue(after.usedMeaning)
        XCTAssertEqual(after.hits.first?.printed, 87)
    }
}

private func hit(_ id: Int64, page: Int, printed: Int?, text: String) -> ManualHit {
    ManualHit(id: id, fileName: "K-1 manual.pdf", body: "K-1", page: page, printed: printed, heading: "Astrotracer", text: text)
}

private let sources = [
    hit(1, page: 90, printed: 87, text: "Select Astrotracer in the A1 menu."),
    hit(2, page: 91, printed: 88, text: "Run Precise Calibration first."),
]

final class ManualAnswerTests: XCTestCase {
    func testACitedAnswerIsUsed() async {
        let reply = #"{"answer": "Turn on Astrotracer in the A1 menu [1], after calibrating [2].", "steps": ["MENU", "A1", "Astrotracer"], "citations": [1, 2], "unsure": false}"#
        let chat = ScriptedChat([.success(reply)])
        let outcome = await ManualAnswerer.answer(question: "How do I turn on Astrotracer?", body: "K-1", sources: sources,
                                                  model: "test-quick", client: chat, timeout: 5)
        guard case .answered(let answer) = outcome else { return XCTFail("\(outcome)") }
        XCTAssertEqual(answer.cited.map(\.pageLabel), ["p. 87", "p. 88"])
        XCTAssertEqual(answer.answer.steps.count, 3)
        XCTAssertFalse(answer.notInManual)
        let sent = await chat.requests
        XCTAssertEqual(sent.count, 1)
        XCTAssertTrue(sent[0].jsonSchema != nil)
        let prompt = sent[0].messages.last?.text ?? ""
        XCTAssertTrue(prompt.contains("[1] K-1 manual, p. 87, section \"Astrotracer\""))
        XCTAssertTrue(prompt.contains("Camera: K-1"))
    }

    func testAMadeUpSourceGetsOneMoreTry() async {
        let bad = #"{"answer": "See [5].", "steps": [], "citations": [5], "unsure": false}"#
        let good = #"{"answer": "Use the A1 menu [1].", "steps": [], "citations": [], "unsure": false}"#
        let chat = ScriptedChat([.success(bad), .success(good)])
        let outcome = await ManualAnswerer.answer(question: "q", body: "", sources: sources, model: "m", client: chat, timeout: 5)
        guard case .answered(let answer) = outcome else { return XCTFail("\(outcome)") }
        // The marker in the text counts when the list is empty.
        XCTAssertEqual(answer.answer.citations, [1])
        let sent = await chat.requests
        XCTAssertEqual(sent.count, 2)
        XCTAssertTrue((sent[1].messages.last?.text ?? "").contains("[1] to [2]"))

        let twice = ScriptedChat([.success(bad), .success(bad)])
        let none = await ManualAnswerer.answer(question: "q", body: "", sources: sources, model: "m", client: twice, timeout: 5)
        guard case .unavailable = none else { return XCTFail("\(none)") }
    }

    func testNotInTheManual() async {
        let chat = ScriptedChat([.success(#"{"answer": "", "steps": [], "citations": [], "unsure": true}"#)])
        let outcome = await ManualAnswerer.answer(question: "Stream to YouTube?", body: "K-1", sources: sources,
                                                  model: "m", client: chat, timeout: 5)
        guard case .answered(let answer) = outcome else { return XCTFail("\(outcome)") }
        XCTAssertTrue(answer.notInManual)
        XCTAssertEqual(answer.answer.answer, "The manual doesn't cover this.")

        // Nothing found in the manuals: the model isn't asked at all.
        let unused = ScriptedChat([])
        let empty = await ManualAnswerer.answer(question: "q", body: "", sources: [], model: "m", client: unused, timeout: 5)
        guard case .answered(let nothing) = empty else { return XCTFail("\(empty)") }
        XCTAssertTrue(nothing.notInManual)
        let sent = await unused.requests
        XCTAssertTrue(sent.isEmpty)
    }

    func testPicturesThenSchemaAreDroppedWhenTheServerRefuses() async {
        let good = #"{"answer": "A1 menu [1].", "steps": [], "citations": [1], "unsure": false}"#
        let refused = AIError.http(status: 400, message: "image input not supported")
        let chat = ScriptedChat([.failure(refused), .failure(refused), .success(good)])
        let outcome = await ManualAnswerer.answer(question: "q", body: "", sources: sources, images: [1: Data([0xFF, 0xD8])],
                                                  model: "m", client: chat, timeout: 5)
        guard case .answered = outcome else { return XCTFail("\(outcome)") }
        let sent = await chat.requests
        XCTAssertEqual(sent.count, 3)
        XCTAssertTrue(sent[0].messages.last?.hasImage == true)
        XCTAssertFalse(sent[1].messages.last?.hasImage == true)
        XCTAssertTrue(sent[1].jsonSchema != nil)
        XCTAssertTrue(sent[2].jsonSchema == nil)
        XCTAssertTrue((sent[2].messages.last?.text ?? "").contains("JSON"))
    }

    func testEachCitedPageShowsOnce() {
        let samePage = [hit(1, page: 57, printed: 54, text: "AF fine adjustment."), hit(2, page: 57, printed: 54, text: "Apply One."),
                        hit(3, page: 58, printed: 55, text: "Apply All.")]
        let reply = ManualReply(question: "q", answer: ManualAnswer(answer: "Use Apply One [1][2].", steps: [], citations: [1, 2, 3], unsure: false),
                                sources: samePage, model: "m", seconds: 1)
        XCTAssertEqual(reply.cited.map(\.pageLabel), ["p. 54", "p. 55"])
    }

    func testAnswerChecks() {
        XCTAssertEqual(ManualAnswerer.check("not json", sourceCount: 2).failure, .notJSON)
        XCTAssertEqual(ManualAnswerer.check(#"{"answer": "Yes.", "citations": []}"#, sourceCount: 2).failure, .noCitations)
        XCTAssertEqual(ManualAnswerer.check(#"{"answer": "Yes [3].", "citations": [1]}"#, sourceCount: 2).failure, .unknownSources([3]))
        XCTAssertEqual(ManualAnswerer.check(#"```json {"answer": "Yes [2].", "citations": [2]} ```"#, sourceCount: 2).success?.citations, [2])
    }

    func testStepsLoseTheirOwnNumbers() {
        let text = #"{"answer": "Use the menu [1].", "steps": ["1. Press the MENU button. [1]", "Step 2: Choose [Crop]. [1]", "3) Press OK.", "- Shoot.", "1.5 stops is the step size. [1]", "Press OK."], "citations": [1], "unsure": false}"#
        XCTAssertEqual(ManualAnswerer.check(text, sourceCount: 1).success?.steps,
                       ["Press the MENU button. [1]", "Choose [Crop]. [1]", "Press OK.", "Shoot.", "1.5 stops is the step size. [1]", "Press OK."])
    }
}

final class ManualTestQuestionTests: XCTestCase {
    func testTheTestFileAndItsVerdicts() throws {
        let examples = try TestQuestion.load(Data(TestQuestion.exampleFile.utf8))
        XCTAssertEqual(examples.count, 10)
        XCTAssertEqual(examples.filter(\.notInManual).count, 2)
        let plain = try TestQuestion.load(Data(#"[{"question": "Where is Astrotracer?", "pages": [87]}]"#.utf8))
        XCTAssertEqual(plain.first?.body, nil)
        XCTAssertFalse(plain[0].notInManual)

        func reply(_ citations: [Int], unsure: Bool = false) -> ManualReply {
            ManualReply(question: "q", answer: ManualAnswer(answer: "a", steps: [], citations: citations, unsure: unsure),
                        sources: sources, model: "m", seconds: 1)
        }
        let astro = TestQuestion(question: "Astrotracer?", body: "K-1", pages: [87], notInManual: false)
        XCTAssertEqual(astro.judge(reply([1])).passed, true)
        XCTAssertEqual(astro.judge(reply([2])).passed, false)
        XCTAssertEqual(astro.judge(reply([], unsure: true)).passed, false)
        let open = TestQuestion(question: "Astrotracer?", body: nil, pages: [], notInManual: false)
        XCTAssertNil(open.judge(reply([1])).passed)
        let missing = TestQuestion(question: "YouTube?", body: "K-1", pages: [], notInManual: true)
        XCTAssertEqual(missing.judge(reply([], unsure: true)).passed, true)
        XCTAssertEqual(missing.judge(reply([1])).passed, false)
    }
}

final class ManualDownloadTests: XCTestCase {
    private func folder() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("PentaxAITests-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private let entry = ManualDownload(body: "K-1", title: "K-1 operating manual",
                                       url: "https://www.ricoh-imaging.co.jp/english/support/man-pdf/k-1.pdf")

    func testAPDFIsSavedUnderTheBodyName() async throws {
        FakeServer.reset()
        let pdf = "%PDF-1.7\n" + String(repeating: "x", count: 1_200_000)
        FakeServer.on("www.ricoh-imaging.co.jp") { _, _ in (200, pdf) }
        let target = folder()
        defer { try? FileManager.default.removeItem(at: target) }
        let downloader = ManualDownloader(session: FakeServer.session(), pageCount: { _ in 412 })
        let record = try await downloader.download(entry, into: target)
        XCTAssertEqual(record.fileName, "K-1 manual.pdf")
        XCTAssertEqual(record.pages, 412)
        XCTAssertTrue(FileManager.default.fileExists(atPath: target.appendingPathComponent("K-1 manual.pdf").path))
        XCTAssertEqual(ManualFolder.scan(target).map(\.name), ["K-1 manual.pdf"])

        // The record is kept for the Manuals screen.
        let records = DownloadRecords(file: target.appendingPathComponent("records.json"))
        records.add(record)
        XCTAssertEqual(records.load().first?.pages, 412)
    }

    func testBadDownloadsAreRefused() async {
        let target = folder()
        defer { try? FileManager.default.removeItem(at: target) }
        let downloader = ManualDownloader(session: FakeServer.session(), pageCount: { _ in 10 })

        func problem(status: Int, body: String) async -> DownloadProblem? {
            FakeServer.reset()
            FakeServer.on("www.ricoh-imaging.co.jp") { _, _ in (status, body) }
            do {
                _ = try await downloader.download(entry, into: target)
                return nil
            } catch {
                return error as? DownloadProblem
            }
        }
        let missing = await problem(status: 404, body: "")
        XCTAssertEqual(missing, .http(404))
        XCTAssertTrue(missing?.linkMayHaveMoved == true)
        let page = await problem(status: 200, body: "<html>" + String(repeating: "x", count: 1_200_000))
        XCTAssertEqual(page, .notAPDF)
        let small = await problem(status: 200, body: "%PDF-1.7 tiny")
        XCTAssertEqual(small, .tooSmall(13))

        // Never fetched at all when the link isn't Ricoh's.
        FakeServer.reset()
        let elsewhere = ManualDownload(body: "K-1", title: "", url: "https://example.com/k-1.pdf")
        do {
            _ = try await downloader.download(elsewhere, into: target)
            XCTFail("downloaded from elsewhere")
        } catch {
            XCTAssertEqual(error as? DownloadProblem, .notAllowed(.notRicoh("example.com")))
        }
        XCTAssertTrue(FakeServer.requests.isEmpty)
        XCTAssertTrue(ManualFolder.scan(target).isEmpty)
    }
}

private extension Result {
    var failure: Failure? {
        if case .failure(let error) = self { return error }
        return nil
    }

    var success: Success? {
        if case .success(let value) = self { return value }
        return nil
    }
}

private extension ChatMessage {
    var hasImage: Bool {
        parts.contains { part in
            if case .jpeg = part { return true }
            return false
        }
    }
}
