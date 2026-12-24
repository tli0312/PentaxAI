import Coach
import ManualIndex
import SwiftUI
import ToolKit

/// Type a place, pick a date and a photo type, and press Plan the Shoot:
/// the light, the night sky, the weather, the lens from your bag, the star
/// limits for Astro, and the plan in a few sentences, all in the place's
/// own time.
struct ShootPlanView: View {
    @ObservedObject var model: ShootPlanModel
    @ObservedObject var lenses: LensLibraryModel
    let openLensSettings: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
                .padding([.horizontal, .top], 18)
                .padding(.bottom, 10)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    content
                }
                .padding(18)
                .frame(maxWidth: 760, alignment: .topLeading)
                .frame(maxWidth: .infinity, alignment: .topLeading)
                .textSelection(.enabled)
            }
        }
        .frame(minWidth: 440)
    }

    // MARK: The inputs

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Shoot Plan").font(.title2.weight(.semibold))
                .help("Type a place and pick a date and what you'll shoot. Shoot Plan works out the light, the moon and the Milky Way on this Mac, gets the weather from Open-Meteo, picks the lens from your bag and writes a short plan. Only the place name (to Apple's map search) and its coordinates and date (to Open-Meteo) leave the Mac, when you press Plan the Shoot.")
            HStack(spacing: 8) {
                TextField("Place, such as \"Point Reyes Lighthouse\" or 37.87, -122.26", text: $model.placeText)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { model.planShoot() }
                if !model.recent.places.isEmpty {
                    Menu("Recent") {
                        ForEach(model.recent.places) { place in
                            Button(place.name) { model.useRecent(place) }
                        }
                        Divider()
                        Menu("Forget a Place") {
                            ForEach(model.recent.places) { place in
                                Button(place.name) { model.forget(place) }
                            }
                        }
                    }
                    .fixedSize()
                }
                DatePicker("Date", selection: $model.date, displayedComponents: .date)
                    .labelsHidden()
                    .fixedSize()
            }
            VStack(alignment: .leading, spacing: 6) {
                Picker("Shooting", selection: $model.scene) {
                    ForEach(ShootingPlan.Scene.firstRow) { Text($0.name).tag($0) }
                }
                Picker("More", selection: $model.scene) {
                    ForEach(ShootingPlan.Scene.secondRow) { Text($0.name).tag($0) }
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(maxWidth: 520)
            TextField(model.scene == .ownWords ? "What will you shoot? Such as \"the harbour lights from the pier\""
                      : "Anything to add, such as \"from the beach\" or \"with a friend as the subject\" (optional)",
                      text: $model.details)
                .textFieldStyle(.roundedBorder)
                .onSubmit { model.planShoot() }
            HStack(spacing: 12) {
                formatRow
                Spacer(minLength: 8)
                Toggle("Get weather", isOn: $model.getWeather)
                    .help("Gets the hourly forecast from Open-Meteo when you press Plan the Shoot. Turn it off to stay offline; everything else still works.")
                Button(model.facts == nil ? "Plan the Shoot" : "Plan Again") { model.planShoot() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!model.canPlan)
            }
        }
    }

    @ViewBuilder
    private var formatRow: some View {
        if let camera = model.connectedBody {
            HStack(spacing: 8) {
                Image(systemName: "camera").foregroundStyle(.secondary)
                Text("\(camera) connected: \(model.format.name.lowercased()).").font(.caption).foregroundStyle(.secondary)
            }
        } else {
            HStack(spacing: 8) {
                Text("No camera. Plan for:").font(.caption).foregroundStyle(.secondary)
                Picker("Format", selection: $model.chosenFormat) {
                    ForEach(CameraFormat.allCases) { Text($0.name).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 200)
            }
        }
    }

    // MARK: The result

    @ViewBuilder
    private var content: some View {
        switch model.stage {
        case .idle:
            Text("Shoot Plan works out sunrise, sunset, golden and blue hours, the moon, full darkness and the Milky Way's core for any place and date, and picks the lens from your bag. Places you've planned for are remembered under Recent, so they work offline next time.")
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        case .findingPlace:
            ProgressRow(text: "Finding \(model.placeText.trimmingCharacters(in: .whitespacesAndNewlines))…")
        case .failed(let why):
            Label(why, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
        case .working, .done:
            if let facts = model.facts, let clock = model.clock {
                result(facts, clock: clock)
            }
        }
    }

    @ViewBuilder
    private func result(_ facts: ShootPlanFacts, clock: ShootClock) -> some View {
        placeRow(facts, clock: clock)
        if let text = workingText { ProgressRow(text: text) }
        if let words = model.words { WordsCard(words: words) }
        Card(title: "Light", systemImage: "sun.horizon") {
            ForEach(ShootPlanText.lightLines(facts, clock: clock), id: \.self) { Text($0) }
        }
        Card(title: "Night sky", systemImage: "moon.stars") {
            ForEach(ShootPlanText.nightLines(facts, clock: clock), id: \.self) { Text($0) }
        }
        WeatherCard(facts: facts, clock: clock)
        lensCard(facts)
        if let stars = facts.starLimits {
            Card(title: "Star limits (\(stars.ruleText))", systemImage: "sparkles") {
                ForEach(Array(stars.limits.enumerated()), id: \.offset) { _, limit in
                    HStack(alignment: .firstTextBaseline) {
                        Text(limit.lensName).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Text(limit.setting).foregroundStyle(.secondary)
                        Text(limit.secondsText).font(.body.monospacedDigit().weight(.medium)).frame(minWidth: 50, alignment: .trailing)
                    }
                }
                Label(stars.astrotracer, systemImage: "info.circle").font(.caption)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var workingText: String? {
        if case .working(let text) = model.stage { return text }
        return nil
    }

    private func placeRow(_ facts: ShootPlanFacts, clock: ShootClock) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(facts.place.name).font(.headline)
                if let others = model.found?.others, !others.isEmpty {
                    Menu("Not This Place?") {
                        ForEach(others) { other in Button(other.name) { model.choose(other) } }
                    }
                    .controlSize(.small)
                    .fixedSize()
                    .disabled(model.isBusy)
                }
            }
            Text("\(clock.dayText(facts.day)) · \(facts.plan.title) · \(facts.place.coordinateText) · times in \(facts.place.timeZone.localizedName(for: .generic, locale: .current) ?? facts.place.timeZoneID)")
                .font(.caption).foregroundStyle(.secondary)
            if facts.place.timeZoneGuessed {
                Label("The time zone was guessed from the longitude, so times may be off by an hour. Plan again online to get the place's own time zone.",
                      systemImage: "exclamationmark.triangle")
                    .font(.caption).foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder
    private func lensCard(_ facts: ShootPlanFacts) -> some View {
        Card(title: "Lens", systemImage: "camera.aperture") {
            if lenses.bag.isEmpty {
                Text("Shoot Plan picks from the lenses you own, and none are marked yet.")
                Button("Open Settings > Lenses") { openLensSettings() }
            } else if let lens = facts.lens {
                Text(lens.pick.option.name).font(.headline)
                Text(lens.pick.reason).fixedSize(horizontal: false, vertical: true)
                if let aperture = lens.pick.apertureText {
                    Label("Start at \(aperture)", systemImage: "camera.aperture").font(.callout.weight(.medium))
                }
                ForEach(lens.pick.notes(scene: lens.plan.scene), id: \.self) { note in
                    Label(note, systemImage: "info.circle").font(.caption)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let runner = lens.runnerUp {
                    Text("Runner-up: \(runner.option.name)").font(.callout).foregroundStyle(.secondary)
                }
                switch lens.source {
                case .ai(let name):
                    Text("Picked by \(name) from your lenses only.").font(.caption).foregroundStyle(.secondary)
                case .rules(let why):
                    Text(why).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            } else if model.isBusy {
                Text("Picking…").foregroundStyle(.secondary)
            } else {
                Text("None of your lenses has its focal length and widest aperture filled in. Add them under Settings > Lenses.")
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// A titled box for one part of the plan.
private struct Card<Content: View>: View {
    let title: String
    let systemImage: String
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(title, systemImage: systemImage).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            content
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.secondary.opacity(0.06)))
    }
}

/// The plan in words, where it came from and what was left out.
private struct WordsCard: View {
    let words: ShootPlanWords

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("The plan", systemImage: "text.alignleft").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            Text(words.sentences.joined(separator: " ")).fixedSize(horizontal: false, vertical: true)
            switch words.source {
            case .ai(let model):
                Text("Written by \(model) from the numbers on this page.").font(.caption).foregroundStyle(.secondary)
            case .template(let why):
                Label(why, systemImage: "info.circle").font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let leftOut = words.leftOut {
                Text("Left out: \(leftOut).").font(.caption2).foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.accentColor.opacity(0.10)))
    }
}

/// The hourly forecast with a mark per hour, and Open-Meteo's credit.
private struct WeatherCard: View {
    let facts: ShootPlanFacts
    let clock: ShootClock

    var body: some View {
        Card(title: "Weather", systemImage: "cloud.sun") {
            switch facts.weather {
            case .off:
                Text("Get weather is off, so no forecast was fetched.").foregroundStyle(.secondary)
            case .unavailable(let why):
                Label(why, systemImage: "wifi.exclamationmark").foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            case .hours:
                if facts.weatherHours.isEmpty {
                    Text("The forecast has no hours for these times.").foregroundStyle(.secondary)
                } else {
                    if let summary = ShootPlanText.weatherSummary(facts) { Text(summary) }
                    Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 2) {
                        GridRow {
                            Text("Hour"); Text("Cloud"); Text("Low/mid/high"); Text("Rain"); Text("Wind"); Text("Temp"); Text("")
                        }
                        .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        ForEach(facts.weatherHours, id: \.time) { h in
                            GridRow {
                                Text(clock.hour(h.time))
                                Text("\(h.cloud)%")
                                Text("\(h.cloudLow)/\(h.cloudMid)/\(h.cloudHigh)").foregroundStyle(.secondary)
                                Text(h.rain.map { "\($0)%" } ?? "–")
                                Text(facts.units.wind(h.wind))
                                Text(facts.units.temperature(h.temperature))
                                MarkText(mark: WeatherRating.mark(h, scene: facts.plan.scene))
                            }
                            .font(.callout.monospacedDigit())
                        }
                    }
                }
                Link(WeatherClient.creditText, destination: WeatherClient.creditURL).font(.caption)
            }
        }
    }
}

private struct MarkText: View {
    let mark: WeatherMark

    var body: some View {
        Text(mark.rawValue.capitalized)
            .foregroundStyle(mark == .good ? Color.green : (mark == .fair ? Color.orange : Color.red))
    }
}
