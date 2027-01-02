# 13 · Does the softmax really lose its gradients? (stretch, optional)

**Goal:** test the one sentence the paper gives for dividing by $\sqrt{d_k}$: measure how large dot products get, and
what that does to the softmax's gradients, with and without the scaling.

**Why this one is harder:** the paper only says "we suspect" (§3.2.1) and shows no measurement, so there is no equation
to copy. You work out the softmax's derivative yourself, decide what "extremely small gradients" means as a number, and
run the experiment. Skipping it costs nothing: no other exercise builds on it.

**Read first:** [dk_scaling](../../concept_graph.md#dk_scaling-scaling-by-the-square-root-of-d_k) and
[softmax](../../concept_graph.md#softmax-softmax) · §3.2.1 (last paragraph), footnote 4
**Watch:** [why divide by sqrt(d_k)](../../animations/dk_scaling.html)

## The claim

§3.2.1 suspects that for large $d_k$ the dot products "grow large in magnitude", which pushes the softmax into regions
where it has "extremely small gradients", and that dividing by $\sqrt{d_k}$ counteracts this. Footnote 4 gives the
reason for the growth: if the components of $q$ and $k$ are independent with mean 0 and variance 1, then

$$
q \cdot k = \sum_{i=1}^{d_k} q_i k_i
$$

has mean 0 and variance $d_k$. The paper stops there. This exercise checks both halves.

## What to implement

1. `dot_product_variance(d_k, n_samples, generator)`: draw `n_samples` pairs $(q, k)$ with standard normal components
   and return the sample variance of $q \cdot k$ (footnote 4's setting).
2. `softmax_jacobian(scores)`: for one row of scores $z$ of shape `(n,)`, the matrix $J_{ij} = \partial\,\mathrm{softmax}(z)_i / \partial z_j$,
   shape `(n, n)`, written out in closed form (no autograd).
3. `mean_gradient_norm(d_k, scaled, n_keys=16, trials=500, generator=None)`: in each trial draw one query and `n_keys`
   keys with standard normal components, compute the query's scores against every key (divided by $\sqrt{d_k}$ if
   `scaled`), and take the Frobenius norm of the softmax Jacobian at those scores. Return the mean over trials, as a float.

Draw every random number from `generator` (`torch.randn(..., generator=generator)`).

The Frobenius norm of the Jacobian is our stand-in for "the size of the gradient" (**not in paper**, which names no
measure): whatever gradient arrives at the attention weights is multiplied by this matrix on its way back to the scores.

## Run the tests

```bash
python3.9 -m pytest exercises/13_dk_scaling_gradients
```

## Things to think about

- Adding the same constant to every score leaves the softmax unchanged. What does that force on the rows or columns of $J$?
- What is $J$ when all $n$ scores are equal? When one score is far above the rest?
- Your scaled measurement should barely move as $d_k$ goes from 16 to 1024. Why is that the point of the $\sqrt{d_k}$?
- Footnote 4 assumes unit-variance components. Queries and keys in a trained model are learned projections. Which part
  of the argument survives if the variance is some other constant?
- What would dividing by $d_k$ (not its square root) do to the weights at large $d_k$?
