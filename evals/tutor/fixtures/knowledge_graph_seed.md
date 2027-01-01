# Knowledge graph

> Maintained by researcher-pal: one map of what you've learned, across all papers.
> **Status:** ✅ learned · 🔶 learning · ☑️ known before (you said so)
> **Last updated:** 2026-12-31
>
> *Eval fixture (evals/tutor).* The simulated learner's graph before the tutor loop starts: two prerequisites
> said known at step 5, nothing from the paper learned yet. The harness copies it into a temp sandbox; the
> learner's real `~/researcher-pal/knowledge_graph.md` is never used.

## Map

Arrows go from prerequisite to topic. Colors show status; boxes group topics by field.

```mermaid
flowchart LR
  classDef learned fill:#dcfce7,stroke:#16a34a,color:#14532d
  classDef learning fill:#fef3c7,stroke:#d97706,color:#78350f
  classDef known fill:#e0f2fe,stroke:#0284c7,color:#0c4a6e

  subgraph math["Mathematics and probability"]
    probability_distribution["Probability distributions"]:::known
    graphs_and_degree["Graphs, vertices, edges, degree"]:::known
  end
```

## Topics

| Topic | Status | Field | Papers | Evidence | Updated |
|---|---|---|---|---|---|
| `graphs_and_degree`: Graphs, vertices, edges and degree | ☑️ known | Mathematics and probability | [Barabási–Albert](papers/barabasi-albert-scaling/concept_graph.md#graphs_and_degree-graphs-vertices-edges-and-degree) | said known at start of Barabási–Albert | 2026-12-31 |
| `probability_distribution`: Probability distributions | ☑️ known | Mathematics and probability | [Barabási–Albert](papers/barabasi-albert-scaling/concept_graph.md#probability_distribution-probability-distributions) | said known at start of Barabási–Albert | 2026-12-31 |

## Papers

| Paper | Folder | Started | Topics learned / concepts in paper |
|---|---|---|---|
| Emergence of Scaling in Random Networks (arXiv cond-mat/9910332v1) | `papers/barabasi-albert-scaling/` | 2026-12-31 | 0 learned + 2 known / 15 |
