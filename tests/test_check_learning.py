"""Tests for researcher-pal's check_learning.py.

The integration tests copy the Barabasi-Albert example, break one thing, and require the checker to report it,
so they prove the checker catches real problems rather than only passing good material.
"""
import shutil
import sys
from pathlib import Path

import pytest

import check_learning as cl

ROOT = Path(__file__).resolve().parents[1]
EXAMPLE = ROOT / "examples" / "barabasi-albert-scaling"
HAS_JS = cl.js_engine() is not None


@pytest.fixture(autouse=True)
def clear_results():
    cl.RESULTS.clear()
    yield
    cl.RESULTS.clear()


def failed():
    return {check: detail for status, check, detail in cl.RESULTS if status == "FAIL"}


# ---------------------------------------------------------------- Mermaid rules
GOOD = """flowchart TD
  classDef core fill:#dbeafe
  classDef novel fill:#fef3c7
  subgraph S3["§3 Model (main)"]
    sdpa["Scaled dot-product attention 🎬"]:::novel
  end
  softmax["Softmax & friends"]:::core
  softmax --> sdpa
"""


def test_a_template_diagram_passes():
    problems, nodes, edges = cl.lint_mermaid(GOOD)
    assert problems == []
    assert nodes["sdpa"] == ("Scaled dot-product attention 🎬", "novel")
    assert ("softmax", "sdpa") in edges


@pytest.mark.parametrize("change, expected", [
    (('softmax["Softmax & friends"]', 'softmax[Softmax]'), "isn't in double quotes"),
    (('softmax["Softmax & friends"]', 'end["Softmax"]'), "reserved word"),
    (('"Softmax & friends"', '"a <b> c"'), "`<` or `>`"),
    (('"Softmax & friends"', '"$\\sqrt{d_k}$"'), "LaTeX"),
    ((":::core", ":::missing"), "has no classDef"),
    (("  end\n", ""), "never closed"),
    (("softmax --> sdpa", "softmax --> sdap"), "never defined"),
    (("softmax --> sdpa", "softmax --oops"), "circle/cross edge"),
    (('"Softmax & friends"', '"say "hi"'), "unbalanced"),
    (("flowchart TD", "graph LR"), "flowchart TD"),
])
def test_each_rule_is_enforced(change, expected):
    problems, _, _ = cl.lint_mermaid(GOOD.replace(*change))
    assert any(expected in p for p in problems), problems


def test_github_anchor():
    assert cl.github_anchor("sdpa: Scaled dot-product attention") == "sdpa-scaled-dot-product-attention"
    assert cl.github_anchor("ba_model: Growth + preferential attachment 🎬") == "ba_model-growth--preferential-attachment-"


# ---------------------------------------------------------------- a broken copy of a real example
@pytest.fixture
def paper(tmp_path):
    copy = tmp_path / "ba"
    shutil.copytree(EXAMPLE, copy, ignore=shutil.ignore_patterns("paper.pdf", "__pycache__", ".pytest_cache"))
    return copy


def run(paper, *extra):
    sys_argv = sys.argv
    sys.argv = ["check_learning.py", str(paper), "--python", sys.executable] + list(extra)
    try:
        with pytest.raises(SystemExit) as exit_info:
            cl.main()
    finally:
        sys.argv = sys_argv
    return exit_info.value.code


def edit(path, old, new):
    text = path.read_text()
    assert old in text, (path, old)
    path.write_text(text.replace(old, new, 1))


def test_the_example_passes(paper):
    assert run(paper, "--no-run") == 0, failed()


def test_an_uncited_entry_fails(paper):
    edit(paper / "concept_graph.md", '- **Source:** ¶3 ("the probability $P(k)$ that a vertex in the network interacts '
                                     'with $k$ other vertices"), Figs. 1–2', "- **Source:** the introduction")
    assert run(paper, "--no-run") == 1
    assert "degree_distribution" in failed()["every entry cites the paper"]


def test_a_node_without_an_entry_fails(paper):
    edit(paper / "concept_graph.md", "  subgraph model[", '  orphan["An idea with no entry"]:::core\n  subgraph model[')
    assert run(paper, "--no-run") == 1
    assert "orphan" in failed()["map and entries match"]


def test_a_broken_anchor_fails(paper):
    edit(paper / "concept_graph.md", "(#", "(#no-such-heading-")
    assert run(paper, "--no-run") == 1
    assert "#no-such-heading-" in failed()["links and anchors resolve"]


def test_a_stub_that_is_the_solution_fails(paper):
    shutil.copy(paper / ".solutions" / "01_preferential_attachment" / "impl.py",
                paper / "exercises" / "01_preferential_attachment" / "impl.py")
    assert run(paper, "--no-run") == 1
    assert "01_preferential_attachment" in failed()["solutions stay hidden"]


def test_a_test_file_that_cannot_be_collected_fails(paper):
    # The stub "fails" either way; this must not count, because the tests never ran.
    edit(paper / "exercises" / "01_preferential_attachment" / "test_impl.py", "def ", "def broken syntax(:\ndef ")
    assert run(paper) == 1
    assert "never really ran" in failed()["stubs fail, solutions pass"]


def test_a_wrong_solution_fails(paper):
    solution = paper / ".solutions" / "01_preferential_attachment" / "impl.py"
    solution.write_text(solution.read_text() + "\n\ndef _sabotage():\n    pass\n" +
                        "".join("\n%s = None" % name for name in ("attachment_probabilities",)))
    assert run(paper) == 1
    assert "01_preferential_attachment" in failed()["stubs fail, solutions pass"]


@pytest.mark.skipif(not HAS_JS, reason="needs node or JavaScriptCore")
def test_an_animation_that_throws_fails(paper):
    page = paper / "animations" / "ba_model.html"
    edit(page, "function draw({ S, C, step, p, params, lerp, during, fmt }) {",
         "function draw({ S, C, step, p, params, lerp, during, fmt }) {\n  if (step === 2) undefinedHelper();")
    assert run(paper, "--no-run") == 0  # structure alone can't see it
    cl.RESULTS.clear()
    assert run(paper) == 1
    assert "draw() throws at step 3" in failed()["animation ba_model.html"]


@pytest.mark.skipif(not HAS_JS, reason="needs node or JavaScriptCore")
def test_a_slider_that_does_nothing_fails(paper):
    edit(paper / "animations" / "ba_model.html", "const PARAMS = [",
         'const PARAMS = [\n  { id: "unused", label: "Unused", min: 0, max: 9, step: 1, value: 3, paperValue: 3, help: "" },')
    assert run(paper) == 1
    assert "slider unused doesn't change the picture" in failed()["animation ba_model.html"]


@pytest.mark.skipif(not HAS_JS, reason="needs node or JavaScriptCore")
def test_nan_in_the_drawing_fails(paper):
    edit(paper / "animations" / "ba_model.html", "function draw({ S, C, step, p, params, lerp, during, fmt }) {",
         "function draw({ S, C, step, p, params, lerp, during, fmt }) {\n  S.circle(0 / 0, 10, 5);")
    assert run(paper) == 1
    assert "bad SVG attribute values" in failed()["animation ba_model.html"]


# ---------------------------------------------------------------- the newer parts: warnings for old papers, failures for wrong ones
import json  # noqa: E402


def warned():
    return {check: detail for status, check, detail in cl.RESULTS if status == "WARN"}


def test_an_older_paper_without_the_new_files_warns_but_passes(paper):
    (paper / "verification.md").unlink()
    shutil.rmtree(paper / "quiz")
    (paper / ".solutions" / "quiz.json").unlink()
    graph = paper / "concept_graph.md"
    text = graph.read_text().replace("> **Field:** Network science\n", "")
    start, end = text.index("## Notation"), text.index("## Concepts")
    text = text[:start] + text[end:]
    graph.write_text(text[:text.index("## Open questions and extensions")])  # that section links into ideas/
    shutil.rmtree(paper / "ideas")
    edit(paper / "exercises" / "03_final_scale_free" / "README.md", "## Compared with the paper", "## Numbers")
    shutil.rmtree(paper / "review")
    remove_stretch(paper)
    assert run(paper, "--no-run") == 0, failed()
    assert {"field", "notation section", "equations verified", "final exercise is tied to the paper", "quiz",
            "open questions", "review questions", "stretch exercise"} <= set(warned())


STRETCH = "04_starting_edges"
STRETCH_MENTION = (",\n  `exercises/04_starting_edges/` (stretch, optional: the law without the "
                   "$\\sum_j k_j \\approx 2mt$ shortcut)")


def remove_stretch(paper):
    """Take the stretch exercise out, as in a paper analyzed before there was one."""
    shutil.rmtree(paper / "exercises" / STRETCH)
    shutil.rmtree(paper / ".solutions" / STRETCH)
    graph = paper / "concept_graph.md"
    if STRETCH_MENTION in graph.read_text():
        edit(graph, STRETCH_MENTION, "")


def test_require_verification_turns_the_warning_into_a_failure(paper):
    (paper / "verification.md").unlink()
    assert run(paper, "--no-run", "--require-verification") == 1
    assert "not verified against the page" in failed()["equations verified"]


def test_an_equation_without_a_verdict_fails(paper):
    edit(paper / "verification.md", "| not checked (example predates this pass) |", "|  |")
    assert run(paper, "--no-run") == 1
    assert "no page-check verdict" in failed()["equations verified"]


def test_an_equation_changed_after_verification_fails(paper):
    edit(paper / "concept_graph.md", r"\Pi(k_i) = \frac{k_i}{\sum_j k_j}", r"\Pi(k_i) = \frac{k_i^2}{\sum_j k_j}")
    assert run(paper, "--no-run") == 1
    assert "out of date" in failed()["equations verified"]


def change_quiz(paper, name, change):
    path = paper / name
    data = json.loads(path.read_text())
    change(data)
    path.write_text(json.dumps(data))


def test_a_quiz_with_the_answer_in_the_learners_file_fails(paper):
    change_quiz(paper, "quiz/questions.json", lambda d: d["questions"][0].update(correct=1))
    assert run(paper, "--no-run") == 1
    assert "answer fields: correct" in failed()["quiz answers stay hidden"]


def test_a_quiz_explanation_in_the_learners_file_fails(paper):
    why = json.loads((paper / ".solutions" / "quiz.json").read_text())["answers"]["q03"]["why"]
    change_quiz(paper, "quiz/questions.json", lambda d: d["questions"][2].update(question=d["questions"][2]["question"] + " " + why))
    assert run(paper, "--no-run") == 1
    assert "explanation appears" in failed()["quiz answers stay hidden"]


def test_a_quiz_whose_answers_share_one_position_fails(paper):
    change_quiz(paper, ".solutions/quiz.json", lambda d: [a.update(correct=1) for a in list(d["answers"].values())[:6]])
    assert run(paper, "--no-run") == 1
    assert "spread the correct answers" in failed()["quiz answers"]


@pytest.mark.parametrize("change, check, expected", [
    (lambda d: d["questions"].__delitem__(slice(0, 3)), "quiz questions", "6 questions"),
    (lambda d: d["questions"][1].update(id="q01"), "quiz questions", "duplicate ids: q01"),
    (lambda d: d["questions"][1].update(concept="no_such_concept"), "quiz questions", "isn't in the concept graph"),
    (lambda d: d["questions"][1]["options"].pop(), "quiz questions", "exactly 4 options"),
    (lambda d: d["questions"][1].update(source="the introduction"), "quiz questions", "should cite the paper"),
])
def test_quiz_questions_are_validated(paper, change, check, expected):
    change_quiz(paper, "quiz/questions.json", change)
    assert run(paper, "--no-run") == 1
    assert expected in failed()[check], failed()


@pytest.mark.parametrize("change, expected", [
    (lambda d: d["answers"].pop("q02"), "q02 has no answer"),
    (lambda d: d["answers"]["q02"].update(correct=4), '"correct" must be 0, 1, 2 or 3'),
    (lambda d: d["answers"]["q02"].update(why=""), '"why" is empty'),
])
def test_quiz_answers_are_validated(paper, change, expected):
    change_quiz(paper, ".solutions/quiz.json", change)
    assert run(paper, "--no-run") == 1
    assert expected in failed()["quiz answers"], failed()


def test_open_questions_must_be_three_and_cited(paper):
    (paper / "ideas" / "open_questions.md").write_text(
        "# Open questions: X\n\n> From the paper alone, with no literature check.\n\n" +
        "".join("## %d. Why?\n\n**Raised by:** ¶%d\n\n**What would settle it:** an experiment\n\n" % (n, n) for n in (1, 2)))
    assert run(paper, "--no-run") == 0
    assert "exactly 3 questions" in warned()["open questions"]


@pytest.mark.skipif(not HAS_JS, reason="needs node or JavaScriptCore")
def test_the_examples_prediction_is_counted_and_does_not_block(paper):
    assert run(paper, "--no-tests") == 0, failed()
    assert any("1 prediction:" in detail for status, check, detail in cl.RESULTS if check == "animation ba_model.html")


@pytest.mark.skipif(not HAS_JS, reason="needs node or JavaScriptCore")
@pytest.mark.parametrize("old, new, expected", [
    ("answer: 1,", "answer: 3,", "isn't the index of an option"),
    ("answer: 1,", "answer: 1, options: ['only one'],", "needs 2-4 options"),
    ('explain: "¶9', 'explain: "", unused: "¶9', "explain is empty"),
])
def test_a_malformed_prediction_fails(paper, old, new, expected):
    edit(paper / "animations" / "ba_model.html", old, new)
    assert run(paper, "--no-tests") == 1
    assert expected in failed()["animation ba_model.html"], failed()


# ---------------------------------------------------------------- review questions
def passed():
    return {check: detail for status, check, detail in cl.RESULTS if status == "PASS"}


def change_review(paper, change):
    change_quiz(paper, "review/questions.json", change)


def test_the_examples_review_questions_pass(paper):
    assert run(paper, "--no-run") == 0, failed()
    assert "14 questions" in passed()["review questions"]
    # probability_distribution is drawn as already known, so it needs no question here.
    assert "review questions cover the topics" not in warned()


def test_review_topics_are_the_knowledge_graphs_topic_ids(paper):
    import knowledge_graph
    topics = {q["topic"] for q in json.loads((paper / "review" / "questions.json").read_text())["questions"]}
    assert topics <= {concept_id for concept_id, _ in knowledge_graph.read_paper(paper)["concepts"]}


@pytest.mark.parametrize("change, expected", [
    (lambda d: d["questions"][0].update(topic="no_such_topic"), "topic `no_such_topic` isn't a concept ID"),
    (lambda d: d["questions"][0].update(answer="  "), '`graphs_and_degree`: missing or empty "answer"'),
    (lambda d: d["questions"][1].pop("question"), '`power_law`: missing or empty "question"'),
    (lambda d: d["questions"][2].update(topic=""), 'question 3: missing or empty "topic"'),
    (lambda d: d["questions"][3].update(answer=["a list"]), 'missing or empty "answer"'),
    (lambda d: d["questions"].append(dict(d["questions"][0])), "more than one question for: graphs_and_degree"),
    (lambda d: d["questions"].append("not an object"), "question 15 isn't an object"),
    (lambda d: d.update(questions={"growth": "a dict, not a list"}), 'should be {"questions": ['),
])
def test_review_questions_are_validated(paper, change, expected):
    change_review(paper, change)
    assert run(paper, "--no-run") == 1
    assert expected in failed()["review questions"], failed()


def test_review_questions_that_are_not_json_fail(paper):
    (paper / "review" / "questions.json").write_text("{not json")
    assert run(paper, "--no-run") == 1
    assert "isn't valid JSON" in failed()["review questions"]


def test_a_topic_without_a_review_question_warns(paper):
    change_review(paper, lambda d: d["questions"].__delitem__(slice(0, 2)))
    assert run(paper, "--no-run") == 0, failed()
    assert warned()["review questions cover the topics"] == "no question for: graphs_and_degree, power_law"


# ---------------------------------------------------------------- the stretch exercise
def test_the_stretch_exercise_is_counted_apart(paper):
    assert run(paper, "--no-run") == 0, failed()
    assert passed()["exercise files"].startswith("3 exercises (2 coded) and 1 stretch exercise (04_starting_edges)")
    assert "stretch exercise" not in warned()
    assert "progress" not in passed()  # no progress.json in the example


def test_only_the_readme_title_marks_a_stretch_exercise(paper):
    assert cl.is_stretch(paper / "exercises" / STRETCH)
    assert not cl.is_stretch(paper / "exercises" / "03_final_scale_free")
    readme = paper / "exercises" / "01_preferential_attachment" / "README.md"
    readme.write_text(readme.read_text() + "\nThis one is a bit of a (stretch, optional) read.\n")
    assert not cl.is_stretch(readme.parent), "only the title counts, not a mention further down"


def test_without_the_mark_it_is_an_ordinary_exercise_and_the_paper_has_no_stretch(paper):
    edit(paper / "exercises" / STRETCH / "README.md", " (stretch, optional)", "")
    assert run(paper, "--no-run") == 0, failed()
    assert passed()["exercise files"].startswith("4 exercises (3 coded), each")
    assert "no stretch exercise" in warned()["stretch exercise"]


def test_a_stretch_exercise_must_say_why_it_is_harder(paper):
    edit(paper / "exercises" / STRETCH / "README.md", "**Why this one is harder:**", "**Note:**")
    assert run(paper, "--no-run") == 1
    assert "no `**Why this one is harder:**` line" in failed()["exercise files"]


def test_nothing_may_build_on_the_stretch_exercise(paper):
    impl = paper / "exercises" / "03_final_scale_free" / "impl.py"
    impl.write_text(impl.read_text() + '\nextra = load("%s")\n' % STRETCH)
    assert run(paper, "--no-run") == 1
    assert "03_final_scale_free loads it" in failed()["exercise files"]


def test_a_stretch_exercise_must_still_have_its_solution(paper):
    shutil.rmtree(paper / ".solutions" / STRETCH)
    assert run(paper, "--no-run") == 1
    assert "04_starting_edges has no reference solution" in failed()["exercise files"]


def test_a_stretch_exercise_that_is_not_last_warns(paper):
    edit(paper / "exercises" / STRETCH / "README.md", " (stretch, optional)", "")
    edit(paper / "exercises" / "02_derive_degree_exponent" / "README.md",  # a worked problem nothing loads
         "# 02 · Deriving γ = 3 (worked problem)", "# 02 · Deriving γ = 3 (stretch, optional)\n\n"
                                                   "**Why this one is harder:** it isn't; this is a test.")
    assert run(paper, "--no-run") == 0, failed()
    assert "should be the last folder" in warned()["stretch exercise"]


def test_two_stretch_exercises_warn(paper):
    edit(paper / "exercises" / "02_derive_degree_exponent" / "README.md",  # a worked problem nothing loads
         "# 02 · Deriving γ = 3 (worked problem)", "# 02 · Deriving γ = 3 (stretch, optional)\n\n"
                                                   "**Why this one is harder:** it isn't; this is a test.")
    assert run(paper, "--no-run") == 0, failed()
    assert "2 stretch exercises" in warned()["stretch exercise"]


def test_the_final_exercise_is_still_the_last_ordinary_one(paper):
    # The stretch folder comes after it, and must not hide the final exercise from its own check.
    edit(paper / "exercises" / "03_final_scale_free" / "README.md", "## Compared with the paper", "## Numbers")
    assert run(paper, "--no-run") == 0, failed()
    assert "03_final_scale_free" in warned()["final exercise is tied to the paper"]


def write_progress(paper, statuses):
    (paper / "progress.json").write_text(json.dumps({"exercises": {
        name: {"status": status, "updated": "2026-01-01T00:00:00Z", "runs": 1, "hints": 0}
        for name, status in statuses.items()}}))


def test_progress_counts_the_ordinary_exercises_and_reports_the_stretch_one_apart(paper):
    write_progress(paper, {"01_preferential_attachment": "passed", "02_derive_degree_exponent": "passed",
                           "03_final_scale_free": "passed", STRETCH: "failed"})
    assert run(paper, "--no-run") == 0, failed()
    assert passed()["progress"] == ("3 of 3 exercises passed; stretch (optional, not counted): "
                                    "04_starting_edges failed")


def test_a_passed_stretch_exercise_does_not_stand_in_for_an_ordinary_one(paper):
    write_progress(paper, {"01_preferential_attachment": "passed", STRETCH: "passed"})
    assert run(paper, "--no-run") == 0, failed()
    assert passed()["progress"].startswith("1 of 3 exercises passed; stretch (optional, not counted): 04_starting_edges passed")


def test_an_untried_stretch_exercise_is_reported_as_not_started(paper):
    write_progress(paper, {"01_preferential_attachment": "started"})
    assert run(paper, "--no-run") == 0, failed()
    assert passed()["progress"].endswith("04_starting_edges not started")


def test_an_unreadable_progress_file_warns_and_is_left_alone(paper):
    (paper / "progress.json").write_text("{half a file")
    assert run(paper, "--no-run") == 0, failed()
    assert "isn't valid JSON" in warned()["progress"]
    assert (paper / "progress.json").read_text() == "{half a file"


def test_a_stretch_exercise_whose_solution_fails_its_tests_fails(paper):
    solution = paper / ".solutions" / STRETCH / "impl.py"
    edit(solution, "return 2 * m * t + m0 * (m0 - 1)", "return 2 * m * t")
    assert run(paper) == 1
    assert "04_starting_edges: the reference solution fails its tests" in failed()["stubs fail, solutions pass"]


# ---------------------------------------------------------------- --missing: what an older paper lacks
def missing(paper, capsys, *extra):
    capsys.readouterr()
    code = run(paper, "--missing", *extra)
    return code, capsys.readouterr().out


def make_old(paper):
    """Strip everything a paper analyzed before the newer parts would lack."""
    (paper / "verification.md").unlink()
    shutil.rmtree(paper / "quiz")
    (paper / ".solutions" / "quiz.json").unlink()
    shutil.rmtree(paper / "review")
    shutil.rmtree(paper / "ideas")
    remove_stretch(paper)
    edit(paper / "concept_graph.md", "> **Field:** Network science\n", "")


def test_nothing_is_missing_from_the_example(paper, capsys):
    code, out = missing(paper, capsys, "--json")
    assert code == 0 and json.loads(out) == {"missing": []}
    assert cl.RESULTS == [], "--missing runs no checks"
    code, out = missing(paper, capsys)
    assert code == 0 and "Nothing missing" in out


def test_an_older_paper_lists_every_missing_part(paper, capsys):
    make_old(paper)
    code, out = missing(paper, capsys, "--json")
    assert code == 0, "--missing exits 0 whatever it finds"
    assert json.loads(out) == {"missing": ["quiz", "open_questions", "verification", "fields", "review_questions",
                                           "stretch"]}
    code, out = missing(paper, capsys)
    assert code == 0
    for key in ("quiz", "open_questions", "verification", "fields", "review_questions", "stretch"):
        assert "- %s: " % key in out


@pytest.mark.parametrize("remove, key", [
    (lambda p: (p / ".solutions" / "quiz.json").unlink(), "quiz"),
    (lambda p: (p / "quiz" / "questions.json").unlink(), "quiz"),
    (lambda p: (p / "verification.md").unlink(), "verification"),
    (lambda p: edit(p / "concept_graph.md", "> **Field:** Network science\n", ""), "fields"),
    (lambda p: shutil.rmtree(p / "review"), "review_questions"),
    (remove_stretch, "stretch"),
    (lambda p: edit(p / "exercises" / STRETCH / "README.md", " (stretch, optional)", ""), "stretch"),
])
def test_each_missing_part_is_reported_alone(paper, capsys, remove, key):
    remove(paper)
    code, out = missing(paper, capsys, "--json")
    assert code == 0 and json.loads(out) == {"missing": [key]}


def test_the_full_ideas_report_stands_in_for_the_open_questions(paper, capsys):
    assert (paper / "ideas" / "ideas.md").exists() and not (paper / "ideas" / "open_questions.md").exists()
    assert json.loads(missing(paper, capsys, "--json")[1]) == {"missing": []}
    (paper / "ideas" / "ideas.md").rename(paper / "ideas" / "open_questions.md")
    assert json.loads(missing(paper, capsys, "--json")[1]) == {"missing": []}
    (paper / "ideas" / "open_questions.md").unlink()
    assert json.loads(missing(paper, capsys, "--json")[1]) == {"missing": ["open_questions"]}


def test_a_paper_without_exercises_is_not_missing_a_stretch_one(paper, capsys):
    shutil.rmtree(paper / "exercises")
    assert json.loads(missing(paper, capsys, "--json")[1]) == {"missing": []}


def test_missing_changes_nothing_in_the_folder(paper, capsys):
    make_old(paper)
    before = {f: f.read_bytes() for f in sorted(paper.rglob("*")) if f.is_file()}
    missing(paper, capsys, "--json")
    assert {f: f.read_bytes() for f in sorted(paper.rglob("*")) if f.is_file()} == before


def test_missing_needs_a_concept_graph(paper, capsys):
    (paper / "concept_graph.md").unlink()
    code, out = missing(paper, capsys, "--json")
    assert code == 2 and out == ""


def test_json_goes_with_missing(paper):
    assert run(paper, "--json") == 2
