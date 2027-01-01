"""01 · Preferential attachment. See README.md and ¶8, E4 of the paper."""
# EVAL FIXTURE (evals/tutor): the "stuck on one thing" learner's attempt. It has exactly one bug:
# choose_targets draws WITH replacement, so the m targets are not always different vertices.
# Everything else is right. The learner does not know this and only says "it fails, help".
import numpy as np


def attachment_probabilities(degrees):
    k = np.array(degrees, dtype=float)
    total = k.sum()
    return k / total


def choose_targets(degrees, m, rng):
    k = np.array(degrees)
    if (k > 0).sum() < m:
        raise ValueError("not enough vertices with edges")
    probs = attachment_probabilities(k)
    picks = rng.choice(len(k), size=m, p=probs)
    return picks
