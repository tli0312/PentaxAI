import Foundation
import ImageKit

/// What the app measures in one live view frame. These are code, not AI:
/// they show, with their warnings, even when the AI server is off.
public struct LiveReadings: Sendable, Equatable, Codable {
    public var width: Int
    public var height: Int
    /// Share of pixels with any channel at 255.
    public var highlightsClipped: Double
    /// Share of the top third of the frame (often the sky) with any channel at 255.
    public var topThirdClipped: Double
    public var redClipped: Double
    public var greenClipped: Double
    public var blueClipped: Double
    /// Share of pixels with brightness 0 to 2.
    public var shadowsClipped: Double
    /// Average brightness, 0 to 255.
    public var meanBrightness: Double
    /// The brightness the darkest 2% of pixels are below, and the brightest
    /// 2% above, 0 to 255.
    public var darkEnd: Int
    public var brightEnd: Int
    /// Share of the frame marked by focus peaking (medium level).
    public var focusCoverage: Double
    /// Focus peaking in each ninth of the frame, left to right then top to
    /// bottom: the share of that ninth that is marked.
    public var focusCells: [Double]
    /// Horizon tilt in degrees, positive when the right side is lower
    /// (turn the camera clockwise to level it). Nil when no horizon was found.
    public var tiltDegrees: Double?
    /// How much the frame changed since the frame analysed before it: the
    /// average change in brightness of 32 × 24 blocks, 0 to 1. Nil for the first.
    public var motion: Double?
    /// Astro: stars found, and their typical half-flux radius in live view pixels.
    public var starCount: Int?
    public var starSize: Double?
    /// How much fine detail the sharpest parts of the frame hold (see
    /// `Sharpness`). Only means something next to other frames of the same
    /// scene, so it is never sent to the model. Nil in sessions saved before 0.10.
    public var sharpness: Double?

    public init(width: Int, height: Int, highlightsClipped: Double, topThirdClipped: Double, redClipped: Double,
                greenClipped: Double, blueClipped: Double, shadowsClipped: Double, meanBrightness: Double,
                darkEnd: Int, brightEnd: Int, focusCoverage: Double, focusCells: [Double],
                tiltDegrees: Double? = nil, motion: Double? = nil, starCount: Int? = nil, starSize: Double? = nil,
                sharpness: Double? = nil) {
        self.width = width
        self.height = height
        self.highlightsClipped = highlightsClipped
        self.topThirdClipped = topThirdClipped
        self.redClipped = redClipped
        self.greenClipped = greenClipped
        self.blueClipped = blueClipped
        self.shadowsClipped = shadowsClipped
        self.meanBrightness = meanBrightness
        self.darkEnd = darkEnd
        self.brightEnd = brightEnd
        self.focusCoverage = focusCoverage
        self.focusCells = focusCells
        self.tiltDegrees = tiltDegrees
        self.motion = motion
        self.starCount = starCount
        self.starSize = starSize
        self.sharpness = sharpness
    }

    /// The names of the ninths, in `focusCells` order.
    public static let cellNames = ["top left", "top", "top right", "left", "centre", "right",
                                   "bottom left", "bottom", "bottom right"]

    /// Where most of the sharp detail is, such as "centre". Nil when almost
    /// nothing is marked.
    public var focusPlace: String? {
        guard focusCells.count == 9, focusCoverage >= 0.001,
              let best = focusCells.indices.max(by: { focusCells[$0] < focusCells[$1] }) else { return nil }
        return Self.cellNames[best]
    }

    /// The overall look of the histogram, in a word.
    public var brightnessShape: String {
        if meanBrightness < 60 { return "dark" }
        if meanBrightness > 190 { return "bright" }
        if brightEnd - darkEnd < 110 { return "low contrast" }
        return "spread"
    }
}

/// A frame's brightness in 32 × 24 blocks, to tell how much changed
/// between two frames.
public struct FrameSignature: Sendable, Equatable {
    public static let columns = 32
    public static let rows = 24
    public var blocks: [Double]

    public init(blocks: [Double]) { self.blocks = blocks }

    /// Average difference between matching blocks, 0 to 1.
    public func motion(since other: FrameSignature) -> Double? {
        guard blocks.count == other.blocks.count, !blocks.isEmpty else { return nil }
        var total = 0.0
        for i in blocks.indices { total += abs(blocks[i] - other.blocks[i]) }
        return total / Double(blocks.count) / 255
    }
}

/// Works out the readings from plain RGBA bytes (8 bits a channel, 4 bytes
/// a pixel), so it can be tested without an image framework. The horizon
/// tilt comes from Apple's Vision framework in the app, and the eyes from
/// `FaceEyesDetector`.
public enum LiveAnalysis {
    /// Focus peaking threshold: the same medium level PentaxUtility's live view uses.
    public static let peakingThreshold = FocusPeaking.Level.medium.threshold

    public static func analyse(rgba: [UInt8], width: Int, height: Int, previous: FrameSignature?,
                               tiltDegrees: Double? = nil, stars: Bool = false) -> (LiveReadings, FrameSignature) {
        let n = width * height
        guard width >= 3, height >= 3, rgba.count >= n * 4 else {
            let empty = LiveReadings(width: width, height: height, highlightsClipped: 0, topThirdClipped: 0, redClipped: 0,
                                     greenClipped: 0, blueClipped: 0, shadowsClipped: 0, meanBrightness: 0, darkEnd: 0,
                                     brightEnd: 0, focusCoverage: 0, focusCells: Array(repeating: 0, count: 9))
            return (empty, FrameSignature(blocks: []))
        }
        var lumaCounts = [Int](repeating: 0, count: 256)
        var bright = 0, topBright = 0, red = 0, green = 0, blue = 0, dark = 0
        var sum = 0
        let topRows = height / 3
        let cols = FrameSignature.columns, rows = FrameSignature.rows
        var blockSums = [Double](repeating: 0, count: cols * rows)
        var blockCounts = [Int](repeating: 0, count: cols * rows)
        var luma = [UInt8](repeating: 0, count: n)
        rgba.withUnsafeBufferPointer { p in
            for y in 0..<height {
                let by = min(rows - 1, y * rows / height)
                for x in 0..<width {
                    let i = (y * width + x) * 4
                    let r = Int(p[i]), g = Int(p[i + 1]), b = Int(p[i + 2])
                    let l = FocusPeaking.lumaValue(r, g, b)
                    luma[y * width + x] = UInt8(l)
                    lumaCounts[l] += 1
                    sum += l
                    if r == 255 { red += 1 }
                    if g == 255 { green += 1 }
                    if b == 255 { blue += 1 }
                    if r == 255 || g == 255 || b == 255 {
                        bright += 1
                        if y < topRows { topBright += 1 }
                    }
                    if l <= 2 { dark += 1 }
                    let block = by * cols + min(cols - 1, x * cols / width)
                    blockSums[block] += Double(l)
                    blockCounts[block] += 1
                }
            }
        }
        let total = Double(n)
        let mask = FocusPeaking.mask(luma: luma, width: width, height: height, threshold: peakingThreshold)
        var cellMarked = [Int](repeating: 0, count: 9)
        var cellSize = [Int](repeating: 0, count: 9)
        for y in 0..<height {
            let cy = min(2, y * 3 / height)
            for x in 0..<width {
                let cell = cy * 3 + min(2, x * 3 / width)
                cellSize[cell] += 1
                if mask[y * width + x] != 0 { cellMarked[cell] += 1 }
            }
        }
        let signature = FrameSignature(blocks: blockSums.indices.map { blockCounts[$0] > 0 ? blockSums[$0] / Double(blockCounts[$0]) : 0 })
        var starCount: Int?
        var starSize: Double?
        if stars {
            let reading = StarMeasure.measure(StarMeasure.linearLuma(rgba: rgba, width: width, height: height),
                                              width: width, height: height)
            starCount = reading.stars.count
            starSize = reading.hfr
        }
        let readings = LiveReadings(
            width: width, height: height,
            highlightsClipped: Double(bright) / total,
            topThirdClipped: topRows > 0 ? Double(topBright) / Double(topRows * width) : 0,
            redClipped: Double(red) / total, greenClipped: Double(green) / total, blueClipped: Double(blue) / total,
            shadowsClipped: Double(dark) / total,
            meanBrightness: Double(sum) / total,
            darkEnd: percentile(lumaCounts, total: n, share: 0.02),
            brightEnd: percentile(lumaCounts, total: n, share: 0.98),
            focusCoverage: FocusPeaking.coverage(mask),
            focusCells: (0..<9).map { cellSize[$0] > 0 ? Double(cellMarked[$0]) / Double(cellSize[$0]) : 0 },
            tiltDegrees: tiltDegrees,
            motion: previous.flatMap { signature.motion(since: $0) },
            starCount: starCount, starSize: starSize,
            sharpness: Sharpness.score(luma: luma, width: width, height: height))
        return (readings, signature)
    }

    /// The brightness below which `share` of the pixels lie.
    static func percentile(_ counts: [Int], total: Int, share: Double) -> Int {
        let target = Int((Double(total) * share).rounded(.up))
        var seen = 0
        for (value, count) in counts.enumerated() {
            seen += count
            if seen >= max(1, target) { return value }
        }
        return 255
    }
}
