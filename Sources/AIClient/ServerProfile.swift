import Foundation

/// One AI server you can use, as entered in Settings. Nothing here has a
/// default that points at a real machine: a new profile is empty until you
/// fill it in, and the models are picked from the server's own list.
/// The API key is not part of the profile; the app keeps it in the Keychain.
public struct ServerProfile: Codable, Sendable, Equatable, Identifiable {
    public var id: UUID
    /// Your name for it, such as "Home server".
    public var name: String
    /// The server's OpenAI-compatible address, such as http://localhost:8000/v1.
    public var serverURL: String
    /// Tried when the server address doesn't answer, such as the same server
    /// by its IP address. Optional.
    public var backupURL: String
    /// For anything you wait on: report summaries, quick answers.
    public var quickModel: String
    /// For "Explain in depth" and comparing many runs. Only used when you ask.
    public var carefulModel: String
    /// No longer used: manual search runs its own model on this Mac since
    /// 0.6. Kept so saved and exported profiles still read the same.
    public var embeddingModel: String
    /// Long edge of pictures sent to the model, in pixels.
    public var imageLongEdge: Int
    /// Off by default: only addresses on your own network are allowed, so a
    /// typo can't send anything to the internet.
    public var allowPublicAddress: Bool

    public init(id: UUID = UUID(), name: String = "New server", serverURL: String = "", backupURL: String = "",
                quickModel: String = "", carefulModel: String = "", embeddingModel: String = "",
                imageLongEdge: Int = 1024, allowPublicAddress: Bool = false) {
        self.id = id
        self.name = name
        self.serverURL = serverURL
        self.backupURL = backupURL
        self.quickModel = quickModel
        self.carefulModel = carefulModel
        self.embeddingModel = embeddingModel
        self.imageLongEdge = imageLongEdge
        self.allowPublicAddress = allowPublicAddress
    }

    /// Example values shown as placeholders in Settings. Never used as values.
    public static let exampleServerURL = "http://localhost:8000/v1"
    public static let exampleBackupURL = "http://192.168.1.20:8000/v1"

    /// Whether the profile has what a report needs.
    public var isUsable: Bool {
        !serverURL.trimmingCharacters(in: .whitespaces).isEmpty && !quickModel.trimmingCharacters(in: .whitespaces).isEmpty
    }

    // Older or hand-written files may leave fields out.
    private enum CodingKeys: String, CodingKey {
        case id, name, serverURL, backupURL, quickModel, carefulModel, embeddingModel, imageLongEdge, allowPublicAddress
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? "Imported server"
        serverURL = try c.decodeIfPresent(String.self, forKey: .serverURL) ?? ""
        backupURL = try c.decodeIfPresent(String.self, forKey: .backupURL) ?? ""
        quickModel = try c.decodeIfPresent(String.self, forKey: .quickModel) ?? ""
        carefulModel = try c.decodeIfPresent(String.self, forKey: .carefulModel) ?? ""
        embeddingModel = try c.decodeIfPresent(String.self, forKey: .embeddingModel) ?? ""
        imageLongEdge = try c.decodeIfPresent(Int.self, forKey: .imageLongEdge) ?? 1024
        allowPublicAddress = try c.decodeIfPresent(Bool.self, forKey: .allowPublicAddress) ?? false
    }
}

/// Every saved profile and which one is in use. Kept in the app's
/// preferences on this Mac, never in a file in the repository.
public struct AISettings: Codable, Sendable, Equatable {
    public var profiles: [ServerProfile]
    public var activeID: UUID?

    public init(profiles: [ServerProfile] = [], activeID: UUID? = nil) {
        self.profiles = profiles
        self.activeID = activeID
    }

    public var active: ServerProfile? {
        profiles.first { $0.id == activeID } ?? profiles.first
    }
}

/// A profile as a small JSON file, for moving it to another Mac. The API
/// key is left out unless you ask for it.
public struct ProfileExport: Codable, Sendable, Equatable {
    public static let formatName = "PentaxAI server profile"

    public var format: String
    public var version: Int
    public var profile: ServerProfile
    public var apiKey: String?

    public init(profile: ServerProfile, apiKey: String?) {
        self.format = Self.formatName
        self.version = 1
        self.profile = profile
        self.apiKey = apiKey
    }

    public static func encode(_ profile: ServerProfile, apiKey: String?, includeKey: Bool) throws -> Data {
        let export = ProfileExport(profile: profile, apiKey: includeKey ? apiKey : nil)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(export)
    }

    /// Reads an exported profile. It gets a new ID, so importing the same
    /// file twice makes two profiles rather than overwriting one.
    public static func decode(_ data: Data) throws -> ProfileExport {
        var export = try JSONDecoder().decode(ProfileExport.self, from: data)
        guard export.format == formatName else { throw ProfileImportError.notAProfile }
        export.profile.id = UUID()
        return export
    }
}

public enum ProfileImportError: Error, CustomStringConvertible {
    case notAProfile

    public var description: String { "This file isn't a PentaxAI server profile." }
}
