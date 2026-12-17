import Foundation

/// Decides when the coach asks for a tip on its own: once the view has
/// been steady for 2 seconds and something changed since the last tip (the
/// readings, the settings or the shooting mode), and at most once every 5
/// seconds. A press of Coach asks at once. While a tip is on its way, a
/// view that starts moving makes it stale, so the app cancels it.
public struct CoachScheduler: Sendable {
    public var minimumGap: TimeInterval = 5
    public var steadyFor: TimeInterval = 2
    public var limits = CoachThresholds()

    public private(set) var steadySince: Date?
    public private(set) var lastAsked: Date?
    private var askedReadings: LiveReadings?
    private var askedSettings: String?
    private var askedMode: ShootingMode?

    public init() {}

    /// Takes each new set of readings.
    public mutating func observe(_ readings: LiveReadings, at now: Date) {
        if isSteady(readings) {
            if steadySince == nil { steadySince = now }
        } else {
            steadySince = nil
        }
    }

    public func isSteady(_ readings: LiveReadings) -> Bool {
        (readings.motion ?? 0) < limits.steady
    }

    /// Whether to ask on its own now. `settings` is the settings as text, so
    /// a change on the camera counts as a change.
    public func shouldAsk(_ readings: LiveReadings, settings: String, mode: ShootingMode, at now: Date) -> Bool {
        guard let since = steadySince, now.timeIntervalSince(since) >= steadyFor else { return false }
        if let last = lastAsked, now.timeIntervalSince(last) < minimumGap { return false }
        guard let before = askedReadings else { return true }
        return mode != askedMode || settings != askedSettings || Self.changed(before, readings)
    }

    /// Notes that a tip was asked for, by Coach or on its own.
    public mutating func asked(_ readings: LiveReadings, settings: String, mode: ShootingMode, at now: Date) {
        lastAsked = now
        askedReadings = readings
        askedSettings = settings
        askedMode = mode
    }

    /// Forgets the last tip's readings, so the next steady view asks again
    /// (after live view restarts, for example).
    public mutating func reset() {
        steadySince = nil
        askedReadings = nil
        askedSettings = nil
        askedMode = nil
    }

    /// Whether the scene changed enough since the last tip to be worth another.
    public static func changed(_ a: LiveReadings, _ b: LiveReadings) -> Bool {
        func share(_ x: Double, _ y: Double) -> Bool {
            abs(x - y) >= 0.01 || (max(x, y) >= 0.002 && max(x, y) >= 2 * min(x, y))
        }
        if share(a.highlightsClipped, b.highlightsClipped) || share(a.shadowsClipped, b.shadowsClipped) { return true }
        if abs(a.meanBrightness - b.meanBrightness) >= 10 { return true }
        if abs(a.focusCoverage - b.focusCoverage) >= 0.005 && max(a.focusCoverage, b.focusCoverage) >= 1.3 * min(a.focusCoverage, b.focusCoverage) {
            return true
        }
        if a.focusPlace != b.focusPlace { return true }
        switch (a.tiltDegrees, b.tiltDegrees) {
        case let (x?, y?): if abs(x - y) >= 1 { return true }
        case (nil, nil): break
        default: return true
        }
        if let x = a.starSize, let y = b.starSize, abs(x - y) >= 0.3 { return true }
        return false
    }
}
