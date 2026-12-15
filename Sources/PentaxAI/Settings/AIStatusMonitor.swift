import AIClient
import Foundation

/// The status dot in the toolbar: asks the active server for its model
/// list at launch and every 60 seconds.
@MainActor
final class AIStatusMonitor: ObservableObject {
    enum State: Equatable {
        case notSetUp
        case checking
        /// Answered quickly from the server address.
        case online(models: Int)
        /// Answered, but slowly or only from the backup address.
        case slow(String)
        case offline(String)

        var help: String {
            switch self {
            case .notSetUp: return "No AI server set up. Reports show their numbers only."
            case .checking: return "Checking the AI server…"
            case .online(let models): return "AI server online, \(models) models."
            case .slow(let why): return "AI server online, but \(why)."
            case .offline(let why): return "AI server offline: \(why) Reports show their numbers only."
            }
        }
    }

    @Published private(set) var state: State = .checking
    private var loop: Task<Void, Never>?
    private let settings: AISettingsStore

    static let interval: UInt64 = 60

    init(settings: AISettingsStore) {
        self.settings = settings
    }

    func start() {
        loop?.cancel()
        loop = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                await self?.checkNow()
                try? await Task.sleep(nanoseconds: Self.interval * 1_000_000_000)
            }
        }
    }

    func checkNow() async {
        let made = settings.makeClient()
        guard case .success(let (client, profile)) = made, profile.isUsable else {
            if case .failure(let error) = made, case .notAllowed = error {
                state = .offline(error.description)
            } else {
                state = .notSetUp
            }
            return
        }
        if state == .notSetUp { state = .checking }
        do {
            let list = try await client.models()
            if list.usedBackup {
                state = .slow("only the backup address answered")
            } else if list.seconds > 1.5 {
                state = .slow(String(format: "it took %.1f s to answer", list.seconds))
            } else {
                state = .online(models: list.ids.count)
            }
        } catch let error as AIError {
            state = .offline(error.description)
        } catch {
            state = .offline(error.localizedDescription)
        }
    }
}
