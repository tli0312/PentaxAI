import Foundation
import ManualIndex

/// The camera's sensor size, which sets how a focal length frames.
public enum CameraFormat: String, Codable, Sendable, CaseIterable, Identifiable {
    case fullFrame, apsc
    public var id: String { rawValue }

    /// Pentax APS-C bodies frame like a lens 1.5 times as long on full frame.
    public static let apscCrop = 1.5

    public var name: String {
        switch self {
        case .fullFrame: return "Full frame"
        case .apsc: return "APS-C"
        }
    }

    /// The K-1 and K-1 Mark II are full frame; every other K-mount body is APS-C.
    public static func of(body: String) -> CameraFormat {
        PentaxStatusBlock.isMapped(body: body) ? .fullFrame : .apsc
    }
}

/// One way to take the shot: a lens from your bag, or a lens with a
/// teleconverter it fits. Focal length and aperture are what the
/// combination gives on this camera.
public struct LensOption: Sendable, Equatable, Identifiable {
    /// The lens's id, or the lens's and the teleconverter's joined by "+".
    public var id: String
    public var lens: BagLens
    public var teleconverter: Teleconverter?
    public var focalMin: Double
    public var focalMax: Double
    public var apertureWide: Double
    public var apertureWideLong: Double
    public var apertureNarrowest: Double
    /// How the focal length frames compared with full frame: 1 or 1.5.
    public var crop: Double
    /// A full-frame body with an APS-C lens: the K-1 shoots in crop mode.
    public var cropMode: Bool
    public var mounted: Bool

    public var name: String {
        teleconverter.map { "\(lens.name) with the \($0.name)" } ?? lens.name
    }

    public var autofocus: Bool { lens.details.kind.autofocus }
    public var apertureOnRing: Bool { lens.details.kind.apertureOnRing }
    public var isPrime: Bool { focalMin == focalMax }
    public var macro: Bool { lens.details.macro }
    public var sealed: Bool { lens.details.sealed }
    public var fisheye: Bool { lens.details.fisheye }

    /// The full-frame focal lengths it frames like.
    public var equivalentMin: Double { focalMin * crop }
    public var equivalentMax: Double { focalMax * crop }

    /// "420mm" or "16-85mm".
    public var focalText: String { Self.range(focalMin, focalMax) + "mm" }
    /// "F5.6" or "F3.5-5.6".
    public var apertureText: String {
        apertureWide == apertureWideLong ? "F" + LensOptions.stop(apertureWide)
            : "F" + LensOptions.stop(apertureWide) + "-" + LensOptions.stop(apertureWideLong)
    }
    /// "frames like 24-128mm", or "" on full frame without crop mode.
    public var equivalentText: String {
        crop == 1 ? "" : "frames like " + Self.range(equivalentMin, equivalentMax) + "mm"
    }

    /// The widest aperture at a focal length, between the two ends of a zoom.
    public func widest(at focal: Double) -> Double {
        guard focalMax > focalMin else { return apertureWide }
        let t = min(max((focalLength(clamped: focal) - focalMin) / (focalMax - focalMin), 0), 1)
        return apertureWide + (apertureWideLong - apertureWide) * t
    }

    public func focalLength(clamped focal: Double) -> Double { min(max(focal, focalMin), focalMax) }

    private static func range(_ a: Double, _ b: Double) -> String {
        let x = Int(a.rounded()), y = Int(b.rounded())
        return x == y ? "\(x)" : "\(x)-\(y)"
    }
}

/// Builds the options Lens Pick chooses from.
public enum LensOptions {
    /// Every owned lens whose focal length and aperture are known, and each
    /// lens with each teleconverter that fits it. M42 lenses come only with
    /// the M42 adapter. `mountedID` is the bag lens on the camera, if known.
    public static func make(bag: LensBag, format: CameraFormat, mountedID: String? = nil) -> [LensOption] {
        var out: [LensOption] = []
        for lens in bag.owned {
            let d = lens.details
            guard let fMin = d.focalMin, let wide = d.apertureWide else { continue }
            if d.kind == .m42, !bag.m42Adapter { continue }
            let fMax = d.focalMax ?? fMin
            let cropMode = format == .fullFrame && d.format == .apsc
            let crop = format == .apsc || cropMode ? CameraFormat.apscCrop : 1
            let base = LensOption(id: lens.id, lens: lens, teleconverter: nil, focalMin: fMin, focalMax: fMax,
                                  apertureWide: wide, apertureWideLong: d.apertureWideLong ?? wide,
                                  apertureNarrowest: d.apertureNarrowest ?? 22, crop: crop, cropMode: cropMode,
                                  mounted: lens.id == mountedID)
            out.append(base)
            for tc in bag.teleconverters where tc.fitsLens(lens.id) {
                var combo = base
                combo.id = lens.id + "+" + tc.id
                combo.teleconverter = tc
                combo.focalMin = fMin * tc.factor
                combo.focalMax = fMax * tc.factor
                combo.apertureWide = nearestStop(wide * tc.factor)
                combo.apertureWideLong = nearestStop((d.apertureWideLong ?? wide) * tc.factor)
                combo.apertureNarrowest = (d.apertureNarrowest ?? 22) * tc.factor
                // The camera reports the lens, not the teleconverter, so a
                // combination never counts as on the camera.
                combo.mounted = false
                out.append(combo)
            }
        }
        return out
    }

    /// The f-numbers on a lens's scale, in third stops and the usual half stops.
    public static let stops: [Double] = [1, 1.1, 1.2, 1.4, 1.6, 1.7, 1.8, 2, 2.2, 2.4, 2.5, 2.8, 3.2, 3.5, 4, 4.5, 5,
                                         5.6, 6.3, 6.7, 7.1, 8, 9, 9.5, 10, 11, 13, 14, 16, 18, 19, 20, 22, 25, 27, 29,
                                         32, 36, 40, 45, 51, 57, 64]

    /// The nearest f-number on the scale: 2.8 × 1.4 gives 4, 4 × 1.4 gives 5.6.
    public static func nearestStop(_ f: Double) -> Double {
        stops.min { abs(log2($0) - log2(f)) < abs(log2($1) - log2(f)) } ?? f
    }

    /// "5.6", "8", "1.4".
    public static func stop(_ f: Double) -> String { LensDetails.trim(f) }
}
