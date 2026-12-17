import Foundation

/// What you're shooting in live view. It changes what the coach watches:
/// Astro doesn't care about dark clipping and watches star size, Macro
/// watches how much of the frame is sharp.
public enum ShootingMode: String, Sendable, CaseIterable, Identifiable, Codable {
    case general, landscape, astro, macro, portrait

    public var id: String { rawValue }

    public var name: String {
        switch self {
        case .general: return "General"
        case .landscape: return "Landscape"
        case .astro: return "Astro"
        case .macro: return "Macro"
        case .portrait: return "Portrait"
        }
    }

    /// What the model is told about the shot.
    var promptText: String {
        switch self {
        case .general: return "general photography"
        case .landscape: return "a landscape: a level horizon, detail from front to back, highlights and shadows both kept"
        case .astro: return "the night sky: stars sharp and as small as possible; a dark frame and clipped stars are normal"
        case .macro: return "macro: a close-up where depth of field is very thin"
        case .portrait: return "a portrait: the face sharp and well exposed, the background less important"
        }
    }

    /// Dark clipping is normal for stars.
    var watchesShadows: Bool { self != .astro }
    /// A tilted horizon matters where there is one.
    var watchesTilt: Bool { self == .general || self == .landscape || self == .astro }
    /// Star count and size, measured only in Astro.
    var watchesStars: Bool { self == .astro }
}
