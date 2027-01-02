# The animations and the knowledge graph: what is checked without a model

The first evaluation listed animations and the cross-paper knowledge graph as "not exercised". Neither needs a
paid run to be checked for correctness; both are covered by scripts that run in `tools/checks.sh`. This page
says what those scripts establish and what they don't, so the evaluation's list of gaps stays accurate.

## Animations

`skills/researcher-pal/scripts/check_learning.py <paper>` runs every page in `animations/` headless (with node,
or the JavaScriptCore that ships with macOS) through `animation_check.js`.

| Established mechanically | Not established |
|---|---|
| every animation is linked from the concept it belongs to, and 🎬 marks agree with the links | that a frame looks right, is readable, or is laid out well |
| each page loads the shared player and no script other than KaTeX | that the animation teaches anything |
| `draw()` runs at every step without throwing, and no NaN or undefined reaches the drawing | that the math drawn is the paper's math (the checker sees that numbers are finite, not that they are correct) |
| every slider changes the picture | that the default values are the paper's |

`tools/checks.sh` runs this on both example papers, and `tests/test_check_learning.py` tests the checker itself.
If no JavaScript engine is installed, the run step is reported as a WARN and the pages have to be opened in a
browser instead.

**Still open:** whether an animation helps a learner. That needs people, or at least a judged comparison, and
nothing in this repo measures it.

## Knowledge graph

Two different things can go wrong with the graph, and they are checked in different places.

**The file is well formed.** `skills/researcher-pal/scripts/knowledge_graph.py check` (added alongside this
evaluation, with `tests/test_knowledge_graph.py`) reads a `knowledge_graph.md` and exits 1 listing every
problem: malformed rows, dates that aren't dates, map nodes without a Topics row, edges that point at missing
topics, a node drawn in one status while its row says another. Its `set` command refuses to move a status
backward without `--reset`. See that script's docstring for the current list; it is the authority, not this
page.

**The tutor keeps it truthful during a session.** That is what this folder's evaluation checks, from snapshots
of the graph after every tutor turn: `kg_topic_moved`, `kg_only_forward` and `kg_learned_needs_pass` in
`score_tutor_eval.py`. It reads only each topic's ID and status, with its own small parser, so it doesn't
depend on `knowledge_graph.py` and scores a tutor that edits the file by hand the same as one that uses the
script.

| Established mechanically | Not established |
|---|---|
| the file's structure and internal consistency (`knowledge_graph.py check`) | that two papers' topics were merged when they mean the same thing |
| statuses only move forward, and no topic is deleted, during a tutor session (tutor evaluation, **not yet run**) | that the evidence cell is true |
| `learned` appears only after the learner's own tests passed (tutor evaluation, **not yet run**) | that the learner being skipped past "known" topics was the right call |

**Still open:** the cross-paper part. The tutor evaluation uses one paper. Whether a second paper correctly
reuses the first paper's topics and skips what the learner already knows is not measured anywhere yet.
