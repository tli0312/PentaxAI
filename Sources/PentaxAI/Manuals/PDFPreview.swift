import AppKit
import PDFKit
import SwiftUI

/// A PDF open at one page. It moves to the page only when a new page is
/// asked for, so you can scroll freely in between.
struct PDFPreview: NSViewRepresentable {
    let url: URL
    let page: Int

    final class Coordinator {
        var url: URL?
        var page: Int?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.displayMode = .singlePageContinuous
        view.displaysPageBreaks = true
        return view
    }

    func updateNSView(_ view: PDFView, context: Context) {
        let coordinator = context.coordinator
        if coordinator.url != url {
            view.document = PDFDocument(url: url)
            coordinator.url = url
            coordinator.page = nil
        }
        if coordinator.page != page, let document = view.document, let target = document.page(at: max(0, page - 1)) {
            view.go(to: target)
            coordinator.page = page
        }
    }
}

/// The side panel with the page preview.
struct PDFPreviewPane: View {
    let preview: ManualHelperModel.Preview
    let close: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(preview.title).font(.headline)
                Spacer()
                Button("Open in Preview") {
                    NSWorkspace.shared.open(preview.url)
                }
                .buttonStyle(.borderless)
                .help("Opens the whole manual in the Preview app. Go to page \(preview.page) there.")
                Button {
                    close()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                }
                .buttonStyle(.borderless)
                .help("Close the page")
            }
            .padding(8)
            Divider()
            if FileManager.default.fileExists(atPath: preview.url.path) {
                PDFPreview(url: preview.url, page: preview.page)
            } else {
                Label("The manual isn't in the Manuals folder any more.", systemImage: "questionmark.folder")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }
}
