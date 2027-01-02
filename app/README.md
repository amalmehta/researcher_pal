# Researcher Pal.app

A Mac app for this project: drop in a paper and learn it without leaving the window (concept map beside the
PDF, animations, exercises you write and test in the app, a quiz, spaced review), or bring your results and
write your own paper.

It has no model of its own. It drives the `claude` command already installed on this Mac, with the four
skills in `skills/`, so there is **no API key and no separate billing** — it uses your Claude Code login.

## Build

```bash
app/make_app.sh --run
```

That produces `app/build/ResearcherPal.app` and opens it. Needs Xcode's Swift toolchain. Move the `.app`
to /Applications if you want it permanently.

## Before the first run

The app needs the CLI to be logged in. In Terminal:

```bash
claude
```

then type `/login` and follow the prompts. If the login has expired, the app shows an orange banner saying so.

At launch the app checks, for free, that everything it needs is there: the `claude` command and the options the
app passes to it, your login, the skills, Python with pytest (and NumPy, SciPy, PyTorch), Node and Tectonic. A
banner names anything missing; *File → Check Setup…* shows the whole list.

The app carries its own copy of the skills' scripts (`make_app.sh` puts them in the bundle), so the knowledge
graph, downloads and checks work wherever the skills are linked from. Claude Code itself still reads the skills
from `~/.claude/skills`: if those are linked from a folder macOS protects (Desktop, Documents, Downloads), macOS
asks once whether Researcher Pal may read it, and a run that needs the skills waits until you answer. The setup
check says so when that is the case. Rebuild the app after updating the skills, so its copy matches.

## Using it

- **Today** (top of the sidebar, and where the app opens): what is worth doing now, in order. Topics due for
  review, exercises due to be redone from memory, the paper you are midway through with its next exercise,
  papers ready to start, and papers not analyzed yet. The month's spending is at the bottom.
- **Search** (the box above the sidebar): every line in your library that has all the words you type, across
  concept maps, exercises, ideas and sources, plus matching topics in the knowledge graph. Click a line to open
  that paper at that tab.
- **Add a paper:** drag a PDF anywhere into the window, use *Add PDF…*, or type anything that identifies it: an
  arXiv ID, a DOI, a link to its page (arXiv, a journal, OpenReview, ACL Anthology, PubMed Central, …) or its
  title. The app downloads an open-access copy right away and names the paper after its real title. It never gets
  around a paywall: if there's no open copy, it says what it tried, and you download the PDF yourself and drop it in.
  A title that matches several papers lists them so you can paste the right one's DOI or arXiv ID.
- **Analyze this paper** builds everything in one go: a concept map with every equation checked against the
  page, animations, exercises, a quiz and three open questions land in the paper's folder and show up in the
  tabs, checked before you see them. It reads your knowledge graph first, so topics you already know get a short
  entry that links back instead of being taught again. It doesn't stop to ask you questions. Several papers queue
  and run one at a time; you get a notification when each finishes, and before starting, the app says what
  similar runs cost you before.
- **Concept map** with **Paper alongside**: the PDF sits next to the map, and clicking an entry's *Source* line
  (§3.2.1, Eq. (1), Figure 2, Table 3, p. 7) opens the paper at that place. The **Paper** tab is the PDF alone.
- **Ask about a selection:** select text in the concept map, an exercise or the PDF and a bar offers *Explain*,
  *Why*, and *Ask…*; the question goes to the conversation with the selection and where it came from.
- **Animations** stop now and then to ask what happens next, then show it. *Skip questions* turns that off.
- **Exercises** tab: the instructions, an editor for your file, and **Run tests**. A pass is recorded in
  `progress.json` and marks the exercise's topics learned in the knowledge graph. **Hint** asks the tutor for the
  next rung only; worked problems have *Check my answer*.
- **Redo from memory:** three weeks after you pass an exercise it comes up in Today to be done again from its
  starting files. Your earlier work is set aside in the exercise's `.attempts/` folder, never deleted, and *Put
  my earlier work back* restores it. Pass the redo and it comes back after a longer gap. This needs the clean
  starting files, which the app keeps the first time it opens an exercise nobody has touched; an exercise you
  had already edited before this version has no clean copy and is never offered.
- **Quiz:** take it cold before you start (you see only your score) and again at the end (now with the answers
  and why), so you get a number for what you learned.
- **Knowledge graph** (top of the sidebar): every topic across all your papers, by field, with its status
  (seen, known, learning, learned), the papers it appears in, and a map of what builds on what. It is filled in
  when a paper is analyzed, not only when you finish one.
- **Review** (top of the sidebar): topics you've learned come back after 3 days, then about a week, then longer
  each time you remember them. Each card asks a recall question written for that topic (`review/questions.json`;
  older papers fall back to the concept's own *Check yourself* line), with a box to type your answer from
  memory. *Show the answer* puts your words next to the written answer and the full entry; *Have the tutor mark
  it* sends what you typed to that paper's tutor.
- **Explain a concept back** (*More* on a paper): pick a concept, explain it from memory, and the tutor says
  what holds, what is wrong and what is missing, against the concept map, without showing you the entry.
- **Worth knowing first:** a paper's Overview lists the topics it builds on that you haven't learned yet, and
  which other papers in your library cover each.
- **Bring up to date** (*More*, on a paper analyzed by an older version): adds only what that paper lacks (a
  quiz, review questions, open questions, checked equations, fields for the knowledge graph, a stretch
  exercise) without redoing the analysis or touching your work.
- **Compare with** (right-click a paper in the sidebar): makes a page of the topics two papers share and the
  ones only one has, from their concept maps, at no cost. *Write the comparison* then has the tutor fill in what
  each claims and where they agree and disagree, cited to both papers. Comparisons get their own sidebar section.
- **The conversation is kept.** Each paper's chat, session and cost are saved in its folder as the run goes, so
  quitting the app loses nothing and *Learn with a tutor* carries on where you stopped.
- **A run cut short can be resumed.** Quitting stops any run in progress (rather than leaving it going unseen).
  The next time you open that paper a bar offers *Resume*, which continues in the same conversation from what
  was already written.
- **What it cost:** every run's real cost (as Claude Code reports it) is shown when it ends, in the finished
  notification, and added to a monthly total shown under the sidebar and, month by month, in Settings.
- **Write a paper** (*File → Write a Paper…*): name it, pick a venue, drop in results, notes, code and drafts.
  *Start writing* runs paper-writer; the tabs show what you brought, the outline, the compiled PDF, the checks
  and improvement ideas. *More* has compile-and-check, suggest improvements and retarget to another venue.
- **Download breakdown** (on any analyzed paper or case study) saves one PDF, typeset like a LaTeX article: the
  summary, the concept map, the coverage table, every concept with its equations, key frames from each animation
  under the concept it explains, and every exercise's instructions (never the solutions). The first page says
  how many exercises you've passed and your quiz scores. *More → Save as a web page…* saves the same thing as
  one HTML file (its math styles load from the web when opened).
- **Learn with a tutor** appears once a paper's material is built: the assistant keeps that material as it is,
  asks what you already know and where to start, then tutors you one exercise at a time and records what you
  learn in the knowledge graph.
- **Career fit** (top of the sidebar): write a few lines *About me*, press *Find my fit*, and the career-fit skill
  researches the companies and roles you'd love and your best fit (ikigai), from your library and profile. Every
  company and opening links its source and date; your profile never leaves the Mac (searches use keywords only).
- **Case studies** of real incidents sit in their own sidebar section. Each is built like a paper (concept map,
  animations, exercises) from numbered sources instead of a PDF; the Sources tab lists them.
- **Ideas** starts with three open questions the paper itself raises (written during analysis, no literature
  search). **Write the full report** runs paper-ideas, which checks each idea against later work and ranks them.
  It stops and asks before applying an edit or running an experiment.
- **Permission requests:** when the assistant wants to run a command (download the paper, extract its text, test
  an exercise) or change a file outside the paper's folder, a card shows exactly what, with *Allow*, *Allow all*
  (for the rest of the conversation) and *Deny*. The run waits until you answer.
- **Settings** (⌘,) chooses the model, whether files can be written without asking, whether commands ask first,
  run without asking or never run (studying a paper needs them), and a spending cap per run.

## Where things go

```
~/researcher-pal/
├── knowledge_graph.md          # topics across all papers, written by the skill's knowledge_graph.py
├── review.json                 # when each topic is next due for review
├── review.json                 # (also holds when each passed exercise is next due for a redo)
├── .rp-runs.json               # what past runs cost and how long they took (for estimates)
├── .rp-spending.json           # what every run cost, by month
├── comparisons/<a>__<b>/       # comparison.md and comparison.json for a pair of papers
├── writing/<slug>/             # a paper you are writing: project.json, inputs/, paper/<venue>/
├── profile.md                  # About me, for Career fit
├── career/careers.md           # the latest career-fit report
├── case-studies/<slug>/        # same layout as a paper, with sources.md instead of paper.pdf
└── papers/<slug>/
    ├── paper.pdf               # what you dropped in, or the downloaded open-access copy
    ├── source.json             # for a download: title, DOI, arXiv ID and where the PDF came from
    ├── concept_graph.md        # Concept map tab
    ├── verification.md         # every equation, checked against the page
    ├── animations/*.html       # Animations tab
    ├── exercises/NN_*/         # Exercises tab (.starter/ is the clean copy, .attempts/ holds work set aside)
    ├── review/questions.json   # one recall question and answer per topic, for Review
    ├── progress.json           # which exercises you've passed (the app and the tutor both write it)
    ├── quiz/                   # questions.json, and results.json once you've taken it
    ├── ideas/open_questions.md # Ideas tab, until the full report (ideas.md) is written
    └── .rp-session.json        # the saved conversation
```

Nothing is hidden in an app container: it's plain files you can open, edit and back up. The app watches the
folder, so anything you or Claude Code change there shows up without a refresh.

For development, three environment variables point the app elsewhere: `RESEARCHER_PAL_HOME` (the library),
`RESEARCHER_PAL_SKILLS` (the skills folder) and `RESEARCHER_PAL_CLAUDE` (the `claude` binary). The first two
also reach the runs: with either set, a run is told to use that library and to follow the skills in that folder
in place of `~/researcher-pal` and the installed skills, so a copy of the library can be tried against a checkout.
Every run may read the skills' own folders without asking (read only); anything else outside the paper's folder
and the library still asks.

## Shape of the code

| File | What it does |
|---|---|
| `Sources/ResearcherPal/Library.swift` | Finds papers and writing projects on disk, adds PDFs and arXiv IDs, watches the folder, reads progress |
| `Sources/ResearcherPal/StreamParser.swift` | Turns the CLI's stream-json lines into events; lists the CLI options the app relies on |
| `Sources/ResearcherPal/ClaudeRunner.swift` | Runs `claude -p`, keeps one saved conversation per folder, resumes the session when you reply |
| `Sources/ResearcherPal/RunCenter.swift` | One runner per folder, the queue of unattended runs, notifications, run history and estimates |
| `Sources/ResearcherPal/Exercises.swift` | Exercise list, code editor, Run tests, hints |
| `Sources/ResearcherPal/Quiz.swift` | The before-and-after quiz and its grading |
| `Sources/ResearcherPal/KnowledgeGraph.swift` | Knowledge graph tab, spaced review and its schedule |
| `Sources/ResearcherPal/PaperPDF.swift` | The PDF view and finding the place a citation names |
| `Sources/ResearcherPal/Learning.swift` | Today, search, review questions, redoing an exercise from memory, prerequisites and what an older paper lacks, explain-it-back |
| `Sources/ResearcherPal/Compare.swift` | Comparing two papers |
| `Sources/ResearcherPal/Writing.swift` | Writing projects (paper-writer) |
| `Sources/ResearcherPal/Setup.swift` | The launch-time setup check |
| `Sources/ResearcherPal/WebPane.swift` | Renders Markdown (with equations and diagrams) and animations in a web view; reloads when the file changes |
| `Sources/ResearcherPal/ResearcherPalApp.swift` | Window, library sidebar, tabs, conversation panel, settings |
| `Tests/ResearcherPalTests/` | Unit tests, and layout tests that open each main screen in an off-screen window and check that every page, editor and list has real size and sits inside it: `cd app && swift test` |
| `make_app.sh` | Builds and assembles the `.app` bundle, with the skills' scripts inside |
| `release.sh` | Signs with a Developer ID certificate, notarizes and staples, for other Macs |
| `make_icon.swift` | Draws the app icon (a page with a concept graph); `make_app.sh` turns it into `AppIcon.icns` |

## Known limits

- **Signed for this Mac only, unless you release it.** `make_app.sh` signs ad hoc; another Mac refuses that
  until you right-click → Open. `release.sh` makes a signed, notarized zip any Mac opens, but it needs a
  "Developer ID Application" certificate and notary credentials from an Apple Developer account (the top of the
  script says how to set both up). It has not been run end to end: no such certificate was available.
- **Resuming depends on Claude Code.** A run cut short resumes with `claude --resume`; if it was stopped before
  its first reply there is no conversation to resume, and the bar says to start again.
- **Long runs block on questions.** The skills pause by design; if a run looks stalled, it is usually waiting
  for your answer in the box. The sidebar marks such a paper "Needs your OK".
- **Cost estimates need history.** The first run of each kind has nothing to go by and shows only your cap.
- **A citation jump is a text search.** It finds section headings, equation numbers and captions in the PDF's
  text; a scanned paper, or a citation like "the last paragraph", falls back to the section or says it can't.
- **The editor is plain.** No syntax colors or completion; your own editor works too, since it's the same file.
