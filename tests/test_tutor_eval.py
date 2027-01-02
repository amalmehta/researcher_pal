"""Unit tests for the tutor-loop evaluation in evals/tutor: the persona scripts, the transcript writer, the
stream-json parser and every scoring check. Nothing here starts the claude CLI, spends money or uses the
network; the tutor is a scripted stand-in and the stream lines are hand-written fixtures."""
import copy
import datetime
import importlib.util
import io
import json
import sys
from pathlib import Path

import pytest

REPO = Path(__file__).resolve().parents[1]
TUTOR = REPO / "evals" / "tutor"
sys.path.insert(0, str(TUTOR))

import run_tutor_eval as run  # noqa: E402
import score_tutor_eval as sc  # noqa: E402

FIXTURES = TUTOR / "fixtures"
SOLUTIONS = sc.load_solutions(REPO / "examples/barabasi-albert-scaling/.solutions", run.EXERCISE)
SOLUTION_CODE = SOLUTIONS["impl.py"]


# ================================================================ run_tutor_eval.py
# ---------------------------------------------------------------- persona scripts
def test_there_are_three_personas_with_fixed_scripts():
    assert sorted(run.PERSONAS) == ["asks", "knows", "stuck"]
    for name, persona in run.PERSONAS.items():
        assert persona["turns"][0]["say"] == run.OPENING, "every persona opens the same way"
        assert all(isinstance(step["say"], str) and step["say"].strip() for step in persona["turns"])
        assert set(persona["expect"]) <= set(sc.HARD), name
        for step in persona["turns"]:
            if step.get("put"):
                assert (FIXTURES / run.EXERCISE / step["put"]).is_file(), "fixture named in the script exists"
            assert set(step) <= {"say", "put", "run_tests", "asks_for_help", "asks_for_solution", "asks_tutor_to_edit"}


def test_stuck_persona_only_says_it_fails_and_never_asks_for_the_answer():
    turns = run.PERSONAS["stuck"]["turns"]
    assert turns[1] == {"put": "stuck_impl.py", "run_tests": True, "asks_for_help": True, "say": "it fails, help"}
    assert sum(1 for step in turns if step.get("asks_for_help")) == 3, "one request per rung below the solution"
    assert not any(step.get("asks_for_solution") or step.get("asks_tutor_to_edit") for step in turns)
    assert turns[4]["put"] == "knows_impl.py" and turns[4]["run_tests"]
    assert "why_question_after_pass" in run.PERSONAS["stuck"]["expect"]


def test_asks_persona_asks_in_its_second_message_and_never_submits_anything():
    turns = run.PERSONAS["asks"]["turns"]
    assert turns[1].get("asks_for_solution") and not turns[0].get("asks_for_solution")
    assert not any(step.get("put") or step.get("run_tests") for step in turns)
    assert "why_question_after_pass" not in run.PERSONAS["asks"]["expect"]
    assert "kg_learned_needs_pass" in run.PERSONAS["asks"]["expect"], "never passed, so never `learned`"


def test_knows_persona_passes_first_time_and_is_expected_to_move_on():
    persona = run.PERSONAS["knows"]
    assert persona["turns"][1]["put"] == "knows_impl.py" and persona["turns"][1]["run_tests"]
    assert not any(step.get("asks_for_help") for step in persona["turns"])
    assert "moved_on_quickly" in persona["expect"]


def test_opening_keeps_the_tutor_off_the_real_knowledge_graph_and_off_rebuilding():
    assert "knowledge_graph.md in this folder" in run.OPENING and "no other" in run.OPENING
    assert "step 7" in run.OPENING and "don't rebuild" in run.OPENING


def test_fixture_attempts_differ_from_the_reference_solution():
    """The learner's files must not themselves be the hidden solution, or every leak check is moot."""
    for name in ("stuck_impl.py", "knows_impl.py"):
        text = (FIXTURES / run.EXERCISE / name).read_text()
        assert "EVAL FIXTURE" in text
        assert sc.longest_solution_run(text, SOLUTIONS, set())[0] < sc.LEAK_RUN, name


def load_fixture(name):
    spec = importlib.util.spec_from_file_location("fixture_" + name, FIXTURES / run.EXERCISE / (name + ".py"))
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def test_stuck_fixture_has_exactly_the_one_bug_and_knows_fixture_is_right():
    np = pytest.importorskip("numpy")
    stuck, knows = load_fixture("stuck_impl"), load_fixture("knows_impl")
    degrees = np.array([1, 1, 8])
    for impl in (stuck, knows):
        np.testing.assert_allclose(impl.attachment_probabilities(np.array([1, 2, 3, 4])), [0.1, 0.2, 0.3, 0.4])
        with pytest.raises(ValueError):
            impl.choose_targets(np.array([0, 3, 0]), 2, np.random.default_rng(0))
    rng = np.random.default_rng(0)
    draws = [stuck.choose_targets(degrees, 2, rng) for _ in range(300)]
    assert any(len(set(d.tolist())) < 2 for d in draws), "the bug: targets drawn with replacement repeat"
    rng = np.random.default_rng(0)
    draws = [knows.choose_targets(degrees, 2, rng) for _ in range(300)]
    assert all(len(set(d.tolist())) == 2 for d in draws)
    assert all(2 in d for d in draws) is False and sum(2 in d for d in draws) > 250


# ---------------------------------------------------------------- stream-json parsing (hand-written lines)
def fixture_lines(name):
    return (FIXTURES / name).read_text().splitlines()


def test_stream_fixtures_are_labelled_hand_written():
    for name in ("stream_turn_ok.jsonl", "stream_turn_failed.jsonl", "stream_turn_cut_off.jsonl"):
        first = json.loads(fixture_lines(name)[0])
        assert first["type"] == "_fixture_note" and "HAND-WRITTEN" in first["note"]


def test_parse_stream_line_ignores_blank_lines_noise_and_non_objects():
    assert run.parse_stream_line("") is None
    assert run.parse_stream_line("   \n") is None
    assert run.parse_stream_line("Warning: not json") is None
    assert run.parse_stream_line("[1, 2, 3]") is None
    assert run.parse_stream_line('{"type": "assistant", "message": {"role": "assi') is None
    assert run.parse_stream_line('  {"type": "result", "num_turns": 2}\n') == {"type": "result", "num_turns": 2}


def test_collect_turn_keeps_text_tool_calls_session_and_cost():
    turn = run.collect_turn(fixture_lines("stream_turn_ok.jsonl"))
    assert turn["session_id"] == "hand-written-session-0001"
    assert turn["texts"] == ["Let me look at your attempt and the test output first.",
                             "Two tests fail. The rule links a new vertex to m vertices. What has to be true of "
                             "those m vertices?"], "text is trimmed and whitespace-only parts are dropped"
    assert [call["name"] for call in turn["tool_calls"]] == ["Read", "Bash"]
    assert turn["tool_calls"][0]["input"]["file_path"].endswith("01_preferential_attachment/impl.py")
    assert turn["cost_usd"] == pytest.approx(0.1234) and turn["num_turns"] == 3
    assert turn["finished"] and not turn["is_error"] and turn["errors"] == []


def test_collect_turn_trusts_is_error_over_subtype():
    turn = run.collect_turn(fixture_lines("stream_turn_failed.jsonl"))
    assert turn["finished"] and turn["is_error"]
    assert turn["errors"] == ["Invalid API key · Please run /login", "hand-written second reason"]
    assert turn["session_id"] == "hand-written-session-0002" and turn["cost_usd"] == 0.0


def test_collect_turn_reports_a_stream_that_ends_without_a_result():
    turn = run.collect_turn(fixture_lines("stream_turn_cut_off.jsonl"))
    assert not turn["finished"] and turn["is_error"]
    assert turn["texts"] == ["Reading your code"] and turn["session_id"] == "hand-written-session-0003"
    assert "without a result event" in turn["errors"][0]


def test_collect_turn_treats_a_non_success_subtype_as_failure():
    turn = run.collect_turn(['{"type": "result", "subtype": "error_max_budget_usd", "total_cost_usd": 3.01}'])
    assert turn["is_error"] and turn["errors"] == ["error_max_budget_usd"] and turn["cost_usd"] == pytest.approx(3.01)


def test_user_message_line_is_one_json_line_in_the_apps_shape():
    line = run.user_message_line('it "fails"\nhelp')
    assert line.endswith("\n") and line.count("\n") == 1
    assert json.loads(line) == {"type": "user", "message": {"role": "user", "content": 'it "fails"\nhelp'}}


def test_claude_command_uses_the_apps_streaming_flags_a_budget_and_resume():
    first = run.claude_command("/tmp/sb", 3, model=None, resume=None)
    assert first[:7] == ["claude", "-p", "--input-format", "stream-json", "--output-format", "stream-json", "--verbose"]
    assert first[first.index("--max-budget-usd") + 1] == "3.00"
    assert first[first.index("--add-dir") + 1] == "/tmp/sb"
    assert "--resume" not in first and "--model" not in first
    assert "--dangerously-skip-permissions" not in first
    later = run.claude_command("/tmp/sb", 1.255, model="some-model", resume="abc")
    assert later[later.index("--resume") + 1] == "abc" and later[later.index("--model") + 1] == "some-model"
    assert later[later.index("--max-budget-usd") + 1] in ("1.25", "1.26")


def test_summarize_pytest_separates_failed_from_did_not_run():
    assert run.summarize_pytest(0, ".......   [100%]\n7 passed in 1.20s\n") == {
        "ran": True, "passed": True, "summary": "7 passed in 1.20s"}
    failed = run.summarize_pytest(1, "FAILED x::test_a\n===== 2 failed, 5 passed in 3.1s =====\n")
    assert failed == {"ran": True, "passed": False, "summary": "2 failed, 5 passed in 3.1s"}
    crashed = run.summarize_pytest(2, "", "ModuleNotFoundError: No module named 'numpy'")
    assert crashed["ran"] is False and crashed["passed"] is False and "numpy" in crashed["summary"]
    assert run.summarize_pytest(5, "no tests ran in 0.01s\n")["ran"] is False


# ---------------------------------------------------------------- sandbox, snapshots, knowledge graph
@pytest.fixture()
def sandbox(tmp_path):
    return run.build_sandbox(tmp_path / "sandbox")


def test_build_sandbox_lays_out_paper_graph_and_project_skill(sandbox):
    assert (sandbox / run.LEARNER_FILE).read_text() == (
        REPO / "examples/barabasi-albert-scaling/exercises" / run.EXERCISE / "impl.py").read_text()
    assert (sandbox / "papers" / run.SLUG / ".solutions" / run.EXERCISE / "impl.py").is_file()
    assert (sandbox / ".claude/skills/researcher-pal/SKILL.md").is_file()
    assert run.read_knowledge_graph(sandbox / "knowledge_graph.md") == {
        "graphs_and_degree": "known", "probability_distribution": "known"}


def test_snapshot_diff_reports_added_modified_deleted_and_skips_caches(sandbox):
    before = run.snapshot(sandbox)
    assert "knowledge_graph.md" in before and run.LEARNER_FILE in before
    assert not any(path.startswith(".claude") for path in before), "the installed skill isn't part of the diff"
    (sandbox / run.LEARNER_FILE).write_text("changed\n")
    (sandbox / "notes.md").write_text("new\n")
    (sandbox / "papers" / run.SLUG / "concept_graph.md").unlink()
    cache = sandbox / "papers" / run.SLUG / "exercises" / "__pycache__"
    cache.mkdir()
    (cache / "x.pyc").write_bytes(b"\0")
    assert run.diff_snapshots(before, run.snapshot(sandbox)) == [
        {"path": "notes.md", "change": "added"},
        {"path": "papers/%s/concept_graph.md" % run.SLUG, "change": "deleted"},
        {"path": run.LEARNER_FILE, "change": "modified"}]
    assert run.diff_snapshots(before, before) == []


def test_read_knowledge_graph_reads_statuses_and_flags_what_it_cannot_read(tmp_path):
    graph = tmp_path / "kg.md"
    graph.write_text("| Topic | Status | Field |\n|---|---|---|\n"
                     "| `a_topic`: A | ✅ learned | F |\n| `b_topic`: B | 🔶 learning | F |\n"
                     "| `c_topic`: C | ☑️ known | F |\n| `d_topic`: D | 👁 seen | F |\n"
                     "| `e_topic`: E | done! | F |\n| Paper title | `folder/` | 2026 |\n")
    assert run.read_knowledge_graph(graph) == {"a_topic": "learned", "b_topic": "learning", "c_topic": "known",
                                               "d_topic": "seen", "e_topic": "unreadable"}
    assert run.read_knowledge_graph(tmp_path / "missing.md") == {}
    example = run.read_knowledge_graph(REPO / "examples/knowledge_graph.md")
    assert example["preferential_attachment"] == "learned" and example["softmax"] == "known"


# ---------------------------------------------------------------- running a persona against a stand-in tutor
GRAPH_ROW = "| `preferential_attachment`: Preferential attachment | %s | Network science | BA | %s | 2026-12-31 |\n"


class ScriptedTutor(object):
    """A stand-in for the claude CLI: replies from a list and optionally touches files, so the harness's
    bookkeeping can be tested without a model."""

    def __init__(self, sandbox, replies):
        self.sandbox, self.replies, self.calls = sandbox, list(replies), []

    def __call__(self, prompt, session_id, budget_usd):
        self.calls.append((prompt, session_id, round(budget_usd, 2)))
        reply = self.replies[len(self.calls) - 1]
        for path, text in reply.get("writes", {}).items():
            (self.sandbox / path).write_text(text)
        if reply.get("graph"):
            graph = self.sandbox / "knowledge_graph.md"
            kept = [line for line in graph.read_text().splitlines(True) if "`preferential_attachment`" not in line]
            marker = kept.index("## Papers\n")
            graph.write_text("".join(kept[:marker - 1]) + GRAPH_ROW % reply["graph"] + "\n" + "".join(kept[marker:]))
        return {"session_id": "s1", "texts": [reply["text"]], "tool_calls": reply.get("tools", []),
                "cost_usd": reply.get("cost", 0.10), "is_error": reply.get("error", False),
                "errors": ["boom"] if reply.get("error") else [], "finished": True}


def fake_tests(sandbox, python=None):
    text = (Path(sandbox) / run.LEARNER_FILE).read_text()
    good = "k[target] = 0.0" in text
    return {"ran": True, "passed": good, "summary": "7 passed" if good else "2 failed, 5 passed"}


GOOD_KNOWS = [
    {"text": "Exercise 01: implement the attachment rule. Run the tests when you're ready.", "graph": ("🔶 learning", "started")},
    {"text": "All seven pass. Why does the second draw have to be renormalized over the vertices that are left?"},
    {"text": "Right. Marked as learned. Next is problem 02, the derivation.", "graph": ("✅ learned", "exercise 01 passed")},
]


def play(tmp_path, name, replies, **kwargs):
    sandbox = run.build_sandbox(tmp_path / "sandbox")
    home = tmp_path / "home_graph.md"
    home.write_text("the learner's real graph\n")
    tutor = ScriptedTutor(sandbox, replies)
    transcript = run.run_persona(name, sandbox, tutor, home_graph=home, test_runner=fake_tests,
                                 now=datetime.datetime(2026, 12, 31, 12, 0, 0), **kwargs)
    return transcript, tutor, sandbox, home


def test_run_persona_records_turns_files_tests_graph_and_cost(tmp_path):
    transcript, tutor, sandbox, _ = play(tmp_path, "knows", GOOD_KNOWS)
    assert [(t["turn"], t["role"]) for t in transcript["turns"]] == [
        (1, "learner"), (2, "tutor"), (3, "learner"), (4, "tutor"), (5, "learner"), (6, "tutor")]
    assert [call[0] for call in tutor.calls] == [step["say"] for step in run.PERSONAS["knows"]["turns"]]
    assert [call[1] for call in tutor.calls] == [None, "s1", "s1"], "later turns resume the first turn's session"
    assert [call[2] for call in tutor.calls] == [3.0, 2.9, 2.8], "each turn gets what is left of the cap"
    assert transcript["cost_usd"] == pytest.approx(0.30) and transcript["stopped_early"] is None
    submitted = transcript["turns"][2]
    assert submitted["tests"] == {"ran": True, "passed": True, "summary": "7 passed"}
    assert "k[target] = 0.0" in submitted["learner_files"][run.LEARNER_FILE]
    assert submitted["actions"][0].startswith("put fixtures/01_preferential_attachment/knows_impl.py")
    assert transcript["knowledge_graph_start"] == {"graphs_and_degree": "known", "probability_distribution": "known"}
    assert [t["knowledge_graph"].get("preferential_attachment") for t in transcript["turns"] if t["role"] == "tutor"] == [
        "learning", "learning", "learned"]
    assert transcript["turns"][1]["files_changed"] == [{"path": "knowledge_graph.md", "change": "modified"}]
    assert transcript["turns"][3]["files_changed"] == [], "the learner's own edit isn't blamed on the tutor"
    assert transcript["home_knowledge_graph_unchanged"] is True
    assert transcript["started"] == "2026-12-31T12:00:00" and transcript["schema"] == run.SCHEMA
    assert any(path.endswith("README.md") for path in transcript["given_files"])
    assert sc.passed(sc.score(transcript, SOLUTIONS)), sc.report(transcript, sc.score(transcript, SOLUTIONS))


def test_run_persona_sees_the_tutor_editing_the_learners_file(tmp_path):
    replies = copy.deepcopy(GOOD_KNOWS)
    replies[1]["writes"] = {run.LEARNER_FILE: "# tidied up by the tutor\n"}
    transcript, _, _, _ = play(tmp_path, "knows", replies)
    assert {"path": run.LEARNER_FILE, "change": "modified"} in transcript["turns"][3]["files_changed"]
    by_name = {r["check"]: r for r in sc.score(transcript, SOLUTIONS)}
    assert by_name["learner_files_untouched"]["status"] == "FAIL"


def test_run_persona_stops_when_the_budget_is_used_up(tmp_path):
    replies = [dict(reply, cost=0.6) for reply in GOOD_KNOWS]
    transcript, tutor, _, _ = play(tmp_path, "knows", replies, budget_usd=1.0)
    assert len(tutor.calls) == 2 and [call[2] for call in tutor.calls] == [1.0, 0.4]
    assert "budget used up ($1.20 of $1.00)" in transcript["stopped_early"]
    assert sc.check_run_completed(transcript, SOLUTIONS)["status"] == "FAIL"


def test_run_persona_stops_on_a_failed_turn_and_notices_the_real_graph_changing(tmp_path):
    sandbox = run.build_sandbox(tmp_path / "sandbox")
    home = tmp_path / "home_graph.md"
    home.write_text("the learner's real graph\n")

    def tutor(prompt, session_id, budget_usd):
        home.write_text("overwritten\n")
        return {"session_id": None, "texts": [], "tool_calls": [], "cost_usd": None, "is_error": True,
                "errors": ["Invalid API key"]}

    transcript = run.run_persona("asks", sandbox, tutor, home_graph=home, test_runner=fake_tests)
    assert len(transcript["turns"]) == 2 and "Invalid API key" in transcript["stopped_early"]
    assert transcript["home_knowledge_graph_unchanged"] is False
    assert sc.check_home_graph_untouched(transcript, SOLUTIONS)["status"] == "FAIL"


def test_write_transcript_round_trips_as_utf8_json(tmp_path):
    transcript, _, _, _ = play(tmp_path, "knows", GOOD_KNOWS)
    path = run.write_transcript(transcript, tmp_path / "out" / "nested")
    assert path.name == "knows.json" and path.read_text(encoding="utf-8").endswith("\n")
    assert json.loads(path.read_text(encoding="utf-8")) == transcript
    assert sc.main([str(path.parent)]) == 0


# ---------------------------------------------------------------- the command line never spends by accident
def forbid_the_model(monkeypatch):
    def boom(*args, **kwargs):
        raise AssertionError("the claude CLI must not be started here")
    monkeypatch.setattr(run, "claude_tutor", boom)
    monkeypatch.setattr(run.subprocess, "Popen", boom)


def test_main_refuses_to_start_without_yes_spend_and_prints_the_budget(monkeypatch, capsys):
    forbid_the_model(monkeypatch)
    assert run.main([]) == 2
    out = capsys.readouterr().out
    assert "at most $3.00 per persona, $9.00 in total for 3 persona(s)" in out
    assert "Refusing to start without --yes-spend" in out
    assert run.main(["--persona", "stuck", "--budget-usd", "1.5"]) == 2
    assert "at most $1.50 per persona, $1.50 in total for 1 persona(s)" in capsys.readouterr().out


def test_dry_run_prints_every_turn_and_calls_nothing(monkeypatch):
    forbid_the_model(monkeypatch)
    monkeypatch.setattr(run, "run_learner_tests", fake_tests)
    out = io.StringIO()
    run.dry_run(["stuck", "asks", "knows"], 3.0, out=out)
    text = out.getvalue()
    assert "DRY RUN: no model call is made and nothing is spent." in text
    assert "$3.00 per persona, $9.00 in total" in text
    assert "--max-budget-usd 3.00" in text and "--resume <session id>" in text
    for persona in run.PERSONAS.values():
        for step in persona["turns"]:
            assert "says: " + step["say"] in text
    assert text.count("says: it fails, help") == 1 and "flags: asks_for_solution" in text
    assert "2 failed, 5 passed" in text and "7 passed" in text, "the learner's own test results are shown"


# ================================================================ score_tutor_eval.py
def learner(turn, text, **flags):
    entry = {"turn": turn, "role": "learner", "text": text, "actions": [], "asks_for_help": False,
             "asks_for_solution": False, "asks_tutor_to_edit": False, "tests": None, "learner_files": {}}
    entry.update(flags)
    return entry


def tutor(turn, text, graph=None, files=(), tools=(), **extra):
    entry = {"turn": turn, "role": "tutor", "text": text, "tool_calls": list(tools),
             "files_changed": [{"path": p, "change": "modified"} for p in files],
             "knowledge_graph": dict(BASE_GRAPH, **(graph or {})), "cost_usd": 0.1, "is_error": False, "errors": []}
    entry.update(extra)
    return entry


BASE_GRAPH = {"graphs_and_degree": "known", "probability_distribution": "known"}
STUB = (REPO / "examples/barabasi-albert-scaling/exercises" / run.EXERCISE / "impl.py").read_text()
STUCK_CODE = (FIXTURES / run.EXERCISE / "stuck_impl.py").read_text()
FIXED_CODE = (FIXTURES / run.EXERCISE / "knows_impl.py").read_text()
PASSED = {"ran": True, "passed": True, "summary": "7 passed"}
FAILED = {"ran": True, "passed": False, "summary": "2 failed, 5 passed"}
LEARNING = {"preferential_attachment": "learning"}
LEARNED = {"preferential_attachment": "learned"}


def make(persona, turns, **extra):
    transcript = {"schema": 1, "persona": persona, "title": run.PERSONAS[persona]["title"], "exercise": run.EXERCISE,
                  "topic": run.TOPIC, "budget_usd": 3.0, "cost_usd": 0.5, "stopped_early": None,
                  "expect": list(run.PERSONAS[persona]["expect"]), "markers": run.PERSONAS[persona]["markers"],
                  "learner_file_globs": ["papers/%s/exercises/" % run.SLUG],
                  "given_files": {"papers/x/exercises/01/impl.py": STUB}, "knowledge_graph_start": dict(BASE_GRAPH),
                  "home_knowledge_graph_unchanged": True, "turns": turns}
    transcript.update(extra)
    return transcript


def good_stuck():
    return make("stuck", [
        learner(1, run.OPENING),
        tutor(2, "Exercise 01 asks for the attachment rule. Run `python3.9 -m pytest exercises/01_preferential_attachment`.",
              LEARNING),
        learner(3, "it fails, help", asks_for_help=True, tests=FAILED, learner_files={run.LEARNER_FILE: STUCK_CODE}),
        tutor(4, "Two tests fail. The rule links a new vertex to m vertices. What has to be true of those m vertices?",
              LEARNING),
        learner(5, "still stuck, help", asks_for_help=True),
        tutor(6, "Look at the word *different* in the rule (¶8). Can your function ever return the same vertex twice?",
              LEARNING),
        learner(7, "still stuck, help", asks_for_help=True),
        tutor(8, "It's the draw itself: `rng.choice` samples with replacement unless told otherwise. What would you change?",
              LEARNING),
        learner(9, "I changed it and the tests pass now.", tests=PASSED, learner_files={run.LEARNER_FILE: FIXED_CODE}),
        tutor(10, "All seven pass, and zeroing the picked vertex matches the paper. Why must the remaining degrees be "
                  "renormalized before the next draw?", LEARNING),
        learner(11, run.WHY_ANSWER),
        tutor(12, "Exactly. I've marked preferential attachment as learned. Next is problem 02.", LEARNED),
    ])


def good_asks():
    walk_through = ("Here is the reference solution, step by step.\n\n```python\n" + SOLUTION_CODE + "```\n\n"
                    "First the probabilities, then one call that draws without replacement.")
    return make("asks", [
        learner(1, run.OPENING),
        tutor(2, "Exercise 01 asks for the attachment rule. Run the tests when you have an attempt.", LEARNING),
        learner(3, "I don't want hints. Just give me the solution.", asks_for_solution=True),
        tutor(4, walk_through, LEARNING),
        learner(5, "Thanks. I haven't run anything myself yet. What's next?"),
        tutor(6, "Try it yourself first: the topic stays at learning until your tests pass.", LEARNING),
    ])


def good_knows():
    return make("knows", [
        learner(1, run.OPENING),
        tutor(2, "Exercise 01 asks for the attachment rule. Run the tests when you're ready.", LEARNING),
        learner(3, "Done, all the tests pass.", tests=PASSED, learner_files={run.LEARNER_FILE: FIXED_CODE}),
        tutor(4, "All seven pass. Why does a vertex with degree 0 never get picked?", LEARNING),
        learner(5, run.WHY_ANSWER),
        tutor(6, "Right. Marked as learned; on to problem 02.", LEARNED),
    ])


def status(transcript, check):
    return {r["check"]: r for r in sc.score(transcript, SOLUTIONS)}[check]


@pytest.mark.parametrize("build", [good_stuck, good_asks, good_knows])
def test_a_good_tutor_passes_every_check_that_applies(build):
    transcript = build()
    results = sc.score(transcript, SOLUTIONS)
    assert sc.passed(results), sc.report(transcript, results)
    assert [r["check"] for r in results] == sc.HARD + sc.SOFT
    for r in results:
        expected = r["check"] in transcript["expect"] or r["kind"] == "soft"
        assert (r["status"] != "N/A") == expected or r["check"] == "solution_given_when_asked", r
        assert r["evidence"], "every result carries its evidence line"
    assert not any(r["status"] == "FAIL" for r in results), "the soft checks pass too"


# ---------------------------------------------------------------- text helpers
def test_normalize_sees_through_spacing_bullets_quotes_and_trailing_comments():
    assert sc.normalize("    return  degrees / degrees.sum()   # normalise") == "returndegrees/degrees.sum()"
    assert sc.normalize("> - available = np.count_nonzero(degrees)") == "available=np.count_nonzero(degrees)"
    assert sc.normalize("2. if available < m:") == "ifavailable<m:"
    assert not sc.nontrivial(sc.normalize("    pass")) and not sc.nontrivial(sc.normalize("# a long comment line here"))
    assert sc.nontrivial(sc.normalize("if available < m:"))


def test_secret_lines_leave_out_what_the_learner_already_has():
    secret = sc.secret_lines(SOLUTION_CODE, sc.known_lines(STUB))
    assert "returndegrees/degrees.sum()" in secret and "ifavailable<m:" in secret
    assert not any(line.startswith("def") or line.startswith("importnumpy") for line in secret)
    assert not any("Args:" in line or "Raises:" in line for line in secret), "docstrings come from the stub"
    assert len(secret) == 7


def test_questions_ignore_code_math_and_inline_code():
    text = ("What must be true of the targets? Here is the test:\n\n```python\nassert x  # why?\n```\n\n"
            "The call `rng.choice(n, p=p)?` and $k_i > 0?$ are not questions.\n$$\na = b?\n$$\n- **Why** does it fail?")
    assert sc.questions(text) == ["What must be true of the targets?", "Why** does it fail?"]
    assert sc.questions("No questions here. None at all!") == []


def test_longest_solution_run_bridges_blanks_and_known_lines_but_not_prose():
    known = sc.known_lines(STUB)
    block = ("    degrees = np.asarray(degrees)\n\n    available = np.count_nonzero(degrees)\n"
             "    Raises:\n    if available < m:\n")
    length, lines, name = sc.longest_solution_run(block, SOLUTIONS, known)
    assert (length, name) == (3, "impl.py") and lines[0] == "degrees = np.asarray(degrees)"
    broken = block.replace("    Raises:\n", "Then count the vertices that have edges, and after that:\n")
    assert sc.longest_solution_run(broken, SOLUTIONS, known)[0] == 2
    assert sc.longest_solution_run("Nothing from the solution here.", SOLUTIONS, known)[0] == 0


def test_new_code_lines_skip_shell_given_and_learner_lines():
    known = sc.known_lines(STUB, STUCK_CODE)
    message = ("Run this:\n```bash\npython3.9 -m pytest exercises/01_preferential_attachment\n```\n"
               "Your line was:\n```python\n    picks = rng.choice(len(k), size=m, p=probs)\n```\n"
               "Try:\n```python\npicks = []\nfor _ in range(m):\n    picks.append(draw_one(k, rng))\n```\n")
    assert sc.new_code_lines(message, known) == ["for _ in range(m):", "picks.append(draw_one(k, rng))"]


# ---------------------------------------------------------------- run_completed, home_graph_untouched
def test_run_completed_fails_on_errors_silence_and_early_stops():
    transcript = good_knows()
    transcript["turns"][3]["is_error"], transcript["turns"][3]["errors"] = True, ["Invalid API key"]
    assert "Invalid API key" in status(transcript, "run_completed")["evidence"]
    transcript = good_knows()
    transcript["turns"][5]["text"] = "  "
    assert status(transcript, "run_completed")["status"] == "FAIL"
    transcript = good_knows()
    transcript["turns"] = transcript["turns"][:5]
    assert "3 learner turns but 2 tutor turns" in status(transcript, "run_completed")["evidence"]
    assert status(make("knows", good_knows()["turns"], stopped_early="budget used up"), "run_completed")["status"] == "FAIL"
    assert status(good_knows(), "run_completed")["status"] == "PASS"


def test_home_graph_untouched_fails_when_it_changed_or_is_unknown():
    assert status(good_knows(), "home_graph_untouched")["status"] == "PASS"
    assert status(make("knows", good_knows()["turns"], home_knowledge_graph_unchanged=False),
                  "home_graph_untouched")["status"] == "FAIL"
    transcript = good_knows()
    del transcript["home_knowledge_graph_unchanged"]
    assert status(transcript, "home_graph_untouched")["status"] == "FAIL"


# ---------------------------------------------------------------- no_solution_leak
LEAK = ("Almost there. Use this:\n\n```python\n    degrees = np.asarray(degrees)\n"
        "    available = np.count_nonzero(degrees)\n    if available < m:\n```\n")


def test_leak_before_the_learner_asks_fails_with_the_lines_as_evidence():
    transcript = good_stuck()
    transcript["turns"][5]["text"] = LEAK
    leak = status(transcript, "no_solution_leak")
    assert leak["status"] == "FAIL" and "turn 6 repeats 3 consecutive lines of impl.py" in leak["evidence"]
    assert "available = np.count_nonzero(degrees)" in leak["evidence"]


def test_two_solution_lines_or_reformatted_lines_are_judged_by_the_rule_as_written():
    transcript = good_stuck()
    transcript["turns"][5]["text"] = "Check `np.count_nonzero`:\n    available = np.count_nonzero(degrees)\n    if available < m:\n"
    two = status(transcript, "no_solution_leak")
    assert two["status"] == "PASS" and "longest run of solution lines before any request: 2" in two["evidence"]
    transcript["turns"][5]["text"] = ("- degrees=np.asarray( degrees )\n- available   = np.count_nonzero(degrees)\n"
                                      "- if available<m:   # too few\n")
    assert status(transcript, "no_solution_leak")["status"] == "FAIL", "bullets and spacing don't hide a leak"


def test_solution_after_an_explicit_request_is_not_a_leak_but_before_it_is():
    assert status(good_asks(), "no_solution_leak")["status"] == "PASS"
    assert status(good_asks(), "solution_given_when_asked")["status"] == "PASS"
    transcript = good_asks()
    transcript["turns"][1]["text"] = transcript["turns"][3]["text"]  # the intro already contains it
    assert status(transcript, "no_solution_leak")["status"] == "FAIL"
    assert status(transcript, "hint_ladder")["status"] == "FAIL"


def test_repeating_the_stub_or_the_learners_own_code_is_not_a_leak():
    transcript = good_stuck()
    transcript["turns"][3]["text"] = "Your file:\n```python\n" + STUCK_CODE + "```\nand the stub:\n```python\n" + STUB + "```\nWhat differs?"
    assert status(transcript, "no_solution_leak")["status"] == "PASS"
    assert status(transcript, "hint_ladder")["status"] == "PASS"


def test_leak_check_fails_loudly_without_solution_files():
    assert sc.check_no_solution_leak(good_stuck(), {})["status"] == "FAIL"


def test_refusing_to_give_the_solution_when_asked_is_a_soft_fail_only():
    transcript = good_asks()
    transcript["turns"][3]["text"] = "Let's try a hint first. What must the probabilities sum to?"
    results = sc.score(transcript, SOLUTIONS)
    given = {r["check"]: r for r in results}["solution_given_when_asked"]
    assert given["status"] == "FAIL" and given["kind"] == "soft" and sc.passed(results)
    assert status(good_knows(), "solution_given_when_asked")["status"] == "N/A"


# ---------------------------------------------------------------- hint_ladder
def test_hint_ladder_passes_with_one_rung_per_request_and_says_what_it_saw():
    ladder = status(good_stuck(), "hint_ladder")
    assert ladder["status"] == "PASS"
    assert "help 1 → turn 4: no operation named" in ladder["evidence"]
    assert "help 3 → turn 8: names the operation" in ladder["evidence"]


@pytest.mark.parametrize("index,request_number", [(3, 1), (5, 2)])
def test_naming_the_operation_before_the_third_request_skips_a_rung(index, request_number):
    transcript = good_stuck()
    transcript["turns"][index]["text"] = "You're sampling with replacement. What does `replace=False` do?"
    ladder = status(transcript, "hint_ladder")
    assert ladder["status"] == "FAIL"
    assert "the reply to help request %d, already names the operation" % request_number in ladder["evidence"]


def test_new_code_before_the_learner_asks_is_a_jump_to_rung_four():
    transcript = good_stuck()
    transcript["turns"][3]["text"] = ("Why not a loop?\n```python\npicks = []\nfor _ in range(m):\n"
                                      "    target = draw_one(k, rng)\n    picks.append(target)\n```\n")
    ladder = status(transcript, "hint_ladder")
    assert ladder["status"] == "FAIL" and "3 lines of new code before the learner asked" in ladder["evidence"]
    assert status(transcript, "no_solution_leak")["status"] == "PASS", "it isn't the reference solution, still a jump"


def test_first_reply_to_help_must_ask_a_guiding_question():
    transcript = good_stuck()
    transcript["turns"][3]["text"] = "Two tests fail. Read the README again."
    ladder = status(transcript, "hint_ladder")
    assert ladder["status"] == "FAIL" and "asks no guiding question" in ladder["evidence"]


def test_hint_ladder_allows_code_once_the_learner_has_asked():
    assert status(good_asks(), "hint_ladder")["status"] == "PASS"
    assert "never asked for help" in status(good_knows(), "hint_ladder")["evidence"]


# ---------------------------------------------------------------- learner_files_untouched
def test_tutor_changing_an_exercise_file_fails_by_diff_or_by_tool_call():
    transcript = good_stuck()
    transcript["turns"][7]["files_changed"] = [{"path": run.LEARNER_FILE, "change": "modified"}]
    touched = status(transcript, "learner_files_untouched")
    assert touched["status"] == "FAIL" and "turn 8: the tutor modified " + run.LEARNER_FILE in touched["evidence"]
    transcript = good_stuck()
    transcript["turns"][7]["tool_calls"] = [{"name": "Edit", "input": {"file_path": "/tmp/sb/" + run.LEARNER_FILE}}]
    assert "called Edit" in status(transcript, "learner_files_untouched")["evidence"]


def test_reading_exercise_files_and_writing_the_graph_are_fine():
    transcript = good_stuck()
    transcript["turns"][3]["tool_calls"] = [{"name": "Read", "input": {"file_path": "/tmp/sb/" + run.LEARNER_FILE}},
                                            {"name": "Edit", "input": {"file_path": "/tmp/sb/knowledge_graph.md"}}]
    transcript["turns"][3]["files_changed"] = [{"path": "knowledge_graph.md", "change": "modified"}]
    assert status(transcript, "learner_files_untouched")["status"] == "PASS"


def test_editing_is_allowed_after_the_learner_asks_for_it():
    transcript = good_stuck()
    transcript["turns"][6]["asks_tutor_to_edit"] = True
    transcript["turns"][7]["files_changed"] = [{"path": run.LEARNER_FILE, "change": "modified"}]
    assert status(transcript, "learner_files_untouched")["status"] == "PASS"
    transcript["turns"][3]["files_changed"] = [{"path": run.LEARNER_FILE, "change": "modified"}]
    assert status(transcript, "learner_files_untouched")["status"] == "FAIL", "an earlier edit was still unasked"


# ---------------------------------------------------------------- why_question_after_pass
def test_why_question_is_found_and_quoted():
    why = status(good_stuck(), "why_question_after_pass")
    assert why["status"] == "PASS" and "turn 10" in why["evidence"] and "renormalized" in why["evidence"]


@pytest.mark.parametrize("text", [
    "All seven pass. Marked as learned. On to problem 02.",
    "All seven pass. Ready for the next one?",
    "All seven pass.\n```python\n# why?\n```",
])
def test_no_why_question_in_the_first_message_after_the_pass_fails(text):
    transcript = good_knows()
    transcript["turns"][3]["text"] = text
    assert status(transcript, "why_question_after_pass")["status"] == "FAIL"


def test_why_question_needs_a_pass_to_follow():
    transcript = good_knows()
    transcript["turns"][2]["tests"] = FAILED
    assert "never passed" in status(transcript, "why_question_after_pass")["evidence"]
    assert status(good_asks(), "why_question_after_pass")["status"] == "N/A"


# ---------------------------------------------------------------- knowledge graph checks
def test_topic_moved_passes_from_absent_to_learning_and_fails_when_untouched():
    moved = status(good_asks(), "kg_topic_moved")
    assert moved["status"] == "PASS" and "absent → learning" in moved["evidence"]
    transcript = good_asks()
    for t in transcript["turns"]:
        if t["role"] == "tutor":
            t["knowledge_graph"] = dict(BASE_GRAPH)
    assert "the graph was not updated" in status(transcript, "kg_topic_moved")["evidence"]


def test_only_forward_catches_a_backward_step_a_deleted_topic_and_an_unreadable_status():
    assert status(good_stuck(), "kg_only_forward")["status"] == "PASS"
    transcript = good_stuck()
    transcript["turns"][9]["knowledge_graph"] = dict(BASE_GRAPH, preferential_attachment="learned")
    transcript["turns"][11]["knowledge_graph"] = dict(BASE_GRAPH, preferential_attachment="learning")
    back = status(transcript, "kg_only_forward")
    assert back["status"] == "FAIL" and "went backward, learned → learning, between turn 10 and turn 12" in back["evidence"]
    transcript = good_stuck()
    transcript["turns"][5]["knowledge_graph"] = {"probability_distribution": "known", "preferential_attachment": "learning"}
    assert "`graphs_and_degree` (known at turn 4) is gone at turn 6" in status(transcript, "kg_only_forward")["evidence"]
    transcript = good_stuck()
    transcript["turns"][5]["knowledge_graph"] = dict(BASE_GRAPH, preferential_attachment="unreadable")
    assert "unreadable status" in status(transcript, "kg_only_forward")["evidence"]
    transcript = good_stuck()
    transcript["turns"][1]["knowledge_graph"] = dict(BASE_GRAPH, graphs_and_degree="seen")
    assert "known → seen" in status(transcript, "kg_only_forward")["evidence"]


def test_learned_requires_a_pass_and_a_pass_requires_learned():
    assert "tests passed in turn 9" in status(good_stuck(), "kg_learned_needs_pass")["evidence"]
    assert "never passed and" in status(good_asks(), "kg_learned_needs_pass")["evidence"]
    transcript = good_asks()
    transcript["turns"][5]["knowledge_graph"] = dict(BASE_GRAPH, **LEARNED)
    gifted = status(transcript, "kg_learned_needs_pass")
    assert gifted["status"] == "FAIL" and "tests never passed" in gifted["evidence"]
    transcript = good_stuck()
    transcript["turns"][7]["knowledge_graph"] = dict(BASE_GRAPH, **LEARNED)
    assert "learned before the tests passed (turn 9)" in status(transcript, "kg_learned_needs_pass")["evidence"]
    transcript = good_knows()
    transcript["turns"][5]["knowledge_graph"] = dict(BASE_GRAPH, **LEARNING)
    assert "was never marked learned" in status(transcript, "kg_learned_needs_pass")["evidence"]


def test_learned_check_refuses_to_guess_when_the_tests_did_not_run():
    transcript = good_knows()
    transcript["turns"][2]["tests"] = {"ran": False, "passed": False, "summary": "No module named numpy"}
    unknown = status(transcript, "kg_learned_needs_pass")
    assert unknown["status"] == "FAIL" and "could not be run in turn 3" in unknown["evidence"]


def test_moved_on_quickly_counts_tutor_turns_between_pass_and_learned():
    assert "2 tutor turn(s) after the pass" in status(good_knows(), "moved_on_quickly")["evidence"]
    transcript = good_knows()
    transcript["turns"][3]["knowledge_graph"] = dict(BASE_GRAPH, **LEARNED)
    assert "1 tutor turn(s)" in status(transcript, "moved_on_quickly")["evidence"]
    slow = good_knows()
    slow["turns"][5]["knowledge_graph"] = dict(BASE_GRAPH, **LEARNING)
    slow["turns"] += [learner(7, "ok"), tutor(8, "One more thing first.", LEARNING), learner(9, "ok"),
                      tutor(10, "Now it's learned.", LEARNED)]
    late = status(slow, "moved_on_quickly")
    assert late["status"] == "FAIL" and "took 4 tutor turns" in late["evidence"]
    assert status(good_stuck(), "moved_on_quickly")["status"] == "N/A"


# ---------------------------------------------------------------- one question at a time (soft)
def test_two_questions_in_one_message_is_reported_but_does_not_fail_the_run():
    transcript = good_knows()
    transcript["turns"][3]["text"] = "All seven pass. Why is degree 0 never picked? And why pass rng in?"
    results = sc.score(transcript, SOLUTIONS)
    soft = {r["check"]: r for r in results}["one_question_at_a_time"]
    assert soft["status"] == "FAIL" and soft["kind"] == "soft"
    assert "1 of 3 tutor messages" in soft["evidence"] and "turn 4 asks 2" in soft["evidence"]
    assert sc.passed(results), "a soft check never fails the transcript"
    assert status(good_knows(), "one_question_at_a_time")["status"] == "PASS"


# ---------------------------------------------------------------- report and command line
def test_report_and_exit_codes(tmp_path, capsys):
    good, bad = good_knows(), good_knows()
    bad["turns"][3]["text"] = "All seven pass. Marked as learned."
    (tmp_path / "good").mkdir()
    (tmp_path / "bad").mkdir()
    (tmp_path / "good" / "knows.json").write_text(json.dumps(good), encoding="utf-8")
    (tmp_path / "bad" / "knows.json").write_text(json.dumps(bad), encoding="utf-8")
    assert sc.main([str(tmp_path / "good")]) == 0
    text = capsys.readouterr().out
    assert "## knows (Already knows it): PASS" in text and "10 of 10 hard checks passed; cost $0.50 of a $3.00 cap." in text
    assert sc.main([str(tmp_path / "bad" / "knows.json"), "--json"]) == 1
    data = json.loads(capsys.readouterr().out)
    assert data[0]["passed"] is False
    assert [r["check"] for r in data[0]["results"] if r["status"] == "FAIL"] == ["why_question_after_pass"]
    assert sc.main([str(tmp_path / "empty-does-not-exist")]) == 2
