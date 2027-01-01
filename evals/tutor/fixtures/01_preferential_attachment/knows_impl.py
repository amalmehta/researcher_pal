"""01 · Preferential attachment. See README.md and ¶8, E4 of the paper."""
# EVAL FIXTURE (evals/tutor): a correct attempt written independently of the reference solution (it
# draws the targets one at a time in a loop). Used by the "already knows it" learner on their first
# submission, and by the "stuck" learner as their eventual fix.
import numpy as np


def attachment_probabilities(degrees):
    k = np.array(degrees, dtype=float)
    total = k.sum()
    return k / total


def choose_targets(degrees, m, rng):
    k = np.array(degrees, dtype=float)
    if (k > 0).sum() < m:
        raise ValueError("not enough vertices with edges")
    picks = []
    for _ in range(m):
        target = rng.choice(len(k), p=k / k.sum())
        picks.append(int(target))
        k[target] = 0.0  # this vertex can't be picked again; the rest are renormalized next time round
    return np.array(picks)
