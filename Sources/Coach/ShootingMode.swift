import Foundation

/// What you're shooting. It changes what the coach watches: Astro doesn't
/// care about dark clipping and watches star size, Macro watches how much of
/// the frame is sharp. Live view and Photo Review show the first five on one
/// row and the rest on a second.
public enum ShootingMode: String, Sendable, CaseIterable, Identifiable, Codable {
    case general, landscape, astro, macro, portrait
    case sports, street, blackAndWhite, indoor, wildlife, studio

    /// The first row.
    public static let firstRow: [ShootingMode] = [.general, .landscape, .astro, .macro, .portrait]
    /// The second row.
    public static let secondRow: [ShootingMode] = [.sports, .street, .blackAndWhite, .indoor, .wildlife, .studio]

    public var id: String { rawValue }

    public var name: String {
        switch self {
        case .general: return "General"
        case .landscape: return "Landscape"
        case .astro: return "Astro"
        case .macro: return "Macro"
        case .portrait: return "Portrait"
        case .sports: return "Sports"
        case .street: return "Street"
        case .blackAndWhite: return "B&W"
        case .indoor: return "Indoor"
        case .wildlife: return "Wildlife"
        case .studio: return "Studio"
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
        case .sports: return "sports: a fast subject frozen sharp at the peak of the action, the subject placed well in the frame"
        case .street: return "street photography: candid moments of people in public, timing and composition matter more than perfect technique"
        case .blackAndWhite: return "black and white: tones, contrast, light and shape matter, not colour; white balance matters little"
        case .indoor: return "indoors in available light: little light, so balance shutter speed, aperture and ISO against blur and noise; mixed light can tint colours"
        case .wildlife: return "wildlife: an animal, often at a distance with a long lens; the eye sharp, a fast enough shutter for movement and the lens length"
        case .studio: return "studio: controlled lighting, often flash; even exposure, catchlights, the background and how the light shapes the subject"
        }
    }

    /// Dark clipping is normal for stars.
    var watchesShadows: Bool { self != .astro }
    /// A tilted horizon matters where there is one.
    var watchesTilt: Bool { self == .general || self == .landscape || self == .astro }
    /// Star count and size, measured only in Astro.
    var watchesStars: Bool { self == .astro }
}
