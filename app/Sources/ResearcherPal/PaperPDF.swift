import SwiftUI
import PDFKit

/// Reads a citation the way the concept map writes one ("§3.2.1, Eq. (1), Fig. 2", "Table 3", "p. 7") and finds
/// that place in the paper's text. It works on plain page strings, so it can be tested without a PDF.
enum Citation {
    enum Target: Equatable {
        case page(Int)
        case section(String)
        case appendix(String)
        case equation(String)
        case figure(String)
        case table(String)
        case algorithm(String)
    }

    struct Place: Equatable {
        let page: Int          // 0-based
        let range: NSRange     // within that page's text
    }

    static func targets(in text: String) -> [Target] {
        var found: [(Int, Target)] = []
        let patterns: [(String, (String) -> Target?)] = [
            (#"\bp(?:p|age|ages)?\.?\s*(\d+)"#, { Int($0).map(Target.page) }),
            (#"(?:§+|\bSec(?:tion|\.)?)\s*(\d+(?:\.\d+)*)"#, { .section($0) }),
            (#"(?:§+\s*|\bApp(?:endix|\.)?\s+)([A-Z](?:\.\d+)*)\b"#, { .appendix($0) }),
            (#"\bEqs?(?:uations?|\.)?\s*\(?(\d+[a-z]?)\)?"#, { .equation($0) }),
            (#"\bFig(?:ures?|s?\.)?\s*(\d+)"#, { .figure($0) }),
            (#"\bTables?\s*(\d+)"#, { .table($0) }),
            (#"\bAlg(?:orithms?|\.)?\s*(\d+)"#, { .algorithm($0) }),
        ]
        let whole = NSRange(text.startIndex..., in: text)
        for (pattern, make) in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern) else { continue }
            for match in regex.matches(in: text, range: whole) {
                guard let range = Range(match.range(at: 1), in: text), let target = make(String(text[range])) else { continue }
                found.append((match.range.location, target))
            }
        }
        return found.sorted { $0.0 < $1.0 }.map(\.1)
    }

    /// The most specific place the citation names. A section narrows where an equation, figure or table is looked
    /// for, since "(1)" at the end of a line can appear more than once in a long paper.
    static func locate(_ text: String, inPages pages: [String]) -> Place? {
        let all = targets(in: text)
        guard !all.isEmpty else { return nil }
        var start = 0
        var section: Place?
        var fallback: Place?
        for target in all {
            switch target {
            case .page(let n) where n >= 1 && n <= pages.count:
                fallback = fallback ?? Place(page: n - 1, range: NSRange(location: 0, length: 0))
            case .section, .appendix:
                if let place = find(target, inPages: pages, from: 0) {
                    if section == nil { start = place.page; section = place }
                    fallback = fallback ?? place
                }
            default:
                break
            }
        }
        for target in all {
            switch target {
            case .equation, .figure, .table, .algorithm:
                if let place = find(target, inPages: pages, from: start) ?? find(target, inPages: pages, from: 0) {
                    // "§3.2.1 …; evidence in Table 3" is about the section: something named after it wins only
                    // when it sits in that section (on its page or the next two).
                    if let section, !(section.page...section.page + 2).contains(place.page) { continue }
                    return place
                }
            default:
                break
            }
        }
        return fallback
    }

    static func find(_ target: Target, inPages pages: [String], from start: Int) -> Place? {
        let escape = NSRegularExpression.escapedPattern(for:)
        let patterns: [String]
        switch target {
        case .page(let n):
            return n >= 1 && n <= pages.count ? Place(page: n - 1, range: NSRange(location: 0, length: 0)) : nil
        case .section(let number):
            // A heading: the number at the start of a line, then a capitalized title.
            patterns = [#"(?m)^[ \t]*(?:Section[ \t]+)?"# + escape(number) + #"\.?[ \t]+[A-Z][^\n]{0,80}$"#]
        case .appendix(let letter):
            patterns = [#"(?m)^[ \t]*Appendix[ \t]+"# + escape(letter) + #"\b[^\n]{0,80}$"#,
                        #"(?m)^[ \t]*"# + escape(letter) + #"\.?[ \t]+[A-Z][a-z][^\n]{0,70}$"#]
        case .equation(let number):
            // Equation numbers sit at the end of their line.
            patterns = [#"(?m)\("# + escape(number) + #"\)[ \t]*$"#]
        case .figure(let number):
            patterns = [#"(?m)^[ \t]*Fig(?:ure|\.)[ \t]*"# + escape(number) + #"[ \t]*[:.|][^\n]*"#,
                        #"Fig(?:ure|\.)[ \t]*"# + escape(number) + #"\b"#]
        case .table(let number):
            patterns = [#"(?m)^[ \t]*Table[ \t]*"# + escape(number) + #"[ \t]*[:.|][^\n]*"#,
                        #"Table[ \t]*"# + escape(number) + #"\b"#]
        case .algorithm(let number):
            patterns = [#"(?m)^[ \t]*Algorithm[ \t]*"# + escape(number) + #"\b[^\n]*"#,
                        #"Algorithm[ \t]*"# + escape(number) + #"\b"#]
        }
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern) else { continue }
            for index in pages.indices.dropFirst(max(0, start)) {
                let page = pages[index]
                if let match = regex.firstMatch(in: page, range: NSRange(page.startIndex..., in: page)) {
                    return Place(page: index, range: match.range)
                }
            }
        }
        return nil
    }
}

/// A request to show a citation in the PDF. A new id each time, so asking for the same place twice jumps twice.
struct PDFJump: Equatable {
    let id = UUID()
    let citation: String
}

/// The paper itself, beside the material about it.
struct PaperPDFView: NSViewRepresentable {
    let url: URL
    var jump: PDFJump?
    var onSelect: ((String) -> Void)?
    /// What happened to a jump: nil when it landed, otherwise why it didn't.
    var onJump: ((String?) -> Void)?

    func makeNSView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.displayMode = .singlePageContinuous
        view.displaysPageBreaks = true
        view.backgroundColor = .clear
        context.coordinator.attach(view, to: self)
        context.coordinator.open(url, in: view)
        return view
    }

    func updateNSView(_ view: PDFView, context: Context) {
        let coordinator = context.coordinator
        coordinator.parent = self
        if coordinator.url != url { coordinator.open(url, in: view) }
        if let jump, jump.id != coordinator.lastJump {
            coordinator.lastJump = jump.id
            coordinator.go(to: jump.citation, in: view)
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator: NSObject {
        var parent: PaperPDFView?
        var url: URL?
        var lastJump: UUID?
        private var pages: [String] = []
        private var observer: NSObjectProtocol?

        func attach(_ view: PDFView, to parent: PaperPDFView) {
            self.parent = parent
            observer = NotificationCenter.default.addObserver(forName: .PDFViewSelectionChanged, object: view, queue: .main) { [weak self, weak view] _ in
                let text = view?.currentSelection?.string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                self?.parent?.onSelect?(String(text.prefix(2000)))
            }
        }

        deinit {
            if let observer { NotificationCenter.default.removeObserver(observer) }
        }

        func open(_ url: URL, in view: PDFView) {
            self.url = url
            let document = PDFDocument(url: url)
            view.document = document
            pages = (0..<(document?.pageCount ?? 0)).map { document?.page(at: $0)?.string ?? "" }
        }

        func go(to citation: String, in view: PDFView) {
            guard let document = view.document else { return }
            guard let place = Citation.locate(citation, inPages: pages), let page = document.page(at: place.page) else {
                parent?.onJump?("Couldn't find “\(citation.prefix(60))” in the PDF's text. Scanned papers and some math-heavy pages have no text to search.")
                return
            }
            if place.range.length > 0, let selection = page.selection(for: place.range) {
                view.go(to: selection)
                view.setCurrentSelection(selection, animate: true)
            } else {
                view.go(to: page)
            }
            parent?.onJump?(nil)
        }
    }

    static func pageCount(of url: URL?) -> Int {
        url.flatMap { PDFDocument(url: $0) }?.pageCount ?? 0
    }
}
