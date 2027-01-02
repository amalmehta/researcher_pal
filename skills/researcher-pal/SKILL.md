---
name: researcher-pal
description: Teach someone any research paper from scratch, in any field (machine learning, physics, biology, economics, computer science, mathematics), and guide them to implement or work through it. Reads the paper (a PDF, or downloads an open-access copy from an arXiv ID, DOI, link or title), builds a Markdown + Mermaid concept graph explaining every equation, symbol and unstated nuance, makes interactive 3Blue1Brown-style HTML animations of the key ideas, then tutors the learner through exercises. Exercises are coded with tests (PyTorch, NumPy/SciPy or plain Python, chosen by field) or worked problems for proofs and theory, with escalating hints and hidden solutions. Keeps one knowledge graph of every topic the learner has learned across papers and skips what they already know. Use this whenever someone wants to learn, understand, study, reproduce or implement a specific paper, e.g. "help me learn arXiv 1706.03762", "walk me through the Barabási–Albert paper", "I want to really understand this PDF", "teach me the math in this paper", or a pasted paper link with "understand", "learn" or "implement", even if they never mention graphs, animations or exercises. Also use it when they ask what they've learned so far or want to see their knowledge graph. Not for one-paragraph summaries, literature reviews across many papers, or writing your own paper (use paper-writer).
---

# researcher-pal

The goal is a learner who can rebuild the paper's core result themselves and explain
why each piece is there. The concept graph makes the structure visible, the animations
build intuition, the exercises turn understanding into skill, the quiz shows the learner
what changed between before and after, and the knowledge graph makes learning add up
across papers. Keep that goal in mind when a situation isn't covered below.

## Output layout

Everything for one paper lives under `papers/<slug>/` in the current directory. `<slug>` is
the title in lowercase with hyphens, e.g. `attention-is-all-you-need`. Keep it to 60
characters at most, and shorten a long title by dropping whole words from the end, never by
cutting one in half: `…-language-models-with-longte` is a folder nobody can read aloud or
search for.

```
papers/<slug>/
├── paper.pdf
├── source.json                    # where the PDF came from, if it was downloaded (step 1)
├── paper.txt                      # extracted text, for prose and search only (step 2)
├── pages/page-NNN.png             # rendered pages, when the Read tool can't open the PDF (step 2)
├── concept_graph.md
├── verification.md                # every equation, re-checked against the page (step 3)
├── animations/<concept-id>.html   # one per animated concept
├── animations/_player.js, _player.css   # the shared player, copied once per paper
├── exercises/
│   ├── pytest.ini  conftest.py  _load.py                   # shared harness, if any exercise is coded
│   ├── NN_<concept-id>/  README.md  impl.py  test_impl.py  # coded exercise
│   ├── NN_<concept-id>/  README.md  answer.md              # worked problem
│   └── NN_<name>/        the same files                    # the stretch exercise: last folder, optional (step 6)
├── quiz/questions.json            # the before-and-after quiz (after step 6)
├── quiz/results.json              # the learner's attempts; written by the Mac app, never by this skill
├── review/questions.json          # one recall question per topic, for spaced review (after step 6)
├── progress.json                  # which exercises are started, failed or passed (step 7; the Mac app writes it too)
├── ideas/open_questions.md        # three open questions the paper raises (after step 8)
├── .solutions/NN_<concept-id>/  impl.py | solution.md      # mirrors exercises/
└── .solutions/quiz.json           # the quiz answers

~/researcher-pal/knowledge_graph.md                         # one file for all papers
```

## Ground rules (hold for every step)

- **The paper is the authority.** Every concept entry cites its section, equation, figure
  or table. Anything you add that the paper doesn't say (common practice, your inference,
  later corrections by others) is labeled **not in paper**. If you're unsure what the paper
  means, say so rather than smoothing it over. Learners trust these notes, and a
  confident wrong detail costs them hours.
- **Search the paper before you call something yours.** Before labeling a statement **not in
  paper**, or describing it as your own inference or derivation, search `paper.txt` (and the
  LaTeX source, if you have it) for its key terms and read what comes up. An evaluation of this
  skill found a run that presented an attribution as its own inference when the paper states
  it outright. That is wrong in the other direction: the learner is told to doubt something the
  authors actually say, and the citation they could have checked is missing.
- **When your own check fails, say so.** If you try to derive a step, check it symbolically or
  confirm it with a few lines of code, and it fails or you can't finish it, write that in the
  entry: what you tried, where it stopped, and how the learner can test the step numerically
  themselves (which quantity to compute, at which values, and what they should see if the
  paper is right). Never write the step up as if it had gone through. A learner can work with
  "I could not reproduce this"; they can't work with a derivation that quietly skips the part
  that didn't go through.
- **Easy to read, with nothing lost.** The point of all this is to save a researcher time. Lead every
  explanation (a concept entry, a tutoring message, a hint) with the idea in one or two plain sentences, then give
  the full detail underneath, clearly labeled: the exact equation, every symbol, the assumption it rests on, the
  caveat, and where it is in the paper. Simplify the wording, never the content: no condition, caveat or number
  is dropped to make something shorter; it moves below the summary instead. Define each symbol where it first
  appears, and use headings, lists and tables where they make the structure easier to see.
- **Pick the exercise stack by field** and tell the learner which one:

  | The paper is about | Coded exercises use |
  |---|---|
  | machine learning, deep learning | Python + PyTorch |
  | numerical or scientific models (physics, biology, chemistry, economics, statistics, networks) | Python + NumPy, plus SciPy for solvers, special functions or statistics |
  | algorithms, data structures, CS theory, cryptography | Python standard library |

  All coded exercises use pytest. Find a Python 3.9+ that can import what you need (try
  `python3`, then versioned interpreters) and use it for every command. If none has the
  libraries, stop and ask. Don't install anything on your own, and ask before using any
  other library. Write code that runs on Python 3.9 (no `match`, no `X | Y` type hints).
- **If pytest crashes on startup** because of an unrelated, globally installed plugin, block
  that plugin in `exercises/pytest.ini` with `-p no:<name>` rather than touching the
  learner's environment. To find the name, list the plugins with
  `python -c "import importlib.metadata as m; print(m.entry_points().get('pytest11', []))"`.
- **External calls.** Downloads are limited to the paper and, for arXiv papers, its LaTeX source,
  fetched by `scripts/fetch_paper.py` from arXiv and from the open-access copies that OpenAlex,
  Semantic Scholar, Europe PMC, Unpaywall (only with the learner's email) and the paper's own page
  point to. Never get around a paywall or a site's bot protection, and never use shadow libraries.
  Animations load KaTeX, and the Mermaid check loads mermaid.js, from cdn.jsdelivr.net in the
  browser. No API keys.
- **Format.** All written output is Markdown, except the animation HTML files.
- **Solutions stay hidden.** Never put solution code or answers in the learner's files, and
  never show `.solutions/` unless the learner explicitly asks. That includes the quiz answers.

## Step 1: Get the paper

- Anything that identifies the paper: an arXiv ID or link, a DOI, an OpenReview, PubMed
  Central, ACL Anthology or Semantic Scholar link, a publisher's page, a PDF link, or the title:
  `python3 <skill dir>/scripts/fetch_paper.py "<what the learner gave>" --out papers/_incoming/paper.pdf`
  (or straight into `papers/<slug>/` if the folder already exists). It downloads an open-access copy
  and writes `source.json` beside it (title, DOI, arXiv ID, where the PDF came from). Then:
  - exit 0: rename `papers/_incoming` to `papers/<slug>`, the slug made from the title in
    `source.json`. For an arXiv paper, note in `concept_graph.md` which version you used (the
    ID's `vN`, or "latest as of <date>"), because equation numbers can shift between versions;
    its LaTeX source link is in `source.json` for step 2;
  - exit 4 (a title matched several papers): show the candidates and ask which one;
  - exit 3 (no open-access copy): tell the learner, list what was tried, and ask them to download
    the PDF through their own access and give you the file. Don't look for other copies yourself.
- Local PDF: copy it to `papers/<slug>/paper.pdf`.

## Step 2: Read the whole paper

Read every page, appendix included. The details needed to implement or reproduce a
result often hide in appendices, footnotes and figure captions.

1. Try the Read tool on the PDF (`pages`, up to 20 per call). If it can't render pages
   (it needs poppler, which most Macs don't have), run
   `python3 <skill dir>/scripts/pdf_pages.py papers/<slug>/paper.pdf`. It renders every page to
   `papers/<slug>/pages/page-NNN.png` and writes the text to `paper.txt` with page markers, using
   macOS's built-in PDFKit (nothing to install) or poppler. Read the page images with the Read tool.
2. **Math comes from the page, never from extracted text.** `paper.txt` is for prose and for
   searching. Text extraction flattens superscripts and subscripts and silently drops symbols:
   on the Barabási–Albert paper, P(k) ∼ k^−γ comes out as `P (k)∼ k γ` (minus sign gone) and
   k_i(t) = m(t/t_i)^0.5 as `ki(t) = m(t/ti)0.5`. Take every equation, sign, exponent, index,
   subscript and number inside math from one of:
   - the LaTeX source, for arXiv papers (`curl -sSL https://arxiv.org/e-print/<id>` into a
     scratch dir; it's usually a tar.gz, sometimes a single gzipped `.tex`). Commented-out
     passages in the source can explain odd cross-references, but they are **not in paper**.
     Keep the download: step 3a compares the concept graph's equations against it;
   - the page images. If a symbol is too small to read for certain, zoom in:
     `pdf_pages.py papers/<slug>/paper.pdf --pages N --dpi 300 --bands 3 --no-text --out papers/<slug>/pages/zoom`
     renders that page as three overlapping strips at full resolution.

   If a symbol still can't be read for certain, say so in the concept entry rather than
   guessing, and tell the learner which equations you could only partly read.
3. Build an inventory: every section and subsection, every numbered equation (plus
   important unnumbered ones, labeled like "§3.3 unnumbered"), theorem, algorithm, figure
   and table. This becomes the coverage table in step 3, which is how you prove nothing
   was silently skipped.

## Step 3: Write the concept graph

First read the knowledge graph (see [Knowledge graph](#knowledge-graph)) if it exists. When
a concept is a topic already there, **use its topic ID as the concept ID**, and pick the
paper's `> **Field:**` from the fields already in the graph when one fits, so the map doesn't
grow "Deep learning" and "Machine learning" side by side. What you write for a topic depends
on its status there, because the learner shouldn't relearn the same idea for every paper:

- **`known` or `learned`:** give it the `known` class and keep the entry short: the idea in two
  lines, then what *this* paper does differently with it (a different convention, an extra
  assumption, a new use). Link to the earlier paper's entry and exercise; the knowledge graph's
  Papers cell for the topic has the path. Don't write a new exercise for it unless this paper
  changes the idea enough that the old exercise no longer covers it. The entry still needs its
  **Kind** and a **Source** line citing this paper.
- **`seen`** (it appeared in a paper that was analyzed, but the learner never practiced it), or
  not in the graph at all: write the full entry, with its ordinary class, not `known`. Seeing a
  topic in a map is not knowing it.

Then read `references/concept_graph_template.md` and follow its structure and Mermaid rules.

- **Granularity.** A concept is something you could explain in about two minutes and
  check on its own. "The model" is too coarse and hides the structure. "Taking a
  derivative" is too fine and just adds noise. A typical paper has 12–25 concepts; short
  letters have fewer.
- **Three kinds of node:** *prerequisite* (from outside the paper), *core* (established
  ideas the paper relies on), *novel* (the paper's contribution). This tells the learner
  where the new ideas are.
- **Nuance is the point.** Anyone can restate an abstract. Look for:
  - one-sentence choices that drive the result (a scaling factor, a modeling assumption
    such as mean-field or independence, a boundary condition, a constant picked without
    comment);
  - details that only appear in an appendix, a footnote, a table or a figure;
  - what the paper leaves unspecified that you must decide to reproduce it, labeled
    **not in paper**;
  - places where the text, figures and tables disagree, and "it is easy to see" steps
    that aren't easy;
  - units, shapes, and the regime where an approximation holds.
- **Notation.** Fill the template's `## Notation` section: every symbol the paper uses with more
  than one meaning (a $k$ that is a key in one section and a kernel width in another), or
  against standard usage, with where each meaning applies. Look for these on purpose; they are
  invisible until they cost someone an afternoon. If there are none, write "none found": the
  section is there so the learner knows you looked.
- **Check it before showing it:** run
  `python3 <skill dir>/scripts/check_learning.py papers/<slug> --no-run` and fix every FAIL. It
  checks the map against the template's Mermaid rules, that every node has an entry and every
  entry a node, that every entry cites the paper, and that every link and anchor resolves. It
  needs no browser. If a browser tool is available, also render the diagram, since a renderer is
  the final word: a scratch page that loads
  `https://cdn.jsdelivr.net/npm/mermaid@11/dist/mermaid.min.js`, puts the diagram in a
  `<pre class="mermaid">` and runs `mermaid.run()`, served from `python3 -m http.server` and
  opened at its `http://localhost` URL (many browser tools can't run scripts on `file://` pages).
  Look for console errors or Mermaid's error graphic.

### Step 3a: Verify every equation against the page

Do this after the concept graph is written and before you show it to anyone. It exists because
a confident wrong equation costs the learner hours: a dropped minus sign reads exactly as
fluently as the right formula, and the checks above only prove the graph is well formed, not
that its math is the paper's.

1. Run `python3 <skill dir>/scripts/verify_equations.py papers/<slug>`, adding
   `--source <folder or .tar.gz>` if you fetched the arXiv LaTeX source in step 2. It writes
   `papers/<slug>/verification.md`: one row per equation in the concept graph (every `$$…$$`
   block, and every inline equation in a "**The math.**" paragraph), with its concept and
   citation. With `--source` it also fills **Source match**: `exact`, `near (0.NN): <the tokens
   that differ>`, or `not found`. It compares tokens and ignores only spacing, `\left`/`\right`
   and font wrappers, so a sign, exponent or index that differs shows up as `near`. Start with
   the `near` and `not found` rows.
2. Go down the table and re-read each equation from the page image (or the LaTeX source), with
   fresh eyes and symbol by symbol: signs, exponents, subscripts, indices, limits of sums, which
   terms sit inside a bracket. Don't read your own entry first and then glance at the page to
   confirm it; read the page, then compare. Write the verdict in the **Page check** column:
   - `ok p.N` when it matches the page;
   - `fixed p.N: <what changed>` when it didn't. Fix the entry first, run the script again (it
     keeps the verdicts of unchanged rows and adds a fresh row for the corrected equation), and
     put the verdict on the new row;
   - `unreadable p.N` when a symbol can't be read for certain even zoomed in (step 2).
3. A formula that is yours and not the paper's (a textbook definition for a prerequisite, a
   shorthand that combines two sentences) is labeled **not in paper** on a line of its own right
   under the equation, e.g. `(The textbook definition; the formula is **not in paper**.)`. The
   script lists those rows as `n/a (not in paper)` and they need no verdict. Search the paper
   before using the label (ground rules).
4. Run `verify_equations.py papers/<slug> --check`. It fails while any row lacks a verdict or
   the table no longer matches the concept graph. Tell the learner which equations are
   `unreadable`, so they know which ones to treat with care. `check_learning.py` runs the same
   check; pass it `--require-verification` so a skipped pass is a FAIL and not a warning (the
   warning is there for papers analyzed before this pass existed).

### Step 3b: Seed the knowledge graph

Once the concept graph is checked, run
`python3 <skill dir>/scripts/knowledge_graph.py seed papers/<slug>`. It records every concept
of this paper in the knowledge graph as `👁 seen` (analyzed, not yet practiced), merges with
the topics already there, and adds the paper. It is safe to run again. This is what lets the
next paper know these ideas have come up before, even if the learner never does an exercise.

## Step 4: Build the animations

Pick the **3–6 concepts where seeing things move teaches something static text
can't** (1–2 for a short paper):
- a quantity changing with a parameter (an exponent, a temperature, a rate, a dimension);
- a process unfolding step by step (a network growing, an algorithm running, a
  population evolving, weights forming);
- geometry or the picture behind a proof (projections, rotations, bounds closing in).

Skip concepts that are just definitions.

Copy `assets/animation_player.js` to `papers/<slug>/animations/_player.js` and
`assets/animation_player.css` to `_player.css` once per paper: they hold the page skeleton, timeline,
controls and drawing helpers that every animation shares, so a fix there fixes all of them.
For each animation, copy `assets/animation_template.html` to
`papers/<slug>/animations/<concept-id>.html` and edit only its `THIS ANIMATION` block (CONFIG,
PARAMS, STEPS and `draw()`). The player (timeline, controls, keyboard, KaTeX) is shared. The
template's softmax demo shows the whole API.

What makes it 3Blue1Brown-like instead of a slideshow:
- **One idea per animation.** Start concrete and small (4 tokens, 10 nodes, 2-D vectors),
  then show the general case.
- **Each step changes one thing**, and its caption says what to notice. Typically 4–8
  steps of 2–5 seconds each.
- **Compute the real math in JS** (with a seeded random generator for anything random).
  Moving a slider must show what actually happens, not a hand-drawn curve. Sliders are
  real quantities from the paper, with the paper's value as the default and noted in
  the help text.
- **Color means something.** A symbol keeps the same color in the drawing, the captions
  and the equation (`\color{#58c4dd}` in TeX).
- **Ask before you show.** Give one or two steps per animation a `predict` block: a question,
  two to four options, the index of the right one, and a one- or two-sentence explanation. The
  player pauses just before that step and asks; the step then plays as the answer. Someone who
  has committed to a guess watches the next five seconds differently from someone who is just
  watching. Ask about what is going to happen ("divide every score by $\sqrt{d_k}$: what happens
  to the weights?"), put the question on the step that answers it, and make the wrong options
  the things people actually expect. Never ask trivia (a year, a name, a value from a table).
  The viewer can switch the questions off, and an answered one isn't asked again.

Link each animation from its concept entry and add 🎬 to its node label.
Then **verify each one** with `check_learning.py papers/<slug> --no-tests`. It runs every
animation headless (with node, or the JavaScriptCore built into macOS) and fails if `draw()`
throws at any step, if NaN or undefined reaches the drawing, if a slider doesn't change the
picture, or if a `predict` block is malformed. The player catches `draw()` errors and paints them on the canvas, so a browser console
stays clean even when the viewer sees an error. The checker can't judge whether a frame looks
right, so if a browser tool is available, also open each page over `http://localhost` and take a
screenshot of a few steps. Fix problems before moving on.

## Step 5: Pause for the learner

Point to the concept graph and the animations, and give a 3–5 line overview of the paper's
structure and what is novel. Then ask these one at a time, waiting for each answer:
1. The knowledge graph says you already know <topics>. Anything else you know? Those
   topics stay in the graph with the `known` class but get no exercise.
2. Where do you want to start, and how deep? The whole paper, or just the novel parts?

Wait for the answers. The exercises should fit what this learner actually needs.
Record each topic they say they know:
`python3 <skill dir>/scripts/knowledge_graph.py set <topic_id> known --evidence "said known at start of <paper>" --paper-dir papers/<slug>`.

## Step 6: Write the exercises

Read `references/exercise_template.md` for the harness and the file templates.

- One exercise per concept worth practicing, in dependency order, numbered `01`, `02`, …
  Skip concepts the learner knows (status `known` or `learned` in the knowledge graph), unless
  this paper changes the idea. Fold pure definitions into a neighbor.
- **One stretch exercise per paper.** Make one exercise clearly harder than the rest: an edge
  case the paper waves through, a derivation it calls easy, a claim the paper only suspects, a
  result checked at a size where the approximation starts to fail. The evaluation's baselines
  wrote a harder single exercise than this skill did; a learner who finds the rest comfortable
  should have somewhere to go. It is an ordinary exercise folder (coded or worked problem, with
  its reference solution in `.solutions/`), set apart by exactly these things:
  - **The mark.** Its README's title, the first `# ` line, ends with `(stretch, optional)`:
    `# NN · <name> (stretch, optional)`. That suffix is the only thing that makes an exercise
    the stretch one; the folder name is free.
  - **The reason.** Right under the goal, a line starting `**Why this one is harder:**` says
    what makes it hard and that skipping it costs nothing.
  - **The place.** It takes the last number, after the final exercise (final `12_final_…`,
    stretch `13_…`). The ordinary exercises then read straight through to the final one, and
    adding a stretch exercise to an older paper renumbers nothing the learner has touched.
  - **Nothing builds on it.** No other exercise loads it through `_load`, the final exercise
    least of all. It may load earlier exercises.
  - **It doesn't count.** The stub must still fail its tests and the reference solution pass in
    under a minute, like any exercise, but passing it is never needed to finish the paper.
    `check_learning.py` counts it apart from the ordinary exercises. In the tutor loop, offer
    it once, after the final exercise, and take "no" for an answer.
- **Choose the form per concept:**
  - **Coded exercise** when the concept can be computed, simulated or checked
    numerically. `impl.py` has signatures, docstrings with shapes or units and the
    equation reference, and `raise NotImplementedError`. A later exercise reuses earlier
    work through `_load.load("NN_<concept-id>")`, so the learner builds on their own code.
  - **Worked problem** when the substance is a derivation, a proof or an argument. The
    README states the starting point, the target and what a complete answer must show;
    the learner writes `answer.md`. Even in a theory paper, a claim you can check
    numerically (a derived exponent, a bound) makes a good small coded exercise.
- The README points at equations and animations; it never gives away the answer.
- **Tests check what the paper implies, not quirks of your solution:**
  - output shapes or units;
  - tiny cases worked out by hand;
  - properties or invariants (probabilities sum to 1, a conserved quantity, a symmetry,
    a limit);
  - agreement with a trusted routine in the allowed stack when one exists.

  Seed all randomness. Write assertion messages that teach. Each exercise's tests run on
  CPU in under a minute.
- **Verify before the learner sees anything:** run `check_learning.py papers/<slug>` and fix
  every FAIL. It runs each coded exercise on its own: the untouched stub must fail its tests
  (a pytest crash or collection error doesn't count as failing) and the reference solution
  must pass within the time limit. It also checks that no solution code leaked into the
  learner's files. A test that passes on the stub or fails on the solution is itself wrong.
  For worked problems, also check by reading that `solution.md` reaches the paper's own result
  (cite it) and covers every point the README asks for.

## After step 6: the quiz

Write one short multiple-choice quiz per paper. The Mac app shows it twice: before the learner
starts, and again after the last exercise, so they can see what changed. It grades locally and
keeps the attempts in `quiz/results.json`; this skill never writes that file.

`papers/<slug>/quiz/questions.json`, which the learner's side reads:

```json
{"paper": "<title>",
 "questions": [
   {"id": "q01", "concept": "<concept id>", "question": "<Markdown, math in $…$>",
    "options": ["…", "…", "…", "…"], "source": "§3.2.1, Eq. (1)"}
 ]}
```

`papers/<slug>/.solutions/quiz.json`, hidden with the other solutions:

```json
{"answers": {"q01": {"correct": 0, "why": "<one or two sentences, citing the paper>"}}}
```

`correct` is the 0-based index into that question's `options`.

- **8 to 12 questions, each tied to one concept ID** from the concept graph, with a `source`
  that cites the paper. Spread them over the concepts that matter most, the novel ones first.
- **Understanding, not recall.** Ask what happens if a piece is removed or changed, which
  assumption a step needs, what a formula predicts in a case the paper doesn't work out. "What
  value of $d_{model}$ does the base model use?" is recall and tells nobody anything.
- **Not answerable from the abstract alone.** If someone who read only the abstract could get
  it right, it won't move between the first attempt and the second.
- **Exactly four options, one correct.** The three wrong ones are the real misconceptions: the
  classic bug, the dropped caveat, the plausible-sounding reading of the equation that is off by
  a sign or an axis. No joke options and no "all of the above". A wrong answer should tell the
  learner which idea to revisit.
- **Spread the correct index across positions.** If the right answer is always the second
  option, position becomes the tell. The checker fails a quiz where one position holds more
  than half the answers. Keep the options about the same length for the same reason.
- **The answers never appear in the learner's files**: not in `questions.json`, not in a README,
  not in the concept graph's wording of the same question.

`check_learning.py` validates all of this that a machine can (shape, count, unique ids, concept
IDs, an answer for every question, the spread of correct positions, no answer text in
`questions.json`). Whether a question tests understanding is yours to judge: read each one and
ask whether a learner could get it right for the wrong reason.

## After step 6: review questions

Write these with the quiz. Spaced review brings a topic back days or weeks after the learner
met it. If all it can do is show the concept entry again, the learner rereads and nods; a
question makes them recall first, and recalling is what keeps the idea.

`papers/<slug>/review/questions.json`:

```json
{"questions": [
  {"topic": "<topic id>", "question": "<Markdown, math in $…$>", "answer": "<one or two sentences>"}
]}
```

- **`topic` is the topic's ID in the knowledge graph, which is the concept ID**: the `id` of the
  entry's `### id: Name` heading under `## Concepts` in this paper's `concept_graph.md`.
  `knowledge_graph.py seed` turns each of those IDs into a topic unchanged, so copy them exactly.
- **One question per concept, prerequisites included.** Skip only the concepts drawn with the
  `known` class: the paper that taught them carries their question.
- **Recall, in a sentence or two.** This is the opposite of the quiz: ask for the thing itself
  ("Write scaled dot-product attention, and say which axis the softmax runs over"), with no
  options. If a fair answer needs a paragraph, the question is too wide; ask about one part.
- **The answer comes from the concept entry**, and through it from the paper: the same equation,
  the same numbers, nothing the entry doesn't say. It isn't hidden. The learner sees it straight
  after trying, so it lives beside the question and not in `.solutions/`.
- Don't reuse a quiz question. The quiz measures what changed; it stops working if its questions
  come up in review.

`check_learning.py` fails a file that is malformed, has an empty string, names a topic that isn't
a concept of this paper, or asks twice about one topic, and warns about each concept left without
a question. A paper with no such file only gets a warning, so papers analyzed before this existed
still pass (see [Bringing an older paper up to date](#bringing-an-older-paper-up-to-date)).

## Step 7: Tutor loop (one exercise at a time)

1. Introduce the exercise: its goal, the equation(s), which animation to rewatch, and how
   to check it (the exact test command, or "write your answer in `answer.md`").
2. The learner does the work. Don't edit their files unless they ask. When they report
   failures or ask for help, read their code or answer and the test output first.
3. Climb the hint ladder **one rung at a time**, only going up while they're still stuck:
   1. *Idea*: restate what must be shown or computed and ask a guiding question.
   2. *Equation*: point to the exact term, assumption, shape or unit that's off.
   3. *Specific*: name the operation, line or proof step ("you normalized over the wrong
      axis", "this step needs t ≫ 1").
   4. *Solution*: only when explicitly asked; then walk through it step by step.
4. When the tests pass or the answer holds up, also review it against the paper:
   numerical stability, silent assumptions, and differences from the paper. Ask one "why"
   question that checks understanding. Then record it and move to the next exercise.

**Keep the records as you go.** Two files, both small:

- The knowledge graph. When an exercise starts:
  `python3 <skill dir>/scripts/knowledge_graph.py set <topic_id> learning --evidence "exercise NN started" --paper-dir papers/<slug>`.
  When its tests pass or the answer is accepted: the same with `learned` and the evidence
  (`"exercise NN passed"`, or `"exercise NN: answer accepted"` for a worked problem).
- `papers/<slug>/progress.json`, which the Mac app also writes when the learner runs tests
  there, so the two stay in step:

  ```json
  {"exercises": {"<NN_name>": {"status": "started", "updated": "<ISO 8601 UTC>", "runs": 0, "hints": 0}}}
  ```

  `status` is `started`, `failed` (the last test run failed) or `passed`; `runs` counts test
  runs and `hints` counts rungs of the hint ladder you gave. Read the file first if it exists
  and change only that exercise's entry: merge, and never drop another exercise or a key you
  don't recognize, because the app may have written it.

  The stretch exercise gets an entry like any other if the learner tries it, but it never counts
  toward finishing: the paper is done when every ordinary exercise is `passed`. When you tell
  the learner how far along they are, count the ordinary exercises and mention the stretch one
  apart ("12 of 12 done; the optional stretch exercise is still open"), as `check_learning.py` does.

Be encouraging and precise, and keep it short. The learner should do most of the thinking.

## Step 8: Final exercise

Build `exercises/NN_final_<name>/`, combining the earlier parts into the paper's central result.
It is the last ordinary exercise; only the optional stretch exercise is numbered after it.
- **Coded papers:** assemble the parts via `_load` and reproduce **one qualitative result**
  at laptop scale (a scaling law's exponent, the shape of a key figure, an alignment the
  model discovers). Be clear about what isn't reproduced. Tests check the claim with
  a threshold and a fixed seed. Time the reference solution: it must finish on CPU in
  under 5 minutes.
- **Theory papers:** a capstone worked problem that rebuilds the main theorem or argument
  from the concepts, with the paper's result as the target.

**Tie it to a claim in the paper.** The final exercise's README has a `## Compared with the
paper` section, so "reproduces the paper" means something a learner can check:

- the claim being reproduced, with its citation (a table, figure or equation);
- the paper's value;
- the value the reference solution gets at toy scale (run it and write down the number);
- the tolerance the test uses;
- what differs from the paper's setup (size, data, estimator, seed count) and why the
  comparison still holds.

The test asserts against that value with that tolerance. If the paper's claim is qualitative
(a figure's shape, an alignment the model finds), say so, and state the measurable stand-in the
test uses and why it stands for the claim. Don't dress a toy result up as the paper's number.

## After step 8: three open questions

Write `papers/<slug>/ideas/open_questions.md`: a short file, written from the paper alone.

```markdown
# Open questions: <paper title>

> From the paper alone, with no literature check: some of these may already be answered by
> later work. The paper-ideas report checks that, on request.

## 1. <The question, as a question>

**Raised by:** <what in the paper raises it, with the citation: an assumption it leans on, a
claim with no evidence shown, two numbers that disagree, a case it leaves out>

**What would settle it:** <the experiment, derivation or measurement, concretely enough that
someone could start on it>
```

Exactly three, each a real gap you noticed while reading, not a generic "does it scale?". This
is the cheap preview of the paper-ideas report below: it costs a few minutes and no searches,
and gives the learner something to think about while the paper is fresh.

## After the final exercise: improvement ideas

When the learner has worked through the final exercise, or asks for ideas at any point, use the **paper-ideas** skill in
learned-paper mode. It is the full version of the three open questions, and it is not part of analyzing a paper: it
searches the literature, so it waits until the learner is there to want it. It produces `papers/<slug>/ideas/ideas.md`:
the paper's weaknesses, open questions and follow-up directions, each tied to evidence and checked against later
literature. Show the top ideas and ask the learner which to explore. Approved ideas become "Open questions and
extensions" notes in `concept_graph.md`, and approved experiments build on the learner's own implementation. The
learner can also ask for ideas at any time.

## Bringing an older paper up to date

A paper analyzed with an earlier version of this skill can lack parts that are now standard.
When the learner opens such a paper again, or asks to update it, add what is missing and leave
everything else exactly as it is. This is a top-up, not a second analysis.

1. Ask the checker what is missing:
   `python3 <skill dir>/scripts/check_learning.py papers/<slug> --missing --json`
   prints `{"missing": [...]}` with any of the keys below (without `--json`, the same as a
   readable list). It runs no checks and exits 0.

   | Key | What is missing | Produce it as described in |
   |---|---|---|
   | `fields` | the `> **Field:**` line in the concept graph's header | step 3: add the one line, choosing from the fields already in the knowledge graph when one fits, then run `knowledge_graph.py seed papers/<slug>` again |
   | `verification` | `verification.md` | step 3a |
   | `quiz` | `quiz/questions.json` or `.solutions/quiz.json` | "After step 6: the quiz" |
   | `review_questions` | `review/questions.json` | "After step 6: review questions" |
   | `stretch` | a stretch exercise (only reported when the paper has exercises) | step 6 and section 7 of `references/exercise_template.md` |
   | `open_questions` | `ideas/open_questions.md`, when there is no `ideas/ideas.md` either | "After step 8: three open questions" |

2. Produce only those parts, working from the existing `concept_graph.md` and the paper itself
   (`paper.pdf`, its page images, `paper.txt`). Read the entries you need; don't re-read the whole
   paper to rebuild what is already written. The ground rules hold as always: every new
   statement is supported by the paper and cites it.
3. **Leave the rest alone.**
   - Don't redo the analysis, and don't rewrite, reorder or "improve" existing concept entries,
     animations, exercises or quiz questions. The only edits to `concept_graph.md` are the
     `Field:` line and the new stretch exercise's mention on one concept's **Exercise:** line.
     If verifying an equation (step 3a) shows an entry is wrong, fix that equation, record it
     as `fixed p.N: …`, and tell the learner what changed.
   - Never touch the learner's work: their `impl.py` and `answer.md` files, `progress.json`,
     `quiz/results.json`. The new stretch exercise takes the next free number after the last
     existing folder, so no folder is renamed and every `progress.json` key still matches.
   - Don't lower any topic's status in the knowledge graph. Seeding again is safe; it only adds.
4. Done when `check_learning.py papers/<slug> --missing --json` prints `{"missing": []}` and
   `check_learning.py papers/<slug>` reports no FAIL. Tell the learner in two or three lines
   what was added.

## Knowledge graph

One Markdown + Mermaid file for everything the learner has met and learned, across all papers:
`~/researcher-pal/knowledge_graph.md`, unless the learner names another path. Read
`references/knowledge_graph_template.md` for the format and merge rules.

Never edit the file by hand. `scripts/knowledge_graph.py` makes every change, so that merging,
the status rules and the map stay consistent however many papers have touched it. It finds the
file at `--graph PATH` if given, else `$RESEARCHER_PAL_HOME/knowledge_graph.md`, else
`~/researcher-pal/knowledge_graph.md`, and creates it on first use.

| When | Command |
|---|---|
| before step 3 | `knowledge_graph.py list --json`: the topics, their status and the papers they came from |
| end of step 3, once the concept graph passes its check | `knowledge_graph.py seed papers/<slug>`: every concept of the paper becomes a topic with status `seen`, merged with existing topics; the paper is added. Safe to repeat. |
| step 5 | `knowledge_graph.py set <topic_id> known --evidence "said known at start of <paper>" --paper-dir papers/<slug>` |
| step 7, exercise starts | `… set <topic_id> learning --evidence "exercise NN started" --paper-dir papers/<slug>` |
| step 7, exercise passes | `… set <topic_id> learned --evidence "exercise NN passed" --paper-dir papers/<slug>` |
| after any update | `knowledge_graph.py check` validates the file |
| if someone did edit it by hand | `knowledge_graph.py render` regenerates the map from the table |

(Each is run as `python3 <skill dir>/scripts/knowledge_graph.py …`.)

- Topics are keyed by ID and merged across papers. Before introducing a new concept ID in step 3,
  look for an existing topic with the same meaning under a different name, and reuse its ID.
- Status only moves forward: `seen` (the topic appeared in a paper that was analyzed), `known`
  (the learner says so, step 5), `learning` (exercise started, step 7), `learned` (tests passed
  or answer accepted, step 7). `seen` is deliberately the lowest: having a topic in a map is
  not evidence of knowing it, so a `seen` topic still gets a full entry and an exercise in the
  next paper, and never the `known` class. Only when the learner asks to reset a topic, add
  `--reset` to `set` to move it back.
- Every topic lists the papers where it appeared. Topics and other papers' rows are never deleted.
- The paper's `> **Field:**` line decides which group its new topics join; without it they
  land under `Unsorted`.
- A topic's ID is the concept ID from the paper's `### id: Name` heading. `review/questions.json`
  uses the same IDs.
- The map follows the same Mermaid rules as the concept graph; render it in a browser if you can.

When the learner asks what they've learned, show the map and the topics table from this file.

**Prerequisites and comparisons (no model needed).** Before teaching a paper, run
`python3 scripts/knowledge_graph.py prereqs papers/<slug> --json`. It prints
`{"paper", "missing": [{"id", "title", "status", "covered_by": [{"paper", "title"}]}]}`: the paper's
`**Kind:** prerequisite` topics that are not yet `learned` in the knowledge graph (`status` is `unseen`,
`seen`, `known` or `learning`; add `--skip-known` to leave out topics the learner said they know), each with
the other papers in the library (`--library`, default `$RESEARCHER_PAL_HOME/papers`, else
`~/researcher-pal/papers`) whose concept graph covers it, papers that teach it first. Use it to tell the
learner what to shore up and where; it never writes to the graph.

To compare two analyzed papers, start from
`python3 scripts/compare_papers.py papers/<A> papers/<B> --out <file>.md` (or `--json` for
`{"a", "b", "shared", "only_a", "only_b"}`). It lines the two concept graphs up by topic ID and writes the
shared-topics table, the two "only in" lists, and three sections marked `_To be written from the papers._`
("What each claims", "Where they agree", "Where they disagree"). Fill those from the papers themselves, citing
where in each (section, equation, table, figure or page). The script only knows which topics the papers share,
not what they claim: where the two don't address the same question, say so rather than finding a disagreement.
