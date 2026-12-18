import Coach
import SwiftUI
import ToolKit

/// Live view from the camera with the readings worked out on the Mac and one
/// tip at a time from the quick model. The exposure controls under live view
/// and a tip's Apply button change the camera's settings, and only when you
/// use them. The focus buttons move focus, and Take Picture is the only way
/// the shutter fires from here.
struct CoachView: View {
    @ObservedObject var model: CoachModel
    @ObservedObject var link: CameraLink
    /// For the capture folder and the Review button after a shot.
    @ObservedObject var app: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
                .padding([.horizontal, .top], 18)
                .padding(.bottom, 10)
            Divider()
            // Everything here fits the window's default width: the controls
            // wrap onto more rows instead of making the page wider than the
            // window, and the left side scrolls when the window is short.
            HStack(alignment: .top, spacing: 0) {
                ScrollView {
                    VStack(spacing: 0) {
                        liveView
                        PreFilterBadges(badges: model.badges)
                            .padding(.horizontal, 14)
                            .padding(.top, 8)
                        focusBar
                            .padding(.horizontal, 14)
                            .padding(.top, 10)
                        exposureBar
                            .padding(.horizontal, 14)
                            .padding(.top, 10)
                        tipStrip
                            .padding(14)
                    }
                }
                .frame(minWidth: 400, maxWidth: .infinity)
                Divider()
                ScrollView {
                    readingsPane
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                        .textSelection(.enabled)
                }
                .frame(width: 260)
            }
        }
        .onDisappear { model.stopLiveView() }
    }

    // MARK: Header

    static let about = "Shows live view with readings worked out on your Mac, and asks the AI for one tip at a time. The camera's settings change only when you press Apply on a tip or pick a value under the picture, and a photo is taken only when you press Take Picture."

    /// The header: title, then shooting mode, Auto tips, Start Live View and
    /// Coach on one row, then the camera line.
    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                // The page's description is a tooltip: as a wrapping
                // paragraph here it left the whole window blank on
                // macOS 26 (Tong's runs pinned it to that one Text).
                Text("Live View").font(.title2.weight(.semibold))
                    .help(Self.about)
                Spacer()
                if link.liveViewActive {
                    Text(String(format: "%.0f frames a second", model.framesPerSecond))
                        .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                }
            }
            HStack(alignment: .top, spacing: 12) {
                // Two rows of the same choice, as on Photo Review.
                VStack(alignment: .leading, spacing: 6) {
                    Picker("Shooting", selection: $model.mode) {
                        ForEach(ShootingMode.firstRow) { mode in
                            Text(mode.name).tag(mode)
                        }
                    }
                    Picker("More", selection: $model.mode) {
                        ForEach(ShootingMode.secondRow) { mode in
                            Text(mode.name).tag(mode)
                        }
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(maxWidth: 520)
                Toggle("Auto tips", isOn: $model.autoTips)
                    .help("Ask for a tip by itself when the view has been steady for 2 seconds and the view or the readings changed, at most once every 5 seconds. While nothing changes, no call goes to the AI server.")
                Spacer()
                if link.liveViewActive {
                    Button("Stop Live View") { model.stopLiveView() }
                } else {
                    Button("Start Live View") { model.startLiveView() }
                        .disabled(!link.isTethered || model.body == nil)
                }
                Button("Coach Now") { model.coach() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!link.liveViewActive || model.readings == nil)
                    .help("Ask for a tip now, even when the view hasn't changed since the last one.")
            }
            HStack(spacing: 8) {
                Image(systemName: "camera").foregroundStyle(.secondary)
                Text(cameraStatus).font(.caption).foregroundStyle(.secondary)
            }
            GuideRow(mode: model.mode)
        }
    }

    private var cameraStatus: String {
        guard link.isTethered, let body = model.body else {
            return link.hasCamera ? "The camera isn't in Pentax control mode yet."
                : "No camera connected. Connect it over USB in Pentax control mode."
        }
        if link.liveViewActive { return "\(body) in live view. The shutter fires only when you press Take Picture." }
        return "\(body) connected. Press Start Live View."
    }

    // MARK: Live view

    private var liveView: some View {
        ZStack {
            Rectangle().fill(Color.black)
            if let frame = model.frame {
                Image(decorative: frame, scale: 1)
                    .resizable()
                    .interpolation(.medium)
                    .aspectRatio(contentMode: .fit)
            } else {
                Text(link.liveViewActive ? "Waiting for the first frame…" : "Live view is off.")
                    .foregroundStyle(.white.opacity(0.7))
            }
            if !model.warnings.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(model.warnings) { warning in
                        Label(PreFilter.screenText(warning, source: .liveView), systemImage: icon(for: warning.kind))
                            .font(.callout.weight(.medium))
                            .padding(.horizontal, 8).padding(.vertical, 4)
                            .background(.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 6))
                            .foregroundStyle(.yellow)
                    }
                }
                .padding(10)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
        .aspectRatio(3.0 / 2.0, contentMode: .fit)
    }

    private func icon(for kind: CoachWarning.Kind) -> String {
        switch kind {
        case .highlights: return "sun.max.trianglebadge.exclamationmark"
        case .shadows: return "moon.fill"
        case .tilt: return "level"
        case .motion: return "hand.raised"
        case .focus: return "scope"
        }
    }

    // MARK: Focus and Take Picture

    /// PentaxUtility's focus buttons and Take Photo, for the coach's page.
    /// Focus moves need live view on, and the camera and lens in AF.
    private var focusBar: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 4) {
                Text("Focus").font(.headline).padding(.trailing, 4)
                focusButton("◀◀◀", steps: -5, help: "Nearer, large step")
                focusButton("◀◀", steps: -2, help: "Nearer")
                focusButton("◀", steps: -1, help: "Nearer, small step")
                Button("AF") { model.autofocus() }
                    .disabled(!link.isTethered || model.isTakingPicture)
                    .help("Autofocus without taking a picture.")
                focusButton("▶", steps: 1, help: "Farther, small step")
                focusButton("▶▶", steps: 2, help: "Farther")
                focusButton("▶▶▶", steps: 5, help: "Farther, large step")
                Spacer(minLength: 0)
            }
            .controlSize(.small)
            HStack(spacing: 10) {
                Toggle("Reverse", isOn: $model.reverseFocus)
                    .help("Swap near and far, if the lens turns the other way.")
                Toggle("AF first", isOn: $model.autofocusOnShot)
                    .help("Autofocus before each picture. Turn off to keep focus where the buttons put it.")
                Spacer(minLength: 8)
                Button {
                    model.takePicture()
                } label: {
                    Label(model.isTakingPicture ? "Taking…" : "Take Picture", systemImage: "camera.fill")
                }
                .buttonStyle(.borderedProminent)
                .disabled(!link.isTethered || model.isTakingPicture)
                .help("Take a picture and save it to the folder shown below. The camera keeps its own copy on the card.")
            }
            if let note = model.shotNote {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(note).font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if let photo = model.lastPhoto {
                        Button("Show in Finder") { model.revealLastPhoto() }
                            .buttonStyle(.link).font(.caption)
                        Button("Review") { app.reviewPhoto(photo) }
                            .buttonStyle(.link).font(.caption)
                            .help("Open this photo on the Photo Review tab. Live view stops when you leave this tab.")
                    }
                }
            }
            captureFolderRow
        }
    }

    /// Where Take Picture saves. Photo Review opens this folder unless
    /// another one was picked there.
    private var captureFolderRow: some View {
        HStack(spacing: 8) {
            Image(systemName: "folder").foregroundStyle(.secondary)
            Text("Saves to \(FolderText.short(app.captureFolder))")
                .font(.caption).foregroundStyle(.secondary)
                .lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 8)
            Menu("Folder") {
                Button("Change…") { app.chooseCaptureFolder() }
                Button("Use the Default (Pictures/PentaxAI)") { app.useDefaultCaptureFolder() }
                Divider()
                Button("Show in Finder") { app.revealCaptureFolder() }
            }
            .menuStyle(.button)
            .buttonStyle(.borderless)
            .fixedSize()
            .disabled(!app.canChangeCaptureFolder)
            .help(app.canChangeCaptureFolder
                  ? "Choose where Take Picture saves. Photo Review opens this folder too."
                  : "Stop live view to change where Take Picture saves.")
        }
    }

    private func focusButton(_ title: String, steps: Int, help: String) -> some View {
        Button(title) { model.focus(steps: steps) }
            .disabled(!link.liveViewActive || model.isTakingPicture)
            .help(help + ". Needs live view on and the camera and lens in AF.")
    }

    // MARK: Exposure controls

    /// The camera's exposure settings and white balance, each a menu of the
    /// values the camera lists. Picking a value sends it to the camera.
    @ViewBuilder
    private var exposureBar: some View {
        let controls = model.controls
        VStack(alignment: .leading, spacing: 6) {
            if controls.isEmpty {
                Text(link.isTethered ? "Reading the camera's settings…" : "The exposure controls show once the camera is in Pentax control mode.")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                // Wraps onto a second row in a narrow window.
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 124), spacing: 12, alignment: .leading)],
                          alignment: .leading, spacing: 8) {
                    ForEach(CoachControl.Key.allCases, id: \.self) { key in
                        if let control = controls.first(where: { $0.key == key }) {
                            controlPicker(control)
                        }
                    }
                }
            }
            if let note = model.cameraNote {
                Text(note).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func controlPicker(_ control: CoachControl) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(control.key == .exposureComp ? "EV" : control.key.name)
                .font(.caption).foregroundStyle(.secondary)
            if control.options.count > 1 {
                Picker("", selection: Binding(get: { control.current }, set: { _ = model.set(control.key, to: $0) })) {
                    if !control.options.contains(where: { $0.value == control.current }) {
                        Text(control.currentLabel).tag(control.current)
                    }
                    ForEach(control.options, id: \.value) { option in
                        Text(option.label).tag(option.value)
                    }
                }
                .labelsHidden()
                .frame(width: control.key == .whiteBalance ? 120 : 100)
                .disabled(!control.changeable)
                .help(control.changeable ? "Pick a value to send it to the camera."
                      : "The camera's current mode sets this; turn the mode dial to change it from here.")
            } else {
                Text(control.currentLabel).frame(height: 22)
            }
        }
    }

    // MARK: Tip

    @ViewBuilder
    private var tipStrip: some View {
        VStack(alignment: .leading, spacing: 8) {
            switch model.tipState {
            case .idle:
                Text(model.autoTips ? "Hold the camera still for a tip, or press Coach Now." : "Press Coach Now for a tip.")
                    .foregroundStyle(.secondary)
            case .asking(let name, let auto):
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(auto ? "The view is steady, asking \(name) for a tip…" : "Asking \(name) for a tip…")
                        .foregroundStyle(.secondary)
                }
            case .failed(let why):
                Label(why, systemImage: "exclamationmark.triangle").foregroundStyle(.secondary)
            case .shown(let tip):
                tipCard(tip)
            }
            if let note = model.note {
                Text(note).font(.caption).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 90, alignment: .topLeading)
    }

    private func tipCard(_ tip: CoachTip) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(tip.tip).font(.title3.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
            Text(tip.reason).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if let change = tip.change {
                HStack(spacing: 10) {
                    Label("Suggested change: \(change.title) (was \(change.from))", systemImage: "slider.horizontal.3")
                        .font(.callout)
                    if model.applied(tip.id) {
                        Label("Applied", systemImage: "checkmark").font(.callout).foregroundStyle(.secondary)
                    } else {
                        Button("Apply") { model.apply(tip) }
                            .disabled(!model.canApply(tip))
                            .help(model.canApply(tip) ? "Sends \(change.title) to the camera. Nothing else changes."
                                  : "The camera already has this value, or its mode doesn't let this setting change from the Mac.")
                    }
                }
            }
            if let note = tip.changeNote {
                Text(note).font(.caption).foregroundStyle(.secondary)
            }
            HStack(spacing: 10) {
                Text("Useful?").font(.caption).foregroundStyle(.secondary)
                thumb(tip, useful: true)
                thumb(tip, useful: false)
                Spacer()
                Text(String(format: "%@, %.1f s%@%@", tip.model, tip.seconds, tip.sawPicture ? "" : ", readings only",
                            tip.guide.map { ", \($0)" } ?? ""))
                    .font(.caption).foregroundStyle(.tertiary)
            }
        }
    }

    private func thumb(_ tip: CoachTip, useful: Bool) -> some View {
        let rated = model.rating(of: tip.id) == useful
        let name = useful ? "hand.thumbsup" : "hand.thumbsdown"
        return Button {
            model.rate(tip.id, useful: useful)
        } label: {
            Image(systemName: rated ? name + ".fill" : name)
        }
        .buttonStyle(.borderless)
        .help(useful ? "This tip was useful" : "This tip wasn't useful")
    }

    // MARK: Readings, notes and history

    private var readingsPane: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Readings").font(.headline)
            if let r = model.readings {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(CoachText.lines(r, mode: model.mode), id: \.self) { line in
                        Text(line).font(.callout).fixedSize(horizontal: false, vertical: true)
                    }
                    Text(ClippingSource.liveView.note)
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                Text("Readings show once live view is on. They work without an AI server.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Divider()
            Text("Your notes for the coach").font(.headline)
            TextField("Such as \"I like dark, moody shadows\"", text: $model.preferences, axis: .vertical)
                .textFieldStyle(.roundedBorder)
                .lineLimit(2...5)
            Text("Sent with every tip request.").font(.caption).foregroundStyle(.secondary)
            Divider()
            Text("This session").font(.headline)
            if let session = model.session, !session.entries.isEmpty {
                Text("\(session.entries.count) tips. " + (session.ratingSummary ?? "None rated yet."))
                    .font(.callout)
                ForEach(Array(session.entries.suffix(5).reversed())) { entry in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(entry.tip.tip).font(.callout)
                        Text(entry.tip.at, style: .time).font(.caption).foregroundStyle(.secondary)
                    }
                }
            } else {
                Text("No tips yet.").font(.callout).foregroundStyle(.secondary)
            }
            Button("Show Sessions in Finder") { model.revealSessions() }
                .help("Each session's tips, readings, thumbnails and ratings are saved on this Mac.")
        }
    }
}

/// The pre-filter's badges under the picture, on Live View and Photo Review:
/// worked out on the Mac before any AI call. Each one's tooltip says how.
struct PreFilterBadges: View {
    let badges: [PreFilterBadge]

    var body: some View {
        if !badges.isEmpty {
            // Wraps onto more rows in a narrow window.
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), spacing: 6, alignment: .leading)],
                      alignment: .leading, spacing: 6) {
                ForEach(badges) { badge in
                    Label(badge.text, systemImage: icon(badge))
                        .font(.caption.weight(.medium))
                        .lineLimit(2)
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .foregroundStyle(color(badge.tone))
                        .background(color(badge.tone).opacity(0.12), in: Capsule())
                        .help(badge.help)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func icon(_ badge: PreFilterBadge) -> String {
        switch badge.kind {
        case .change: return "pause.circle"
        case .sharpness: return badge.tone == .caution ? "camera.metering.unknown" : "scope"
        case .eyes: return badge.tone == .caution ? "eye.slash" : "eye"
        }
    }

    private func color(_ tone: PreFilterBadge.Tone) -> Color {
        switch tone {
        case .good: return .green
        case .caution: return .orange
        case .info: return .secondary
        }
    }
}
