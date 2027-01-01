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
    assert run(paper, "--no-run") == 0, failed()
    assert {"field", "notation section", "equations verified", "final exercise is tied to the paper", "quiz",
            "open questions"} <= set(warned())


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
