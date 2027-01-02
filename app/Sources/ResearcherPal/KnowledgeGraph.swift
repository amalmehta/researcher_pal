import SwiftUI

/// One topic in ~/researcher-pal/knowledge_graph.md: an idea, how well the learner knows it, and every paper it
/// appeared in. The file is written by the skill's knowledge_graph.py; the app only reads it.
struct Topic: Identifiable, Hashable {
    enum Status: String, CaseIterable {
        case seen, known, learning, learned

        var label: String {
            switch self {
            case .seen: return "Seen"
            case .known: return "Known before"
            case .learning: return "Learning"
            case .learned: return "Learned"
            }
        }
        var symbol: String {
            switch self {
            case .seen: return "eye"
            case .known: return "checkmark.square"
            case .learning: return "circle.lefthalf.filled"
            case .learned: return "checkmark.seal.fill"
            }
        }
        var color: Color {
            switch self {
            case .seen: return .secondary
            case .known: return .blue
            case .learning: return .orange
            case .learned: return .green
            }
        }
    }

    struct Appearance: Hashable {
        var title: String
        /// The paper's concept_graph.md, when the cell links to it.
        var file: URL?
        var anchor: String?
        /// The paper's folder.
        var folder: URL? { file?.deletingLastPathComponent() }
    }

    var id: String
    var label: String
    var status: Status
    var field: String
    var papers: [Appearance]
    var evidence: String
    var updated: String
    var prerequisites: [String] = []
}

enum KnowledgeGraphFile {
    /// Reads the Topics table and the map's edges. Unknown rows are skipped rather than guessed at.
    static func topics(in markdown: String) -> [Topic] {
        var topics: [Topic] = []
        var inTopics = false
        for line in markdown.components(separatedBy: "\n") {
            if line.hasPrefix("## ") { inTopics = line.lowercased().hasPrefix("## topics"); continue }
            guard inTopics, line.hasPrefix("|"), !line.contains("---") else { continue }
            let cells = splitRow(line)
            guard cells.count >= 6, let status = status(cells[1]),
                  let head = cells[0].range(of: #"^`([^`]+)`:?\s*(.*)$"#, options: .regularExpression) else { continue }
            let first = String(cells[0][head])
            let id = first.replacingOccurrences(of: #"^`([^`]+)`.*$"#, with: "$1", options: .regularExpression)
            let label = first.replacingOccurrences(of: #"^`[^`]+`:?\s*"#, with: "", options: .regularExpression)
            topics.append(Topic(id: id, label: label.isEmpty ? id : label, status: status, field: cells[2],
                                papers: appearances(cells[3]), evidence: cells[4], updated: cells[5]))
        }
        let edges = edges(in: markdown)
        for index in topics.indices {
            topics[index].prerequisites = edges.filter { $0.1 == topics[index].id }.map(\.0)
        }
        return topics
    }

    /// A table row's cells, with `\|` inside a cell left alone.
    static func splitRow(_ line: String) -> [String] {
        let marked = line.replacingOccurrences(of: "\\|", with: "\u{1}")
        var cells = marked.components(separatedBy: "|").map {
            $0.replacingOccurrences(of: "\u{1}", with: "|").trimmingCharacters(in: .whitespaces)
        }
        if cells.first == "" { cells.removeFirst() }
        if cells.last == "" { cells.removeLast() }
        return cells
    }

    static func status(_ cell: String) -> Topic.Status? {
        // "learned" contains "learn", so the longer words are tried first.
        for status in [Topic.Status.learned, .learning, .known, .seen] where cell.lowercased().contains(status.rawValue) {
            return status
        }
        return nil
    }

    /// "[Title](/path/concept_graph.md#anchor); Other paper" → the links, and plain names for older files.
    static func appearances(_ cell: String) -> [Topic.Appearance] {
        cell.components(separatedBy: ";").compactMap { part in
            let text = part.trimmingCharacters(in: .whitespaces)
            guard !text.isEmpty else { return nil }
            guard let open = text.range(of: "]("), text.hasPrefix("["), text.hasSuffix(")") else {
                return Topic.Appearance(title: text)
            }
            let title = String(text[text.index(after: text.startIndex)..<open.lowerBound])
            var target = String(text[open.upperBound..<text.index(before: text.endIndex)])
            if target.hasPrefix("<"), target.hasSuffix(">") { target = String(target.dropFirst().dropLast()) }
            let pieces = target.components(separatedBy: "#")
            let path = (pieces[0].removingPercentEncoding ?? pieces[0])
            return Topic.Appearance(title: title, file: path.hasPrefix("/") ? URL(fileURLWithPath: path) : nil,
                                    anchor: pieces.count > 1 ? pieces[1] : nil)
        }
    }

    /// Prerequisite → topic pairs from the Mermaid map.
    static func edges(in markdown: String) -> [(String, String)] {
        guard let regex = try? NSRegularExpression(pattern: #"(?m)^\s*([A-Za-z_][\w]*)\s*-->\s*([A-Za-z_][\w]*)\s*$"#) else { return [] }
        return regex.matches(in: markdown, range: NSRange(markdown.startIndex..., in: markdown)).compactMap { match in
            guard let a = Range(match.range(at: 1), in: markdown), let b = Range(match.range(at: 2), in: markdown) else { return nil }
            return (String(markdown[a]), String(markdown[b]))
        }
    }

    static func load() -> [Topic] {
        (try? String(contentsOf: AppPaths.knowledgeGraph, encoding: .utf8)).map(topics(in:)) ?? []
    }
}

/// A concept's entry in a paper's concept_graph.md.
enum ConceptEntry {
    /// The text from `### id: Name` to the next `### ` or `## ` heading.
    static func text(for id: String, in conceptGraph: String) -> String? {
        let lines = conceptGraph.components(separatedBy: "\n")
        guard let start = lines.firstIndex(where: { $0.hasPrefix("### \(id):") || $0 == "### \(id)" }) else { return nil }
        let rest = lines[(start + 1)...]
        let end = rest.firstIndex(where: { $0.hasPrefix("### ") || $0.hasPrefix("## ") }) ?? lines.endIndex
        return lines[start..<end].joined(separator: "\n")
    }

    /// The entry's own "Check yourself" question, to the end of its paragraph.
    static func question(in entry: String) -> String? {
        guard let range = entry.range(of: #"\*\*Check yourself\.?\*\*\.?"#, options: .regularExpression) else { return nil }
        let after = entry[range.upperBound...]
        let paragraph = after.components(separatedBy: "\n\n").first ?? String(after)
        let question = paragraph.trimmingCharacters(in: .whitespacesAndNewlines)
        return question.isEmpty ? nil : question
    }

    /// Every concept ID in the file, in order.
    static func ids(in conceptGraph: String) -> [String] {
        conceptGraph.components(separatedBy: "\n").compactMap { line in
            guard line.hasPrefix("### "), let colon = line.firstIndex(of: ":") else { return nil }
            let id = line[line.index(line.startIndex, offsetBy: 4)..<colon].trimmingCharacters(in: .whitespaces)
            return id.range(of: #"^[A-Za-z_][\w]*$"#, options: .regularExpression) != nil ? id : nil
        }
    }

    /// The concepts an exercise folder practices: the entries that name the folder, or failing that the folder's
    /// own name without its number ("03_position_wise_ffn" → "position_wise_ffn") if that is a concept.
    static func concepts(forExercise folder: String, in conceptGraph: String) -> [String] {
        let named = ids(in: conceptGraph).filter { id in
            text(for: id, in: conceptGraph)?.contains("exercises/\(folder)") ?? false
        }
        if !named.isEmpty { return named }
        let bare = folder.replacingOccurrences(of: #"^\d+_"#, with: "", options: .regularExpression)
        return ids(in: conceptGraph).contains(bare) ? [bare] : []
    }
}

// MARK: - spaced review

/// When a topic comes up for review next. Kept in ~/researcher-pal/review.json, apart from the knowledge graph,
/// because it is the app's schedule rather than a record of what was learned.
struct ReviewState: Codable, Equatable {
    var due: String
    var intervalDays: Int
    var reviews: Int
}

enum ReviewGrade { case forgot, gotIt, easy }

enum ReviewSchedule {
    /// The next state after a review today. Forgetting brings the topic back tomorrow; remembering spaces it out,
    /// faster when it was easy. Intervals are capped at half a year so nothing disappears for good.
    static func next(after state: ReviewState?, grade: ReviewGrade, today: String) -> ReviewState {
        let previous = state?.intervalDays ?? 0
        let interval: Int
        switch grade {
        case .forgot: interval = 1
        case .gotIt: interval = previous == 0 ? 3 : Int((Double(previous) * 2.5).rounded())
        case .easy: interval = previous == 0 ? 7 : previous * 4
        }
        let capped = min(max(interval, 1), 180)
        return ReviewState(due: Day.adding(capped, to: today), intervalDays: capped, reviews: (state?.reviews ?? 0) + 1)
    }

    /// Topics to review today, oldest due first. A topic never reviewed is due at once. Topics that were only
    /// read about ("seen") are left out unless asked for: there is nothing learned to keep yet.
    static func due(topics: [Topic], states: [String: ReviewState], today: String, includeSeen: Bool) -> [Topic] {
        topics.filter { topic in
            guard includeSeen || topic.status != .seen else { return false }
            guard topic.papers.contains(where: { $0.file != nil }) else { return false }
            return (states[topic.id]?.due ?? "") <= today
        }
        .sorted { (states[$0.id]?.due ?? "") < (states[$1.id]?.due ?? "") }
    }

    static func load() -> [String: ReviewState] {
        (try? Data(contentsOf: AppPaths.review)).flatMap { try? JSONDecoder().decode([String: ReviewState].self, from: $0) } ?? [:]
    }

    static func save(_ states: [String: ReviewState]) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(states) else { return }
        try? data.write(to: AppPaths.review, options: .atomic)
    }
}

// MARK: - views

/// Everything learned so far, across papers: topics by field, each with the papers it appeared in.
struct KnowledgeGraphView: View {
    static let selectionID = "knowledge-graph"

    @EnvironmentObject private var library: Library
    /// Opens a paper's folder in the main window.
    let open: (URL) -> Void
    @State private var mode = Mode.topics
    @State private var search = ""
    @State private var filter: Topic.Status?
    @State private var selected: Topic.ID?
    @State private var building = false
    @State private var problem: String?

    enum Mode: String, CaseIterable { case topics = "Topics", map = "Map" }

    private var topics: [Topic] {
        _ = library.revision
        return KnowledgeGraphFile.load()
    }

    var body: some View {
        let all = topics
        VStack(spacing: 0) {
            header(all)
            Divider()
            if all.isEmpty {
                empty
            } else if mode == .map {
                WebPane(fileURL: AppPaths.knowledgeGraph, readAccess: AppPaths.home, revision: library.revision)
            } else {
                browser(all)
            }
        }
        .onAppear {
            // Papers analyzed before the graph existed are added the first time it is opened.
            if !library.papers.filter(\.isLearned).isEmpty { build() }
        }
    }

    private func header(_ all: [Topic]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Knowledge graph").font(.system(size: 22, weight: .semibold, design: .serif))
                    Text(summary(all)).font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                if building { ProgressView().controlSize(.small) }
                Picker("", selection: $mode) {
                    ForEach(Mode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
            }
            if let problem {
                Text(problem).font(.caption).foregroundStyle(.orange).lineLimit(3)
            }
        }
        .padding(.horizontal, 22).padding(.top, 18).padding(.bottom, 14)
    }

    private func summary(_ all: [Topic]) -> String {
        guard !all.isEmpty else { return "One map of every topic, across all your papers." }
        let count = { (status: Topic.Status) in all.filter { $0.status == status }.count }
        var parts = ["\(all.count) topics"]
        if count(.learned) > 0 { parts.append("\(count(.learned)) learned") }
        if count(.learning) > 0 { parts.append("\(count(.learning)) in progress") }
        if count(.known) > 0 { parts.append("\(count(.known)) known before") }
        if count(.seen) > 0 { parts.append("\(count(.seen)) seen, not practiced yet") }
        return parts.joined(separator: " · ")
    }

    private var empty: some View {
        ContentUnavailableView {
            Label("No knowledge graph yet", systemImage: "point.3.connected.trianglepath.dotted")
        } description: {
            Text(library.papers.contains(where: \.isLearned)
                 ? "It's built from the papers you've analyzed: every concept is listed as seen, and moves to learned as you pass its exercise."
                 : "Analyze a paper first. Its concepts appear here, and move to learned as you pass their exercises.")
        } actions: {
            if library.papers.contains(where: \.isLearned) {
                Button("Build it from my library") { build() }.disabled(building)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func build() {
        guard !building else { return }
        building = true
        library.seedMissingPapers { failure in
            building = false
            problem = failure
        }
    }

    private func browser(_ all: [Topic]) -> some View {
        let shown = all.filter { topic in
            (filter == nil || topic.status == filter)
                && (search.isEmpty || topic.label.localizedCaseInsensitiveContains(search)
                    || topic.id.localizedCaseInsensitiveContains(search)
                    || topic.papers.contains { $0.title.localizedCaseInsensitiveContains(search) })
        }
        let fields = Dictionary(grouping: shown, by: \.field).sorted { $0.key < $1.key }
        let current = all.first { $0.id == selected } ?? shown.first
        return HSplitView {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    TextField("Search topics or papers", text: $search).textFieldStyle(.roundedBorder)
                    Picker("", selection: $filter) {
                        Text("All").tag(Topic.Status?.none)
                        ForEach(Topic.Status.allCases, id: \.self) { Text($0.label).tag(Topic.Status?.some($0)) }
                    }
                    .labelsHidden().fixedSize()
                }
                .padding(10)
                List(selection: Binding(get: { current?.id }, set: { selected = $0 })) {
                    ForEach(fields, id: \.key) { field, topics in
                        Section(field) {
                            ForEach(topics.sorted { $0.label.localizedCaseInsensitiveCompare($1.label) == .orderedAscending }) { topic in
                                HStack(spacing: 8) {
                                    Image(systemName: topic.status.symbol).foregroundStyle(topic.status.color).frame(width: 16)
                                    Text(topic.label).lineLimit(2)
                                    Spacer(minLength: 4)
                                    if topic.papers.count > 1 {
                                        Text("\(topic.papers.count) papers").font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                                .padding(.vertical, 2)
                                .tag(topic.id)
                            }
                        }
                    }
                }
            }
            .frame(minWidth: 280, idealWidth: 340, maxWidth: 460)
            Group {
                if let current {
                    TopicDetail(topic: current, all: all, open: open) { selected = $0 }
                } else {
                    ContentUnavailableView("No topic matches", systemImage: "magnifyingglass")
                }
            }
            .frame(minWidth: 380, maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

private struct TopicDetail: View {
    let topic: Topic
    let all: [Topic]
    let open: (URL) -> Void
    let select: (Topic.ID) -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(topic.label).font(.system(size: 20, weight: .semibold, design: .serif)).textSelection(.enabled)
                    HStack(spacing: 8) {
                        Label(topic.status.label, systemImage: topic.status.symbol).foregroundStyle(topic.status.color)
                        Text("·").foregroundStyle(.tertiary)
                        Text(topic.field).foregroundStyle(.secondary)
                    }
                    .font(.callout)
                    if !topic.evidence.isEmpty {
                        Text(topic.evidence + (topic.updated.isEmpty ? "" : " · \(topic.updated)"))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                section("Appears in") {
                    ForEach(topic.papers, id: \.self) { paper in
                        if let folder = paper.folder {
                            Button { open(folder) } label: {
                                Label(paper.title, systemImage: "doc.text").multilineTextAlignment(.leading)
                            }
                            .buttonStyle(.link)
                        } else {
                            Label(paper.title, systemImage: "doc.text").foregroundStyle(.secondary)
                        }
                    }
                }
                links("Builds on", ids: topic.prerequisites)
                links("Needed for", ids: all.filter { $0.prerequisites.contains(topic.id) }.map(\.id))
            }
            .padding(22)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title.uppercased()).font(.caption2.weight(.semibold)).tracking(0.8).foregroundStyle(.secondary)
            content()
        }
    }

    @ViewBuilder private func links(_ title: String, ids: [String]) -> some View {
        let topics = ids.compactMap { id in all.first { $0.id == id } }
        if !topics.isEmpty {
            section(title) {
                ForEach(topics) { other in
                    Button { select(other.id) } label: {
                        Label(other.label, systemImage: other.status.symbol)
                    }
                    .buttonStyle(.link)
                }
            }
        }
    }
}

/// A few minutes a day: one topic at a time, its own "check yourself" question, then the entry to compare against.
struct ReviewView: View {
    static let selectionID = "review"

    @EnvironmentObject private var library: Library
    let open: (URL) -> Void
    @AppStorage("reviewIncludesSeen") private var includeSeen = false
    @State private var states = ReviewSchedule.load()
    @State private var revealed = false
    @State private var doneToday = 0
    @State private var typed = ""
    /// Asks the paper's tutor to mark a typed answer (a short paid turn), then shows that paper.
    var mark: ((URL, String) -> Void)?

    private var queue: [Topic] {
        _ = library.revision
        return ReviewSchedule.due(topics: KnowledgeGraphFile.load(), states: states, today: Day.string(), includeSeen: includeSeen)
    }

    var body: some View {
        let due = queue
        VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Review").font(.system(size: 22, weight: .semibold, design: .serif))
                    Text(due.isEmpty ? "Nothing due today." : "\(due.count) due today" + (doneToday > 0 ? " · \(doneToday) done" : ""))
                        .font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                Toggle("Include topics I've only read about", isOn: $includeSeen).toggleStyle(.checkbox)
            }
            .padding(.horizontal, 22).padding(.top, 18).padding(.bottom, 14)
            Divider()
            if let topic = due.first, let card = Card(topic: topic) {
                cardView(card)
            } else if let topic = due.first {
                // Its paper's entry can't be read (the folder moved): don't let it block the queue.
                skip(topic)
            } else {
                ContentUnavailableView {
                    Label(doneToday > 0 ? "Done for today" : "Nothing to review yet", systemImage: "checkmark.circle")
                } description: {
                    Text(doneToday > 0
                         ? "Each topic comes back after a longer gap every time you remember it."
                         : "Topics come up here once you've learned them (passed an exercise, or told the tutor you know them). Turn on “Include topics I've only read about” to review those too.")
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private func skip(_ topic: Topic) -> some View {
        Color.clear.onAppear { grade(topic, .gotIt, count: false) }
    }

    private func cardView(_ card: Card) -> some View {
        let mine = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        let markdown = Self.page(card, revealed: revealed, typed: mine)
        return VStack(spacing: 0) {
            // Written in the paper's own folder, so the entry's links to its animations and exercises still work.
            WebPane(fileURL: ScratchPage.write(markdown, named: "review", in: card.paper.folder ?? AppPaths.home),
                    readAccess: AppPaths.home, revision: revealed ? 1 : 0)
                .id(card.topic.id + (revealed ? "-open" : ""))
            if !revealed {
                Divider()
                VStack(alignment: .leading, spacing: 4) {
                    Text("Your answer, from memory (optional, but writing it is what makes it stick)")
                        .font(.caption).foregroundStyle(.secondary)
                    TextEditor(text: $typed).font(.system(size: 13)).frame(height: 84)
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.25)))
                }
                .padding(.horizontal, 12).padding(.top, 8)
            }
            Divider()
            HStack(spacing: 10) {
                if let folder = card.paper.folder {
                    Button("Open the paper") { open(folder) }.buttonStyle(.link)
                    if revealed, mine.count >= 20, let mark {
                        Button("Have the tutor mark it") {
                            mark(folder, ExplainBackSheet.prompt(directory: folder, id: card.topic.id, name: card.topic.label, explanation: mine))
                        }
                        .help("A short tutor turn in that paper's conversation: what holds, what's wrong, what's missing")
                    }
                }
                Spacer()
                if revealed {
                    Text("How did it go?").foregroundStyle(.secondary)
                    Button("Forgot") { grade(card.topic, .forgot) }
                        .help("Comes back tomorrow")
                    Button("Got it") { grade(card.topic, .gotIt) }.buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction)
                    Button("Easy") { grade(card.topic, .easy) }
                        .help("Comes back after a longer gap")
                } else {
                    Button(card.answer == nil ? "Show the entry" : "Show the answer") { revealed = true }.buttonStyle(.borderedProminent)
                        .keyboardShortcut(.return, modifiers: .command)
                        .help("⌘Return")
                }
            }
            .controlSize(.large)
            .padding(12)
        }
    }

    /// The card as a page: the question alone, then (revealed) what was typed, the answer and the full entry.
    static func page(_ card: Card, revealed: Bool, typed: String) -> String {
        var parts = ["# \(card.topic.label)", "",
                     "*From* **\(card.paper.title)** · \(card.topic.status.label.lowercased())", "",
                     "## Answer this from memory", "", card.question, ""]
        guard revealed else { return parts.joined(separator: "\n") }
        if !typed.isEmpty {
            parts += ["## What you wrote", "", typed.components(separatedBy: "\n").map { "> " + $0 }.joined(separator: "\n"), ""]
        }
        if let answer = card.answer { parts += ["## The answer", "", answer, ""] }
        parts += ["## The entry", "", card.entryBody]
        return parts.joined(separator: "\n")
    }

    private func grade(_ topic: Topic, _ grade: ReviewGrade, count: Bool = true) {
        states[topic.id] = ReviewSchedule.next(after: states[topic.id], grade: grade, today: Day.string())
        ReviewSchedule.save(states)
        revealed = false
        typed = ""
        if count { doneToday += 1 }
    }

    /// A topic with the question and entry from the first of its papers that still has them.
    struct Card {
        let topic: Topic
        let paper: Topic.Appearance
        let question: String
        /// The written answer to compare against, when the paper has review questions.
        let answer: String?
        let entryBody: String

        init?(topic: Topic) {
            for paper in topic.papers {
                guard let file = paper.file, let graph = try? String(contentsOf: file, encoding: .utf8),
                      let entry = ConceptEntry.text(for: topic.id, in: graph) else { continue }
                self.topic = topic
                self.paper = paper
                // The paper's own recall question when it has one; otherwise the entry's "Check yourself" line.
                let written = paper.folder.flatMap { ReviewQuestions.question(for: topic.id, in: $0) }
                self.answer = written.map(\.answer).flatMap { $0.isEmpty ? nil : $0 }
                self.question = written?.question ?? ConceptEntry.question(in: entry)
                    ?? "Explain **\(topic.label)** in your own words: what it is, the equation if it has one, and what it's needed for."
                // The heading is already the card's title.
                self.entryBody = entry.components(separatedBy: "\n").dropFirst().joined(separator: "\n")
                return
            }
            return nil
        }
    }

    /// How many topics are due, for the sidebar badge.
    static func dueCount(includeSeen: Bool) -> Int {
        ReviewSchedule.due(topics: KnowledgeGraphFile.load(), states: ReviewSchedule.load(), today: Day.string(), includeSeen: includeSeen).count
    }
}
