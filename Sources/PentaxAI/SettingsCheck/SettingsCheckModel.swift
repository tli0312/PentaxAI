import AIClient
import Foundation
import ManualIndex
import ToolKit

/// The Settings Check: what you're about to shoot, the AI's review of the
/// connected camera's settings for it, and the manual page for each change.
/// It only reads the camera; nothing here changes a setting.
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

    @Published var scene: ShootingPlan.Scene = .stars
    @Published var details = ""
    @Published private(set) var state: State = .idle
    /// Where finding each change's manual page stands, by setting.
    @Published private(set) var pages: [CameraSetting.Key: ManualHelperModel.State] = [:]
    @Published var preview: ManualHelperModel.Preview?

    let helper: ManualHelperModel
    let settings: AISettingsStore
    /// Starts each check; a newer check stops the page lookups of an older one.
    private var run = UUID()

    init(helper: ManualHelperModel, settings: AISettingsStore) {
        self.helper = helper
        self.settings = settings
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

    func open(_ hit: ManualHit) {
        preview = ManualHelperModel.Preview(url: helper.library.url(of: hit.fileName), page: hit.page,
                                            title: "\(hit.body.isEmpty ? hit.fileName : hit.body) \(hit.pageLabel)")
    }
}
