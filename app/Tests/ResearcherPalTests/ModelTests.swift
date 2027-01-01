import XCTest
@testable import ResearcherPal

final class SlugTests: XCTestCase {
    @MainActor func testShortNamesAreKeptWhole() {
        XCTAssertEqual(Library.baseSlug("Attention Is All You Need"), "attention-is-all-you-need")
        XCTAssertEqual(Library.baseSlug("  π0.6: a VLA!  "), "0-6-a-vla")
    }

    @MainActor func testLongNamesAreCutBetweenWords() {
        // The two folder names that were cut mid-word in the real library.
        let a = Library.baseSlug("DeepSeek LLM: Scaling Open-Source Language Models with Longtermism")
        XCTAssertEqual(a, "deepseek-llm-scaling-open-source-language-models-with")
        let b = Library.baseSlug("From Preferences to Principles: Rubric-Based Alignment for Graders")
        XCTAssertEqual(b, "from-preferences-to-principles-rubric-based-alignment-for")
        for slug in [a, b] {
            XCTAssertLessThanOrEqual(slug.count, 60)
            XCTAssertFalse(slug.hasSuffix("-"))
        }
    }

    @MainActor func testACutThatLandsOnAWordEndKeepsThatWord() {
        let name = String(repeating: "abcd ", count: 12) + "tail"      // words end at 4, 9, … 59
        XCTAssertEqual(Library.baseSlug(name, limit: 59).count, 59)
        XCTAssertTrue(Library.baseSlug(name, limit: 59).hasSuffix("abcd"))
    }

    @MainActor func testOneVeryLongWordIsCutRatherThanDropped() {
        XCTAssertEqual(Library.baseSlug(String(repeating: "x", count: 90)).count, 60)
    }
}

final class CitationTests: XCTestCase {
    func testReadsTheWaysAConceptMapCites() {
        XCTAssertEqual(Citation.targets(in: "§3.2.1, Eq. (1), Fig. 2"), [.section("3.2.1"), .equation("1"), .figure("2")])
        XCTAssertEqual(Citation.targets(in: "Table 3 and Algorithm 1, p. 7"), [.table("3"), .algorithm("1"), .page(7)])
        XCTAssertEqual(Citation.targets(in: "Appendix B.2; Eqs. (4)"), [.appendix("B.2"), .equation("4")])
        XCTAssertEqual(Citation.targets(in: "Section 5"), [.section("5")])
        XCTAssertTrue(Citation.targets(in: "the abstract").isEmpty)
    }

    private let pages = [
        "Attention Is All You Need\nAbstract\nThe dominant models ...",
        "3 Model Architecture\nMost competitive models ...\n3.2 Attention\nAn attention function ...\nFigure 2: (left) Scaled Dot-Product Attention.",
        "3.2.1 Scaled Dot-Product Attention\nWe call our particular attention ...\nAttention(Q, K, V) = softmax(QK^T / sqrt(dk)) V (1)\nThe two most commonly used ...",
        "5.3 Optimizer\nlrate = d^-0.5 min(step^-0.5, step warmup^-1.5) (3)\nTable 3: Variations on the Transformer architecture.",
    ]

    func testAnEquationIsFoundInsideItsSection() {
        let place = Citation.locate("§3.2.1, Eq. (1)", inPages: pages)
        XCTAssertEqual(place?.page, 2)
        let text = (pages[2] as NSString).substring(with: place!.range)
        XCTAssertEqual(text.trimmingCharacters(in: .whitespaces), "(1)")
    }

    func testASectionHeadingIsFoundAtALineStartOnly() {
        // "3.2" also appears inside "3.2.1"; the heading is the line that starts with it.
        let place = Citation.locate("§3.2", inPages: pages)
        XCTAssertEqual(place?.page, 1)
        XCTAssertTrue((pages[1] as NSString).substring(with: place!.range).hasPrefix("3.2 Attention"))
    }

    func testSomethingNamedFarFromItsSectionDoesNotWinOverTheSection() {
        let long = pages + ["filler", "filler", "6.2 Model Variations\nTable 9: far away."]
        XCTAssertEqual(Citation.locate("§3.2.1 (last paragraph), footnote 4; evidence in Table 9 rows (B)", inPages: long)?.page, 2)
    }

    func testFiguresAndTablesGoToTheirCaptions() {
        XCTAssertEqual(Citation.locate("Fig. 2", inPages: pages)?.page, 1)
        XCTAssertEqual(Citation.locate("Table 3", inPages: pages)?.page, 3)
    }

    func testAPageNumberIsUsedWhenNothingMoreSpecificIsNamed() {
        XCTAssertEqual(Citation.locate("p. 4", inPages: pages), Citation.Place(page: 3, range: NSRange(location: 0, length: 0)))
        XCTAssertNil(Citation.locate("p. 40", inPages: pages))
    }

    func testWhatIsNotThereIsNotFound() {
        XCTAssertNil(Citation.locate("§9.9, Eq. (77)", inPages: pages))
        XCTAssertNil(Citation.locate("the introduction", inPages: pages))
    }
}

final class KnowledgeGraphTests: XCTestCase {
    private let graph = """
    # Knowledge graph

    ## Map

    ```mermaid
    flowchart LR
      subgraph dl["Deep learning"]
        softmax["Softmax"]:::known
        sdpa["Scaled dot-product attention"]:::learned
      end
      softmax --> sdpa
      sdpa --> mha
    ```

    ## Topics

    | Topic | Status | Field | Papers | Evidence | Updated |
    |---|---|---|---|---|---|
    | `sdpa`: Scaled dot-product attention | ✅ learned | Deep learning | [Attention Is All You Need](/Users/me/Amals%20Work/papers/attention/concept_graph.md#sdpa-scaled-dot-product-attention); [DeepSeek-V3](/lib/papers/deepseek-v3/concept_graph.md#sdpa) | exercise 01 passed | 2026-12-30 |
    | `softmax`: Softmax | ☑️ known | Mathematics and probability | Attention Is All You Need; Some older paper | said known at start | 2026-09-15 |
    | `mha`: Multi-head attention | 👁 seen | Deep learning | [Attention Is All You Need](/lib/papers/attention/concept_graph.md#mha-multi-head-attention) | analyzed | 2026-12-31 |
    | `cond`: P(a \\| b) | 🔶 learning | Mathematics and probability | Older paper | exercise 02 started | 2026-12-31 |
    | not a topic row | ✅ learned | x | y | z | w |

    ## Papers

    | Paper | Folder | Started | Topics learned / concepts in paper |
    |---|---|---|---|
    | Attention Is All You Need | `/lib/papers/attention/` | 2026-09-15 | 1 / 3 |
    """

    func testReadsTopicsStatusesAndLinks() {
        let topics = KnowledgeGraphFile.topics(in: graph)
        XCTAssertEqual(topics.map(\.id), ["sdpa", "softmax", "mha", "cond"], "only rows that start with an `id` are topics, and the Papers table isn't read")
        XCTAssertEqual(topics.map(\.status), [.learned, .known, .seen, .learning])
        let sdpa = topics[0]
        XCTAssertEqual(sdpa.label, "Scaled dot-product attention")
        XCTAssertEqual(sdpa.field, "Deep learning")
        XCTAssertEqual(sdpa.papers.count, 2)
        XCTAssertEqual(sdpa.papers[0].folder?.path, "/Users/me/Amals Work/papers/attention", "percent-encoded paths are decoded")
        XCTAssertEqual(sdpa.papers[0].anchor, "sdpa-scaled-dot-product-attention")
        XCTAssertEqual(topics[3].label, "P(a | b)", "an escaped pipe stays in its cell")
    }

    func testOlderFilesWithPlainPaperNamesStillRead() {
        let softmax = KnowledgeGraphFile.topics(in: graph)[1]
        XCTAssertEqual(softmax.papers.map(\.title), ["Attention Is All You Need", "Some older paper"])
        XCTAssertNil(softmax.papers[0].file)
    }

    func testPrerequisitesComeFromTheMap() {
        let topics = KnowledgeGraphFile.topics(in: graph)
        XCTAssertEqual(topics[0].prerequisites, ["softmax"])
        XCTAssertEqual(topics[2].prerequisites, ["sdpa"])
    }

    private let concepts = """
    # Paper: concept graph

    ## Concepts (dependency order)

    ### sdpa: Scaled dot-product attention

    - **Kind:** novel
    - **Source:** §3.2.1, Eq. (1)
    - **Exercise:** `exercises/01_scaled_dot_product_attention/`

    **Intuition.** A soft lookup.

    **Check yourself.** Why divide by $\\sqrt{d_k}$, and what
    goes wrong without it?

    ### ffn: Position-wise feed-forward

    - **Source:** §3.3

    **Intuition.** Two linear maps.

    ## Notation
    """

    func testAnEntryRunsToTheNextHeading() {
        let entry = ConceptEntry.text(for: "sdpa", in: concepts)
        XCTAssertNotNil(entry)
        XCTAssertTrue(entry!.contains("A soft lookup."))
        XCTAssertFalse(entry!.contains("Two linear maps."))
        XCTAssertFalse(ConceptEntry.text(for: "ffn", in: concepts)!.contains("Notation"))
        XCTAssertNil(ConceptEntry.text(for: "missing", in: concepts))
    }

    func testTheCheckYourselfQuestionIsTheWholeParagraph() {
        let entry = ConceptEntry.text(for: "sdpa", in: concepts)!
        XCTAssertEqual(ConceptEntry.question(in: entry), "Why divide by $\\sqrt{d_k}$, and what\ngoes wrong without it?")
        XCTAssertNil(ConceptEntry.question(in: ConceptEntry.text(for: "ffn", in: concepts)!))
    }

    func testAnExerciseMapsToTheConceptsItPractices() {
        XCTAssertEqual(ConceptEntry.concepts(forExercise: "01_scaled_dot_product_attention", in: concepts), ["sdpa"], "the entry names the folder")
        XCTAssertEqual(ConceptEntry.concepts(forExercise: "03_ffn", in: concepts), ["ffn"], "else the folder's own name, if it is a concept")
        XCTAssertEqual(ConceptEntry.concepts(forExercise: "12_final_reversal", in: concepts), [], "a final exercise belongs to no single concept")
    }
}

final class ReviewTests: XCTestCase {
    private func topic(_ id: String, _ status: Topic.Status, linked: Bool = true) -> Topic {
        Topic(id: id, label: id, status: status, field: "F",
              papers: [Topic.Appearance(title: "P", file: linked ? URL(fileURLWithPath: "/p/concept_graph.md") : nil)],
              evidence: "", updated: "")
    }

    func testRememberingSpacesATopicOutAndForgettingBringsItBack() {
        let first = ReviewSchedule.next(after: nil, grade: .gotIt, today: "2026-12-31")
        XCTAssertEqual(first, ReviewState(due: "2027-01-03", intervalDays: 3, reviews: 1))
        let second = ReviewSchedule.next(after: first, grade: .gotIt, today: "2027-01-03")
        XCTAssertEqual(second.intervalDays, 8)
        XCTAssertEqual(second.due, "2027-01-11")
        let forgot = ReviewSchedule.next(after: second, grade: .forgot, today: "2027-01-11")
        XCTAssertEqual(forgot, ReviewState(due: "2027-01-12", intervalDays: 1, reviews: 3))
        XCTAssertEqual(ReviewSchedule.next(after: nil, grade: .easy, today: "2026-12-31").intervalDays, 7)
    }

    func testIntervalsStopGrowingAtHalfAYear() {
        let long = ReviewState(due: "2026-12-31", intervalDays: 120, reviews: 9)
        XCTAssertEqual(ReviewSchedule.next(after: long, grade: .easy, today: "2026-12-31").intervalDays, 180)
    }

    func testDueListsWhatIsLearnedAndDueOldestFirst() {
        let topics = [topic("new", .learned), topic("later", .learned), topic("old", .known), topic("read", .seen), topic("orphan", .learned, linked: false)]
        let states = ["later": ReviewState(due: "2027-02-01", intervalDays: 8, reviews: 2),
                      "old": ReviewState(due: "2026-12-20", intervalDays: 3, reviews: 1)]
        let due = ReviewSchedule.due(topics: topics, states: states, today: "2026-12-31", includeSeen: false)
        XCTAssertEqual(due.map(\.id), ["new", "old"], "never reviewed comes first; not-yet-due, only-seen and unlinked topics are left out")
        XCTAssertTrue(ReviewSchedule.due(topics: topics, states: states, today: "2026-12-31", includeSeen: true).contains { $0.id == "read" })
    }
}

final class EstimateTests: XCTestCase {
    private let history = [
        RunRecord(label: "Analyze this paper", model: "sonnet", pages: 10, costUSD: 2.0, seconds: 600, date: "2026-10-01"),
        RunRecord(label: "Analyze this paper", model: "sonnet", pages: 20, costUSD: 6.0, seconds: 1800, date: "2026-10-05"),
        RunRecord(label: "Analyze this paper", model: "opus", pages: 10, costUSD: 9.0, seconds: 500, date: "2026-10-06"),
        RunRecord(label: "Suggest improvements", model: "sonnet", pages: 10, costUSD: 1.0, seconds: 300, date: "2026-10-07"),
    ]

    func testScalesPastRunsOfTheSameKindByPages() {
        let estimate = RunEstimate.from(history: history, label: "Analyze this paper", model: "sonnet", pages: 30)
        XCTAssertEqual(estimate, RunEstimate(lowUSD: 6.0, highUSD: 9.0, lowMinutes: 30, highMinutes: 45, basedOn: 2))
        XCTAssertEqual(estimate?.text, "$6.00–$9.00 and 30–45 min, going by your 2 earlier runs on this model")
    }

    func testNoHistoryMeansNoEstimate() {
        XCTAssertNil(RunEstimate.from(history: [], label: "Analyze this paper", model: "sonnet", pages: 30))
        XCTAssertNil(RunEstimate.from(history: history, label: "Analyze this paper", model: "haiku", pages: 30))
        XCTAssertNil(RunEstimate.from(history: history, label: "Analyze this paper", model: "sonnet", pages: 0), "an unknown page count can't be scaled")
    }

    func testOneRunGivesOneNumberNotARange() {
        let estimate = RunEstimate.from(history: history, label: "Analyze this paper", model: "opus", pages: 20)
        XCTAssertEqual(estimate?.text, "about $18.00 and about 17 min, going by your 1 earlier run on this model")
    }
}

final class ExerciseTests: XCTestCase {
    func testPytestExitCodes() {
        XCTAssertEqual(TestOutcome.from(status: 0, output: "3 passed"), .passed)
        XCTAssertEqual(TestOutcome.from(status: 1, output: "NotImplementedError"), .failed)
        guard case .broken(let why) = TestOutcome.from(status: 2, output: "ModuleNotFoundError: No module named 'torch'") else {
            return XCTFail("a collection error is not a failing test")
        }
        XCTAssertTrue(why.contains("torch"))
        guard case .broken(let noPytest) = TestOutcome.from(status: 1, output: "/usr/bin/python3: No module named pytest") else {
            return XCTFail("a Python without pytest can't be a failing test")
        }
        XCTAssertTrue(noPytest.contains("pytest"))
    }

    func testTheInterpreterIsReadFromThePapersOwnNotes() {
        XCTAssertEqual(ExerciseFiles.interpreter(namedIn: "Run them with `python3.9 -m pytest exercises/NN_<name>`."), "python3.9")
        XCTAssertEqual(ExerciseFiles.interpreter(namedIn: "```bash\npython3 -m pytest exercises/01_rope\n```"), "python3")
        XCTAssertNil(ExerciseFiles.interpreter(namedIn: "Write your answer in answer.md."))
    }

    func testProgressKeepsWhatItDoesNotOwn() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("rp-progress-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        // As the tutor might have left it: another exercise, and a key the app doesn't know.
        try #"{"note":"kept","exercises":{"01_a":{"status":"passed","runs":2}}}"#
            .write(to: ProgressFile.url(in: folder), atomically: true, encoding: .utf8)

        ProgressFile.update(in: folder, exercise: "02_b") { $0.status = .failed; $0.runs += 1 }
        ProgressFile.update(in: folder, exercise: "02_b") { $0.hints += 1 }

        let progress = ProgressFile.read(in: folder)
        XCTAssertEqual(progress["01_a"]?.status, .passed)
        XCTAssertEqual(progress["01_a"]?.runs, 2)
        XCTAssertEqual(progress["01_a"]?.hints, 0, "a field the tutor left out defaults")
        XCTAssertEqual(progress["02_b"]?.status, .failed)
        XCTAssertEqual(progress["02_b"]?.runs, 1)
        XCTAssertEqual(progress["02_b"]?.hints, 1)
        let raw = try JSONSerialization.jsonObject(with: Data(contentsOf: ProgressFile.url(in: folder))) as? [String: Any]
        XCTAssertEqual(raw?["note"] as? String, "kept")
    }
}

final class QuizTests: XCTestCase {
    private func quiz(attempts: [Quiz.Attempt] = []) -> Quiz {
        Quiz(questions: [
            .init(id: "q01", concept: "sdpa", question: "Why scale?", options: ["a", "b", "c", "d"], source: "§3.2.1"),
            .init(id: "q02", concept: "mha", question: "Why heads?", options: ["a", "b", "c", "d"], source: "§3.2.2"),
            .init(id: "q03", concept: "ffn", question: "No key", options: ["a", "b", "c", "d"], source: nil),
        ], answers: ["q01": .init(correct: 2, why: "because"), "q02": .init(correct: 0, why: nil)], attempts: attempts)
    }

    func testBlanksAndQuestionsWithoutAKeyCountAsWrong() {
        let attempt = quiz().grade(["q01": 2, "q03": 1])
        XCTAssertEqual(attempt.score, 1)
        XCTAssertEqual(attempt.total, 3)
        XCTAssertEqual(attempt.kind, "before", "the first attempt is the cold one")
    }

    func testLaterAttemptsAreAfter() {
        let first = quiz().grade(["q01": 0])
        let again = quiz(attempts: [first]).grade(["q01": 2, "q02": 0])
        XCTAssertEqual(again.kind, "after")
        XCTAssertEqual(again.score, 2)
    }

    func testTheAnswersAreOnlyOnThePageAfterTheSecondAttempt() {
        let before = quiz().grade(["q01": 0])
        XCTAssertFalse(quiz().page(review: nil).contains("because"), "taking it")
        XCTAssertFalse(quiz(attempts: [before]).page(review: before).contains("because"), "after the cold attempt only the score is shown")
        let after = quiz(attempts: [before]).grade(["q01": 2])
        XCTAssertTrue(quiz(attempts: [before, after]).page(review: after).contains("because"))
    }
}
