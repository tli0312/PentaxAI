import AppKit
import ManualIndex
import SwiftUI

/// The Manuals folder, the download list and what's indexed.
struct ManualLibraryView: View {
    @ObservedObject var library: ManualLibraryModel
    @State private var editingList = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Manuals").font(.title2.weight(.semibold))
                    Text("The Manual Helper answers from the PDFs in this folder. Manuals come only from Ricoh's sites and the search model only from Hugging Face, each only when you press Download.")
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                folderSection
                downloadSection
                searchModelSection
                indexSection
            }
            .padding(20)
            .frame(maxWidth: 760, alignment: .topLeading)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .sheet(isPresented: $editingList) {
            DownloadListEditor(catalog: library.catalog,
                               save: { library.saveCatalog($0) },
                               reset: { library.resetCatalog() })
        }
    }

    // MARK: Folder

    private var folderSection: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline) {
                    Image(systemName: "folder")
                    Text(library.folder.path)
                        .font(.callout.monospaced())
                        .lineLimit(2)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                    Spacer()
                }
                HStack {
                    Button("Choose…") { chooseFolder() }
                    if library.folderIsChosen {
                        Button("Use Project Folder") { library.useProjectFolder() }
                    }
                    Button("Show in Finder") { library.showFolder() }
                    Spacer()
                    Button("Check Folder Again") { library.refresh() }
                        .help("Reads the folder again, for PDFs you added or removed.")
                }
            }
            .padding(4)
        } label: {
            Text("Folder").font(.headline)
        }
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = library.folder
        panel.prompt = "Use This Folder"
        if panel.runModal() == .OK, let url = panel.url {
            library.chooseFolder(url)
        }
    }

    // MARK: Downloads

    private var downloadSection: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(library.catalog.downloads) { entry in
                    DownloadRow(entry: entry, library: library)
                    if entry.id != library.catalog.downloads.last?.id { Divider() }
                }
                if library.catalog.downloads.isEmpty {
                    Text("The list is empty. Add a manual with Edit List.").foregroundStyle(.secondary)
                }
                HStack {
                    Button("Edit List…") { editingList = true }
                    Button("Open Ricoh's Manual Page") { library.openRicohPage() }
                        .help("Ricoh's page that lists every manual, for when a link stops working.")
                    Spacer()
                }
                .padding(.top, 4)
            }
            .padding(4)
        } label: {
            Text("Download from Ricoh").font(.headline)
        }
    }

    // MARK: Search model

    private var searchModelSection: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 8) {
                Text("Finds the right page even when your question uses other words than the manual, such as \"stars\" for Astrotracer. It runs on this Mac, so it needs no AI server. Without it, search goes by keywords only.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(alignment: .center, spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(spec.name).font(.callout.weight(.medium))
                        Text(modelStatus).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    switch library.searchModel {
                    case .missing:
                        Button("Download") { library.downloadSearchModel() }
                    case .downloading(let done, let total):
                        ProgressView(value: Double(done), total: Double(max(total, 1)))
                            .frame(width: 140)
                        Button("Cancel") { library.cancelSearchModelDownload() }
                    case .ready:
                        if library.testingSearchModel {
                            ProgressView().controlSize(.small)
                        }
                        Button("Test") { library.testSearchModel() }
                            .disabled(library.testingSearchModel)
                            .help("Loads the model and checks that it finds the right passage for a question.")
                        Button("Delete") { library.deleteSearchModel() }
                            .help("Removes the model from this Mac. Search goes back to keywords only.")
                    }
                }
                if let problem = library.searchModelProblem {
                    Label(problem, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let test = library.searchModelTest {
                    Text(test).font(.caption)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
                HStack(spacing: 4) {
                    Text("Made by \(spec.maker), \(spec.licence) licence.")
                    Link("Model page", destination: spec.page)
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            .padding(4)
        } label: {
            Text("Search by meaning").font(.headline)
        }
    }

    private var spec: LocalModelSpec { library.modelStore.spec }

    private var modelStatus: String {
        switch library.searchModel {
        case .missing:
            return "Not downloaded. About \(Self.megabytes(spec.totalBytes)) from Hugging Face."
        case .downloading(let done, let total):
            return "Downloading: \(Self.megabytes(done)) of \(Self.megabytes(total))"
        case .ready(let bytes):
            return "On this Mac, \(Self.megabytes(bytes))"
        }
    }

    private static func megabytes(_ bytes: Int64) -> String {
        "\(String(format: "%.0f", Double(bytes) / 1_000_000)) MB"
    }

    // MARK: Index

    private var indexSection: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                if let progress = library.progress {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text(progress).foregroundStyle(.secondary)
                    }
                }
                if let note = library.note {
                    Label(note, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if library.indexed.isEmpty && library.progress == nil {
                    Text(library.files.isEmpty ? "No PDFs in the folder yet." : "Nothing is indexed yet.")
                        .foregroundStyle(.secondary)
                }
                ForEach(library.indexed) { file in
                    IndexedRow(file: file, library: library)
                    if file.id != library.indexed.last?.id { Divider() }
                }
                HStack {
                    Text(searchText).font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("Re-index All") { library.reindexAll() }
                        .disabled(library.progress != nil || library.indexed.isEmpty)
                        .help("Reads every manual again from the start.")
                }
                .padding(.top, 4)
            }
            .padding(4)
        } label: {
            Text("Search index").font(.headline)
        }
    }

    private var searchText: String {
        library.hasSearchModel
            ? "Search uses keywords and \(library.embedModel), which runs on this Mac."
            : "Search goes by keywords only. Download the search model above to search by meaning too."
    }
}

/// One manual in the download list.
private struct DownloadRow: View {
    let entry: ManualDownload
    @ObservedObject var library: ManualLibraryModel

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.title.isEmpty ? entry.body : entry.title).font(.callout.weight(.medium))
                Text(status).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if library.downloading.contains(entry.id) {
                ProgressView().controlSize(.small)
                Text("Downloading…").font(.caption).foregroundStyle(.secondary)
            } else if library.isInFolder(entry) {
                Button("Show") { library.show(entry.fileName) }
                Button("Download Again") { library.download(entry) }
            } else {
                Button("Download") { library.download(entry) }
            }
        }
    }

    private var status: String {
        if library.isInFolder(entry) {
            if let record = library.record(for: entry) {
                let mb = Double(record.bytes) / 1_000_000
                return "\(entry.fileName), \(String(format: "%.1f", mb)) MB, \(record.pages) pages, downloaded \(record.downloadedAt.formatted(date: .abbreviated, time: .omitted))"
            }
            return "\(entry.fileName) is in the folder"
        }
        if let mb = entry.approxMB { return "About \(String(format: "%.0f", mb)) MB, saved as \(entry.fileName)" }
        return "Saved as \(entry.fileName)"
    }
}

/// One indexed manual, with its body.
private struct IndexedRow: View {
    let file: IndexedFile
    @ObservedObject var library: ManualLibraryModel

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(file.name).font(.callout.weight(.medium))
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Picker("Camera", selection: Binding(
                get: { file.body },
                set: { library.setBody($0, for: file.name) }
            )) {
                Text("Unknown").tag("")
                ForEach(choices, id: \.self) { Text($0).tag($0) }
            }
            .labelsHidden()
            .frame(width: 160)
            .help("Which camera this manual is for. Change it if the app guessed wrong.")
        }
    }

    private var choices: [String] {
        var names = library.knownBodies
        if !file.body.isEmpty && !names.contains(file.body) { names.append(file.body) }
        return names
    }

    private var detail: String {
        let meaning = file.hasMeaningSearch && file.embedModel == library.embedModel
        let search = meaning ? "keywords and meaning" : "keywords only"
        return "\(file.pages) pages, \(file.chunks) pieces, searched by \(search)"
    }
}

/// Edits the download list: body, title and Ricoh link for each manual.
private struct DownloadListEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var rows: [ManualDownload]
    @State private var problem: String?
    let save: (ManualCatalog) -> Void
    let reset: () -> Void

    init(catalog: ManualCatalog, save: @escaping (ManualCatalog) -> Void, reset: @escaping () -> Void) {
        _rows = State(initialValue: catalog.downloads)
        self.save = save
        self.reset = reset
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Download list").font(.title3.weight(.semibold))
            Text("Each manual needs the camera's name, as the camera reports it, and Ricoh's link to the PDF. Links must be https on one of Ricoh's sites.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            ScrollView {
                VStack(spacing: 10) {
                    ForEach(rows) { row in
                        DownloadRowEditor(row: binding(for: row.id)) {
                            rows.removeAll { $0.id == row.id }
                        }
                        Divider()
                    }
                }
                .padding(.vertical, 4)
            }
            .frame(minHeight: 280)
            if let problem {
                Text(problem).foregroundStyle(.red).font(.callout)
            }
            HStack {
                Button("Add Manual") {
                    rows.append(ManualDownload(body: "", title: "", url: "https://www.ricoh-imaging.co.jp/english/support/man-pdf/"))
                }
                Button("Reset to Built-in List") {
                    reset()
                    dismiss()
                }
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Save") { trySave() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 640, height: 480)
    }

    /// A row by its id, so removing one while it's shown can't read past the end.
    private func binding(for id: UUID) -> Binding<ManualDownload> {
        Binding(
            get: { rows.first { $0.id == id } ?? ManualDownload(id: id, body: "", title: "", url: "") },
            set: { updated in
                if let i = rows.firstIndex(where: { $0.id == id }) { rows[i] = updated }
            }
        )
    }

    private func trySave() {
        for row in rows {
            if row.body.trimmingCharacters(in: .whitespaces).isEmpty {
                problem = "Every manual needs the camera's name."
                return
            }
            if case .failure(let why) = DownloadPolicy.check(row.url) {
                problem = "\(row.body): \(why.description)"
                return
            }
        }
        let names = rows.map(\.fileName).map { $0.lowercased() }
        if Set(names).count != names.count {
            problem = "Two manuals would be saved under the same name. Give each a different camera or link."
            return
        }
        var cleaned = rows
        for i in cleaned.indices {
            cleaned[i].body = cleaned[i].body.trimmingCharacters(in: .whitespaces)
            cleaned[i].title = cleaned[i].title.trimmingCharacters(in: .whitespaces)
            cleaned[i].url = cleaned[i].url.trimmingCharacters(in: .whitespaces)
        }
        save(ManualCatalog(downloads: cleaned))
        dismiss()
    }
}

/// One manual in the list editor.
private struct DownloadRowEditor: View {
    @Binding var row: ManualDownload
    let remove: () -> Void

    var body: some View {
        HStack(alignment: .top) {
            VStack(spacing: 6) {
                HStack {
                    TextField("Camera, such as K-1", text: $row.body).frame(width: 150)
                    TextField("Title, such as K-1 operating manual", text: $row.title)
                }
                TextField("https://www.ricoh-imaging.co.jp/…", text: $row.url)
                    .font(.callout.monospaced())
                if case .failure(let why) = DownloadPolicy.check(row.url) {
                    Text(why.description).font(.caption).foregroundStyle(.orange)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .textFieldStyle(.roundedBorder)
            Button(action: remove) {
                Image(systemName: "minus.circle")
            }
            .buttonStyle(.borderless)
            .help("Remove this manual from the list")
        }
    }
}
