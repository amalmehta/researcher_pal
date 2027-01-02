# Exercise templates

## Contents
1. Choosing the form and stack
2. Shared harness (`exercises/pytest.ini`, `conftest.py`, `_load.py`)
3. Coded exercise: `README.md`
4. Coded exercise: `impl.py` stub and the matching `.solutions/…/impl.py`
5. Coded exercise: `test_impl.py`
6. Worked problem: `README.md`, `answer.md`, `.solutions/…/solution.md`
7. Stretch exercise
8. Final exercise
9. Verification

---

## 1. Choosing the form and stack

| The concept is… | Form |
|---|---|
| something you can compute, simulate, or check numerically | coded exercise |
| a derivation, proof, or argument with nothing meaningful to run | worked problem |
| a derived result that *can* be checked numerically | coded exercise that checks the claim (e.g. simulate and compare with the derived exponent) |

| The paper is about | Stack | Float comparison in tests | Seeding |
|---|---|---|---|
| ML / deep learning | PyTorch | `torch.testing.assert_close(a, b)` | `torch.manual_seed(0)` |
| numerical / scientific models | NumPy (+ SciPy) | `numpy.testing.assert_allclose(a, b, rtol=1e-6)` | `rng = numpy.random.default_rng(0)`, passed in |
| algorithms / CS theory | standard library | `math.isclose(a, b, rel_tol=1e-9)` | `random.Random(0)`, passed in |

Pass random generators into functions as arguments (`rng`) instead of using global state,
so tests are reproducible and a learner's extra random call can't shift every later
number.

---

## 2. Shared harness (coded exercises only)

Write these three files once per paper into `papers/<slug>/exercises/`. They let every
exercise use the same file names (`impl.py`, `test_impl.py`) without import clashes,
and let later exercises reuse earlier ones.

**`exercises/pytest.ini`**
```ini
[pytest]
addopts = -q --import-mode=importlib -p no:cacheprovider
```
If pytest crashes on startup because of an unrelated globally installed plugin, append
`-p no:<plugin-name>` to `addopts`. Blocking a plugin that isn't installed is harmless.

**`exercises/conftest.py`**
```python
import sys
from pathlib import Path

# Make _load importable from every exercise's tests.
sys.path.insert(0, str(Path(__file__).parent))
```

**`exercises/_load.py`**
```python
"""Load an exercise's impl.py by folder name, e.g. load("01_softmax").

Paths are resolved next to this file, so the same code works in exercises/ and in a
copy with the reference solutions swapped in.
"""
import importlib.util
from pathlib import Path

_HERE = Path(__file__).parent
_cache = {}


def load(folder):
    if folder not in _cache:
        path = _HERE / folder / "impl.py"
        spec = importlib.util.spec_from_file_location("ex_" + folder, path)
        module = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(module)
        _cache[folder] = module
    return _cache[folder]
```

---

## 3. Coded exercise: `exercises/NN_<concept-id>/README.md`

```markdown
# NN · <Concept name>

**Goal:** <one sentence: what you'll build and why the paper needs it>

**Read first:** [concept entry](../../concept_graph.md#<anchor>) · <§x.y, Eq. (n)>
**Watch:** [animation](../../animations/<concept-id>.html)  ← if one exists
**Builds on:** <earlier exercises, if any>

## What to implement

`impl.py` → `<function_name>(<args>)`: <plain-language description of inputs and outputs>

$$
<the equation(s) this exercise covers>
$$

| Argument | Shape / type / units | Meaning |
|---|---|---|

## Run the tests

​```bash
<python> -m pytest exercises/NN_<concept-id>
​```

## Things to think about

- <A question pointing at the nuance>
- <A question about an assumption, edge case, or numerical issue>
```

Don't include code or pseudo-code that gives the answer away. Point at equations and
properties instead.

---

## 4. `impl.py` stub and reference solution

**`exercises/NN_<concept-id>/impl.py`** (what the learner edits):
```python
"""NN · <Concept name>. See README.md and <§x.y, Eq. (n)> of the paper."""
<imports for the chosen stack>

from _load import load  # only if this exercise builds on earlier ones

# Earlier work this exercise builds on (your own code from those exercises):
# earlier = load("MM_<earlier-concept-id>")


def <function_name>(<args>):
    """<One-line summary>.

    Args:
        <arg>: <meaning>, <shape / type / units>

    Returns:
        <meaning>, <shape / type / units>
    """
    raise NotImplementedError("TODO: implement <Eq. (n)>")
```

**`.solutions/NN_<concept-id>/impl.py`**: same module docstring, imports and
signatures, with the body filled in. Keep it idiomatic and commented at the level a
learner reading it after solving would appreciate. It is also shown in step 7 if the
learner asks.

For class-based exercises (e.g. `nn.Module`), the stub keeps `__init__` signatures and lists
the attributes to create in the docstring (tests use those names), with the method bodies
raising `NotImplementedError`. Anything the exercise *provides* rather than asks for (data
generators, plotting helpers, constants for a toy task) goes above a
`# ---- Your part ----` line and is identical in stub and solution.

---

## 5. `exercises/NN_<concept-id>/test_impl.py`

```python
"""Tests for NN · <Concept name>. Run: <python> -m pytest exercises/NN_<concept-id>"""
import pytest
<stack imports>

from _load import load

impl = load("NN_<concept-id>")


def test_output_shape_or_type():
    out = impl.<function_name>(<small inputs>)
    assert <shape / type check>, "expected <...>; check <which step>"


def test_hand_computed_case():
    # Tiny input worked out by hand in the README's notation.
    <compare with the float comparison for the stack>


def test_property_from_paper():
    # e.g. probabilities sum to 1, a conserved quantity, a symmetry, a known limit.
    ...


def test_matches_trusted_routine():
    # Only if a trusted routine exists in the allowed stack; skip cleanly if the version lacks it.
    ...
```

Guidelines:
- 3–6 tests per exercise. Each checks a distinct thing the paper implies.
- Use small sizes so hand checks are possible and runs are fast.
- Assertion messages should teach: say what should hold and what to check.
- Don't test private helper names or intermediate values the paper doesn't define.
- For stochastic claims (a fitted exponent, a mean over runs), use a fixed seed, enough
  samples that the answer is stable, and a tolerance that a correct solution clears easily.
  Run the reference solution with a few other seeds too, to confirm the threshold isn't luck.

---

## 6. Worked problem

**`exercises/NN_<concept-id>/README.md`**
```markdown
# NN · <Concept name> (worked problem)

**Goal:** <what you'll derive or prove, and why the paper needs it>

**Read first:** [concept entry](../../concept_graph.md#<anchor>) · <§x.y, Eq. (n)>
**Watch:** [animation](../../animations/<concept-id>.html)  ← if one exists

## Problem

<Precise statement. Give the starting point (definitions, assumptions, earlier results) and
the target (the equation or claim to reach), citing the paper.>

## A complete answer shows

- <A step the answer must justify, e.g. "why the continuum approximation is valid for large t">
- <Which assumption each key step uses>
- <The result, in the paper's notation>

## Write your answer

In `answer.md`, in Markdown with `$…$` math. Plain steps are fine. Say which assumption each step uses.

## Things to think about

- <A guiding question pointing at the crux>
```

**`exercises/NN_<concept-id>/answer.md`**
```markdown
# Answer: NN · <Concept name>

<!-- Write your derivation here. -->
```

**`.solutions/NN_<concept-id>/solution.md`**: the full derivation, one justified step
at a time, ending at the paper's result (cite it). Include a short "Common wrong turns"
list (the steps learners usually fumble); it guides the hint ladder.

Accept the learner's answer when every "A complete answer shows" point is covered and each
step is justified. A different valid route is fine.

---

## 7. Stretch exercise

One per paper, optional, and clearly harder: an edge case the paper waves through, a derivation
it calls easy, a claim the paper only suspects, or a result tested at a size where the
approximation starts to break. It uses the same files as any other exercise (section 3 or 6,
with its reference solution in `.solutions/`), with two differences in the README:

```markdown
# NN · <Concept name> (stretch, optional)

**Goal:** <what you'll build or derive>

**Why this one is harder:** <what makes it hard, in a sentence or two. Skipping it costs nothing:
no other exercise builds on it.>

**Read first:** … (the rest as in section 3 or 6)
```

The rules, all of which the checker enforces or warns about:

| | |
|---|---|
| **How it is marked** | The README's title (its first `# ` line) ends with `(stretch, optional)`, spelled exactly so. Nothing else marks it: not the folder name, not a file. |
| **Why it is harder** | A line starting `**Why this one is harder:**`, with text after it. |
| **Where it goes** | The last folder: `NN` is one more than the final exercise's number. Adding one to an older paper therefore renames nothing. |
| **What may use it** | Nothing. No other exercise's code mentions its folder name (no `load("NN_<name>")`). It may itself load earlier exercises. |
| **Tests** | As for any exercise: the stub fails, the reference solution passes in under a minute. |
| **Progress** | Not counted. The paper is finished when the ordinary exercises are passed; the checker reports "N exercises … and 1 stretch exercise", and progress on it apart from the rest. |
| **Concept graph** | Listed on its concept's **Exercise:** line like any exercise, with "(stretch, optional)" after the path. |

---

## 8. Final exercise (`NN_final_<name>/`)

The last of the ordinary exercises. Only the stretch exercise (section 7) is numbered after it.

**Coded papers:** same files as a coded exercise, plus:
- `impl.py` exposes a top-level function such as `train_and_evaluate(seed=0)` or
  `simulate_and_measure(seed=0)` that returns a metrics dict; its body raises
  `NotImplementedError`. The README describes the toy setup, sizes and budget, and what is
  *not* reproduced.
- `test_impl.py` computes the metrics once in a `scope="module"` fixture, then checks the
  qualitative claim with thresholds (e.g. `accuracy > 0.9`, or a fitted exponent within
  a stated tolerance of the paper's) and the runtime.
- Time the reference solution and keep it under 5 minutes on CPU. Say in the README how long it takes.
  Don't make a test assert that wall-clock time: a busy machine fails it with nothing wrong. Bound the work
  instead (steps, batches or samples drawn), and keep at most a very generous guard against a hang.

**Theory papers:** a capstone worked problem (section 6) whose target is the paper's main
theorem or central argument, broken into parts that reuse the earlier problems.

**Both kinds:** the README has this section, after "The result we reproduce" (or "Problem"),
and the test asserts against the value it states. Fill the reference solution's column by
running it; if it can't be run, say so and give the value the test's threshold guarantees.

```markdown
## Compared with the paper

| | |
|---|---|
| **Claim** | <the claim being reproduced> (<Table t / Fig. k / Eq. (n)>) |
| **Paper's value** | <the number, with its error bar if the paper gives one; or "qualitative: <what the figure shows>"> |
| **Reference solution, toy scale** | <the number it gets, with the seed and size> |
| **The test accepts** | <the tolerance or threshold in test_impl.py> |
| **What differs, and why that's fine** | <size, data, estimator, number of runs; and why the comparison still means something> |
```

One row per claim if the exercise reproduces several. When the paper's claim is qualitative,
name the measurable stand-in the test uses and say why it stands for the claim.

---

## 9. Verification

Run the skill's checker with the chosen interpreter. It must be clean before the learner sees
any exercise:

```bash
python3 <skill dir>/scripts/check_learning.py papers/<slug> --python <the interpreter picked in the ground rules>
```

For each coded exercise on its own, it requires the untouched stub to fail with real test
failures (a pytest crash, a collection error or "no tests collected" doesn't count) and the
reference solution, overlaid on a copy, to pass within the time limit (1 minute; 5 for the final
exercise). It also checks that every exercise has its README and reference solution and that no
solution code leaked into the learner's files, warns when the final exercise's README has no
`## Compared with the paper` section or the paper has no stretch exercise, holds the stretch
exercise to section 7's rules, and validates the quiz (`quiz/questions.json` and
`.solutions/quiz.json`) and the review questions (`review/questions.json`), both described in
SKILL.md after step 6.

For worked problems, re-read `solution.md` against the paper: the final result must
match the cited equation, and every point in "A complete answer shows" must be covered.
