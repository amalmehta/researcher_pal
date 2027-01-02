#!/usr/bin/env bash
# Every check this repo can run, in one place. CI runs exactly this script, so a green run here means
# a green run there.
#
#   tools/checks.sh          # everything the installed tools allow
#   tools/checks.sh --quick  # skip the paper compile, the PyTorch exercises and the Mac app
#
# PY overrides the interpreter (default python3.9 locally, python3 in CI).
set -uo pipefail
cd "$(dirname "$0")/.."

PY=${PY:-$(command -v python3.9 >/dev/null 2>&1 && echo python3.9 || echo python3)}
QUICK=${1:-}
FAILED=()

step() {  # step <name> <command...>
  local name=$1; shift
  echo ""
  echo "=== $name"
  if "$@"; then echo "--- $name: OK"; else echo "--- $name: FAILED"; FAILED+=("$name"); fi
}

step "unit tests (skill scripts)" "$PY" -m pytest

step "ideas reports" "$PY" skills/paper-ideas/scripts/check_ideas.py \
  examples/paper-toy-transformer-ablation/paper/ideas/ideas.md \
  examples/barabasi-albert-scaling/ideas/ideas.md

step "static site builds" "$PY" site/build_site.py

# The learning examples: concept graph, animations (run headless) and exercises (stubs fail, solutions pass).
LEARN=skills/researcher-pal/scripts/check_learning.py
step "Barabasi-Albert learning material" "$PY" $LEARN examples/barabasi-albert-scaling --python "$PY"
if [ "$QUICK" != "--quick" ] && "$PY" -c "import torch" >/dev/null 2>&1; then
  step "Attention learning material" "$PY" $LEARN examples/attention-is-all-you-need --python "$PY"
else
  step "Attention learning material (PyTorch exercises skipped)" "$PY" $LEARN examples/attention-is-all-you-need --no-tests
fi

step "example knowledge graph" "$PY" skills/researcher-pal/scripts/knowledge_graph.py check --graph examples/knowledge_graph.md

# The deterministic base of a two-paper comparison, on the two examples (prints the shared and unshared topics).
step "compare the two example papers" bash -c "'$PY' skills/researcher-pal/scripts/compare_papers.py \
  examples/attention-is-all-you-need examples/barabasi-albert-scaling --json > /dev/null"

# Venue profiles: offline only (ages from the headers). It reports old profiles and exits 0; it fails on a crash.
step "venue profile headers" "$PY" skills/paper-writer/scripts/check_venues.py

# The tutor evaluation's harness, without a model call (a real run costs money and is started by hand).
step "tutor evaluation (dry run)" bash -c "'$PY' evals/tutor/run_tutor_eval.py --dry-run > /dev/null"

# The Mac app: compile it and run its unit tests (stream parser, CLI options, slugs, citations, review schedule).
if [ "$QUICK" != "--quick" ] && [ "$(uname)" = "Darwin" ] && command -v swift >/dev/null 2>&1; then
  step "Mac app builds and its tests pass" bash -c "set -o pipefail; cd app && swift test 2>&1 | tail -4"
else
  echo ""; echo "=== Mac app: skipped (quick run, not macOS, or no Swift)"
fi

if [ "$QUICK" != "--quick" ]; then

  TECTONIC=$(command -v tectonic || echo "$HOME/.local/bin/tectonic")
  if [ -x "$TECTONIC" ]; then
    # Compile into a scratch folder: the PDFs, logs and compile.out in the paper folders are committed
    # results, and a check must not rewrite them.
    BUILD=$(mktemp -d)
    trap 'rm -rf "$BUILD"' EXIT
    for venue in neurips2026 iclr2027; do
      dir="examples/paper-toy-transformer-ablation/paper/$venue"
      mkdir -p "$BUILD/$venue"
      step "$venue compiles" bash -c "cd '$dir' && '$TECTONIC' -Z search-path=template main.tex --keep-logs \
        --keep-intermediates --outdir '$BUILD/$venue' > '$BUILD/$venue/compile.out' 2>&1 \
        || { tail -20 '$BUILD/$venue/compile.out'; false; }"
      step "$venue checks (figures and values match the data)" "$PY" skills/paper-writer/scripts/check_paper.py \
        "$dir" --build-dir "$BUILD/$venue" --page-limit 4 --anonymous --regenerate --python "$PY"
    done
  else
    echo ""; echo "=== paper compile: skipped (no tectonic)"
  fi
fi

echo ""
if [ ${#FAILED[@]} -eq 0 ]; then
  echo "ALL CHECKS PASSED"
  exit 0
fi
printf 'FAILED: %s\n' "${FAILED[*]}"
exit 1
