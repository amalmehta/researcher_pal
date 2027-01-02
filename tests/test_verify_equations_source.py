"""verify_equations.py --source against what arXiv actually serves.

arXiv's e-print endpoint returns one of three things: a gzipped tarball (a main file that \\input's sections, a
style file holding the macros, figures, a .bbl), a single gzipped .tex file, or, for papers submitted without
source, the PDF. These tests build each in a temp folder and run the script the way the skill does, as a command.
No network.
"""
import gzip
import io
import subprocess
import sys
import tarfile
from pathlib import Path

import pytest

import verify_equations as ve

SCRIPT = Path(ve.__file__)

GRAPH = r"""# A Toy Attention Paper: concept graph

> **Source:** arXiv:0000.00000v1.

## Concepts (dependency order)

### attention: Scaled dot-product attention

- **Kind:** novel
- **Source:** §3.2.1, Eq. (1)

$$
\mathrm{Attention}(Q, K, V) = \mathrm{softmax}\left(\frac{QK^T}{\sqrt{d_k}}\right)V \tag{1}
$$

### heads: Multi-head attention

- **Kind:** novel
- **Source:** §3.2.2

**The math.** Each head uses $d_k = d_v = d_{\text{model}}/h = 64$ dimensions.

$$
\mathrm{MultiHead}(Q, K, V) = \mathrm{Concat}(\mathrm{head}_1, \ldots, \mathrm{head}_h)W^O
$$

$$
\mathrm{head}_i = \mathrm{Attention}(QW^Q_i, KW^K_i, VW^V_i)
$$

### ffn: Feed-forward network

- **Kind:** core
- **Source:** §3.3, Eq. (2)

$$
\mathrm{FFN}(x) = \max(0, xW_1 + b_1) W_2 + b_2
$$

### positions: Positional encoding

- **Kind:** novel
- **Source:** §3.5

$$
PE_{(pos, 2i)} = \sin\left(pos / 10000^{2i/d_{\text{model}}}\right)
$$

$$
PE_{(pos, 2i+1)} = \cos\left(pos / 10000^{2i/d_{\text{model}}}\right)
$$

### schedule: Learning-rate schedule

- **Kind:** core
- **Source:** §5.3, Eq. (3)

$$
lrate = d_{\text{model}}^{-0.5} \cdot \min(step\_num^{-0.5}, step\_num \cdot warmup\_steps^{-1.5})
$$

### norm: Residual norm

- **Kind:** core
- **Source:** §3.1

$$
\|x + \mathrm{Sublayer}(x)\|_2 \le \mathbb{E}[x^2]
$$

### loss: Loss

- **Kind:** core
- **Source:** §5.4

$$
\mathcal{L} = -\sum_{i} q_i \log p_i
$$
"""
CONCEPTS = ["attention", "heads", "heads", "heads", "ffn", "positions", "positions", "schedule", "norm", "loss"]

MAIN = r"""\documentclass{article}
\usepackage{amsmath,amssymb}
\usepackage{macros}   % macros.sty, next to this file
\providecommand{\dmodel}{\ensuremath{d_{\text{model}}}\xspace}
\newcommand\dk{d_k}
\title{A Toy Attention Paper}
\begin{document}
\maketitle
\input{sections/model}
\input{sections/training.tex}
% \input{sections/old_draft}
\bibliography{refs}
\end{document}
"""

STYLE = r"""\NeedsTeXFormat{LaTeX2e}
\ProvidesPackage{macros}
\DeclareMathOperator{\Attention}{Attention}
\newcommand{\norm}[1]{\left\lVert #1 \right\rVert}
\newcommand{\E}{\mathbb{E}}
\def\lrate{lrate}
"""

MODEL = r"""\section{Model}
We call our particular attention ``Scaled Dot-Product Attention''.  % was $QK^T / d_k$ in the first draft
It costs \$0 extra, 100\% of the time.
\begin{equation}\label{eq:attn}
   \Attention(Q, K, V) = \mathrm{softmax}\Bigl(\frac{QK^T}{\sqrt{\dk}}\Bigr)V
\end{equation}

We employ $h=8$ heads, and for each of these we use $\dk=d_v=\dmodel/h=64$.
\begin{align*}
    \mathrm{MultiHead}(Q, K, V) &= \mathrm{Concat}(\mathrm{head_1}, ..., \mathrm{head_h})W^O\\[2pt]
    \text{where}~\mathrm{head_i} &= \mathrm{Attention}(QW^Q_i, KW^K_i, VW^V_i)\\
\end{align*}

\begin{equation}
   \mathrm{FFN}(x)=\max(0, xW_1 + b_1) W_2 + b_2,
\end{equation}

\begin{equation}
\begin{aligned}
    PE_{(pos,2i)} &= \sin(pos / 10000^{2i/\dmodel}) \\
    PE_{(pos,2i+1)} &= \cos(pos / 10000^{2i/\dmodel})
\end{aligned}
\end{equation}

The residual stays bounded:
\[
  \norm{x + \mathrm{Sublayer}(x)}_2 \leq \E[x^2] .
\]
"""

TRAINING = r"""\section{Training}
\begin{equation}
\lrate = \dmodel^{-0.5} \cdot
  \min({step\_num}^{-0.5},
    {step\_num} \cdot {warmup\_steps}^{-1.5})
\end{equation}
The loss is $\mathcal{L} = \sum_{i} q_i \log p_i$ up to sign.
"""

OLD_DRAFT = r"""\begin{equation} \mathcal{L} = -\sum_{i} q_i \log p_i \end{equation}"""


def add(tar, name, text):
    data = text.encode() if isinstance(text, str) else text
    info = tarfile.TarInfo(name)
    info.size = len(data)
    tar.addfile(info, io.BytesIO(data))


@pytest.fixture
def paper(tmp_path):
    folder = tmp_path / "toy"
    folder.mkdir()
    (folder / "concept_graph.md").write_text(GRAPH)
    return folder


@pytest.fixture
def tarball(tmp_path):
    """Named the way arXiv names the download: the ID, no extension."""
    path = tmp_path / "0000.00000v1"
    with tarfile.open(path, "w:gz") as tar:
        add(tar, "main.tex", MAIN)
        add(tar, "macros.sty", STYLE)
        add(tar, "sections/model.tex", MODEL)
        add(tar, "sections/training.tex", TRAINING)
        add(tar, "main.bbl", r"\begin{thebibliography}{1}\bibitem{a} $x = y$ \end{thebibliography}")
        add(tar, "figures/arch.png", b"\x89PNG\r\n\x1a\n" + bytes(range(256)))
        add(tar, "._main.tex", b"\x00\x05\x16\x07Mac OS X resource fork")
    return path


def run(paper, source):
    result = subprocess.run([sys.executable, str(SCRIPT), str(paper), "--source", str(source)],
                            capture_output=True, text=True)
    return result


def matches(paper):
    table = ve.read_table((paper / "verification.md").read_text())
    return [(row["concept"], row["source"]) for row in table]


def test_tarball_with_inputs_macros_and_nested_environments(paper, tarball):
    result = run(paper, tarball)
    assert result.returncode == 0, result.stderr
    found = matches(paper)
    assert [concept for concept, _ in found] == CONCEPTS
    by_row = dict(enumerate(found))
    for index in range(9):  # everything but the loss
        assert by_row[index][1] == "exact", "%s: %s" % by_row[index]
    # The source's loss has no minus sign: the one real difference, and it is named.
    assert found[9][1].startswith("near") and "-" in found[9][1], found[9]
    assert "look first at loss" in result.stdout
    assert "look first at" not in result.stdout.replace("look first at loss", "")
    note = (paper / "verification.md").read_text()
    assert "`0000.00000v1`" in note and "3 .tex files" in note


def test_a_file_the_paper_does_not_input_is_still_read(paper, tmp_path):
    # Nothing follows \input: every .tex in the archive counts, so a leftover draft can make a match. Known and
    # accepted (the page check is the second look); this test pins it so a change is a decision.
    with tarfile.open(tmp_path / "with_draft.tar.gz", "w:gz") as tar:
        for name, text in (("main.tex", MAIN), ("macros.sty", STYLE), ("sections/model.tex", MODEL),
                           ("sections/training.tex", TRAINING), ("sections/old_draft.tex", OLD_DRAFT)):
            add(tar, name, text)
    assert run(paper, tmp_path / "with_draft.tar.gz").returncode == 0
    assert matches(paper)[9][1] == "exact"


def test_single_gzipped_tex_file(paper, tmp_path):
    # arXiv serves a one-file submission as the .tex itself, gzipped, with no tar around it.
    single = MAIN.replace(r"\usepackage{macros}", STYLE.split("\n", 2)[2])
    single = single.replace(r"\input{sections/model}", MODEL).replace(r"\input{sections/training.tex}", TRAINING)
    path = tmp_path / "0000.00000v1.gz"
    path.write_bytes(gzip.compress(single.encode()))
    result = run(paper, path)
    assert result.returncode == 0, result.stderr
    found = matches(paper)
    assert [m for _, m in found[:9]] == ["exact"] * 9, found
    assert found[9][1].startswith("near")
    assert "1 .tex file," in (paper / "verification.md").read_text()


def test_plain_tar_and_a_folder_give_the_same_answer(paper, tmp_path, tarball):
    run(paper, tarball)
    expected = matches(paper)
    plain = tmp_path / "source.tar"
    folder = tmp_path / "unpacked"
    (folder / "sections").mkdir(parents=True)
    with tarfile.open(plain, "w") as tar:
        for name, text in (("./main.tex", MAIN), ("./macros.sty", STYLE), ("./sections/model.tex", MODEL),
                           ("./sections/training.tex", TRAINING)):
            add(tar, name, text)
            (folder / name).write_text(text)
    for source in (plain, folder):
        assert run(paper, source).returncode == 0
        assert matches(paper) == expected, source


def test_a_pdf_served_instead_of_source_is_refused(paper, tmp_path):
    # Papers submitted as PDF only: the "source" download is the PDF.
    path = tmp_path / "0000.00000v1"
    path.write_bytes(b"%PDF-1.5\n%\xd0\xd4\xc5\xd8\n1 0 obj\n<< /Length 10 >>\nstream\n$a = b$\nendstream\n")
    result = run(paper, path)
    assert result.returncode != 0
    assert "PDF" in result.stderr and not (paper / "verification.md").exists()


def test_a_gzipped_pdf_is_refused_too(paper, tmp_path):
    path = tmp_path / "0000.00000v1.gz"
    path.write_bytes(gzip.compress(b"%PDF-1.5\n1 0 obj\nendobj\n"))
    result = run(paper, path)
    assert result.returncode != 0 and "PDF" in result.stderr


def test_a_tarball_without_tex_says_so(paper, tmp_path):
    path = tmp_path / "figures.tar.gz"
    with tarfile.open(path, "w:gz") as tar:
        add(tar, "fig1.eps", "%!PS-Adobe")
    result = run(paper, path)
    assert result.returncode != 0 and "no .tex files" in result.stderr


# ---------------------------------------------------------------- the pieces
def test_macro_definitions_in_every_spelling():
    table = ve.macros(r"""
\newcommand{\a}{A} \newcommand\b{B} \renewcommand{\c}{C} \providecommand{\d}{D} \newcommand*{\e}{E}
\def\f{F} \DeclareMathOperator*{\g}{G} \newcommand{\h}[1]{H(#1)} \newcommand{\opt}[2][x]{#1#2}
""")
    assert {name: table[name] for name in ("\\a", "\\b", "\\c", "\\d", "\\e", "\\f", "\\g")} == {
        "\\a": "A", "\\b": "B", "\\c": "C", "\\d": "D", "\\e": "E", "\\f": "F", "\\g": "G"}
    assert table["\\h"] == (1, "H(#1)")
    assert "\\opt" not in table, "a macro with an optional argument is left alone, not half-expanded"


def test_macros_with_arguments_are_expanded():
    table = ve.macros(r"\newcommand{\norm}[1]{\lVert #1 \rVert} \newcommand{\pair}[2]{(#1, #2)} \newcommand{\R}{\mathbb{R}}")
    out = ve.expand(r"\norm{x + \pair{a}{b}} \in \R \normal \pair x", table)
    assert ve.normalize(out) == ve.normalize(r"\| x + (a, b) \| \in \mathbb{R} \normal \pair x")


def test_a_macro_at_the_start_of_an_environment_is_not_eaten():
    texts = {"main.tex": r"\newcommand{\lr}{\eta} \begin{equation}\lr = 0.1\end{equation} "
                         r"\begin{alignat}{2} a &= b \end{alignat}"}
    found = [ve.normalize(raw) for _, raw in ve.source_formulas(texts)]
    assert ve.normalize(r"\eta = 0.1") in found
    assert ve.normalize("a = b") in found
