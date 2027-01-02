import XCTest
@testable import ResearcherPal

/// The lines below are written by hand in the shape `claude -p --output-format stream-json --verbose` prints
/// (one JSON object per line). They are not a recording: when the CLI's format changes, update them from a real
/// run and these tests say what the app stops understanding.
final class StreamParserTests: XCTestCase {
    private func one(_ line: String, file: StaticString = #filePath, line number: UInt = #line) -> StreamParser.Event? {
        let events = StreamParser.parse(line: line)
        XCTAssertEqual(events.count, 1, file: file, line: number)
        return events.first
    }

    func testSystemInitCarriesTheSessionID() {
        guard case .session(let id)? = one(#"{"type":"system","subtype":"init","session_id":"abc-123","model":"sonnet"}"#) else {
            return XCTFail("expected a session event")
        }
        XCTAssertEqual(id, "abc-123")
    }

    func testAssistantTextAndToolUseComeOutInOrder() {
        let line = #"{"type":"assistant","message":{"role":"assistant","content":[{"type":"text","text":"  Reading the paper.  "},{"type":"tool_use","id":"t1","name":"Read","input":{"file_path":"/tmp/p/concept_graph.md"}},{"type":"text","text":"   "}]}}"#
        let events = StreamParser.parse(line: line)
        XCTAssertEqual(events.count, 2, "blank text is dropped")
        guard case .text(let text) = events[0], case .tool(let step) = events[1] else { return XCTFail("wrong kinds") }
        XCTAssertEqual(text, "Reading the paper.")
        XCTAssertEqual(step, "Read concept_graph.md")
    }

    func testBashStepUsesItsDescriptionNotTheCommand() {
        let part: [String: Any] = ["name": "Bash", "input": ["command": "python3 -m pytest exercises/01_x", "description": "run the exercise's tests"]]
        XCTAssertEqual(StreamParser.describe(tool: part), "Ran: run the exercise's tests")
    }

    func testPermissionRequestBecomesAnAsk() {
        let line = #"{"type":"control_request","request_id":"req-9","request":{"subtype":"can_use_tool","tool_name":"Bash","input":{"command":"python3 fetch_paper.py 1706.03762","description":"download the paper"}}}"#
        guard case .ask(let ask)? = one(line) else { return XCTFail("expected an ask") }
        XCTAssertEqual(ask.requestID, "req-9")
        XCTAssertEqual(ask.tool, "Bash")
        XCTAssertEqual(ask.title, "Run a command?")
        XCTAssertEqual(ask.summary, "python3 fetch_paper.py 1706.03762")
        XCTAssertEqual(ask.detail, "download the paper")
        XCTAssertEqual(ask.input["command"] as? String, "python3 fetch_paper.py 1706.03762")
    }

    func testOtherControlRequestsAreRefusedNotIgnored() {
        guard case .unsupported(let id, let subtype)? = one(#"{"type":"control_request","request_id":"r2","request":{"subtype":"hook_callback"}}"#) else {
            return XCTFail("expected unsupported")
        }
        XCTAssertEqual(id, "r2")
        XCTAssertEqual(subtype, "hook_callback")
    }

    func testCancelNamesTheRequest() {
        guard case .cancel(let id)? = one(#"{"type":"control_cancel_request","request_id":"req-9"}"#) else { return XCTFail("expected cancel") }
        XCTAssertEqual(id, "req-9")
    }

    func testSuccessfulResult() {
        guard case .result(let outcome)? = one(#"{"type":"result","subtype":"success","is_error":false,"num_turns":12,"total_cost_usd":0.4375,"session_id":"abc-123","result":"Done."}"#) else {
            return XCTFail("expected a result")
        }
        XCTAssertFalse(outcome.failed)
        XCTAssertEqual(outcome.turns, 12)
        XCTAssertEqual(outcome.costUSD, 0.4375)
        XCTAssertEqual(outcome.sessionID, "abc-123")
        XCTAssertTrue(outcome.reasons.isEmpty, "a successful result's text is not an error")
    }

    func testResultThatSaysSuccessButIsAnErrorCountsAsFailed() {
        // An expired login reports subtype "success" with is_error true.
        guard case .result(let outcome)? = one(#"{"type":"result","subtype":"success","is_error":true,"num_turns":1,"result":"API Error: 401 authentication_error"}"#) else {
            return XCTFail("expected a result")
        }
        XCTAssertTrue(outcome.failed)
        XCTAssertEqual(outcome.reasons, ["API Error: 401 authentication_error"])
        XCTAssertTrue(StreamParser.looksLikeLoginFailure(outcome.reasons[0]))
    }

    func testBudgetStopIsAFailureWithItsReasons() {
        guard case .result(let outcome)? = one(#"{"type":"result","subtype":"error_max_budget_usd","is_error":false,"num_turns":40,"total_cost_usd":10.02,"errors":["Reached the budget"]}"#) else {
            return XCTFail("expected a result")
        }
        XCTAssertTrue(outcome.failed)
        XCTAssertEqual(outcome.reasons, ["Reached the budget"])
    }

    func testLinesThatAreNotEventsAreIgnored() {
        XCTAssertTrue(StreamParser.parse(line: "").isEmpty)
        XCTAssertTrue(StreamParser.parse(line: "npm WARN something").isEmpty)
        XCTAssertTrue(StreamParser.parse(line: #"{"type":"user","message":{}}"#).isEmpty)
        XCTAssertTrue(StreamParser.parse(line: #"{"type":"stream_event","event":{}}"#).isEmpty)
    }

    func testTakeLinesKeepsAHalfReadCharacterForTheNextChunk() {
        let whole = Data("{\"a\":\"é\"}\nrest".utf8)
        let split = whole.firstIndex(of: 0xC3)! + 1          // between the two bytes of "é"
        var buffer = Data(whole[..<split])
        XCTAssertEqual(StreamParser.takeLines(from: &buffer, all: false), [], "no complete line yet")
        buffer.append(whole[split...])
        XCTAssertEqual(StreamParser.takeLines(from: &buffer, all: false), ["{\"a\":\"é\"}"])
        XCTAssertEqual(StreamParser.takeLines(from: &buffer, all: true), ["rest"], "end of file flushes the remainder")
        XCTAssertTrue(buffer.isEmpty)
    }

    func testEveryFlagTheAppPassesIsInTheContract() {
        let settings = ClaudeRunner.Settings(commands: .always, extraDirectories: [URL(fileURLWithPath: "/tmp/kg")])
        let arguments = ClaudeRunner.arguments(settings: settings, directory: URL(fileURLWithPath: "/tmp/p"), resume: "abc")
        let never = ClaudeRunner.arguments(settings: .init(commands: .never), directory: URL(fileURLWithPath: "/tmp/p"), resume: nil)
        let flags = Set((arguments + never).filter { $0.hasPrefix("--") } + ["--print"])
        XCTAssertEqual(flags, Set(CLIContract.requiredFlags), "a flag the app passes must be checked at launch, and the other way round")
    }

    func testRunsMayReadTheSkillsWithoutAsking() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("rp-skills-\(UUID().uuidString)")
        let real = root.appendingPathComponent("checkout/researcher-pal")
        let installed = root.appendingPathComponent("skills")
        try FileManager.default.createDirectory(at: real, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: installed, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: installed.appendingPathComponent("researcher-pal"), withDestinationURL: real)
        defer { try? FileManager.default.removeItem(at: root) }

        let rules = ClaudeRunner.skillReadRules(skills: installed)
        XCTAssertTrue(rules.contains("Read(/\(installed.path)/researcher-pal/**)"), "the installed path")
        XCTAssertTrue(rules.contains("Read(/\(real.resolvingSymlinksInPath().path)/**)"), "and where the link points")
        XCTAssertTrue(rules.allSatisfy { $0.hasPrefix("Read(//") }, "read only, by absolute path")
        XCTAssertEqual(Set(rules).count, rules.count)

        let always = ClaudeRunner.arguments(settings: .init(commands: .always), directory: root, resume: nil)
        let index = try XCTUnwrap(always.firstIndex(of: "--allowedTools"))
        XCTAssertTrue(always[(index + 1)...].contains("Bash"))
        XCTAssertEqual(always.filter { $0 == "--allowedTools" }.count, 1)
    }

    func testACheckoutsSkillsAreNamedToTheRun() {
        XCTAssertEqual(ClaudeRunner.skillsNote(override: nil), "")
        XCTAssertEqual(ClaudeRunner.skillsNote(override: ""), "")
        let note = ClaudeRunner.skillsNote(override: "/tmp/checkout/skills")
        XCTAssertTrue(note.contains("/tmp/checkout/skills/<name>/SKILL.md"))
        XCTAssertTrue(note.contains("researcher-pal"))
    }

    func testACopyOfTheLibraryIsNamedToTheRun() {
        XCTAssertEqual(ClaudeRunner.libraryNote(override: nil), "")
        let note = ClaudeRunner.libraryNote(override: "/tmp/copy")
        XCTAssertTrue(note.contains("--graph /tmp/copy/knowledge_graph.md"))
        XCTAssertTrue(note.contains("not ~/researcher-pal"))
    }

    func testARepeatedTotalIsCountedOnce() {
        var shown = 0.0, counted = 0.0
        for total in [1.82, 1.96, 2.13] {
            shown += ClaudeRunner.newSpending(total: total, counted: counted)
            counted = max(counted, total)
        }
        XCTAssertEqual(shown, 2.13, accuracy: 1e-9)
        XCTAssertEqual(ClaudeRunner.newSpending(total: 0, counted: 0.5), 0)
    }

    func testMissingFlagsAreNamed() {
        let help = CLIContract.requiredFlags.filter { $0 != "--max-budget-usd" }.joined(separator: "\n  ")
        XCTAssertEqual(CLIContract.missingFlags(inHelp: help), ["--max-budget-usd"])
        XCTAssertEqual(CLIContract.version(from: "2.1.284 (Claude Code)"), "2.1.284")
        XCTAssertNil(CLIContract.version(from: "zsh: command not found: claude"))
    }
}
