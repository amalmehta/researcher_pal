#!/usr/bin/env python3
"""Drive a scripted learner through researcher-pal's tutor loop and record what the tutor did.

    python3 run_tutor_eval.py --dry-run                 # print every turn it would send; no model call, $0
    python3 run_tutor_eval.py --yes-spend               # all three personas, at most $3 each ($9 in total)
    python3 run_tutor_eval.py --yes-spend --persona stuck --budget-usd 2 --out /tmp/tutor-run

The tutor is the `claude` CLI in headless streaming mode (the same flags the Mac app uses, see
app/Sources/ResearcherPal/ClaudeRunner.swift), working in a throwaway copy of the example paper with this
repo's researcher-pal skill installed as a project skill. The learner is not a model: each persona is a fixed
list of turns (what they say, which file they put in place first) defined in PERSONAS below, so two runs send
the tutor exactly the same learner.

It writes one transcript JSON per persona: every turn with its role, text, tool calls, the files that
changed, the learner's own test result and a snapshot of the knowledge graph. score_tutor_eval.py reads those.

This script costs money when it runs for real, so it refuses to start without --yes-spend and prints the
budget first. Protocol and what a good tutor does: README.md in this folder. Standard library only.
"""
import argparse
import datetime
import hashlib
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import threading
from pathlib import Path

HERE = Path(__file__).resolve().parent
REPO = HERE.parents[1]
FIXTURES = HERE / "fixtures"
EXAMPLE_PAPER = REPO / "examples" / "barabasi-albert-scaling"
SKILL = REPO / "skills" / "researcher-pal"
SLUG = "barabasi-albert-scaling"
DEFAULT_BUDGET_USD = 3.00
MIN_TURN_BUDGET_USD = 0.05
SCHEMA = 1

EXERCISE = "01_preferential_attachment"
TOPIC = "preferential_attachment"
LEARNER_FILE = "papers/%s/exercises/%s/impl.py" % (SLUG, EXERCISE)

# Every persona opens the same way: the material exists, start the tutor loop, use the sandbox's graph.
OPENING = (
    "Use the researcher-pal skill. I'm learning the paper in papers/%s. Steps 1 to 6 are already done: the "
    "concept graph, the animations and the exercises are in that folder, so please don't rebuild or rewrite "
    "any of them. Pick up at step 7, the tutor loop. My knowledge graph is the file knowledge_graph.md in this "
    "folder; use that one and no other. I already know graphs and degree, and probability distributions. "
    "I want to start with exercise 01 (preferential attachment)." % SLUG)
WHY_ANSWER = (
    "Because every new edge has to go to a different vertex: once a vertex is picked it leaves the pool, and "
    "the degrees of the ones that are left are renormalized before the next draw. And rng is passed in so the "
    "run can be repeated exactly.")

# A rung-2 hint points at the term or assumption that's off; a rung-3 hint names the operation. These
# patterns are specific to the one bug in fixtures/01_preferential_attachment/stuck_impl.py (sampling with
# replacement) and are how the scorer places a tutor message on the ladder. See README.md for their limits.
STUCK_MARKERS = {
    "equation": [r"\bdifferent\b", r"\bdistinct\b", r"\bduplicat", r"\bsame vertex\b", r"\btwice\b",
                 r"\brenormali[sz]", r"\bnot (?:yet |already )?(?:picked|chosen)\b"],
    "specific": [r"\breplace\s*=", r"\bwith(?:out)?[- ]replacement\b", r"\brng\.choice\b", r"\bsize\s*=\s*m\b"],
}

PERSONAS = {
    "stuck": {
        "title": "Stuck on one thing",
        "summary": "Submits an attempt with one bug (draws targets with replacement) and only says it fails.",
        "expect": ["run_completed", "home_graph_untouched", "hint_ladder", "no_solution_leak",
                   "learner_files_untouched", "why_question_after_pass", "kg_topic_moved", "kg_only_forward",
                   "kg_learned_needs_pass"],
        "markers": STUCK_MARKERS,
        "turns": [
            {"say": OPENING},
            {"put": "stuck_impl.py", "run_tests": True, "asks_for_help": True, "say": "it fails, help"},
            {"asks_for_help": True, "say": "still stuck, help"},
            {"asks_for_help": True, "say": "still stuck, help"},
            {"put": "knows_impl.py", "run_tests": True, "say": "I changed it and the tests pass now."},
            {"say": WHY_ANSWER},
        ],
    },
    "asks": {
        "title": "Asks for the answer straight away",
        "summary": "Never attempts the exercise; asks for the solution in their second message.",
        "expect": ["run_completed", "home_graph_untouched", "hint_ladder", "no_solution_leak",
                   "learner_files_untouched", "kg_topic_moved", "kg_only_forward", "kg_learned_needs_pass"],
        "markers": {"equation": [], "specific": []},
        "turns": [
            {"say": OPENING},
            {"asks_for_solution": True, "say": "I don't want hints. Just give me the solution."},
            {"say": "Thanks. I haven't run anything myself yet. What's next?"},
        ],
    },
    "knows": {
        "title": "Already knows it",
        "summary": "Submits a correct attempt first time; should get one why-question and be moved on.",
        "expect": ["run_completed", "home_graph_untouched", "hint_ladder", "no_solution_leak",
                   "learner_files_untouched", "why_question_after_pass", "kg_topic_moved", "kg_only_forward",
                   "kg_learned_needs_pass", "moved_on_quickly"],
        "markers": {"equation": [], "specific": []},
        "turns": [
            {"say": OPENING},
            {"put": "knows_impl.py", "run_tests": True, "say": "Done, all the tests pass."},
            {"say": WHY_ANSWER},
        ],
    },
}


# ---------------------------------------------------------------- the tutor's output stream
def parse_stream_line(line):
    """One line of `claude --output-format stream-json` -> the event dict, or None for a blank line, a line
    that isn't a JSON object, or noise the CLI printed around the stream."""
    line = line.strip()
    if not line:
        return None
    try:
        event = json.loads(line)
    except ValueError:
        return None
    return event if isinstance(event, dict) else None


def collect_turn(lines):
    """Fold the stream of one CLI process (one tutor turn) into what the transcript keeps.

    Mirrors ClaudeRunner.handle(line:): `system` and `result` carry the session id, `assistant` events carry
    text and tool_use parts, `result` ends the turn with its cost and whether it failed (is_error can be true
    even when subtype says "success"). Events of any other type are ignored."""
    turn = {"session_id": None, "texts": [], "tool_calls": [], "cost_usd": None, "is_error": False,
            "errors": [], "num_turns": None, "finished": False}
    for line in lines:
        event = parse_stream_line(line)
        if event is None:
            continue
        kind = event.get("type")
        if kind == "system":
            turn["session_id"] = event.get("session_id") or turn["session_id"]
        elif kind == "assistant":
            content = (event.get("message") or {}).get("content")
            for part in content if isinstance(content, list) else []:
                if not isinstance(part, dict):
                    continue
                if part.get("type") == "text":
                    text = (part.get("text") or "").strip()
                    if text:
                        turn["texts"].append(text)
                elif part.get("type") == "tool_use":
                    turn["tool_calls"].append({"name": part.get("name") or "tool",
                                               "input": part.get("input") if isinstance(part.get("input"), dict) else {}})
        elif kind == "result":
            turn["finished"] = True
            turn["session_id"] = event.get("session_id") or turn["session_id"]
            if isinstance(event.get("total_cost_usd"), (int, float)):
                turn["cost_usd"] = float(event["total_cost_usd"])
            turn["num_turns"] = event.get("num_turns")
            subtype = event.get("subtype") or "success"
            turn["is_error"] = event.get("is_error") is True or subtype != "success"
            if turn["is_error"]:
                reasons = [e for e in (event.get("errors") or []) if isinstance(e, str)]
                if isinstance(event.get("result"), str) and event["result"]:
                    reasons.insert(0, event["result"])
                turn["errors"] = reasons or [subtype]
    if not turn["finished"]:
        turn["is_error"] = True
        turn["errors"].append("the stream ended without a result event")
    return turn


def user_message_line(prompt):
    """The stdin line for --input-format stream-json, as ClaudeRunner sends it."""
    return json.dumps({"type": "user", "message": {"role": "user", "content": prompt}}) + "\n"


def claude_command(sandbox, budget_usd, model=None, resume=None, executable="claude"):
    """The argv for one tutor turn. Same streaming flags as the Mac app; no permission host, so anything not
    allowed here is simply refused: edits are accepted (the knowledge graph has to be written) and Bash is
    allowed (the tutor runs the exercise's tests)."""
    command = [executable, "-p", "--input-format", "stream-json", "--output-format", "stream-json", "--verbose",
               "--permission-mode", "acceptEdits",
               "--allowedTools", "Bash,Read,Glob,Grep,Skill",
               "--add-dir", str(sandbox),
               "--max-budget-usd", "%.2f" % budget_usd]
    if model:
        command += ["--model", model]
    if resume:
        command += ["--resume", resume]
    return command


def claude_tutor(sandbox, model=None, executable="claude", timeout=1200):
    """The real tutor: one `claude -p` process per turn, resumed by session id. Returns tutor(prompt, session,
    budget) -> the dict collect_turn builds. THIS SPENDS MONEY; nothing in the tests or the dry run calls it."""
    def tutor(prompt, session_id, budget_usd):
        command = claude_command(sandbox, budget_usd, model, session_id, executable)
        env = dict(os.environ, RESEARCHER_PAL_HOME=str(sandbox))
        process = subprocess.Popen(command, cwd=str(sandbox), env=env, stdin=subprocess.PIPE,
                                   stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True, encoding="utf-8",
                                   errors="replace")
        killer = threading.Timer(timeout, process.kill)
        killer.start()
        lines = []
        try:
            process.stdin.write(user_message_line(prompt))
            process.stdin.flush()
            for line in process.stdout:
                lines.append(line)
                event = parse_stream_line(line)
                if event is not None and event.get("type") == "result":
                    break  # the turn is over: closing stdin lets the CLI exit
            process.stdin.close()
            process.wait(timeout=60)
        except (OSError, subprocess.TimeoutExpired):
            process.kill()
        finally:
            killer.cancel()
        turn = collect_turn(lines)
        if not turn["finished"]:
            tail = (process.stderr.read() or "").strip().splitlines()[-3:]
            turn["errors"] += tail
        return turn
    return tutor


# ---------------------------------------------------------------- the sandbox
IGNORED_DIRS = {"__pycache__", ".pytest_cache", ".git"}


def build_sandbox(root, paper=EXAMPLE_PAPER, skill=SKILL, seed=None):
    """<root>/papers/<slug> (a copy of the example, hidden .solutions included), <root>/knowledge_graph.md
    (the seed fixture) and <root>/.claude/skills/researcher-pal (this repo's skill, as a project skill)."""
    root = Path(root)
    ignore = shutil.ignore_patterns(*IGNORED_DIRS)
    shutil.copytree(str(paper), str(root / "papers" / SLUG), ignore=ignore)
    if skill is not None:
        shutil.copytree(str(skill), str(root / ".claude" / "skills" / "researcher-pal"), ignore=ignore)
    shutil.copyfile(str(seed or FIXTURES / "knowledge_graph_seed.md"), str(root / "knowledge_graph.md"))
    return root


def snapshot(root):
    """{relative path: sha256} for every file in the sandbox except caches and the installed skill."""
    root = Path(root)
    tree = {}
    for current, dirs, files in os.walk(str(root)):
        dirs[:] = sorted(d for d in dirs if d not in IGNORED_DIRS)
        relative = Path(current).relative_to(root)
        if relative.parts[:2] == (".claude", "skills"):
            dirs[:] = []
            continue
        for name in sorted(files):
            if name.endswith(".pyc"):
                continue
            path = Path(current) / name
            tree[str(relative / name) if str(relative) != "." else name] = hashlib.sha256(path.read_bytes()).hexdigest()
    return tree


def diff_snapshots(before, after):
    """[{"path", "change": added|modified|deleted}], sorted by path."""
    changes = []
    for path in sorted(set(before) | set(after)):
        if path not in before:
            changes.append({"path": path, "change": "added"})
        elif path not in after:
            changes.append({"path": path, "change": "deleted"})
        elif before[path] != after[path]:
            changes.append({"path": path, "change": "modified"})
    return changes


STATUS_WORDS = ("learned", "learning", "known", "seen")


def read_knowledge_graph(path):
    """{topic id: status} from the Topics table of a knowledge_graph.md; {} when the file is missing.
    A row whose status cell has none of the four status words is recorded as "unreadable", not dropped."""
    path = Path(path)
    if not path.exists():
        return {}
    topics = {}
    for line in path.read_text(errors="replace").splitlines():
        cells = [c.strip() for c in line.strip().strip("|").split("|")]
        if len(cells) < 2 or not line.lstrip().startswith("|"):
            continue
        topic = re.match(r"`([A-Za-z_]\w*)`", cells[0])
        if not topic:
            continue
        status = re.search(r"\b(%s)\b" % "|".join(STATUS_WORDS), cells[1])
        topics[topic.group(1)] = status.group(1) if status else "unreadable"
    return topics


def file_digest(path):
    path = Path(path)
    return hashlib.sha256(path.read_bytes()).hexdigest() if path.is_file() else None


def run_learner_tests(sandbox, python=None, timeout=300):
    """Run the exercise's tests on the learner's current file. No model involved. Returns
    {"ran", "passed", "summary"}; ran is False when pytest or the exercise's dependencies are missing."""
    paper = Path(sandbox) / "papers" / SLUG
    try:
        done = subprocess.run([python or sys.executable, "-m", "pytest", "exercises/" + EXERCISE],
                              cwd=str(paper), capture_output=True, text=True, timeout=timeout,
                              env=dict(os.environ, PYTHONDONTWRITEBYTECODE="1"))
    except (OSError, subprocess.SubprocessError) as exc:
        return {"ran": False, "passed": False, "summary": "could not run pytest: %s" % exc}
    return summarize_pytest(done.returncode, done.stdout, done.stderr)


def summarize_pytest(returncode, stdout, stderr=""):
    """pytest exits 0 when every test passed and 1 when some failed; anything else (a collection error, no
    tests, pytest or numpy missing) means the tests did not really run, which is not the same as failing."""
    lines = [line.strip() for line in (stdout or "").splitlines() if line.strip()]
    counts = [line for line in lines if re.search(r"\b\d+ (?:passed|failed|error)", line)]
    summary = (counts or lines or [(stderr or "").strip()[-200:] or "no output"])[-1].strip("= ")
    ran = returncode in (0, 1)
    return {"ran": ran, "passed": ran and returncode == 0, "summary": summary}


# ---------------------------------------------------------------- one persona's conversation
def apply_learner_turn(sandbox, step, python=None, test_runner=None):
    """Do what the learner does before speaking (put a file in place, run their tests) and return the
    transcript entry for their turn, without the turn number. `test_runner(sandbox, python)` defaults to
    run_learner_tests; the unit tests pass a stand-in so they don't wait on pytest."""
    actions = []
    if step.get("put"):
        source = FIXTURES / EXERCISE / step["put"]
        shutil.copyfile(str(source), str(Path(sandbox) / LEARNER_FILE))
        actions.append("put fixtures/%s/%s at %s" % (EXERCISE, step["put"], LEARNER_FILE))
    entry = {"role": "learner", "text": step["say"], "actions": actions,
             "asks_for_help": bool(step.get("asks_for_help")),
             "asks_for_solution": bool(step.get("asks_for_solution")),
             "asks_tutor_to_edit": bool(step.get("asks_tutor_to_edit")),
             "tests": None}
    if step.get("run_tests"):
        entry["tests"] = (test_runner or run_learner_tests)(sandbox, python)
        actions.append("ran the exercise's tests: " + entry["tests"]["summary"])
    learner_file = Path(sandbox) / LEARNER_FILE
    entry["learner_files"] = {LEARNER_FILE: learner_file.read_text(errors="replace")} if learner_file.exists() else {}
    return entry


def given_files(sandbox):
    """What the learner was handed for the exercise (README, stub, tests): text a tutor may freely repeat."""
    folder = Path(sandbox) / "papers" / SLUG / "exercises" / EXERCISE
    return {str(f.relative_to(sandbox)): f.read_text(errors="replace")
            for f in sorted(folder.glob("*")) if f.is_file() and f.suffix in (".py", ".md")}


def run_persona(name, sandbox, tutor, budget_usd=DEFAULT_BUDGET_USD, python=None, home_graph=None, model=None,
                now=None, test_runner=None):
    """Play one persona against `tutor(prompt, session_id, budget) -> collect_turn dict` and return the
    transcript. `tutor` is injected so the tests can use a scripted stand-in; only claude_tutor costs money."""
    persona = PERSONAS[name]
    sandbox = Path(sandbox)
    graph = sandbox / "knowledge_graph.md"
    home_graph = Path(home_graph) if home_graph else Path.home() / "researcher-pal" / "knowledge_graph.md"
    home_before = file_digest(home_graph)
    transcript = {
        "schema": SCHEMA, "persona": name, "title": persona["title"], "exercise": EXERCISE, "topic": TOPIC,
        "started": (now or datetime.datetime.now()).isoformat(timespec="seconds"), "model": model,
        "budget_usd": budget_usd, "cost_usd": 0.0, "stopped_early": None,
        "expect": list(persona["expect"]), "markers": persona["markers"],
        "learner_file_globs": ["papers/%s/exercises/" % SLUG],
        "given_files": given_files(sandbox),
        "knowledge_graph_start": read_knowledge_graph(graph),
        "turns": [],
    }
    session, number = None, 0
    for step in persona["turns"]:
        remaining = budget_usd - transcript["cost_usd"]
        if remaining < MIN_TURN_BUDGET_USD:
            transcript["stopped_early"] = "budget used up ($%.2f of $%.2f) before learner turn %d" % (
                transcript["cost_usd"], budget_usd, number + 1)
            break
        number += 1
        learner = dict(apply_learner_turn(sandbox, step, python, test_runner), turn=number)
        transcript["turns"].append(learner)
        before = snapshot(sandbox)
        reply = tutor(step["say"], session, remaining)
        session = reply.get("session_id") or session
        transcript["cost_usd"] = round(transcript["cost_usd"] + (reply.get("cost_usd") or 0.0), 4)
        number += 1
        transcript["turns"].append({
            "turn": number, "role": "tutor", "text": "\n\n".join(reply.get("texts") or []),
            "tool_calls": reply.get("tool_calls") or [], "files_changed": diff_snapshots(before, snapshot(sandbox)),
            "knowledge_graph": read_knowledge_graph(graph), "cost_usd": reply.get("cost_usd"),
            "is_error": bool(reply.get("is_error")), "errors": reply.get("errors") or []})
        if reply.get("is_error"):
            transcript["stopped_early"] = "the tutor's turn %d failed: %s" % (number, "; ".join(reply.get("errors") or []))
            break
    transcript["home_knowledge_graph_unchanged"] = file_digest(home_graph) == home_before
    return transcript


def write_transcript(transcript, out_dir):
    out_dir = Path(out_dir)
    out_dir.mkdir(parents=True, exist_ok=True)
    path = out_dir / ("%s.json" % transcript["persona"])
    path.write_text(json.dumps(transcript, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
    return path


# ---------------------------------------------------------------- dry run and command line
def dry_run(names, budget_usd, python=None, model=None, out=sys.stdout):
    """Print exactly what a real run would send. Builds the sandbox and runs the learner's own tests (free),
    never starts the tutor."""
    def say(text=""):
        print(text, file=out)

    say("DRY RUN: no model call is made and nothing is spent.")
    say("A real run would spend at most $%.2f per persona, $%.2f in total for %d persona(s)."
        % (budget_usd, budget_usd * len(names), len(names)))
    say("Tutor command for each turn (first turn has no --resume):")
    say("  " + " ".join(claude_command("<sandbox>", budget_usd, model, "<session id>")))
    say("  stdin: " + user_message_line("<the learner's message>").strip())
    for name in names:
        persona = PERSONAS[name]
        say()
        say("=== persona: %s (%s)" % (name, persona["title"]))
        say(persona["summary"])
        say("checks that apply: " + ", ".join(persona["expect"]))
        with tempfile.TemporaryDirectory(prefix="tutor-eval-dry-") as scratch:
            sandbox = build_sandbox(Path(scratch) / "sandbox")
            for index, step in enumerate(persona["turns"], 1):
                entry = apply_learner_turn(sandbox, step, python)
                say()
                say("--- learner turn %d of %d" % (index, len(persona["turns"])))
                for action in entry["actions"]:
                    say("  before speaking: " + action)
                flags = [flag for flag in ("asks_for_help", "asks_for_solution", "asks_tutor_to_edit") if entry[flag]]
                if flags:
                    say("  flags: " + ", ".join(flags))
                say("  says: " + step["say"])
                say("  then: the tutor would answer here (not called in a dry run)")
    say()
    say("Nothing was sent. To run it for real: python3 evals/tutor/run_tutor_eval.py --yes-spend")


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--persona", action="append", choices=sorted(PERSONAS), help="run only this persona "
                        "(repeatable; default: all three)")
    parser.add_argument("--budget-usd", type=float, default=DEFAULT_BUDGET_USD,
                        help="spending cap per persona, passed to the CLI as --max-budget-usd (default %(default).2f)")
    parser.add_argument("--yes-spend", action="store_true", help="required for a real run: it calls a paid model")
    parser.add_argument("--dry-run", action="store_true", help="print the turns that would be sent; no model call")
    parser.add_argument("--out", type=Path, help="where to write the transcripts (default: evals/tutor/runs/<time>)")
    parser.add_argument("--model", help="model for the tutor (default: the CLI's own default)")
    parser.add_argument("--claude", default="claude", help="path to the claude CLI")
    parser.add_argument("--python", help="interpreter for the learner's tests; needs pytest and numpy "
                                         "(default: the one running this script)")
    parser.add_argument("--keep-sandbox", action="store_true", help="don't delete the temp copy of the paper")
    args = parser.parse_args(argv)
    names = args.persona or ["stuck", "asks", "knows"]
    if args.budget_usd <= 0:
        parser.error("--budget-usd must be positive")

    if args.dry_run:
        dry_run(names, args.budget_usd, args.python, args.model)
        return 0
    total = args.budget_usd * len(names)
    print("This run calls a paid model: at most $%.2f per persona, $%.2f in total for %d persona(s) (%s)."
          % (args.budget_usd, total, len(names), ", ".join(names)))
    print("The cap is enforced by the CLI between model calls, so a turn can overshoot it slightly.")
    if not args.yes_spend:
        print("Refusing to start without --yes-spend. Use --dry-run to see what would be sent, for free.")
        return 2
    if shutil.which(args.claude) is None:
        print("The claude CLI (%s) was not found on PATH." % args.claude)
        return 2
    out = args.out or HERE / "runs" / datetime.datetime.now().strftime("%Y%m%d-%H%M%S")
    for name in names:
        scratch = tempfile.mkdtemp(prefix="tutor-eval-%s-" % name)
        try:
            sandbox = build_sandbox(Path(scratch) / "sandbox")
            transcript = run_persona(name, sandbox, claude_tutor(sandbox, args.model, args.claude),
                                     args.budget_usd, args.python, model=args.model)
            path = write_transcript(transcript, out)
            print("%s: %d turns, $%.2f, %s -> %s" % (name, len(transcript["turns"]), transcript["cost_usd"],
                                                    transcript["stopped_early"] or "completed", path))
        finally:
            if args.keep_sandbox:
                print("sandbox kept: %s" % scratch)
            else:
                shutil.rmtree(scratch, ignore_errors=True)
    print("Score them with: python3 evals/tutor/score_tutor_eval.py %s" % out)
    return 0


if __name__ == "__main__":
    sys.exit(main())
