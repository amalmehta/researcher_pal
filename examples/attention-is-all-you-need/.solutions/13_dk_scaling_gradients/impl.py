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
    q = torch.randn(n_samples, d_k, generator=generator)
    k = torch.randn(n_samples, d_k, generator=generator)
    # Each term q_i k_i has mean 0 and variance 1; d_k independent terms add up to variance d_k.
    return (q * k).sum(dim=-1).var().item()


def softmax_jacobian(scores):
    """J[i, j] = d softmax(scores)[i] / d scores[j], in closed form.

    Args:
        scores: (n,) one query's scores against n keys

    Returns:
        (n, n)
    """
    s = torch.softmax(scores, dim=-1)
    # d s_i / d z_j = s_i (delta_ij - s_j): the diagonal holds s_i, and every entry loses s_i s_j.
    # When one s_i is close to 1 both terms cancel and the whole matrix is close to 0.
    return torch.diag(s) - torch.outer(s, s)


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
    total = 0.0
    for _ in range(trials):
        query = torch.randn(d_k, generator=generator)
        keys = torch.randn(n_keys, d_k, generator=generator)
        scores = keys @ query  # (n_keys,): spread grows like sqrt(d_k)
        if scaled:
            scores = scores / math.sqrt(d_k)  # spread back to about 1, whatever d_k is
        total += torch.linalg.norm(softmax_jacobian(scores)).item()
    return total / trials
