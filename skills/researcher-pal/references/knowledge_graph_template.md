# Knowledge graph template and merge rules

One file holds everything the learner has learned, across every paper:
`~/researcher-pal/knowledge_graph.md` by default, or another path the learner names.
It answers "what do I know, where did I learn it, and how do the pieces connect?"

**Don't edit this file by hand. Use `scripts/knowledge_graph.py`** (section 4). It writes the
rows, regenerates the Mermaid map and enforces the rules below, so the table and the map
can't disagree. The rules stay here as the description of what the script does, and of
what `knowledge_graph.py check` reports.

## Contents
1. File structure
2. Topic IDs and merging
3. Status rules
4. Updating the file: `knowledge_graph.py`
5. Mermaid rules for a growing graph

---

## 1. File structure

The script keeps these four sections in this order. Everything in `<…>` is filled in.

```markdown
# Knowledge graph

> Maintained by researcher-pal: one map of what you've learned, across all papers.
> **Status:** ✅ learned · 🔶 learning · ☑️ known before (you said so) · 👁 seen (analyzed, not practiced yet)
> **Last updated:** <YYYY-MM-DD>

## Map

Arrows go from prerequisite to topic. Colors show status; boxes group topics by field.

​```mermaid
flowchart LR
  classDef learned fill:#dcfce7,stroke:#16a34a,color:#14532d
  classDef learning fill:#fef3c7,stroke:#d97706,color:#78350f
  classDef known fill:#e0f2fe,stroke:#0284c7,color:#0c4a6e
  classDef seen fill:#f1f5f9,stroke:#94a3b8,color:#334155

  subgraph math["Mathematics and probability"]
    softmax["Softmax"]:::known
  end

  subgraph dl["Deep learning"]
    mha["Multi-head attention"]:::seen
    sdpa["Scaled dot-product attention"]:::learned
  end

  softmax --> sdpa
  sdpa --> mha
​```

## Topics

| Topic | Status | Field | Papers | Evidence | Updated |
|---|---|---|---|---|---|
| `softmax`: Softmax | ☑️ known | Mathematics and probability | [Attention Is All You Need](<absolute path>/concept_graph.md#softmax-softmax); [<other paper>](<absolute path>/concept_graph.md#softmax-softmax) | said known at start | <YYYY-MM-DD> |
| `mha`: Multi-head attention | 👁 seen | Deep learning | [Attention Is All You Need](<absolute path>/concept_graph.md#mha-multi-head-attention) | analyzed in Attention Is All You Need | <YYYY-MM-DD> |
| `sdpa`: Scaled dot-product attention | ✅ learned | Deep learning | [Attention Is All You Need](<absolute path>/concept_graph.md#sdpa-scaled-dot-product-attention) | exercise 01 passed | <YYYY-MM-DD> |

## Papers

| Paper | Folder | Started | Topics learned / concepts in paper |
|---|---|---|---|
| Attention Is All You Need | `<absolute path>/papers/attention-is-all-you-need/` | <YYYY-MM-DD> | <n> learned + <k> known / <m> |
```

- **Topic cell:** `` `id`: Label ``. **Status cell:** exactly `👁 seen`, `☑️ known`,
  `🔶 learning` or `✅ learned`.
- **Papers cell:** Markdown links separated by `; `, one per paper the topic appears in:
  `[Paper title](<absolute path>/concept_graph.md#anchor)`. The path is always absolute
  (percent-encoded, so a folder name with spaces still makes a valid link), and the anchor
  is the GitHub anchor of the concept's `### id: Name` heading. Older files may hold plain
  paper names or relative links here. They still parse and are kept as they are; a plain
  name that exactly matches a paper's title becomes that paper's link the next time the
  paper is seeded.
- The Topics table is sorted by field (in the order fields first appeared), then by ID.
  The Papers table stays in the order papers were started.
- Sections the learner adds after Papers, and extra lines in the header quote, are kept.

---

## 2. Topic IDs and merging

- A topic ID is a short, field-neutral `snake_case` name for **the idea**, not for the
  paper's notation: `softmax`, `power_law`, `mean_field_approximation`,
  `preferential_attachment`. Concept IDs in `concept_graph.md` use the same IDs, so the
  two files line up.
- **Before creating a topic, look for an existing one with the same meaning** under
  another name (`layer_norm` vs `layernorm`, `power_law_distribution` vs `power_law`).
  Reuse the existing ID, and add the paper to its Papers cell.
- If two papers use one word for different ideas, give them distinct IDs
  (`attention_ml` vs `attention_psychology`) and say how they differ in the label.
- Paper-specific concepts are topics too, e.g. `ba_model`. They just tend to appear in one paper.
- Every concept of an analyzed paper is a topic. It starts as `seen` when the paper is
  seeded, and moves up as the learner claims or practices it.
- Fields: use broad, stable names ("Mathematics and probability", "Deep learning",
  "Network science", "Statistical physics", "Algorithms"), and reuse existing ones. A
  paper's field comes from the `> **Field:** <name>` line in its concept graph's header
  quote; without one its new topics go under `Unsorted`. A topic that is already in the
  file keeps its field.

---

## 3. Status rules

| Status | Set when | Evidence to record |
|---|---|---|
| 👁 `seen` | its paper has been analyzed, and the learner hasn't practiced or claimed it (`seed`) | "analyzed in <paper>" |
| ☑️ `known` | the learner says they already know it (step 5) | "said known at start of <paper>" |
| 🔶 `learning` | its exercise or worked problem has started (step 7) | "exercise NN started" |
| ✅ `learned` | its tests pass, or its worked problem is accepted, or it was covered inside a passed exercise and the learner answered its check-yourself question | "exercise NN passed", "problem NN accepted" |

- Status only moves forward: `seen` < `known` < `learning` < `learned`, and steps can be
  skipped (`known` → `learned`). The script refuses a backward move: it changes nothing,
  says so, and exits 0. Never downgrade on your own. If the learner asks to reset a topic,
  pass `--reset`, which sets it back and appends "reset" to the Evidence.
- Setting a topic to the status it already has adds the new evidence to the old
  (`exercise 01 passed; exercise 02 passed`). Moving it forward replaces the evidence.
- When a topic reappears in a new paper, it keeps its status and the paper is appended. A
  topic that is `known` or `learned` gets the `known` class in the new paper's concept
  graph. A `seen` topic does not: the learner hasn't shown they know it.

---

## 4. Updating the file: `knowledge_graph.py`

The graph is `--graph PATH` if given, else `$RESEARCHER_PAL_HOME/knowledge_graph.md` if that
variable is set, else `~/researcher-pal/knowledge_graph.md`. The folder and file are created
on first use. Dates default to today; pass `--date YYYY-MM-DD` to set one.

```bash
# After a paper (or case study) is analyzed: every concept becomes a topic.
python3 scripts/knowledge_graph.py seed papers/<slug>

# When the learner claims or practices a topic.
python3 scripts/knowledge_graph.py set softmax known --evidence "said known at start of <paper>" --paper-dir papers/<slug>
python3 scripts/knowledge_graph.py set sdpa learning --evidence "exercise 01 started"
python3 scripts/knowledge_graph.py set sdpa learned --evidence "exercise 01 passed"
python3 scripts/knowledge_graph.py set sdpa learning --evidence "asked to redo it" --reset

python3 scripts/knowledge_graph.py render        # rebuild the map from the Topics table
python3 scripts/knowledge_graph.py check         # exit 1 and list every problem
python3 scripts/knowledge_graph.py list --json   # the whole graph, for other programs
```

What each command does:

- **`seed PAPER_DIR`** reads `PAPER_DIR/concept_graph.md`. Each `### id: Name` entry that
  isn't in the graph is added as `seen`. One that is keeps its status, label and field, and
  gets this paper appended to its Papers cell. Prerequisite edges come from the concept
  graph's Mermaid map, for every pair of topics that are both in the graph. The paper's
  row in the Papers table is added or refreshed (title from the `# <title>: concept graph`
  heading). Running it twice changes nothing.
- **`set TOPIC_ID STATUS --evidence TEXT`** moves one topic forward (section 3). If the
  topic isn't in the graph yet, pass `--paper-dir`: its label, field, link and edges come
  from that paper's concept graph. Without it, a missing topic is an error.
- **`render`** regenerates the map. Edges are read from the existing map first, so they
  survive, including ones no concept graph holds.
- **`check`** fails on: a malformed row, an unknown status, a duplicate ID, a map node
  without a row, a row without a node, a node whose color disagrees with its row, an edge
  with a missing end, a missing section, or Mermaid that breaks the rules in section 5. A
  Papers link to a file that no longer exists is a warning, not a failure.
- **`list --json`** prints
  `{"topics": [{"id", "label", "status", "field", "papers": [{"title", "path", "anchor"}], "evidence", "updated", "prerequisites": [ids]}], "papers": [{"title", "folder", "started", "learned", "known", "concepts"}]}`.
  `status` is the bare word, and paths are absolute.

Every write regenerates the map from the Topics table, recounts "learned / concepts" for
each paper whose concept graph can still be read, updates "Last updated", and replaces
the file in one step. A command that changes nothing leaves the file untouched. The script
never deletes topics, edges, or other papers' rows, and it refuses to rewrite a file with
rows it can't read: fix what `check` reports first.

If the learner edited the file by hand, run `check`, fix what it reports, then `render`.
To merge two topics that mean the same thing, or to rename an ID or a field, edit the
Topics rows and the map's edges by hand, then run `render` and `check`.

---

## 5. Mermaid rules for a growing graph

- Use `flowchart LR` and one `subgraph` per field. Subgraph IDs are short `snake_case` IDs,
  and labels are quoted. The script keeps the subgraph IDs already in the file and makes
  new ones from the field name.
- Node IDs are the topic IDs. Labels are always in double quotes, with no LaTeX, `"`, `<` or `>`.
- Classes: `:::learned`, `:::learning`, `:::known`, `:::seen` (a neutral grey).
- Edge direction is prerequisite → topic. Draw an edge only if both ends are in the file.
- Past 60 topics, a single map stops being readable. The script keeps the full map, and adds
  one smaller map per field under a `### <Field>` heading, with edges into the field from
  other fields drawn from a grey stub node (`classDef external fill:#f1f5f9,stroke:#94a3b8,color:#334155`).
