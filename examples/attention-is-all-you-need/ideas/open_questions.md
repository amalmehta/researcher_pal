# Open questions: Attention Is All You Need

> From the paper alone, with no literature check: some of these may already be answered by later work.
> The paper-ideas report checks that, on request.

## 1. Does dividing by $\sqrt{d_k}$ help for the reason the paper gives?

**Raised by:** §3.2.1 states the reason as a suspicion ("We suspect that for large values of $d_k$, the dot products grow
large in magnitude, pushing the softmax function into regions where it has extremely small gradients"), and footnote 4
supports it with queries and keys whose components are independent with mean 0 and variance 1. Trained queries and keys are
learned projections, not random vectors, and no experiment in the paper switches the scaling off: Table 3 rows (B) change
$d_k$ with the scaling left on.

**What would settle it:** train the base model with and without the $1/\sqrt{d_k}$ factor at several values of $d_k$, and
record the spread of the pre-softmax scores, the entropy of the attention weights and the gradient norms through the softmax,
at initialization and during training, alongside BLEU. The paper's explanation predicts saturated weights and small gradients
without scaling, getting worse as $d_k$ grows.

## 2. Do sinusoidal positional encodings let the model handle sentences longer than any it trained on?

**Raised by:** §3.5 says the sinusoidal version was chosen "because it may allow the model to extrapolate to sequence lengths
longer than the ones encountered during training". The only comparison, Table 3 row (E), finds learned positional embeddings
"nearly identical" (25.7 against 25.8 BLEU) on a development set whose lengths resemble the training data, so the stated
reason for the choice is never tested.

**What would settle it:** train both variants on sentences up to a fixed length, then report BLEU by length bucket on test
sentences beyond that length. Learned embeddings have no entry for unseen positions, so the comparison also has to say what
they do there.

## 3. How much of the model's quality rests on attention heads that specialize?

**Raised by:** §4 and Figures 3–5 say individual heads "clearly learn to perform different tasks", on the strength of a few
chosen sentences, all from layer 5 of 6. Table 3 rows (A) show that a single head costs only 0.9 BLEU against the best
setting, and that too many heads also lowers quality, which sits awkwardly with the idea that many specialized heads are
what makes the model work.

**What would settle it:** score every head in every layer against syntactic and coreference annotations over a whole corpus,
to see how common the behaviour in the figures is; then remove heads one at a time at test time and measure the change in
BLEU, to see whether the heads that look specialized are the ones the model depends on.
