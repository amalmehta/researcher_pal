#!/usr/bin/env python3
"""List every equation in a paper's concept graph so each one can be re-checked against the paper.

    python3 verify_equations.py papers/<slug>                      # write or refresh verification.md
    python3 verify_equations.py papers/<slug> --source DIR_OR_TAR  # also compare with the arXiv LaTeX source
    python3 verify_equations.py papers/<slug> --check              # exit 1 if a row still needs a verdict

Why this exists: check_learning.py proves the concept graph is well formed, not that its equations are the
paper's. A dropped minus sign or a wrong exponent reads just as confidently as the right one, and costs the
learner hours. This script makes the second look cheap and hard to skip.

What it writes, papers/<slug>/verification.md:

    | # | Concept | Equation (as written) | Cited | Source match | Page check |

  Equation       every display equation ($$...$$) in a concept entry, and every inline equation (inline math with
                 a relation such as = or \\sim) in a "**The math.**" paragraph
  Cited          the entry's **Source:** line
  Source match   filled by --source: `exact`, `near (0.NN): <the differing tokens>` or `not found`, from comparing
                 a normalized token sequence with every equation and inline formula in the .tex files. The
                 normalization drops only spacing, \\left/\\right, sizing, and font wrappers such as \\mathbf and
                 \\mathrm. Signs, exponents, subscripts and indices are kept, so a lost minus sign is `near`.
                 The source can be what arXiv serves as it is: a tarball (its .sty/.cls files are read for
                 macro definitions), one gzipped .tex file, or a folder. A PDF (no source on arXiv) is refused.
  Page check     filled in by whoever re-reads the equation from the rendered page, symbol by symbol:
                 `ok p.N`, `fixed p.N: <what changed>`, or `unreadable p.N`

An equation the entry labels **not in paper** (on the line right under the closing $$, on a line attached above
the opening $$, or anywhere in the same "The math." paragraph for inline equations) is listed as
`n/a (not in paper)` and needs no verdict.

Re-running keeps the verdicts of rows whose equation text hasn't changed. Standard library only, Python 3.9.
"""
import argparse
import difflib
import gzip
import io
import re
import sys
import tarfile
from pathlib import Path

HEADER = "| # | Concept | Equation (as written) | Cited | Source match | Page check |"
NOT_IN_PAPER = "n/a (not in paper)"
NOT_CHECKED = "not checked (example predates this pass)"
NO_SOURCE = "—"
VERDICT_OK = re.compile(r"(ok|unreadable) p\.\s?\d+\b|fixed p\.\s?\d+\s*:\s*\S")
RELATION = re.compile(r"=|<|>|\\(sim|simeq|approx|propto|leq?|geq?|neq?|equiv|to|rightarrow|Rightarrow|iff|in|ll|gg)\b")
NEAR_THRESHOLD = 0.6


# ---------------------------------------------------------------- reading the concept graph
def strip_code(markdown):
    return re.sub(r"^```.*?^```", "", markdown, flags=re.S | re.M)


def paper_title(markdown):
    match = re.search(r"^# (.+)$", markdown, flags=re.M)
    title = match.group(1).strip() if match else "paper"
    return re.sub(r"\s*:\s*concept graph\s*$", "", title)


def concept_entries(markdown):
    """[(concept id, body)] for each '### id: Name' entry under '## Concepts'."""
    prose = strip_code(markdown)
    parts = re.split(r"^(## .*)$", prose, flags=re.M)
    concepts = ""
    for i in range(1, len(parts) - 1, 2):
        if "Concepts" in parts[i]:
            concepts = parts[i + 1]
            break
    found = []
    pieces = re.split(r"^### (.*)$", concepts, flags=re.M)
    for i in range(1, len(pieces) - 1, 2):
        match = re.match(r"([A-Za-z_]\w*)\s*:", pieces[i].strip())
        if match:
            found.append((match.group(1), pieces[i + 1]))
    return found


def one_line(text):
    return re.sub(r"\s+", " ", text).strip()


def is_caption(line):
    """A plain sentence under or above an equation, as opposed to a heading, bullet, table row or bold label."""
    return bool(line.strip()) and not line.lstrip().startswith(("#", "-", "|", "**", "$$", ">"))


def equations_in_entry(body):
    """[(equation text, in_paper)] in reading order: display equations, and inline equations of 'The math.'."""
    lines = body.splitlines()
    found = []  # (line index, text, in_paper)
    i = 0
    while i < len(lines):
        stripped = lines[i].strip()
        if stripped.startswith("$$"):
            start = i
            rest = stripped[2:]
            if rest.rstrip().endswith("$$") and len(rest.strip()) > 2:
                text, end = rest.rstrip()[:-2], i            # $$ ... $$ on one line
            else:
                chunk = [rest]
                i += 1
                while i < len(lines) and "$$" not in lines[i]:
                    chunk.append(lines[i])
                    i += 1
                if i < len(lines):
                    chunk.append(lines[i].split("$$")[0])
                text, end = "\n".join(chunk), i
            labelled = False
            if start > 0 and is_caption(lines[start - 1]) and "not in paper" in lines[start - 1]:
                labelled = True
            after = end + 1
            if after < len(lines) and not lines[after].strip():
                after += 1
            if after < len(lines) and is_caption(lines[after]) and "not in paper" in lines[after]:
                labelled = True
            if one_line(text):
                found.append((start, one_line(text), not labelled))
            i = end + 1
            continue
        if stripped.startswith("**The math.**"):
            start = i
            paragraph = []
            while i < len(lines) and lines[i].strip() and not lines[i].strip().startswith("$$"):
                paragraph.append(lines[i])
                i += 1
            joined = " ".join(paragraph)
            labelled = "not in paper" in joined
            for inline in re.findall(r"(?<![\\$])\$([^$\n]+?)\$(?!\$)", joined):
                if RELATION.search(inline):
                    found.append((start, one_line(inline), not labelled))
            continue
        i += 1
    return [(text, in_paper) for _, text, in_paper in sorted(found, key=lambda item: item[0])]


def extract(markdown):
    """[{'concept', 'equation', 'cited', 'in_paper'}] for the whole concept graph."""
    rows = []
    for concept, body in concept_entries(markdown):
        source = re.search(r"\*\*Source:\*\*\s*(.*)", body)
        cited = one_line(source.group(1)) if source else ""
        for text, in_paper in equations_in_entry(body):
            rows.append({"concept": concept, "equation": text, "cited": cited, "in_paper": in_paper})
    return rows


# ---------------------------------------------------------------- normalizing LaTeX
TOKEN = re.compile(r"\\[A-Za-z]+|\\.|\d+(?:\.\d+)?|\S")
DROP = {"\\left", "\\right", "\\big", "\\Big", "\\bigg", "\\Bigg", "\\bigl", "\\bigr", "\\Bigl", "\\Bigr", "\\biggl",
        "\\biggr", "\\Biggl", "\\Biggr", "\\bigm", "\\Bigm", "\\middle", "\\,", "\\;", "\\:", "\\!", "\\ ", "~",
        "\\quad", "\\qquad", "\\displaystyle", "\\textstyle", "\\scriptstyle", "\\limits", "\\nolimits",
        "\\nonumber", "\\notag", "&", "\\\\", "\\hfill", "\\enspace", "\\thinspace", "\\allowbreak", "\\xspace"}
# Wrappers that change the typeface, not the symbol. \mathcal and \mathbb are kept: those are different symbols.
FONTS = {"\\mathbf", "\\mathrm", "\\boldsymbol", "\\bm", "\\mathit", "\\mathsf", "\\mathtt", "\\mathnormal", "\\text",
         "\\textrm", "\\textit", "\\textbf", "\\textsf", "\\texttt", "\\textnormal", "\\operatorname", "\\mbox",
         "\\hbox", "\\rm", "\\bf", "\\it", "\\pmb", "\\bold", "\\ensuremath"}
DROP_WITH_ARG = {"\\tag", "\\label", "\\vspace", "\\hspace", "\\phantom", "\\vphantom", "\\hphantom"}
SAME = {"\\dfrac": "\\frac", "\\tfrac": "\\frac", "\\leq": "\\le", "\\geq": "\\ge", "\\neq": "\\ne",
        "\\rightarrow": "\\to", "\\lVert": "\\|", "\\rVert": "\\|", "\\Vert": "\\|", "\\lvert": "|", "\\rvert": "|",
        "\\vert": "|", "\\dots": "\\ldots", "\\cdots": "\\ldots", "\\dotsc": "\\ldots", "\\dotsb": "\\ldots",
        "\\colon": ":", "\\lbrace": "\\{", "\\rbrace": "\\}", "\\ast": "*", "\\prime": "'", "\\land": "\\wedge",
        "\\lor": "\\vee"}
ARGS = {"\\frac": 2, "\\binom": 2, "\\sqrt": 1, "\\overset": 2, "\\underset": 2, "\\stackrel": 2, "\\hat": 1,
        "\\bar": 1, "\\tilde": 1, "\\vec": 1, "\\dot": 1, "\\ddot": 1, "\\overline": 1, "\\underline": 1,
        "\\widehat": 1, "\\widetilde": 1, "\\mathcal": 1, "\\mathbb": 1, "\\mathfrak": 1, "\\mathscr": 1}


def parse_groups(tokens):
    """Nest {...} into lists. Unbalanced braces are tolerated (a stray } is dropped)."""
    root, stack = [], []
    current = root
    for token in tokens:
        if token == "{":
            group = []
            current.append(group)
            stack.append(current)
            current = group
        elif token == "}":
            if stack:
                current = stack.pop()
        else:
            current.append(token)
    return root


def emit(nodes):
    """Flatten a parsed equation into its canonical tokens.

    Braces that only group (`{d_k}`, the argument of \\mathbf) vanish. Braces that say how far a script or a
    command reaches are kept, in one canonical form: `x^2` and `x^{2}` are the same, `x^{2i}` keeps its braces,
    and `\\frac` always has two braced arguments. That is what stops `10000^{2i/d}` matching `10000^2 i/d`."""
    out = []
    i = 0
    while i < len(nodes):
        node = nodes[i]
        i += 1
        if isinstance(node, list):
            out += emit(node)
            continue
        node = SAME.get(node, node)
        if node in DROP or node in FONTS:
            continue
        if node in DROP_WITH_ARG:
            if i < len(nodes) and nodes[i] == "*":
                i += 1
            if i < len(nodes) and isinstance(nodes[i], list):
                i += 1
            continue
        if node in ("^", "_"):
            # Skip wrappers and spacing between the script mark and its argument.
            while i < len(nodes) and not isinstance(nodes[i], list) and (nodes[i] in DROP or nodes[i] in FONTS):
                i += 1
            if i >= len(nodes):
                out.append(node)
                continue
            argument = nodes[i]
            i += 1
            if isinstance(argument, list):
                inner = emit(argument)
            elif SAME.get(argument, argument) in ARGS:
                i -= 1
                inner, i = take_command(nodes, i)
            else:
                inner = emit([argument])
            out.append(node)
            out += inner if len(inner) == 1 else ["{"] + inner + ["}"]
            continue
        if node in ARGS:
            inner, i = take_command(nodes, i - 1)
            out += inner
            continue
        out.append(node)
    return out


def take_command(nodes, i):
    """Emit the command at nodes[i] with its arguments, each in braces. Returns (tokens, next index)."""
    name = SAME.get(nodes[i], nodes[i])
    i += 1
    out = [name]
    if name == "\\sqrt" and i < len(nodes) and nodes[i] == "[":
        close = i
        while close < len(nodes) and nodes[close] != "]":
            close += 1
        out += ["["] + emit(nodes[i + 1:close]) + ["]"]
        i = close + 1
    for _ in range(ARGS[name]):
        if i >= len(nodes):
            break
        argument = nodes[i]
        i += 1
        out += ["{"] + emit(argument if isinstance(argument, list) else [argument]) + ["}"]
    return out, i


def normalize(latex):
    """The canonical token list of one formula."""
    tokens = emit(parse_groups(TOKEN.findall(latex)))
    while tokens and tokens[-1] in (",", ".", ";"):
        tokens.pop()
    out = []
    for token in tokens:  # three typed dots are \ldots
        out.append(token)
        if out[-3:] == [".", ".", "."]:
            out[-3:] = ["\\ldots"]
    return out


def split_parts(latex):
    r"""A display line often holds several equations: side by side (\qquad, \quad, \\) or chained with an
    implication. Each part is looked up on its own, so one long line can still match the paper's short ones."""
    parts = re.split(r"\\qquad|\\quad(?![A-Za-z])|\\\\|\\Rightarrow(?![A-Za-z])|\\iff(?![A-Za-z])|\\implies(?![A-Za-z])"
                     r"|\\Longrightarrow(?![A-Za-z])|\\xrightarrow\s*\{[^{}]*\}", latex)
    return [p for p in parts if normalize(p)]


# ---------------------------------------------------------------- reading the LaTeX source
ENVIRONMENTS = ("equation", "align", "eqnarray", "gather", "multline", "displaymath", "flalign", "alignat", "math")


MACRO_FILES = (".sty", ".cls", ".def")


def read_source(path, suffixes=(".tex",)):
    """{file name: text} for every .tex file in a folder, a tarball, or a single (possibly gzipped) .tex file.

    arXiv serves all three under a name with no extension, so the kind is read from the bytes. With other
    `suffixes` (MACRO_FILES) it returns those files of a folder or tarball instead: papers keep their macros there."""
    path = Path(path)
    texts = {}
    if path.is_dir():
        for tex in sorted(p for p in path.rglob("*") if p.suffix in suffixes and p.is_file()):
            if not tex.name.startswith("._"):
                texts[str(tex.relative_to(path))] = tex.read_text(errors="replace")
        return texts
    data = path.read_bytes()
    try:
        with tarfile.open(fileobj=io.BytesIO(data)) as archive:   # read in memory: nothing is unpacked to disk
            for member in archive.getmembers():
                name = member.name[2:] if member.name.startswith("./") else member.name
                # "._name" files are the resource forks macOS tar adds, not LaTeX.
                if member.isfile() and name.endswith(tuple(suffixes)) and not name.rsplit("/", 1)[-1].startswith("._"):
                    texts[name] = archive.extractfile(member).read().decode("utf-8", "replace")
        return texts
    except tarfile.TarError:
        pass
    if data[:2] == b"\x1f\x8b":
        data = gzip.decompress(data)
    if data.lstrip()[:5] == b"%PDF-":
        raise SystemExit("%s is a PDF, not LaTeX source: arXiv has no source for this paper, so there is nothing "
                         "to compare with (run without --source and rely on the page check)" % path)
    if ".tex" in suffixes:
        texts[path.name] = data.decode("utf-8", "replace")
    return texts


def strip_comments(tex):
    return re.sub(r"(?<!\\)%.*", "", tex)


def braced(text, start):
    """The contents of the {...} that opens at text[start], and the index after its closing brace."""
    depth = 0
    for i in range(start, len(text)):
        if text[i] == "{" and (i == 0 or text[i - 1] != "\\"):
            depth += 1
        elif text[i] == "}" and text[i - 1] != "\\":
            depth -= 1
            if depth == 0:
                return text[start + 1:i], i + 1
    return None, start


def macros(tex):
    r"""{\name: body} for the \newcommand, \renewcommand, \providecommand, \def and \DeclareMathOperator
    definitions. Papers hide symbols behind these (\dmodel), so they are expanded. A macro that takes arguments
    (\newcommand{\norm}[1]{...}) is stored as (number of arguments, body); one with an optional argument is skipped."""
    found = {}
    for match in re.finditer(r"\\(?:(?:re)?newcommand|providecommand)\*?\s*\{?\s*(\\[A-Za-z]+)\s*\}?\s*(?:\[(\d)\])?\s*(?=\{)", tex):
        body, _ = braced(tex, match.end())
        if body is not None:
            found[match.group(1)] = (int(match.group(2)), body) if match.group(2) else body
    for match in re.finditer(r"\\def\s*(\\[A-Za-z]+)\s*(?=\{)", tex):
        body, _ = braced(tex, match.end())
        if body is not None:
            found[match.group(1)] = body
    for match in re.finditer(r"\\DeclareMathOperator\*?\s*\{\s*(\\[A-Za-z]+)\s*\}\s*(?=\{)", tex):
        body, _ = braced(tex, match.end())
        if body is not None:
            found[match.group(1)] = body
    return found


def expand(tex, table, rounds=4):
    if not table:
        return tex
    pattern = re.compile("(" + "|".join(re.escape(name) for name in sorted(table, key=len, reverse=True)) + r")(?![A-Za-z])")

    def once(text):
        out, pos = [], 0
        for match in pattern.finditer(text):
            if match.start() < pos:
                continue
            value = table[match.group(1)]
            end = match.end()
            if isinstance(value, tuple):
                # Each argument must be braced; `\norm x` and the definition itself are left as they are.
                count, value = value
                arguments = []
                for _ in range(count):
                    start = end
                    while start < len(text) and text[start] in " \t\n":
                        start += 1
                    argument, after = braced(text, start) if text[start:start + 1] == "{" else (None, start)
                    if argument is None:
                        break
                    arguments.append(argument)
                    end = after
                if len(arguments) != count:
                    continue
                value = re.sub(r"#(\d)", lambda m: "{%s}" % arguments[int(m.group(1)) - 1]
                               if 0 < int(m.group(1)) <= count else m.group(0), value)
            out += [text[pos:match.start()], "{", value, "}"]
            pos = end
        out.append(text[pos:])
        return "".join(out)

    for _ in range(rounds):
        new = once(tex)
        if new == tex:
            break
        tex = new
    return tex


INNER = re.compile(r"\\(?:begin|end)\{(?:aligned|split|gathered|alignedat)\*?\}(?:\{\d+\})?")
# "where head_i = ..." on a line of an align: the equation is what follows the connective.
LEAD_IN = re.compile(r"\s*(?:&\s*)?\\(?:text|textrm|textnormal|textit|mbox|intertext)\s*\{\s*(?:where|and|with|for|so|then|or|"
                     r"if|such that|subject to|s\.t\.|i\.e\.),?\s*\}(?:\s|~|\\[,;: ]|\\q?quad(?![A-Za-z]))*")


def source_formulas(texts, macro_texts=()):
    """[(file, raw formula)] for every display environment (whole, and line by line) and every inline formula.

    macro_texts: the text of files that only define macros (.sty, .cls), read for definitions, not formulas."""
    cleaned = {name: strip_comments(text) for name, text in texts.items()}
    table = {}
    for text in macro_texts:
        table.update(macros(strip_comments(text)))
    for text in cleaned.values():   # the paper's own files win over a style file
        table.update(macros(text))
    found = []
    for name, text in cleaned.items():
        text = expand(text, table)
        displays = []
        for env in ENVIRONMENTS:
            # Only alignat takes an argument. Anywhere else a leading {...} is the equation (an expanded macro).
            argument = r"\s*\{[^}]*\}" if env == "alignat" else ""
            displays += re.findall(r"\\begin\{%s\*?\}%s(.*?)\\end\{%s\*?\}" % (env, argument, env), text, flags=re.S)
        # Not after a backslash: `\\[2pt]` is a line break with extra space, not the start of a display.
        displays += re.findall(r"(?<!\\)\\\[(.*?)(?<!\\)\\\]", text, flags=re.S)
        displays += re.findall(r"\$\$(.*?)\$\$", text, flags=re.S)
        for body in displays:
            body = INNER.sub(" ", body)
            found.append((name, body))
            lines = re.split(r"\\\\(?:\[[^\]]*\])?|\\qquad|\\quad(?![A-Za-z])", body)
            if len(lines) > 1:
                found += [(name, line) for line in lines]
            for line in lines:
                lead = LEAD_IN.match(line)
                if lead:
                    found.append((name, line[lead.end():]))
        without_display = re.sub(r"\$\$.*?\$\$", " ", text, flags=re.S)
        found += [(name, body) for body in re.findall(r"\\\((.*?)\\\)", without_display, flags=re.S)]
        found += [(name, body) for body in re.findall(r"(?<!\\)\$([^$]+?)(?<!\\)\$", without_display)]
    return found


def differences(ours, theirs, limit=3):
    """The differing tokens, in words short enough for a table cell."""
    notes = []
    for tag, a0, a1, b0, b1 in difflib.SequenceMatcher(None, ours, theirs, autojunk=False).get_opcodes():
        if tag == "equal":
            continue
        mine, source = " ".join(ours[a0:a1]), " ".join(theirs[b0:b1])
        if tag == "replace":
            notes.append("entry has `%s`, source has `%s`" % (mine, source))
        elif tag == "delete":
            notes.append("entry has `%s`, source doesn't" % mine)
        else:
            notes.append("source has `%s`, entry doesn't" % source)
    shown = notes[:limit]
    if len(notes) > limit:
        shown.append("+%d more" % (len(notes) - limit))
    return "; ".join(shown)


def best_match(tokens, candidates):
    """(ratio, candidate tokens) of the closest source formula. candidates: a list of token lists."""
    best, best_tokens = 0.0, None
    matcher = difflib.SequenceMatcher(None, autojunk=False)
    matcher.set_seq2(tokens)
    for candidate in candidates:
        if candidate == tokens:
            return 1.0, candidate
        matcher.set_seq1(candidate)
        if matcher.real_quick_ratio() <= best or matcher.quick_ratio() <= best:
            continue
        ratio = matcher.ratio()
        if ratio > best:
            best, best_tokens = ratio, candidate
    return best, best_tokens


def source_match(equation, candidates):
    """`exact`, `near (0.NN): ...` or `not found` for one equation as written in the concept graph."""
    whole = normalize(equation)
    if not whole:
        return "not found"
    if whole in candidates:
        return "exact"
    parts = [normalize(part) for part in split_parts(equation)] or [whole]
    exact, near, missing = 0, [], []
    for part in parts:
        ratio, closest = best_match(part, candidates)
        if ratio >= 1.0:
            exact += 1
        elif ratio >= NEAR_THRESHOLD and closest is not None:
            near.append((ratio, part, closest))
        else:
            missing.append(part)
    if exact == len(parts):
        return "exact"
    if not near and not exact:
        return "not found"
    notes = []
    if near:
        ratio, part, closest = min(near, key=lambda item: item[0])
        notes.append(differences(part, closest))
    else:
        ratio = exact / float(len(parts))
    if missing:
        notes.append("%d of %d parts not found, e.g. `%s`" % (len(missing), len(parts), " ".join(missing[0][:12])))
    return "near (%.2f): %s" % (min(ratio, 0.99), "; ".join(notes))  # never print 1.00 for something that isn't exact


# ---------------------------------------------------------------- verification.md
def cell(text):
    return text.replace("|", "\\|").replace("\n", " ")


def uncell(text):
    return text.replace("\\|", "|").strip()


def equation_cell(equation):
    return "`" + cell(equation.replace("`", "'")) + "`"


def read_table(text):
    """[{'concept', 'equation', 'cited', 'source', 'page'}] from an existing verification.md."""
    rows = []
    for line in text.splitlines():
        if not line.startswith("|") or line.startswith("| #") or re.match(r"\|\s*-", line):
            continue
        cells = [uncell(c) for c in re.split(r"(?<!\\)\|", line.strip())[1:-1]]
        if len(cells) != 6:
            continue
        equation = cells[2]
        if equation.startswith("`") and equation.endswith("`"):
            equation = equation[1:-1]
        rows.append({"concept": cells[1], "equation": equation, "cited": cells[3], "source": cells[4], "page": cells[5]})
    return rows


def build(paper, source=None):
    """Write paper/verification.md. Returns the rows written."""
    graph = (paper / "concept_graph.md").read_text()
    rows = extract(graph)
    path = paper / "verification.md"
    previous = {}
    compared_with = None
    if path.exists():
        old_text = path.read_text()
        for row in read_table(old_text):
            previous.setdefault(row["equation"], []).append(row)
        noted = re.search(r"^> \*\*Compared with:\*\* (.*)$", old_text, flags=re.M)
        compared_with = noted.group(1).strip() if noted else None
    candidates = None
    if source is not None:
        texts = read_source(source)
        if not texts:
            raise SystemExit("no .tex files found in %s" % source)
        candidates, seen = [], set()
        for _, raw in source_formulas(texts, read_source(source, MACRO_FILES).values()):
            tokens = normalize(raw)
            if tokens and tuple(tokens) not in seen:
                seen.add(tuple(tokens))
                candidates.append(tokens)
        compared_with = "the LaTeX source `%s` (%d .tex file%s, %d formulas)" % (
            Path(source).name, len(texts), "" if len(texts) == 1 else "s", len(candidates))
    for row in rows:
        kept = previous.get(row["equation"].replace("`", "'"), [])
        old = kept.pop(0) if kept else None
        if not row["in_paper"]:
            row["source"], row["page"] = NOT_IN_PAPER, NOT_IN_PAPER
            continue
        if candidates is not None:
            row["source"] = source_match(row["equation"], candidates)
        else:
            row["source"] = old["source"] if old and old["source"] != NOT_IN_PAPER else NO_SOURCE
        row["page"] = old["page"] if old and old["page"] != NOT_IN_PAPER else ""
    lines = [
        "# Equation verification: %s" % paper_title(graph),
        "",
        "> Every equation in [concept_graph.md](concept_graph.md), re-checked against the paper. The table is generated by",
        "> `verify_equations.py`; re-running keeps the verdicts of rows whose equation hasn't changed.",
        "> **Source match** is mechanical: the equation's tokens compared with the paper's LaTeX source.",
        "> **Page check** is a second reading of the rendered page, symbol by symbol: `ok p.N`, `fixed p.N: <what changed>`",
        "> or `unreadable p.N`. Rows marked `%s` are the graph's own formulas and need no verdict." % NOT_IN_PAPER,
        "> **Compared with:** %s" % (compared_with or "no LaTeX source"),
        "",
        HEADER,
        "|---|---|---|---|---|---|",
    ]
    for number, row in enumerate(rows, 1):
        lines.append("| %d | %s | %s | %s | %s | %s |" % (number, row["concept"], equation_cell(row["equation"]),
                                                       cell(row["cited"]), cell(row["source"]), cell(row["page"])))
    path.write_text("\n".join(lines) + "\n")
    return rows


def check(paper):
    """(errors, warnings, summary) for paper/verification.md against paper/concept_graph.md."""
    path = paper / "verification.md"
    if not path.exists():
        return ["verification.md not found (run verify_equations.py %s)" % paper], [], ""
    table = read_table(path.read_text())
    errors, warnings = [], []
    graph_path = paper / "concept_graph.md"
    if graph_path.exists():
        expected = [(r["concept"], r["equation"].replace("`", "'"), r["in_paper"]) for r in extract(graph_path.read_text())]
        listed = [(r["concept"], r["equation"]) for r in table]
        missing = [e for e in expected if (e[0], e[1]) not in listed]
        extra = [l for l in listed if l not in [(e[0], e[1]) for e in expected]]
        if missing or extra:
            names = sorted({e[0] for e in missing} | {l[0] for l in extra})
            errors.append("out of date: %d equation(s) changed in concept_graph.md since the table was written (%s); "
                          "re-run verify_equations.py and check the new rows" % (len(missing) + len(extra), ", ".join(names)))
        labelled = {(e[0], e[1]) for e in expected if not e[2]}
        wrong = [r for r in table if r["page"] == NOT_IN_PAPER and (r["concept"], r["equation"]) not in labelled
                 and (r["concept"], r["equation"]) in [(e[0], e[1]) for e in expected]]
        if wrong:
            errors.append("%d row(s) are marked `%s` but the entry doesn't label the equation **not in paper**: rows %s"
                          % (len(wrong), NOT_IN_PAPER, ", ".join("#%d" % (table.index(r) + 1) for r in wrong)))
    need, done = 0, 0
    for number, row in enumerate(table, 1):
        verdict = row["page"]
        if verdict == NOT_IN_PAPER:
            continue
        need += 1
        where = "#%d %s" % (number, row["concept"])
        if verdict == NOT_CHECKED:
            warnings.append("%s: %s" % (where, NOT_CHECKED))
        elif not verdict:
            errors.append("%s: no page-check verdict" % where)
        elif not VERDICT_OK.match(verdict):
            errors.append("%s: `%s` isn't `ok p.N`, `fixed p.N: <what changed>` or `unreadable p.N`" % (where, verdict))
        else:
            done += 1
            if verdict.startswith("unreadable"):
                warnings.append("%s: %s (tell the learner this equation could only be partly read)" % (where, verdict))
        if row["source"].startswith("not found") and verdict.startswith("ok"):
            warnings.append("%s: page check says ok, but the LaTeX source has no match; look again" % where)
    summary = "%d equations, %d need a verdict, %d checked against the page" % (len(table), need, done)
    return errors, warnings, summary


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("paper", type=Path, help="papers/<slug>")
    parser.add_argument("--source", type=Path, help="the paper's LaTeX source: a folder, a .tar.gz, or one .tex file")
    parser.add_argument("--check", action="store_true", help="don't write; exit 1 if any row still needs a verdict")
    args = parser.parse_args()
    if not (args.paper / "concept_graph.md").exists():
        sys.exit("no concept_graph.md in %s" % args.paper)
    if args.check:
        errors, warnings, summary = check(args.paper)
        for warning in warnings:
            print("WARN  " + warning)
        for error in errors:
            print("FAIL  " + error)
        print(summary or "nothing checked")
        sys.exit(1 if errors else 0)
    if args.source is not None and not args.source.exists():
        sys.exit("no such source: %s" % args.source)
    rows = build(args.paper, args.source)
    todo = [r for r in rows if r["in_paper"] and not r["page"]]
    print("wrote %s: %d equations, %d labelled not in paper, %d still need a page check"
          % (args.paper / "verification.md", len(rows), sum(1 for r in rows if not r["in_paper"]), len(todo)))
    for row in rows:
        if row["in_paper"] and row["source"].startswith(("near", "not found")):
            print("  look first at %s: %s" % (row["concept"], row["source"]))


if __name__ == "__main__":
    main()
