# File structure

[← Back to the README](../README.md) · [Instructions](INSTRUCTIONS.md) · [System design](SYSTEM-DESIGN.md)

| Folder | Contents |
|---|---|
| `skills/` | The four skills, linked into ~/.claude/skills by the install step |
| `examples/attention-is-all-you-need/` | A full learning run: concept map, 4 animations, 12 exercises and a stretch exercise |
| `examples/barabasi-albert-scaling/` | A learning run on a non-ML paper, plus improvement ideas and an experiment |
| `examples/paper-toy-transformer-ablation/` | A short example paper built for NeurIPS and ICLR, plus improvement ideas and an experiment |
| `examples/knowledge_graph.md` | Topics learned across both papers |
| `app/` | The Mac app: study a paper or write your own, with its unit and layout tests in `app/Tests/`; `make_app.sh` builds it, `release.sh` signs and notarizes it |
| `site/` | A static site for browsing the examples |
| `tests/`, `tools/` | Unit tests for the skills' scripts, and the check runner |
| `evals/` | How the learning skill is evaluated against papers it has never seen; `evals/tutor/` is the tutoring evaluation with simulated learners (built, not yet run) |
| `docs/SYSTEM-DESIGN.md` | How the skills, scripts, Mac app and site fit together |

MIT licensed (see `LICENSE`). The papers' own text belongs to their authors.

The example papers' PDFs aren't included. Download them from arXiv:
[1706.03762](https://arxiv.org/abs/1706.03762) and [cond-mat/9910332](https://arxiv.org/abs/cond-mat/9910332).

