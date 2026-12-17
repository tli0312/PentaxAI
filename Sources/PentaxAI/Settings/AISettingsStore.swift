import AIClient
import Foundation
import Reports

/// The AI server profiles and report thresholds, kept in this app's
/// preferences on this Mac. API keys are in the Keychain.
@MainActor
final class AISettingsStore: ObservableObject {
    @Published private(set) var settings: AISettings
    @Published var thresholds: HotPixelThresholds {
        didSet { save(thresholds, key: Self.thresholdsKey) }
    }
    /// The thresholds of the AF Fine-Tune, Lens Test, Star Focus and Camera Health reports.
    @Published var reportThresholds: ReportThresholds {
        didSet { save(reportThresholds, key: Self.reportThresholdsKey) }
    }
    /// Bumped whenever something a client depends on changes, so the status
    /// check and reports start over with the new settings.
    @Published private(set) var revision = 0

    private static let settingsKey = "aiSettings"
    private static let thresholdsKey = "hotPixelThresholds"
    private static let reportThresholdsKey = "reportThresholds"

    init() {
        settings = Self.load(AISettings.self, key: Self.settingsKey) ?? AISettings()
        thresholds = Self.load(HotPixelThresholds.self, key: Self.thresholdsKey) ?? .standard
        reportThresholds = Self.load(ReportThresholds.self, key: Self.reportThresholdsKey) ?? .standard
    }

    var active: ServerProfile? { settings.active }

    // MARK: Profiles

    @discardableResult
    func addProfile(_ profile: ServerProfile = ServerProfile()) -> ServerProfile {
        var updated = settings
        updated.profiles.append(profile)
        if updated.activeID == nil { updated.activeID = profile.id }
        commit(updated)
        return profile
    }

    func update(_ profile: ServerProfile) {
        guard let index = settings.profiles.firstIndex(where: { $0.id == profile.id }) else { return }
        guard settings.profiles[index] != profile else { return }
        var updated = settings
        updated.profiles[index] = profile
        commit(updated)
    }

    func remove(_ id: UUID) {
        var updated = settings
        updated.profiles.removeAll { $0.id == id }
        if updated.activeID == id { updated.activeID = updated.profiles.first?.id }
        KeychainStore.setKey("", for: id)
        commit(updated)
    }

    func activate(_ id: UUID) {
        var updated = settings
        updated.activeID = id
        commit(updated)
    }

    // MARK: Keys

    func apiKey(for id: UUID) -> String { KeychainStore.key(for: id) ?? "" }

    @discardableResult
    func setAPIKey(_ key: String, for id: UUID) -> Bool {
        let ok = KeychainStore.setKey(key, for: id)
        revision += 1
        return ok
    }

    // MARK: Clients

    /// A client for the active profile, or why there isn't one.
    func makeClient() -> Result<(AIClient, ServerProfile), AIError> {
        guard let profile = active else {
            return .failure(.notSetUp("No AI server is set up. Add one under Settings > AI Server."))
        }
        return client(for: profile).map { ($0, profile) }
    }

    func client(for profile: ServerProfile) -> Result<AIClient, AIError> {
        AIClient.make(profile, apiKey: KeychainStore.key(for: profile.id))
    }

    // MARK: Import and export

    func exportData(_ profile: ServerProfile, includeKey: Bool) throws -> Data {
        try ProfileExport.encode(profile, apiKey: KeychainStore.key(for: profile.id), includeKey: includeKey)
    }

    @discardableResult
    func importProfile(_ data: Data) throws -> ServerProfile {
        let export = try ProfileExport.decode(data)
        let profile = addProfile(export.profile)
        if let key = export.apiKey, !key.isEmpty { KeychainStore.setKey(key, for: profile.id) }
        return profile
    }

    // MARK: Saving

    private func commit(_ updated: AISettings) {
        settings = updated
        save(updated, key: Self.settingsKey)
        revision += 1
    }

    private func save<T: Encodable>(_ value: T, key: String) {
        if let data = try? JSONEncoder().encode(value) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    private static func load<T: Decodable>(_ type: T.Type, key: String) -> T? {
        guard let data = UserDefaults.standard.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }
}
