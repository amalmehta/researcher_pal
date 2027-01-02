# ICML 2027

> **Rules for:** ICML 2027 · **Checked:** 2026-12-31 · **Source:** <https://icml.cc/Conferences/2027/CallForPapers>
>
> **Other sources (all read on 2026-12-31):** [Author instructions](https://icml.cc/Conferences/2027/AuthorInstructions) · [Generative AI policy for authors](https://icml.cc/Conferences/2027/UseOfGenerativeAIByAuthors) · [LLM policy for reviewing](https://icml.cc/Conferences/2027/LLM-Policy) · [Style files](https://icml.cc/media/icml-2027/styles/icml2027.zip) · [Example paper](https://icml.cc/media/icml-2027/styles/example_paper.pdf)
>
> **What this check did and didn't cover.** The 2027 call, author instructions and generative-AI policy were read
> on icml.cc on 2026-12-31 and every rule below marked *2027* comes from them. The 2027 style zip was **not**
> downloaded or compiled in that check, so the rows marked *2026 template, unverified for 2027* (file list,
> measured widths, package options other than `[accepted]`, citation commands, figure rules) still describe
> `icml2026`. Re-measure at P2 with the 2027 zip before sizing figures. Re-verify everything at P2.

## Deadlines
| Item | Date | Source |
|---|---|---|
| Suggested OpenReview account creation | Dec 31, 2026 AoE | CFP *2027* |
| Submission site opens | Jan 8, 2027 | CFP *2027* |
| Abstract | Jan 14, 2027, 11:59 PM AoE | CFP *2027* |
| Full paper (supplementary material has no separate deadline) | Jan 22, 2027, 11:59 PM AoE | CFP *2027* |
| Submission fee paid (or waiver granted) | Jan 28, 2027 AoE | CFP *2027* |
| First-stage rejections notified | by Feb 23, 2027 | CFP *2027* |
| Final decisions | May 3, 2027 | CFP *2027* |

"Abstract and paper submission deadlines are strict. In no circumstances will extensions be given." (CFP)

## Length and layout
| Field | Value | Source |
|---|---|---|
| Main-body page limit (submission) | 8 pages: "8 pages for the main paper, with unlimited pages for references, the impact statement, and appendices" | CFP, author instructions *2027* |
| Page limit (camera-ready) | 9 pages ("one extra page for the main paper") | CFP, author instructions *2027* |
| Not counted | references, impact statement, AI Disclosure Statement, appendices | CFP, author instructions *2027* |
| Acknowledgements | listed as not counted in 2026; the 2027 text read doesn't restate it (it places them with the impact statement after the body) | *2026, unverified for 2027* |
| Columns | two; overall width 6.75 in, 0.25 in gap, height 9 in | *2026 template, unverified for 2027* |
| \textwidth / \columnwidth (measured) | 487.82 pt / 234.88 pt | probe on the **2026** template; *unverified for 2027* |
| Body font | 10 pt Times, 11 pt leading | *2026 template, unverified for 2027* |
| Paper size | US Letter ("Your paper must be in US letter size", stated for the camera-ready) | author instructions *2027* |
| Max PDF size | 50 MB at submission, 20 MB camera-ready (including appendices) | author instructions *2027* |

**Discrepancy (2026 template):** its example text said the total file size "may not exceed 10MB" while the author
instructions say 50 MB. Not re-checked in the 2027 template. Follow the author instructions, but keep PDFs small anyway.

## Template
The 2027 style zip is linked from the call (`icml2027.zip`), and the author instructions give the camera-ready line
`\usepackage[accepted]{icml2027}`. Everything else in this table was read from the **2026** zip and is *unverified for
2027*: unpack the 2027 zip at P2 and correct the names and options from what is actually in it.

| Field | Value |
|---|---|
| Main files (2026 zip) | `icml2026.sty`, `icml2026.bst`, `algorithm.sty`, `algorithmic.sty`, `fancyhdr.sty`, shell `example_paper.tex` |
| Submission (anonymous) (2026 zip) | `\usepackage{icml2026}`: author info is written with `\icmlauthor` and hidden automatically |
| Camera-ready | `\usepackage[accepted]{icml2027}` (author instructions *2027*) |
| Preprint (2026 zip) | `\usepackage[preprint]{icml2026}`; not mentioned in the 2027 author instructions |
| Required commands | `\icmltitlerunning{}`, the `\twocolumn[ ... ]` title block, `\printAffiliationsAndNotice{}` (keep it, even empty) |
| Citations | natbib APA via `icml2026.bst`: `\cite{}` parenthetical, `\yrcite{}` for year only after naming authors |
| Captions | figure captions *below*; table captions *above*; no titles inside figure graphics |
| Abstract | one paragraph, ideally 4–6 sentences |
| Figures | vector PDF for plots; lines at least 0.5 pt; wide figures with `figure*` at the top or bottom of the page |

## Anonymity
- "All submissions must be anonymized and follow the required format" or they are rejected (author instructions
  *2027*). The style hides `\icmlauthor` unless `[accepted]` is set (2026 template).
- Self-citations in the third person; don't anonymize the reference list itself (except unpublished manuscripts,
  which are then submitted anonymized as supplementary material).
- No acknowledgements, grant numbers, or code links that reveal identity; anonymize supplementary code, including
  names in licenses.
- Preprints on servers such as arXiv are allowed, but "under no circumstances should the work be advertised as an
  ICML submission at any time during the review period", and "the submitted version must not refer to the
  non-anonymized version" (CFP *2027*).
- The self-citation, acknowledgement and code-link bullets above are from the 2026 instructions and were not
  re-read for 2027.

## Required and recommended sections
| Section | Status | Where | Counts toward the limit? |
|---|---|---|---|
| Impact Statement | **required** ("Authors are required to include a statement of the potential broader impact of their work"); not mandatory for position papers | "a separate section at the end of the paper (co-located with Acknowledgements, before References)" | no |
| **AI Disclosure Statement** (new in 2027) | **required in every submission**, including when no generative AI was used | unnumbered section next to the acknowledgements and impact statement; the policy page says "at the end of the paper, before or after the references" | no |
| Conflict of Interest Disclosure | required if there is a financial conflict; leave the paragraph out otherwise | a paragraph with that title, last paragraph of the introduction | yes (it's in the body) |
| Lay summary | required **for accepted papers**, entered in OpenReview with the camera-ready ("plain language summary"); details promised before the camera-ready deadline | OpenReview form, not the PDF | — |
| Accessibility | recommended practices (the 2027 author instructions still link a 2024 guidelines page) | throughout | — |

All rows: CFP, author instructions and generative-AI policy, *2027*. The call gives a boilerplate impact statement for
papers without specific societal concerns ("This paper presents work whose goal is to advance the field of machine
learning. …"). Use it only when that is true.

## Generative AI policy for authors (2027; read the full policy at P2)
- **Disclosure is now mandatory.** "ICML 2027 requires authors to disclose substantive use of generative AI tools in
  conducting the research or preparing the submission": research ideation, mathematical reasoning, experimental
  design, code generation, data analysis, literature synthesis and substantial manuscript drafting. When unsure,
  authors "should err on the side of disclosure." **Using this skill to draft the paper or build its figures and code
  falls here, so disclose it.**
- "Routine editorial assistance, such as spelling, grammar, formatting, and minor clarity edits, does not require
  disclosure", unless the tool materially alters the scientific content.
- "All submissions must include an AI Disclosure Statement." With no substantive use it still appears; the policy's
  example wording is "Generative AI tools were not used for substantive research tasks or for generating scientific
  content in this work."
- The statement doesn't replace methods: when generative AI is part of the methodology, describe it in the paper
  "with sufficient detail to understand and reproduce the work."
- "Generative AI systems may not be listed as authors." Authors are fully responsible for all content, including
  verifying AI-assisted citations and proofs.
- Undisclosed or misrepresented substantive use may lead to action by the Program Chairs, "including desk rejection
  in serious cases."
- "Prompt injection is forbidden." (CFP)

## Supplementary material
- Optional extra files as supplementary material; "There will be no separate deadline for the submission of
  supplementary material" (CFP *2027*). Anonymize it (2026 instructions; not re-read for 2027).
- "There is NO camera-ready supplementary material of any kind": the appendix goes in the main PDF, and code or data
  go in a linked repository (author instructions *2027*).

## Reviewer expectations (**convention**)
- Technical depth and precision; theory is common and welcome; experiments should be clean and well controlled.
- Two-column density: concise prose, compact figures at column width, and tables that fit one column where possible.

## Other policies
All from the CFP and author instructions, *2027*:
- **Submission fee (new in 2027):** "a submission fee of $20 must be paid for each submitted paper", nonrefundable;
  unpaid by Jan 28 AoE without a fee waiver means desk rejection.
- "No author may appear on more than 20 submissions."
- "Each submission must designate one of its authors as reciprocal reviewer", and "an author can be designated as the
  reciprocal reviewer for at most 6 submissions" (2026: 2). "Each author may appear on at most one submission in
  which no author is an eligible reciprocal reviewer."
- "Authors with 3 or more submissions must also serve on the program committee" (2026: 4 or more); an author who
  doesn't meet the requirements "may appear on at most 2 submissions." Submissions that break these rules are desk
  rejected.
- Two-stage decisions: some papers get a first-stage rejection (notified by Feb 23, 2027).
- Dual submission: no identical or substantially similar papers elsewhere; workshop papers without published
  proceedings are fine; concurrent ICML submissions by overlapping authors count as prior work.
- Camera-ready PDFs must pass the ICML paper checker, which returns a five-letter code to enter in the camera-ready
  form (the 2026 address was papercheck.icml.cc; the 2027 address was not re-read).
