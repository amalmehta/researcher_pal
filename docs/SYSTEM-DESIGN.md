# System design

How Researcher Pal is put together. Back to the [README](../README.md) · [Instructions](INSTRUCTIONS.md) · [File structure](FILE-STRUCTURE.md)

## Overview

Researcher Pal is three skills that run inside Claude Code: researcher-pal teaches a paper, paper-writer helps
write one, and paper-ideas suggests improvements to either. Each skill is a Markdown instruction file plus
templates and small standard-library Python scripts for the checks that must be exact. Everything they produce
is plain files on disk; an optional Mac app and a static site are two ways to look at those files.

```mermaid
flowchart LR
    You([You]) --> CC[Claude Code]
    App[Mac app<br/>drives claude -p] --> CC
    subgraph Skills["skills/"]
        RP[researcher-pal<br/>learn a paper]
        PW[paper-writer<br/>write a paper]
        PI[paper-ideas<br/>improve a paper]
    end
    CC --> RP & PW & PI
    RP -->|after final exercise| PI
    PW -->|after first clean check| PI
    RP --> L[(papers/slug/<br/>concept map, animations,<br/>exercises, ideas)]
    RP --> KG[(knowledge_graph.md<br/>all papers)]
    PW --> P[(paper/slug/venue/<br/>LaTeX, figures, values)]
    PI --> L & P
    PW -->|check_paper.py| T[Tectonic + citation APIs]
    PI -->|lit_search.py| S[OpenAlex, Crossref,<br/>arXiv, Semantic Scholar]
    L --> App
    E[(examples/)] --> Site[Static site<br/>build_site.py]
```

## Components

| Part | What it does | Where |
|---|---|---|
| **researcher-pal** | Eight steps: get and read the paper, write a cited concept graph, verify every equation against the page, build animations that ask for a prediction, pause, write exercises with hidden solutions (one optional stretch exercise after the final), a quiz and a recall question per topic, tutor one at a time, final exercise compared with a claim in the paper, three open questions. Reads the cross-paper knowledge graph first and skips what the learner knows. | `skills/researcher-pal/` |
| **Knowledge graph script** | The only writer of the knowledge graph: seeds a paper's concepts as *seen* at analysis time, moves a topic forward (never back), renders the map, checks the file. | `skills/researcher-pal/scripts/knowledge_graph.py` |
| **Equation verification** | Lists every equation in a concept graph, compares it with the paper's LaTeX source when there is one (a tarball, a single gzipped file or a folder; macros with arguments and macro files are expanded), and fails the check until each has a verdict from the rendered page. | `skills/researcher-pal/scripts/verify_equations.py` |
| **paper-writer** | Steps P1–P9: intake, venue rules, outline, figures and values from scripts, draft, citations, compile and check, revise, retarget to another venue. | `skills/paper-writer/` |
| **paper-ideas** | Gathers context, generates and grounds ideas, checks the literature, ranks and pauses; applies edits or runs experiments only when approved. Two modes: own draft, learned paper. | `skills/paper-ideas/` |
| **Paper checks** | Page limit, anonymity, unsourced numbers, TODOs, figures, regeneration against the data, citation verification. | `skills/paper-writer/scripts/check_paper.py` |
| **Literature search** | Keyword search over four free APIs, merged by identifier, cached on disk, with a guard that refuses queries quoting the draft. | `skills/paper-ideas/scripts/lit_search.py` |
| **Ideas report check** | Every idea card has its fields, the table matches the cards, cited IDs are verified records, links resolve. | `skills/paper-ideas/scripts/check_ideas.py` |
| **Templates and assets** | Concept graph, exercise and knowledge graph templates; animation player; venue profiles; figure style. | `skills/*/references/`, `skills/*/assets/` |
| **Mac app** | SwiftUI library of papers and writing projects; runs the skills through the `claude` CLI, queues unattended runs, and is where the learner works: a Today screen, search across the library, PDF beside the concept map, exercises with an editor and test runner (and a redo from memory weeks later), quiz, knowledge graph, spaced review with a written question and answer per topic, comparisons of two papers. It carries its own copy of the skills' scripts. | `app/` |
| **Prerequisites and comparison** | From concept maps alone, no assistant run: the topics a paper builds on that the learner hasn't learned, with the other papers that cover each; and for two papers, the topics they share and the ones only one has. | `knowledge_graph.py prereqs`, `skills/researcher-pal/scripts/compare_papers.py` |
| **Venue freshness** | Reports venue profiles not re-read lately and, online, whether next year's call has appeared; a monthly workflow opens an issue when one needs a re-read. | `skills/paper-writer/scripts/check_venues.py`, `.github/workflows/venues.yml` |
| **Tutor evaluation** | Three scripted learners (knows it, stuck, asks for the answer) against the tutor loop, scored by rule on hint discipline, solution leaks and honest progress records. Built; a real run costs money and is started by hand. | `evals/tutor/` |
| **Static site** | Renders the example outputs into a browsable site. | `site/build_site.py` |
| **Checks** | One script for everything the repo can verify; CI runs the same one. | `tools/checks.sh`, `tests/`, `.github/workflows/ci.yml` |

## Main flows

**Learn a paper**

```mermaid
sequenceDiagram
    actor You
    participant CC as Claude Code
    participant Skill as researcher-pal
    participant Files as papers/slug
    participant KG as Knowledge graph
    You->>CC: "help me learn arXiv …"
    CC->>Skill: load SKILL.md
    Skill->>Files: download PDF from arXiv, read every page
    Skill->>Files: concept_graph.md (cited, Mermaid)
    Skill->>Files: animations/*.html
    Skill-->>You: pause: what do you already know?
    You->>Skill: answers
    Skill->>KG: mark known topics
    Skill->>Files: exercises/ (stubs + tests), .solutions/ (hidden)
    loop one exercise at a time
        You->>Files: edit impl.py
        Skill->>Files: run pytest, give the next hint
        Skill->>KG: learning → learned
    end
    Skill->>CC: hand off to paper-ideas (learned-paper mode)
```

**Write a paper.** paper-writer reads the researcher's results, notes, code and drafts, pausing after intake
and after the outline. Every figure, table and in-text number is written by a script from the data
(`generated/values.tex`, `sources.md`). After compiling with Tectonic, `check_paper.py` must report no FAILs;
only then does it hand off to paper-ideas. Retargeting copies the venue folder and rebuilds against the new
template.

**From the Mac app.** *Study this paper* and *Suggest improvements* start `claude -p` in stream-JSON mode in
the paper's folder with a fixed prompt, a model, a permission mode and a spending cap. When a skill pauses to
ask, your answer resumes the same session. The transcript and session ID are saved as the run goes; quitting
stops the run, and the next launch offers to resume it in the same session. Every run's reported cost is added
to a monthly total.

**Bring an older paper up to date.** `check_learning.py --missing` lists which newer parts a paper lacks (quiz,
review questions, open questions, checked equations, fields, a stretch exercise). The app shows the list and
starts one run that writes only those, following the skill's section of the same name.

## Data and storage

| Data | Where | Notes |
|---|---|---|
| A learned paper | `papers/<slug>/` in the current folder; `~/researcher-pal/papers/<slug>/` from the app | PDF, concept graph, animations, exercises, ideas. |
| Hidden solutions | `papers/<slug>/.solutions/` | Mirrors `exercises/`; shown only on request. |
| Knowledge graph | `~/researcher-pal/knowledge_graph.md` | One file for all papers; topics merged, status only moves forward (seen, known, learning, learned). |
| Progress on a paper | `papers/<slug>/progress.json` | Per exercise: status, runs, hints. Written by the app's test runner and by the tutor. |
| Quiz | `papers/<slug>/quiz/`, `.solutions/quiz.json` | Questions apart from answers; `results.json` holds the before and after attempts. |
| Equation verification | `papers/<slug>/verification.md` | One row per equation with its verdict. |
| Saved conversation | `<folder>/.rp-session.json` | The app's transcript, session ID and cost for that paper or project. |
| Review schedule, run history | `~/researcher-pal/review.json`, `.rp-runs.json`, `.rp-spending.json` | When each topic, and each passed exercise's redo, is next due; what past runs cost (for estimates); what every run cost, by month. |
| Review questions | `papers/<slug>/review/questions.json` | One recall question and answer per topic, written at analysis time. |
| Exercise redo | `exercises/NN_*/.starter/`, `.attempts/`, `.redo` | The clean starting files, work set aside during a redo, and the marker of one in progress. |
| Comparisons | `~/researcher-pal/comparisons/<a>__<b>/` | `comparison.md` and which two papers it is about. |
| A paper being written | `paper/<slug>/<venue>/`; `~/researcher-pal/writing/<slug>/` from the app | Scripts shared across venues; one folder per venue. |
| Literature results | `ideas/literature/*.json`, `*.md` | Raw API records, the only IDs an ideas report may cite. |
| Search cache | `~/.cache/paper-ideas/lit_search` | Successes only, with an age limit. |
| App settings | `UserDefaults` | Model, permission mode, commands on or off, budget. |
| Examples | `examples/` | Two learning runs and one example paper, used by the site and the checks. |

## Design decisions

- **Instructions, not a program.** Skills are Markdown the agent follows, so they work on any paper in any
  field; the cost is that behaviour isn't deterministic. The parts that must be exact are scripts with tests.
- **Never invent.** Concept entries cite the paper and label anything else *not in paper*; papers use
  `\TODO{}` instead of guessing; citations and idea references must match a real API record.
- **Numbers come from data.** Values and tables are generated, and `--regenerate` rebuilds them to prove the
  committed paper still matches, restoring the folder afterwards.
- **Pause for people.** The skills stop after key steps and never apply an idea or run an experiment unasked.
- **Exercises are proven both ways.** Stubs must fail and reference solutions must pass, run in a temp copy.
- **The draft stays local.** Literature queries that quote the draft or run long are refused before sending.
- **No API key in the app.** It drives the installed CLI and its login, so there's no separate billing; the
  cost is depending on that CLI's flags and output format. The stream parser is a pure function with tests, and
  the app checks at launch that the CLI still has every option it passes.
- **One writer for shared files.** The knowledge graph is changed only through its script, one change at a
  time, so the app, the tutor and an analysis run can't overwrite each other.
- **Seen is not learned.** Analyzing a paper records its concepts as seen; only passing an exercise (or the
  learner saying so) moves one on, and only known or learned topics are skipped in the next paper.
- **The app doesn't depend on where the skills live.** Its own script calls use a copy inside the bundle, so a
  checkout under a folder macOS guards can't stall the knowledge graph behind a permission prompt. The cost is
  that the copy is as old as the build.
- **Earlier work is set aside, never overwritten.** Redoing an exercise copies the learner's files to
  `.attempts/` before the starting files go back, and refuses to start if any copy fails.
- **Free first, paid on request.** Prerequisites, what a paper lacks, search and the base of a comparison are
  computed locally; the assistant is asked only for what needs judgement, and only when the learner presses.
- **Standard library scripts.** No dependencies to install; Python 3.9 compatible.

## Testing

`tools/checks.sh` runs the unit tests in `tests/` (the literature guard, API parsers, caching and merging; bib
parsing, page counts, anonymity, unsourced numbers and regeneration in the paper checker; the ideas-report
checker), checks both example ideas reports, builds the site, runs the example exercises both ways, and
compiles both example papers and re-checks them against their data. It also builds the Mac app and runs its
unit tests (stream parsing, the CLI options, slugs, citation lookup, knowledge graph parsing, review schedule,
estimates, quiz grading, progress files, review questions, the exercise redo, Today's plan, search, spending,
resuming a run) and its layout tests, which open each main screen in an off-screen window and check that every
page, editor and list has real size and sits inside it. CI runs it in four jobs, the fourth on macOS for the app; citation
checks are left out of CI because the APIs rate-limit. `evals/` records a one-off comparison of
researcher-pal against no skill on three unseen papers, and holds the tutor evaluation, which has not been run.
What a screen looks like beyond its layout, and the skills' prose, aren't tested.

## Limits

- Free literature APIs throttle, so searches may return only Crossref results.
- Only NeurIPS, ICML and ICLR have built-in venue profiles; others are read from the call for papers.
- The Mac app is ad-hoc signed unless released with `app/release.sh`, which needs an Apple Developer ID and has
  not been run end to end. A run can look stalled while a skill waits for your answer.
- An exercise edited before the app kept clean starting files can't be redone from memory.
- The evaluation covered three papers. The tutoring evaluation is built but has no results yet; animations and
  the knowledge graph are checked mechanically, not for whether they teach.
- The Barabási–Albert example's equations have not been checked against the page (no PDF in the repo).
- The example paper's notes and draft are made up; its results are from real runs.
