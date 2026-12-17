import AppKit
import ManualIndex
import SwiftUI
import ToolKit

/// Ask a question, get a short answer with the menu steps and the manual
/// pages it came from. A page chip opens that page beside the answer.
struct ManualHelperView: View {
    @ObservedObject var model: ManualHelperModel
    @ObservedObject var library: ManualLibraryModel
    let link: CameraLink
    /// Opens Settings > Manuals, where the search model is downloaded.
    var openManualsSettings: () -> Void = {}

    var body: some View {
        HSplitView {
            VStack(alignment: .leading, spacing: 0) {
                header
                    .padding([.horizontal, .top], 18)
                    .padding(.bottom, 10)
                Divider()
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        ForEach(model.entries) { entry in
                            EntryCard(entry: entry, open: model.open)
                        }
                        if model.entries.isEmpty {
                            emptyText
                        }
                        testSection
                    }
                    .padding(18)
                    .frame(maxWidth: 760, alignment: .topLeading)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                }
            }
            .frame(minWidth: 440)
            if let preview = model.preview {
                PDFPreviewPane(preview: preview) { model.preview = nil }
                    .frame(minWidth: 360, idealWidth: 480)
            }
        }
        .onAppear { pickConnectedBody() }
        .onChange(of: library.connectedBody) { pickConnectedBody() }
        .onChange(of: library.indexed) { pickConnectedBody() }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Manual Helper").font(.title2.weight(.semibold))
                Spacer()
                Picker("Camera", selection: $model.body) {
                    Text("All manuals").tag("")
                    ForEach(bodyChoices, id: \.self) { body in
                        Text(body).tag(body)
                    }
                }
                .frame(maxWidth: 220)
            }
            Text("Answers come only from the manuals in your Manuals folder, with the page each part came from.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                TextField("Ask about a setting or a menu, such as \"How do I turn on Astrotracer?\"", text: $model.question)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { model.ask() }
                Button("Ask") { model.ask() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(model.question.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            if let progress = library.progress {
                Label(progress, systemImage: "hourglass").font(.caption).foregroundStyle(.secondary)
            }
            if !library.hasSearchModel && !library.indexed.isEmpty {
                HStack(spacing: 6) {
                    Text("Searching by keywords only. The search model finds pages that use other words than your question.")
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Get It in Settings") { openManualsSettings() }
                        .buttonStyle(.link)
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            CameraBar(model: model, link: link)
        }
    }

    private var bodyChoices: [String] {
        var bodies = library.bodies
        if !model.body.isEmpty && !bodies.contains(model.body) { bodies.append(model.body) }
        return bodies
    }

    @ViewBuilder
    private var emptyText: some View {
        if library.indexed.isEmpty {
            Label("No manuals are indexed yet. Download them or add PDFs under Manuals.", systemImage: "book.closed")
                .foregroundStyle(.secondary)
        } else {
            Text("Indexed: \(library.indexed.map { "\($0.body.isEmpty ? $0.name : $0.body) (\($0.pages) pages)" }.joined(separator: ", ")).")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    /// Picks the connected camera when it has a manual and nothing else is chosen.
    private func pickConnectedBody() {
        guard model.body.isEmpty, let body = library.connectedBody,
              let match = library.bodies.first(where: { ManualCatalog.sameBody($0, body) }) else { return }
        model.body = match
    }

    // MARK: Test questions

    private var testSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Divider().padding(.vertical, 6)
            HStack {
                Text("Test questions").font(.headline)
                Spacer()
                Button("Make Test File") { model.makeTestFile() }
                    .help("Starts \(TestQuestion.fileName) in the Manuals folder, with example questions to fill in.")
                Button(model.testsRunning ? "Running…" : "Run Test Questions") { model.runTests() }
                    .disabled(model.testsRunning)
            }
            Text("Asks every question in \(TestQuestion.fileName) and checks that each answer cites the pages you wrote down, or says \"not in the manual\" when it should.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let note = model.testsNote {
                Text(note).font(.callout.weight(.medium))
            }
            ForEach(model.testRows) { row in
                TestRowView(row: row, open: model.open)
            }
        }
    }
}

/// One question and its answer.
private struct EntryCard: View {
    let entry: ManualHelperModel.Entry
    let open: (ManualHit) -> Void

    private var reply: ManualReply? {
        if case .answered(let reply) = entry.state { return reply }
        return nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(entry.question).font(.headline)
                Spacer()
                if !entry.body.isEmpty {
                    Text(entry.body).font(.caption).foregroundStyle(.secondary)
                }
            }
            StateView(state: entry.state, open: open)
            if let camera = entry.camera {
                CameraNoteView(camera: camera, question: entry.question, reply: reply)
            }
            if let note = entry.searchNote {
                Label(note, systemImage: "info.circle").font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.secondary.opacity(0.08)))
        .textSelection(.enabled)
    }
}

/// An answer, or where getting one stands.
struct StateView: View {
    let state: ManualHelperModel.State
    let open: (ManualHit) -> Void

    var body: some View {
        switch state {
        case .searching:
            ProgressRow(text: "Searching the manuals…")
        case .answering(let model):
            ProgressRow(text: "Asking \(model)…")
        case .answered(let reply):
            AnswerView(reply: reply, open: open)
        case .pagesOnly(let why, let hits):
            VStack(alignment: .leading, spacing: 6) {
                Text(why).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                ForEach(hits.prefix(5)) { hit in
                    HStack(alignment: .firstTextBaseline) {
                        PageChip(hit: hit, open: open)
                        Text(hit.heading.isEmpty ? String(hit.text.prefix(90)) : hit.heading)
                            .lineLimit(1)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        case .failed(let why):
            Label(why, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
        }
    }
}

struct ProgressRow: View {
    let text: String

    var body: some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small)
            Text(text).foregroundStyle(.secondary)
        }
    }
}

private struct AnswerView: View {
    let reply: ManualReply
    let open: (ManualHit) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if reply.notInManual {
                Label("Not in the manual", systemImage: "book.closed").font(.callout.weight(.semibold))
                Text(reply.answer.answer).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if !reply.sources.isEmpty {
                    HStack {
                        Text("Closest pages:").font(.caption).foregroundStyle(.secondary)
                        ForEach(reply.sources.prefix(3)) { PageChip(hit: $0, open: open) }
                    }
                }
            } else {
                Text(reply.answer.answer).fixedSize(horizontal: false, vertical: true)
                if !reply.answer.steps.isEmpty {
                    VStack(alignment: .leading, spacing: 3) {
                        ForEach(Array(reply.answer.steps.enumerated()), id: \.offset) { i, step in
                            HStack(alignment: .firstTextBaseline, spacing: 6) {
                                Text("\(i + 1).").monospacedDigit().foregroundStyle(.secondary)
                                Text(step).fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                }
                HStack {
                    ForEach(reply.cited) { PageChip(hit: $0, number: number(of: $0), open: open) }
                    Spacer()
                    if !reply.model.isEmpty {
                        Text(reply.model).font(.caption2).foregroundStyle(.tertiary)
                    }
                }
            }
            SourcesList(sources: reply.sources, open: open)
        }
    }

    private func number(of hit: ManualHit) -> Int? {
        reply.sources.firstIndex(of: hit).map { $0 + 1 }
    }
}

/// The excerpts the model was given, to see why an answer came out as it did.
struct SourcesList: View {
    let sources: [ManualHit]
    let open: (ManualHit) -> Void

    var body: some View {
        if !sources.isEmpty {
            DisclosureGroup("Pages searched (\(sources.count))") {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(Array(sources.enumerated()), id: \.offset) { i, hit in
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            PageChip(hit: hit, number: i + 1, open: open)
                            Text(preview(hit)).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                        }
                    }
                }
                .padding(.top, 4)
            }
            .font(.caption)
        }
    }

    private func preview(_ hit: ManualHit) -> String {
        var text = hit.text
        if !hit.heading.isEmpty, text.hasPrefix(hit.heading) { text = String(text.dropFirst(hit.heading.count)) }
        let lead = hit.heading.isEmpty ? "" : hit.heading + ": "
        let flat = text.split(whereSeparator: \.isNewline).joined(separator: " ")
        return lead + String(flat.prefix(160))
    }
}

/// A citation: the body and page, which opens the page.
struct PageChip: View {
    let hit: ManualHit
    var number: Int?
    let open: (ManualHit) -> Void

    var body: some View {
        Button {
            open(hit)
        } label: {
            Text((number.map { "[\($0)] " } ?? "") + (hit.body.isEmpty ? "" : hit.body + " ") + hit.pageLabel)
                .font(.caption.weight(.medium))
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(Capsule().fill(Color.accentColor.opacity(0.15)))
        }
        .buttonStyle(.plain)
        .help(hit.heading.isEmpty ? hit.fileName : "\(hit.heading), \(hit.fileName)")
    }
}

private struct TestRowView: View {
    let row: ManualHelperModel.TestRow
    let open: (ManualHit) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Image(systemName: icon).foregroundStyle(color)
                Text(row.question.question).font(.callout.weight(.medium))
                Spacer()
                if let body = row.question.body, !body.isEmpty {
                    Text(body).font(.caption).foregroundStyle(.secondary)
                }
            }
            if !row.why.isEmpty {
                Text(row.why).font(.caption).foregroundStyle(.secondary)
            }
            if case .answered(let reply) = row.state {
                if !reply.notInManual {
                    Text(reply.answer.answer).font(.caption).fixedSize(horizontal: false, vertical: true)
                    HStack { ForEach(reply.cited) { PageChip(hit: $0, open: open) } }
                }
                SourcesList(sources: reply.sources, open: open)
            } else if case .pagesOnly(_, let hits) = row.state {
                SourcesList(sources: hits, open: open)
            } else if case .searching = row.state {
                ProgressRow(text: "Waiting…")
            }
        }
        .padding(.vertical, 4)
    }

    private var icon: String {
        switch row.passed {
        case .some(true): return "checkmark.circle.fill"
        case .some(false): return "xmark.circle.fill"
        case .none: return "questionmark.circle"
        }
    }

    private var color: Color {
        switch row.passed {
        case .some(true): return .green
        case .some(false): return .red
        case .none: return .secondary
        }
    }
}

// MARK: The camera's settings

/// Whether answers include the connected camera's settings, and the
/// settings as last read. Watches the camera link on its own, so the rest of
/// the screen doesn't redraw each time the camera's status changes.
private struct CameraBar: View {
    @ObservedObject var model: ManualHelperModel
    @ObservedObject var link: CameraLink
    @State private var showSettings = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Image(systemName: "camera").foregroundStyle(.secondary)
                Text(status).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                Toggle("Use camera settings", isOn: $model.useCamera)
                    .toggleStyle(.checkbox)
                    .font(.caption)
                    .help("Reads the connected camera's settings for each question and shows them beside the answer. Nothing on the camera is changed.")
                if link.isTethered {
                    Button(showSettings ? "Hide Settings" : "Show Settings") {
                        showSettings.toggle()
                        if showSettings { model.refreshCamera() }
                    }
                    .font(.caption)
                }
            }
            if showSettings && link.isTethered {
                CameraSettingsList(model: model)
            }
        }
    }

    private var status: String {
        guard link.isTethered, let body = model.connectedBody else {
            return link.hasCamera ? "The camera isn't in Pentax control mode, so answers come from the manual alone."
                : "No camera connected. Answers come from the manual alone."
        }
        return model.useCamera ? "\(body) connected: each answer shows how it's set right now. Read only; nothing is changed."
            : "\(body) connected. Its settings aren't read while the box is off."
    }
}

/// Every setting the helper read, with the camera's own code, for checking
/// that the names match what the camera shows.
private struct CameraSettingsList: View {
    @ObservedObject var model: ManualHelperModel

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                if let snapshot = model.lastSnapshot {
                    Text("\(snapshot.body), read at \(snapshot.readAt.formatted(date: .omitted, time: .standard))")
                        .font(.caption.weight(.medium))
                }
                Spacer()
                if let snapshot = model.lastSnapshot {
                    Button("Copy") { Self.copy(snapshot, changes: model.blockChanges) }
                        .font(.caption)
                        .help("Copies the list and the changes since the last read, to paste into a message.")
                }
                Button(model.readingCamera ? "Reading…" : "Read Again") { model.refreshCamera() }
                    .font(.caption)
                    .disabled(model.readingCamera)
            }
            if let snapshot = model.lastSnapshot {
                Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 3) {
                    ForEach(snapshot.settings) { setting in
                        GridRow {
                            Text(setting.name).foregroundStyle(.secondary)
                            Text(setting.value).foregroundStyle(setting.known ? Color.primary : Color.secondary)
                            Text(setting.source + (setting.known ? "" : ", not sent to the model"))
                                .foregroundStyle(.tertiary)
                        }
                    }
                }
                .font(.caption)
                .textSelection(.enabled)
                if !model.blockChanges.isEmpty {
                    Text("Changed in the status block since the last read (offset: before → now): "
                         + model.blockChanges.map(\.text).joined(separator: ",  "))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else if model.readingCamera {
                ProgressRow(text: "Reading the camera…")
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.secondary.opacity(0.06)))
    }

    /// The list as text: one line per setting with its source, then the changes.
    static func copy(_ snapshot: CameraSnapshot, changes: [PentaxStatusBlock.Change]) {
        var lines = ["\(snapshot.body), read at \(snapshot.readAt.formatted(date: .omitted, time: .standard))"]
        lines += snapshot.settings.map { "\($0.name): \($0.value) (\($0.source))" }
        if !changes.isEmpty {
            lines.append("Changed since the last read: " + changes.map(\.text).joined(separator: ", "))
        }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(lines.joined(separator: "\n"), forType: .string)
    }
}

/// Under an answer: how the camera is set for what the question is about,
/// and the model's sentence on it.
private struct CameraNoteView: View {
    let camera: CameraSnapshot
    let question: String
    let reply: ManualReply?

    var body: some View {
        let settings = camera.relevant(to: question)
        let note = reply?.answer.cameraNote ?? ""
        if !settings.isEmpty || !note.isEmpty || reply?.cameraNoteDropped != nil {
            VStack(alignment: .leading, spacing: 4) {
                if !settings.isEmpty {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text("Your \(camera.body) now:").font(.caption.weight(.semibold))
                        Text(settings.map { "\($0.name): \($0.value)" }.joined(separator: "  ·  "))
                            .font(.caption)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                if !note.isEmpty {
                    Text(note).font(.callout).fixedSize(horizontal: false, vertical: true)
                }
                if let dropped = reply?.cameraNoteDropped {
                    Text("A note on your camera was left out: \(dropped).")
                        .font(.caption2).foregroundStyle(.tertiary)
                }
            }
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.accentColor.opacity(0.08)))
            .help("Read from the camera over USB at \(camera.readAt.formatted(date: .omitted, time: .standard)).")
        }
    }
}
