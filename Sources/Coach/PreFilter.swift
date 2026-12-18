import Foundation

// The pre-filter: quick checks on the Mac, before anything goes to the AI
// server. They give the badges under the picture on the Live View and Photo
// Review tabs, and they work with the AI server off. Nothing here changes
// the prompt or what is sent to the server.

// MARK: Sharpness

/// How much fine detail a frame holds where it is sharpest. Live view frames
/// are small, compressed JPEGs, so the number means nothing on its own; it
/// is only compared with other frames, or photos, of the same scene.
public enum Sharpness {
    /// The frame is split into this many blocks across and down.
    public static let columns = 8
    public static let rows = 6
    /// The share of blocks, the sharpest first, whose detail is averaged:
    /// the subject, not the blurred background around it.
    public static let topShare = 0.1

    /// The Laplacian's energy (how much each pixel differs from its four
    /// neighbours, squared), averaged in each block, then averaged over the
    /// sharpest tenth of the blocks. `luma` is one byte a pixel.
    public static func score(luma: [UInt8], width: Int, height: Int) -> Double? {
        guard width >= 3, height >= 3, luma.count >= width * height else { return nil }
        var sums = [Double](repeating: 0, count: columns * rows)
        var counts = [Int](repeating: 0, count: columns * rows)
        luma.withUnsafeBufferPointer { p in
            for y in 1..<(height - 1) {
                let by = min(rows - 1, y * rows / height)
                let row = y * width
                for x in 1..<(width - 1) {
                    let i = row + x
                    let l = 4 * Int(p[i]) - Int(p[i - 1]) - Int(p[i + 1]) - Int(p[i - width]) - Int(p[i + width])
                    let block = by * columns + min(columns - 1, x * columns / width)
                    sums[block] += Double(l * l)
                    counts[block] += 1
                }
            }
        }
        let blocks = sums.indices.compactMap { counts[$0] > 0 ? sums[$0] / Double(counts[$0]) : nil }
        guard !blocks.isEmpty else { return nil }
        let take = max(1, Int((Double(blocks.count) * topShare).rounded()))
        let top = blocks.sorted(by: >).prefix(take)
        return top.reduce(0, +) / Double(top.count)
    }
}

/// How a frame's sharpness compares with the others of its scene.
public enum SharpnessVerdict: Sendable, Equatable {
    /// Not enough frames of this scene yet to compare.
    case learning
    /// So little detail anywhere (a blank wall, fog, a black frame) that
    /// sharpness can't be judged.
    case flat
    /// `share` is this frame's detail against the sharpest of the others, 0 to 1.
    case sharp(share: Double)
    case softer(share: Double)
    case soft(share: Double)
}

public enum SharpnessJudge {
    /// At or above this share of the sharpest frame it counts as sharp.
    public static let sharpShare = 0.8
    /// Below this share it counts as soft.
    public static let softShare = 0.5
    /// Below this score in every frame there is too little detail to judge.
    /// A first guess from how JPEG noise scores; it only hides the badge.
    public static let minDetail = 30.0

    /// Compares `score` with `others`, the same scene's recent frames or
    /// photos. The sharpest is the 90th percentile of all of them, so one
    /// odd frame doesn't set the bar.
    public static func judge(_ score: Double, against others: [Double], minCompare: Int) -> SharpnessVerdict {
        let all = others + [score]
        let sorted = all.sorted()
        let best = sorted[min(sorted.count - 1, Int((Double(sorted.count - 1) * 0.9).rounded()))]
        if best < minDetail { return .flat }
        guard others.count >= minCompare else { return .learning }
        let share = min(1, score / best)
        if share >= sharpShare { return .sharp(share: share) }
        if share < softShare { return .soft(share: share) }
        return .softer(share: share)
    }
}

/// Keeps live view's recent sharpness scores for the scene in view, and
/// starts again when the scene changes.
public struct SharpnessTracker: Sendable {
    /// Frames kept: at four readings a second, the last ten seconds.
    public var keep = 40
    /// Frames of the scene needed before a frame is judged.
    public var minFrames = 4
    /// How far the frame's brightness blocks may move from where the scene
    /// started before it counts as a new scene (0 to 1, as `FrameSignature`).
    public var newScene = 0.06

    public private(set) var scores: [Double] = []
    private var anchor: FrameSignature?

    public init() {}

    public mutating func add(_ score: Double, signature: FrameSignature) -> SharpnessVerdict {
        if let a = anchor, let moved = signature.motion(since: a), moved >= newScene {
            scores = []
            anchor = nil
        }
        if anchor == nil { anchor = signature }
        let verdict = SharpnessJudge.judge(score, against: scores, minCompare: minFrames)
        scores.append(score)
        if scores.count > keep { scores.removeFirst(scores.count - keep) }
        return verdict
    }

    public mutating func reset() {
        scores = []
        anchor = nil
    }
}

// MARK: Eyes

/// A point in pixels, as Vision's landmarks give it.
public struct EyePoint: Sendable, Equatable {
    public var x: Double
    public var y: Double
    public init(_ x: Double, _ y: Double) {
        self.x = x
        self.y = y
    }
}

/// One face's eyes, from Apple's face landmarks.
public struct FaceEyes: Sendable, Equatable {
    /// The face's width in pixels.
    public var faceWidth: Double
    /// How far the face is turned left or right, in radians; nil when Vision didn't say.
    public var yaw: Double?
    /// The outline of each eye, in pixels.
    public var leftEye: [EyePoint]
    public var rightEye: [EyePoint]

    public init(faceWidth: Double, yaw: Double?, leftEye: [EyePoint], rightEye: [EyePoint]) {
        self.faceWidth = faceWidth
        self.yaw = yaw
        self.leftEye = leftEye
        self.rightEye = rightEye
    }
}

/// What the eye check found in one frame or photo.
public struct EyeReading: Sendable, Equatable {
    /// Faces found.
    public var faces: Int
    /// Faces big enough and turned to the camera enough to judge.
    public var judged: Int
    /// Of those, the faces whose eyes look closed.
    public var closed: Int

    public init(faces: Int, judged: Int, closed: Int) {
        self.faces = faces
        self.judged = judged
        self.closed = closed
    }
}

/// Vision has no closed-eye flag, so the app measures it: each eye's
/// outline is taken as its height against its width, and a face whose two
/// eyes are, on average, flatter than `closedBelow` looks closed. It works
/// best on faces looking at the camera, so turned and small faces aren't judged.
public enum EyeCheck {
    /// An open eye's outline is usually about a third as tall as it is
    /// wide, a closed one's close to a line. A first setting, to tune on
    /// real photos.
    public static let closedBelow = 0.15
    /// Faces narrower than this many pixels have too few pixels per eye.
    public static let minFaceWidth = 48.0
    /// Faces turned further than this (radians, about 26°) aren't judged.
    public static let maxYaw = 0.45

    /// The eye's height against its width, measured along the line through
    /// its two corners, so a tilted head reads the same.
    public static func openness(_ eye: [EyePoint]) -> Double? {
        guard eye.count >= 4,
              let left = eye.min(by: { $0.x < $1.x }), let right = eye.max(by: { $0.x < $1.x }) else { return nil }
        let dx = right.x - left.x, dy = right.y - left.y
        let width = (dx * dx + dy * dy).squareRoot()
        guard width > 0 else { return nil }
        // Distance of each point from the corner-to-corner line, with its side.
        let across = eye.map { p in ((p.x - left.x) * -dy + (p.y - left.y) * dx) / width }
        guard let low = across.min(), let high = across.max() else { return nil }
        return (high - low) / width
    }

    /// True for eyes that look closed, false for open, nil when the face
    /// can't be judged (small, turned away, or its eyes weren't found).
    public static func isClosed(_ face: FaceEyes) -> Bool? {
        guard face.faceWidth >= minFaceWidth else { return nil }
        if let yaw = face.yaw, abs(yaw) > maxYaw { return nil }
        guard let a = openness(face.leftEye), let b = openness(face.rightEye) else { return nil }
        return (a + b) / 2 < closedBelow
    }

    public static func read(_ faces: [FaceEyes]) -> EyeReading {
        let verdicts = faces.compactMap(isClosed)
        return EyeReading(faces: faces.count, judged: verdicts.count, closed: verdicts.filter { $0 }.count)
    }

    /// The kinds of photography where people's eyes are checked.
    public static func checks(_ mode: ShootingMode) -> Bool {
        switch mode {
        case .general, .portrait, .sports, .street, .blackAndWhite, .studio: return true
        case .landscape, .astro, .macro, .wildlife: return false
        }
    }
}

// MARK: Badges

/// One badge under the picture: a result of the pre-filter.
public struct PreFilterBadge: Sendable, Equatable, Identifiable {
    public enum Kind: String, Sendable { case change, sharpness, eyes }
    public enum Tone: Sendable { case good, caution, info }

    public var id: Kind { kind }
    public var kind: Kind
    public var tone: Tone
    public var text: String
    /// The tooltip: how it was measured.
    public var help: String

    public init(kind: Kind, tone: Tone, text: String, help: String) {
        self.kind = kind
        self.tone = tone
        self.text = text
        self.help = help
    }
}

/// What the clipping was measured on, for the label beside it.
public enum ClippingSource: Sendable, Equatable {
    case liveView
    case jpegPhoto
    /// A RAW file, read from the camera's JPEG preview inside it.
    case rawPreview

    /// Added to the clipping warnings on screen (not in the prompt).
    public var label: String {
        switch self {
        case .liveView: return "in the live view JPEG"
        case .jpegPhoto: return "in the JPEG"
        case .rawPreview: return "in the JPEG preview; the RAW keeps more"
        }
    }

    /// The note under the readings.
    public var note: String {
        switch self {
        case .liveView:
            return "Clipping is measured on the live view JPEG. A RAW file keeps more in the highlights and shadows than this shows."
        case .jpegPhoto:
            return "Clipping is measured on the JPEG itself."
        case .rawPreview:
            return "Clipping is measured on the camera's JPEG preview inside the file. The RAW keeps more in the highlights and shadows, so some of it may come back in editing."
        }
    }
}

public enum PreFilter {
    /// The warning as shown on screen: clipping says what it was measured
    /// on. The prompt keeps the warning's own text.
    public static func screenText(_ warning: CoachWarning, source: ClippingSource) -> String {
        switch warning.kind {
        case .highlights, .shadows: return warning.text + " (" + source.label + ")"
        default: return warning.text
        }
    }

    /// Live view: "Same view as the last tip" while the view hasn't changed
    /// since the last tip, so no automatic AI call goes out.
    public static func changeBadge(sameAsLastTip: Bool, autoTips: Bool) -> PreFilterBadge? {
        guard sameAsLastTip else { return nil }
        return PreFilterBadge(
            kind: .change, tone: .info,
            text: autoTips ? "Same view as the last tip: no new AI call" : "Same view as the last tip",
            help: "The frame, the readings, the settings and the photo type haven't changed since the last tip, so the coach doesn't ask the AI again by itself. Press Coach Now to ask anyway.")
    }

    public enum Compared: Sendable { case recentFrames, nearbyPhotos }

    public static func sharpnessBadge(_ verdict: SharpnessVerdict?, compared: Compared) -> PreFilterBadge? {
        guard let verdict else { return nil }
        let others = compared == .recentFrames ? "recent frames" : "similar photos taken just before and after"
        let help = compared == .recentFrames
            ? "Fine detail in the sharpest parts of the frame, against the last few seconds of the same scene. Live view frames are small and compressed, so it is only compared, never judged on its own."
            : "Fine detail in the sharpest parts of the photo, against photos of the same scene taken within a few minutes of it, all measured on the same size of copy."
        func pct(_ share: Double) -> String { "\(Int((share * 100).rounded()))%" }
        switch verdict {
        case .learning:
            return PreFilterBadge(kind: .sharpness, tone: .info,
                                  text: compared == .recentFrames ? "Sharpness: comparing frames…" : "Sharpness: no similar photo nearby to compare",
                                  help: help)
        case .flat:
            return PreFilterBadge(kind: .sharpness, tone: .info, text: "Sharpness: too little detail to judge", help: help)
        case .sharp:
            return PreFilterBadge(kind: .sharpness, tone: .good, text: "Sharp: as sharp as the best \(others)", help: help)
        case .softer(let share):
            return PreFilterBadge(kind: .sharpness, tone: .caution,
                                  text: "A little soft: \(pct(share)) of the detail of the sharpest \(others)", help: help)
        case .soft(let share):
            return PreFilterBadge(kind: .sharpness, tone: .caution,
                                  text: "Soft: \(pct(share)) of the detail of the sharpest \(others)", help: help)
        }
    }

    public static func eyesBadge(_ reading: EyeReading?) -> PreFilterBadge? {
        guard let r = reading, r.faces > 0 else { return nil }
        let help = "An estimate from Apple's face landmarks: each eye's height against its width. Works best on faces looking at the camera; small or turned faces aren't checked."
        if r.closed > 0 {
            let text = r.judged == 1 ? "Eyes look closed" : "Eyes look closed: \(r.closed) of \(r.judged) faces"
            return PreFilterBadge(kind: .eyes, tone: .caution, text: text, help: help)
        }
        if r.judged > 0 {
            return PreFilterBadge(kind: .eyes, tone: .good, text: r.judged == 1 ? "Eyes open" : "Eyes open: \(r.judged) faces",
                                  help: help)
        }
        return PreFilterBadge(kind: .eyes, tone: .info,
                              text: r.faces == 1 ? "Face too small or turned to check the eyes" : "Faces too small or turned to check the eyes",
                              help: help)
    }
}

// MARK: Photo Review's sharpness

/// Photo Review compares a photo's sharpness with photos of the same scene
/// taken just before and after it, as a culling aid. Every photo is measured
/// on the same size of copy (`PhotoReviewPrompt.readingsEdge`).
public enum PhotoSharpness {
    /// Photos looked at on each side of the one on screen, in the folder's order.
    public static let eachSide = 3
    /// Only photos taken within this many seconds of it.
    public static let within: TimeInterval = 600
    /// Only photos whose brightness blocks are this close (0 to 1, as
    /// `FrameSignature`): the same scene, not just the same minute.
    public static let sameScene = 0.08

    /// The photos to measure for `url`, from the folder's list (newest first).
    public static func nearby(_ photos: [PhotoFile], around url: URL) -> [PhotoFile] {
        guard let i = photos.firstIndex(where: { $0.url == url }) else { return [] }
        let taken = photos[i].modified
        let range = max(0, i - eachSide)...min(photos.count - 1, i + eachSide)
        return range.filter { $0 != i }.map { photos[$0] }
            .filter { abs($0.modified.timeIntervalSince(taken)) <= within }
    }

    /// The verdict for a photo, from its score and signature and the nearby
    /// photos' (those of another scene are left out).
    public static func judge(score: Double, signature: FrameSignature,
                             nearby: [(score: Double, signature: FrameSignature)]) -> SharpnessVerdict {
        let same = nearby.filter { n in n.signature.motion(since: signature).map { $0 < sameScene } ?? false }
        return SharpnessJudge.judge(score, against: same.map(\.score), minCompare: 1)
    }
}
