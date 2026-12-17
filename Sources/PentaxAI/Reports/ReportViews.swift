import Charts
import Reports
import SwiftUI

/// The verdict badge and the reason behind it, from the thresholds.
struct VerdictHeader: View {
    let verdict: Verdict
    let title: String
    let reason: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: verdict.icon)
                .foregroundStyle(verdict.color)
                .font(.title2)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.title3.weight(.semibold))
                Text(Self.sentence(reason))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// "the reason" as a sentence: capital first letter, full stop.
    static func sentence(_ reason: String) -> String {
        guard let first = reason.first else { return "" }
        return String(first).uppercased() + String(reason.dropFirst()) + "."
    }
}

extension Verdict {
    var icon: String {
        switch self {
        case .pass: return "checkmark.seal.fill"
        case .watch: return "eye.fill"
        case .act: return "exclamationmark.triangle.fill"
        case .inconclusive: return "questionmark.circle.fill"
        }
    }

    var color: Color {
        switch self {
        case .pass: return .green
        case .watch: return .yellow
        case .act: return .orange
        case .inconclusive: return .secondary
        }
    }
}

/// The quick AI summary, and the in-depth explanation when asked for, on a
/// highlighted card right under the verdict.
struct SummaryPanel: View {
    @ObservedObject var controller: SummaryController

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("AI Summary", systemImage: "sparkles")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.accentColor)
            quickSection
            carefulSection
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.accentColor.opacity(0.08)))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.accentColor.opacity(0.35), lineWidth: 1))
    }

    @ViewBuilder
    private var quickSection: some View {
        switch controller.quick {
        case .none:
            Button("Write AI Summary") { controller.write(.quick) }
        case .writing(let name):
            progress("Asking \(name) for a summary…")
        case .written(let saved):
            written(saved, again: "Write Again") { controller.write(.quick) }
        case .unavailable(let why):
            unavailable("AI summary unavailable. \(why)") { controller.write(.quick) }
        }
    }

    @ViewBuilder
    private var carefulSection: some View {
        switch controller.careful {
        case .none:
            Button {
                controller.write(.careful)
            } label: {
                Label("Explain in Depth", systemImage: "text.magnifyingglass")
            }
            .help("Asks the careful model for a longer explanation. It can take up to two minutes.")
        case .writing(let name):
            progress("Asking \(name) to explain in depth. This can take up to two minutes…")
        case .written(let saved):
            VStack(alignment: .leading, spacing: 4) {
                Text("In depth").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                written(saved, again: "Explain Again") { controller.write(.careful) }
            }
        case .unavailable(let why):
            unavailable("In-depth explanation unavailable. \(why)") { controller.write(.careful) }
        }
    }

    private func progress(_ text: String) -> some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small)
            Text(text).foregroundStyle(.secondary)
        }
    }

    private func written(_ saved: SavedSummary, again: String, action: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(saved.summary.headline).font(.headline)
            Text(saved.summary.explanation)
                .fixedSize(horizontal: false, vertical: true)
            if let next = saved.summary.nextStep, !next.isEmpty {
                Label(next, systemImage: "arrow.right.circle")
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Text("Written by \(saved.model), \(saved.summary.confidence.rawValue) confidence. Numbers checked against the results.")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button(again, action: action)
                    .buttonStyle(.borderless)
                    .font(.caption)
            }
        }
        .textSelection(.enabled)
    }

    private func unavailable(_ text: String, retry: @escaping () -> Void) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Label(text, systemImage: "bolt.horizontal.circle")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
            Button("Try Again", action: retry)
        }
    }
}

/// A report's chart: lines over dates or over a setting, with the run the
/// report is about marked.
struct TrendChartView: View {
    let chart: ReportChart

    private struct Mark: Identifiable {
        let id: Int
        let series: String
        let x: Double
        let y: Double
        let isCurrent: Bool
    }

    private var marks: [Mark] {
        var out: [Mark] = []
        for s in chart.series {
            for p in s.points {
                out.append(Mark(id: out.count, series: s.name, x: p.x, y: p.y, isCurrent: p.isCurrent))
            }
        }
        return out
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(chart.title).font(.headline)
            Chart(marks) { mark in
                if chart.xIsDate {
                    let date = Date(timeIntervalSince1970: mark.x)
                    LineMark(x: .value(chart.xTitle, date), y: .value(chart.yTitle, mark.y))
                        .foregroundStyle(by: .value("Series", mark.series))
                    PointMark(x: .value(chart.xTitle, date), y: .value(chart.yTitle, mark.y))
                        .foregroundStyle(by: .value("Series", mark.series))
                        .symbolSize(mark.isCurrent ? 90 : 30)
                } else {
                    LineMark(x: .value(chart.xTitle, mark.x), y: .value(chart.yTitle, mark.y))
                        .foregroundStyle(by: .value("Series", mark.series))
                    PointMark(x: .value(chart.xTitle, mark.x), y: .value(chart.yTitle, mark.y))
                        .foregroundStyle(by: .value("Series", mark.series))
                        .symbolSize(mark.isCurrent ? 90 : 30)
                }
            }
            .chartXAxisLabel(chart.xTitle)
            .chartYAxisLabel(chart.yTitle)
            .chartLegend(chart.series.count > 1 ? .visible : .hidden)
            .frame(height: 200)
            if let note = chart.note {
                Text(note).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
