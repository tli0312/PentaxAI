import Foundation
import ImageKit
import Reports
import ToolKit

/// One saved run in a report's list.
struct RunItem: Identifiable, Equatable {
    let id: String
    let date: Date
    let camera: String
    let line: String
}

/// A test's saved runs, read fresh, and a way to build the report of each.
struct LoadedRuns {
    var items: [RunItem]
    var build: (String) -> BuiltReport?
}

/// Where a report's runs come from and how it's described.
struct ReportSource {
    let title: String
    let intro: String
    let emptyText: String
    /// The folder its AI summaries are kept in.
    let kind: String
    let promptVersion: Int
    /// Where PentaxUtility keeps the runs, for Show in Finder.
    let folder: URL
    let load: (ReportContext) -> LoadedRuns
}

extension ReportSource {
    /// The body directory PentaxUtility keeps, so runs are grouped and named
    /// the way that app shows them.
    @MainActor
    static func context(_ thresholds: ReportThresholds) -> ReportContext {
        let directory = BodySalt.loadBodies()
        return ReportContext(bodyKey: { directory.groupKey(model: $0, bodyID: $1) },
                             cameraName: { directory.name(model: $0, bodyID: $1) },
                             thresholds: thresholds)
    }

    static let fineTune = ReportSource(
        title: "AF Fine-Tune Report",
        intro: "Finish a series in PentaxUtility's AF Fine-Tune Helper and it shows up here, compared with earlier runs of the same body and lens.",
        emptyText: "No saved AF Fine-Tune runs yet.",
        kind: "af-fine-tune", promptVersion: FineTuneReport.version,
        folder: TestRunStore.pentaxUtility.folder.appendingPathComponent(FineTuneRun.folderName, isDirectory: true),
        load: { context in
            let runs = TestRunStore.pentaxUtility.load(FineTuneRun.self)
            return LoadedRuns(
                items: runs.map { RunItem(id: $0.id, date: $0.date, camera: context.cameraName($0.model, $0.bodyID),
                                          line: [$0.gear.lens, FineTuneReport.listLine($0)].compactMap { $0 }.joined(separator: ", ")) },
                build: { id in runs.first { $0.id == id }.map { FineTuneReport.build($0, all: runs, context: context) } })
        })

    static let lensTest = ReportSource(
        title: "Lens Test Report",
        intro: "Finish a Lens Test in PentaxUtility and it shows up here: sharpness side to side, light falloff, and the last run of the same lens.",
        emptyText: "No saved Lens Test runs yet.",
        kind: "lens-test", promptVersion: LensReport.version,
        folder: TestRunStore.pentaxUtility.folder.appendingPathComponent(LensTestRun.folderName, isDirectory: true),
        load: { context in
            let runs = TestRunStore.pentaxUtility.load(LensTestRun.self)
            return LoadedRuns(
                items: runs.map { RunItem(id: $0.id, date: $0.date, camera: context.cameraName($0.model, $0.bodyID),
                                          line: [$0.gear.lens, LensReport.listLine($0)].compactMap { $0 }.joined(separator: ", ")) },
                build: { id in runs.first { $0.id == id }.map { LensReport.build($0, all: runs, context: context) } })
        })

    static let starFocus = ReportSource(
        title: "Star Focus Report",
        intro: "Finish a focus sweep in PentaxUtility's Star Focus Meter and it shows up here, with the shape of the curve.",
        emptyText: "No saved Star Focus sweeps yet.",
        kind: "star-focus", promptVersion: StarFocusReport.version,
        folder: TestRunStore.pentaxUtility.folder.appendingPathComponent(StarFocusRun.folderName, isDirectory: true),
        load: { context in
            let runs = TestRunStore.pentaxUtility.load(StarFocusRun.self)
            return LoadedRuns(
                items: runs.map { RunItem(id: $0.id, date: $0.date, camera: context.cameraName($0.model, $0.bodyID),
                                          line: [$0.gear.lens, StarFocusReport.listLine($0)].compactMap { $0 }.joined(separator: ", ")) },
                build: { id in runs.first { $0.id == id }.map { StarFocusReport.build($0, all: runs, context: context) } })
        })

    static let health = ReportSource(
        title: "Camera Health Report",
        intro: "One report per camera, from PentaxUtility's Camera Health Log: shutter count, firmware, battery charge, hot pixels and dust.",
        emptyText: "PentaxUtility's Camera Health Log has no readings yet.",
        kind: "camera-health", promptVersion: HealthReport.version,
        folder: HealthLogFile.url.deletingLastPathComponent(),
        load: { context in
            let groups = HealthReport.groups(HealthLogFile.load(), context: context)
            return LoadedRuns(
                items: groups.map { RunItem(id: $0.id, date: $0.latest, camera: context.cameraName($0.model, $0.bodyID),
                                            line: HealthReport.listLine($0)) },
                build: { id in groups.first { $0.id == id }.map { HealthReport.build($0, context: context) } })
        })
}

/// One report screen: the saved runs of a test, the report of the chosen
/// one, and its AI summaries.
@MainActor
final class RunReportModel: ObservableObject {
    @Published private(set) var items: [RunItem] = []
    @Published private(set) var selected: String?
    @Published private(set) var report: BuiltReport?

    let source: ReportSource
    let summaries: SummaryController
    private let settings: AISettingsStore
    private var build: ((String) -> BuiltReport?)?

    init(source: ReportSource, settings: AISettingsStore) {
        self.source = source
        self.settings = settings
        summaries = SummaryController(kind: source.kind, promptVersion: source.promptVersion, settings: settings)
    }

    /// Reads the runs again, keeping the one on screen if it's still there.
    func reload() {
        let loaded = source.load(ReportSource.context(settings.reportThresholds))
        items = loaded.items
        build = loaded.build
        if let selected, items.contains(where: { $0.id == selected }) {
            show(selected)
        } else if let first = items.first {
            show(first.id)
        } else {
            selected = nil
            report = nil
            summaries.clear()
        }
    }

    /// Shows a run's report. A saved summary is shown if there is one;
    /// otherwise a quick one is written when `writeSummary` is set.
    func show(_ id: String, writeSummary: Bool = false) {
        selected = id
        guard let built = build?(id) else {
            report = nil
            summaries.clear()
            return
        }
        report = built
        summaries.show(stem: built.stem, verdict: built.verdict.rawValue, writeQuick: writeSummary) { depth, inWords in
            built.messages(depth: depth, schemaInWords: inWords)
        }
    }
}
