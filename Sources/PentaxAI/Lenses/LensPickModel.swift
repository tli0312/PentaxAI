import AIClient
import Coach
import Foundation
import ManualIndex
import ToolKit

/// Lens Pick: what you're about to shoot, and the best lens from your bag
/// for it, with a runner-up and an aperture to start from (as text: nothing
/// on the camera changes). The camera's format comes from the connected
/// body, or from the Full frame / APS-C switch when none is connected.
@MainActor
final class LensPickModel: ObservableObject {
    enum State: Equatable {
        case idle
        case readingCamera
        case asking(model: String)
        case picked(LensPickResult)
        case failed(String)
    }

    @Published var scene: ShootingPlan.Scene = .landscape
    @Published var details = ""
    /// The format when no camera is connected. Remembered between launches.
    @Published var chosenFormat: CameraFormat =
        CameraFormat(rawValue: UserDefaults.standard.string(forKey: "LensPick.format") ?? "") ?? .fullFrame {
        didSet { UserDefaults.standard.set(chosenFormat.rawValue, forKey: "LensPick.format") }
    }
    @Published private(set) var state: State = .idle

    let lenses: LensLibraryModel
    let settings: AISettingsStore
    let link: CameraLink
    private var run = UUID()

    init(lenses: LensLibraryModel, settings: AISettingsStore, link: CameraLink) {
        self.lenses = lenses
        self.settings = settings
        self.link = link
    }

    var plan: ShootingPlan { ShootingPlan(scene: scene, details: details) }

    var connectedBody: String? { lenses.connectedBody }

    /// The connected body's format, or the switch's.
    var format: CameraFormat { connectedBody.map(CameraFormat.of(body:)) ?? chosenFormat }

    var isBusy: Bool {
        switch state {
        case .readingCamera, .asking: return true
        default: return false
        }
    }

    var canPick: Bool { plan.isComplete && !isBusy && !lenses.bag.isEmpty }

    func pick() {
        guard canPick else { return }
        let id = UUID()
        run = id
        let plan = self.plan
        state = .readingCamera
        Task {
            let body = connectedBody
            var mountedID: String?
            if body != nil {
                mountedID = await lenses.readMounted()?.lens.bagLens?.id
            }
            guard run == id else { return }
            let format = self.format
            let options = LensOptions.make(bag: lenses.bag, format: format, mountedID: mountedID)
            guard !options.isEmpty else {
                state = .failed(lenses.bag.owned.allSatisfy({ $0.details.kind == .m42 }) && !lenses.bag.m42Adapter
                    ? "Your bag holds only M42 lenses, and the M42 adapter is off under Settings > Lenses."
                    : "None of your lenses has its focal length and widest aperture filled in. Add them under Settings > Lenses.")
                return
            }
            var client: ChatAnswering?
            var model = ""
            if case .success(let (made, profile)) = settings.makeClient() {
                client = made
                model = profile.quickModel.trimmingCharacters(in: .whitespaces)
                if !model.isEmpty { state = .asking(model: model) }
            }
            let result = await LensPicker.pick(plan: plan, options: options, format: format, body: body, model: model,
                                               client: client, timeout: AIClient.quickTimeout)
            guard run == id else { return }
            if let result {
                state = .picked(result)
                let source: String
                switch result.source {
                case .ai(let name): source = "from \(name)"
                case .rules: source = "from the rules"
                }
                link.record("Lens Pick for \(plan.title): \(result.pick.option.name), \(source)")
            } else {
                state = .failed("Lens Pick couldn't choose. Say what you're about to shoot first.")
            }
        }
    }
}
