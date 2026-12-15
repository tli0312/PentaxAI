import Foundation

/// The thresholds the AF Fine-Tune, Lens Test, Star Focus and Camera Health
/// reports are judged by. Editable in Settings; the model never sets a verdict.
public struct ReportThresholds: Codable, Sendable, Equatable {
    public var fineTune: FineTuneThresholds
    public var lens: LensThresholds
    public var star: StarThresholds
    public var health: HealthThresholds

    public init(fineTune: FineTuneThresholds = .init(), lens: LensThresholds = .init(),
                star: StarThresholds = .init(), health: HealthThresholds = .init()) {
        self.fineTune = fineTune
        self.lens = lens
        self.star = star
        self.health = health
    }

    public static let standard = ReportThresholds()

    // Thresholds saved by an older version lack the newer tests.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        fineTune = try c.decodeIfPresent(FineTuneThresholds.self, forKey: .fineTune) ?? .init()
        lens = try c.decodeIfPresent(LensThresholds.self, forKey: .lens) ?? .init()
        star = try c.decodeIfPresent(StarThresholds.self, forKey: .star) ?? .init()
        health = try c.decodeIfPresent(HealthThresholds.self, forKey: .health) ?? .init()
    }
}

public struct FineTuneThresholds: Codable, Sendable, Equatable {
    /// How far ahead (percent) the best setting must be of every setting that
    /// isn't next to it. Closer than this, two separate settings score alike
    /// and the series can't pick one.
    public var clearMarginPercent: Int
    /// The widest spread (percent) between repeat shots at the best setting
    /// and the runner-up before the series counts as noisy.
    public var repeatSpreadPercent: Int
    /// A best setting this many steps from the last run's (same body and
    /// lens) makes it "watch".
    public var disagreeSteps: Int

    public init(clearMarginPercent: Int = 3, repeatSpreadPercent: Int = 10, disagreeSteps: Int = 2) {
        self.clearMarginPercent = clearMarginPercent
        self.repeatSpreadPercent = repeatSpreadPercent
        self.disagreeSteps = disagreeSteps
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = FineTuneThresholds()
        clearMarginPercent = try c.decodeIfPresent(Int.self, forKey: .clearMarginPercent) ?? d.clearMarginPercent
        repeatSpreadPercent = try c.decodeIfPresent(Int.self, forKey: .repeatSpreadPercent) ?? d.repeatSpreadPercent
        disagreeSteps = try c.decodeIfPresent(Int.self, forKey: .disagreeSteps) ?? d.disagreeSteps
    }
}

public struct LensThresholds: Codable, Sendable, Equatable {
    /// One side's corners trailing the other's by this much (percent) makes it "watch".
    public var watchSideGapPercent: Int
    /// The same side trailing by this much at two or more apertures makes it "act".
    public var actSideGapPercent: Int
    /// The centre losing this much (percent) since the last run of the same
    /// lens, at the same aperture, makes it "watch".
    public var dropWatchPercent: Int

    public init(watchSideGapPercent: Int = 15, actSideGapPercent: Int = 25, dropWatchPercent: Int = 15) {
        self.watchSideGapPercent = watchSideGapPercent
        self.actSideGapPercent = actSideGapPercent
        self.dropWatchPercent = dropWatchPercent
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = LensThresholds()
        watchSideGapPercent = try c.decodeIfPresent(Int.self, forKey: .watchSideGapPercent) ?? d.watchSideGapPercent
        actSideGapPercent = try c.decodeIfPresent(Int.self, forKey: .actSideGapPercent) ?? d.actSideGapPercent
        dropWatchPercent = try c.decodeIfPresent(Int.self, forKey: .dropWatchPercent) ?? d.dropWatchPercent
    }
}

public struct StarThresholds: Codable, Sendable, Equatable {
    /// More points than this that break the V shape make it "watch".
    public var maxOutOfOrder: Int
    /// How much (percent) a point may go the wrong way before it counts as
    /// breaking the V shape; star sizes wobble a little with the seeing.
    public var tolerancePercent: Int
    /// A shot with fewer stars than this makes it "watch".
    public var fewestStars: Int

    public init(maxOutOfOrder: Int = 1, tolerancePercent: Int = 5, fewestStars: Int = 5) {
        self.maxOutOfOrder = maxOutOfOrder
        self.tolerancePercent = tolerancePercent
        self.fewestStars = fewestStars
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = StarThresholds()
        maxOutOfOrder = try c.decodeIfPresent(Int.self, forKey: .maxOutOfOrder) ?? d.maxOutOfOrder
        tolerancePercent = try c.decodeIfPresent(Int.self, forKey: .tolerancePercent) ?? d.tolerancePercent
        fewestStars = try c.decodeIfPresent(Int.self, forKey: .fewestStars) ?? d.fewestStars
    }
}

public struct HealthThresholds: Codable, Sendable, Equatable {
    /// Dust spots up by this many since the check before makes it "watch".
    public var dustIncrease: Int
    /// Dark dust spots, the ones most likely to show in photos, up by this
    /// many since the check before makes it "watch".
    public var darkDustIncrease: Int

    public init(dustIncrease: Int = 3, darkDustIncrease: Int = 1) {
        self.dustIncrease = dustIncrease
        self.darkDustIncrease = darkDustIncrease
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = HealthThresholds()
        dustIncrease = try c.decodeIfPresent(Int.self, forKey: .dustIncrease) ?? d.dustIncrease
        darkDustIncrease = try c.decodeIfPresent(Int.self, forKey: .darkDustIncrease) ?? d.darkDustIncrease
    }
}
