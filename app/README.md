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

If the skills are linked from a folder macOS protects (Desktop, Documents), macOS asks once whether Researcher
Pal may read it. Until you answer, the knowledge graph and downloads wait.

## Using it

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
- **Quiz:** take it cold before you start (you see only your score) and again at the end (now with the answers
  and why), so you get a number for what you learned.
- **Knowledge graph** (top of the sidebar): every topic across all your papers, by field, with its status
  (seen, known, learning, learned), the papers it appears in, and a map of what builds on what. It is filled in
  when a paper is analyzed, not only when you finish one.
- **Review** (top of the sidebar): topics you've learned come back after 3 days, then about a week, then longer
  each time you remember them. Each card asks the concept's own *Check yourself* question, then shows the entry.
- **The conversation is kept.** Each paper's chat, session and cost are saved in its folder, so quitting the app
  loses nothing and *Learn with a tutor* carries on where you stopped.
- **Write a paper** (*File → Write a Paper…*): name it, pick a venue, drop in results, notes, code and drafts.
  *Start writing* runs paper-writer; the tabs show what you brought, the outline, the compiled PDF, the checks
  and improvement ideas. *More* has compile-and-check, suggest improvements and retarget to another venue.
- **Download breakdown** (on any analyzed paper or case study) saves one PDF, typeset like a LaTeX article: the
  summary, the concept map, the coverage table, every concept with its equations, key frames from each animation
  under the concept it explains, and every exercise's instructions (never the solutions).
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
├── .rp-runs.json               # what past runs cost and how long they took (for estimates)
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
    ├── exercises/NN_*/         # Exercises tab
    ├── progress.json           # which exercises you've passed (the app and the tutor both write it)
    ├── quiz/                   # questions.json, and results.json once you've taken it
    ├── ideas/open_questions.md # Ideas tab, until the full report (ideas.md) is written
    └── .rp-session.json        # the saved conversation
```

Nothing is hidden in an app container: it's plain files you can open, edit and back up. The app watches the
folder, so anything you or Claude Code change there shows up without a refresh.

For development, three environment variables point the app elsewhere: `RESEARCHER_PAL_HOME` (the library),
`RESEARCHER_PAL_SKILLS` (the skills folder) and `RESEARCHER_PAL_CLAUDE` (the `claude` binary).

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
| `Sources/ResearcherPal/Writing.swift` | Writing projects (paper-writer) |
| `Sources/ResearcherPal/Setup.swift` | The launch-time setup check |
| `Sources/ResearcherPal/WebPane.swift` | Renders Markdown (with equations and diagrams) and animations in a web view; reloads when the file changes |
| `Sources/ResearcherPal/ResearcherPalApp.swift` | Window, library sidebar, tabs, conversation panel, settings |
| `Tests/ResearcherPalTests/` | Unit tests: `cd app && swift test` |
| `make_app.sh` | Builds and assembles the `.app` bundle |
| `make_icon.swift` | Draws the app icon (a page with a concept graph); `make_app.sh` turns it into `AppIcon.icns` |

## Known limits

- **Not signed or notarized.** It's ad-hoc signed for this Mac. Another Mac will refuse it until you sign it
  properly or right-click → Open.
- **Long runs block on questions.** The skills pause by design; if a run looks stalled, it is usually waiting
  for your answer in the box. The sidebar marks such a paper "Needs your OK".
- **Cost estimates need history.** The first run of each kind has nothing to go by and shows only your cap.
- **A citation jump is a text search.** It finds section headings, equation numbers and captions in the PDF's
  text; a scanned paper, or a citation like "the last paragraph", falls back to the section or says it can't.
- **The editor is plain.** No syntax colors or completion; your own editor works too, since it's the same file.
