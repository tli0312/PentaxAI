import AIClient
import Coach
import Foundation
import ManualIndex
import ToolKit

/// The Settings Check: what you're about to shoot, the AI's review of the
/// connected camera's settings for it, and the manual page for each change.
/// A finding the camera can change over USB (exposure compensation,
/// aperture, shutter speed, ISO, white balance) also gets an Apply button,
/// which sends it through the live view coach's Apply path. The camera
/// changes only when you press it.
@MainActor
final class SettingsCheckModel: ObservableObject {
    enum State: Equatable {
        case idle
        case readingCamera
        case reviewing(model: String)
        case checked(SettingsCheckResult)
        /// No review; the settings read, if any, still show.
        case failed(String, CameraSnapshot?)
    }

    @Published var scene: ShootingPlan.Scene = .astro
    @Published var details = ""
    @Published private(set) var state: State = .idle
    /// Where finding each change's manual page stands, by setting.
    @Published private(set) var pages: [CameraSetting.Key: ManualHelperModel.State] = [:]
    @Published var preview: ManualHelperModel.Preview?
    /// The findings applied since this check.
    @Published private(set) var applied: Set<CameraSetting.Key> = []
    /// What the last Apply did.
    @Published private(set) var applyNote: String?

    let helper: ManualHelperModel
    let settings: AISettingsStore
    let link: CameraLink
    /// Starts each check; a newer check stops the page lookups of an older one.
    private var run = UUID()

    init(helper: ManualHelperModel, settings: AISettingsStore, link: CameraLink) {
        self.helper = helper
        self.settings = settings
        self.link = link
    }

    var plan: ShootingPlan { ShootingPlan(scene: scene, details: details) }

    /// Reading the camera or waiting on the review. Pages still being found
    /// don't count: a new check leaves them behind.
    var isBusy: Bool {
        switch state {
        case .readingCamera, .reviewing: return true
        default: return false
        }
    }

    /// Reads the camera, asks the quick model to review the settings for the
    /// plan, then finds the manual page for each finding, one at a time.
    func check() {
        let plan = self.plan
        guard plan.isComplete, !isBusy else { return }
        let id = UUID()
        run = id
        pages = [:]
        applied = []
        applyNote = nil
        state = .readingCamera
        Task {
            guard let camera = await helper.readCamera(for: "", always: true) else {
                state = .failed("No camera in Pentax control mode. Connect it over USB and try again.", nil)
                return
            }
            guard run == id else { return }
            let made = settings.makeClient()
            guard case .success(let (client, profile)) = made else {
                var why = "No AI server is set up, so there's no review. Add one under Settings > AI Server."
                if case .failure(let error) = made { why = error.description }
                state = .failed(why, camera)
                return
            }
            let model = profile.quickModel.trimmingCharacters(in: .whitespaces)
            state = .reviewing(model: model)
            let outcome = await SettingsReviewer.review(plan: plan, camera: camera, model: model, client: client,
                                                        timeout: AIClient.quickTimeout)
            guard run == id else { return }
            switch outcome {
            case .unavailable(let why):
                state = .failed(why, camera)
            case .checked(let result):
                state = .checked(result)
                await findPages(for: result, run: id)
            }
        }
    }

    /// One manual answer per finding: how to make that change, with its pages.
    private func findPages(for result: SettingsCheckResult, run id: UUID) async {
        let body = manualBody(for: result.camera.body)
        for finding in result.findings where finding.manualSearch != nil {
            pages[finding.key] = .searching
        }
        for finding in result.findings {
            guard let search = finding.manualSearch, run == id else { continue }
            let key = finding.key
            let state = await helper.lookUp(finding.manualQuestion, searchFor: search, body: body) { [weak self] progress in
                guard let self, self.run == id else { return }
                self.pages[key] = progress
            }
            guard run == id else { return }
            pages[key] = state
        }
    }

    /// The manual to search: the connected body's, as the library names it.
    private func manualBody(for body: String) -> String {
        helper.library.bodies.first { ManualCatalog.sameBody($0, body) } ?? body
    }

    // MARK: Apply

    /// Whether Apply shows at all: only with the camera connected in Pentax
    /// control mode.
    var canApplyAny: Bool { link.isTethered }

    /// What Apply can do for this finding, against the camera's lists now.
    func offer(for finding: SettingsFinding) -> SettingsApply.Offer {
        SettingsApply.offer(for: finding, controls: CoachModel.controls(of: link))
    }

    /// Apply: sends the finding's value, checked again against the camera's
    /// lists, through the same path as Apply on a live view tip.
    func apply(_ finding: SettingsFinding) {
        guard link.isTethered else {
            applyNote = "The camera isn't in Pentax control mode, so nothing was changed."
            return
        }
        guard case .apply(let change) = offer(for: finding) else {
            if case .cannot(let problem) = offer(for: finding) { applyNote = "Nothing was changed: \(problem.description)." }
            return
        }
        let (sent, note) = CoachModel.send(change.key, to: change.option.value, link: link)
        applyNote = note.map { $0 + " Press Check Again to read the camera fresh." }
        if sent { applied.insert(finding.key) }
    }

    func open(_ hit: ManualHit) {
        preview = ManualHelperModel.Preview(url: helper.library.url(of: hit.fileName), page: hit.page,
                                            title: "\(hit.body.isEmpty ? hit.fileName : hit.body) \(hit.pageLabel)")
    }
}
