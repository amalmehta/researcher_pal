"""Tests for researcher-pal's compare_papers.py: two concept graphs lined up by topic ID."""
import json
import re
import subprocess
import sys
from pathlib import Path

import pytest

import compare_papers as cp

EXAMPLES = Path(__file__).resolve().parents[1] / "examples"

PAPER = """# {title}: concept graph

> **Source:** test.

## Map

```mermaid
flowchart TD
  x --> y
```

## Concepts (dependency order)

{entries}

## Open questions

### Not a concept (idea I-01)
"""


def make_paper(root, slug, title, concepts):
    folder = root / slug
    folder.mkdir(parents=True)
    entries = "\n".join("### %s: %s\n\n- **Kind:** core\n" % pair for pair in concepts)
    (folder / "concept_graph.md").write_text(PAPER.format(title=title, entries=entries), encoding="utf-8")
    return folder


@pytest.fixture
def pair(tmp_path):
    a = make_paper(tmp_path / "my papers", "attention", "Attention Is All You Need",
                   [("softmax", "Softmax"), ("sdpa", "Scaled dot-product attention"), ("adam", "Adam optimizer"),
                    ("mha", "Multi-head attention")])
    b = make_paper(tmp_path / "my papers", "bert", "BERT [2018] | pre-training",
                   [("mlm", "Masked language modelling"), ("adam", "Adam"), ("softmax", "The softmax function")])
    return a, b


def run(capsys, *argv):
    capsys.readouterr()
    cp.main([str(arg) for arg in argv])
    return capsys.readouterr().out


def test_json_shape_and_order(pair, capsys):
    data = json.loads(run(capsys, pair[0], pair[1], "--json"))
    assert data == {
        "a": {"slug": "attention", "title": "Attention Is All You Need"},
        "b": {"slug": "bert", "title": "BERT [2018] | pre-training"},
        "shared": [{"id": "softmax", "title": "Softmax"}, {"id": "adam", "title": "Adam optimizer"}],  # A's order and names
        "only_a": [{"id": "sdpa", "title": "Scaled dot-product attention"}, {"id": "mha", "title": "Multi-head attention"}],
        "only_b": [{"id": "mlm", "title": "Masked language modelling"}],
    }


def test_swapping_the_papers_swaps_the_sides(pair, capsys):
    one = json.loads(run(capsys, pair[0], pair[1], "--json"))
    two = json.loads(run(capsys, pair[1], pair[0], "--json"))
    assert two["a"] == one["b"] and two["only_a"] == one["only_b"] and two["only_b"] == one["only_a"]
    assert [t["id"] for t in two["shared"]] == ["adam", "softmax"]
    assert [t["title"] for t in two["shared"]] == ["Adam", "The softmax function"]


def test_skeleton_has_the_table_the_lists_and_three_empty_sections(pair, tmp_path, capsys):
    out = tmp_path / "comparisons" / "attention-vs-bert.md"
    message = run(capsys, pair[0], pair[1], "--out", out)
    assert "2 shared, 2 only in attention, 1 only in bert" in message
    text = out.read_text()
    assert text.startswith("# Attention Is All You Need and BERT [2018] | pre-training: comparison\n")
    headings = re.findall(r"^## (.+)$", text, flags=re.M)
    assert headings == ["Shared topics", "Only in Attention Is All You Need", "Only in BERT [2018] | pre-training",
                        "What each claims", "Where they agree", "Where they disagree"]
    for section in headings[3:]:
        assert "## %s\n\n_To be written from the papers._\n" % section in text
    assert text.count("_To be written from the papers._") == 3
    rows = [line for line in text.splitlines() if line.startswith("| `")]
    assert len(rows) == 2 and all(len(re.split(r"(?<!\\)\|", row)) == 5 for row in rows)
    assert rows[0] == ("| `softmax` | [Softmax](../my%20papers/attention/concept_graph.md#softmax-softmax) "
                       "| [The softmax function](../my%20papers/bert/concept_graph.md#softmax-the-softmax-function) |")
    assert "- `mlm`: [Masked language modelling](../my%20papers/bert/concept_graph.md#mlm-masked-language-modelling)" in text


def test_skeleton_links_point_at_real_files(pair, tmp_path, capsys):
    out = tmp_path / "compare.md"
    run(capsys, pair[0], pair[1], "--out", out)
    targets = re.findall(r"\]\(([^)#]+)#", out.read_text())
    assert targets and all((tmp_path / target.replace("%20", " ")).is_file() for target in targets)


def test_a_far_away_paper_is_linked_by_absolute_path(pair, tmp_path, capsys):
    out = tmp_path / "a" / "b" / "c" / "d" / "compare.md"
    run(capsys, pair[0], pair[1], "--out", out)
    assert "](%s/concept_graph.md#softmax-softmax)" % str(pair[0].resolve()).replace(" ", "%20") in out.read_text()


def test_out_and_json_together(pair, tmp_path, capsys):
    out = tmp_path / "compare.md"
    data = json.loads(run(capsys, pair[0], pair[1], "--json", "--out", out))
    assert len(data["shared"]) == 2 and out.is_file()


def test_no_shared_topics(tmp_path, capsys):
    a = make_paper(tmp_path, "a", "A", [("x", "X")])
    b = make_paper(tmp_path, "b", "B", [("y", "Y")])
    out = tmp_path / "c.md"
    data = json.loads(run(capsys, a, b, "--json", "--out", out))
    assert data["shared"] == [] and [t["id"] for t in data["only_a"]] == ["x"]
    assert "no topic ID in common" in out.read_text() and "| Topic |" not in out.read_text()


def test_readable_summary(pair, capsys):
    out = run(capsys, pair[0], pair[1])
    assert "shared (2)" in out and "only in attention (2)" in out and "only in bert (1)" in out


@pytest.mark.parametrize("which", ["missing", "same"])
def test_bad_arguments_fail_with_a_message(pair, tmp_path, which):
    other = tmp_path / "nothing-here" if which == "missing" else pair[0]
    with pytest.raises(SystemExit) as stop:
        cp.main([str(pair[0]), str(other)])
    assert "compare_papers:" in str(stop.value)


def test_the_two_example_papers(tmp_path):
    script = Path(cp.__file__)
    result = subprocess.run([sys.executable, str(script), str(EXAMPLES / "attention-is-all-you-need"),
                             str(EXAMPLES / "barabasi-albert-scaling"), "--json", "--out", str(tmp_path / "c.md")],
                            capture_output=True, text=True)
    assert result.returncode == 0, result.stderr
    data = json.loads(result.stdout)
    assert data["a"] == {"slug": "attention-is-all-you-need", "title": "Attention Is All You Need"}
    assert data["b"]["slug"] == "barabasi-albert-scaling"
    assert data["shared"] == [{"id": "probability_distribution", "title": "Probability distributions"}]
    assert {"sdpa", "mha"} <= {t["id"] for t in data["only_a"]}
    assert {"ba_model", "power_law"} <= {t["id"] for t in data["only_b"]}
    assert "(idea" not in json.dumps(data), "the ideas under Open questions are not concepts"
    assert (tmp_path / "c.md").read_text().count(cp.TO_WRITE) == 3
