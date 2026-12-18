import Coach
import SwiftUI
import ToolKit

/// Photo Review: pick a photo from a folder on this Mac and get a summary
/// and up to five tips for the next shot, from the photo, the settings in
/// its file and readings worked out on the Mac. Settings in a tip are advice;
/// with the photo's camera connected, a tip gets an Apply button that sets
/// the camera for the next shot, and only when you press it.
struct PhotoReviewView: View {
    @ObservedObject var model: PhotoReviewModel
    @ObservedObject var link: CameraLink

    var body: some View {
        HStack(spacing: 0) {
            photoList
                .frame(width: 230)
            Divider()
            VStack(alignment: .leading, spacing: 0) {
                header
                    .padding([.horizontal, .top], 18)
                    .padding(.bottom, 10)
                Divider()
                ScrollView {
                    content
                        .padding(18)
                        .frame(maxWidth: 820, alignment: .topLeading)
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                }
            }
            .frame(minWidth: 420)
        }
        .onAppear { model.refresh() }
    }

    // MARK: Header

    static let about = "Pick any photo on your Mac for a review and up to five tips for your next shot, from the photo, the settings in its file and readings worked out on your Mac. RAW files are read from the preview the camera puts inside them. With the photo's camera connected, a tip's setting gets an Apply button; the camera changes only when you press it."

    /// One-line rows only: the description is the title's tooltip, as on
    /// the Live View tab, where a wrapping paragraph in the header once
    /// blanked the window.
    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Photo Review").font(.title2.weight(.semibold))
                    .help(Self.about)
                Spacer()
                Button(model.review == nil ? "Review" : "Review Again") { model.reviewNow() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(model.cannotReview != nil || model.isAsking)
                    .help(model.cannotReview ?? "Ask the AI to review this photo.")
            }
            // Two rows of the same choice: the live view coach's five, then
            // six more kinds of photography.
            VStack(alignment: .leading, spacing: 6) {
                Picker("Shooting", selection: $model.mode) {
                    ForEach(ShootingMode.firstRow) { mode in
                        Text(mode.name).tag(mode)
                    }
                }
                Picker("More", selection: $model.mode) {
                    ForEach(ShootingMode.secondRow) { mode in
                        Text(mode.name).tag(mode)
                    }
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(maxWidth: 520)
            .help("What the photo is of. It changes what the readings watch and what the AI looks for.")
            GuideRow(mode: model.mode)
            HStack(spacing: 8) {
                Image(systemName: "folder").foregroundStyle(.secondary)
                Text(FolderText.short(model.folder))
                    .font(.caption).foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.middle)
                if model.followsCaptureFolder {
                    Text("(where Take Picture saves)").font(.caption).foregroundStyle(.tertiary)
                }
                Spacer(minLength: 8)
                Menu("Folder") {
                    Button("Choose Folder…") { model.chooseFolder() }
                    Button("Use the Capture Folder") { model.useCaptureFolder() }
                        .disabled(model.followsCaptureFolder)
                    Divider()
                    Button("Show in Finder") { model.revealFolder() }
                    Button("Refresh") { model.refresh() }
                }
                .menuStyle(.button)
                .buttonStyle(.borderless)
                .fixedSize()
                .help("Review photos from any folder. The capture folder is where Take Picture on the Live View tab saves.")
            }
        }
    }

    // MARK: Photo list

    private var photoList: some View {
        VStack(spacing: 0) {
            if model.photos.isEmpty {
                VStack(spacing: 8) {
                    Spacer()
                    Image(systemName: "photo.on.rectangle").font(.title).foregroundStyle(.secondary)
                    Text("No photos in this folder yet.").font(.callout).foregroundStyle(.secondary)
                    Button("Choose Folder…") { model.chooseFolder() }
                    Spacer()
                }
                .frame(maxWidth: .infinity)
                .padding()
            } else {
                List(selection: $model.selection) {
                    ForEach(model.photos) { photo in
                        PhotoRow(photo: photo).tag(photo.url)
                    }
                }
                .listStyle(.sidebar)
            }
            Divider()
            Text(model.photos.count == 1 ? "1 photo" : "\(model.photos.count) photos")
                .font(.caption).foregroundStyle(.secondary)
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: Content

    @ViewBuilder
    private var content: some View {
        if model.selection == nil {
            Text("Pick a photo on the left. Photos from Take Picture show at the top of the capture folder.")
                .foregroundStyle(.secondary)
        } else {
            VStack(alignment: .leading, spacing: 14) {
                picture
                PreFilterBadges(badges: model.badges)
                if let note = model.previewNote {
                    Text(note).font(.caption).foregroundStyle(.secondary)
                }
                if model.rawFrames >= 2 {
                    Label("Pixel Shift file: \(model.rawFrames) frames. The picture is the camera's preview, and the review allows for the tripod and still subject Pixel Shift needs.",
                          systemImage: "square.grid.2x2")
                        .font(.callout)
                        .fixedSize(horizontal: false, vertical: true)
                }
                reviewArea
                Divider()
                details
            }
            .textSelection(.enabled)
        }
    }

    @ViewBuilder
    private var picture: some View {
        ZStack {
            Rectangle().fill(Color.black)
            if let image = model.preview {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .interpolation(.medium)
                    .aspectRatio(contentMode: .fit)
            } else if model.loading {
                ProgressView().controlSize(.small)
            } else if let problem = model.loadProblem {
                Label(problem, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.white.opacity(0.8))
                    .padding()
            }
            if !model.warnings.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(model.warnings) { warning in
                        Text(PreFilter.screenText(warning, source: model.clippingSource))
                            .font(.callout.weight(.medium))
                            .padding(.horizontal, 8).padding(.vertical, 4)
                            .background(.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 6))
                            .foregroundStyle(.yellow)
                    }
                }
                .padding(10)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
        .aspectRatio(aspect, contentMode: .fit)
        .frame(maxHeight: 480)
        .contextMenu {
            Button("Show in Finder") { model.revealPhoto() }
        }
    }

    private var aspect: CGFloat {
        guard let image = model.preview, image.height > 0 else { return 3.0 / 2.0 }
        return CGFloat(image.width) / CGFloat(image.height)
    }

    // MARK: Review

    @ViewBuilder
    private var reviewArea: some View {
        VStack(alignment: .leading, spacing: 10) {
            switch model.state {
            case .idle:
                Text("Press Review for a review and tips for your next shot.")
                    .foregroundStyle(.secondary)
            case .asking(let name, let attempt):
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(attempt == 1 ? "Asking \(name) to review this photo…"
                                      : "Asking \(name) again: the AI server had a problem (try \(attempt) of \(PhotoReviewModel.maxAttempts))…")
                        .foregroundStyle(.secondary)
                }
            case .failed(let why):
                Label(why, systemImage: "exclamationmark.triangle").foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            case .shown:
                if let review = model.review { reviewCard(review) }
            }
            if let note = model.cameraNote {
                Text(note).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private func reviewCard(_ review: PhotoReview) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if !review.summary.isEmpty {
                Text(review.summary).font(.title3.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
            }
            if review.suggestions.isEmpty {
                Text("No changes suggested for the next shot.").foregroundStyle(.secondary)
            }
            ForEach(Array(review.suggestions.enumerated()), id: \.element.id) { index, s in
                suggestionRow(s, number: index + 1)
            }
            if !review.suggestions.filter({ $0.setting != nil }).isEmpty, let reason = model.adviceOnlyReason {
                Text(reason).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 10) {
                Text("Useful?").font(.caption).foregroundStyle(.secondary)
                thumb(useful: true)
                thumb(useful: false)
                Spacer()
                Text(footer(review)).font(.caption).foregroundStyle(.tertiary)
            }
        }
    }

    private func suggestionRow(_ s: PhotoSuggestion, number: Int) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text("\(number)").font(.headline).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 4) {
                Text(s.tip).font(.headline).fixedSize(horizontal: false, vertical: true)
                Text(s.reason).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if let advice = s.adviceText {
                    HStack(spacing: 10) {
                        Label("Next time: \(advice)", systemImage: "slider.horizontal.3").font(.callout)
                        if s.change != nil, model.cameraMatches {
                            if model.applied(s) {
                                Label("Applied", systemImage: "checkmark").font(.callout).foregroundStyle(.secondary)
                            } else {
                                Button("Apply") { model.apply(s) }
                                    .disabled(!model.canApply(s))
                                    .help(model.canApply(s) ? "Sets \(s.change?.key.name ?? "this setting") on the connected camera for the next shot. Nothing else changes."
                                          : "The camera already has this value, or its mode doesn't let this setting change from the Mac.")
                            }
                        }
                    }
                }
                if let note = s.note {
                    Text(note).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func footer(_ review: PhotoReview) -> String {
        let time = review.at.formatted(date: .abbreviated, time: .shortened)
        return String(format: "%@, %.1f s, %@%@%@", review.model, review.seconds, time, review.sawPicture ? "" : ", without the picture",
                      review.guide.map { ", \($0)" } ?? "")
    }

    private func thumb(useful: Bool) -> some View {
        let rated = model.record?.useful == useful
        let name = useful ? "hand.thumbsup" : "hand.thumbsdown"
        return Button {
            model.rate(useful: useful)
        } label: {
            Image(systemName: rated ? name + ".fill" : name)
        }
        .buttonStyle(.borderless)
        .help(useful ? "This review was useful" : "This review wasn't useful")
    }

    // MARK: Settings and readings

    private var details: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 280), spacing: 24, alignment: .topLeading)],
                  alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Settings from the file").font(.headline)
                if let exif = model.exif {
                    if let body = exif.body { Text("Camera: \(body)").font(.callout) }
                    if let taken = exif.takenText { Text("Taken: \(taken)").font(.callout) }
                    ForEach(exif.lines, id: \.self) { line in
                        Text(line).font(.callout).fixedSize(horizontal: false, vertical: true)
                    }
                    if !exif.hasSettings {
                        Text("This file records no shooting settings, so tips can't say what to change from them.")
                            .font(.caption).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("Readings").font(.headline)
                if let r = model.readings {
                    ForEach(CoachText.lines(r, mode: model.mode, picture: PhotoReviewPrompt.readingsPicture), id: \.self) { line in
                        Text(line).font(.callout).fixedSize(horizontal: false, vertical: true)
                    }
                    Text("Worked out on your Mac from \(PhotoReviewPrompt.readingsPicture), the same way as in live view.")
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(model.clippingSource.note)
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else if model.preview != nil {
                    Text("Working out the readings…").font(.callout).foregroundStyle(.secondary)
                }
                Text("Your notes on the Live View tab are sent with each review too.")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Show Saved Reviews in Finder") { model.revealReviews() }
                    .help("Each photo's review, ratings and what you applied are saved on this Mac.")
            }
        }
    }
}

/// One photo in the list: a small picture, its name and when it was taken.
struct PhotoRow: View {
    let photo: PhotoFile
    @State private var image: CGImage?

    var body: some View {
        HStack(spacing: 8) {
            ZStack {
                RoundedRectangle(cornerRadius: 3).fill(Color.secondary.opacity(0.15))
                if let image {
                    Image(decorative: image, scale: 1)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                }
            }
            .frame(width: 54, height: 40)
            VStack(alignment: .leading, spacing: 1) {
                Text(photo.name).lineLimit(1).truncationMode(.middle)
                Text(photo.modified, format: .dateTime.day().month(.abbreviated).hour().minute())
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 1)
        .task(id: photo.url) {
            let url = photo.url
            image = await Task.detached(priority: .utility) {
                PhotoLoader.listThumbnail(url, size: 108).map { ImageBox($0) }
            }.value?.image
        }
    }
}
