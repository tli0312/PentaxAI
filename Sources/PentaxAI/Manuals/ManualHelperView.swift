import ManualIndex
import SwiftUI

/// Ask a question, get a short answer with the menu steps and the manual
/// pages it came from. A page chip opens that page beside the answer.
struct ManualHelperView: View {
    @ObservedObject var model: ManualHelperModel
    @ObservedObject var library: ManualLibraryModel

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
private struct StateView: View {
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

private struct ProgressRow: View {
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
