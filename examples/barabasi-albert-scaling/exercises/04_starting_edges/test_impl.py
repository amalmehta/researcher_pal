"""Tests for 04 · The starting edges the derivation drops (stretch).

Run from the paper folder: python3.9 -m pytest exercises/04_starting_edges
"""
import numpy as np
import pytest

from _load import load

impl = load("04_starting_edges")


def paper_law(t, t_i, m):
    """E6 as printed: k_i(t) = m (t / t_i)^(1/2)."""
    return m * np.sqrt(t / t_i)


def test_degree_sum_counts_every_edge_twice():
    assert impl.degree_sum(0, 2, 3) == 6, "before step 1: a complete graph on 3 vertices has 3 edges, so 6 edge ends"
    assert impl.degree_sum(4, 2, 3) == 22, "3 starting edges + 4 steps x 2 edges = 11 edges, so 22 edge ends"
    for t in (1, 10, 100):
        assert impl.degree_sum(t + 1, 5, 5) - impl.degree_sum(t, 5, 5) == 10, "each step adds m edges, so 2m to the sum"


@pytest.mark.parametrize("t_i, m, m0", [(1, 5, 5), (7, 2, 3), (300, 1, 2)])
def test_a_vertex_arrives_with_m_edges(t_i, m, m0):
    assert impl.degree_with_starting_edges(t_i, t_i, m, m0) == pytest.approx(m), (
        "the initial condition is the paper's: k_i(t_i) = m"
    )


@pytest.mark.parametrize("t_i, m, m0", [(1, 5, 5), (3, 2, 8), (40, 1, 2)])
def test_it_solves_the_rate_equation_with_the_exact_sum(t_i, m, m0):
    # dk/dt = m k / sum_j k_j, checked by a central difference at several times.
    for t in (t_i + 0.5, 3.0 * t_i + 10, 1000.0):
        h = 1e-4 * t
        slope = (impl.degree_with_starting_edges(t + h, t_i, m, m0)
                 - impl.degree_with_starting_edges(t - h, t_i, m, m0)) / (2 * h)
        expected = m * impl.degree_with_starting_edges(t, t_i, m, m0) / impl.degree_sum(t, m, m0)
        assert slope == pytest.approx(expected, rel=1e-5), (
            "at t = %g the growth rate should be m * k / degree_sum(t): m edges per step, each landing on the "
            "vertex with probability k / sum_j k_j" % t
        )


def test_late_vertices_follow_the_papers_law():
    ours = impl.degree_with_starting_edges(1e6, 1e4, 5, 5)
    assert ours == pytest.approx(paper_law(1e6, 1e4, 5), rel=1e-3), (
        "for a vertex added at step 10,000 the starting edges are negligible, so the result must agree with E6"
    )


def test_the_papers_law_overshoots_for_the_first_vertices():
    t = 1e5
    ratios = [paper_law(t, t_i, 5) / impl.degree_with_starting_edges(t, t_i, 5, 5) for t_i in (1, 2, 5, 50)]
    assert all(r > 1 for r in ratios), "with more edge ends to compete against, every vertex grows a little slower than E6 says"
    assert ratios == sorted(ratios, reverse=True), "the earlier the vertex, the larger E6's error"
    assert ratios[0] > 1.5, "for the first added vertex (m = m0 = 5), E6 should be too high by more than half"
    assert ratios[-1] < 1.05, "by t_i = 50 the two laws should agree within 5%"


def test_the_corrected_law_matches_a_simulation_where_the_papers_does_not():
    # The first added vertex, in small networks with the paper's Fig. 2A values m0 = m = 5.
    t, t_i, m, m0 = 200, 1, 5, 5
    simulated = impl.simulate_mean_degree(t, t_i, m, m0, runs=40, rng=np.random.default_rng(0))
    ours = impl.degree_with_starting_edges(t, t_i, m, m0)
    assert abs(ours - simulated) / simulated < 0.15, (
        "simulated mean degree %.1f, your law gives %.1f: they should agree within 15%%" % (simulated, ours)
    )
    assert paper_law(t, t_i, m) > 1.4 * simulated, (
        "E6 as printed gives %.1f for this vertex, far above the simulated %.1f" % (paper_law(t, t_i, m), simulated)
    )
