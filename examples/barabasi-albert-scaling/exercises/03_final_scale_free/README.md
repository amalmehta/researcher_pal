# 03 · Final: grow the network and measure its scaling

**Goal:** simulate the model and reproduce its three central numerical claims at laptop scale.

**Read first:** [ba_model](../../concept_graph.md#ba_model-the-growth-and-preferential-attachment-model),
[ablation_models_a_b](../../concept_graph.md#ablation_models_a_b-models-a-and-b),
[degree_growth_law](../../concept_graph.md#degree_growth_law-degree-growth-law) · ¶8–¶10, Fig. 2
**Watch:** [the network growing](../../animations/ba_model.html) · [rich get richer](../../animations/degree_growth_law.html)
**Builds on:** your `choose_targets` from exercise 01, and the result you derived in 02

## The results we reproduce

With $t = 20{,}000$ and $m_0 = m = 5$:
1. **Scale-free:** the fitted degree exponent is close to 3 (the paper: 2.9 ± 0.1 in simulation, 3 analytically).
2. **Rich get richer:** mean degree against arrival time has slope ≈ −1/2 on log-log axes, from $k_i(t) = m(t/t_i)^{1/2}$.
3. **Both ingredients are needed:** model A (growth with uniform attachment) has no hubs. Its largest degree is far below the model's.

**Not reproduced:** the real-network data (Fig. 1), model B, $t = 200{,}000$.

## Compared with the paper

| | Claim | Paper's value | Reference solution at toy scale (seed 0) | The test accepts |
|---|---|---|---|---|
| 1 | Degree exponent $\gamma$ of the model (¶8, Fig. 2A; ¶10, E8) | $2.9 \pm 0.1$ in simulation, 3 analytically | 2.92 | $2.7 \le \gamma \le 3.3$ |
| 2 | Degree grows as $t^{1/2}$: $k_i(t) = m(t/t_i)^{0.5}$ (¶10, E6; Fig. 2C) | exponent 0.5, so slope $-0.5$ against arrival time $t_i$ | slope $-0.51$ | $-0.6 \le$ slope $\le -0.4$ |
| 3 | Without preferential attachment there are no hubs (¶9, Fig. 2B) | qualitative: model A's $P(k)$ decays exponentially | largest degree 463 (model) against 57 (model A) | largest degree of the model more than 4 times model A's |

Seeds 1 and 2 give $\gamma$ = 2.93 and 2.92, and slopes of $-0.49$ and $-0.49$, so the thresholds aren't passed by luck.

**What differs from the paper's setup, and why that's acceptable.**
- *Size.* The paper's Fig. 2A runs $t = 150{,}000$ and $200{,}000$ steps; this exercise runs 20,000 so it finishes on a laptop.
  The paper's claim is that $P(k)$ is stationary (¶8), so the exponent shouldn't depend on $t$, but a smaller network has a
  shorter, noisier tail, which is why the test allows $\pm 0.3$ around 3 and not the paper's $\pm 0.1$.
- *How $\gamma$ is measured.* The paper reads a slope off a log-log plot. The provided `fit_power_law_exponent` is a
  maximum-likelihood fit over $k \ge 20$ (**not in paper**). It is steadier on a small sample, and it estimates the same exponent.
- *How the slope 1/2 is measured.* Fig. 2C follows two vertices through time. `growth_exponent` instead compares all vertices
  at the final time, averaged in bins of arrival time. E6 predicts both: $k_i \propto t^{1/2}$ at fixed $t_i$, and $k_i \propto t_i^{-1/2}$ at fixed $t$.
- *Starting graph.* A complete graph on $m_0$ vertices (**not in paper**; the paper doesn't say). It adds 10 edges to 100,000, which doesn't move the tail.
- *Claim 3 has no number in the paper.* "No hubs" is tested through the largest degree, a stand-in for the exponential tail of Fig. 2B.

## What's provided and what you implement

Provided in `impl.py` (measurement tools, not from the paper):
- `fit_power_law_exponent(degrees, k_min)` gives the standard maximum-likelihood estimate of $\gamma$. The paper read slopes off plots instead.
- `growth_exponent(degrees, m0)` gives the log-log slope of mean degree against arrival time.

You implement:
1. `grow_network(t, m, m0, rng, preferential=True)`: start from $m_0$ vertices joined as a **complete graph** (the paper never says
   how the first vertices are connected; **not in paper**). Then run $t$ steps, each adding one vertex with $m$ edges to $m$ different
   existing vertices: preferentially with your `choose_targets`, or uniformly for model A. Return every vertex's final degree in arrival order.
2. `simulate_and_measure(seed=0, t=20000, m=5, m0=5)` grows both models with one `numpy.random.default_rng(seed)` and returns
   `{"gamma", "growth_slope", "max_degree_ba", "max_degree_a"}`.

## Run the tests

```bash
python3.9 -m pytest exercises/03_final_scale_free
```

## Things to think about

- Your `choose_targets` rebuilds probabilities over all vertices each step, which is $O(N)$. It's fine here. How would you make each
  step $O(1)$? (Hint: pick a random *end* of a random edge.)
- Why does a complete-graph start need $m_0 \ge 2$, and why does the model require $m \le m_0$?
- The fitted γ changes a little with `k_min`. Why can't you use `k_min = 1`?
