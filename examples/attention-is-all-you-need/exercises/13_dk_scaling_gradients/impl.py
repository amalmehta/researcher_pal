"""13 · Does the softmax really lose its gradients? (stretch). See README.md and §3.2.1, footnote 4 of the paper."""
import math

import torch


def dot_product_variance(d_k, n_samples, generator):
    """Sample variance of q . k over n_samples pairs of vectors with standard normal components.

    Args:
        d_k: dimension of each query and key
        n_samples: number of (q, k) pairs
        generator: torch.Generator, the only source of randomness

    Returns:
        float; footnote 4 says it should be close to d_k
    """
    raise NotImplementedError("TODO: draw the pairs, take the dot products, return their variance")


def softmax_jacobian(scores):
    """J[i, j] = d softmax(scores)[i] / d scores[j], in closed form.

    Args:
        scores: (n,) one query's scores against n keys

    Returns:
        (n, n)
    """
    raise NotImplementedError("TODO: differentiate the softmax by hand and build the matrix")


def mean_gradient_norm(d_k, scaled, n_keys=16, trials=500, generator=None):
    """Mean Frobenius norm of the softmax Jacobian at the scores of one random query against n_keys random keys.

    Args:
        d_k: dimension of the query and the keys (standard normal components)
        scaled: divide the scores by sqrt(d_k), as in Eq. (1), or leave them raw
        n_keys: keys per trial
        trials: number of independent (query, keys) draws
        generator: torch.Generator, the only source of randomness

    Returns:
        float
    """
    raise NotImplementedError("TODO: scores -> (optional) scaling -> softmax_jacobian -> Frobenius norm -> mean")
