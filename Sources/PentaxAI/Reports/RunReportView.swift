import AppKit
import Reports
import SwiftUI

/// A report screen for runs PentaxUtility saved: the report of the chosen
/// run on top, the list of runs under it.
struct RunReportView: View {
    @ObservedObject var model: RunReportModel
    @ObservedObject var settings: AISettingsStore

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                intro
                if let report = model.report {
                    RunReportCard(report: report, summaries: model.summaries)
                } else if model.items.isEmpty {
                    Label(model.source.emptyText, systemImage: "tray")
                        .foregroundStyle(.secondary)
                }
                runList
            }
            .padding(18)
            .frame(maxWidth: 820, alignment: .topLeading)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .onAppear { model.reload() }
        .onChange(of: settings.reportThresholds) { model.reload() }
    }

    private var intro: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(model.source.title).font(.title2.weight(.semibold))
                Spacer()
                Button {
                    model.reload()
                } label: {
                    Label("Reload", systemImage: "arrow.clockwise")
                }
                .help("Reads the runs PentaxUtility saved again.")
            }
            Text(model.source.intro + " The verdict comes from the numbers and your thresholds; the AI server only explains it in plain words.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder
    private var runList: some View {
        if !model.items.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Runs").font(.headline)
                    Spacer()
                    Button("Show in Finder") {
                        let folder = model.source.folder
                        if FileManager.default.fileExists(atPath: folder.path) {
                            NSWorkspace.shared.activateFileViewerSelecting([folder])
                        } else {
                            NSWorkspace.shared.activateFileViewerSelecting([folder.deletingLastPathComponent()])
                        }
                    }
                    .buttonStyle(.borderless)
                }
                Text("Saved by PentaxUtility on this Mac.")
                    .font(.caption).foregroundStyle(.secondary)
                ForEach(model.items.prefix(50)) { item in
                    Button {
                        model.show(item.id, writeSummary: true)
                    } label: {
                        HStack {
                            Text(item.date.formatted(date: .abbreviated, time: .shortened))
                                .monospacedDigit()
                            Text(item.camera).foregroundStyle(.secondary)
                            Spacer()
                            Text(item.line)
                                .lineLimit(1)
                                .foregroundStyle(.secondary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .padding(.vertical, 2)
                    .background(model.selected == item.id ? Color.accentColor.opacity(0.12) : .clear)
                }
            }
        }
    }
}

/// The verdict, the AI summaries, the numbers and the charts of one run.
struct RunReportCard: View {
    let report: BuiltReport
    @ObservedObject var summaries: SummaryController

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VerdictHeader(verdict: report.verdict, title: report.verdictTitle, reason: report.verdictReason)
            SummaryPanel(controller: summaries)
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 4) {
                GridRow {
                    Text("Date").foregroundStyle(.secondary)
                    Text(report.date.formatted(date: .abbreviated, time: .shortened)).monospacedDigit()
                }
                ForEach(Array(report.rows.enumerated()), id: \.offset) { _, row in
                    GridRow {
                        Text(row.label).foregroundStyle(.secondary)
                        Text(row.value).monospacedDigit()
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .textSelection(.enabled)
            ForEach(report.charts) { chart in
                TrendChartView(chart: chart)
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.secondary.opacity(0.08)))
    }
}
