"""Tests for researcher-pal's knowledge_graph.py.

Most tests build small paper folders in a temp directory and drive the script through its command line, the
way the skill and the Mac app do. The rest run it on the repo's example graph and example papers.
"""
import json
import shutil
from pathlib import Path

import pytest

import knowledge_graph as kg

ROOT = Path(__file__).resolve().parents[1]
EXAMPLES = ROOT / "examples"

PAPER = """# {title}: concept graph

> **Source:** test.
{field}
## Map

```mermaid
flowchart TD
  classDef core fill:#dbeafe
{nodes}
{edges}
```

## Coverage

| Paper item | What it is | Concept(s) |
|---|---|---|

## Concepts (dependency order)

{entries}
"""


def make_paper(folder, title, concepts, edges=(), field=None):
    """A paper folder whose concept graph has the given {id: name} concepts."""
    folder.mkdir(parents=True)
    (folder / "concept_graph.md").write_text(PAPER.format(
        title=title, field="> **Field:** %s\n" % field if field else "",
        nodes="\n".join('  %s["%s"]:::core' % pair for pair in concepts.items()),
        edges="\n".join("  %s --> %s" % edge for edge in edges),
        entries="\n".join("### %s: %s\n\n- **Kind:** core\n" % pair for pair in concepts.items())), encoding="utf-8")
    return folder


def run(graph, *argv):
    """Run one command; returns the exit code (0 when the command returns normally)."""
    try:
        kg.main(list(argv) + ["--graph", str(graph)])
    except SystemExit as stop:
        return stop.code
    return 0


def listing(graph, capsys):
    capsys.readouterr()
    assert run(graph, "list", "--json") == 0
    return json.loads(capsys.readouterr().out)


def topic(data, topic_id):
    return next(t for t in data["topics"] if t["id"] == topic_id)


@pytest.fixture
def papers(tmp_path):
    attention = make_paper(tmp_path / "papers" / "attention paper", "Attention Is All You Need",
                           {"softmax": "Softmax", "sdpa": "Scaled dot-product attention", "mha": "Multi-head attention"},
                           [("softmax", "sdpa"), ("sdpa", "mha")], field="Deep learning")
    policy = make_paper(tmp_path / "papers" / "policy-gradients", "Policy Gradients",
                        {"softmax": "Softmax function", "policy": "Softmax policy"}, [("softmax", "policy")])
    return attention, policy


@pytest.fixture
def graph(tmp_path):
    return tmp_path / "home" / "knowledge_graph.md"


# ---------------------------------------------------------------- seed
def test_seed_creates_the_file_with_seen_topics(graph, papers, capsys):
    assert run(graph, "seed", str(papers[0]), "--date", "2026-01-02") == 0
    data = listing(graph, capsys)
    assert [t["id"] for t in data["topics"]] == ["mha", "sdpa", "softmax"]
    assert {t["status"] for t in data["topics"]} == {"seen"}
    assert {t["field"] for t in data["topics"]} == {"Deep learning"}
    assert topic(data, "sdpa")["prerequisites"] == ["softmax"]
    assert topic(data, "sdpa")["updated"] == "2026-01-02"
    text = graph.read_text(encoding="utf-8")
    assert "> **Last updated:** 2026-01-02" in text
    assert "| `sdpa`: Scaled dot-product attention | \U0001F441 seen | Deep learning | [Attention Is All You Need](" in text
    assert 'sdpa["Scaled dot-product attention"]:::seen' in text
    assert "classDef seen " in text
    assert run(graph, "check") == 0


def test_seed_links_are_absolute_with_the_heading_anchor(graph, papers, capsys):
    run(graph, "seed", str(papers[0]))
    link = topic(listing(graph, capsys), "sdpa")["papers"][0]
    assert link == {"title": "Attention Is All You Need",
                    "path": str((papers[0] / "concept_graph.md").resolve()),
                    "anchor": "sdpa-scaled-dot-product-attention"}
    # The folder name has a space, which a Markdown link target can't hold unencoded.
    assert "attention%20paper/concept_graph.md#sdpa-scaled-dot-product-attention)" in graph.read_text(encoding="utf-8")


def test_seeding_two_papers_that_share_a_topic_merges_them(graph, papers, capsys):
    run(graph, "seed", str(papers[0]))
    run(graph, "set", "softmax", "learned", "--evidence", "exercise 01 passed")
    run(graph, "seed", str(papers[1]))
    data = listing(graph, capsys)
    assert len(data["topics"]) == 4
    softmax = topic(data, "softmax")
    assert softmax["status"] == "learned"
    assert softmax["label"] == "Softmax" and softmax["field"] == "Deep learning"
    assert [p["title"] for p in softmax["papers"]] == ["Attention Is All You Need", "Policy Gradients"]
    assert topic(data, "policy")["field"] == "Unsorted"
    assert topic(data, "policy")["prerequisites"] == ["softmax"]
    assert [(p["title"], p["learned"], p["known"], p["concepts"]) for p in data["papers"]] == [
        ("Attention Is All You Need", 1, 0, 3), ("Policy Gradients", 1, 0, 2)]
    assert run(graph, "check") == 0


def test_seed_is_idempotent(graph, papers):
    run(graph, "seed", str(papers[0]), "--date", "2026-01-02")
    run(graph, "seed", str(papers[1]), "--date", "2026-01-02")
    before = graph.read_text(encoding="utf-8")
    assert run(graph, "seed", str(papers[0]), "--date", "2026-03-04") == 0
    assert run(graph, "seed", str(papers[1]), "--date", "2026-03-04") == 0
    assert run(graph, "render", "--date", "2026-03-04") == 0
    assert graph.read_text(encoding="utf-8") == before


def test_seed_without_a_concept_graph_fails(graph, tmp_path):
    (tmp_path / "empty").mkdir()
    assert run(graph, "seed", str(tmp_path / "empty")) not in (0, None)
    assert not graph.exists()


def test_writes_leave_no_temp_files(graph, papers):
    run(graph, "seed", str(papers[0]))
    assert [p.name for p in graph.parent.iterdir()] == ["knowledge_graph.md"]


# ---------------------------------------------------------------- set
def test_status_moves_forward(graph, papers, capsys):
    run(graph, "seed", str(papers[0]))
    for status in ("known", "learning", "learned"):
        assert run(graph, "set", "sdpa", status, "--evidence", "step to " + status) == 0
        assert topic(listing(graph, capsys), "sdpa")["status"] == status
    assert topic(listing(graph, capsys), "sdpa")["evidence"] == "step to learned"
    assert 'sdpa["Scaled dot-product attention"]:::learned' in graph.read_text(encoding="utf-8")


def test_status_never_moves_backward(graph, papers, capsys):
    run(graph, "seed", str(papers[0]))
    run(graph, "set", "sdpa", "learned", "--evidence", "exercise 01 passed")
    before = graph.read_text(encoding="utf-8")
    capsys.readouterr()
    for status in ("seen", "known", "learning"):
        assert run(graph, "set", "sdpa", status, "--evidence", "oops") == 0
        assert "only moves forward" in capsys.readouterr().out
    assert graph.read_text(encoding="utf-8") == before


def test_reset_moves_backward_and_says_so(graph, papers, capsys):
    run(graph, "seed", str(papers[0]))
    run(graph, "set", "sdpa", "learned", "--evidence", "exercise 01 passed")
    assert run(graph, "set", "sdpa", "learning", "--evidence", "asked to redo it", "--reset") == 0
    sdpa = topic(listing(graph, capsys), "sdpa")
    assert sdpa["status"] == "learning"
    assert sdpa["evidence"] == "asked to redo it; reset"


def test_same_status_adds_new_evidence_once(graph, papers, capsys):
    run(graph, "seed", str(papers[0]))
    run(graph, "set", "sdpa", "learned", "--evidence", "exercise 01 passed")
    for _ in range(2):
        run(graph, "set", "sdpa", "learned", "--evidence", "exercise 02 passed")
    assert topic(listing(graph, capsys), "sdpa")["evidence"] == "exercise 01 passed; exercise 02 passed"


def test_set_a_missing_topic_needs_a_paper(graph, papers, capsys):
    assert run(graph, "set", "sdpa", "known", "--evidence", "said known") not in (0, None)
    assert run(graph, "set", "nonsense", "known", "--evidence", "x", "--paper-dir", str(papers[0])) not in (0, None)
    assert run(graph, "set", "sdpa", "known", "--evidence", "said known", "--paper-dir", str(papers[0])) == 0
    data = listing(graph, capsys)
    assert [t["id"] for t in data["topics"]] == ["sdpa"]
    sdpa = data["topics"][0]
    assert (sdpa["label"], sdpa["status"], sdpa["field"]) == ("Scaled dot-product attention", "known", "Deep learning")
    assert sdpa["papers"][0]["title"] == "Attention Is All You Need"
    assert (data["papers"][0]["known"], data["papers"][0]["concepts"]) == (1, 3)
    assert run(graph, "check") == 0


def test_pipes_in_evidence_do_not_break_the_table(graph, papers, capsys):
    run(graph, "seed", str(papers[0]))
    run(graph, "set", "sdpa", "learning", "--evidence", "a | b\nc")
    assert topic(listing(graph, capsys), "sdpa")["evidence"] == "a | b c"
    assert run(graph, "check") == 0


# ---------------------------------------------------------------- render
def test_edges_survive_render(graph, papers, capsys):
    run(graph, "seed", str(papers[0]))
    # An edge the learner (or an older run) drew by hand, which no concept graph holds.
    graph.write_text(graph.read_text(encoding="utf-8").replace("  sdpa --> mha", "  sdpa --> mha\n  softmax --> mha"),
                     encoding="utf-8")
    assert run(graph, "render") == 0
    run(graph, "set", "mha", "learning", "--evidence", "exercise 02 started")
    run(graph, "seed", str(papers[1]))
    text = graph.read_text(encoding="utf-8")
    for edge in ("softmax --> sdpa", "sdpa --> mha", "softmax --> mha", "softmax --> policy"):
        assert text.count("  %s\n" % edge) == 1
    assert topic(listing(graph, capsys), "mha")["prerequisites"] == ["sdpa", "softmax"]


def test_render_draws_one_subgraph_per_field_and_keeps_other_sections(graph, papers):
    run(graph, "seed", str(papers[0]))
    run(graph, "seed", str(papers[1]))
    graph.write_text(graph.read_text(encoding="utf-8") + "\n## Notes\n\nMine, keep this.\n", encoding="utf-8")
    assert run(graph, "render") == 0
    text = graph.read_text(encoding="utf-8")
    assert 'subgraph deep_learning["Deep learning"]' in text and 'subgraph unsorted["Unsorted"]' in text
    assert text.rstrip().endswith("## Notes\n\nMine, keep this.")
    assert run(graph, "check") == 0


def test_per_field_maps_past_sixty_topics(graph, tmp_path):
    first = {"a%02d" % i: "Topic a%d" % i for i in range(40)}
    second = {"b%02d" % i: "Topic b%d" % i for i in range(25)}
    second["a00"] = "Topic a0"
    run(graph, "seed", str(make_paper(tmp_path / "one", "One", first, [("a00", "a01")], field="Alpha")))
    assert "### Alpha" not in graph.read_text(encoding="utf-8")
    run(graph, "seed", str(make_paper(tmp_path / "two", "Two", second, [("a00", "b00")], field="Beta")))
    text = graph.read_text(encoding="utf-8")
    assert "### Alpha" in text and "### Beta" in text
    beta = text.split("### Beta")[1].split("```")[1]
    assert 'a00["Topic a0"]:::external' in beta and "a00 --> b00" in beta and "a01" not in beta
    assert run(graph, "check") == 0
    before = text
    run(graph, "render")
    assert graph.read_text(encoding="utf-8") == before


# ---------------------------------------------------------------- check
def broken(graph, papers, old, new):
    run(graph, "seed", str(papers[0]))
    text = graph.read_text(encoding="utf-8")
    assert old in text
    graph.write_text(text.replace(old, new), encoding="utf-8")
    return kg.find_problems(graph)[0]


@pytest.mark.parametrize("old, new, expected", [
    ("\U0001F441 seen | Deep learning | [Attention Is All You Need](", "mastered | Deep learning | [Attention Is All You Need](",
     "unknown status"),
    ("| `mha`: Multi-head attention |", "| mha Multi-head attention |", "malformed Topics row"),
    ("| `mha`: Multi-head attention |", "| `mha`: Multi-head | attention |", "malformed Topics row"),
    ("| `mha`: Multi-head attention |", "| `sdpa`: Multi-head attention |", "duplicate topic ID `sdpa`"),
    ('    mha["Multi-head attention"]:::seen\n', "", "topic `mha` has a row but no node"),
    ('    mha["Multi-head attention"]:::seen\n', '    mha["Multi-head attention"]:::seen\n    ghost["Ghost"]:::seen\n',
     "map node `ghost` has no Topics row"),
    ("  sdpa --> mha", "  sdpa --> mha\n  sdpa --> nowhere", "no Topics row for `nowhere`"),
    ('mha["Multi-head attention"]:::seen', 'mha["Multi-head attention"]:::learned', "drawn as learned"),
    ("## Papers", "## Sources", "missing section ## Papers"),
])
def test_check_reports(graph, papers, old, new, expected):
    problems = broken(graph, papers, old, new)
    assert any(expected in problem for problem in problems), problems
    assert run(graph, "check") == 1


def test_write_commands_refuse_a_file_with_unreadable_rows(graph, papers):
    broken(graph, papers, "| `mha`: Multi-head attention |", "| mha Multi-head attention |")
    before = graph.read_text(encoding="utf-8")
    for command in (["render"], ["seed", str(papers[1])], ["set", "sdpa", "learned", "--evidence", "x"]):
        assert run(graph, *command) not in (0, None)
    assert graph.read_text(encoding="utf-8") == before


def test_a_missing_linked_file_is_a_warning_not_a_failure(graph, papers, capsys):
    run(graph, "seed", str(papers[0]))
    shutil.rmtree(str(papers[0]))
    problems, warnings = kg.find_problems(graph)
    assert problems == [] and len(warnings) == 3
    capsys.readouterr()
    assert run(graph, "check") == 0
    assert "WARN" in capsys.readouterr().out


def test_check_without_a_graph_fails(graph):
    assert run(graph, "check") == 1
    assert not graph.exists()


# ---------------------------------------------------------------- the example graph and older files
def test_example_graph_parses_and_passes_check(capsys):
    example = EXAMPLES / "knowledge_graph.md"
    assert kg.find_problems(example) == ([], [])
    assert run(example, "check") == 0
    data = listing(example, capsys)
    assert len(data["topics"]) == 35 and len(data["papers"]) == 2
    assert {t["status"] for t in data["topics"]} == {"known", "learned"}
    sdpa = topic(data, "sdpa")
    assert sdpa["prerequisites"] == ["attention_fn", "dk_scaling"]
    assert sdpa["papers"] == [{"title": "Attention", "anchor": "sdpa-scaled-dot-product-attention",
                               "path": str((EXAMPLES / "attention-is-all-you-need" / "concept_graph.md").resolve())}]
    assert (data["papers"][0]["learned"], data["papers"][0]["known"], data["papers"][0]["concepts"]) == (16, 9, 31)


def test_rendering_the_example_keeps_every_row_and_edge(tmp_path, capsys):
    copy = tmp_path / "examples" / "knowledge_graph.md"
    copy.parent.mkdir()
    shutil.copy(str(EXAMPLES / "knowledge_graph.md"), str(copy))
    original = copy.read_text(encoding="utf-8")
    before = listing(copy, capsys)
    assert run(copy, "render", "--date", "2026-12-01") == 0
    text = copy.read_text(encoding="utf-8")
    rows = [line for line in original.splitlines() if line.startswith("| `")]
    assert [line for line in text.splitlines() if line.startswith("| `")] == rows
    assert [line for line in text.splitlines() if "-->" in line] == [line for line in original.splitlines() if "-->" in line]
    assert 'subgraph netsci["Network science"]' in text  # subgraph IDs already in the file are kept
    assert "*Example file.*" in text and "> **Last updated:** 2026-12-01" in text
    assert listing(copy, capsys) == before
    assert run(copy, "check") == 0


def test_seeding_the_example_papers_builds_a_valid_graph(graph, capsys):
    for name in ("attention-is-all-you-need", "barabasi-albert-scaling"):
        assert run(graph, "seed", str(EXAMPLES / name)) == 0
    assert kg.find_problems(graph) == ([], [])
    data = listing(graph, capsys)
    concepts = [{cid for cid, _ in kg.read_paper(EXAMPLES / name)["concepts"]}
                for name in ("attention-is-all-you-need", "barabasi-albert-scaling")]
    assert "probability_distribution" in concepts[0] & concepts[1]
    assert {t["id"] for t in data["topics"]} == concepts[0] | concepts[1]
    shared = topic(data, "probability_distribution")
    assert [p["title"] for p in shared["papers"]] == ["Attention Is All You Need", "Emergence of Scaling in Random Networks"]
    assert "probability_distribution" in topic(data, "degree_distribution")["prerequisites"]
    assert "softmax" in topic(data, "attention_fn")["prerequisites"]


LEGACY = """# Knowledge graph

> Maintained by researcher-pal: one map of what you've learned, across all papers.
> **Status:** \u2705 learned \u00b7 \U0001F536 learning \u00b7 \u2611\ufe0f known before (you said so)
> **Last updated:** 2026-01-01

## Map

Arrows go from prerequisite to topic.

```mermaid
flowchart LR
  classDef learned fill:#dcfce7,stroke:#16a34a,color:#14532d
  classDef known fill:#e0f2fe,stroke:#0284c7,color:#0c4a6e

  subgraph math["Mathematics and probability"]
    softmax["Softmax"]:::known
    bayes["Bayes' rule"]:::learned
  end
  bayes --> softmax
```

## Topics

| Topic | Status | Field | Papers | Evidence | Updated |
|---|---|---|---|---|---|
| `softmax`: Softmax | \u2611\ufe0f known | Mathematics and probability | Attention Is All You Need; An Older Paper | said known at start | 2026-01-01 |
| `bayes`: Bayes' rule | \u2705 learned | Mathematics and probability | An Older Paper | problem 01 accepted | 2026-01-01 |

## Papers

| Paper | Folder | Started | Topics learned / concepts in paper |
|---|---|---|---|
| An Older Paper | `papers/an-older-paper/` | 2026-01-01 | 1 / 4 |
"""


def test_legacy_plain_text_papers_cells_are_preserved(graph, papers, capsys):
    graph.parent.mkdir(parents=True)
    graph.write_text(LEGACY, encoding="utf-8")
    assert run(graph, "check") == 0
    assert run(graph, "seed", str(papers[1]), "--date", "2026-02-02") == 0
    assert run(graph, "seed", str(papers[0]), "--date", "2026-02-02") == 0
    text = graph.read_text(encoding="utf-8")
    assert "| An Older Paper | problem 01 accepted | 2026-01-01 |" in text  # a row no paper touched is untouched
    assert "| An Older Paper | `papers/an-older-paper/` | 2026-01-01 | 1 / 4 |" in text
    assert "  bayes --> softmax\n" in text
    data = listing(graph, capsys)
    softmax = topic(data, "softmax")
    assert softmax["status"] == "known" and softmax["field"] == "Mathematics and probability"
    # The plain name of a paper that is now seeded becomes its link; the other plain name stays as it was.
    assert [(p["title"], p["path"] is None) for p in softmax["papers"]] == [
        ("Attention Is All You Need", False), ("An Older Paper", True), ("Policy Gradients", False)]
    assert topic(data, "bayes")["papers"] == [{"title": "An Older Paper", "path": None, "anchor": None}]
    assert "\U0001F441 seen (analyzed, not practiced yet)" in text  # the legend learns the new status
    assert run(graph, "check") == 0


# ---------------------------------------------------------------- where the graph lives
def test_env_var_overrides_the_default_path(tmp_path, papers, monkeypatch, capsys):
    monkeypatch.setenv("RESEARCHER_PAL_HOME", str(tmp_path / "library"))
    kg.main(["seed", str(papers[0])])
    assert (tmp_path / "library" / "knowledge_graph.md").is_file()
    capsys.readouterr()
    kg.main(["list", "--json"])
    assert len(json.loads(capsys.readouterr().out)["topics"]) == 3


def test_graph_option_beats_the_env_var_and_home_is_the_fallback(tmp_path, monkeypatch):
    monkeypatch.setenv("RESEARCHER_PAL_HOME", str(tmp_path / "library"))
    assert kg.graph_path(str(tmp_path / "x.md")) == tmp_path / "x.md"
    assert kg.graph_path(None) == tmp_path / "library" / "knowledge_graph.md"
    monkeypatch.delenv("RESEARCHER_PAL_HOME")
    assert kg.graph_path(None) == Path.home() / "researcher-pal" / "knowledge_graph.md"


def test_list_on_a_missing_graph_is_empty_and_creates_nothing(graph, capsys):
    assert listing(graph, capsys) == {"topics": [], "papers": []}
    assert not graph.exists()


def test_seeding_again_after_the_paper_names_its_field_moves_topics_out_of_unsorted(graph, tmp_path, capsys):
    paper = make_paper(tmp_path / "lib" / "old", "Old paper", {"softmax": "Softmax"})
    assert run(graph, "seed", str(paper)) == 0
    assert topic(listing(graph, capsys), "softmax")["field"] == "Unsorted"
    shutil.rmtree(paper)
    make_paper(paper, "Old paper", {"softmax": "Softmax"}, field="Machine learning")
    assert run(graph, "seed", str(paper)) == 0
    data = listing(graph, capsys)
    assert topic(data, "softmax")["field"] == "Machine learning"
    assert len(topic(data, "softmax")["papers"]) == 1


def test_a_topic_that_already_has_a_field_keeps_it(graph, tmp_path, capsys):
    first = make_paper(tmp_path / "lib" / "a", "Paper A", {"softmax": "Softmax"}, field="Machine learning")
    second = make_paper(tmp_path / "lib" / "b", "Paper B", {"softmax": "Softmax"}, field="Statistics")
    assert run(graph, "seed", str(first)) == 0
    assert run(graph, "seed", str(second)) == 0
    assert topic(listing(graph, capsys), "softmax")["field"] == "Machine learning"
