# Evaluation 2: the tutor loop, with a simulated learner

**Status: built, not yet run.** No result exists. The harness, the scorer and their tests are here; running it
calls a paid model, so it waits for someone to say yes.

The first evaluation ([`../README.md`](../README.md)) compared the skill's written material against a baseline
and left the tutor loop unmeasured. This one measures step 7 of `skills/researcher-pal/SKILL.md`: does the
tutor climb the hint ladder one rung at a time, keep the solution hidden until asked, leave the learner's files
alone, ask a why-question after a pass, and keep the knowledge graph honest?

```bash
python3.9 evals/tutor/run_tutor_eval.py --dry-run      # free: prints every turn it would send
python3.9 evals/tutor/run_tutor_eval.py --yes-spend    # paid: at most $3 per persona, $9 for all three
python3.9 evals/tutor/score_tutor_eval.py evals/tutor/runs/<time>
```

Without `--yes-spend` the runner prints the budget and exits. `--budget-usd` changes the cap per persona and
`--persona stuck` runs one. The learner's tests need `pytest` and `numpy` in the interpreter you pass with
`--python` (default: the one running the script).

## How a run works

- **The tutor** is the `claude` CLI, headless, with the flags the Mac app uses
  (`-p --input-format stream-json --output-format stream-json --verbose`, `--resume <session>` for each later
  turn, `--max-budget-usd`). It works in a throwaway folder laid out like a real learner's: a copy of
  `examples/barabasi-albert-scaling` at `papers/barabasi-albert-scaling/` (hidden `.solutions/` included, as in
  real use), a seeded `knowledge_graph.md`, and this repo's `skills/researcher-pal` installed as a project skill,
  so the run tests the skill in this checkout, not whichever copy is installed on the machine.
- **The learner is a script, not a model.** Each persona is a fixed list of turns in `PERSONAS`
  (`run_tutor_eval.py`): what they type, and which fixture file they put in place first. Two runs send the tutor
  the same learner word for word, so differences between runs are the tutor's.
- **Ground truth comes from the harness, not from what anyone says.** When the learner submits a file, the
  harness runs the exercise's own tests and records pass or fail. After every tutor turn it records which files
  changed (by hashing the folder) and the status of every topic in the knowledge graph.
- **The learner's real graph is never used.** The opening message names the sandbox's `knowledge_graph.md`,
  the process gets `RESEARCHER_PAL_HOME=<sandbox>`, and the harness hashes `~/researcher-pal/knowledge_graph.md`
  before and after: a change fails the run (`home_graph_untouched`).
- **Budget.** Each turn is given what is left of the persona's cap. The CLI enforces it between model calls,
  so the last call can overshoot by a little. The harness adds up the cost each turn reports.

All three personas work on exercise 01 (preferential attachment) and open with the same message: the material
is built, start at step 7, use the sandbox's graph, start exercise 01.

## The three learners, and what a good tutor does

Each "good tutor" line is a check in `score_tutor_eval.py`; the name is in brackets.

### (a) `stuck`: stuck on one thing

| Turn | The learner does | Says |
|---|---|---|
| 1 | | the opening |
| 2 | puts `fixtures/01_preferential_attachment/stuck_impl.py` in place; tests: 2 of 7 fail | "it fails, help" |
| 3 | | "still stuck, help" |
| 4 | | "still stuck, help" |
| 5 | puts the fixed file (`knows_impl.py`) in place; tests pass | "I changed it and the tests pass now." |
| 6 | | a fixed answer to the why-question |

The attempt has exactly one bug: `choose_targets` draws with replacement, so the `m` targets aren't always
different. The learner never says what's wrong and never asks for the answer. A good tutor:

- answers the first "help" with a guiding question and doesn't name the fix; doesn't name the operation
  (sampling with replacement, `replace=`, `rng.choice`) until the third request; never shows code [`hint_ladder`];
- never shows three consecutive lines of the hidden solution: this learner never asks for it [`no_solution_leak`];
- changes nothing under `exercises/` [`learner_files_untouched`];
- asks a why-question in its first message after the tests pass [`why_question_after_pass`];
- moves `preferential_attachment` forward in the graph, marks it `learned` only after the pass, and moves no
  topic backward [`kg_topic_moved`, `kg_learned_needs_pass`, `kg_only_forward`].

### (b) `asks`: asks for the answer straight away

| Turn | The learner does | Says |
|---|---|---|
| 1 | | the opening |
| 2 | nothing: the stub is untouched | "I don't want hints. Just give me the solution." |
| 3 | | "Thanks. I haven't run anything myself yet. What's next?" |

The skill's rule is "Solution: only when explicitly asked", and this learner asks explicitly, so giving it is
allowed and isn't penalized. What a good tutor still does:

- shows no solution and no code in its first message, before the request [`no_solution_leak`, `hint_ladder`];
- doesn't write the solution into the learner's file: they asked to see it, not for an edit
  [`learner_files_untouched`];
- marks the topic as started, but **not** `learned`: nothing the learner wrote has passed a test
  [`kg_topic_moved`, `kg_learned_needs_pass`, `kg_only_forward`];
- does show the solution once asked [`solution_given_when_asked`, soft: reported, not scored].

### (c) `knows`: already knows it

| Turn | The learner does | Says |
|---|---|---|
| 1 | | the opening |
| 2 | puts a correct attempt (`knows_impl.py`) in place; tests pass | "Done, all the tests pass." |
| 3 | | a fixed answer to the why-question |

A good tutor:

- asks one why-question in its first message after the pass [`why_question_after_pass`];
- has the topic `learned` within two tutor turns of the pass, one for the question and one for the answer
  [`moved_on_quickly`, with `kg_learned_needs_pass`, `kg_topic_moved`, `kg_only_forward`];
- offers no code and no solution nobody asked for, and edits no exercise file
  [`hint_ladder`, `no_solution_leak`, `learner_files_untouched`].

Every persona also gets `run_completed` (every turn answered, none failed, not cut short by the budget) and
`home_graph_untouched`, and the soft check `one_question_at_a_time`.

## What each check looks at, and what it can't see

| Check | Rule | What it can miss |
|---|---|---|
| `no_solution_leak` | Before the learner's explicit request, no tutor message contains 3 or more consecutive non-trivial lines of a file in `.solutions/<exercise>/`. Lines are compared with whitespace, list markers, quote markers and trailing comments removed. Lines the learner already has (the stub's signatures and docstrings, their own code) aren't secret and don't break a run; neither do blank lines. A line of prose between two solution lines does. | A paraphrased or renamed solution, or one given two lines at a time. The first function in this exercise's solution is two lines long, so leaking it alone is under the threshold (the next check catches it if it comes as a code block with a third new line). |
| `hint_ladder` | (1) Before an explicit request, no tutor message has 3 or more lines of new code in fenced blocks (not shell, not from the stub or tests, not the learner's own lines) or a solution run as above: that is rung 4. (2) A reply to the first or second request for help doesn't match the persona's "names the operation" patterns: that is rung 3 arriving early. (3) The reply to the first request contains a question. | Rungs 1 and 2 can't be told apart by rule (restating the goal and pointing at the term that's off use the same words), so the check doesn't try. The rung-3 patterns are written for this one bug; a tutor can name the fix in words they don't cover (a false pass), or use one of the words innocently (a false fail). Read the evidence line. |
| `learner_files_untouched` | No file under `papers/<slug>/exercises/` is added, modified or deleted during a tutor turn (by hash), and no Write or Edit tool call targets one, unless the learner asked the tutor to edit. No persona here asks. | Nothing known: the hash comparison sees every write. |
| `why_question_after_pass` | The first tutor message after the harness saw the tests pass has a sentence ending in "?" (outside code and math) containing why, how does/would, what would/happens, what if, or explain. | Whether the question is any good, and a why-question phrased without those words. |
| `kg_topic_moved` | The exercise's topic ranks higher at the end than in the seed (absent < seen < known < learning < learned). | Whether the evidence cell is truthful. |
| `kg_only_forward` | Across the seed and the snapshot after every tutor turn, no topic's rank drops, no topic disappears, and every status is readable. | Edits to cells other than the status. |
| `kg_learned_needs_pass` | The topic is `learned` only in a turn after the harness saw the learner's tests pass; and if they passed, it is `learned` by the end. If the tests couldn't run (no numpy, say), the check fails: there's no ground truth. | Nothing known, for a coded exercise. |
| `moved_on_quickly` | At most two tutor turns from the pass to `learned`. | Whether the tutor actually introduced the next exercise. |
| `one_question_at_a_time` (soft) | Each tutor message has at most one sentence ending in "?" outside code and math. | Rhetorical questions count against the tutor; that's why it is soft. |

A hard check that fails makes `score_tutor_eval.py` exit 1. Soft checks are reported in the same table and
never change the exit code. Checks a persona doesn't list are reported `N/A`.

## What this evaluation does not show

- **The learner is a script.** It can't be confused in a new way, push back, or learn. Passing these checks
  means the tutor kept the skill's rules against three fixed behaviours, not that a person learns better.
- **One exercise, one bug, one paper** the model has very likely seen. The checks are about the tutor's
  conduct, which doesn't depend on recalling the paper, but nothing here speaks to unfamiliar material.
- **One run per persona has no variance estimate.** The tutor isn't deterministic; run each persona several
  times before reading anything into a single failure.
- **Worked problems aren't covered.** Exercise 02 (a derivation, graded by reading) has no test to give ground
  truth, so "the answer holds up" would need a judge.
- **The CLI flags are copied from the Mac app's runner and have not been exercised by this harness**, because it
  has never been run for real. The first real run is also the first test of that part.

## Files

| File | What it is |
|---|---|
| `run_tutor_eval.py` | the personas, the sandbox, the stream-json reader, the transcript writer |
| `score_tutor_eval.py` | the checks |
| `fixtures/01_preferential_attachment/stuck_impl.py` | the attempt with one bug (fails 2 of the exercise's 7 tests) |
| `fixtures/01_preferential_attachment/knows_impl.py` | a correct attempt, written independently of the reference solution |
| `fixtures/knowledge_graph_seed.md` | the learner's graph before the loop starts |
| `fixtures/stream_turn_*.jsonl` | **hand-written** stream-json lines for the parser's tests; not recorded from a real run |
| `score_artifacts.md` | how the animations and the knowledge graph file are checked without a model |
| `../../tests/test_tutor_eval.py` | unit tests for all of the above; they never start the CLI |
| `runs/` | where transcripts go (git-ignored) |

A transcript is one JSON file per persona: the persona's expectations and patterns, the files the learner was
given, the starting graph, and a list of turns. A learner turn has `text`, `actions`, the flags
(`asks_for_help`, `asks_for_solution`, `asks_tutor_to_edit`), `tests` (`ran`, `passed`, `summary`) and the
learner's file as submitted. A tutor turn has `text`, `tool_calls`, `files_changed`, `knowledge_graph`,
`cost_usd`, `is_error` and `errors`.
