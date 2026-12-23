import AIClient
import ManualIndex
import SwiftUI
import ToolKit

struct MainView: View {
    @ObservedObject var app: AppModel
    @ObservedObject var link: CameraLink
    @ObservedObject var status: AIStatusMonitor
    @ObservedObject var manuals: ManualLibraryModel

    var body: some View {
        NavigationSplitView {
            List(selection: Binding<AppModel.Section?>(
                get: { app.section == .settings ? nil : app.section },
                set: { if let s = $0 { app.section = s } })) {
                ForEach(AppModel.Section.features) { section in
                    SidebarRow(section: section).tag(section)
                }
            }
            .navigationSplitViewColumnWidth(min: 190, ideal: 210)
            // Settings sits apart at the bottom, above the camera line.
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: 0) {
                    settingsRow
                    Divider()
                    cameraStatus
                }
            }
        } detail: {
            detail
        }
        .toolbar {
            ToolbarItem(placement: .principal) {
                pagePicker
            }
            ToolbarItem(placement: .automatic) {
                AIStatusDot(status: status) { app.openSettings(.aiServer) }
            }
        }
        .alert("Camera", isPresented: Binding(get: { link.problem != nil }, set: { if !$0 { link.dismissProblem() } })) {
            Button("OK") { link.dismissProblem() }
        } message: {
            Text(link.problem ?? "")
        }
        .alert(offerTitle, isPresented: Binding(get: { manuals.offer != nil }, set: { if !$0 { manuals.offer = nil } }),
               presenting: manuals.offer) { offer in
            Button("Download") { manuals.download(offer.entry) }
            Button("Not Now", role: .cancel) { manuals.declineOffer(offer) }
        } message: { offer in
            Text(offerText(offer))
        }
        .alert("The manual didn't download", isPresented: Binding(get: { manuals.failure != nil }, set: { if !$0 { manuals.failure = nil } }),
               presenting: manuals.failure) { failure in
            if failure.problem.linkMayHaveMoved {
                Button("Open Ricoh's Page") { manuals.openRicohPage() }
            }
            Button("OK", role: .cancel) {}
        } message: { failure in
            Text(failureText(failure))
        }
        .onChange(of: app.settings.revision) {
            Task { await status.checkNow() }
        }
    }

    private var offerTitle: String {
        "Download the \(manuals.offer?.body ?? "camera") manual?"
    }

    private func offerText(_ offer: ManualLibraryModel.Offer) -> String {
        let size = offer.entry.approxMB.map { " It's about \(Int($0.rounded())) MB." } ?? ""
        return "The Manual Helper answers from the manuals in your Manuals folder, and the \(offer.body) manual isn't there yet. It comes from Ricoh's site.\(size)"
    }

    private func failureText(_ failure: ManualLibraryModel.DownloadFailure) -> String {
        var text = "\(failure.entry.title.isEmpty ? failure.entry.body : failure.entry.title): \(failure.problem.description)"
        if failure.problem.linkMayHaveMoved {
            text += " Ricoh may have moved the file. Their manual page lists every manual, and you can fix the link under Settings > Manuals > Edit List."
        }
        return text
    }

    /// The page on the right: the section, and the page picked in the
    /// toolbar for sections that have more than one.
    @ViewBuilder
    private var detail: some View {
        switch app.section {
        case .aiCoach:
            switch app.coachPage {
            case .liveView:
                CoachView(model: app.coach, link: app.link, app: app)
            case .photoReview:
                PhotoReviewView(model: app.photoReview, link: app.link)
            case .settingsCheck:
                SettingsCheckView(model: app.settingsCheck, link: app.link)
            case .lensPick:
                LensPickView(model: app.lensPick, lenses: app.lenses, link: app.link,
                             openLensSettings: { app.openSettings(.lenses) })
            case .shootPlan:
                ShootPlanView(model: app.shootPlan, lenses: app.lenses,
                              openLensSettings: { app.openSettings(.lenses) })
            }
        case .cameraReport:
            switch app.reportPage {
            case .hotPixels:
                HotPixelReportView(model: app.hotPixels, link: link, settings: app.settings)
            case .fineTune:
                RunReportView(model: app.fineTune, settings: app.settings).id(AppModel.ReportPage.fineTune)
            case .lensTest:
                RunReportView(model: app.lensTest, settings: app.settings).id(AppModel.ReportPage.lensTest)
            case .starFocus:
                RunReportView(model: app.starFocus, settings: app.settings).id(AppModel.ReportPage.starFocus)
            case .health:
                RunReportView(model: app.health, settings: app.settings).id(AppModel.ReportPage.health)
            }
        case .manualHelper:
            ManualHelperView(model: app.manualHelper, library: manuals, link: app.link,
                             openManualsSettings: { app.openSettings(.manuals) })
        case .settings:
            switch app.settingsPage {
            case .aiServer:
                AISettingsView(store: app.settings, status: status)
            case .manuals:
                ManualLibraryView(library: manuals)
            case .thresholds:
                ThresholdsView(store: app.settings)
            case .lenses:
                LensesSettingsView(model: app.lenses, link: app.link)
            }
        }
    }

    /// The toolbar picker for the pages of the section on screen. The
    /// Manual Helper is one page, so it has none.
    @ViewBuilder
    private var pagePicker: some View {
        switch app.section {
        case .aiCoach:
            Picker("AI Coach", selection: $app.coachPage) {
                ForEach(AppModel.CoachPage.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
        case .cameraReport:
            Picker("Report", selection: $app.reportPage) {
                ForEach(AppModel.ReportPage.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .help("Pick a report. Each shows its verdict from the numbers, with an AI summary under it.")
        case .manualHelper:
            EmptyView()
        case .settings:
            Picker("Settings", selection: $app.settingsPage) {
                ForEach(AppModel.SettingsPage.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
        }
    }

    /// Settings as a row of its own under the list, marked like a selected
    /// row when it's on screen.
    private var settingsRow: some View {
        Button {
            app.section = .settings
        } label: {
            SidebarRow(section: .settings)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .background(RoundedRectangle(cornerRadius: 6)
                    .fill(app.section == .settings ? Color.accentColor.opacity(0.18) : .clear))
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
    }

    private var cameraStatus: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(link.isTethered ? Color.green : (link.hasCamera ? Color.yellow : Color.secondary))
                .frame(width: 8, height: 8)
            Text(link.camera.map { "\($0.displayName): \(link.statusText)" } ?? link.statusText)
                .font(.caption)
                .lineLimit(2)
                .foregroundStyle(.secondary)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A sidebar row: the section's icon, its name, and a short line on what it's for.
struct SidebarRow: View {
    let section: AppModel.Section

    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 1) {
                Text(section.title)
                Text(section.caption)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        } icon: {
            Image(systemName: section.icon)
        }
        .padding(.vertical, 2)
    }
}

/// The toolbar dot: green online, yellow slow, red offline, grey not set up.
struct AIStatusDot: View {
    @ObservedObject var status: AIStatusMonitor
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            HStack(spacing: 6) {
                Circle().fill(color).frame(width: 9, height: 9)
                Text("AI").font(.caption.weight(.medium))
            }
        }
        .help(status.state.help)
    }

    private var color: Color {
        switch status.state {
        case .notSetUp: return .secondary
        case .checking: return .secondary.opacity(0.5)
        case .online: return .green
        case .slow: return .yellow
        case .offline: return .red
        }
    }
}
