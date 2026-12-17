import AIClient
import Foundation

/// What the model writes for a manual question.
public struct ManualAnswer: Codable, Sendable, Equatable {
    /// Up to five sentences, with [n] after each claim.
    public var answer: String
    /// The menu path, one step each, as the manual names the menus.
    public var steps: [String]
    /// The numbers of the excerpts the answer used.
    public var citations: [Int]
    /// True when the excerpts don't answer the question.
    public var unsure: Bool
    /// One sentence on how the connected camera's current settings bear on
    /// the answer; empty when no camera was read or none bear on it.
    public var cameraNote: String

    public init(answer: String, steps: [String], citations: [Int], unsure: Bool, cameraNote: String = "") {
        self.answer = answer
        self.steps = steps
        self.citations = citations
        self.unsure = unsure
        self.cameraNote = cameraNote
    }

    private enum CodingKeys: String, CodingKey {
        case answer, steps, citations, unsure
        case cameraNote = "camera_note"
    }

    // A model may leave out an empty list.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        answer = try c.decodeIfPresent(String.self, forKey: .answer) ?? ""
        steps = try c.decodeIfPresent([String].self, forKey: .steps) ?? []
        citations = try c.decodeIfPresent([Int].self, forKey: .citations) ?? []
        unsure = try c.decodeIfPresent(Bool.self, forKey: .unsure) ?? false
        cameraNote = (try? c.decodeIfPresent(String.self, forKey: .cameraNote)) ?? ""
    }

    public static let schema: JSONValue = [
        "type": "object",
        "additionalProperties": false,
        "required": ["answer", "steps", "citations", "unsure", "camera_note"],
        "properties": [
            "answer": ["type": "string",
                       "description": "Up to five sentences answering the question, with the excerpt number in brackets, like [2], after each claim."],
            "steps": ["type": "array", "items": ["type": "string"],
                      "description": "The menu path or button presses, one per item, named exactly as the manual names them. Empty when there are none."],
            "citations": ["type": "array", "items": ["type": "integer"],
                          "description": "The numbers of every excerpt the answer and steps came from."],
            "unsure": ["type": "boolean",
                       "description": "True when the excerpts don't answer the question."],
            "camera_note": ["type": "string",
                            "description": "One sentence on how the camera's current settings, if given, bear on the answer, using only those settings and values. Empty when no settings are given or none bear on it."],
        ],
    ]

    public static let schemaInWords = """
        Reply with one JSON object and nothing else, with exactly these keys:
        "answer" (string, up to five sentences, with the excerpt number in brackets like [2] after each claim),
        "steps" (array of strings: the menu path, one step each, or an empty array),
        "citations" (array of the excerpt numbers you used),
        "unsure" (true when the excerpts don't answer the question, otherwise false),
        "camera_note" (string: one sentence on how the camera's current settings bear on the answer, or "" when none are given or none bear on it).
        """

    /// Reads a reply: a JSON object on its own, in a ```json block, or with words around it.
    public static func decode(_ text: String) throws -> ManualAnswer {
        guard let start = text.firstIndex(of: "{"), let end = text.lastIndex(of: "}"), start < end else {
            throw ManualProblem.notJSON
        }
        do {
            var answer = try JSONDecoder().decode(ManualAnswer.self, from: Data(String(text[start...end]).utf8))
            answer.answer = answer.answer.trimmingCharacters(in: .whitespacesAndNewlines)
            answer.steps = answer.steps.map(ManualPrompt.cleanStep).filter { !$0.isEmpty }
            answer.cameraNote = answer.cameraNote.trimmingCharacters(in: .whitespacesAndNewlines)
            return answer
        } catch {
            throw ManualProblem.notJSON
        }
    }

    /// Every [n] written in the answer and the steps.
    public var markers: [Int] {
        let text = ([answer] + steps).joined(separator: "\n")
        guard let regex = try? NSRegularExpression(pattern: #"\[(\d{1,3})(?:\s*,\s*(\d{1,3}))*\]"#) else { return [] }
        var out: [Int] = []
        for match in regex.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let r = Range(match.range, in: text) else { continue }
            for part in text[r].dropFirst().dropLast().split(separator: ",") {
                if let n = Int(part.trimmingCharacters(in: .whitespaces)), !out.contains(n) { out.append(n) }
            }
        }
        return out
    }
}

/// Why a model's answer wasn't used.
public enum ManualProblem: Error, Equatable, CustomStringConvertible {
    case notJSON
    case empty
    case noCitations
    case unknownSources([Int])

    public var description: String {
        switch self {
        case .notJSON: return "the reply wasn't the JSON asked for"
        case .empty: return "the reply had no answer"
        case .noCitations: return "the answer cited no excerpt"
        case .unknownSources(let numbers):
            return "the answer cited excerpts it wasn't given: \(numbers.map { "[\($0)]" }.joined(separator: ", "))"
        }
    }
}

/// An answer as shown: the model's words and the manual pages behind them.
public struct ManualReply: Sendable, Equatable {
    public var question: String
    public var answer: ManualAnswer
    /// Every excerpt the model was given, numbered from 1 in this order.
    public var sources: [ManualHit]
    public var model: String
    public var seconds: Double
    /// The camera's settings the model was given, when a camera was read.
    public var camera: CameraSnapshot?
    /// Why the model's note on the camera wasn't shown, when it wasn't.
    public var cameraNoteDropped: String?

    public init(question: String, answer: ManualAnswer, sources: [ManualHit], model: String, seconds: Double,
                camera: CameraSnapshot? = nil, cameraNoteDropped: String? = nil) {
        self.question = question
        self.answer = answer
        self.sources = sources
        self.model = model
        self.seconds = seconds
        self.camera = camera
        self.cameraNoteDropped = cameraNoteDropped
    }

    /// The camera's settings that the question is about, to show beside the answer.
    public var relevantSettings: [CameraSetting] {
        camera?.relevant(to: question) ?? []
    }

    /// The excerpts the answer cites, in citation order.
    public var cited: [ManualHit] {
        var numbers: [Int] = []
        for n in answer.citations + answer.markers where !numbers.contains(n) { numbers.append(n) }
        // Two excerpts from one page show as one page.
        var out: [ManualHit] = []
        for n in numbers where n >= 1 && n <= sources.count {
            let hit = sources[n - 1]
            if !out.contains(where: { $0.fileName == hit.fileName && $0.page == hit.page }) { out.append(hit) }
        }
        return out
    }

    /// True when the manual doesn't answer the question.
    public var notInManual: Bool { answer.unsure }
}

public enum ManualOutcome: Sendable, Equatable {
    case answered(ManualReply)
    /// No answer from the AI server; the search results still show.
    case unavailable(String)
}

/// The prompt for a manual question.
public enum ManualPrompt {
    public static let version = 4

    /// A step without the number or bullet the model sometimes writes in
    /// front of it, since the app numbers the steps itself: "1. Press MENU"
    /// and "Step 2: Press OK" lose their numbers, "1.5 stops" keeps it.
    public static func cleanStep(_ step: String) -> String {
        let trimmed = step.trimmingCharacters(in: .whitespacesAndNewlines)
        let pattern = #"^(?:(?:step\s*)?\d+\s*[.):]|[-•*])\s+"#
        guard let range = trimmed.range(of: pattern, options: [.regularExpression, .caseInsensitive]) else { return trimmed }
        return String(trimmed[range.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public static let system = """
        You answer questions about Pentax cameras for the camera's owner, using only the numbered manual excerpts \
        you are given. Use only facts that are in the excerpts, never what you know about other cameras. Put the \
        excerpt number in brackets, like [2], after each claim, and list every excerpt you used in "citations". Give \
        the menu path or button presses as "steps", one per item without a number in front, naming menus and options exactly as the manual \
        writes them. Plain words, no more than five sentences. \
        Where an excerpt shows [icon], the manual has a picture of a button or dial there that the text can't show. \
        If a picture of that page is attached, name the button from the picture, such as the OK button, the MENU \
        button or the rear e-dial. Otherwise write "the button shown on" and the page. Never write a lone letter or \
        digit as a button name. \
        Answer from whatever the excerpts do say, even when they cover only part of the question, and say which \
        part they don't cover. Only when no excerpt bears on the question at all, set "unsure" to true, leave \
        "steps" and "citations" empty, and say in "answer" that the manual doesn't cover it; don't guess. \
        When the owner's camera settings are listed, the answer still comes only from the excerpts, and \
        "camera_note" gets one sentence on how the camera is set now where that matters for the answer, such as \
        "Your camera is in manual focus (MF), so switch to AF first." Name only settings and values from the list, \
        never a value it doesn't show, and put no excerpt number in it. Leave "camera_note" empty when no \
        settings are listed or none bear on the question.
        """

    /// The messages to send. `body` is the camera the question is about, if
    /// one is chosen; `images` are rendered pages for excerpts (by number)
    /// whose page is mostly a picture.
    public static func messages(question: String, body: String, sources: [ManualHit], images: [Int: Data] = [:],
                                camera: CameraSnapshot? = nil, inWords: Bool) -> [ChatMessage] {
        var text = ""
        if !body.isEmpty { text += "Camera: \(body)\n" }
        if let camera, camera.applies(to: body) {
            let settings = camera.promptText(for: question)
            if !settings.isEmpty { text += settings + "\n\n" }
        }
        text += "Question: \(question)\n\nManual excerpts:\n"
        for (i, hit) in sources.enumerated() {
            var line = "\n[\(i + 1)] \(hit.body.isEmpty ? hit.fileName : hit.body + " manual"), \(hit.pageLabel)"
            if !hit.heading.isEmpty { line += ", section \"\(hit.heading)\"" }
            text += line + "\n" + hit.text + "\n"
        }
        if inWords { text += "\n" + ManualAnswer.schemaInWords }
        var parts: [ChatMessage.Part] = [.text(text)]
        for number in images.keys.sorted() {
            if let data = images[number] {
                parts.append(.text("Picture of the page of excerpt [\(number)]:"))
                parts.append(.jpeg(data))
            }
        }
        return [ChatMessage(.system, system), ChatMessage(.user, parts: parts)]
    }
}

/// Asks the model and checks the answer: it must be the JSON asked for, and
/// cite only excerpts it was given. A bad answer gets one more try; after
/// that the search results show alone.
public enum ManualAnswerer {
    public static func answer(question: String, body: String, sources: [ManualHit], images: [Int: Data] = [:],
                              camera: CameraSnapshot? = nil,
                              model: String, client: ChatAnswering, timeout: TimeInterval) async -> ManualOutcome {
        // A camera other than the one asked about says nothing about this question.
        let camera = camera.flatMap { $0.applies(to: body) ? $0 : nil }
        guard !model.trimmingCharacters(in: .whitespaces).isEmpty else {
            return .unavailable("No quick model is chosen in Settings.")
        }
        guard !sources.isEmpty else {
            // Nothing in the manuals matched: that is the answer.
            let answer = ManualAnswer(answer: "The manual doesn't cover this: no page matched the question.",
                                      steps: [], citations: [], unsure: true)
            return .answered(ManualReply(question: question, answer: answer, sources: [], model: "", seconds: 0, camera: camera))
        }
        var useSchema = true
        var useImages = !images.isEmpty
        var extra: [ChatMessage] = []
        var lastProblem = ""
        var attempts = 0
        let start = Date()
        while attempts < 2 {
            let base = ManualPrompt.messages(question: question, body: body, sources: sources,
                                             images: useImages ? images : [:], camera: camera, inWords: !useSchema)
            let request = ChatRequest(model: model, messages: base + extra, temperature: 0.1, maxTokens: 800,
                                      jsonSchema: useSchema ? (name: "manual_answer", schema: ManualAnswer.schema) : nil)
            let reply: ChatReply
            do {
                reply = try await client.chat(request, timeout: timeout)
            } catch let error as AIError {
                if case .http(let status, _) = error, status == 400 || status == 422 {
                    // The server refused part of the request: first the page
                    // pictures, then the schema. Neither counts as a try.
                    if useImages {
                        useImages = false
                        continue
                    }
                    if useSchema {
                        useSchema = false
                        continue
                    }
                }
                return .unavailable(error.description)
            } catch {
                return .unavailable(error.localizedDescription)
            }
            attempts += 1
            switch check(reply.text, sourceCount: sources.count) {
            case .success(var answer):
                // The note on the camera is checked against what the camera
                // reported; a note with another value is left out, not retried.
                var dropped: String?
                if let camera {
                    let checked = camera.check(note: answer.cameraNote)
                    answer.cameraNote = checked.note
                    dropped = checked.dropped
                } else {
                    answer.cameraNote = ""
                }
                return .answered(ManualReply(question: question, answer: answer, sources: sources, model: reply.model,
                                             seconds: Date().timeIntervalSince(start), camera: camera,
                                             cameraNoteDropped: dropped))
            case .failure(let problem):
                lastProblem = problem.description
                extra = [
                    ChatMessage(.assistant, reply.text),
                    ChatMessage(.user, "That answer can't be used: \(problem.description). Answer again, citing only excerpts [1] to [\(sources.count)], or set unsure to true."),
                ]
            }
        }
        return .unavailable("No answer from the AI server: \(lastProblem).")
    }

    /// Decodes an answer and checks its citations against the number of excerpts.
    public static func check(_ text: String, sourceCount: Int) -> Result<ManualAnswer, ManualProblem> {
        var answer: ManualAnswer
        do {
            answer = try ManualAnswer.decode(text)
        } catch let problem as ManualProblem {
            return .failure(problem)
        } catch {
            return .failure(.notJSON)
        }
        let valid = 1...max(1, sourceCount)
        let unknown = (answer.citations + answer.markers).filter { !valid.contains($0) || sourceCount == 0 }
        if !unknown.isEmpty {
            var seen: [Int] = []
            for n in unknown where !seen.contains(n) { seen.append(n) }
            return .failure(.unknownSources(seen))
        }
        if answer.unsure {
            // Nothing is claimed, so nothing needs citing.
            if answer.answer.isEmpty { answer.answer = "The manual doesn't cover this." }
            return .success(answer)
        }
        guard !answer.answer.isEmpty || !answer.steps.isEmpty else { return .failure(.empty) }
        if answer.citations.isEmpty {
            // Markers in the text count as citations when the list was left empty.
            answer.citations = answer.markers
        }
        guard !answer.citations.isEmpty else { return .failure(.noCitations) }
        return .success(answer)
    }
}

// MARK: Test questions

/// One of your test questions, from test-questions.json in the Manuals folder.
public struct TestQuestion: Codable, Sendable, Equatable, Identifiable {
    public var id: String { (body ?? "") + "|" + question }
    public var question: String
    /// The camera to ask about, such as "K-1"; empty or missing for every manual.
    public var body: String?
    /// The pages the answer should cite, as printed on the page.
    public var pages: [Int]
    /// True when the manual doesn't cover it and the answer should say so.
    public var notInManual: Bool

    public init(question: String, body: String?, pages: [Int], notInManual: Bool) {
        self.question = question
        self.body = body
        self.pages = pages
        self.notInManual = notInManual
    }

    private enum CodingKeys: String, CodingKey {
        case question, body, pages, notInManual
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        question = try c.decode(String.self, forKey: .question)
        body = try c.decodeIfPresent(String.self, forKey: .body)
        pages = try c.decodeIfPresent([Int].self, forKey: .pages) ?? []
        notInManual = try c.decodeIfPresent(Bool.self, forKey: .notInManual) ?? false
    }

    public static let fileName = "test-questions.json"

    public static func load(_ data: Data) throws -> [TestQuestion] {
        struct File: Decodable { var questions: [TestQuestion] }
        if let file = try? JSONDecoder().decode(File.self, from: data) { return file.questions }
        return try JSONDecoder().decode([TestQuestion].self, from: data)
    }

    /// Whether an answer passes: the right pages cited, or "not in the
    /// manual" when it should be. `nil` when there's nothing to judge by yet.
    public func judge(_ reply: ManualReply) -> (passed: Bool?, why: String) {
        if notInManual {
            return reply.notInManual ? (true, "Said it's not in the manual, as expected.")
                : (false, "Answered, but this should be \"not in the manual\".")
        }
        if reply.notInManual {
            return (false, "Said it's not in the manual, but it is" + (pages.isEmpty ? "." : " (p. \(list(pages)))."))
        }
        let cited = reply.cited.map { $0.printed ?? $0.page }
        guard !pages.isEmpty else {
            return (nil, "Cited p. \(list(cited)). Add the expected pages to the file to have this checked.")
        }
        let hit = cited.contains { pages.contains($0) }
        return hit ? (true, "Cited p. \(list(cited)); expected p. \(list(pages)).")
            : (false, "Cited p. \(list(cited)), but expected p. \(list(pages)).")
    }

    private func list(_ pages: [Int]) -> String {
        pages.isEmpty ? "none" : pages.map(String.init).joined(separator: ", ")
    }
}

extension TestQuestion {
    /// A starting file: questions to fill in with the pages you find in the
    /// manual. "pages" are the page numbers printed on the page; a question
    /// with "notInManual": true should get "not in the manual".
    public static let exampleFile = """
        {
          "questions": [
            { "body": "K-1", "question": "How do I turn on Astrotracer?", "pages": [] },
            { "body": "K-1", "question": "How do I run Pixel Mapping?", "pages": [] },
            { "body": "K-1", "question": "How do I set AF fine adjustment for one lens?", "pages": [] },
            { "body": "K-1", "question": "Which shutter speeds can I use with Pixel Shift Resolution?", "pages": [] },
            { "body": "KP", "question": "How do I change what the Smart Function dial does?", "pages": [] },
            { "body": "KP", "question": "How long can a Bulb exposure be?", "pages": [] },
            { "body": "K-3 Mark III", "question": "How do I choose between AF.S and AF.C?", "pages": [] },
            { "body": "K-3 Mark III", "question": "How do I save settings to a USER mode?", "pages": [] },
            { "body": "K-1", "question": "How do I stream live video to YouTube?", "pages": [], "notInManual": true },
            { "body": "KP", "question": "How do I pair the camera with an Apple Watch?", "pages": [], "notInManual": true }
          ]
        }
        """
}
