"""Tests for `knowledge_graph.py prereqs`: what a paper needs that the learner hasn't learned yet."""
import json
from pathlib import Path

import pytest

import knowledge_graph as kg

EXAMPLES = Path(__file__).resolve().parents[1] / "examples"

PAPER = """# {title}: concept graph

> **Source:** test.

## Map

```mermaid
flowchart TD
  a --> b
```

## Concepts (dependency order)

{entries}
"""


def make_paper(library, slug, title, concepts):
    """concepts: [(id, name, kind or None)]."""
    folder = library / slug
    folder.mkdir(parents=True)
    entries = "\n".join("### %s: %s\n\n%s- **Source:** §1\n" % (cid, name, "- **Kind:** %s\n" % kind if kind else "")
                        for cid, name, kind in concepts)
    (folder / "concept_graph.md").write_text(PAPER.format(title=title, entries=entries), encoding="utf-8")
    return folder


@pytest.fixture
def library(tmp_path):
    library = tmp_path / "home" / "papers"
    make_paper(library, "attention", "Attention Is All You Need", [
        ("softmax", "Softmax", "prerequisite"), ("dot_product", "Dot product", "prerequisite"),
        ("adam", "Adam optimizer", "prerequisite"), ("sdpa", "Scaled dot-product attention", "novel")])
    make_paper(library, "adam-paper", "Adam: A Method for Stochastic Optimization", [
        ("sgd", "Stochastic gradient descent", "prerequisite"), ("adam", "Adam", "novel")])
    make_paper(library, "bert", "BERT", [
        ("softmax", "Softmax", "prerequisite"), ("adam", "Adam optimizer", "prerequisite"),
        ("sdpa", "Scaled dot-product attention", "prerequisite"), ("mlm", "Masked language modelling", "novel")])
    make_paper(library, "softmax-notes", "Notes on Softmax", [("softmax", "Softmax", "core")])
    (library / "not-a-paper").mkdir()
    (library / "stray.txt").write_text("x")
    return library


@pytest.fixture
def graph(library):
    return library.parent / "knowledge_graph.md"


def prereqs(capsys, graph, paper, *options):
    capsys.readouterr()
    kg.main(["prereqs", str(paper), "--graph", str(graph), "--json"] + list(options))
    return json.loads(capsys.readouterr().out)


def test_lists_unlearned_prerequisites_with_the_papers_that_cover_them(library, graph, capsys):
    data = prereqs(capsys, graph, library / "bert", "--library", str(library))
    assert data["paper"] == "bert"
    assert [(m["id"], m["title"], m["status"]) for m in data["missing"]] == [
        ("softmax", "Softmax", "unseen"), ("adam", "Adam optimizer", "unseen"),
        ("sdpa", "Scaled dot-product attention", "unseen")]       # the paper's own order; `mlm` is taught, not needed
    covered = {m["id"]: m["covered_by"] for m in data["missing"]}
    # Papers that teach the topic come first, then those that also only need it. Never the paper itself.
    assert covered["softmax"] == [{"paper": "softmax-notes", "title": "Notes on Softmax"},
                                  {"paper": "attention", "title": "Attention Is All You Need"}]
    assert covered["adam"] == [{"paper": "adam-paper", "title": "Adam: A Method for Stochastic Optimization"},
                               {"paper": "attention", "title": "Attention Is All You Need"}]
    assert covered["sdpa"] == [{"paper": "attention", "title": "Attention Is All You Need"}]


def test_learned_topics_drop_out_and_other_statuses_are_reported(library, graph, capsys):
    kg.main(["seed", str(library / "attention"), "--graph", str(graph)])
    kg.main(["set", "softmax", "learned", "--evidence", "exercise 01 passed", "--graph", str(graph)])
    kg.main(["set", "adam", "known", "--evidence", "said known", "--graph", str(graph)])
    before = graph.read_text()
    data = prereqs(capsys, graph, library / "bert", "--library", str(library))
    assert [(m["id"], m["status"]) for m in data["missing"]] == [("adam", "known"), ("sdpa", "seen")]
    data = prereqs(capsys, graph, library / "bert", "--library", str(library), "--skip-known")
    assert [m["id"] for m in data["missing"]] == ["sdpa"]
    assert graph.read_text() == before, "prereqs only reads"


def test_nothing_missing_is_an_empty_list(library, graph, capsys):
    kg.main(["seed", str(library / "adam-paper"), "--graph", str(graph)])
    kg.main(["set", "sgd", "learned", "--evidence", "problem 01 accepted", "--graph", str(graph)])
    assert prereqs(capsys, graph, library / "adam-paper", "--library", str(library)) == {"paper": "adam-paper", "missing": []}
    kg.main(["prereqs", str(library / "adam-paper"), "--graph", str(graph), "--library", str(library)])
    assert "every prerequisite is learned" in capsys.readouterr().out


def test_a_concept_graph_without_kinds_counts_every_topic(tmp_path, graph, capsys):
    paper = make_paper(tmp_path / "elsewhere", "old-format", "An Old Paper", [("a", "A", None), ("b", "B", None)])
    data = prereqs(capsys, graph, paper, "--library", str(tmp_path / "no-such-library"))
    assert [m["id"] for m in data["missing"]] == ["a", "b"]
    assert all(m["covered_by"] == [] for m in data["missing"])
    assert not graph.exists(), "a missing knowledge graph means nothing is learned; it is not created"


def test_library_defaults_to_the_home_folder(library, monkeypatch, capsys):
    monkeypatch.setenv("RESEARCHER_PAL_HOME", str(library.parent))
    assert kg.library_path(None) == library
    capsys.readouterr()
    kg.main(["prereqs", str(library / "attention"), "--json"])
    data = json.loads(capsys.readouterr().out)
    assert {m["id"]: [c["paper"] for c in m["covered_by"]] for m in data["missing"]} == {
        "softmax": ["softmax-notes", "bert"], "dot_product": [], "adam": ["adam-paper", "bert"]}
    monkeypatch.delenv("RESEARCHER_PAL_HOME")
    assert kg.library_path(None) == Path.home() / "researcher-pal" / "papers"
    assert kg.library_path("~/x") == Path.home() / "x"


def test_readable_output_names_status_and_coverage(library, graph, capsys):
    capsys.readouterr()
    kg.main(["prereqs", str(library / "bert"), "--graph", str(graph), "--library", str(library)])
    out = capsys.readouterr().out
    assert out.splitlines()[0] == "BERT: 3 prerequisite(s) not learned yet"
    assert "unseen" in out and "covered by: Notes on Softmax (softmax-notes); Attention Is All You Need (attention)" in out


def test_without_a_concept_graph_it_fails(tmp_path, graph):
    (tmp_path / "empty").mkdir()
    with pytest.raises(SystemExit) as stop:
        kg.main(["prereqs", str(tmp_path / "empty"), "--graph", str(graph), "--json"])
    assert "no concept graph" in str(stop.value)


def test_on_the_example_papers(capsys):
    data = prereqs(capsys, EXAMPLES / "knowledge_graph.md", EXAMPLES / "barabasi-albert-scaling", "--library", str(EXAMPLES))
    assert data["paper"] == "barabasi-albert-scaling"
    ids = {m["id"]: m for m in data["missing"]}
    assert "power_law" not in ids                       # learned in the example graph
    assert ids["probability_distribution"]["status"] == "known"
    assert ids["probability_distribution"]["covered_by"] == [
        {"paper": "attention-is-all-you-need", "title": "Attention Is All You Need"}]
