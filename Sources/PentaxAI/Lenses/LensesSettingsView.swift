import Coach
import ManualIndex
import SwiftUI
import ToolKit

/// Settings > Lenses: the lens on the camera, your bag, your adapters and
/// teleconverters, and the lens list with an "In my bag" toggle per lens.
struct LensesSettingsView: View {
    @ObservedObject var model: LensLibraryModel
    @ObservedObject var link: CameraLink
    @State private var editing: BagLens?
    @State private var addingOwn = false
    @State private var showFinder = false

    var body: some View {
        // The lens list has a scroll of its own, apart from the bag: a switch
        // adds a row to the bag, and in one long page that change in height
        // could send the list back to the top.
        HSplitView {
            listPane
                .frame(minWidth: 380, idealWidth: 460)
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if let note = model.note {
                        Label(note, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.orange)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    cameraSection
                    bagSection
                    addOnsSection
                }
                .padding(20)
                .frame(maxWidth: 560, alignment: .topLeading)
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            .frame(minWidth: 320, idealWidth: 420)
        }
        .sheet(item: $editing) { lens in
            LensEditor(lens: lens, isNew: false,
                       save: { model.update($0) },
                       reset: (lens.isOwn || !lens.edited) ? nil : { model.resetToList(lens.id) },
                       remove: lens.isOwn ? { model.remove(lens.id) } : nil)
        }
        .sheet(isPresented: $addingOwn) {
            LensEditor(lens: BagLens(id: "", catalogID: nil, name: "", details: LensDetails(format: .fullFrame, kind: .kOrM)),
                       isNew: true, save: { model.addOwn(name: $0.name, details: $0.details) })
        }
        // Read again whenever a camera connects, or another one does.
        .task(id: "\(link.isTethered) \(link.camera?.deviceModel ?? "")") {
            if link.isTethered { await model.readMounted() }
        }
    }

    // MARK: On the camera

    private var cameraSection: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 8) {
                if !link.isTethered {
                    Text("Connect the camera over USB in Pentax control mode to see which lens is on it.")
                        .foregroundStyle(.secondary)
                } else {
                    HStack(alignment: .firstTextBaseline) {
                        Image(systemName: "camera")
                        Text(model.mounted?.lens.text ?? (model.readingMounted ? "Reading the camera…" : "Not read yet"))
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer()
                        Button("Read Again") { Task { await model.readMounted() } }
                            .disabled(model.readingMounted)
                    }
                    MountedActions(model: model)
                    if let source = model.mounted?.source, !source.isEmpty {
                        Text(source).font(.caption).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if model.finderNeeded || model.finder != nil {
                        Divider()
                        Text("This body names its lens only in its photos until the app learns where it reports the lens over USB. Take a photo with each of two different lenses and the app learns it by itself.")
                            .font(.caption).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        // The finder does the same by hand. Most people won't
                        // need it, so it stays folded away.
                        DisclosureGroup("Learn it without taking photos", isExpanded: $showFinder) {
                            LensFinderView(model: model)
                                .padding(.top, 4)
                        }
                        .font(.caption)
                        .onAppear { if model.finder != nil { showFinder = true } }
                    } else if let saved = model.savedOffsetsForConnectedBody {
                        HStack {
                            Text("This body's lens is read over USB at status block offsets \(saved.text), learned on this Mac.")
                                .font(.caption).foregroundStyle(.secondary)
                            Spacer()
                            Button("Forget") { Task { await model.forgetSavedOffsets() } }
                                .controlSize(.small)
                        }
                    }
                }
            }
            .padding(4)
        } label: {
            Text("On the camera").font(.headline)
        }
    }

    // MARK: In my bag

    private var bagSection: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 8) {
                if model.bag.owned.isEmpty {
                    Text("Nothing yet. Turn on In my bag for your lenses in the list below, or add a lens the list lacks by hand.")
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                ForEach(model.bag.owned) { lens in
                    HStack(alignment: .firstTextBaseline) {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(lens.name)
                                if lens.isOwn { Badge(text: "Added by hand") } else if lens.edited { Badge(text: "Edited") }
                            }
                            Text(lens.details.summary).font(.caption).foregroundStyle(.secondary)
                            if !lens.details.isComplete {
                                Text("Add its focal length and widest aperture so Lens Pick can use it.")
                                    .font(.caption).foregroundStyle(.orange)
                            }
                        }
                        Spacer()
                        Button("Edit…") { editing = lens }
                    }
                    if lens.id != model.bag.owned.last?.id { Divider() }
                }
                HStack {
                    Button("Add a Lens by Hand…") { addingOwn = true }
                        .help("For lenses the list lacks: Takumar, K and M primes, adapted or unusual lenses.")
                    Spacer()
                }
                .padding(.top, 4)
            }
            .padding(4)
        } label: {
            Text("In my bag (\(model.bag.owned.count))").font(.headline)
        }
    }

    // MARK: Adapters and teleconverters

    private var addOnsSection: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                Toggle(isOn: Binding(get: { model.bag.m42Adapter }, set: { model.setM42Adapter($0) })) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("M42 adapter")
                        Text("M42 lenses you add by hand are offered only while this is on. They focus by hand and meter with the lens stopped down.")
                            .font(.caption).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                ForEach(model.bag.teleconverters) { tc in
                    Divider()
                    TeleconverterRow(tc: tc, model: model)
                }
                HStack {
                    Button("Add a Teleconverter") { model.addTeleconverter() }
                    Spacer()
                }
            }
            .padding(4)
        } label: {
            Text("Adapters and teleconverters").font(.headline)
        }
    }

    // MARK: The list

    private var listPane: some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Lenses").font(.title2.weight(.semibold))
                Text("Mark the lenses you own. Lens Pick in AI Coach picks from these, and only these, for each shot.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            TextField("Search, such as \"DA 35\" or \"Limited\"", text: $model.search)
                .textFieldStyle(.roundedBorder)
            HStack {
                Picker("Maker", selection: $model.maker) {
                    ForEach(LensLibraryModel.MakerFilter.allCases) { Text($0.title).tag($0) }
                }
                .labelsHidden()
                .frame(width: 120)
                Picker("Format", selection: $model.format) {
                    ForEach(LensLibraryModel.FormatFilter.allCases) { Text($0.title).tag($0) }
                }
                .labelsHidden()
                .frame(width: 120)
                Toggle("In my bag only", isOn: $model.onlyInBag)
                Spacer()
            }
            let rows = model.visible
            List(rows) { lens in
                ListRow(lens: lens, model: model, edit: { editing = $0 })
            }
            .listStyle(.inset(alternatesRowBackgrounds: true))
            .overlay {
                if rows.isEmpty {
                    Text("No lens in the list matches. A lens the list lacks can be added by hand.")
                        .foregroundStyle(.secondary)
                        .padding()
                }
            }
            Text("\(LensCatalog.lenses.count) lenses from ExifTool's Pentax lens list. Codes it names only by maker (\"Sigma Lens\"), and 645, Q and GR lenses, aren't listed. A lens marked \"Shares a code\" reports the same code as another lens, so the camera can't tell the two apart.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
    }
}

/// One row of the list: the lens, its details and its "In my bag" toggle.
private struct ListRow: View {
    let lens: CatalogLens
    @ObservedObject var model: LensLibraryModel
    let edit: (BagLens) -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(lens.name)
                    if model.mountedCatalogID == lens.id { Badge(text: "On the camera", color: .green) }
                    if lens.sharedCode { Badge(text: "Shares a code") }
                }
                Text(model.details(of: lens).summary).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if let owned = model.bag.lens(id: lens.id), owned.inBag {
                Button("Edit…") { edit(owned) }.controlSize(.small)
            }
            Toggle("In my bag", isOn: Binding(get: { model.isInBag(lens) }, set: { model.setInBag(lens, $0) }))
                .toggleStyle(.switch)
                .controlSize(.small)
        }
    }
}

/// What can be done about the lens on the camera: add it, or say which
/// manual lens it is.
private struct MountedActions: View {
    @ObservedObject var model: LensLibraryModel

    var body: some View {
        switch model.mounted?.lens {
        case .some(.notInBag(let listed)):
            Button("Add \(listed.name) to My Bag") { model.setInBag(listed, true) }
        case .some(.askWhich(_, let lenses)):
            Menu("Which lens is on the camera?") {
                ForEach(lenses) { lens in
                    Button(lens.name) { model.chooseManual(lens) }
                }
            }
            .fixedSize()
        default:
            EmptyView()
        }
    }
}

/// Finding where a body other than the K-1 keeps its lens code: read with
/// one lens, swap to another, read again, and pick the place whose lens
/// names match the two lenses.
private struct LensFinderView: View {
    @ObservedObject var model: LensLibraryModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let finder = model.finder {
                if finder.second == nil {
                    Text("Now put another autofocus lens from the list on the camera, then read again.")
                        .fixedSize(horizontal: false, vertical: true)
                    HStack {
                        Button("Read with the Other Lens") { Task { await model.finderReadSecond() } }
                        Button("Cancel") { model.cancelFinder() }
                    }
                } else {
                    if !finder.candidates.isEmpty {
                        Text("Pick the place whose names match your two lenses, first and second:")
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    ForEach(finder.candidates, id: \.self) { place in
                        let names = model.finderNames(place)
                        HStack(alignment: .firstTextBaseline) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(names.first) → \(names.second)")
                                Text("Offsets \(place.text)").font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("Use") { Task { await model.useFinderOffsets(place) } }
                        }
                    }
                    Button("Start Again") { model.cancelFinder() }
                }
            } else {
                Text("Read once with one autofocus lens on, then swap to another autofocus lens and read again. The app then knows where this body reports its lens, without photos. Nothing on the camera changes.")
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Read with This Lens") { Task { await model.finderReadFirst() } }
            }
            if let note = model.finderNote {
                Text(note).font(.caption).foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// A teleconverter: its factor and the lenses it fits.
private struct TeleconverterRow: View {
    let tc: Teleconverter
    @ObservedObject var model: LensLibraryModel

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(tc.name)
                Picker("Factor", selection: Binding(get: { tc.factor }, set: { model.setFactor(tc.id, $0) })) {
                    Text("1.4x").tag(1.4)
                    Text("1.7x").tag(1.7)
                    Text("2x").tag(2.0)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 160)
                Spacer()
                Button("Remove") { model.removeTeleconverter(tc.id) }
                    .controlSize(.small)
            }
            Text("It multiplies focal length and the f-number by \(LensDetails.trim(tc.factor)), so a 300mm F4 works as \(Int((300 * tc.factor).rounded()))mm F\(LensOptions.stop(LensOptions.nearestStop(4 * tc.factor))). Tick the lenses it fits:")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if model.teleconverterLenses.isEmpty {
                Text("Mark your lenses first.").font(.caption).foregroundStyle(.secondary)
            }
            ForEach(model.teleconverterLenses) { lens in
                Toggle(lens.name, isOn: Binding(get: { tc.fitsLens(lens.id) }, set: { model.setFits(tc.id, lens: lens.id, $0) }))
                    .toggleStyle(.checkbox)
            }
        }
    }
}

/// A small capsule label.
struct Badge: View {
    let text: String
    var color: Color = .secondary

    var body: some View {
        Text(text)
            .font(.caption2.weight(.medium))
            .padding(.horizontal, 6)
            .padding(.vertical, 1)
            .foregroundStyle(color)
            .background(Capsule().strokeBorder(color.opacity(0.6)))
    }
}

/// Adds a lens by hand, or corrects a lens's details.
struct LensEditor: View {
    @Environment(\.dismiss) private var dismiss
    let original: BagLens
    let isNew: Bool
    let save: (BagLens) -> Void
    var reset: (() -> Void)?
    var remove: (() -> Void)?

    @State private var name: String
    @State private var kind: LensKind
    @State private var focalMin: String
    @State private var focalMax: String
    @State private var apertureWide: String
    @State private var apertureLong: String
    @State private var apertureNarrowest: String
    @State private var format: LensFormat
    @State private var macro: Bool
    @State private var sealed: Bool
    @State private var fisheye: Bool

    init(lens: BagLens, isNew: Bool, save: @escaping (BagLens) -> Void, reset: (() -> Void)? = nil, remove: (() -> Void)? = nil) {
        original = lens
        self.isNew = isNew
        self.save = save
        self.reset = reset
        self.remove = remove
        let d = lens.details
        func text(_ v: Double?) -> String { v.map(LensDetails.trim) ?? "" }
        _name = State(initialValue: lens.name)
        _kind = State(initialValue: d.kind)
        _focalMin = State(initialValue: text(d.focalMin))
        _focalMax = State(initialValue: d.isPrime ? "" : text(d.focalMax))
        _apertureWide = State(initialValue: text(d.apertureWide))
        _apertureLong = State(initialValue: d.apertureWideLong == d.apertureWide ? "" : text(d.apertureWideLong))
        _apertureNarrowest = State(initialValue: text(d.apertureNarrowest))
        _format = State(initialValue: d.format)
        _macro = State(initialValue: d.macro)
        _sealed = State(initialValue: d.sealed)
        _fisheye = State(initialValue: d.fisheye)
    }

    private var title: String {
        if isNew { return "Add a Lens by Hand" }
        return original.isOwn ? "Edit \(original.name)" : "Correct the Details of \(original.name)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.headline).lineLimit(2)
            Form {
                TextField("Name", text: $name, prompt: Text("Such as \"SMC Takumar 50mm F1.4\""))
                    .disabled(!original.isOwn)
                Picker("Type", selection: $kind) {
                    ForEach(LensKind.allCases) { Text($0.name).tag($0) }
                }
                TextField("Focal length (mm)", text: $focalMin, prompt: Text("Such as 50, or 18 for an 18-55mm zoom"))
                TextField("Longest focal length (mm)", text: $focalMax, prompt: Text("Zooms only, such as 55"))
                TextField("Widest aperture", text: $apertureWide, prompt: Text("Such as 1.4"))
                TextField("Widest at the long end", text: $apertureLong, prompt: Text("Zooms whose aperture changes, such as 5.6"))
                TextField("Narrowest aperture", text: $apertureNarrowest, prompt: Text("Optional, such as 22"))
                Picker("Format", selection: $format) {
                    ForEach(LensFormat.allCases) { Text($0.name).tag($0) }
                }
                Toggle("Macro lens", isOn: $macro)
                Toggle("Weather sealed", isOn: $sealed)
                Toggle("Fisheye", isOn: $fisheye)
            }
            if kind == .m42 {
                Text("Lens Pick offers M42 lenses only while the M42 adapter is on.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let problem {
                Text(problem).font(.caption).foregroundStyle(.orange)
            }
            HStack {
                if let remove {
                    Button("Remove Lens", role: .destructive) { remove(); dismiss() }
                }
                if let reset {
                    Button("Use the List's Details") { reset(); dismiss() }
                }
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(isNew ? "Add" : "Save") {
                    if let lens = edited { save(lens); dismiss() }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(edited == nil)
            }
        }
        .padding(20)
        .frame(width: 540)
    }

    /// "50", "f/1.4", "F2,8" and "55mm" all read as numbers.
    static func number(_ text: String) -> Double? {
        let cleaned = text.lowercased()
            .replacingOccurrences(of: ",", with: ".")
            .replacingOccurrences(of: "mm", with: "")
            .replacingOccurrences(of: "f/", with: "")
            .replacingOccurrences(of: "f", with: "")
            .trimmingCharacters(in: .whitespaces)
        guard let value = Double(cleaned), value > 0 else { return nil }
        return value
    }

    private var problem: String? {
        if name.trimmingCharacters(in: .whitespaces).isEmpty { return "Give the lens a name." }
        guard let fMin = Self.number(focalMin) else { return "Add the focal length." }
        if !focalMax.isEmpty, (Self.number(focalMax) ?? 0) < fMin { return "The longest focal length is shorter than the focal length." }
        guard let wide = Self.number(apertureWide) else { return "Add the widest aperture." }
        if !apertureLong.isEmpty, (Self.number(apertureLong) ?? 0) < wide { return "The aperture at the long end can't be wider than the widest." }
        if !apertureNarrowest.isEmpty, (Self.number(apertureNarrowest) ?? 0) <= wide { return "The narrowest aperture must be a bigger number than the widest." }
        return nil
    }

    private var edited: BagLens? {
        guard problem == nil, let fMin = Self.number(focalMin), let wide = Self.number(apertureWide) else { return nil }
        var lens = original
        lens.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        lens.details = LensDetails(focalMin: fMin, focalMax: Self.number(focalMax) ?? fMin, apertureWide: wide,
                                   apertureWideLong: Self.number(apertureLong) ?? wide,
                                   apertureNarrowest: Self.number(apertureNarrowest), format: format, kind: kind,
                                   macro: macro, sealed: sealed, fisheye: fisheye)
        return lens
    }
}
