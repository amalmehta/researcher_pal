import XCTest
@testable import ResearcherPal

/// A throwaway folder for a test, removed afterwards.
func scratchFolder(_ test: XCTestCase) -> URL {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("rp-tests-" + UUID().uuidString, isDirectory: true)
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    test.addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
    return folder
}

/// A paper with `count` coded exercises, each with an untouched impl.py.
func makePaper(in root: URL, slug: String = "demo", exercises count: Int = 2, progress: [String: ExerciseProgress] = [:]) -> Paper {
    let directory = root.appendingPathComponent(slug, isDirectory: true)
    var folders: [URL] = []
    for index in 1...max(count, 1) where count > 0 {
        let folder = directory.appendingPathComponent("exercises/0\(index)_step", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? "# 0\(index) · Step \(index)\n".write(to: folder.appendingPathComponent("README.md"), atomically: true, encoding: .utf8)
        try? "def f():\n    raise NotImplementedError\n".write(to: folder.appendingPathComponent("impl.py"), atomically: true, encoding: .utf8)
        try? "def test_f():\n    pass\n".write(to: folder.appendingPathComponent("test_impl.py"), atomically: true, encoding: .utf8)
        folders.append(folder)
    }
    let graph = directory.appendingPathComponent("concept_graph.md")
    try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    try? "# Demo paper: concept graph\n\n## Summary\n\nA demo.\n\n### softmax: Softmax\n\nTurns scores into a distribution over tokens.\n".write(to: graph, atomically: true, encoding: .utf8)
    return Paper(slug: slug, title: "Demo paper", directory: directory, hasPDF: false, conceptGraph: graph,
                 animations: [], exercises: folders, ideas: nil, progress: progress)
}

final class ScriptLocationTests: XCTestCase {
    private let installed = URL(fileURLWithPath: "/home/me/.claude/skills")
    private let bundled = URL(fileURLWithPath: "/Applications/RP.app/Contents/Resources/skills")

    func testTheBundledCopyIsUsedWhenItHasTheScript() {
        let url = AppPaths.script("knowledge_graph.py", skill: "researcher-pal", installed: installed, bundled: bundled) { _ in true }
        XCTAssertEqual(url.path, "/Applications/RP.app/Contents/Resources/skills/researcher-pal/scripts/knowledge_graph.py")
    }

    func testTheInstalledCopyIsUsedWhenTheBundleLacksIt() {
        let url = AppPaths.script("new.py", skill: "researcher-pal", installed: installed, bundled: bundled) { _ in false }
        XCTAssertEqual(url.path, "/home/me/.claude/skills/researcher-pal/scripts/new.py")
        let none = AppPaths.script("new.py", skill: "paper-writer", installed: installed, bundled: nil) { _ in true }
        XCTAssertEqual(none.path, "/home/me/.claude/skills/paper-writer/scripts/new.py")
    }

    func testALinkIntoDesktopIsRecognisedWithoutReadingIt() throws {
        let home = scratchFolder(self).resolvingSymlinksInPath()
        let checkout = home.appendingPathComponent("Desktop/work/skills/researcher-pal", isDirectory: true)
        try FileManager.default.createDirectory(at: checkout, withIntermediateDirectories: true)
        let link = home.appendingPathComponent(".claude/skills/researcher-pal")
        try FileManager.default.createDirectory(at: link.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: checkout)
        XCTAssertEqual(AppPaths.protectedFolder(holding: link, home: home), "Desktop")
        let elsewhere = home.appendingPathComponent("code/skills/researcher-pal", isDirectory: true)
        try FileManager.default.createDirectory(at: elsewhere, withIntermediateDirectories: true)
        XCTAssertNil(AppPaths.protectedFolder(holding: elsewhere, home: home))
        // A folder merely named like one isn't it.
        XCTAssertNil(AppPaths.protectedFolder(holding: home.appendingPathComponent("Desktop-old/x"), home: home))
    }
}

final class SpendingTests: XCTestCase {
    func testCostsAddUpByMonth() {
        var ledger: [String: MonthSpend] = [:]
        ledger = Spending.adding(1.25, on: "2026-12-30", to: ledger)
        ledger = Spending.adding(0.75, on: "2026-12-31", to: ledger)
        ledger = Spending.adding(2, on: "2027-01-01", to: ledger)
        XCTAssertEqual(ledger["2026-12"], MonthSpend(usd: 2.0, runs: 2))
        XCTAssertEqual(ledger["2027-01"], MonthSpend(usd: 2.0, runs: 1))
        XCTAssertEqual(Spending.summary(ledger, today: "2026-12-31"), "$2.00 this month over 2 runs")
        XCTAssertEqual(Spending.summary(ledger, today: "2027-01-15"), "$2.00 this month over 1 run")
        XCTAssertNil(Spending.summary(ledger, today: "2027-02-01"))
    }

    func testARunThatCostNothingIsNotCounted() {
        XCTAssertTrue(Spending.adding(0, on: "2027-01-01", to: [:]).isEmpty)
    }

    func testDurations() {
        XCTAssertEqual(Spending.duration(42), "42 s")
        XCTAssertEqual(Spending.duration(540), "9 min")
    }
}

final class ReviewQuestionTests: XCTestCase {
    func testQuestionsAreReadAndBlankOnesDropped() {
        let json = #"{"questions":[{"topic":"softmax","question":"What does softmax return?","answer":"A distribution."},{"topic":"x","question":"  ","answer":""}]}"#
        let parsed = ReviewQuestions.parse(Data(json.utf8))
        XCTAssertEqual(parsed, [ReviewQuestion(topic: "softmax", question: "What does softmax return?", answer: "A distribution.")])
        XCTAssertTrue(ReviewQuestions.parse(Data("not json".utf8)).isEmpty)
    }

    func testACardUsesThePapersQuestionAndShowsTheAnswerOnlyWhenRevealed() throws {
        let root = scratchFolder(self)
        let paper = makePaper(in: root)
        try FileManager.default.createDirectory(at: paper.directory.appendingPathComponent("review"), withIntermediateDirectories: true)
        try #"{"questions":[{"topic":"softmax","question":"What does softmax return?","answer":"A distribution over tokens."}]}"#
            .write(to: ReviewQuestions.url(in: paper.directory), atomically: true, encoding: .utf8)
        let topic = Topic(id: "softmax", label: "Softmax", status: .learned, field: "ML",
                          papers: [.init(title: "Demo paper", file: paper.conceptGraph, anchor: nil)], evidence: "", updated: "")
        let card = try XCTUnwrap(ReviewView.Card(topic: topic))
        XCTAssertEqual(card.question, "What does softmax return?")
        let closed = ReviewView.page(card, revealed: false, typed: "my guess")
        XCTAssertFalse(closed.contains("A distribution over tokens."))
        XCTAssertFalse(closed.contains("Turns scores"))
        let open = ReviewView.page(card, revealed: true, typed: "my guess")
        XCTAssertTrue(open.contains("## What you wrote\n\n> my guess"))
        XCTAssertTrue(open.contains("## The answer\n\nA distribution over tokens."))
        XCTAssertTrue(open.contains("Turns scores into a distribution"))
    }

    func testWithoutAQuestionsFileTheCardStillWorks() throws {
        let paper = makePaper(in: scratchFolder(self))
        let topic = Topic(id: "softmax", label: "Softmax", status: .learned, field: "ML",
                          papers: [.init(title: "Demo paper", file: paper.conceptGraph, anchor: nil)], evidence: "", updated: "")
        let card = try XCTUnwrap(ReviewView.Card(topic: topic))
        XCTAssertNil(card.answer)
        XCTAssertTrue(card.question.contains("Softmax"))
    }
}

final class ExerciseRedoTests: XCTestCase {
    func testTheStarterIsKeptOnlyForAnUntouchedExercise() {
        let paper = makePaper(in: scratchFolder(self))
        ExerciseRedo.keepStarter(of: paper.exercises[0], untouched: true)
        ExerciseRedo.keepStarter(of: paper.exercises[1], untouched: false)
        XCTAssertTrue(ExerciseRedo.hasStarter(paper.exercises[0]))
        XCTAssertFalse(ExerciseRedo.hasStarter(paper.exercises[1]))
        // The copies don't show up as files to edit or as tests.
        XCTAssertEqual(ExerciseFiles.editable(in: paper.exercises[0]).map(\.lastPathComponent), ["impl.py"])
    }

    func testARedoSetsTheWorkAsideAndGivingUpPutsItBack() throws {
        let paper = makePaper(in: scratchFolder(self))
        let exercise = paper.exercises[0], impl = exercise.appendingPathComponent("impl.py")
        let starter = try String(contentsOf: impl, encoding: .utf8)
        ExerciseRedo.keepStarter(of: exercise, untouched: true)
        try "def f():\n    return 42\n".write(to: impl, atomically: true, encoding: .utf8)

        XCTAssertTrue(ExerciseRedo.begin(exercise, now: Date(timeIntervalSince1970: 1_800_000_000)))
        XCTAssertTrue(ExerciseRedo.isActive(exercise))
        XCTAssertEqual(try String(contentsOf: impl, encoding: .utf8), starter)
        XCTAssertFalse(ExerciseRedo.begin(exercise), "a second redo can't start over the first")

        XCTAssertTrue(ExerciseRedo.restore(exercise))
        XCTAssertFalse(ExerciseRedo.isActive(exercise))
        XCTAssertEqual(try String(contentsOf: impl, encoding: .utf8), "def f():\n    return 42\n")
    }

    func testThereIsNoRedoWithoutACleanCopy() throws {
        let paper = makePaper(in: scratchFolder(self))
        let impl = paper.exercises[0].appendingPathComponent("impl.py")
        try "mine".write(to: impl, atomically: true, encoding: .utf8)
        XCTAssertFalse(ExerciseRedo.begin(paper.exercises[0]))
        XCTAssertEqual(try String(contentsOf: impl, encoding: .utf8), "mine")
    }

    func testTheGapGrowsAfterEachPassAndShrinksAfterGivingUp() {
        let first = ExerciseRedo.next(after: nil, passed: true, today: "2027-01-01")
        XCTAssertEqual(first, ReviewState(due: "2027-01-22", intervalDays: 21, reviews: 0))
        let second = ExerciseRedo.next(after: first, passed: true, today: "2027-01-22")
        XCTAssertEqual(second.intervalDays, 53)
        XCTAssertEqual(second.reviews, 1)
        let gaveUp = ExerciseRedo.next(after: second, passed: false, today: "2027-03-16")
        XCTAssertEqual(gaveUp.due, "2027-03-23")
        var state = second
        for _ in 0..<6 { state = ExerciseRedo.next(after: state, passed: true, today: "2027-01-01") }
        XCTAssertEqual(state.intervalDays, 180)
    }

    func testOnlyPassedExercisesWithACleanCopyComeDue() {
        let root = scratchFolder(self)
        let passed = ExerciseProgress(status: .passed)
        var paper = makePaper(in: root, progress: ["01_step": passed, "02_step": passed])
        ExerciseRedo.keepStarter(of: paper.exercises[0], untouched: true)
        let states = [ExerciseRedo.key(paper: paper, exercise: "01_step"): ReviewState(due: "2027-01-01", intervalDays: 21, reviews: 0),
                      ExerciseRedo.key(paper: paper, exercise: "02_step"): ReviewState(due: "2027-01-01", intervalDays: 21, reviews: 0)]
        XCTAssertEqual(ExerciseRedo.due(papers: [paper], states: states, today: "2027-01-02").map(\.exercise.lastPathComponent), ["01_step"])
        XCTAssertTrue(ExerciseRedo.due(papers: [paper], states: states, today: "2026-12-31").isEmpty)
        paper.progress["01_step"] = ExerciseProgress(status: .failed)
        XCTAssertTrue(ExerciseRedo.due(papers: [paper], states: states, today: "2027-01-02").isEmpty)
    }
}

final class TodayTests: XCTestCase {
    func testThePlanSortsPapersByWhatTheyNeed() {
        let root = scratchFolder(self)
        let started = makePaper(in: root, slug: "started", progress: ["01_step": ExerciseProgress(status: .passed, updated: "2027-01-01T00:00:00Z")])
        let fresh = makePaper(in: root, slug: "fresh")
        let done = makePaper(in: root, slug: "done", progress: ["01_step": ExerciseProgress(status: .passed), "02_step": ExerciseProgress(status: .passed)])
        let raw = Paper(slug: "raw", title: "Raw", directory: root.appendingPathComponent("raw"), hasPDF: true, conceptGraph: nil,
                        animations: [], exercises: [], ideas: nil)
        let plan = TodayView.Plan.make(papers: [done, raw, fresh, started], dueTopics: 3, states: [:], today: "2027-01-01")
        XCTAssertEqual(plan.dueTopics, 3)
        XCTAssertEqual(plan.inProgress.map(\.slug), ["started"])
        XCTAssertEqual(plan.notStarted.map(\.slug), ["fresh"])
        XCTAssertEqual(plan.notAnalyzed.map(\.slug), ["raw"])
        XCTAssertTrue(plan.redo.isEmpty)
        XCTAssertFalse(plan.isEmpty)
        XCTAssertTrue(TodayView.Plan.make(papers: [done], dueTopics: 0, states: [:], today: "2027-01-01").isEmpty)
    }
}

final class SearchTests: XCTestCase {
    func testEveryWordMustBeOnTheLineWhateverTheCase() {
        XCTAssertTrue(LibrarySearch.matches("Scaled Dot-Product Attention", words: ["attention", "scaled"]))
        XCTAssertFalse(LibrarySearch.matches("Scaled Dot-Product Attention", words: ["attention", "softmax"]))
    }

    func testHitsSayWhichTabAndAreCappedPerPaper() throws {
        let root = scratchFolder(self)
        let paper = makePaper(in: root)
        try (0..<30).map { "- softmax line \($0)" }.joined(separator: "\n")
            .write(to: paper.exercises[1].appendingPathComponent("README.md"), atomically: true, encoding: .utf8)
        let hits = LibrarySearch.search("SOFTMAX", in: [paper], perPaper: 5)
        XCTAssertEqual(hits.count, 5)
        XCTAssertEqual(hits[0].place, "Concept map")
        XCTAssertEqual(hits[0].destination, PaperDestination(tab: .map))
        XCTAssertEqual(hits[0].line, "softmax: Softmax")
        XCTAssertEqual(hits.last?.destination, PaperDestination(tab: .exercises, exercise: paper.exercises[1]))
        XCTAssertTrue(LibrarySearch.search("   ", in: [paper]).isEmpty)
        XCTAssertTrue(LibrarySearch.search("zebra", in: [paper]).isEmpty)
    }

    func testLinesAreShownAsPlainText() {
        XCTAssertEqual(LibrarySearch.tidy("### softmax: **Softmax** and [the paper](paper.pdf)"), "softmax: Softmax and the paper")
        XCTAssertEqual(LibrarySearch.tidy("| `d_k` | key size |"), "d_k | key size |")
        XCTAssertEqual(LibrarySearch.tidy(String(repeating: "a", count: 300)).count, 221)
    }
}

final class UpkeepTests: XCTestCase {
    func testMissingPartsAreReadFromTheCheckersOutputAndNamed() {
        let parts = PaperUpkeep.missingParts(fromJSON: "a warning first\n{\"missing\": [\"quiz\", \"review_questions\", \"fields\"]}\n")
        XCTAssertEqual(parts, ["quiz", "review_questions", "fields"])
        XCTAssertEqual(PaperUpkeep.sentence(parts), "a quiz, review questions and fields for the knowledge graph")
        XCTAssertEqual(PaperUpkeep.sentence(["stretch"]), "a stretch exercise")
        XCTAssertTrue(PaperUpkeep.missingParts(fromJSON: "Traceback…").isEmpty)
    }

    func testPrerequisitesAreReadWithThePapersThatCoverThem() {
        let json = #"{"paper":"demo","missing":[{"id":"softmax","title":"Softmax","status":"seen","covered_by":[{"paper":"attention","title":"Attention Is All You Need"}]},{"id":"bleu","title":"BLEU"}]}"#
        let found = PaperUpkeep.prerequisites(fromJSON: json)
        XCTAssertEqual(found.map(\.id), ["softmax", "bleu"])
        XCTAssertEqual(found[0].covers.map(\.title), ["Attention Is All You Need"])
        XCTAssertTrue(found[1].covers.isEmpty)
    }
}

final class ComparisonTests: XCTestCase {
    func testAPairHasOneFolderWhicheverPaperCameFirst() {
        XCTAssertEqual(Comparison.folderName("b-paper", "a-paper"), "a-paper__b-paper")
        XCTAssertEqual(Comparison.folderName("a-paper", "b-paper"), "a-paper__b-paper")
        XCTAssertLessThanOrEqual(Comparison.folderName(String(repeating: "x", count: 90), "y").count, 53)
    }

    func testItCountsAsWrittenOnceThePlaceholdersAreGone() throws {
        let folder = scratchFolder(self)
        let comparison = Comparison(directory: folder, title: "A vs B", first: folder, second: folder)
        XCTAssertFalse(comparison.isWritten)
        try "## What each claims\n\n\(Comparison.placeholder)\n".write(to: comparison.page, atomically: true, encoding: .utf8)
        XCTAssertFalse(comparison.isWritten)
        try "## What each claims\n\nA claims X (§2).\n".write(to: comparison.page, atomically: true, encoding: .utf8)
        XCTAssertTrue(comparison.isWritten)
        XCTAssertTrue(comparison.writePrompt.contains(comparison.page.path))
    }
}

final class ExplainBackTests: XCTestCase {
    func testConceptsComeFromTheMapsHeadings() {
        let graph = "# T\n\n### softmax: Softmax\n\ntext\n\n### Not an entry\n\n### d_k: Key size\n"
        let found = ExplainBackSheet.concepts(in: graph)
        XCTAssertEqual(found.map(\.id), ["softmax", "d_k"])
        XCTAssertEqual(found.map(\.name), ["Softmax", "Key size"])
    }

    func testThePromptQuotesTheExplanationAndForbidsEdits() {
        let prompt = ExplainBackSheet.prompt(directory: URL(fileURLWithPath: "/lib/papers/demo"), id: "softmax", name: "Softmax",
                                             explanation: "It normalises.\nSecond line.")
        XCTAssertTrue(prompt.contains("> It normalises.\n> Second line."))
        XCTAssertTrue(prompt.contains("`softmax`"))
        XCTAssertTrue(prompt.contains("don't edit any file"))
    }
}

final class ResumeTests: XCTestCase {
    @MainActor func testARunCutShortIsOfferedAgainAtTheNextLaunch() throws {
        let folder = scratchFolder(self)
        let saved = #"{"sessionID":"abc","items":[],"costUSD":0.5,"interrupted":"Analyze this paper"}"#
        try saved.write(to: folder.appendingPathComponent(".rp-session.json"), atomically: true, encoding: .utf8)
        let runner = ClaudeRunner(directory: folder)
        XCTAssertEqual(runner.interruptedLabel, "Analyze this paper")
        XCTAssertTrue(runner.canResume)
        runner.dismissInterruption()
        XCTAssertNil(ClaudeRunner(directory: folder).interruptedLabel)
    }

    @MainActor func testWithoutASavedConversationThereIsNothingToResume() throws {
        let folder = scratchFolder(self)
        try #"{"items":[],"costUSD":0,"interrupted":"Analyze this paper"}"#
            .write(to: folder.appendingPathComponent(".rp-session.json"), atomically: true, encoding: .utf8)
        let runner = ClaudeRunner(directory: folder)
        XCTAssertEqual(runner.interruptedLabel, "Analyze this paper")
        XCTAssertFalse(runner.canResume)
    }

    @MainActor func testAnOlderSessionFileStillLoads() throws {
        let folder = scratchFolder(self)
        try #"{"sessionID":"abc","items":[],"costUSD":1.5}"#.write(to: folder.appendingPathComponent(".rp-session.json"), atomically: true, encoding: .utf8)
        let runner = ClaudeRunner(directory: folder)
        XCTAssertNil(runner.interruptedLabel)
        XCTAssertEqual(runner.costUSD, 1.5)
    }
}

final class StretchTests: XCTestCase {
    func testAStretchExerciseIsRecognisedByItsTitle() {
        XCTAssertTrue(Paper.isStretch(readme: "# 13 · Gradients without scaling (stretch, optional)\n\ntext"))
        XCTAssertFalse(Paper.isStretch(readme: "# 12 · Final\n\nThis one is a (stretch, optional) mention."))
    }

    func testItIsNeitherCountedNorOfferedNext() {
        var paper = makePaper(in: scratchFolder(self), exercises: 3,
                              progress: ["01_step": ExerciseProgress(status: .passed), "02_step": ExerciseProgress(status: .passed)])
        paper.stretch = ["03_step"]
        XCTAssertEqual(paper.required.count, 2)
        XCTAssertEqual(paper.passedExercises, 2)
        XCTAssertNil(paper.nextExercise)
        XCTAssertTrue(TodayView.Plan.make(papers: [paper], dueTopics: 0, states: [:], today: "2027-01-01").isEmpty)
    }

    func testBuildingIsRefusedWhenCommandsAreOff() {
        XCTAssertFalse(PaperView.canBuild(commands: ClaudeRunner.CommandPolicy.never.rawValue))
        XCTAssertTrue(PaperView.canBuild(commands: ClaudeRunner.CommandPolicy.ask.rawValue))
        XCTAssertTrue(PaperView.canBuild(commands: ClaudeRunner.CommandPolicy.always.rawValue))
        XCTAssertTrue(PaperView.needsCommandsMessage.contains("Never"))
    }
}
