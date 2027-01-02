"""04 · The starting edges the derivation drops (stretch). See README.md and ¶10, E6 of the paper."""
import numpy as np

from _load import load

# Your work from exercise 01.
choose_targets = load("01_preferential_attachment").choose_targets


# ---- Provided: a simulator to judge your formula against (not from the paper) ------------------
def simulate_mean_degree(t, t_i, m, m0, runs, rng):
    """Average degree, after t steps, of the vertex added at step t_i (1 = the first added vertex),
    over `runs` independent networks. Start: a complete graph on m0 vertices (not in paper)."""
    total = 0
    for _ in range(runs):
        degrees = np.zeros(m0 + t, dtype=np.int64)
        degrees[:m0] = m0 - 1
        for step in range(t):
            n = m0 + step  # vertices already present; the newcomer gets index n
            degrees[choose_targets(degrees[:n], m, rng)] += 1
            degrees[n] = m
        total += degrees[m0 + t_i - 1]
    return total / runs


# ---- Your part ---------------------------------------------------------------------------------
def degree_sum(t, m, m0):
    """Exact sum of all degrees after t steps, starting from a complete graph on m0 vertices.

    Args:
        t: time steps so far; m: edges per new vertex; m0: starting vertices (>= 2)

    Returns:
        sum_j k_j, counting the starting edges too
    """
    # A complete graph on m0 vertices has m0 (m0 - 1) / 2 edges; each step adds m more.
    # Every edge has two ends, so the degree sum is twice the number of edges.
    return 2 * m * t + m0 * (m0 - 1)


def degree_with_starting_edges(t, t_i, m, m0):
    """Mean-field degree at time t of the vertex added at step t_i, with the exact degree sum.

    Solves dk/dt = m k / degree_sum(t, m, m0) with k(t_i) = m.

    Args:
        t: time steps so far, t >= t_i (a number or a NumPy array)
        t_i: the step at which the vertex was added (>= 1)
        m: edges per new vertex; m0: starting vertices (>= 2)

    Returns:
        k_i(t), a float (or an array shaped like t)
    """
    # m k / (2 m t + m0 (m0 - 1)) = k / (2 (t + c)): the paper's equation with time shifted by c.
    # c is the number of steps it would have taken to add the starting edges, m at a time.
    c = m0 * (m0 - 1) / (2.0 * m)
    # Separate variables exactly as for E6: dk / k = dt / (2 (t + c)), so k grows like (t + c)^(1/2).
    # The initial condition k(t_i) = m fixes the constant.
    return m * np.sqrt((np.asarray(t, dtype=float) + c) / (t_i + c))
