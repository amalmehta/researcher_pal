"""Tests for 13 · Does the softmax really lose its gradients? (stretch).

Run from the paper folder: python3.9 -m pytest exercises/13_dk_scaling_gradients
"""
import math

import pytest
import torch

from _load import load

impl = load("13_dk_scaling_gradients")


@pytest.mark.parametrize("d_k", [4, 64, 1024])
def test_dot_product_variance_grows_like_d_k(d_k):
    variance = impl.dot_product_variance(d_k, 20000, torch.Generator().manual_seed(0))
    assert variance == pytest.approx(d_k, rel=0.1), (
        "footnote 4: with independent unit-variance components, q . k has variance d_k = %d (got %.1f)" % (d_k, variance)
    )


def test_jacobian_of_equal_scores_by_hand():
    # Four equal scores: every weight is 1/4, so J = I/4 - 1/16. Its Frobenius norm is sqrt(3)/4.
    jacobian = impl.softmax_jacobian(torch.zeros(4))
    assert jacobian.shape == (4, 4), "one row per output weight, one column per input score"
    torch.testing.assert_close(jacobian, torch.eye(4) / 4 - torch.full((4, 4), 1 / 16))
    assert torch.linalg.norm(jacobian).item() == pytest.approx(math.sqrt(3) / 4)


def test_jacobian_matches_autograd():
    torch.manual_seed(0)
    scores = torch.randn(6, dtype=torch.float64)
    expected = torch.autograd.functional.jacobian(lambda z: torch.softmax(z, dim=-1), scores)
    torch.testing.assert_close(impl.softmax_jacobian(scores), expected, msg="J[i, j] should be d softmax_i / d score_j")


def test_jacobian_rows_and_columns_sum_to_zero():
    torch.manual_seed(1)
    jacobian = impl.softmax_jacobian(torch.randn(5, dtype=torch.float64))
    zeros = torch.zeros(5, dtype=torch.float64)
    torch.testing.assert_close(jacobian.sum(dim=1), zeros, atol=1e-12, rtol=0,
                               msg="adding a constant to every score changes nothing, so each row sums to 0")
    torch.testing.assert_close(jacobian.sum(dim=0), zeros, atol=1e-12, rtol=0,
                               msg="the weights always sum to 1, so each column sums to 0")


def test_a_saturated_softmax_has_almost_no_gradient():
    jacobian = impl.softmax_jacobian(torch.tensor([30.0, 0.0, 0.0, 0.0]))
    assert torch.linalg.norm(jacobian).item() < 1e-10, "one score far above the rest: the output is one-hot and stops responding"


def test_without_scaling_the_gradient_shrinks_as_d_k_grows():
    generator = torch.Generator().manual_seed(0)
    small = impl.mean_gradient_norm(4, scaled=False, generator=generator)
    large = impl.mean_gradient_norm(1024, scaled=False, generator=generator)
    assert isinstance(large, float), "return a Python float"
    assert large < small / 3, (
        "raw dot products at d_k = 1024 should saturate the softmax: mean gradient norm %.3f, against %.3f at d_k = 4"
        % (large, small)
    )


def test_with_scaling_the_gradient_does_not_depend_on_d_k():
    generator = torch.Generator().manual_seed(0)
    norms = [impl.mean_gradient_norm(d_k, scaled=True, generator=generator) for d_k in (16, 64, 256, 1024)]
    assert max(norms) < 1.15 * min(norms), (
        "dividing by sqrt(d_k) should keep the scores' spread, and so the gradient, the same at every d_k; got %s"
        % ", ".join("%.3f" % n for n in norms)
    )
    unscaled = impl.mean_gradient_norm(1024, scaled=False, generator=generator)
    assert norms[-1] > 3 * unscaled, "at d_k = 1024 the scaled scores should leave far more gradient than the raw ones"
