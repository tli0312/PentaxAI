import Coach
import ManualIndex
import SwiftUI
import ToolKit

/// Pick what you're about to shoot; the AI reads the camera's settings and
/// flags what doesn't fit, each with why and the manual page that shows how
/// to change it. A finding the camera can change over USB gets an Apply
/// button while the camera is connected; nothing changes until you press it.
struct SettingsCheckView: View {
    @ObservedObject var model: SettingsCheckModel
    @ObservedObject var link: CameraLink

    var body: some View {
        HSplitView {
            VStack(alignment: .leading, spacing: 0) {
                header
                    .padding([.horizontal, .top], 18)
                    .padding(.bottom, 10)
                Divider()
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        result
                    }
                    .padding(18)
                    .frame(maxWidth: 760, alignment: .topLeading)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    .textSelection(.enabled)
                }
            }
            .frame(minWidth: 440)
            if let preview = model.preview {
                PDFPreviewPane(preview: preview) { model.preview = nil }
                    .frame(minWidth: 360, idealWidth: 480)
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            // One-line header; the description is a tooltip, as on the
            // Live View Coach, where a wrapping paragraph in the header once
            // blanked the window.
            Text("Settings Check").font(.title2.weight(.semibold))
                .help("Pick what you're about to shoot. The AI reads your camera's settings and flags what doesn't fit, with the manual page that shows how to change each one. Exposure compensation, aperture, shutter speed, ISO and white balance get an Apply button while the camera is connected; the camera changes only when you press it.")
            // Two rows of five, lined up with the shooting types on Live View
            // and Photo Review.
            VStack(alignment: .leading, spacing: 6) {
                Picker("Shooting", selection: $model.scene) {
                    ForEach(ShootingPlan.Scene.firstRow) { scene in
                        Text(scene.name).tag(scene)
                    }
                }
                Picker("More", selection: $model.scene) {
                    ForEach(ShootingPlan.Scene.secondRow) { scene in
                        Text(scene.name).tag(scene)
                    }
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(maxWidth: 520)
            HStack {
                TextField(model.scene == .ownWords ? "What are you about to shoot? Such as \"birds in flight from a hide\""
                          : "Anything to add, such as \"handheld\" or \"indoors, no flash\" (optional)",
                          text: $model.details)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { model.check() }
                Button(buttonTitle) { model.check() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canCheck)
            }
            HStack(spacing: 8) {
                Image(systemName: "camera").foregroundStyle(.secondary)
                Text(cameraStatus).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var buttonTitle: String {
        if case .checked = model.state { return "Check Again" }
        return "Check Settings"
    }

    private var canCheck: Bool {
        link.isTethered && model.plan.isComplete && !model.isBusy
    }

    private var cameraStatus: String {
        guard link.isTethered, let body = model.helper.connectedBody else {
            return link.hasCamera ? "The camera isn't in Pentax control mode yet."
                : "No camera connected. Connect it over USB in Pentax control mode."
        }
        return "\(body) connected. Its settings are read when you press \(buttonTitle); nothing on the camera changes unless you press Apply on a finding."
    }

    @ViewBuilder
    private var result: some View {
        switch model.state {
        case .idle:
            Text("Each check reads the settings fresh, so change something on the camera and press Check Again to see it pass.")
                .font(.callout)
                .foregroundStyle(.secondary)
        case .readingCamera:
            ProgressRow(text: "Reading the camera…")
        case .reviewing(let name):
            ProgressRow(text: "Asking \(name) to check the settings…")
        case .failed(let why, let camera):
            Label(why, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
            if let camera {
                SettingsGroup(title: "Settings read at \(camera.readAt.formatted(date: .omitted, time: .standard))",
                              settings: camera.settings, open: true)
            }
        case .checked(let result):
            ResultView(result: result, pages: model.pages, open: model.open,
                       offer: { model.canApplyAny ? model.offer(for: $0) : nil },
                       applied: model.applied, apply: model.apply)
            if let note = model.applyNote {
                Text(note).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// A finished check: first how to take this kind of photo and its key
/// settings, then the summary and each finding with its manual page, and the
/// settings that fit or couldn't be checked.
private struct ResultView: View {
    let result: SettingsCheckResult
    let pages: [CameraSetting.Key: ManualHelperModel.State]
    let open: (ManualHit) -> Void
    /// Nil while the camera isn't connected: then no Apply shows.
    let offer: (SettingsFinding) -> SettingsApply.Offer?
    let applied: Set<CameraSetting.Key>
    let apply: (SettingsFinding) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("\(result.camera.body) for \(result.plan.title)").font(.headline)
                Spacer()
                Text("Read at \(result.camera.readAt.formatted(date: .omitted, time: .standard))")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let overview = result.overview {
                OverviewCard(overview: overview)
            }
            Label(result.summary, systemImage: result.findings.isEmpty ? "checkmark.circle.fill"
                  : (result.findings.contains(where: \.mustChange) ? "exclamationmark.circle.fill" : "info.circle.fill"))
                .foregroundStyle(result.findings.isEmpty ? Color.green : Color.primary)
                .fixedSize(horizontal: false, vertical: true)
            if result.overview != nil, !result.findings.isEmpty {
                Text("Setting by setting").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
            }
            ForEach(result.findings) { finding in
                FindingCard(finding: finding, page: pages[finding.key], open: open, offer: offer(finding),
                            applied: applied.contains(finding.key), apply: { apply(finding) })
            }
            if let leftOut = result.leftOut {
                Text("Part of the review was left out: \(leftOut).")
                    .font(.caption2).foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !result.notChecked.isEmpty {
                Text("Not checked, because the app can't name the camera's code yet: "
                     + result.notChecked.map(\.name).joined(separator: ", ") + ".")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            SettingsGroup(title: "Settings that fit (\(result.fits.count))", settings: result.fits, open: false)
            HStack {
                Text("The review is the AI's advice for this kind of shot; the steps and pages come from the manual.")
                    .font(.caption2).foregroundStyle(.tertiary)
                Spacer()
                if !result.model.isEmpty {
                    Text(result.model).font(.caption2).foregroundStyle(.tertiary)
                }
            }
        }
    }
}

/// How to take this kind of photo, then the settings that matter most for
/// it: what to aim for, the camera's value now, and whether it fits or has a
/// finding below.
private struct OverviewCard: View {
    let overview: SettingsOverview

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !overview.approach.isEmpty {
                Text("The approach").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                Text(overview.approach).fixedSize(horizontal: false, vertical: true)
            }
            if !overview.keySettings.isEmpty {
                Text("Key settings").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                    .padding(.top, overview.approach.isEmpty ? 0 : 4)
                Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 6) {
                    ForEach(overview.keySettings) { item in
                        GridRow {
                            Text(item.name).fontWeight(.medium)
                            Text(item.aim).fixedSize(horizontal: false, vertical: true)
                            status(item)
                        }
                    }
                }
                .font(.callout)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.accentColor.opacity(0.06)))
    }

    /// The camera's value now, and whether it fits or has a finding below.
    @ViewBuilder
    private func status(_ item: SettingsOverview.KeySetting) -> some View {
        let now = item.now.map { "Now \($0)" } ?? ""
        switch item.status {
        case .fits:
            Label(now.isEmpty ? "Fits" : now + ", fits", systemImage: "checkmark.circle.fill")
                .foregroundStyle(.green)
                .fixedSize(horizontal: false, vertical: true)
        case .change:
            Label(now.isEmpty ? "Change, see below" : now + ", change below", systemImage: "exclamationmark.circle.fill")
                .foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
        case .check:
            Label(now.isEmpty ? "Worth a look below" : now + ", worth a look below", systemImage: "questionmark.circle.fill")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        case .notRead:
            Text("")
        }
    }
}

/// One setting to change: now and what to set, why, Apply where the camera
/// can take it over USB, and the manual's steps.
private struct FindingCard: View {
    let finding: SettingsFinding
    let page: ManualHelperModel.State?
    let open: (ManualHit) -> Void
    let offer: SettingsApply.Offer?
    let applied: Bool
    let apply: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: finding.mustChange ? "exclamationmark.circle.fill" : "questionmark.circle.fill")
                    .foregroundStyle(finding.mustChange ? Color.orange : Color.yellow)
                Text(finding.name).font(.headline)
                Text(finding.mustChange ? "Change" : "Worth a look")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
            }
            Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 2) {
                GridRow {
                    Text("Now").foregroundStyle(.secondary)
                    Text(finding.now)
                }
                if !finding.changeTo.isEmpty {
                    GridRow {
                        Text("Set to").foregroundStyle(.secondary)
                        Text(finding.changeTo).fontWeight(.medium)
                    }
                }
            }
            .font(.callout)
            if !finding.why.isEmpty {
                Text(finding.why).fixedSize(horizontal: false, vertical: true)
            }
            applyRow
            manual
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.secondary.opacity(0.08)))
    }

    /// Apply for the five settings the camera takes over USB, while it's
    /// connected. The rest show only the manual's steps.
    @ViewBuilder
    private var applyRow: some View {
        switch offer {
        case .apply(let change)?:
            if applied {
                Label("Applied \(change.title)", systemImage: "checkmark").font(.callout).foregroundStyle(.secondary)
            } else {
                Button("Apply \(change.title)") { apply() }
                    .help("Sends \(change.title) to the camera. Nothing else changes.")
            }
        case .cannot(let problem)?:
            if applied {
                Label("Applied", systemImage: "checkmark").font(.callout).foregroundStyle(.secondary)
            } else if case .sameAsNow = problem {
                Text("The camera already has this value.").font(.caption).foregroundStyle(.secondary)
            } else {
                Text("Can't apply from the Mac: \(problem.description). The manual's steps are below.")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        case .manualOnly?, nil:
            EmptyView()
        }
    }

    @ViewBuilder
    private var manual: some View {
        if finding.manualSearch == nil {
            Text("This isn't a menu setting, so there's no manual page for it.")
                .font(.caption).foregroundStyle(.secondary)
        } else if let page {
            VStack(alignment: .leading, spacing: 4) {
                Text("How to change it").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                switch page {
                case .searching:
                    ProgressRow(text: "Finding the page in the manual…")
                default:
                    StateView(state: page, open: open)
                }
            }
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.accentColor.opacity(0.06)))
        }
    }
}

/// A folding list of settings with their values.
private struct SettingsGroup: View {
    let title: String
    let settings: [CameraSetting]
    @State var open: Bool

    var body: some View {
        if !settings.isEmpty {
            DisclosureGroup(title, isExpanded: $open) {
                Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 3) {
                    ForEach(settings) { setting in
                        GridRow {
                            Text(setting.name).foregroundStyle(.secondary)
                            Text(setting.value).foregroundStyle(setting.known ? Color.primary : Color.secondary)
                        }
                    }
                }
                .padding(.top, 4)
            }
            .font(.caption)
        }
    }
}
