import SwiftUI

// MARK: - review questions

/// A paper's recall questions (review/questions.json, written at analysis time): one short question per topic,
/// with the answer to compare against. Older papers don't have the file; their cards fall back to the concept
/// entry's own "Check yourself" line.
struct ReviewQuestion: Codable, Equatable {
    var topic: String
    var question: String
    var answer: String
}

enum ReviewQuestions {
    private struct File: Codable { var questions: [ReviewQuestion] }

    static func url(in paper: URL) -> URL { paper.appendingPathComponent("review/questions.json") }

    static func parse(_ data: Data) -> [ReviewQuestion] {
        ((try? JSONDecoder().decode(File.self, from: data))?.questions ?? [])
            .filter { !$0.topic.isEmpty && !$0.question.trimmingCharacters(in: .whitespaces).isEmpty }
    }

    static func load(in paper: URL) -> [ReviewQuestion] {
        (try? Data(contentsOf: url(in: paper))).map(parse) ?? []
    }

    static func question(for topic: String, in paper: URL) -> ReviewQuestion? {
        load(in: paper).first { $0.topic == topic }
    }
}

// MARK: - redoing an exercise from memory

/// A passed exercise comes back weeks later to be done again from the clean starting files: the strongest check
/// that it stuck. The learner's earlier work is set aside, never deleted, and can be put back at any time.
///
/// In the exercise folder: `.starter/` is the clean copy (kept the first time the app opens an untouched
/// exercise), `.attempts/<time>/` holds work set aside, and `.redo` marks a redo in progress. The schedule lives
/// in review.json next to the topics', under keys that start with "exercise|".
enum ExerciseRedo {
    static let firstGapDays = 21
    static let gapAfterGivingUp = 7

    static func key(paper: Paper, exercise: String) -> String { "exercise|\(paper.id)|\(exercise)" }

    static func starter(in exercise: URL) -> URL { exercise.appendingPathComponent(".starter", isDirectory: true) }
    static func attempts(in exercise: URL) -> URL { exercise.appendingPathComponent(".attempts", isDirectory: true) }
    static func marker(in exercise: URL) -> URL { exercise.appendingPathComponent(".redo") }

    static func hasStarter(_ exercise: URL) -> Bool {
        !((try? FileManager.default.contentsOfDirectory(atPath: starter(in: exercise).path)) ?? []).isEmpty
    }

    static func isActive(_ exercise: URL) -> Bool { FileManager.default.fileExists(atPath: marker(in: exercise).path) }

    /// Keeps a clean copy of the files the learner will write in. Only for an exercise nobody has touched yet:
    /// afterwards the files are no longer the starting ones.
    static func keepStarter(of exercise: URL, untouched: Bool) {
        let fm = FileManager.default
        guard untouched, !fm.fileExists(atPath: starter(in: exercise).path) else { return }
        let files = ExerciseFiles.editable(in: exercise)
        guard !files.isEmpty, (try? fm.createDirectory(at: starter(in: exercise), withIntermediateDirectories: true)) != nil else { return }
        for file in files {
            try? fm.copyItem(at: file, to: starter(in: exercise).appendingPathComponent(file.lastPathComponent))
        }
    }

    /// Sets the learner's files aside and puts the starting ones back. False (and nothing changed) when there
    /// is no clean copy or a redo is already under way.
    @discardableResult
    static func begin(_ exercise: URL, now: Date = Date()) -> Bool {
        let fm = FileManager.default
        guard hasStarter(exercise), !isActive(exercise) else { return false }
        let stamp = ISO8601DateFormatter.utc.string(from: now).replacingOccurrences(of: ":", with: "-")
        let backup = attempts(in: exercise).appendingPathComponent(stamp, isDirectory: true)
        guard (try? fm.createDirectory(at: backup, withIntermediateDirectories: true)) != nil else { return false }
        for file in ExerciseFiles.editable(in: exercise) {
            guard (try? fm.copyItem(at: file, to: backup.appendingPathComponent(file.lastPathComponent))) != nil else {
                // Nothing of the learner's is overwritten unless every file was set aside first.
                try? fm.removeItem(at: backup)
                return false
            }
        }
        let starters = (try? fm.contentsOfDirectory(at: starter(in: exercise), includingPropertiesForKeys: nil)) ?? []
        for file in starters {
            let target = exercise.appendingPathComponent(file.lastPathComponent)
            try? fm.removeItem(at: target)
            try? fm.copyItem(at: file, to: target)
        }
        try? stamp.write(to: marker(in: exercise), atomically: true, encoding: .utf8)
        return true
    }

    /// Ends a redo that passed: the new work stays, the earlier attempt stays in `.attempts`.
    static func finish(_ exercise: URL) {
        try? FileManager.default.removeItem(at: marker(in: exercise))
    }

    /// Gives up on a redo: the work set aside when it began goes back in place.
    @discardableResult
    static func restore(_ exercise: URL) -> Bool {
        let fm = FileManager.default
        guard let stamp = try? String(contentsOf: marker(in: exercise), encoding: .utf8) else { return false }
        let backup = attempts(in: exercise).appendingPathComponent(stamp.trimmingCharacters(in: .whitespacesAndNewlines))
        guard let files = try? fm.contentsOfDirectory(at: backup, includingPropertiesForKeys: nil), !files.isEmpty else { return false }
        for file in files {
            let target = exercise.appendingPathComponent(file.lastPathComponent)
            try? fm.removeItem(at: target)
            try? fm.copyItem(at: file, to: target)
        }
        try? fm.removeItem(at: marker(in: exercise))
        return true
    }

    /// When it comes back next: three weeks after the first pass, then a longer gap after every redo that
    /// passes (up to half a year), and a week after giving up on one.
    static func next(after state: ReviewState?, passed: Bool, today: String) -> ReviewState {
        guard let state else {
            return ReviewState(due: Day.adding(firstGapDays, to: today), intervalDays: firstGapDays, reviews: 0)
        }
        let gap = passed ? min(Int((Double(max(state.intervalDays, firstGapDays)) * 2.5).rounded()), 180) : gapAfterGivingUp
        return ReviewState(due: Day.adding(gap, to: today), intervalDays: gap, reviews: state.reviews + 1)
    }

    struct Due: Identifiable, Hashable {
        let paper: Paper
        let exercise: URL
        var id: String { ExerciseRedo.key(paper: paper, exercise: exercise.lastPathComponent) }
    }

    /// Passed exercises whose time has come, and any redo already under way.
    static func due(papers: [Paper], states: [String: ReviewState], today: String) -> [Due] {
        papers.flatMap { paper in
            paper.exercises.compactMap { exercise -> Due? in
                if isActive(exercise) { return Due(paper: paper, exercise: exercise) }
                guard paper.progress[exercise.lastPathComponent]?.status == .passed,
                      let state = states[key(paper: paper, exercise: exercise.lastPathComponent)],
                      state.due <= today, hasStarter(exercise) else { return nil }
                return Due(paper: paper, exercise: exercise)
            }
        }
    }

    /// Called when an exercise's tests pass in the app: a first pass puts it on the schedule, a passed redo
    /// moves it further out.
    static func recordPass(paper: Paper, exercise: URL, today: String = Day.string()) {
        var states = ReviewSchedule.load()
        let key = key(paper: paper, exercise: exercise.lastPathComponent)
        if isActive(exercise) {
            finish(exercise)
            states[key] = next(after: states[key] ?? next(after: nil, passed: true, today: today), passed: true, today: today)
        } else if states[key] == nil, hasStarter(exercise) {
            states[key] = next(after: nil, passed: true, today: today)
        } else {
            return
        }
        ReviewSchedule.save(states)
    }

    static func recordGivingUp(paper: Paper, exercise: URL, today: String = Day.string()) {
        guard restore(exercise) else { return }
        var states = ReviewSchedule.load()
        let key = key(paper: paper, exercise: exercise.lastPathComponent)
        states[key] = next(after: states[key] ?? next(after: nil, passed: true, today: today), passed: false, today: today)
        ReviewSchedule.save(states)
    }
}

// MARK: - what a paper is missing, and what it needs first

/// A topic this paper builds on that the learner hasn't learned yet, and the other papers that teach it.
struct Prerequisite: Codable, Equatable, Identifiable {
    struct Cover: Codable, Equatable {
        var paper: String
        var title: String
    }
    var id: String
    var title: String
    var status: String?
    var covered_by: [Cover]?

    var covers: [Cover] { covered_by ?? [] }
}

enum PaperUpkeep {
    private struct PrereqFile: Codable { var missing: [Prerequisite] }
    private struct MissingFile: Codable { var missing: [String] }

    static func prerequisites(fromJSON output: String) -> [Prerequisite] {
        json(in: output).flatMap { try? JSONDecoder().decode(PrereqFile.self, from: $0) }?.missing ?? []
    }

    static func missingParts(fromJSON output: String) -> [String] {
        json(in: output).flatMap { try? JSONDecoder().decode(MissingFile.self, from: $0) }?.missing ?? []
    }

    /// The JSON object in a command's output, which may have warnings printed before it.
    private static func json(in output: String) -> Data? {
        guard let start = output.firstIndex(of: "{"), let end = output.lastIndex(of: "}"), start < end else { return nil }
        return Data(output[start...end].utf8)
    }

    /// What the learner reads for each part a paper analyzed by an older version lacks.
    static func name(ofPart key: String) -> String {
        switch key {
        case "quiz": return "a quiz"
        case "open_questions": return "open questions"
        case "verification": return "equations checked against the page"
        case "fields": return "fields for the knowledge graph"
        case "review_questions": return "review questions"
        case "stretch": return "a stretch exercise"
        default: return key.replacingOccurrences(of: "_", with: " ")
        }
    }

    static func sentence(_ parts: [String]) -> String {
        let names = parts.map(name(ofPart:))
        guard names.count > 1 else { return names.first ?? "" }
        return names.dropLast().joined(separator: ", ") + " and " + names.last!
    }

    static func fetchPrerequisites(for paper: Paper, done: @escaping ([Prerequisite]) -> Void) {
        let script = AppPaths.script("knowledge_graph.py")
        guard FileManager.default.fileExists(atPath: script.path) else { return done([]) }
        let command = "exec python3 " + [script.path, "prereqs", paper.directory.path, "--graph", AppPaths.knowledgeGraph.path,
                                         "--library", paper.directory.deletingLastPathComponent().path, "--skip-known", "--json"]
            .map(Shell.quote).joined(separator: " ")
        Shell.run(command, timeout: 60) { status, output in done(status == 0 ? prerequisites(fromJSON: output) : []) }
    }

    static func fetchMissingParts(for paper: Paper, done: @escaping ([String]) -> Void) {
        let script = AppPaths.script("check_learning.py")
        guard FileManager.default.fileExists(atPath: script.path) else { return done([]) }
        let command = "exec python3 " + [script.path, paper.directory.path, "--missing", "--json"].map(Shell.quote).joined(separator: " ")
        Shell.run(command, timeout: 60) { status, output in done(status == 0 ? missingParts(fromJSON: output) : []) }
    }
}

// MARK: - today

/// Where to go in a paper: which tab, and which exercise in it.
struct PaperDestination: Equatable {
    var tab: PaperView.Tab
    var exercise: URL?
}

/// The first screen: what is worth doing now, in order, instead of a list of papers to choose from.
struct TodayView: View {
    static let selectionID = "today"

    @EnvironmentObject private var library: Library
    @EnvironmentObject private var center: RunCenter
    @AppStorage("reviewIncludesSeen") private var reviewIncludesSeen = false
    let openReview: () -> Void
    let open: (Paper, PaperDestination?) -> Void

    /// What the screen lists, worked out from the library alone so it can be tested.
    struct Plan: Equatable {
        var dueTopics: Int
        var redo: [ExerciseRedo.Due]
        var inProgress: [Paper]
        var notStarted: [Paper]
        var notAnalyzed: [Paper]

        var isEmpty: Bool { dueTopics == 0 && redo.isEmpty && inProgress.isEmpty && notStarted.isEmpty && notAnalyzed.isEmpty }

        static func make(papers: [Paper], dueTopics: Int, states: [String: ReviewState], today: String) -> Plan {
            let learned = papers.filter { $0.isLearned && !$0.exercises.isEmpty && $0.passedExercises < $0.required.count }
            // Most recently worked on first.
            let latest = { (paper: Paper) in paper.progress.values.map(\.updated).max() ?? "" }
            return Plan(dueTopics: dueTopics,
                        redo: ExerciseRedo.due(papers: papers, states: states, today: today),
                        inProgress: learned.filter { !$0.progress.isEmpty }.sorted { latest($0) > latest($1) },
                        notStarted: learned.filter { $0.progress.isEmpty },
                        notAnalyzed: papers.filter { !$0.isLearned && $0.kind == .paper && !$0.downloading })
        }
    }

    private var plan: Plan {
        _ = library.revision
        return Plan.make(papers: library.papers, dueTopics: ReviewView.dueCount(includeSeen: reviewIncludesSeen),
                         states: ReviewSchedule.load(), today: Day.string())
    }

    var body: some View {
        let plan = plan
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Today").font(.system(size: 22, weight: .semibold, design: .serif))
                    Text(DateFormatter.localizedString(from: Date(), dateStyle: .full, timeStyle: .none))
                        .font(.callout).foregroundStyle(.secondary)
                }
                if plan.isEmpty {
                    Text(library.papers.isEmpty
                         ? "Add a paper to start: a PDF, or an arXiv ID, DOI, link or title in the box at the bottom left."
                         : "Nothing is waiting. Every exercise is passed and no review is due; add a paper, or look at Ideas in one you've finished.")
                        .foregroundStyle(.secondary)
                }
                if plan.dueTopics > 0 {
                    group("Review") {
                        card(icon: "arrow.triangle.2.circlepath",
                             title: "\(plan.dueTopics) topic\(plan.dueTopics == 1 ? "" : "s") to recall",
                             detail: "A question each, from memory. A few minutes.",
                             button: "Start review", prominent: true, action: openReview)
                    }
                }
                if !plan.redo.isEmpty {
                    group("Redo from memory") {
                        ForEach(plan.redo) { item in
                            let title = PaperView.title(ofExercise: item.exercise.appendingPathComponent("README.md"))
                            let active = ExerciseRedo.isActive(item.exercise)
                            card(icon: "arrow.counterclockwise", title: title,
                                 detail: item.paper.title + (active ? " · redo in progress" : " · passed a while ago; do it again from the starting files. Your earlier work is kept."),
                                 button: active ? "Continue" : "Redo now", prominent: !active && plan.dueTopics == 0) {
                                if !active { ExerciseRedo.begin(item.exercise) }
                                open(item.paper, PaperDestination(tab: .exercises, exercise: item.exercise))
                            }
                        }
                    }
                }
                if !plan.inProgress.isEmpty {
                    group("Carry on") {
                        ForEach(plan.inProgress.prefix(4)) { paper in exerciseCard(paper) }
                    }
                }
                if !plan.notStarted.isEmpty {
                    group("Ready to start") {
                        ForEach(plan.notStarted.prefix(4)) { paper in exerciseCard(paper) }
                    }
                }
                if !plan.notAnalyzed.isEmpty {
                    group("Not analyzed yet") {
                        ForEach(plan.notAnalyzed.prefix(4)) { paper in
                            card(icon: "sparkles", title: paper.title,
                                 detail: center.isRunning(paper.directory) ? "Being analyzed now" : "Builds its concept map, animations, exercises and quiz.",
                                 button: "Open", prominent: false) { open(paper, nil) }
                        }
                    }
                }
                if let spent = center.spendingSummary {
                    Text(spent).font(.caption).foregroundStyle(.tertiary)
                }
            }
            .padding(26)
            .frame(maxWidth: 760, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func exerciseCard(_ paper: Paper) -> some View {
        let next = paper.nextExercise
        let title = next.map { PaperView.title(ofExercise: $0.appendingPathComponent("README.md")) } ?? ""
        return card(icon: "hammer", title: paper.title,
                    detail: "\(paper.passedExercises) of \(paper.required.count) exercises passed · next: \(title)",
                    button: paper.progress.isEmpty ? "Start" : "Continue", prominent: false) {
            open(paper, PaperDestination(tab: .exercises, exercise: next))
        }
    }

    private func group<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title.uppercased()).font(.caption2.weight(.semibold)).tracking(0.8).foregroundStyle(.secondary)
            content()
        }
    }

    private func card(icon: String, title: String, detail: String, button: String, prominent: Bool,
                      action: @escaping () -> Void) -> some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: icon).font(.system(size: 17)).foregroundStyle(Color.accentColor).frame(width: 24)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 14, weight: .medium)).lineLimit(2)
                Text(detail).font(.callout).foregroundStyle(.secondary).lineLimit(3).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 10)
            if prominent {
                Button(button, action: action).buttonStyle(.borderedProminent)
            } else {
                Button(button, action: action)
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 11)
        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 9))
    }
}

// MARK: - search

/// One place a search term appears: which paper, which tab, and the line.
struct SearchHit: Identifiable, Equatable {
    var id: String
    var paperID: String
    var place: String
    var destination: PaperDestination
    var line: String
}

enum LibrarySearch {
    /// Every line that contains all the words typed, in each paper's concept map, exercises, ideas and sources.
    /// At most `perPaper` lines from one paper, so one long document can't crowd out the rest.
    static func search(_ query: String, in papers: [Paper], perPaper: Int = 12) -> [SearchHit] {
        let words = query.lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
        guard !words.isEmpty else { return [] }
        var hits: [SearchHit] = []
        for paper in papers {
            var found: [SearchHit] = []
            for (file, place, destination) in documents(of: paper) {
                guard found.count < perPaper, let text = try? String(contentsOf: file, encoding: .utf8) else { continue }
                for (number, line) in text.components(separatedBy: "\n").enumerated() where found.count < perPaper {
                    guard matches(line, words: words) else { continue }
                    found.append(SearchHit(id: "\(paper.id)|\(file.lastPathComponent)|\(place)|\(number)", paperID: paper.id,
                                           place: place, destination: destination, line: tidy(line)))
                }
            }
            hits += found
        }
        return hits
    }

    static func matches(_ line: String, words: [String]) -> Bool {
        let lower = line.lowercased()
        return words.allSatisfy { lower.contains($0) }
    }

    /// The files of a paper worth searching, with the tab each is shown in.
    static func documents(of paper: Paper) -> [(URL, String, PaperDestination)] {
        var list: [(URL, String, PaperDestination)] = []
        if let graph = paper.conceptGraph { list.append((graph, "Concept map", PaperDestination(tab: .map))) }
        for exercise in paper.exercises {
            let readme = exercise.appendingPathComponent("README.md")
            list.append((readme, "Exercise " + String(exercise.lastPathComponent.prefix(2)), PaperDestination(tab: .exercises, exercise: exercise)))
        }
        if let ideas = paper.ideas { list.append((ideas, "Ideas", PaperDestination(tab: .ideas))) }
        else if let questions = paper.openQuestions { list.append((questions, "Ideas", PaperDestination(tab: .ideas))) }
        if let sources = paper.sources { list.append((sources, "Sources", PaperDestination(tab: .sources))) }
        return list
    }

    /// A line as plain text: no heading marks, emphasis or table pipes, and not too long.
    static func tidy(_ line: String) -> String {
        var text = line.replacingOccurrences(of: #"^[#>\-\*\s|]+"#, with: "", options: .regularExpression)
        text = text.replacingOccurrences(of: #"\*\*|__|`"#, with: "", options: .regularExpression)
        text = text.replacingOccurrences(of: #"\[([^\]]+)\]\([^)]*\)"#, with: "$1", options: .regularExpression)
        text = text.trimmingCharacters(in: .whitespaces)
        return text.count > 220 ? String(text.prefix(220)) + "…" : text
    }
}

struct SearchResultsView: View {
    @EnvironmentObject private var library: Library
    let query: String
    let open: (Paper, PaperDestination?) -> Void
    @State private var hits: [SearchHit] = []

    var body: some View {
        let topics = KnowledgeGraphFile.load().filter { LibrarySearch.matches($0.label + " " + $0.id, words: query.lowercased().split(separator: " ").map(String.init)) }
        let groups = Dictionary(grouping: hits, by: \.paperID)
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Search").font(.system(size: 22, weight: .semibold, design: .serif))
                Text(hits.isEmpty && topics.isEmpty ? "Nothing in your library mentions “\(query)”."
                     : "\(hits.count) line\(hits.count == 1 ? "" : "s") in \(groups.count) paper\(groups.count == 1 ? "" : "s")"
                       + (topics.isEmpty ? "" : " · \(topics.count) topic\(topics.count == 1 ? "" : "s") in the knowledge graph"))
                    .font(.callout).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 22).padding(.top, 18).padding(.bottom, 14)
            Divider()
            List {
                if !topics.isEmpty {
                    Section("Knowledge graph") {
                        ForEach(topics.prefix(12)) { topic in
                            HStack(spacing: 8) {
                                Image(systemName: topic.status.symbol).foregroundStyle(topic.status.color).frame(width: 16)
                                Text(topic.label)
                                Spacer()
                                Text(topic.papers.map(\.title).joined(separator: " · ")).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                        }
                    }
                }
                ForEach(library.papers.filter { groups[$0.id] != nil }) { paper in
                    Section(paper.title) {
                        ForEach(groups[paper.id] ?? []) { hit in
                            Button { open(paper, hit.destination) } label: {
                                HStack(alignment: .firstTextBaseline, spacing: 10) {
                                    Text(hit.place).font(.caption.weight(.medium)).foregroundStyle(.secondary).frame(width: 92, alignment: .leading)
                                    Text(hit.line).lineLimit(2).multilineTextAlignment(.leading)
                                    Spacer(minLength: 0)
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear { hits = LibrarySearch.search(query, in: library.papers) }
        .onChange(of: query) { _, new in hits = LibrarySearch.search(new, in: library.papers) }
    }
}

// MARK: - explain it back

/// The learner explains a concept in their own words and the tutor marks it against the concept map.
struct ExplainBackSheet: View {
    let paper: Paper
    /// Sends the explanation for marking: the concept's ID and name, and what was written.
    let submit: (String, String, String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var concept = ""
    @State private var explanation = ""

    /// ("scaled_dot_product", "Scaled dot-product attention") for every entry in the concept map.
    static func concepts(in conceptGraph: String) -> [(id: String, name: String)] {
        conceptGraph.components(separatedBy: "\n").compactMap { line in
            guard line.hasPrefix("### "), let colon = line.firstIndex(of: ":") else { return nil }
            let id = line[line.index(line.startIndex, offsetBy: 4)..<colon].trimmingCharacters(in: .whitespaces)
            guard id.range(of: #"^[A-Za-z_][\w]*$"#, options: .regularExpression) != nil else { return nil }
            let name = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            return (id, name.isEmpty ? id : name)
        }
    }

    private var concepts: [(id: String, name: String)] {
        paper.conceptGraph.flatMap { try? String(contentsOf: $0, encoding: .utf8) }.map(Self.concepts(in:)) ?? []
    }

    var body: some View {
        let list = concepts
        VStack(alignment: .leading, spacing: 12) {
            Text("Explain it back").font(.title2.weight(.semibold))
            Text("Pick a concept and explain it from memory, as you would to a colleague: what it is, the equation if it has one, and why the paper needs it. The tutor marks what holds and what's missing against the concept map. It doesn't show you the entry.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Picker("Concept", selection: $concept) {
                ForEach(list, id: \.id) { Text($0.name).tag($0.id) }
            }
            TextEditor(text: $explanation)
                .font(.system(size: 13))
                .frame(minHeight: 180)
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.3)))
            HStack {
                Text("Marking is a short tutor turn.").font(.caption).foregroundStyle(.tertiary)
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Have it marked") {
                    let name = list.first { $0.id == concept }?.name ?? concept
                    submit(concept, name, explanation.trimmingCharacters(in: .whitespacesAndNewlines))
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .disabled(concept.isEmpty || explanation.trimmingCharacters(in: .whitespacesAndNewlines).count < 20)
            }
        }
        .padding(22)
        .frame(width: 560)
        .onAppear { if concept.isEmpty { concept = list.first?.id ?? "" } }
    }

    /// The request that marks an explanation, for a paper's runner.
    static func prompt(directory: URL, id: String, name: String, explanation: String) -> String {
        """
        I'm studying the material in \(directory.path). From memory, without looking, I explained the concept \
        "\(name)" (`\(id)` in concept_graph.md) like this:

        \(explanation.components(separatedBy: "\n").map { "> " + $0 }.joined(separator: "\n"))

        Mark it against that concept's entry in concept_graph.md, and the paper where the entry cites it. Say, in \
        this order: what I got right; what is wrong (quote my words and say what the paper says instead, with the \
        section or equation); what is missing that the entry treats as essential. Then ask me one question that \
        targets the biggest gap. Don't paste the entry or rewrite my explanation for me, don't edit any file, and \
        don't start the tutor loop.
        """
    }
}
