# 12 · Final: a small Transformer learns to reverse sequences

**Goal:** put every piece together (your model from 09, schedule from 10, loss from 11), train it on a CPU, and
reproduce one qualitative result from the paper at toy scale.

**Read first:** [results](../../concept_graph.md#results-results-and-attention-visualizations),
[encoder_decoder](../../concept_graph.md#encoder_decoder-encoder-decoder-and-autoregressive-generation) · §3 (intro), Figures 3–5
**Builds on:** exercises 08, 09, 10, 11

## The result we reproduce

Figures 3–5 show attention heads that learn meaningful structure without being told to, for example a head following
"making … more difficult". A toy task shows the same effect cleanly. Trained only on pairs
`sequence → reversed sequence`, with no recurrence and no alignment supervision, the model:

1. learns the task, reversing unseen sequences exactly; and
2. develops an **encoder-decoder attention head that looks at exactly the source token it's about to copy**, an
   anti-diagonal alignment.

**Not reproduced:** translation, BLEU, anything at the paper's scale, beam search, checkpoint averaging.

## Compared with the paper

| | Claim | Paper's value | Reference solution at toy scale | The test accepts |
|---|---|---|---|---|
| 1 | A model built only from attention learns a sequence-to-sequence task (§6.1, Table 2) | 27.3 BLEU (base) and 28.4 (big) on WMT14 English-German | 100% of 500 unseen sequences reversed exactly (seed 0, measured 2026-12-31) | `accuracy >= 0.9` on 500 fresh sequences |
| 2 | Attention heads learn to follow structure nobody labeled for them (appendix, Figures 3–5) | qualitative: chosen heads from layer 5 of 6, e.g. one completing "making … more difficult" (Figure 3) | 1.00 (seed 0, measured 2026-12-31) | `alignment >= 0.8` for the best encoder-decoder head |

**What differs from the paper's setup, and why that's acceptable.**
- *The task.* Reversing 8 digits instead of translating sentences, so there is no BLEU to compare: exact-match accuracy
  stands in for "the model learned the task". It says nothing about translation quality, and no number in this table
  should be read against Table 2.
- *Which attention.* Figures 3–5 show encoder **self**-attention. The test looks at **encoder-decoder** attention, because
  reversal has a known right answer there: the source token being copied (the anti-diagonal). What carries over is the
  kind of claim, that a head finds a meaningful alignment from the task alone, and here it can be measured, not just
  illustrated.
- *What "alignment" measures.* The fraction of target positions whose strongest weight, in the best single head, lands on the
  token being copied. The paper gives no such number; its evidence is a handful of pictures.
- *Size.* `d_model=64, h=4, N=2`, 1500 steps of 64 sequences, against `d_model=512, h=8, N=6` and 100,000 steps of about
  25,000 tokens. The toy model is small enough that every piece of the architecture is still doing its job on a CPU.
- *One seed.* The test runs seed 0 only.

## What's provided and what you implement

Provided in `impl.py` (toy task, not from the paper): `make_batch`, `reversal_alignment`, and the constants
`PAD, BOS, FIRST_DIGIT, VOCAB_SIZE, SEQ_LEN`.

You implement:
1. `greedy_decode(model, src, max_len=SEQ_LEN)`: generate one token at a time, starting from `BOS`, each step
   feeding everything generated so far back into the decoder with a causal mask, and taking the most likely next
   token. Return `(batch, max_len)` without the `BOS`.
2. `train_and_evaluate(seed=0, steps=1500, batch_size=64)`: build the model and training loop with the settings in the
   docstring, then evaluate on 500 fresh sequences. Return `{"accuracy", "alignment", "seconds"}`.

Toy settings (**not in paper**): `d_model=64, h=4, d_ff=128, N=2, dropout=0.0`, `warmup_steps=200`, 1500 steps of 64
sequences of length 8.

## Run the tests

```bash
python3.9 -m pytest exercises/12_final_reversal
```

The reference solution takes about 40–60 seconds on a laptop CPU (Intel Mac, PyTorch 2.2). The test limits the
training budget, not the clock: at most 1500 steps of 64 sequences drawn from `make_batch`, plus the 500 for evaluation.
A 20-minute wall-clock guard only catches a run that hangs.

## Things to think about

- In training, the decoder sees `BOS, y_1, …, y_7` all at once. At generation it sees only what it produced. Why do both
  give the same predictions for a well-trained model, and what makes that true?
- Which decoder layer and head would you expect to show the anti-diagonal? Look at `reversal_alignment`, then check.
- Try `warmup_steps=1`. What happens to training?
