import Foundation
#if canImport(PDFKit)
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
        var raw: [String] = []
        var labels: [String?] = []
        for i in 0..<document.pageCount {
            let page = document.page(at: i)
            raw.append(page?.string ?? "")
            labels.append(page?.label)
        }
        return build(raw: raw, labels: labels)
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
