#!/usr/bin/env python3
"""Maintain the learner's cross-paper knowledge graph (knowledge_graph.md) without a model.

    python3 knowledge_graph.py seed papers/<slug>                 # add a paper's concepts as `seen`
    python3 knowledge_graph.py set sdpa learned --evidence "exercise 01 passed" --paper-dir papers/<slug>
    python3 knowledge_graph.py set sdpa learning --evidence "asked to redo it" --reset
    python3 knowledge_graph.py render                             # rebuild the Mermaid map from the table
    python3 knowledge_graph.py check                              # exit 1 and list every problem
    python3 knowledge_graph.py list --json                        # the whole graph, for the Mac app
    python3 knowledge_graph.py prereqs papers/<slug> --json       # what this paper needs that isn't learned yet

The graph is `--graph PATH`, else `$RESEARCHER_PAL_HOME/knowledge_graph.md`, else
`~/researcher-pal/knowledge_graph.md`. The file format and the rules this script enforces are in
`references/knowledge_graph_template.md`.

Every write regenerates the map from the Topics table, updates "Last updated", and replaces the file in one
step. Status only moves forward (seen < known < learning < learned) unless `--reset` is given. Topics, edges
and other papers' rows are never deleted. A command that changes nothing leaves the file untouched.
Standard library only.
"""
import argparse
import datetime
import json
import os
import re
import sys
import tempfile
from pathlib import Path
from urllib.parse import quote, unquote

sys.path.insert(0, str(Path(__file__).resolve().parent))
from check_learning import RESERVED_IDS, entries, github_anchor, lint_mermaid, strip_code  # noqa: E402

STATUSES = ["seen", "known", "learning", "learned"]  # in forward order
STATUS_CELL = {"seen": "\U0001F441 seen", "known": "\u2611\ufe0f known",
               "learning": "\U0001F536 learning", "learned": "\u2705 learned"}
CLASS_DEFS = [("learned", "fill:#dcfce7,stroke:#16a34a,color:#14532d"),
              ("learning", "fill:#fef3c7,stroke:#d97706,color:#78350f"),
              ("known", "fill:#e0f2fe,stroke:#0284c7,color:#0c4a6e"),
              ("seen", "fill:#f1f5f9,stroke:#94a3b8,color:#334155")]
EXTERNAL_DEF = ("external", "fill:#f1f5f9,stroke:#94a3b8,color:#334155")
LEGEND = ("> **Status:** \u2705 learned \u00b7 \U0001F536 learning \u00b7 \u2611\ufe0f known before (you said so) "
          "\u00b7 \U0001F441 seen (analyzed, not practiced yet)")
PREAMBLE = ("# Knowledge graph\n\n"
            "> Maintained by researcher-pal: one map of what you've learned, across all papers.\n"
            + LEGEND + "\n> **Last updated:** \n")
MAP_INTRO = "Arrows go from prerequisite to topic. Colors show status; boxes group topics by field."
TOPICS_HEADER = "| Topic | Status | Field | Papers | Evidence | Updated |\n|---|---|---|---|---|---|"
PAPERS_HEADER = "| Paper | Folder | Started | Topics learned / concepts in paper |\n|---|---|---|---|"
DEFAULT_FIELD = "Unsorted"
SPLIT_MAPS_PAST = 60  # topics; beyond this one map stops being readable
TOPIC_CELL = re.compile(r"`([A-Za-z_]\w*)`\s*:\s*(.+)$")
STATUS_WORD = re.compile(r"(?:\S+\s+)?(\w+)$")
DATE = re.compile(r"\d{4}-\d{2}-\d{2}$")
LINK = re.compile(r"\[((?:[^\]\\]|\\.)*)\]\(\s*(<[^>]*>|[^)\s]*)\s*\)")
COUNTS = re.compile(r"(\d+)\s*(?:learned)?\s*(?:\+\s*(\d+)\s*known)?\s*/\s*(\d+)")
MERMAID_BLOCK = re.compile(r"^```mermaid\s*\n(.*?)^```", flags=re.S | re.M)


class GraphError(Exception):
    """A problem the learner (or the caller) has to fix; printed without a traceback."""


# ---------------------------------------------------------------- paths and dates
def graph_path(option):
    if option:
        return Path(option).expanduser()
    home = os.environ.get("RESEARCHER_PAL_HOME")
    return (Path(home).expanduser() if home else Path.home() / "researcher-pal") / "knowledge_graph.md"


def a_date(text):
    if not DATE.match(text):
        raise argparse.ArgumentTypeError("dates are YYYY-MM-DD, got %r" % text)
    return text


def resolve(path, graph_file):
    """Absolute form of a path written in the graph; relative ones are relative to the graph's folder."""
    path = Path(path).expanduser()
    return (path if path.is_absolute() else graph_file.parent / path).resolve()


# ---------------------------------------------------------------- Markdown tables
def split_row(line):
    cells = re.split(r"(?<!\\)\|", line.strip())
    return [cell.strip().replace("\\|", "|") for cell in cells[1:-1]]


def join_row(cells):
    return "| " + " | ".join(" ".join(str(cell).split()).replace("|", "\\|") for cell in cells) + " |"


def table_rows(body, first_header):
    """(prose before the table, [cells] for each data row)."""
    prose, rows = [], []
    for line in body.splitlines():
        if not line.lstrip().startswith("|"):
            if not rows and line.strip():
                prose.append(line.rstrip())
            continue
        cells = split_row(line)
        if cells and cells[0] == first_header or all(re.match(r":?-+:?$", cell) for cell in cells):
            continue
        rows.append(cells)
    return "\n".join(prose), rows


def parse_papers_cell(cell):
    """[{raw, title, path, anchor}]: Markdown links, and plain paper names from older files (path None)."""
    items = []

    def plain(text):
        for name in text.split(";"):
            if name.strip():
                items.append({"raw": name.strip(), "title": name.strip(), "path": None, "anchor": None})

    position = 0
    for match in LINK.finditer(cell):
        plain(cell[position:match.start()])
        path, _, anchor = match.group(2).strip("<>").partition("#")
        items.append({"raw": match.group(0), "title": re.sub(r"\\(.)", r"\1", match.group(1)),
                      "path": unquote(path), "anchor": anchor or None})
        position = match.end()
    plain(cell[position:])
    return items


def paper_link(paper, concept_id):
    title = re.sub(r"([\\\[\]])", r"\\\1", paper["title"])
    # Percent-encoded so a folder with spaces or parentheses is still one valid Markdown link target.
    raw = "[%s](%s#%s)" % (title, quote(str(paper["graph"]), safe="/"), paper["anchors"][concept_id])
    return {"raw": raw, "title": paper["title"], "path": str(paper["graph"]), "anchor": paper["anchors"][concept_id]}


# ---------------------------------------------------------------- reading a paper's concept graph
def read_paper(paper_dir):
    folder = Path(paper_dir).expanduser().resolve()
    path = folder / "concept_graph.md"
    if not path.is_file():
        raise GraphError("no concept graph at %s" % path)
    text = path.read_text(encoding="utf-8")
    prose = strip_code(text)
    head = re.split(r"^## ", prose, maxsplit=1, flags=re.M)[0]
    heading = re.search(r"^# (.+?)\s*$", head, flags=re.M)
    title = re.sub(r":\s*concept graph\s*$", "", heading.group(1), flags=re.I).strip() if heading else folder.name
    field = re.search(r"^>\s*\*\*Field:\*\*\s*(.+?)\s*$", head, flags=re.M)
    concepts_section = re.search(r"^## Concepts.*?$(.*?)(?=^## |\Z)", prose, flags=re.S | re.M)
    found = [entry for entry in entries(concepts_section.group(1) if concepts_section else prose) if entry[0]]
    concepts = [(cid, name.strip()) for cid, name, _ in found]
    kinds = {}
    for cid, _, body in found:
        kind = re.search(r"\*\*Kind:\*\*\s*([a-z]+)", body)
        kinds[cid] = kind.group(1) if kind else None
    blocks = MERMAID_BLOCK.findall(text)
    return {"folder": folder, "graph": path, "title": title or folder.name,
            "field": field.group(1) if field else None,
            "concepts": concepts,
            "kinds": kinds,
            "anchors": {cid: github_anchor("%s: %s" % (cid, name)) for cid, name in concepts},
            "edges": lint_mermaid(blocks[0])[2] if blocks else []}


# ---------------------------------------------------------------- reading the knowledge graph
def empty_graph(path):
    return {"path": path, "preamble": PREAMBLE, "map_intro": MAP_INTRO, "topics": [], "papers": [], "edges": [],
            "subgraphs": {}, "topics_intro": "", "papers_intro": "", "extra": [], "map_nodes": {}, "map_problems": [],
            "missing": ["## Map", "## Topics", "## Papers"]}


def load(path):
    """(graph, problems). Problems are the ones that make rewriting the file unsafe: rows that can't be read."""
    graph, problems = empty_graph(path), []
    if not path.exists():
        return graph, problems
    text = path.read_text(encoding="utf-8")
    parts = re.split(r"^(## .*)$", text, flags=re.M)
    graph["preamble"] = parts[0]
    graph["missing"] = []
    found = set()
    for heading, body in zip(parts[1::2], parts[2::2]):
        name = heading[3:].strip()
        if name in found or name not in ("Map", "Topics", "Papers"):
            graph["extra"].append((heading, body))
            continue
        found.add(name)
        if name == "Map":
            read_map(graph, body)
        elif name == "Topics":
            graph["topics_intro"], rows = table_rows(body, "Topic")
            for cells in rows:
                topic, problem = read_topic(cells)
                problems += [problem] if problem else []
                graph["topics"] += [topic] if topic else []
        else:
            graph["papers_intro"], rows = table_rows(body, "Paper")
            for cells in rows:
                if len(cells) != 4:
                    problems.append("malformed Papers row (expected 4 cells, found %d): %s" % (len(cells), join_row(cells)))
                    continue
                graph["papers"].append(dict(zip(("title", "folder", "started", "counts"), cells)))
    graph["missing"] = ["## " + name for name in ("Map", "Topics", "Papers") if name not in found]
    ids = [topic["id"] for topic in graph["topics"]]
    problems += ["duplicate topic ID `%s`" % tid for tid in sorted(set(ids)) if ids.count(tid) > 1]
    return graph, problems


def read_map(graph, body):
    blocks = MERMAID_BLOCK.findall(body)
    intro = body.split("```", 1)[0].strip()
    graph["map_intro"] = re.split(r"^### ", intro, maxsplit=1, flags=re.M)[0].strip() or MAP_INTRO
    if not blocks:
        graph["map_problems"] = ["the Map section has no ```mermaid block"]
        return
    # Only the first block is the full map; the per-field maps after it repeat its nodes and edges.
    problems, graph["map_nodes"], edges = lint_mermaid(blocks[0])
    graph["map_problems"] = [p for p in problems if "flowchart TD" not in p]
    for edge in edges:
        if edge not in graph["edges"]:
            graph["edges"].append(edge)
    for sub_id, label in re.findall(r'^\s*subgraph\s+(\w+)\s*\["([^"]*)"\]', blocks[0], flags=re.M):
        graph["subgraphs"].setdefault(label, sub_id)


def read_topic(cells):
    """(topic, None) or (None, problem)."""
    row = join_row(cells)
    if len(cells) != 6:
        return None, "malformed Topics row (expected 6 cells, found %d): %s" % (len(cells), row)
    name = TOPIC_CELL.match(cells[0])
    if not name:
        return None, "malformed Topics row (the first cell should be `id`: Label): %s" % row
    word = STATUS_WORD.match(cells[1])
    if not word or word.group(1) not in STATUSES:
        return None, "unknown status `%s` for `%s` (use %s)" % (cells[1], name.group(1), ", ".join(STATUSES))
    return {"id": name.group(1), "label": name.group(2).strip(), "status": word.group(1), "field": cells[2] or DEFAULT_FIELD,
            "papers": parse_papers_cell(cells[3]), "evidence": cells[4], "updated": cells[5]}, None


def load_for_write(path):
    graph, problems = load(path)
    if problems:
        raise GraphError("%s has rows this script can't read, so it won't rewrite the file. Fix them first:\n  %s"
                         % (path, "\n  ".join(problems)))
    return graph


def find_topic(graph, topic_id):
    return next((topic for topic in graph["topics"] if topic["id"] == topic_id), None)


# ---------------------------------------------------------------- writing the knowledge graph
def ordered_topics(graph):
    """By field (in the order fields first appeared), then by ID."""
    fields = []
    for topic in graph["topics"]:
        if topic["field"] not in fields:
            fields.append(topic["field"])
    return sorted(graph["topics"], key=lambda topic: (fields.index(topic["field"]), topic["id"]))


def subgraph_ids(graph, topics):
    """{field: Mermaid subgraph ID}, keeping the IDs already in the file."""
    taken = {topic["id"] for topic in topics} | RESERVED_IDS
    ids = {}
    for topic in topics:
        field = topic["field"]
        if field in ids:
            continue
        candidate = graph["subgraphs"].get(field) or re.sub(r"[^a-z0-9]+", "_", field.lower()).strip("_") or "field"
        if candidate[0].isdigit():
            candidate = "f_" + candidate
        while candidate.lower() in taken:
            candidate += "_field"
        ids[field] = candidate
        taken.add(candidate)
    return ids


def mermaid_label(label):
    label = label.replace('"', "'").replace("<", "#lt;").replace(">", "#gt;")
    return re.sub(r"[$\\`]", "", label)


def node_line(topic, klass=None):
    return '    %s["%s"]:::%s' % (topic["id"], mermaid_label(topic["label"]), klass or topic["status"])


def mermaid(groups, edges, stubs=()):
    """groups: [(subgraph ID, field, topics)]; stubs: topics from other fields, drawn grey."""
    lines = ["flowchart LR"] + ["  classDef %s %s" % pair for pair in CLASS_DEFS + ([EXTERNAL_DEF] if stubs else [])]
    for sub_id, field, topics in groups:
        lines += ["", '  subgraph %s["%s"]' % (sub_id, mermaid_label(field))]
        lines += [node_line(topic) for topic in topics] + ["  end"]
    if stubs:
        lines += [""] + [node_line(topic, "external")[2:] for topic in stubs]
    if edges:
        lines += [""] + ["  %s --> %s" % edge for edge in edges]
    return "```mermaid\n" + "\n".join(lines) + "\n```"


def render_map(graph):
    topics = ordered_topics(graph)
    ids = subgraph_ids(graph, topics)
    groups = [(ids[field], field, [t for t in topics if t["field"] == field]) for field in ids]
    parts = [graph["map_intro"], mermaid(groups, graph["edges"])]
    if len(topics) > SPLIT_MAPS_PAST:
        by_id = {topic["id"]: topic for topic in topics}
        for group in groups:
            inside = {topic["id"] for topic in group[2]}
            edges = [edge for edge in graph["edges"] if edge[1] in inside and edge[0] in by_id]
            stubs = []
            for source, _ in edges:
                if source not in inside and by_id[source] not in stubs:
                    stubs.append(by_id[source])
            parts += ["### " + group[1], mermaid([group], edges, stubs)]
    return "\n\n".join(parts)


def serialize(graph):
    topic_rows = [join_row(["`%s`: %s" % (t["id"], t["label"]), STATUS_CELL[t["status"]], t["field"],
                            "; ".join(item["raw"] for item in t["papers"]), t["evidence"], t["updated"]])
                  for t in ordered_topics(graph)]
    paper_rows = [join_row([p["title"], p["folder"], p["started"], p["counts"]]) for p in graph["papers"]]
    preamble = re.sub(r"^> \*\*Status:\*\*.*$", LEGEND, graph["preamble"].rstrip(), flags=re.M)
    text = "\n\n".join([preamble, "## Map", render_map(graph),
                        "## Topics", "\n\n".join(filter(None, [graph["topics_intro"], "\n".join([TOPICS_HEADER] + topic_rows)])),
                        "## Papers", "\n\n".join(filter(None, [graph["papers_intro"], "\n".join([PAPERS_HEADER] + paper_rows)]))])
    for heading, body in graph["extra"]:
        text += "\n\n" + heading + body.rstrip()
    return text + "\n"


def stamp(preamble, date):
    line = "> **Last updated:** " + date
    if re.search(r"^> \*\*Last updated:\*\*", preamble, flags=re.M):
        return re.sub(r"^> \*\*Last updated:\*\*.*$", line, preamble, flags=re.M)
    return preamble.rstrip() + "\n" + line + "\n"


def save(graph, date):
    """Write the file if anything changed. Returns whether it did."""
    path = graph["path"]
    refresh_counts(graph)
    if path.exists() and serialize(graph) == path.read_text(encoding="utf-8"):
        return False
    graph["preamble"] = stamp(graph["preamble"], date)
    path.parent.mkdir(parents=True, exist_ok=True)
    # A temp file in the same folder, then a rename: a reader never sees a half-written graph.
    handle, temp = tempfile.mkstemp(dir=str(path.parent), prefix=".knowledge_graph.", suffix=".tmp")
    try:
        with os.fdopen(handle, "w", encoding="utf-8") as out:
            out.write(serialize(graph))
        os.replace(temp, str(path))
    except BaseException:
        if os.path.exists(temp):
            os.unlink(temp)
        raise
    return True


# ---------------------------------------------------------------- merging
def paper_folder(row, graph_file):
    folder = row["folder"].strip().strip("`").strip()
    return resolve(folder, graph_file) if folder else None


def refresh_counts(graph):
    """Recount "learned / concepts" for every paper whose concept graph can still be read."""
    status = {topic["id"]: topic["status"] for topic in graph["topics"]}
    for row in graph["papers"]:
        folder = paper_folder(row, graph["path"])
        if not folder or not (folder / "concept_graph.md").is_file():
            continue
        ids = [cid for cid, _ in read_paper(folder)["concepts"]]
        row["counts"] = "%d learned + %d known / %d" % (sum(status.get(cid) == "learned" for cid in ids),
                                                         sum(status.get(cid) == "known" for cid in ids), len(ids))


def has_paper(topic, paper, graph_file):
    return any(item["path"] and resolve(item["path"], graph_file) == paper["graph"] for item in topic["papers"])


def merge_paper(graph, paper, date, only=None):
    """Add the paper's concepts (or just the ones in `only`) as topics, plus its edges and its Papers row."""
    added = []
    for concept_id, name in paper["concepts"]:
        if only is not None and concept_id not in only:
            continue
        link = paper_link(paper, concept_id)
        topic = find_topic(graph, concept_id)
        if topic is None:
            graph["topics"].append({"id": concept_id, "label": name, "status": "seen",
                                    "field": paper["field"] or DEFAULT_FIELD, "papers": [link],
                                    "evidence": "analyzed in %s" % paper["title"], "updated": date})
            added.append(concept_id)
            continue
        if topic["field"] == DEFAULT_FIELD and paper["field"]:
            # Seeded before the paper named its field (an older analysis, since brought up to date).
            topic["field"] = paper["field"]
            topic["updated"] = date
        if not has_paper(topic, paper, graph["path"]):
            plain = [i for i, item in enumerate(topic["papers"]) if item["path"] is None and item["title"] == paper["title"]]
            if plain:  # an older file named this paper without linking it: same text, now a link
                topic["papers"][plain[0]] = link
            else:
                topic["papers"].append(link)
            topic["updated"] = date
    ids = {topic["id"] for topic in graph["topics"]}
    for edge in paper["edges"]:
        if edge[0] in ids and edge[1] in ids and edge[0] != edge[1] and edge not in graph["edges"]:
            graph["edges"].append(edge)
    row = next((r for r in graph["papers"] if paper_folder(r, graph["path"]) == paper["folder"]), None) or next(
        (r for r in graph["papers"] if r["title"] == paper["title"] or r["title"].startswith(paper["title"] + " (")), None)
    if row is None:
        row = {"title": paper["title"], "started": date, "counts": ""}
        graph["papers"].append(row)
    row["folder"] = "`%s/`" % paper["folder"]
    return added


# ---------------------------------------------------------------- commands
def cmd_seed(args):
    graph = load_for_write(args.graph)
    paper = read_paper(args.paper_dir)
    if not paper["concepts"]:
        raise GraphError("%s has no `### id: Name` concept entries" % paper["graph"])
    added = merge_paper(graph, paper, args.date)
    changed = save(graph, args.date)
    print("%s: %d topic(s) added as seen, %d already in the graph%s"
          % (paper["title"], len(added), len(paper["concepts"]) - len(added), "" if changed else "; nothing changed"))


def cmd_set(args):
    graph = load_for_write(args.graph)
    paper = read_paper(args.paper_dir) if args.paper_dir else None
    topic = find_topic(graph, args.topic_id)
    if topic is None and paper is None:
        raise GraphError("topic `%s` isn't in the graph. Pass --paper-dir with the paper it comes from to add it."
                         % args.topic_id)
    if paper is not None:
        if topic is None and args.topic_id not in paper["anchors"]:
            raise GraphError("topic `%s` isn't in the graph, and %s has no such concept" % (args.topic_id, paper["graph"]))
        if args.topic_id in paper["anchors"]:
            merge_paper(graph, paper, args.date, only=[args.topic_id])
        topic = find_topic(graph, args.topic_id)
    old, new = topic["status"], args.status
    step = STATUSES.index(new) - STATUSES.index(old)
    evidence = " ".join(args.evidence.split())
    if step > 0:
        topic.update(status=new, evidence=evidence, updated=args.date)
        message = "`%s`: %s -> %s" % (topic["id"], old, new)
    elif step == 0:
        if evidence and evidence not in topic["evidence"].split("; "):
            topic.update(evidence="; ".join(filter(None, [topic["evidence"], evidence])), updated=args.date)
        message = "`%s` is already %s" % (topic["id"], old)
    elif args.reset:
        topic.update(status=new, evidence="%s; reset" % evidence, updated=args.date)
        message = "`%s`: %s -> %s (reset)" % (topic["id"], old, new)
    else:
        message = ("`%s` stays %s: status only moves forward, so %s was not applied (pass --reset to move it back)"
                   % (topic["id"], old, new))
    save(graph, args.date)
    print(message)


def cmd_render(args):
    graph = load_for_write(args.graph)
    changed = save(graph, args.date)
    print("%s: %d topics, %d edges%s" % (args.graph, len(graph["topics"]), len(graph["edges"]),
                                       "" if changed else "; nothing changed"))


def find_problems(path):
    """(problems, warnings) for the file as it stands."""
    if not path.exists():
        return ["no knowledge graph at %s" % path], []
    graph, problems = load(path)
    problems = ["missing section %s" % name for name in graph["missing"]] + problems + graph["map_problems"]
    warnings = []
    rows = {topic["id"]: topic for topic in graph["topics"]}
    for topic in graph["topics"]:
        if not DATE.match(topic["updated"]):
            problems.append("`%s`: Updated should be YYYY-MM-DD, found `%s`" % (topic["id"], topic["updated"]))
        for item in topic["papers"]:
            if item["path"] and not resolve(item["path"], path).is_file():
                warnings.append("`%s`: the Papers link to %s points at a file that doesn't exist" % (topic["id"], item["path"]))
    if "## Map" not in graph["missing"] and "## Topics" not in graph["missing"]:
        for edge in graph["edges"]:
            missing = [end for end in edge if end not in rows]
            if missing:
                problems.append("edge %s --> %s: no Topics row for %s" % (edge[0], edge[1], ", ".join("`%s`" % m for m in missing)))
        # A name that only appears in an edge isn't a drawn node; the edge check above already reports it.
        drawn = {node_id: klass for node_id, (label, klass) in graph["map_nodes"].items() if label is not None}
        for node_id, klass in drawn.items():
            if node_id not in rows:
                problems.append("map node `%s` has no Topics row" % node_id)
            elif klass and klass != rows[node_id]["status"]:
                problems.append("map node `%s` is drawn as %s but its row says %s" % (node_id, klass, rows[node_id]["status"]))
        problems += ["topic `%s` has a row but no node in the map" % tid for tid in rows if tid not in drawn]
    return problems, warnings


def cmd_check(args):
    problems, warnings = find_problems(args.graph)
    for warning in warnings:
        print("WARN  " + warning)
    for problem in problems:
        print("FAIL  " + problem)
    print("%s: %s" % (args.graph, "%d problem(s)" % len(problems) if problems else "ok"))
    sys.exit(1 if problems else 0)


def as_json(graph):
    path = graph["path"]
    topics = []
    for topic in ordered_topics(graph):
        papers = [{"title": item["title"], "path": str(resolve(item["path"], path)) if item["path"] else None,
                   "anchor": item["anchor"]} for item in topic["papers"]]
        topics.append({"id": topic["id"], "label": topic["label"], "status": topic["status"], "field": topic["field"],
                       "papers": papers, "evidence": topic["evidence"], "updated": topic["updated"],
                       "prerequisites": [a for a, b in graph["edges"] if b == topic["id"]]})
    papers = []
    for row in graph["papers"]:
        counts = COUNTS.search(row["counts"])
        folder = paper_folder(row, path)
        papers.append({"title": row["title"], "folder": str(folder) if folder else None, "started": row["started"],
                       "learned": int(counts.group(1)) if counts else None,
                       "known": int(counts.group(2) or 0) if counts else None,
                       "concepts": int(counts.group(3)) if counts else None})
    return {"topics": topics, "papers": papers}


def cmd_list(args):
    graph, problems = load(args.graph)
    if problems:
        raise GraphError("%s has rows this script can't read:\n  %s" % (args.graph, "\n  ".join(problems)))
    data = as_json(graph)
    if args.json:
        print(json.dumps(data, ensure_ascii=False, indent=2))
        return
    for topic in data["topics"]:
        print("%-9s %-28s %s (%s)" % (topic["status"], topic["id"], topic["label"], topic["field"]))


def library_path(option):
    if option:
        return Path(option).expanduser()
    home = os.environ.get("RESEARCHER_PAL_HOME")
    return (Path(home).expanduser() if home else Path.home() / "researcher-pal") / "papers"


def paper_prerequisites(paper):
    """[(id, name)] the paper needs but doesn't teach: its `**Kind:** prerequisite` entries. A concept graph
    that labels no entry with a Kind makes no such distinction, so every concept counts."""
    if not any(paper["kinds"].values()):
        return list(paper["concepts"])
    return [(cid, name) for cid, name in paper["concepts"] if paper["kinds"][cid] == "prerequisite"]


def missing_prerequisites(paper, graph, library, skip_known=False):
    """The `prereqs` answer: the paper's prerequisites that aren't `learned`, and who else covers each."""
    others = []
    if library.is_dir():
        for folder in sorted(p for p in library.iterdir() if (p / "concept_graph.md").is_file()):
            if folder.resolve() == paper["folder"]:
                continue
            try:
                others.append(read_paper(folder))
            except (GraphError, OSError, UnicodeDecodeError):
                continue  # one unreadable paper doesn't hide the rest
    missing = []
    for concept_id, name in paper_prerequisites(paper):
        topic = find_topic(graph, concept_id)
        status = topic["status"] if topic else "unseen"
        if status == "learned" or (skip_known and status == "known"):
            continue
        covering = [other for other in others if concept_id in other["kinds"]]
        # A paper that teaches the topic comes before one that only lists it as its own prerequisite.
        covering.sort(key=lambda other: (other["kinds"][concept_id] == "prerequisite", other["folder"].name))
        missing.append({"id": concept_id, "title": name, "status": status,
                        "covered_by": [{"paper": other["folder"].name, "title": other["title"]} for other in covering]})
    return {"paper": paper["folder"].name, "missing": missing}


def cmd_prereqs(args):
    paper = read_paper(args.paper_dir)
    graph, problems = load(args.graph)
    if problems:
        raise GraphError("%s has rows this script can't read:\n  %s" % (args.graph, "\n  ".join(problems)))
    data = missing_prerequisites(paper, graph, library_path(args.library), args.skip_known)
    if args.json:
        print(json.dumps(data, ensure_ascii=False, indent=2))
        return
    if not data["missing"]:
        print("%s: every prerequisite is learned" % paper["title"])
        return
    print("%s: %d prerequisite(s) not learned yet" % (paper["title"], len(data["missing"])))
    for item in data["missing"]:
        covered = "; ".join("%s (%s)" % (c["title"], c["paper"]) for c in item["covered_by"])
        print("  %-9s %-28s %s%s" % (item["status"], item["id"], item["title"],
                                    "\n%s covered by: %s" % (" " * 12, covered) if covered else ""))


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    shared = argparse.ArgumentParser(add_help=False)
    shared.add_argument("--graph", help="the knowledge graph file (default: $RESEARCHER_PAL_HOME/knowledge_graph.md, "
                                        "else ~/researcher-pal/knowledge_graph.md)")
    dated = argparse.ArgumentParser(add_help=False)
    dated.add_argument("--date", type=a_date, default=datetime.date.today().isoformat(), help="YYYY-MM-DD (default: today)")
    commands = parser.add_subparsers(dest="command", required=True)

    seed = commands.add_parser("seed", parents=[shared, dated], help="add a paper's concepts as `seen` topics")
    seed.add_argument("paper_dir", help="the paper's folder (it holds concept_graph.md)")
    seed.set_defaults(run=cmd_seed)

    setter = commands.add_parser("set", parents=[shared, dated], help="move a topic's status forward")
    setter.add_argument("topic_id")
    setter.add_argument("status", choices=STATUSES)
    setter.add_argument("--evidence", required=True, help='what shows it, e.g. "exercise 01 passed"')
    setter.add_argument("--paper-dir", help="the paper the topic comes from; needed to add a topic that isn't in the graph")
    setter.add_argument("--reset", action="store_true", help="allow the status to move backward")
    setter.set_defaults(run=cmd_set)

    render = commands.add_parser("render", parents=[shared, dated], help="rebuild the Mermaid map from the Topics table")
    render.set_defaults(run=cmd_render)
    check = commands.add_parser("check", parents=[shared], help="list every problem; exit 1 if there is one")
    check.set_defaults(run=cmd_check)
    lister = commands.add_parser("list", parents=[shared], help="print the topics")
    lister.add_argument("--json", action="store_true", help="print the whole graph as JSON")
    lister.set_defaults(run=cmd_list)

    prereqs = commands.add_parser("prereqs", parents=[shared],
                                  help="the topics a paper needs that aren't learned yet, and which papers cover them")
    prereqs.add_argument("paper_dir", help="the paper's folder (it holds concept_graph.md)")
    prereqs.add_argument("--library", help="the folder of paper folders to look for coverage in "
                                           "(default: $RESEARCHER_PAL_HOME/papers, else ~/researcher-pal/papers)")
    prereqs.add_argument("--skip-known", action="store_true",
                         help="leave out topics the learner said they already know (status `known`)")
    prereqs.add_argument("--json", action="store_true", help="print {paper, missing: [{id, title, status, covered_by}]}")
    prereqs.set_defaults(run=cmd_prereqs)

    args = parser.parse_args(argv)
    args.graph = graph_path(args.graph)
    try:
        args.run(args)
    except GraphError as error:
        sys.exit("knowledge_graph: %s" % error)


if __name__ == "__main__":
    main()
