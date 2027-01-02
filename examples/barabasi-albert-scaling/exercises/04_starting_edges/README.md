# 04 · The starting edges the derivation drops (stretch, optional)

**Goal:** redo the paper's degree-growth law without its approximation $\sum_j k_j \approx 2mt$, and find out which
vertices the printed law gets wrong.

**Why this one is harder:** the paper writes $\partial k_i/\partial t = k_i/2t$ with no intermediate step (¶10, E6), so
you have to rebuild the rate equation with the exact degree sum, solve it yourself, and then judge the result against a
simulation at small $t_i$, where the approximation fails. Skipping it costs nothing: no other exercise builds on it.

**Read first:** [degree_growth_law](../../concept_graph.md#degree_growth_law-degree-growth-law),
[ba_model](../../concept_graph.md#ba_model-the-growth-and-preferential-attachment-model) · ¶8, ¶10, E6
**Watch:** [rich get richer](../../animations/degree_growth_law.html)
**Builds on:** your `choose_targets` from exercise 01 (the provided simulator uses it) and your derivation in 02
**Stack:** Python + NumPy

## The gap

In exercise 02 you used $\sum_j k_j \approx 2mt$. That counts the $mt$ edges added so far and ignores the edges the
$m_0$ starting vertices had before step 1. The paper never says what those edges are (**not in paper**); as in
exercise 03, take the start to be a complete graph on $m_0$ vertices.

E6 then says the vertex added at step $t_i$ has degree $m\,(t/t_i)^{1/2}$ after $t$ steps. For a late vertex the ignored
edges are a rounding error. For the first few vertices they are not.

## What to implement

1. `degree_sum(t, m, m0)`: the **exact** $\sum_j k_j$ after $t$ steps, starting edges included.
2. `degree_with_starting_edges(t, t_i, m, m0)`: the solution of

$$
\frac{\partial k_i}{\partial t} = m\,\Pi(k_i) = \frac{m\,k_i}{\sum_j k_j}
$$

   with your exact sum in place of $2mt$, and the same initial condition as the paper, $k_i(t_i) = m$.

| Argument | Type | Meaning |
|---|---|---|
| `t` | int or float, `t >= t_i` | time steps so far (= vertices added) |
| `t_i` | int or float, `>= 1` | the step at which vertex $i$ was added |
| `m` | int | edges per new vertex |
| `m0` | int, `>= 2` | starting vertices, joined as a complete graph |
| returns | float (or array, if `t` is an array) | the mean-field degree $k_i(t)$ |

Provided in `impl.py`: `simulate_mean_degree(t, t_i, m, m0, runs, rng)` grows the network `runs` times with your
`choose_targets` and returns the average degree, after `t` steps, of the vertex added at step `t_i`.

## Run the tests

```bash
python3.9 -m pytest exercises/04_starting_edges
```

The simulation test takes a few seconds.

## Things to think about

- Your result should turn into E6 when the starting edges are negligible. For which $t_i$ is that, in terms of $m$ and $m_0$?
- As $t \to \infty$, does E6's error for the first added vertex shrink, grow, or settle at a constant factor?
- Carry your $k_i(t)$ through steps (b) and (c) of exercise 02. Does the exponent $\gamma = 3$ survive? What about the prefactor?
- The tests never compare your formula with a written-out answer. What do they check instead, and why is that enough to pin it down?
