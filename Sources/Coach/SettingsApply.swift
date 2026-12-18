import Foundation
import ManualIndex

/// Settings Check's Apply buttons: which findings the camera can change over
/// USB (exposure compensation, aperture, shutter speed, ISO and white
/// balance, the same five as the live view coach), and the camera value
/// each one's "set to" means. The app sends it through the coach's own
/// Apply path, and only when you press the button. Every other finding
/// (drive, AF area and so on) keeps its manual steps.
public enum SettingsApply {
    public enum Offer: Sendable, Equatable {
        /// Apply can send this change.
        case apply(CoachChange)
        /// Not a setting the app can change over USB: the manual's steps only.
        case manualOnly
        /// One of the five, but this change can't be sent now, and why.
        case cannot(CoachChangeProblem)
    }

    /// The coach's setting for a Settings Check setting, or nil when it
    /// isn't one of the five.
    public static func controlKey(for key: CameraSetting.Key) -> CoachControl.Key? {
        switch key {
        case .exposureComp: return .exposureComp
        case .aperture: return .aperture
        case .shutter: return .shutter
        case .iso: return .iso
        case .whiteBalance: return .whiteBalance
        default: return nil
        }
    }

    /// What Apply can do for a finding, against the camera's settings and
    /// lists as it reports them now.
    public static func offer(for finding: SettingsFinding, controls: [CoachControl]) -> Offer {
        guard let key = controlKey(for: finding.key) else { return .manualOnly }
        switch CoachChanges.resolve(setting: key.name, value: finding.changeTo, controls: controls) {
        case .failure(let problem):
            return .cannot(problem)
        case .success(let change):
            return change.changeable ? .apply(change) : .cannot(.notChangeable(setting: key.name))
        }
    }
}
