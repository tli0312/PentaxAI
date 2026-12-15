import AppKit
import ImageKit
import Reports
import SwiftUI
import ToolKit
import UniformTypeIdentifiers

/// The Hot Pixel Report screen.
struct HotPixelReportView: View {
    @ObservedObject var model: HotPixelReportModel
    @ObservedObject var link: CameraLink
    @ObservedObject var settings: AISettingsStore
    @State private var dropTargeted = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                intro
                controls
                if let message = model.message {
                    Label(message, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                }
                if model.litWarning, let record = model.latest {
                    Label("\(record.photoName) looks like a lit photo, not a dark frame, so it wasn't saved. Put the lens cap on, or cover the viewfinder, and try again.",
                          systemImage: "sun.max.fill")
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                } else if let record = model.latest, let input = model.input {
                    ReportCard(model: model, record: record, input: input)
                }
                historyList
            }
            .padding(18)
            .frame(maxWidth: 820, alignment: .topLeading)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .onDrop(of: [.fileURL], isTargeted: $dropTargeted) { providers in
            guard let provider = providers.first else { return false }
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                if let url { Task { @MainActor in model.measure(url) } }
            }
            return true
        }
        .overlay {
            if dropTargeted {
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 3, dash: [8]))
                    .padding(6)
            }
        }
        .onChange(of: settings.thresholds) { model.thresholdsChanged() }
    }

    private var intro: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Hot Pixel Report").font(.title2.weight(.semibold))
            Text("Put the lens cap on and take a dark frame, or drop one here. The verdict comes from the numbers and your thresholds; the AI server only explains it in plain words.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var controls: some View {
        HStack(spacing: 10) {
            switch model.phase {
            case .idle:
                Button {
                    model.takeDarkFrame()
                } label: {
                    Label("Take Dark Frame", systemImage: "camera.aperture")
                }
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(!link.isTethered)
                .help(link.isTethered ? "Takes a photo with the camera's current settings."
                      : "Connect the camera by USB in Pentax control mode, or drop a dark frame here.")
                Button("Choose File…") { chooseFile() }
            case .waitingForCamera:
                ProgressView().controlSize(.small)
                Text("Waiting for the camera…")
                Button("Cancel") { model.cancelWaiting() }
            case .measuring(let name):
                ProgressView().controlSize(.small)
                Text("Measuring \(name)…")
            }
            Spacer()
            Picker("Sensitivity", selection: $model.sensitivity) {
                ForEach(HotPixelFinder.Sensitivity.allCases, id: \.self) { level in
                    Text(level.title).tag(level)
                }
            }
            .fixedSize()
        }
    }

    @ViewBuilder
    private var historyList: some View {
        if !model.history.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Earlier checks").font(.headline)
                    Spacer()
                    Button("Show in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([model.historyFolder])
                    }
                    .buttonStyle(.borderless)
                }
                Text("Shared with PentaxUtility on this Mac.")
                    .font(.caption).foregroundStyle(.secondary)
                ForEach(model.history.prefix(30)) { record in
                    Button {
                        model.show(record)
                    } label: {
                        HStack {
                            Text(record.date.formatted(date: .abbreviated, time: .shortened))
                                .monospacedDigit()
                            Text(model.cameraName(record)).foregroundStyle(.secondary)
                            Spacer()
                            Text("\(record.pixels.count) hot, \(HotPixelBands(record.pixels).bright) visible")
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .padding(.vertical, 2)
                    .background(model.latest?.fileStem == record.fileStem ? Color.accentColor.opacity(0.12) : .clear)
                }
            }
        }
    }

    private func chooseFile() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.message = "Choose a dark frame: a photo taken with the lens cap on."
        if panel.runModal() == .OK, let url = panel.url {
            model.measure(url)
        }
    }
}

/// The verdict, the AI summary, the numbers and the map for one check.
private struct ReportCard: View {
    @ObservedObject var model: HotPixelReportModel
    let record: HotPixelRecord
    let input: HotPixelReportInput

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VerdictHeader(verdict: input.verdict, title: input.verdict.title, reason: input.verdictReason)

            SummaryPanel(controller: model.summaries)

            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 4) {
                row("Camera", input.camera)
                row("Taken", [input.date, input.exposure, input.iso.map { "ISO \($0)" }]
                    .compactMap { $0 }.joined(separator: ", "))
                if let t = input.temperatureC { row("Camera temperature", "\(t) °C") }
                if let count = input.shutterCount { row("Shutter count", count.formatted()) }
                row("Hot pixels", "\(input.hotPixels)\(input.countStoppedAtMaximum ? " (counting stopped at the maximum)" : "")")
                row("Visible in photos (200+)", "\(input.visible)")
                row("Medium / faint (hidden)", "\(input.medium) / \(input.faint)")
                if let c = input.comparison {
                    row("Since \(c.previousDate)", "\(c.new) new (\(c.newVisible) visible), \(c.stillThere) still there, \(c.gone) gone"
                        + (c.comparedFromLevel != input.countedFromLevel ? ", counted from level \(c.comparedFromLevel)" : ""))
                    if let why = c.whyNotFair { row("Comparison", "Not a fair one: \(why)") }
                }
                row("Sensitivity", "\(input.sensitivity), counted from level \(input.countedFromLevel)")
            }
            .textSelection(.enabled)

            HotPixelMapView(record: record, comparison: model.comparison)
                .frame(maxHeight: 360)
            if model.comparison != nil {
                Text("Red: new since the last check. Orange: the rest. Grey rings: gone."
                     + (input.comparison.map { $0.comparedFromLevel != input.countedFromLevel
                            ? " New and gone count from level \($0.comparedFromLevel) up." : "" } ?? ""))
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let trend = model.trend {
                TrendChartView(chart: trend)
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.secondary.opacity(0.08)))
    }

    private func row(_ title: String, _ value: String) -> some View {
        GridRow {
            Text(title).foregroundStyle(.secondary)
            Text(value).monospacedDigit()
        }
    }
}

/// The frame drawn small, with a dot at each hot pixel.
struct HotPixelMapView: View {
    let record: HotPixelRecord
    let comparison: HotPixelComparison?

    var body: some View {
        let newSet = Set(comparison?.new ?? [])
        let gone = comparison?.gone ?? []
        let width = CGFloat(max(1, record.width))
        let height = CGFloat(max(1, record.height))
        return Canvas { context, size in
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Color(white: 0.08)))
            func point(_ p: HotPixel) -> CGPoint {
                CGPoint(x: (CGFloat(p.x) + 0.5) / width * size.width, y: (CGFloat(p.y) + 0.5) / height * size.height)
            }
            for p in gone {
                let c = point(p)
                context.stroke(Path(ellipseIn: CGRect(x: c.x - 3, y: c.y - 3, width: 6, height: 6)),
                               with: .color(.gray), lineWidth: 1)
            }
            for p in record.pixels {
                let c = point(p)
                let radius = 1.5 + CGFloat(p.level) / 80
                let rect = CGRect(x: c.x - radius, y: c.y - radius, width: radius * 2, height: radius * 2)
                let color: Color = comparison == nil ? .yellow : (newSet.contains(p) ? .red : .orange)
                context.fill(Path(ellipseIn: rect), with: .color(color))
            }
        }
        .aspectRatio(width / height, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 6))
    }
}
