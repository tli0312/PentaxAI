import AIClient
import Coach
import Foundation
import ManualIndex
import ToolKit

/// Shoot Plan: a place typed by name, a date and a photo type; the page
/// works out the light, the night sky and the star limits on this Mac,
/// fetches the weather from Open-Meteo (unless Get weather is off), picks
/// the lens with Lens Pick and has the AI write the plan in a few
/// sentences. Nothing goes online until Plan the Shoot is pressed. Recent
/// places are remembered; plans aren't saved.
@MainActor
final class ShootPlanModel: ObservableObject {
    enum Stage: Equatable {
        case idle
        case findingPlace
        /// The sky is on screen; the weather, the lens or the words are coming.
        case working(String)
        case done
        case failed(String)
    }

    @Published var placeText = ""
    @Published var date = Date()
    @Published var scene: ShootingPlan.Scene = .astro
    @Published var details = ""
    /// Get weather: on unless turned off, remembered between launches.
    @Published var getWeather: Bool = UserDefaults.standard.object(forKey: "ShootPlan.weather") as? Bool ?? true {
        didSet { UserDefaults.standard.set(getWeather, forKey: "ShootPlan.weather") }
    }
    /// The format when no camera is connected; shared with Lens Pick's switch.
    @Published var chosenFormat: CameraFormat =
        CameraFormat(rawValue: UserDefaults.standard.string(forKey: "LensPick.format") ?? "") ?? .fullFrame {
        didSet { UserDefaults.standard.set(chosenFormat.rawValue, forKey: "LensPick.format") }
    }
    @Published private(set) var stage: Stage = .idle
    @Published private(set) var found: PlaceFound?
    @Published private(set) var facts: ShootPlanFacts?
    @Published private(set) var words: ShootPlanWords?
    @Published private(set) var recent: RecentPlaces = RecentPlaces.load()

    let lenses: LensLibraryModel
    let settings: AISettingsStore
    let link: CameraLink
    private let searcher: PlaceSearching = MapPlaceSearch()
    private let fetcher: WebFetching = URLSessionFetcher()
    private var run = UUID()

    init(lenses: LensLibraryModel, settings: AISettingsStore, link: CameraLink) {
        self.lenses = lenses
        self.settings = settings
        self.link = link
    }

    var plan: ShootingPlan { ShootingPlan(scene: scene, details: details) }
    var connectedBody: String? { lenses.connectedBody }
    var format: CameraFormat { connectedBody.map(CameraFormat.of(body:)) ?? chosenFormat }

    var isBusy: Bool {
        switch stage {
        case .findingPlace, .working: return true
        default: return false
        }
    }

    var canPlan: Bool {
        plan.isComplete && !isBusy && !placeText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// The day picked, as a calendar day on this Mac.
    var day: ShootDay { ShootDay(date) }

    /// Times in the place's own time zone, in the Mac's 12- or 24-hour style.
    var clock: ShootClock? { facts.map { ShootClock(timeZone: $0.place.timeZone) } }

    func useRecent(_ place: ShootPlace) {
        placeText = place.name
    }

    func forget(_ place: ShootPlace) {
        recent.remove(place)
        recent.save()
    }

    func planShoot() {
        guard canPlan else { return }
        let id = UUID()
        run = id
        stage = .findingPlace
        found = nil
        facts = nil
        words = nil
        let text = placeText
        Task {
            let result = await PlaceLookup.find(text, recent: recent, searcher: searcher)
            guard run == id else { return }
            switch result {
            case .failure(let problem):
                stage = .failed(problem.description)
            case .success(let place):
                await work(place, id: id)
            }
        }
    }

    /// Plans again with another of the map search's matches.
    func choose(_ other: ShootPlace) {
        guard let found, !isBusy else { return }
        let id = UUID()
        run = id
        var others = found.others.filter { $0.id != other.id }
        others.insert(found.place, at: 0)
        placeText = other.name
        facts = nil
        words = nil
        Task { await work(PlaceFound(place: other, others: others), id: id) }
    }

    private func work(_ place: PlaceFound, id: UUID) async {
        found = place
        if !place.place.timeZoneGuessed {
            recent.add(place.place)
            recent.save()
        }
        let plan = self.plan
        let day = self.day
        let body = connectedBody
        let format = self.format
        let options = LensOptions.make(bag: lenses.bag, format: format)
        let units = WeatherUnits.of(.current)
        stage = .working("Working out the sky…")
        var sky = await Task.detached(priority: .userInitiated) {
            ShootPlanFacts.sky(place: place.place, day: day, plan: plan, format: format, body: body,
                               options: options, units: units)
        }.value
        guard run == id else { return }
        if !getWeather { sky.setWeather(.off) }
        facts = sky

        var client: ChatAnswering?
        var model = ""
        if case .success(let (made, profile)) = settings.makeClient() {
            client = made
            model = profile.quickModel.trimmingCharacters(in: .whitespaces)
        }

        // The weather and the lens at the same time.
        stage = .working(getWeather ? "Getting the weather and picking a lens…" : "Picking a lens…")
        let wantWeather = getWeather
        let fetcher = self.fetcher
        let today = ShootDay(Date(), in: place.place.timeZone)
        let chat = client
        let quickModel = model
        async let weather = Self.weather(place: place.place, day: day, today: today, wanted: wantWeather, fetcher: fetcher)
        async let lens = LensPicker.pick(plan: plan, options: options, format: format, body: body, model: quickModel,
                                         client: chat, timeout: AIClient.quickTimeout)
        let (outcome, pick) = await (weather, lens)
        guard run == id else { return }
        sky.setWeather(outcome)
        sky.lens = pick
        facts = sky

        let clock = ShootClock(timeZone: place.place.timeZone)
        stage = .working(client != nil && !model.isEmpty ? "Asking \(model) to write the plan…" : "Writing the plan…")
        let written = await ShootPlanWriter.write(facts: sky, clock: clock, model: model, client: client,
                                                  timeout: AIClient.quickTimeout)
        guard run == id else { return }
        words = written
        stage = .done
        let source: String
        switch written.source {
        case .ai(let name): source = "written by \(name)"
        case .template: source = "written from the numbers"
        }
        link.record("Shoot Plan for \(plan.title) on \(day.isoText): \(source)")
    }

    private static func weather(place: ShootPlace, day: ShootDay, today: ShootDay, wanted: Bool,
                                fetcher: WebFetching) async -> WeatherOutcome {
        guard wanted else { return .off }
        if let why = WeatherClient.outOfRange(day: day, today: today) { return .unavailable(why) }
        do {
            return .hours(try await WeatherClient.fetch(place: place, day: day, fetcher: fetcher))
        } catch let problem as WeatherProblem {
            return .unavailable(problem.description)
        } catch {
            return .unavailable(error.localizedDescription)
        }
    }
}
