import Foundation

/// The limits the app's own warnings use. Code, not AI.
public struct CoachThresholds: Sendable, Equatable {
    /// Highlights: warn above this share of the frame clipped.
    public var highlights = 0.01
    /// Shadows: warn above this share at brightness 0 to 2 (not in Astro).
    public var shadows = 0.05
    /// Tilt: warn at this many degrees or more.
    public var tilt = 1.0
    /// Motion: the frame counts as steady below this, 0 to 1.
    public var steady = 0.02
    /// Focus: warn when less than this share of the frame is sharp (not in Astro).
    public var littleSharp = 0.003

    public init() {}
}

/// One warning the app shows from its own readings.
public struct CoachWarning: Sendable, Equatable, Identifiable {
    public enum Kind: String, Sendable { case highlights, shadows, tilt, motion, focus }
    public var id: Kind { kind }
    public var kind: Kind
    public var text: String
}

public enum CoachWarnings {
    /// `studioLight` is for live view in Studio: under flash the live view
    /// shows only the modelling lamps, so its clipping says nothing about
    /// the photo and isn't warned about. A photo is judged as it is.
    public static func make(_ r: LiveReadings, mode: ShootingMode, limits: CoachThresholds = CoachThresholds(),
                            studioLight: StudioLight? = nil) -> [CoachWarning] {
        var out: [CoachWarning] = []
        let judgesExposure = studioLight != .strobes
        if mode != .astro, judgesExposure, r.highlightsClipped > limits.highlights {
            var text = "Highlights clipping: \(CoachText.percent(r.highlightsClipped)) of the frame"
            if r.topThirdClipped > r.highlightsClipped * 1.5 { text += ", most of it in the top third" }
            out.append(CoachWarning(kind: .highlights, text: text))
        }
        if mode.watchesShadows, judgesExposure, r.shadowsClipped > limits.shadows {
            out.append(CoachWarning(kind: .shadows, text: "Shadows clipping: \(CoachText.percent(r.shadowsClipped)) of the frame is black"))
        }
        if mode.watchesTilt, let tilt = r.tiltDegrees, abs(tilt) >= limits.tilt {
            out.append(CoachWarning(kind: .tilt, text: "Horizon tilted \(CoachText.tilt(tilt))"))
        }
        if let motion = r.motion, motion >= limits.steady {
            out.append(CoachWarning(kind: .motion, text: "The view is moving"))
        }
        if mode != .astro, r.focusCoverage < limits.littleSharp {
            out.append(CoachWarning(kind: .focus, text: "Very little of the frame is sharp"))
        }
        return out
    }
}

/// How readings are written, the same way on screen and in the prompt, so
/// the numbers the model repeats can be checked against them.
public enum CoachText {
    /// "4.2%", or "0.03%" below a tenth of a percent.
    public static func percent(_ share: Double) -> String {
        let p = share * 100
        if p > 0, p < 0.1 { return String(format: "%.2f%%", p) }
        return String(format: "%.1f%%", p)
    }

    /// "1.8° (right side low)".
    public static func tilt(_ degrees: Double) -> String {
        if abs(degrees) < 0.05 { return "0.0° (level)" }
        return String(format: "%.1f°", abs(degrees)) + (degrees > 0 ? " (right side low)" : " (left side low)")
    }

    /// "Focus moved nearer 2 steps", for a focus button: positive steps are farther.
    public static func focusMove(steps: Int) -> String {
        guard steps != 0 else { return "Focus didn't move" }
        let way = steps > 0 ? "farther" : "nearer"
        let count = abs(steps) == 1 ? "1 step" : "\(abs(steps)) steps"
        return "Focus moved \(way) \(count)"
    }

    /// The readings as lines, for the screen and the prompt. `picture` names
    /// what they were measured on, for the star size.
    public static func lines(_ r: LiveReadings, mode: ShootingMode, limits: CoachThresholds = CoachThresholds(),
                             picture: String = "live view") -> [String] {
        var out: [String] = []
        out.append("Highlights clipped: \(percent(r.highlightsClipped)) of the frame (top third \(percent(r.topThirdClipped)); red \(percent(r.redClipped)), green \(percent(r.greenClipped)), blue \(percent(r.blueClipped)))")
        out.append("Shadows clipped (black): \(percent(r.shadowsClipped)) of the frame")
        out.append("Brightness: average \(Int(r.meanBrightness.rounded())) of 255, darkest 2% below \(r.darkEnd), brightest 2% above \(r.brightEnd) (\(r.brightnessShape))")
        var focus = "In focus (focus peaking): \(percent(r.focusCoverage)) of the frame"
        if let place = r.focusPlace { focus += ", most of it at the \(place)" }
        out.append(focus)
        if mode.watchesTilt {
            out.append(r.tiltDegrees.map { "Horizon: tilted \(tilt($0))" } ?? "Horizon: none found")
        }
        if let motion = r.motion {
            out.append(motion < limits.steady ? "Movement: steady" : "Movement: the view is moving")
        }
        if mode.watchesStars, let count = r.starCount {
            if let size = r.starSize, count > 0 {
                out.append("Stars found: \(count), typical size \(String(format: "%.1f", size)) px half-flux radius in \(picture) (smaller is sharper)")
            } else {
                out.append("Stars found: \(count)")
            }
        }
        return out
    }
}
