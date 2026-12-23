import Coach
import ManualIndex
import SwiftUI
import ToolKit

/// Pick what you're about to shoot; Lens Pick picks the best lens from your
/// bag, with a runner-up and an aperture to start from, shown as text.
struct LensPickView: View {
    @ObservedObject var model: LensPickModel
    @ObservedObject var lenses: LensLibraryModel
    @ObservedObject var link: CameraLink
    let openLensSettings: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
                .padding([.horizontal, .top], 18)
                .padding(.bottom, 10)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    content
                }
                .padding(18)
                .frame(maxWidth: 760, alignment: .topLeading)
                .frame(maxWidth: .infinity, alignment: .topLeading)
                .textSelection(.enabled)
            }
        }
        .frame(minWidth: 440)
        // Read which lens is on whenever a camera connects, or another one does.
        .task(id: "\(link.isTethered) \(link.camera?.deviceModel ?? "")") {
            if link.isTethered { await lenses.readMounted() }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            // One-line header; the description is a tooltip, as on the other tabs.
            Text("Lens Pick").font(.title2.weight(.semibold))
                .help("Pick what you're about to shoot. Lens Pick chooses the best lens from the lenses you marked under Settings > Lenses, with a runner-up and an aperture to start from. It never suggests a lens you don't own, and nothing on the camera changes.")
            VStack(alignment: .leading, spacing: 6) {
                Picker("Shooting", selection: $model.scene) {
                    ForEach(ShootingPlan.Scene.firstRow) { Text($0.name).tag($0) }
                }
                Picker("More", selection: $model.scene) {
                    ForEach(ShootingPlan.Scene.secondRow) { Text($0.name).tag($0) }
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(maxWidth: 520)
            HStack {
                TextField(model.scene == .ownWords ? "What are you about to shoot? Such as \"kids' football on a cloudy evening\""
                          : "Anything to add, such as \"from a hide\" or \"handheld at night\" (optional)",
                          text: $model.details)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { model.pick() }
                Button(buttonTitle) { model.pick() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!model.canPick)
            }
            formatRow
            if link.isTethered, let mounted = lenses.mounted {
                HStack(spacing: 8) {
                    Image(systemName: "camera").foregroundStyle(.secondary)
                    Text("On the camera: \(mounted.lens.text)").font(.caption).foregroundStyle(.secondary)
                        .lineLimit(2)
                    if case .askWhich(_, let owned) = mounted.lens {
                        Menu("Which one?") {
                            ForEach(owned) { lens in Button(lens.name) { lenses.chooseManual(lens) } }
                        }
                        .controlSize(.small)
                        .fixedSize()
                    }
                }
            }
        }
    }

    private var buttonTitle: String {
        if case .picked = model.state { return "Pick Again" }
        return "Pick a Lens"
    }

    @ViewBuilder
    private var formatRow: some View {
        if let camera = model.connectedBody {
            HStack(spacing: 8) {
                Image(systemName: "camera").foregroundStyle(.secondary)
                Text("\(camera) connected: \(model.format.name.lowercased()).").font(.caption).foregroundStyle(.secondary)
            }
        } else {
            HStack(spacing: 8) {
                Text("No camera connected. Pick for:").font(.caption).foregroundStyle(.secondary)
                Picker("Format", selection: $model.chosenFormat) {
                    ForEach(CameraFormat.allCases) { Text($0.name).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 200)
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        if lenses.bag.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("Lens Pick picks from the lenses you own, and none are marked yet. Mark them under Settings > Lenses: turn on In my bag for each, or add a lens the list lacks by hand.")
                    .fixedSize(horizontal: false, vertical: true)
                Button("Open Settings > Lenses") { openLensSettings() }
            }
        } else {
            switch model.state {
            case .idle:
                Text("Lens Pick chooses from your \(lenses.bag.owned.count) \(lenses.bag.owned.count == 1 ? "lens" : "lenses"). With no AI server it picks by simple rules for each kind of photo.")
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            case .readingCamera:
                ProgressRow(text: "Reading which lens is on the camera…")
            case .asking(let name):
                ProgressRow(text: "Asking \(name) to pick a lens…")
            case .failed(let why):
                Label(why, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            case .picked(let result):
                PickResultView(result: result)
            }
        }
    }
}

/// A finished pick: the best lens, the runner-up, and where the pick came from.
private struct PickResultView: View {
    let result: LensPickResult

    /// "K-1 for Landscape", or "APS-C for Landscape" with no camera.
    private var title: String {
        (result.body ?? result.format.name) + " for " + result.plan.title
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.headline)
            ChoiceCard(title: result.mountedWon ? "Best pick: already on the camera" : "Best pick",
                       choice: result.pick, scene: result.plan.scene, highlighted: true)
            if let runner = result.runnerUp {
                ChoiceCard(title: "Runner-up", choice: runner, scene: result.plan.scene, highlighted: false)
            }
            switch result.source {
            case .ai(let model):
                Text("Picked by \(model) from your lenses only, in \(String(format: "%.1f", result.seconds)) s.")
                    .font(.caption).foregroundStyle(.secondary)
            case .rules(let why):
                Label(why, systemImage: "info.circle")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let leftOut = result.leftOut {
                Text("Part of the AI's answer was left out: \(leftOut).")
                    .font(.caption2).foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// One lens: its name, what it gives on this camera, why, the aperture to
/// start from, and its notes.
private struct ChoiceCard: View {
    let title: String
    let choice: LensChoice
    let scene: ShootingPlan.Scene
    let highlighted: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            Text(choice.option.name).font(.headline)
            Text(facts).font(.caption).foregroundStyle(.secondary)
            Text(choice.reason).fixedSize(horizontal: false, vertical: true)
            if let aperture = choice.apertureText {
                Label("Start at \(aperture)", systemImage: "camera.aperture")
                    .font(.callout.weight(.medium))
            }
            ForEach(choice.notes(scene: scene), id: \.self) { note in
                Label(note, systemImage: "info.circle")
                    .font(.caption)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10)
            .fill(highlighted ? Color.accentColor.opacity(0.10) : Color.secondary.opacity(0.06)))
    }

    private var facts: String {
        var parts = [choice.option.focalText, choice.option.apertureText]
        if !choice.option.equivalentText.isEmpty { parts.append(choice.option.equivalentText) }
        parts.append(choice.option.autofocus ? "autofocus" : "manual focus")
        return parts.joined(separator: " · ")
    }
}
