import AIClient
import AppKit
import Reports
import SwiftUI
import UniformTypeIdentifiers

/// The AI Server page under Settings: saved server profiles, their
/// addresses, key and models, Test Connection, import and export.
struct AISettingsView: View {
    @ObservedObject var store: AISettingsStore
    @ObservedObject var status: AIStatusMonitor
    @State private var selectedID: UUID?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("PentaxAI asks an AI server on your own network to explain test results in plain words. Any OpenAI-compatible server works, such as LiteLLM, Ollama or LM Studio. Nothing is sent anywhere else, and every test still shows its numbers when the server is off.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                profilesSection
                if let profile = store.settings.profiles.first(where: { $0.id == selectedID }) {
                    ProfileEditor(store: store, status: status, profile: profile)
                        .id(profile.id)
                }
            }
            .padding(18)
            .frame(maxWidth: 760, alignment: .topLeading)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .onAppear {
            if selectedID == nil { selectedID = store.active?.id }
        }
    }

    private var profilesSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Servers").font(.headline)
                Spacer()
                Button("Import…") { importProfile() }
                Button {
                    selectedID = store.addProfile().id
                } label: {
                    Label("Add Server", systemImage: "plus")
                }
            }
            if store.settings.profiles.isEmpty {
                Text("No server yet. Choose Add Server and enter your server's address, such as \(ServerProfile.exampleServerURL).")
                    .foregroundStyle(.secondary)
            }
            ForEach(store.settings.profiles) { profile in
                HStack(spacing: 10) {
                    Image(systemName: profile.id == store.active?.id ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(profile.id == store.active?.id ? Color.accentColor : Color.secondary)
                    Text(profile.name).fontWeight(profile.id == selectedID ? .semibold : .regular)
                    Text(profile.serverURL.isEmpty ? "no address" : profile.serverURL)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer()
                    if profile.id != store.active?.id {
                        Button("Use") { store.activate(profile.id) }
                            .buttonStyle(.borderless)
                    } else {
                        Text("In use").font(.caption).foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 4)
                .padding(.horizontal, 8)
                .background(RoundedRectangle(cornerRadius: 6)
                    .fill(profile.id == selectedID ? Color.accentColor.opacity(0.12) : Color.clear))
                .contentShape(Rectangle())
                .onTapGesture { selectedID = profile.id }
            }
        }
    }

    private func importProfile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        panel.message = "Choose a server profile exported from PentaxAI."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let profile = try store.importProfile(try Data(contentsOf: url))
            selectedID = profile.id
        } catch {
            let alert = NSAlert()
            alert.messageText = "Couldn't import that file"
            alert.informativeText = String(describing: error)
            alert.runModal()
        }
    }
}

/// One profile's fields, Test Connection and the model pickers.
private struct ProfileEditor: View {
    @ObservedObject var store: AISettingsStore
    @ObservedObject var status: AIStatusMonitor
    @State var profile: ServerProfile
    @State private var apiKey = ""
    @State private var savedKey = ""
    @State private var models: [String] = []
    @State private var testing = false
    @State private var testLines: [(ok: Bool, text: String)] = []
    @State private var includeKeyInExport = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 8) {
                GridRow {
                    Text("Name").foregroundStyle(.secondary)
                    TextField("Home server", text: $profile.name)
                }
                GridRow {
                    Text("Server address").foregroundStyle(.secondary)
                    TextField(ServerProfile.exampleServerURL, text: $profile.serverURL)
                }
                GridRow {
                    Text("Backup address").foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 2) {
                        TextField("Optional, e.g. \(ServerProfile.exampleBackupURL)", text: $profile.backupURL)
                        Text("Tried when the server address doesn't answer, such as the same server by its IP address.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                GridRow {
                    Text("API key").foregroundStyle(.secondary)
                    HStack {
                        SecureField("Leave empty if the server needs none", text: $apiKey)
                            .onSubmit(saveKey)
                        Button("Save Key", action: saveKey).disabled(apiKey == savedKey)
                    }
                }
                GridRow {
                    Text("")
                    Text("The key is kept in your Mac's Keychain, not in the app's settings.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                GridRow {
                    Text("")
                    Toggle("Allow a public address", isOn: $profile.allowPublicAddress)
                        .help("Off: only addresses on your own network are used, so a typo can't send results to the internet.")
                }
            }
            HStack {
                Button {
                    Task { await testConnection() }
                } label: {
                    Label("Test Connection", systemImage: "bolt.horizontal")
                }
                .disabled(testing || profile.serverURL.trimmingCharacters(in: .whitespaces).isEmpty)
                if testing { ProgressView().controlSize(.small) }
                Spacer()
                if profile.id != store.active?.id {
                    Button("Use This Server") { store.activate(profile.id) }
                }
            }
            if !testLines.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(Array(testLines.enumerated()), id: \.offset) { _, line in
                        Label(line.text, systemImage: line.ok ? "checkmark.circle.fill" : "xmark.octagon.fill")
                            .foregroundStyle(line.ok ? Color.green : Color.red)
                            .font(.callout)
                    }
                }
                .textSelection(.enabled)
            }

            Text("Models").font(.headline).padding(.top, 6)
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 8) {
                modelRow("Quick model", "Report summaries and anything you wait on.", $profile.quickModel)
                modelRow("Careful model", "Explain in depth, only when you ask. Optional.", $profile.carefulModel)
                modelRow("Embedding model", "Searching the camera manuals by meaning, such as a BGE model. Optional: without it the Manual Helper searches by keywords.", $profile.embeddingModel)
                GridRow {
                    Text("Picture size").foregroundStyle(.secondary)
                    Stepper(value: $profile.imageLongEdge, in: 512...2048, step: 256) {
                        Text("\(profile.imageLongEdge) px long edge")
                    }
                }
            }
            if models.isEmpty {
                Text("Test Connection fills the model lists from the server. You can also type a model name.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            HStack {
                Toggle("Include the API key", isOn: $includeKeyInExport)
                Button("Export…") { exportProfile() }
                Spacer()
                Button("Delete Server", role: .destructive) { store.remove(profile.id) }
            }
            .padding(.top, 6)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.secondary.opacity(0.25)))
        .onAppear {
            apiKey = store.apiKey(for: profile.id)
            savedKey = apiKey
        }
        .onChange(of: profile) { _, updated in store.update(updated) }
    }

    @ViewBuilder
    private func modelRow(_ title: String, _ note: String, _ value: Binding<String>) -> some View {
        GridRow(alignment: .top) {
            Text(title).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    TextField("Model name", text: value)
                    if !models.isEmpty {
                        Menu("Choose") {
                            Button("None") { value.wrappedValue = "" }
                            Divider()
                            ForEach(models, id: \.self) { id in
                                Button(id) { value.wrappedValue = id }
                            }
                        }
                        .fixedSize()
                    }
                }
                Text(note).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func saveKey() {
        if store.setAPIKey(apiKey, for: profile.id) {
            savedKey = apiKey
        } else {
            testLines = [(false, "The Keychain didn't save the key.")]
        }
    }

    /// Asks for the model list, then sends the quick model one tiny
    /// question, and the embedding model one line, so each setting is checked.
    private func testConnection() async {
        if apiKey != savedKey { saveKey() }
        testing = true
        testLines = []
        defer { testing = false }
        let client: AIClient
        switch store.client(for: profile) {
        case .success(let made): client = made
        case .failure(let error):
            testLines = [(false, error.description)]
            return
        }
        do {
            let list = try await client.models()
            models = list.ids
            var line = String(format: "The server answered in %.2f s with %d models.", list.seconds, list.ids.count)
            if list.usedBackup { line += " Only the backup address answered." }
            testLines.append((true, line))
        } catch let error as AIError {
            testLines.append((false, error.description))
            return
        } catch {
            testLines.append((false, error.localizedDescription))
            return
        }
        for (name, model) in [("Quick model", profile.quickModel), ("Careful model", profile.carefulModel)] where !model.isEmpty {
            if !models.isEmpty && !models.contains(model) {
                testLines.append((false, "\(name) \(model) isn't in the server's model list."))
                continue
            }
            let request = ChatRequest(model: model, messages: [ChatMessage(.user, "Reply with the single word OK.")],
                                      temperature: 0, maxTokens: 400)
            do {
                let timeout = name == "Quick model" ? AIClient.quickTimeout : AIClient.carefulTimeout
                let reply = try await client.chat(request, timeout: timeout)
                let said = reply.text.isEmpty ? "an empty reply" : "\"\(reply.text.prefix(40))\""
                testLines.append((true, String(format: "%@ %@ answered %@ in %.1f s.", name, model, said, reply.seconds)))
            } catch let error as AIError {
                testLines.append((false, "\(name) \(model): \(error.description)"))
            } catch {
                testLines.append((false, "\(name) \(model): \(error.localizedDescription)"))
            }
        }
        if !profile.embeddingModel.isEmpty {
            do {
                let vectors = try await client.embed(["Pixel Mapping"], model: profile.embeddingModel)
                testLines.append((true, "Embedding model \(profile.embeddingModel) gave a vector of \(vectors[0].count) numbers."))
            } catch let error as AIError {
                testLines.append((false, "Embedding model \(profile.embeddingModel): \(error.description)"))
            } catch {
                testLines.append((false, "Embedding model \(profile.embeddingModel): \(error.localizedDescription)"))
            }
        }
        await status.checkNow()
    }

    private func exportProfile() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "\(profile.name).pentaxai-profile.json"
        panel.message = includeKeyInExport
            ? "The file will include the API key. Keep it somewhere private."
            : "The API key is left out of the file."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try store.exportData(profile, includeKey: includeKeyInExport).write(to: url, options: .atomic)
        } catch {
            testLines = [(false, "Couldn't export: \(error.localizedDescription)")]
        }
    }
}

/// The Thresholds page under Settings: the numbers every report's verdict
/// comes from. They used to sit on the AI Server page.
struct ThresholdsView: View {
    @ObservedObject var store: AISettingsStore

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("Each report's verdict comes from these numbers, not from the AI. The AI summary only explains the verdict in plain words.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                ThresholdsEditor(store: store)
                Divider()
                ReportThresholdsEditor(store: store)
            }
            .padding(18)
            .frame(maxWidth: 760, alignment: .topLeading)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
    }
}

/// The thresholds a hot pixel check is judged by.
private struct ThresholdsEditor: View {
    @ObservedObject var store: AISettingsStore

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Hot Pixel Report thresholds").font(.headline)
                Spacer()
                Button("Restore Defaults") { store.thresholds = .standard }
                    .disabled(store.thresholds == .standard)
            }
            Text("The verdict comes from these numbers, not from the AI. Only hot pixels visible in photos (level 200 and up) count. Medium and faint ones stay hidden in normal photos.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 6) {
                stepper("Keep an eye on it from", "new visible ones since the last check", \.watchNewBright, 1...50)
                stepper("Worth acting on from", "new visible ones since the last check", \.actNewBright, 1...200)
                stepper("Keep an eye on it from", "visible ones in all", \.watchTotalBright, 1...500)
                stepper("Worth acting on from", "visible ones in all", \.actTotalBright, 1...2000)
                stepper("A fair comparison within", "°C of camera temperature", \.comparableTemperature, 1...30)
                stepper("Judge dark frames of", "seconds or longer", \.shortestExposure, 1...60)
                stepper("A fair comparison within", "levels of where counting starts", \.comparableLevel, 1...100)
            }
        }
    }

    private func stepper(_ title: String, _ unit: String, _ path: WritableKeyPath<HotPixelThresholds, Int>,
                         _ range: ClosedRange<Int>) -> some View {
        GridRow {
            Text(title).foregroundStyle(.secondary)
            Stepper(value: Binding(get: { store.thresholds[keyPath: path] },
                                   set: { store.thresholds[keyPath: path] = $0 }),
                    in: range) {
                Text("\(store.thresholds[keyPath: path]) \(unit)").monospacedDigit()
            }
        }
    }
}

/// The thresholds of the other reports. Each verdict comes from these, not from the AI.
private struct ReportThresholdsEditor: View {
    @ObservedObject var store: AISettingsStore

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Other report thresholds").font(.headline)
                Spacer()
                Button("Restore Defaults") { store.reportThresholds = .standard }
                    .disabled(store.reportThresholds == .standard)
            }
            Text("Runs are compared only with earlier runs of the same body, and for the AF Fine-Tune and Lens Test, the same lens.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 6) {
                Group {
                    heading("AF Fine-Tune")
                    stepper("Clear winner when ahead by", "% of settings not next to it", \.fineTune.clearMarginPercent, 1...30)
                    stepper("Too uneven when repeats differ by over", "%", \.fineTune.repeatSpreadPercent, 1...50)
                    stepper("Keep an eye on it when the last run differs by", "steps or more", \.fineTune.disagreeSteps, 1...10)
                }
                Group {
                    heading("Lens Test")
                    stepper("Keep an eye on it when one side trails by", "% or more", \.lens.watchSideGapPercent, 1...60)
                    stepper("Worth acting on when the same side trails by", "% or more at two apertures", \.lens.actSideGapPercent, 1...80)
                    stepper("Keep an eye on it when the centre loses", "% or more since the last run", \.lens.dropWatchPercent, 1...60)
                }
                Group {
                    heading("Star Focus")
                    stepper("Keep an eye on it when more points than", "break the V shape", \.star.maxOutOfOrder, 0...10)
                    stepper("A point breaks the V shape when off by over", "%", \.star.tolerancePercent, 1...30)
                    stepper("Keep an eye on it when a shot finds fewer than", "stars", \.star.fewestStars, 1...50)
                }
                Group {
                    heading("Camera Health")
                    stepper("Keep an eye on it when dust spots rise by", "or more", \.health.dustIncrease, 1...50)
                    stepper("Keep an eye on it when dark dust spots rise by", "or more", \.health.darkDustIncrease, 1...20)
                }
            }
        }
    }

    private func heading(_ title: String) -> some View {
        GridRow {
            Text(title).font(.subheadline.weight(.semibold)).padding(.top, 4)
                .gridCellColumns(2)
        }
    }

    private func stepper(_ title: String, _ unit: String, _ path: WritableKeyPath<ReportThresholds, Int>,
                         _ range: ClosedRange<Int>) -> some View {
        GridRow {
            Text(title).foregroundStyle(.secondary)
            Stepper(value: Binding(get: { store.reportThresholds[keyPath: path] },
                                   set: { store.reportThresholds[keyPath: path] = $0 }),
                    in: range) {
                let value = store.reportThresholds[keyPath: path]
                Text(unit.hasPrefix("%") ? "\(value)\(unit)" : "\(value) \(unit)").monospacedDigit()
            }
        }
    }
}
