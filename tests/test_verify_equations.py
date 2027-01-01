"""Tests for researcher-pal's verify_equations.py: the second pass that re-checks equations against the paper.

No network: the "LaTeX source" is a few lines written into a temp folder.
"""
import io
import tarfile

import pytest

import verify_equations as ve

GRAPH = r"""# A Toy Paper: concept graph

> **Source:** arXiv:0000.00000v1.

## Map

```mermaid
flowchart TD
  scaling["Scaling"]
```

## Coverage

| Paper item | What it is | Concept(s) |
|---|---|---|
| Eq. (1) | the law | [scaling](#scaling-scaling) |

## Concepts (dependency order)

### softmax: Softmax

- **Kind:** prerequisite
- **Source:** used in §2

$$
\mathrm{softmax}(z)_i = \frac{e^{z_i}}{\sum_j e^{z_j}}
$$

(The textbook definition, **not in paper**.)

### scaling: Scaling

- **Kind:** novel
- **Source:** §2, Eq. (1)

**The math.** The tail follows $P(k) \sim k^{-\gamma}$ for large $k$, with $\gamma$ the exponent.

$$
k_i(t) = m\left(\frac{t}{t_i}\right)^{1/2} \tag{1}
$$

| Symbol | Meaning |
|---|---|
| $|k|$ | a pipe in a table, not an equation |

### growth: Growth

- **Kind:** novel
- **Source:** §3, Eq. (2)

$$
\mathbf{x}_{t+1} = \mathbf{x}_t - \eta\,\nabla f(\mathbf{x}_t), \qquad \|x\| \le 1
$$
"""

TEX = r"""
\newcommand{\lr}{\eta}
% A draft had $P(k) \sim k^{\gamma}$ here.
The tail follows $P(k)\sim k^{-\gamma}$.
\begin{equation}
  k_i(t) = m \Bigl( \frac{t}{t_i} \Bigr)^{1/2}
\end{equation}
\begin{align}
  x_{t+1} &= x_t - \lr \nabla f(x_t) \\
  \lVert x \rVert &\leq 1
\end{align}
"""


@pytest.fixture
def paper(tmp_path):
    folder = tmp_path / "toy"
    folder.mkdir()
    (folder / "concept_graph.md").write_text(GRAPH)
    source = tmp_path / "src"
    source.mkdir()
    (source / "main.tex").write_text(TEX)
    return folder


def rows(paper):
    return ve.read_table((paper / "verification.md").read_text())


# ---------------------------------------------------------------- extraction
def test_extracts_display_and_math_paragraph_equations_with_their_citation():
    found = ve.extract(GRAPH)
    assert [(r["concept"], r["in_paper"]) for r in found] == [
        ("softmax", False), ("scaling", True), ("scaling", True), ("growth", True)]
    assert found[1]["equation"] == r"P(k) \sim k^{-\gamma}"          # inline, has a relation
    assert all("$k$" != r["equation"] and r["equation"] != r"\gamma" for r in found)  # bare symbols aren't equations
    assert found[2]["cited"] == "§2, Eq. (1)"


def test_not_in_paper_rows_need_no_verdict(paper):
    ve.build(paper)
    table = rows(paper)
    assert table[0]["page"] == ve.NOT_IN_PAPER and table[0]["source"] == ve.NOT_IN_PAPER
    errors, _, _ = ve.check(paper)
    assert len(errors) == 3 and not any("softmax" in e for e in errors)


# ---------------------------------------------------------------- normalization
@pytest.mark.parametrize("a, b", [
    (r"\mathbf{x}^{2}", "x^2"),
    (r"\left( \frac{a}{b} \right)", r"(\dfrac{a}{b})"),
    (r"a \, b \; c \quad d", "a b c d"),
    (r"d_{\mathrm{model}}", r"d_{\text{model}}"),
    (r"\boldsymbol{\theta}_{i}", r"\theta_i"),
    (r"x \leq y \tag{3}", r"x \le y"),
])
def test_cosmetic_differences_are_dropped(a, b):
    assert ve.normalize(a) == ve.normalize(b)


@pytest.mark.parametrize("a, b", [
    (r"k^{-\gamma}", r"k^{\gamma}"),              # a dropped minus sign
    (r"(t/t_i)^{1/2}", r"(t/t_i)^{1/3}"),         # a changed exponent
    (r"10000^{2i/d}", r"10000^{2}i/d"),           # how far the exponent reaches
    (r"k_i", r"k_j"),                             # an index
    (r"x_{t+1}", r"x_t + 1"),                     # how far the subscript reaches
    (r"a - b", r"a + b"),
    (r"\mathcal{L}", "L"),                        # a different symbol, not a typeface
])
def test_what_matters_is_kept(a, b):
    assert ve.normalize(a) != ve.normalize(b)


# ---------------------------------------------------------------- source match
def test_source_match_exact_through_macros_sizing_and_alignment(paper, tmp_path):
    ve.build(paper, tmp_path / "src")
    table = rows(paper)
    assert [r["source"] for r in table[1:]] == ["exact", "exact", "exact"], table


@pytest.mark.parametrize("old, new, expected", [
    (r"$P(k) \sim k^{-\gamma}$ for large", r"$P(k) \sim k^{\gamma}$ for large", "-"),
    (r"\right)^{1/2}", r"\right)^{1/3}", "3"),
    (r"- \eta\,\nabla", r"+ \eta\,\nabla", "+"),
])
def test_a_dropped_sign_or_changed_exponent_is_near_never_exact(paper, tmp_path, old, new, expected):
    graph = paper / "concept_graph.md"
    assert old in graph.read_text()
    graph.write_text(graph.read_text().replace(old, new))
    ve.build(paper, tmp_path / "src")
    matches = [r["source"] for r in rows(paper)[1:]]
    near = [m for m in matches if m.startswith("near")]
    assert len(near) == 1 and matches.count("exact") == 2, matches
    assert expected in near[0].split(":", 1)[1], near[0]


def test_a_commented_out_formula_is_not_the_paper(paper, tmp_path):
    candidates = [ve.normalize(raw) for _, raw in ve.source_formulas(ve.read_source(tmp_path / "src"))]
    assert ve.normalize(r"P(k) \sim k^{\gamma}") not in candidates


def test_an_equation_the_source_lacks_is_not_found(paper, tmp_path):
    graph = paper / "concept_graph.md"
    graph.write_text(graph.read_text() + "\n### extra: Extra\n\n- **Kind:** core\n- **Source:** §9\n\n$$\nE = mc^2\n$$\n")
    ve.build(paper, tmp_path / "src")
    assert rows(paper)[-1]["source"] == "not found"


def test_source_can_be_a_tarball(paper, tmp_path):
    archive = tmp_path / "source.tar.gz"
    data = TEX.encode()
    with tarfile.open(archive, "w:gz") as tar:
        info = tarfile.TarInfo("paper/main.tex")
        info.size = len(data)
        tar.addfile(info, io.BytesIO(data))
    ve.build(paper, archive)
    assert [r["source"] for r in rows(paper)[1:]] == ["exact", "exact", "exact"]


# ---------------------------------------------------------------- verdicts
def fill(paper, verdicts):
    """Write page-check verdicts into the rows that need one, in order."""
    path = paper / "verification.md"
    out, pending = [], list(verdicts)
    for line in path.read_text().splitlines():
        if line.startswith("| ") and line.rstrip().endswith("|  |") and pending:
            line = line.rstrip()[:-3] + " %s |" % pending.pop(0)
        out.append(line)
    path.write_text("\n".join(out) + "\n")


def test_check_fails_until_every_row_has_a_verdict(paper):
    ve.build(paper)
    assert len(ve.check(paper)[0]) == 3
    fill(paper, ["ok p.2", "fixed p.3: exponent was 1/3"])
    errors, _, _ = ve.check(paper)
    assert len(errors) == 1 and "growth" in errors[0]
    fill(paper, ["unreadable p.4"])
    errors, warnings, summary = ve.check(paper)
    assert errors == []
    assert len(warnings) == 1 and "unreadable p.4" in warnings[0]
    assert "3 need a verdict" in summary


def test_a_made_up_verdict_fails(paper):
    ve.build(paper)
    fill(paper, ["ok", "looks right", "ok p.3"])
    errors, _, _ = ve.check(paper)
    assert len(errors) == 2


def test_not_checked_is_a_warning_not_a_failure(paper):
    ve.build(paper)
    fill(paper, [ve.NOT_CHECKED] * 3)
    errors, warnings, _ = ve.check(paper)
    assert errors == [] and len(warnings) == 3


def test_rerunning_keeps_verdicts_of_unchanged_rows_only(paper, tmp_path):
    ve.build(paper, tmp_path / "src")
    fill(paper, ["ok p.2", "ok p.3", "ok p.4"])
    graph = paper / "concept_graph.md"
    graph.write_text(graph.read_text().replace(r"\right)^{1/2}", r"\right)^{1/3}"))
    errors, _, _ = ve.check(paper)
    assert any("out of date" in e for e in errors), "an equation edited after the check must not keep its verdict"
    ve.build(paper)  # no --source this time: the old source matches stay where the equation is unchanged
    table = rows(paper)
    assert [r["page"] for r in table[1:]] == ["ok p.2", "", "ok p.4"]
    assert table[1]["source"] == "exact" and table[2]["source"] == ve.NO_SOURCE


def test_pipes_in_an_equation_survive_the_table(paper):
    ve.build(paper)
    assert rows(paper)[3]["equation"].endswith(r"\|x\| \le 1")
    assert ve.check(paper)[0] and not any("out of date" in e for e in ve.check(paper)[0])


def test_a_hand_written_na_on_an_unlabelled_equation_fails(paper):
    ve.build(paper)
    fill(paper, [ve.NOT_IN_PAPER, "ok p.3", "ok p.4"])
    errors, _, _ = ve.check(paper)
    assert len(errors) == 1 and "doesn't label" in errors[0]
