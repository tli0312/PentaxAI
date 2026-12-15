import Foundation
#if canImport(PDFKit)
import AppKit
import PDFKit
#endif

/// One page of a manual, as text.
public struct ManualPage: Sendable, Equatable {
    /// The page in the PDF, counted from 1. This is the page the preview opens.
    public var index: Int
    /// The page number printed on the page, when one was found. Manuals
    /// start counting after the cover, so it's usually a little lower.
    public var printed: Int?
    /// The nearest heading: the page's own, or the last one before it.
    public var heading: String
    public var text: String

    public init(index: Int, printed: Int?, heading: String, text: String) {
        self.index = index
        self.printed = printed
        self.heading = heading
        self.text = text
    }

    public var wordCount: Int { text.split(whereSeparator: \.isWhitespace).count }
}

/// Reads a manual's text page by page, finds the printed page numbers and
/// the headings. Only the reading itself needs PDFKit; the rest is plain
/// text work, tested without a PDF.
public enum PageReader {
    #if canImport(PDFKit)
    /// The pages of a PDF, or nil when it doesn't open.
    public static func pages(of url: URL) -> [ManualPage]? {
        guard let document = PDFDocument(url: url) else { return nil }
        var runs: [[FontRun]] = []
        var labels: [String?] = []
        for i in 0..<document.pageCount {
            let page = document.page(at: i)
            runs.append(page.map(fontRuns) ?? [])
            labels.append(page?.label)
        }
        let all = runs.flatMap { $0 }
        let icons = IconFonts.find(in: all)
        let body = IconFonts.bodyFont(in: all)
        return build(raw: runs.map { IconFonts.text(of: $0, icons: icons, body: body) }, labels: labels)
    }

    /// A page's text in runs of one font each.
    static func fontRuns(_ page: PDFPage) -> [FontRun] {
        guard let text = page.attributedString, text.length > 0 else {
            return [FontRun(font: "", text: page.string ?? "")]
        }
        var runs: [FontRun] = []
        text.enumerateAttribute(.font, in: NSRange(location: 0, length: text.length)) { value, range, _ in
            let name = (value as? NSFont)?.fontName ?? ""
            runs.append(FontRun(font: name, text: text.attributedSubstring(from: range).string))
        }
        return runs
    }

    public static func pageCount(_ url: URL) -> Int? {
        guard let document = PDFDocument(url: url), document.pageCount > 0 else { return nil }
        return document.pageCount
    }
    #else
    public static func pages(of url: URL) -> [ManualPage]? { nil }
    public static func pageCount(_ url: URL) -> Int? { nil }
    #endif

    /// Pages from the text of each PDF page (and its page label, if the PDF
    /// has them).
    public static func build(raw: [String], labels: [String?] = []) -> [ManualPage] {
        let lines = raw.map(cleanLines)
        let printed = printedNumbers(lines: lines, labels: labels)
        var pages: [ManualPage] = []
        var lastHeading = ""
        for (i, pageLines) in lines.enumerated() {
            // Drop the line that is only the page number.
            let body = pageLines.filter { !isPageNumberLine($0) }
            if let heading = heading(in: body) { lastHeading = heading }
            pages.append(ManualPage(index: i + 1, printed: printed[i], heading: lastHeading,
                                    text: body.joined(separator: "\n")))
        }
        return pages
    }

    /// Lines with their spaces tidied and empty ones dropped.
    static func cleanLines(_ text: String) -> [String] {
        text.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .replacingOccurrences(of: "\u{00AD}", with: "")
            .replacingOccurrences(of: "\u{FB01}", with: "fi")
            .replacingOccurrences(of: "\u{FB02}", with: "fl")
            .components(separatedBy: "\n")
            .map { $0.split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "\u{00A0}" }).joined(separator: " ") }
            .filter { !$0.isEmpty }
    }

    static func isPageNumberLine(_ line: String) -> Bool {
        line.count <= 4 && !line.isEmpty && line.allSatisfy(\.isNumber)
    }

    /// The printed page numbers. A number alone on one of a page's first or
    /// last two lines is a candidate; the PDF page minus that number is the
    /// page's offset. When enough pages agree on one offset, every page
    /// gets its number from it (so a page whose number wasn't read still
    /// gets one). Otherwise only pages with a number of their own get one.
    static func printedNumbers(lines: [[String]], labels: [String?]) -> [Int?] {
        var candidates: [Int?] = []
        for (i, pageLines) in lines.enumerated() {
            var found: Int?
            if i < labels.count, let label = labels[i], let n = Int(label), n > 0, n != i + 1 {
                found = n
            }
            if found == nil {
                let edges = Array(pageLines.prefix(2)) + Array(pageLines.suffix(2))
                found = edges.first(where: isPageNumberLine).flatMap { Int($0) }.flatMap { $0 > 0 ? $0 : nil }
            }
            candidates.append(found)
        }
        var offsets: [Int: Int] = [:]
        for (i, n) in candidates.enumerated() {
            if let n, n <= i + 1 { offsets[i + 1 - n, default: 0] += 1 }
        }
        let numbered = candidates.compactMap { $0 }.count
        if let best = offsets.max(by: { $0.value < $1.value || ($0.value == $1.value && $0.key > $1.key) }),
           best.value >= 3, Double(best.value) >= 0.3 * Double(numbered) {
            let offset = best.key
            return lines.indices.map { i -> Int? in
                let n = i + 1 - offset
                return n > 0 ? n : nil
            }
        }
        return candidates
    }

    /// A page's heading: its first line that reads like a title, short, with
    /// letters in it and no full stop at the end.
    static func heading(in lines: [String]) -> String? {
        for line in lines.prefix(6) {
            let letters = line.filter(\.isLetter).count
            guard (3...70).contains(line.count), letters >= 3 else { continue }
            guard let last = line.last, !".,;:".contains(last) else { continue }
            // A line of menu values or a bare list marker isn't a heading.
            if line.hasPrefix("•") || line.hasPrefix("-") || line.hasPrefix("*") { continue }
            return line
        }
        return nil
    }
}

/// A stretch of a page's text set in one font.
public struct FontRun: Sendable, Equatable {
    public var font: String
    public var text: String

    public init(font: String, text: String) {
        self.font = font
        self.text = text
    }
}

/// Camera manuals draw buttons and dials (OK, MENU, the e-dial) with an
/// icon font. Read as text, each icon comes out as a stray letter or digit,
/// such as "press E". Those fonts are found by how they're used: nearly
/// every run is one to three characters long, and not just digits (page
/// numbers can sit in a font of their own). Their runs become "[icon]".
/// Some manuals share the icon font with labels and page numbers, so it
/// fails that test; there a lone letter in any font but the body text's
/// counts as an icon too, since a real letter would sit inside a word.
public enum IconFonts {
    public static let marker = "[icon]"

    /// The fonts used as icons, from every run of the document.
    public static func find(in runs: [FontRun]) -> Set<String> {
        var count: [String: (runs: Int, short: Int, digits: Int)] = [:]
        for run in runs {
            let visible = run.text.filter { !$0.isWhitespace }
            guard !visible.isEmpty, !run.font.isEmpty else { continue }
            let name = baseName(run.font)
            var c = count[name] ?? (runs: 0, short: 0, digits: 0)
            c.runs += 1
            if visible.count <= 3 { c.short += 1 }
            if visible.allSatisfy(\.isNumber) { c.digits += 1 }
            count[name] = c
        }
        var icons: Set<String> = []
        for (name, c) in count where c.runs >= 10 {
            let short = Double(c.short) / Double(c.runs)
            let digits = Double(c.digits) / Double(c.runs)
            if short >= 0.9 && digits < 0.8 { icons.insert(name) }
        }
        return icons
    }

    /// The font of the body text: the one with the most characters.
    public static func bodyFont(in runs: [FontRun]) -> String? {
        var characters: [String: Int] = [:]
        for run in runs where !run.font.isEmpty {
            characters[baseName(run.font), default: 0] += run.text.filter { !$0.isWhitespace }.count
        }
        return characters.max { $0.value < $1.value || ($0.value == $1.value && $0.key > $1.key) }?.key
    }

    /// A page's text with icon runs marked. Bullets and other symbols in an
    /// icon font are left as they are; only letters and digits stand for a
    /// button. With the body font known, a lone letter in another font is
    /// marked as well.
    public static func text(of runs: [FontRun], icons: Set<String>, body: String? = nil) -> String {
        var out = ""
        for run in runs {
            let visible = run.text.filter { !$0.isWhitespace }
            let font = baseName(run.font)
            let iconFont = icons.contains(font) && visible.contains(where: { $0.isLetter || $0.isNumber })
            let loneLetter = body != nil && !run.font.isEmpty && font != body
                && visible.count == 1 && visible.first!.isLetter
            if iconFont || loneLetter {
                // Keep the spaces and line breaks around the icon.
                let leading = run.text.prefix { $0.isWhitespace }
                let trailing = String(run.text.reversed().prefix { $0.isWhitespace }.reversed())
                out += String(leading) + marker + trailing
            } else {
                out += run.text
            }
        }
        return out
    }

    /// A font name without the subset prefix a PDF adds, like "ABCDEF+".
    static func baseName(_ font: String) -> String {
        if let plus = font.firstIndex(of: "+"), font.distance(from: font.startIndex, to: plus) == 6 {
            return String(font[font.index(after: plus)...])
        }
        return font
    }
}
