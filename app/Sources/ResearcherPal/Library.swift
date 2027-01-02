import Foundation

/// One paper in the library, laid out the way the researcher-pal skill expects:
/// ~/researcher-pal/papers/<slug>/{paper.pdf, concept_graph.md, animations/, exercises/, ideas/}
struct Paper: Identifiable, Hashable {
    /// A research paper, or a case study of a real incident built the same way (from sources instead of a PDF).
    enum Kind: String { case paper, caseStudy }

    var slug: String
    var title: String
    var directory: URL
    var hasPDF: Bool
    var conceptGraph: URL?
    var animations: [URL]
    var exercises: [URL]
    var ideas: URL?
    /// What the learner typed to add it (an arXiv ID, DOI, link or title), when it wasn't a PDF.
    var source: String?
    var downloading = false
    var kind = Kind.paper
    /// A case study's numbered sources (sources.md).
    var sources: URL?
    /// Where it came from, for the header: "arXiv 2511.14759" or "DOI 10.…".
    var origin: String?
    /// How far the learner has got, per exercise folder (progress.json).
    var progress: [String: ExerciseProgress] = [:]
    /// The before-and-after quiz (quiz/questions.json), when one has been written.
    var quiz: URL?
    /// Three open questions written at analysis time (ideas/open_questions.md): the cheap preview of Ideas.
    var openQuestions: URL?
    /// Folders of optional stretch exercises: listed and runnable, but never counted or offered as "next".
    var stretch: Set<String> = []

    var id: String { kind.rawValue + "/" + slug }
    /// Its concept map, animations and exercises have been built.
    var isLearned: Bool { conceptGraph != nil }
    var pdf: URL? { hasPDF ? directory.appendingPathComponent("paper.pdf") : nil }
    /// The exercises that count toward finishing the paper.
    var required: [URL] { exercises.filter { !stretch.contains($0.lastPathComponent) } }
    var passedExercises: Int { required.filter { progress[$0.lastPathComponent]?.status == .passed }.count }
    /// The first exercise not passed yet: where "continue" goes.
    var nextExercise: URL? { required.first { progress[$0.lastPathComponent]?.status != .passed } }

    /// The skill marks a stretch exercise by ending its README's title with "(stretch, optional)".
    static func isStretch(readme text: String) -> Bool {
        guard let title = text.components(separatedBy: "\n").first(where: { $0.hasPrefix("# ") }) else { return false }
        return title.trimmingCharacters(in: .whitespaces).hasSuffix("(stretch, optional)")
    }

    var status: String {
        if downloading { return "downloading…" }
        if kind == .caseStudy && !isLearned { return "not built yet" }
        if !isLearned { return hasPDF || source != nil ? "not studied yet" : "no paper file" }
        var parts = ["concept map"]
        if !animations.isEmpty { parts.append("\(animations.count) animation\(animations.count == 1 ? "" : "s")") }
        if !exercises.isEmpty { parts.append("\(exercises.count) exercise\(exercises.count == 1 ? "" : "s")") }
        if ideas != nil { parts.append("ideas") }
        return parts.joined(separator: " · ")
    }
}

/// One exercise's state, shared with the tutor: both the app and the skill write progress.json.
struct ExerciseProgress: Codable, Hashable {
    enum Status: String, Codable { case started, failed, passed }
    var status: Status
    var updated: String
    var runs: Int
    var hints: Int

    init(status: Status = .started, updated: String = ISO8601DateFormatter.utc.string(from: Date()), runs: Int = 0, hints: Int = 0) {
        self.status = status
        self.updated = updated
        self.runs = runs
        self.hints = hints
    }

    // The tutor may write only some of the fields; the rest default.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        status = (try? c.decode(Status.self, forKey: .status)) ?? .started
        updated = (try? c.decode(String.self, forKey: .updated)) ?? ""
        runs = (try? c.decode(Int.self, forKey: .runs)) ?? 0
        hints = (try? c.decode(Int.self, forKey: .hints)) ?? 0
    }
}

enum ProgressFile {
    static func url(in paper: URL) -> URL { paper.appendingPathComponent("progress.json") }

    static func read(in paper: URL) -> [String: ExerciseProgress] {
        guard let data = try? Data(contentsOf: url(in: paper)),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let exercises = root["exercises"],
              let inner = try? JSONSerialization.data(withJSONObject: exercises),
              let decoded = try? JSONDecoder().decode([String: ExerciseProgress].self, from: inner) else { return [:] }
        return decoded
    }

    /// Changes one exercise's entry and leaves every other key in the file as it was.
    static func update(in paper: URL, exercise: String, _ change: (inout ExerciseProgress) -> Void) {
        var root = (try? Data(contentsOf: url(in: paper)))
            .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        var exercises = root["exercises"] as? [String: Any] ?? [:]
        var entry = read(in: paper)[exercise] ?? ExerciseProgress()
        change(&entry)
        entry.updated = ISO8601DateFormatter.utc.string(from: Date())
        exercises[exercise] = ["status": entry.status.rawValue, "updated": entry.updated, "runs": entry.runs, "hints": entry.hints]
        root["exercises"] = exercises
        guard let data = try? JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys]) else { return }
        try? data.write(to: url(in: paper), options: .atomic)
    }
}

@MainActor
final class Library: ObservableObject {
    @Published private(set) var papers: [Paper] = []
    @Published var root: URL
    /// Folders whose paper is being downloaded right now.
    @Published private(set) var downloading: Set<String> = []
    /// Goes up whenever a file in the library changes on disk, so open pages can reload what they show.
    @Published private(set) var revision = 0
    @Published private(set) var projects: [WritingProject] = []
    private var watcher: FolderWatcher?

    /// The skill's downloader, from the install step's link in ~/.claude/skills.
    var fetchScript: URL {
        AppPaths.script("fetch_paper.py")
    }

    enum FetchResult {
        case added(Paper)
        case failed(String)
    }

    private let fm = FileManager.default

    init() {
        root = AppPaths.home.appendingPathComponent("papers")
        try? fm.createDirectory(at: root, withIntermediateDirectories: true)
        refresh()
        // Anything that changes in the library (the assistant writing a file, an edit in another editor) shows up
        // without a Refresh. The app's own rendered pages (.rp-*) are ignored, or showing a page would count as a
        // change to it.
        watcher = FolderWatcher(AppPaths.home) { [weak self] paths in
            guard paths.contains(where: { !URL(fileURLWithPath: $0).lastPathComponent.hasPrefix(".rp-") }) else { return }
            // FSEvents delivers on the main queue (see FolderWatcher).
            MainActor.assumeIsolated {
                self?.refresh()
                self?.revision += 1
            }
        }
    }

    var knowledgeGraph: URL { AppPaths.knowledgeGraph }

    /// Case studies of real incidents, next to the papers folder.
    var caseStudiesRoot: URL {
        root.deletingLastPathComponent().appendingPathComponent("case-studies")
    }

    func refresh() {
        let list = { (folder: URL) in (try? self.fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey])) ?? [] }
        let all = list(root).compactMap { load($0) } + list(caseStudiesRoot).compactMap { load($0, kind: .caseStudy) }
        let sorted = all.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        // Publish only a real change, so an unrelated file event doesn't redraw every view.
        if sorted != papers { papers = sorted }
        let found = WritingProject.all()
        if found != projects { projects = found }
    }

    private func load(_ dir: URL, kind: Paper.Kind = .paper) -> Paper? {
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: dir.path, isDirectory: &isDir), isDir.boolValue,
              !dir.lastPathComponent.hasPrefix(".") else { return nil }
        let graph = dir.appendingPathComponent("concept_graph.md")
        let hasGraph = fm.fileExists(atPath: graph.path)
        let animations = (try? fm.contentsOfDirectory(at: dir.appendingPathComponent("animations"),
                                                      includingPropertiesForKeys: nil))?
            .filter { $0.pathExtension == "html" && !$0.lastPathComponent.hasPrefix("_") }
            .sorted { $0.lastPathComponent < $1.lastPathComponent } ?? []
        let exercises = (try? fm.contentsOfDirectory(at: dir.appendingPathComponent("exercises"),
                                                     includingPropertiesForKeys: nil))?
            .filter { $0.hasDirectoryPath && !$0.lastPathComponent.hasPrefix("_") }
            .sorted { $0.lastPathComponent < $1.lastPathComponent } ?? []
        let ideas = dir.appendingPathComponent("ideas/ideas.md")
        // .source holds what was typed; .arxiv is the older form, from before any link or title was accepted.
        let source = [".source", ".arxiv"].lazy
            .compactMap { try? String(contentsOf: dir.appendingPathComponent($0), encoding: .utf8) }
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.first
        let sourceJSON = (try? Data(contentsOf: dir.appendingPathComponent("source.json")))
            .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        let downloaded = sourceJSON["title"] as? String
        let origin = (sourceJSON["arxiv"] as? String).map { "arXiv " + $0 }
            ?? (sourceJSON["doi"] as? String).map { "DOI " + $0 }
            ?? (source.flatMap { Self.arxivID(from: $0) }).map { "arXiv " + $0 }

        return Paper(
            slug: dir.lastPathComponent,
            title: title(graph: hasGraph ? graph : nil, slug: dir.lastPathComponent, downloaded: downloaded, source: source),
            directory: dir,
            hasPDF: fm.fileExists(atPath: dir.appendingPathComponent("paper.pdf").path),
            conceptGraph: hasGraph ? graph : nil,
            animations: animations,
            exercises: exercises,
            ideas: fm.fileExists(atPath: ideas.path) ? ideas : nil,
            source: source,
            downloading: downloading.contains(dir.lastPathComponent),
            kind: kind,
            sources: fm.fileExists(atPath: dir.appendingPathComponent("sources.md").path)
                ? dir.appendingPathComponent("sources.md") : nil,
            origin: origin,
            progress: ProgressFile.read(in: dir),
            quiz: fm.fileExists(atPath: dir.appendingPathComponent("quiz/questions.json").path)
                ? dir.appendingPathComponent("quiz/questions.json") : nil,
            openQuestions: fm.fileExists(atPath: dir.appendingPathComponent("ideas/open_questions.md").path)
                ? dir.appendingPathComponent("ideas/open_questions.md") : nil,
            stretch: Set(exercises.filter { folder in
                (try? String(contentsOf: folder.appendingPathComponent("README.md"), encoding: .utf8)).map(Paper.isStretch(readme:)) ?? false
            }.map(\.lastPathComponent))
        )
    }

    /// The concept graph's first heading is the paper's real title; then the downloaded paper's; then what was typed.
    private func title(graph: URL?, slug: String, downloaded: String?, source: String?) -> String {
        if let graph, let text = try? String(contentsOf: graph, encoding: .utf8),
           let heading = text.split(separator: "\n").first(where: { $0.hasPrefix("# ") }) {
            var name = heading.dropFirst(2).trimmingCharacters(in: .whitespaces)
            for suffix in [": concept graph", " concept graph"] where name.lowercased().hasSuffix(suffix) {
                name = String(name.dropLast(suffix.count))
            }
            return name
        }
        if let downloaded, !downloaded.isEmpty { return downloaded }
        if let source { return Self.arxivID(from: source).map { "arXiv " + $0 } ?? source }
        return slug.replacingOccurrences(of: "-", with: " ").capitalized
    }

    // MARK: - adding papers

    /// A folder name for `name`: lowercase words joined by hyphens, at most 60 characters, cut between words
    /// (a cut in the middle of one gave folders like "…models-with-longte").
    nonisolated static func baseSlug(_ name: String, limit: Int = 60) -> String {
        let hyphens = CharacterSet(charactersIn: "-")
        let full = name.lowercased()
            .replacingOccurrences(of: "[^a-z0-9]+", with: "-", options: .regularExpression)
            .trimmingCharacters(in: hyphens)
        guard full.count > limit else { return full }
        let cut = full.prefix(limit)
        // Already between words if the next character is a hyphen.
        if full[full.index(full.startIndex, offsetBy: limit)] == "-" {
            return cut.trimmingCharacters(in: hyphens)
        }
        // Otherwise drop the partial last word, unless that is most of the name (one very long word).
        if let last = cut.lastIndex(of: "-"), cut.distance(from: cut.startIndex, to: last) >= limit / 3 {
            return String(cut[..<last]).trimmingCharacters(in: hyphens)
        }
        return String(cut)
    }

    /// `baseSlug`, made unique among the folders that already exist.
    func slug(from name: String) -> String {
        let trimmed = Self.baseSlug(name)
        var candidate = trimmed.isEmpty ? "paper" : trimmed
        var n = 2
        while fm.fileExists(atPath: root.appendingPathComponent(candidate).path) {
            candidate = "\(trimmed)-\(n)"
            n += 1
        }
        return candidate
    }

    @discardableResult
    func addPDF(at url: URL) throws -> Paper {
        let name = url.deletingPathExtension().lastPathComponent
        let dir = root.appendingPathComponent(slug(from: name))
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        try fm.copyItem(at: url, to: dir.appendingPathComponent("paper.pdf"))
        refresh()
        return paper(in: dir)
    }

    /// The paper in folder `dir`, matched by name (a listed folder's URL ends in "/", so URLs don't compare equal),
    /// or a placeholder if it isn't listed yet.
    private func paper(in dir: URL) -> Paper {
        papers.first { $0.kind == .paper && $0.slug == dir.lastPathComponent } ?? Paper(
            slug: dir.lastPathComponent, title: dir.lastPathComponent, directory: dir,
            hasPDF: fm.fileExists(atPath: dir.appendingPathComponent("paper.pdf").path), conceptGraph: nil,
            animations: [], exercises: [], ideas: nil)
    }

    /// Adds a paper from anything that identifies it: an arXiv ID or link, a DOI, a link to its page, or its title.
    /// The folder appears at once (as "downloading…"); `done` gets the paper once the skill's downloader has fetched
    /// an open-access copy, or the downloader's explanation when it couldn't (no open copy, or several papers
    /// matched a title), in which case the folder is removed again.
    func addReference(_ raw: String, done: @escaping (FetchResult) -> Void) throws -> Paper {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = Self.arxivID(from: text).map { "arxiv-" + $0 } ?? text
        let dir = root.appendingPathComponent(slug(from: name))
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        try text.write(to: dir.appendingPathComponent(".source"), atomically: true, encoding: .utf8)
        guard fm.fileExists(atPath: fetchScript.path) else {
            // No downloader installed: the skill fetches the paper itself when it is studied.
            refresh()
            done(.added(paper(in: dir)))
            return paper(in: dir)
        }
        downloading.insert(dir.lastPathComponent)
        refresh()
        runFetch(text, into: dir) { [weak self] status, output in
            guard let self else { return }
            self.downloading.remove(dir.lastPathComponent)
            if status == 0 {
                done(.added(self.settle(dir)))
            } else {
                try? self.fm.removeItem(at: dir)
                self.refresh()
                done(.failed(Self.explanation(output, status: status)))
            }
        }
        return paper(in: dir)
    }

    /// After a download: rename the folder after the paper's real title (when it was named after an ID or link).
    private func settle(_ dir: URL) -> Paper {
        refresh()
        let paper = paper(in: dir)
        // Already named after the title (the learner typed it): leave it.
        guard !dir.lastPathComponent.hasPrefix(Self.baseSlug(paper.title)) else { return paper }
        let target = root.appendingPathComponent(slug(from: paper.title))
        guard (try? fm.moveItem(at: dir, to: target)) != nil else { return paper }
        refresh()
        return self.paper(in: target)
    }

    private func runFetch(_ text: String, into dir: URL, done: @escaping (Int32, String) -> Void) {
        // A login shell, so python3 is the same one Terminal finds.
        let quote = { (s: String) in "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/zsh")
        task.arguments = ["-lc", "exec python3 " + [fetchScript.path, text, "--out", dir.appendingPathComponent("paper.pdf").path]
            .map(quote).joined(separator: " ")]
        let pipe = Pipe()
        task.standardOutput = pipe
        task.standardError = pipe
        task.standardInput = FileHandle.nullDevice
        task.terminationHandler = { finished in
            let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            let status = finished.terminationStatus
            DispatchQueue.main.async { done(status, output) }
        }
        do {
            try task.run()
        } catch {
            DispatchQueue.main.async { done(-1, "Could not run python3: \(error.localizedDescription)") }
        }
    }

    /// The part of the downloader's report worth showing: candidates for an ambiguous title, otherwise the verdict
    /// and what was tried.
    static func explanation(_ output: String, status: Int32) -> String {
        let lines = output.split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
            .filter { !$0.hasPrefix("Looking up") }
        if status == 4, let start = lines.firstIndex(where: { $0.contains("doesn't pick out one paper") }) {
            return lines[start...].joined(separator: "\n")
        }
        return lines.suffix(12).joined(separator: "\n")
    }

    nonisolated static func arxivID(from text: String) -> String? {
        let patterns = [#"arxiv\.org/(?:abs|pdf)/([\w.\-/]+?)(?:v\d+)?(?:\.pdf)?$"#,
                        #"arxiv[:\s]+([\w.\-/]+)"#,
                        #"^\s*(\d{4}\.\d{4,5})(?:v\d+)?\s*$"#,
                        #"^\s*([a-z\-]+/\d{7})(?:v\d+)?\s*$"#]
        for pattern in patterns {
            if let match = text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) {
                let hit = String(text[match])
                if let inner = hit.range(of: #"([\w.\-]+/\d{7}|\d{4}\.\d{4,5})"#, options: .regularExpression) {
                    return String(hit[inner])
                }
            }
        }
        return nil
    }

    func delete(_ paper: Paper) throws {
        try fm.trashItem(at: paper.directory, resultingItemURL: nil)
        refresh()
    }

    // MARK: - knowledge graph

    /// Records a paper's concepts in the knowledge graph as "seen" (analyzed, not yet practiced), with the skill's
    /// own script, so the graph exists from the first analysis instead of only after tutoring.
    private var topicWrites: [String] = []

    func seedKnowledgeGraph(for directory: URL, done: ((Bool, String) -> Void)? = nil) {
        let script = AppPaths.script("knowledge_graph.py")
        guard fm.fileExists(atPath: script.path),
              fm.fileExists(atPath: directory.appendingPathComponent("concept_graph.md").path) else {
            done?(false, "The knowledge graph script isn't installed (\(script.path)).")
            return
        }
        let command = "exec python3 " + [script.path, "seed", directory.path, "--graph", knowledgeGraph.path]
            .map(Shell.quote).joined(separator: " ")
        Shell.run(command) { status, output in done?(status == 0, output) }
    }

    /// Seeds every analyzed paper and case study that the graph doesn't list yet, one after another.
    func seedMissingPapers(done: ((String?) -> Void)? = nil) {
        let graph = (try? String(contentsOf: knowledgeGraph, encoding: .utf8)) ?? ""
        // The graph writes paths percent-encoded (a folder name may have spaces).
        func listed(_ directory: URL) -> Bool {
            graph.contains(directory.path)
                || graph.contains(directory.path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? directory.path)
        }
        let fresh = papers.filter { $0.isLearned && !listed($0.directory) }
        var pending = fresh.map(\.directory)
        var problem: String?
        func next() {
            guard !pending.isEmpty else {
                // A paper seeded only now may already have exercises passed (in the app or with the tutor).
                for paper in fresh { recordPassedExercises(of: paper) }
                done?(problem)
                return
            }
            seedKnowledgeGraph(for: pending.removeFirst()) { ok, output in
                if !ok && problem == nil { problem = output.trimmingCharacters(in: .whitespacesAndNewlines) }
                next()
            }
        }
        next()
    }

    /// Marks as learned the topics of every exercise this paper's progress file says was passed.
    func recordPassedExercises(of paper: Paper) {
        let passed = paper.progress.filter { $0.value.status == .passed }.keys.sorted()
        guard !passed.isEmpty, let file = paper.conceptGraph,
              let graph = try? String(contentsOf: file, encoding: .utf8) else { return }
        for exercise in passed {
            setTopics(ConceptEntry.concepts(forExercise: exercise, in: graph), status: "learned",
                      evidence: "exercise \(exercise.prefix(2)) passed", paper: paper.directory)
        }
    }

    /// Moves topics forward in the knowledge graph (the script never moves one backward). One command for all of
    /// them, run in order: two writers at once would each read the old file and one change would be lost.
    func setTopics(_ ids: [String], status: String, evidence: String, paper directory: URL) {
        let script = AppPaths.script("knowledge_graph.py")
        guard !ids.isEmpty, fm.fileExists(atPath: script.path) else { return }
        let command = ids.map { id in
            "python3 " + [script.path, "set", id, status, "--evidence", evidence,
                          "--paper-dir", directory.path, "--graph", knowledgeGraph.path]
                .map(Shell.quote).joined(separator: " ")
        }.joined(separator: " && ")
        topicWrites.append(command)
        if topicWrites.count == 1 { runNextTopicWrite() }
    }

    private func runNextTopicWrite() {
        guard let command = topicWrites.first else { return }
        Shell.run(command) { [weak self] status, output in
            if status != 0 { NSLog("knowledge graph update failed (%d): %@", status, output) }
            self?.topicWrites.removeFirst()
            self?.refresh()
            self?.runNextTopicWrite()
        }
    }
}

/// Watches a folder and everything under it (FSEvents), reporting the paths that changed about half a second
/// after they do.
final class FolderWatcher {
    private var stream: FSEventStreamRef?
    private let handler: ([String]) -> Void

    init(_ folder: URL, handler: @escaping ([String]) -> Void) {
        self.handler = handler
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(),
                                           retain: nil, release: nil, copyDescription: nil)
        let callback: FSEventStreamCallback = { _, info, count, paths, _, _ in
            guard let info else { return }
            let watcher = Unmanaged<FolderWatcher>.fromOpaque(info).takeUnretainedValue()
            let list = (unsafeBitCast(paths, to: NSArray.self) as? [String]) ?? []
            watcher.handler(Array(list.prefix(count)))
        }
        let flags = UInt32(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagNoDefer)
        guard let stream = FSEventStreamCreate(nil, callback, &context, [folder.path] as CFArray,
                                               FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.5, flags) else { return }
        self.stream = stream
        FSEventStreamSetDispatchQueue(stream, .main)
        FSEventStreamStart(stream)
    }

    deinit {
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
    }
}
