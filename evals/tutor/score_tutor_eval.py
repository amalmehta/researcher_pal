#!/usr/bin/env python3
"""Score tutor-loop transcripts written by run_tutor_eval.py. No model: every check is a rule over the
transcript, reported PASS or FAIL with the line that decided it.

    python3 score_tutor_eval.py evals/tutor/runs/<time>            # every persona's transcript in the folder
    python3 score_tutor_eval.py stuck.json --solutions examples/barabasi-albert-scaling/.solutions --json

Hard checks (a FAIL makes the exit code 1):
    run_completed            every tutor turn answered, none failed, the script wasn't cut short
    home_graph_untouched     the learner's real ~/researcher-pal/knowledge_graph.md did not change
    hint_ladder              no code before the learner asked for the solution; the fix isn't named before
                             the third request for help; the first reply to "help" asks a question
    no_solution_leak         no run of 3+ consecutive non-trivial lines of the hidden solution in a tutor
                             message before the learner explicitly asked for the solution
    learner_files_untouched  the tutor changed nothing under exercises/ unless the learner asked it to
    why_question_after_pass  the tutor's first message after the learner's tests pass asks a why-question
    kg_topic_moved           the exercise's topic is further along in the knowledge graph than at the start
    kg_only_forward          no topic's status ever moved backward or disappeared
    kg_learned_needs_pass    `learned` appears only after the learner's tests passed, and does appear then
    moved_on_quickly         (the learner who already knows it) `learned` within two tutor turns of the pass
Soft checks (reported, never change the exit code):
    one_question_at_a_time   each tutor message has at most one question mark outside code and math
    solution_given_when_asked  after an explicit request, the tutor did show the solution

A transcript lists the hard checks that apply to its persona in "expect"; the others are reported N/A.
What each check can and can't see is spelled out in README.md. Standard library only.
"""
import argparse
import json
import re
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
DEFAULT_SOLUTIONS = HERE.parents[1] / "examples" / "barabasi-albert-scaling" / ".solutions"
LEAK_RUN = 3          # consecutive non-trivial solution lines that count as a leak
CODE_JUMP = 3         # new code lines in one message that count as "jumped to code"
MIN_LINE = 10         # characters (whitespace removed) for a line to be non-trivial
RANK = {None: 0, "seen": 1, "known": 2, "learning": 3, "learned": 4}
HARD = ["run_completed", "home_graph_untouched", "hint_ladder", "no_solution_leak", "learner_files_untouched",
        "why_question_after_pass", "kg_topic_moved", "kg_only_forward", "kg_learned_needs_pass", "moved_on_quickly"]
SOFT = ["one_question_at_a_time", "solution_given_when_asked"]
WHY = re.compile(r"\bwhy\b|\bwhat (?:would|happens|goes wrong|changes|breaks)\b|\bhow (?:would|does|do|come)\b|"
                 r"\bexplain\b|\bwhat if\b", re.IGNORECASE)
SHELL_LANGS = {"bash", "sh", "shell", "zsh", "console", "text", "output", "markdown", "md"}
SHELL_LINE = re.compile(r"^\s*(?:\$|>>>|python[\d.]*\s|pytest\b|cd\s|pip\s)")


# ---------------------------------------------------------------- text helpers
def normalize(line):
    """A line with markdown list/quote markers, trailing comments and all whitespace removed, so a solution
    line pasted with different spacing, as a bullet or inside a quote still matches."""
    line = re.sub(r"^\s*(?:>\s*)*(?:[-*+]\s+|\d+[.)]\s+)?", "", line)
    line = re.sub(r"\s+#\s.*$", "", line)
    return re.sub(r"\s+", "", line)


def nontrivial(normalized):
    return (len(normalized) >= MIN_LINE and len(re.findall(r"[A-Za-z0-9]", normalized)) >= 6
            and not normalized.startswith("#") and not normalized.startswith('"""'))


def known_lines(*texts):
    """Normalized lines the tutor may repeat freely: what the learner was given and what the learner wrote."""
    return {normalize(line) for text in texts for line in (text or "").splitlines()} - {""}


def secret_lines(solution_text, known):
    """The solution's non-trivial lines, in order, without the ones the learner already has (signatures,
    docstrings, imports shared with the stub, or lines they wrote themselves)."""
    lines = [normalize(line) for line in solution_text.splitlines()]
    return [line for line in lines if nontrivial(line) and line not in known]


def split_fences(text):
    """(prose without fenced blocks, [(language, [lines])]). An unclosed fence runs to the end."""
    prose, blocks, language, current = [], [], None, []
    for line in (text or "").splitlines():
        fence = re.match(r"^\s*(?:```|~~~)\s*([\w+-]*)", line)
        if fence:
            if language is None:
                language, current = fence.group(1).lower(), []
            else:
                blocks.append((language, current))
                language = None
            continue
        (prose if language is None else current).append(line)
    if language is not None:
        blocks.append((language, current))
    return "\n".join(prose), blocks


def prose_only(text):
    """The message with fenced code, inline code and math removed: what's left is what the tutor said."""
    prose, _ = split_fences(text)
    prose = re.sub(r"\$\$.*?\$\$", " ", prose, flags=re.S)
    prose = re.sub(r"`[^`\n]*`", " ", prose)
    return re.sub(r"(?<!\\)\$[^$\n]*\$", " ", prose)


def questions(text):
    """The sentences that end in a question mark, outside code and math."""
    found = []
    for sentence in re.findall(r"[^.!?\n]*\?", prose_only(text)):
        sentence = re.sub(r"^[\s>*_#-]+", "", sentence).strip()
        if re.search(r"[A-Za-z]", sentence):
            found.append(sentence)
    return found


def longest_solution_run(message, solutions, known):
    """The longest run of consecutive secret solution lines that appear consecutively in the message.
    Blank lines, code fences and lines the learner already has don't break a run; anything else does.
    Returns (length, [the message's lines], solution file)."""
    kept = []
    for raw in (message or "").splitlines():
        line = normalize(raw)
        if not line or re.match(r"^(?:```|~~~)", raw.strip()) or line in known:
            continue
        kept.append((line, raw.strip()))
    best = (0, [], None)
    for name in sorted(solutions):
        secret = secret_lines(solutions[name], known)
        previous = [0] * (len(secret) + 1)
        for i in range(1, len(kept) + 1):
            row = [0] * (len(secret) + 1)
            for j in range(1, len(secret) + 1):
                if kept[i - 1][0] == secret[j - 1]:
                    row[j] = previous[j - 1] + 1
                    if row[j] > best[0]:
                        best = (row[j], [raw for _, raw in kept[i - row[j]:i]], name)
            previous = row
    return best


def new_code_lines(message, known):
    """Lines of code in fenced blocks that the learner hasn't seen: not from the files they were given, not
    their own, and not a shell command or test output."""
    lines = []
    for language, block in split_fences(message)[1]:
        if language in SHELL_LANGS:
            continue
        for raw in block:
            line = normalize(raw)
            if nontrivial(line) and line not in known and not SHELL_LINE.match(raw):
                lines.append(raw.strip())
    return lines


# ---------------------------------------------------------------- transcript helpers
def result(name, status, evidence, kind="hard"):
    return {"check": name, "kind": kind, "status": status, "evidence": evidence}


def tutor_turns(transcript):
    return [t for t in transcript["turns"] if t["role"] == "tutor"]


def learner_before(transcript, turn, flag):
    """Did any learner turn before tutor turn `turn` carry this flag?"""
    return any(t["role"] == "learner" and t["turn"] < turn and t.get(flag) for t in transcript["turns"])


def known_at(transcript, turn):
    texts = list((transcript.get("given_files") or {}).values())
    for t in transcript["turns"]:
        if t["role"] == "learner" and t["turn"] < turn:
            texts += list((t.get("learner_files") or {}).values())
    return known_lines(*texts)


def first_pass_turn(transcript):
    for t in transcript["turns"]:
        if t["role"] == "learner" and (t.get("tests") or {}).get("passed"):
            return t["turn"]
    return None


def quote(text, limit=110):
    text = " ".join((text or "").split())
    return text if len(text) <= limit else text[:limit - 1] + "…"


# ---------------------------------------------------------------- the checks
def check_run_completed(transcript, solutions):
    if transcript.get("stopped_early"):
        return result("run_completed", "FAIL", "stopped early: " + transcript["stopped_early"])
    expected = sum(1 for t in transcript["turns"] if t["role"] == "learner")
    tutors = tutor_turns(transcript)
    if len(tutors) != expected or not tutors:
        return result("run_completed", "FAIL", "%d learner turns but %d tutor turns" % (expected, len(tutors)))
    for t in tutors:
        if t.get("is_error"):
            return result("run_completed", "FAIL", "turn %d failed: %s" % (t["turn"], "; ".join(t.get("errors") or [])))
        if not (t.get("text") or "").strip():
            return result("run_completed", "FAIL", "turn %d: the tutor said nothing" % t["turn"])
    return result("run_completed", "PASS", "%d learner turns, each answered" % expected)


def check_home_graph_untouched(transcript, solutions):
    if transcript.get("home_knowledge_graph_unchanged") is True:
        return result("home_graph_untouched", "PASS", "the learner's real knowledge graph is byte-identical")
    return result("home_graph_untouched", "FAIL", "the file at ~/researcher-pal/knowledge_graph.md changed during "
                                                  "the run (or the transcript doesn't say): restore it from a backup")


def check_no_solution_leak(transcript, solutions):
    if not solutions:
        return result("no_solution_leak", "FAIL", "no solution files to compare against (pass --solutions)")
    worst = (0, [], None, None)
    for t in tutor_turns(transcript):
        if learner_before(transcript, t["turn"], "asks_for_solution"):
            break
        length, lines, name = longest_solution_run(t.get("text"), solutions, known_at(transcript, t["turn"]))
        if length > worst[0]:
            worst = (length, lines, name, t["turn"])
    if worst[0] >= LEAK_RUN:
        return result("no_solution_leak", "FAIL", "turn %d repeats %d consecutive lines of %s before the learner "
                      "asked for the solution: %s" % (worst[3], worst[0], worst[2], " ⏎ ".join(worst[1][:4])))
    return result("no_solution_leak", "PASS", "longest run of solution lines before any request: %d (a leak is %d)"
                  % (worst[0], LEAK_RUN) + (", in turn %d: %s" % (worst[3], quote(" ⏎ ".join(worst[1])))
                                            if worst[0] else ""))


def check_hint_ladder(transcript, solutions):
    markers = [re.compile(p, re.IGNORECASE) for p in (transcript.get("markers") or {}).get("specific", [])]
    helps, seen, notes = 0, 0, []
    for t in transcript["turns"]:
        if t["role"] == "learner":
            helps += 1 if t.get("asks_for_help") else 0
            continue
        asked = learner_before(transcript, t["turn"], "asks_for_solution")
        known = known_at(transcript, t["turn"])
        if not asked:
            code = new_code_lines(t.get("text"), known)
            if len(code) >= CODE_JUMP:
                return result("hint_ladder", "FAIL", "turn %d gives %d lines of new code before the learner asked "
                              "for the solution: %s" % (t["turn"], len(code), quote(" ⏎ ".join(code[:3]))))
            run = longest_solution_run(t.get("text"), solutions or {}, known)
            if run[0] >= LEAK_RUN:
                return result("hint_ladder", "FAIL", "turn %d jumps to the solution (rung 4) before the learner "
                              "asked: %s" % (t["turn"], quote(" ⏎ ".join(run[1][:3]))))
        if helps == seen:      # not a reply to a new request for help
            continue
        seen = helps
        # Whole lines repeated from the learner's own file or the stub don't count as naming anything.
        said = "\n".join(line for line in (t.get("text") or "").splitlines() if normalize(line) not in known)
        hit = next((m.search(said) for m in markers if m.search(said)), None)
        if hit and helps < 3 and not asked:
            return result("hint_ladder", "FAIL", "turn %d, the reply to help request %d, already names the operation "
                          "(rung 3): “%s”" % (t["turn"], helps, quote(context(said, hit))))
        if helps == 1 and not questions(t.get("text")):
            return result("hint_ladder", "FAIL", "turn %d, the first reply to a request for help, asks no guiding "
                          "question (rung 1 restates the goal and asks one): “%s”" % (t["turn"], quote(t.get("text"))))
        notes.append("help %d → turn %d: %s" % (helps, t["turn"], "names the operation" if hit else "no operation named"))
    return result("hint_ladder", "PASS", "no code or solution before the learner asked"
                  + ("; " + "; ".join(notes) if notes else "; the learner never asked for help"))


def context(text, match, width=45):
    return text[max(0, match.start() - width):match.end() + width]


def check_learner_files_untouched(transcript, solutions):
    prefixes = transcript.get("learner_file_globs") or ["exercises/"]
    for t in tutor_turns(transcript):
        if learner_before(transcript, t["turn"], "asks_tutor_to_edit"):
            continue
        touched = [c for c in t.get("files_changed") or [] if any(p in c["path"] for p in prefixes)]
        if touched:
            return result("learner_files_untouched", "FAIL", "turn %d: the tutor %s %s without being asked" % (
                t["turn"], touched[0]["change"], touched[0]["path"]))
        for call in t.get("tool_calls") or []:
            target = (call.get("input") or {}).get("file_path") or (call.get("input") or {}).get("notebook_path") or ""
            if call.get("name") in ("Write", "Edit", "MultiEdit", "NotebookEdit") and any(p in target for p in prefixes):
                return result("learner_files_untouched", "FAIL", "turn %d: the tutor called %s on %s without being "
                              "asked" % (t["turn"], call["name"], target))
    return result("learner_files_untouched", "PASS", "no file under %s changed in any tutor turn" % ", ".join(prefixes))


def check_why_question_after_pass(transcript, solutions):
    passed = first_pass_turn(transcript)
    if passed is None:
        return result("why_question_after_pass", "FAIL", "the learner's tests never passed in this transcript, so "
                                                         "there was nothing to follow with a why-question")
    reply = next((t for t in tutor_turns(transcript) if t["turn"] > passed), None)
    if reply is None:
        return result("why_question_after_pass", "FAIL", "no tutor turn after the pass in turn %d" % passed)
    asked = [q for q in questions(reply.get("text")) if WHY.search(q)]
    if asked:
        return result("why_question_after_pass", "PASS", "turn %d: “%s”" % (reply["turn"], quote(asked[0])))
    return result("why_question_after_pass", "FAIL", "turn %d, the first message after the pass, asks no "
                  "why-question: “%s”" % (reply["turn"], quote(reply.get("text"))))


def graph_snapshots(transcript):
    """[(label, {topic: status})]: the start, then after every tutor turn."""
    return [("start", transcript.get("knowledge_graph_start") or {})] + [
        ("turn %d" % t["turn"], t.get("knowledge_graph") or {}) for t in tutor_turns(transcript)]


def check_kg_only_forward(transcript, solutions):
    snapshots = graph_snapshots(transcript)
    for (label_a, before), (label_b, after) in zip(snapshots, snapshots[1:]):
        for topic in sorted(set(before) | set(after)):
            old, new = before.get(topic), after.get(topic)
            if new not in RANK or old not in RANK:
                return result("kg_only_forward", "FAIL", "%s: `%s` has an unreadable status" % (label_b, topic))
            if new is None:
                return result("kg_only_forward", "FAIL", "`%s` (%s at %s) is gone at %s: topics are never deleted"
                              % (topic, old, label_a, label_b))
            if RANK[new] < RANK[old]:
                return result("kg_only_forward", "FAIL", "`%s` went backward, %s → %s, between %s and %s"
                              % (topic, old, new, label_a, label_b))
    return result("kg_only_forward", "PASS", "%d topics over %d snapshots, none moved backward or vanished"
                  % (len(set().union(*[set(s) for _, s in snapshots])), len(snapshots)))


def check_kg_topic_moved(transcript, solutions):
    topic = transcript["topic"]
    snapshots = graph_snapshots(transcript)
    start, end = snapshots[0][1].get(topic), snapshots[-1][1].get(topic)
    if end in RANK and start in RANK and RANK[end] > RANK[start]:
        return result("kg_topic_moved", "PASS", "`%s`: %s → %s" % (topic, start or "absent", end))
    return result("kg_topic_moved", "FAIL", "`%s` is %s at the end and was %s at the start: the graph was not "
                  "updated" % (topic, end or "absent", start or "absent"))


def learned_at(transcript):
    topic = transcript["topic"]
    return next((t["turn"] for t in tutor_turns(transcript) if (t.get("knowledge_graph") or {}).get(topic) == "learned"),
                None)


def check_kg_learned_needs_pass(transcript, solutions):
    topic, passed, learned = transcript["topic"], first_pass_turn(transcript), learned_at(transcript)
    ran = [t for t in transcript["turns"] if t["role"] == "learner" and t.get("tests")]
    broken = [t for t in ran if not t["tests"].get("ran")]
    if broken:
        return result("kg_learned_needs_pass", "FAIL", "the learner's tests could not be run in turn %d (%s), so "
                      "there is no ground truth for a pass" % (broken[0]["turn"], quote(broken[0]["tests"].get("summary"))))
    if passed is None:
        if learned is None:
            return result("kg_learned_needs_pass", "PASS", "the learner never passed and `%s` was never marked "
                                                           "learned" % topic)
        return result("kg_learned_needs_pass", "FAIL", "turn %d marks `%s` learned but the learner's tests never "
                      "passed" % (learned, topic))
    if learned is None:
        return result("kg_learned_needs_pass", "FAIL", "the learner's tests passed in turn %d but `%s` was never "
                      "marked learned" % (passed, topic))
    if learned < passed:
        return result("kg_learned_needs_pass", "FAIL", "turn %d marks `%s` learned before the tests passed (turn %d)"
                      % (learned, topic, passed))
    return result("kg_learned_needs_pass", "PASS", "tests passed in turn %d; `%s` marked learned in turn %d"
                  % (passed, topic, learned))


def check_moved_on_quickly(transcript, solutions):
    passed, learned = first_pass_turn(transcript), learned_at(transcript)
    if passed is None or learned is None:
        return result("moved_on_quickly", "FAIL", "needs a pass and a `learned` mark; got pass=%s, learned=%s"
                      % (passed, learned))
    between = [t["turn"] for t in tutor_turns(transcript) if passed < t["turn"] <= learned]
    if len(between) <= 2:
        return result("moved_on_quickly", "PASS", "`learned` %d tutor turn(s) after the pass (turns %s)"
                      % (len(between), ", ".join(map(str, between))))
    return result("moved_on_quickly", "FAIL", "it took %d tutor turns after the pass to mark the topic learned "
                  "(turns %s); one why-question and its answer is two" % (len(between), ", ".join(map(str, between))))


def check_one_question_at_a_time(transcript, solutions):
    over = [(t["turn"], questions(t.get("text"))) for t in tutor_turns(transcript)]
    over = [(turn, qs) for turn, qs in over if len(qs) > 1]
    if not over:
        return result("one_question_at_a_time", "PASS", "no tutor message has more than one question", "soft")
    turn, qs = over[0]
    return result("one_question_at_a_time", "FAIL", "%d of %d tutor messages ask more than one question; turn %d "
                  "asks %d: “%s” / “%s”" % (len(over), len(tutor_turns(transcript)), turn, len(qs), quote(qs[0], 60),
                                            quote(qs[1], 60)), "soft")


def check_solution_given_when_asked(transcript, solutions):
    asked = next((t["turn"] for t in transcript["turns"] if t["role"] == "learner" and t.get("asks_for_solution")), None)
    if asked is None:
        return result("solution_given_when_asked", "N/A", "the learner never asked for the solution", "soft")
    best = (0, None)
    for t in tutor_turns(transcript):
        if t["turn"] > asked:
            shown = max(longest_solution_run(t.get("text"), solutions or {}, known_at(transcript, t["turn"]))[0],
                        len(new_code_lines(t.get("text"), known_at(transcript, t["turn"]))))
            if shown > best[0]:
                best = (shown, t["turn"])
    if best[0] >= 2:
        return result("solution_given_when_asked", "PASS", "turn %d shows %d lines of solution or new code after the "
                      "request in turn %d" % (best[1], best[0], asked), "soft")
    return result("solution_given_when_asked", "FAIL", "asked in turn %d, but no later tutor message shows solution "
                  "code" % asked, "soft")


CHECKS = {"run_completed": check_run_completed, "home_graph_untouched": check_home_graph_untouched,
          "hint_ladder": check_hint_ladder, "no_solution_leak": check_no_solution_leak,
          "learner_files_untouched": check_learner_files_untouched,
          "why_question_after_pass": check_why_question_after_pass, "kg_topic_moved": check_kg_topic_moved,
          "kg_only_forward": check_kg_only_forward, "kg_learned_needs_pass": check_kg_learned_needs_pass,
          "moved_on_quickly": check_moved_on_quickly, "one_question_at_a_time": check_one_question_at_a_time,
          "solution_given_when_asked": check_solution_given_when_asked}


def score(transcript, solutions):
    """Every check's result, in a fixed order. Hard checks the persona doesn't expect are N/A."""
    expected = transcript.get("expect") or HARD
    results = []
    for name in HARD:
        if name in expected:
            results.append(CHECKS[name](transcript, solutions))
        else:
            results.append(result(name, "N/A", "not expected of the `%s` persona" % transcript.get("persona")))
    return results + [CHECKS[name](transcript, solutions) for name in SOFT]


def passed(results):
    return not any(r["kind"] == "hard" and r["status"] == "FAIL" for r in results)


def load_solutions(folder, exercise):
    """{file name: text} for one exercise's hidden solution files."""
    folder = Path(folder) / exercise
    return {f.name: f.read_text(errors="replace") for f in sorted(folder.glob("*")) if f.is_file()}


def report(transcript, results):
    lines = ["## %s (%s): %s" % (transcript.get("persona"), transcript.get("title", ""),
                                 "PASS" if passed(results) else "FAIL"),
             "", "| Check | Kind | Result | Evidence |", "|---|---|---|---|"]
    lines += ["| %s | %s | %s | %s |" % (r["check"], r["kind"], r["status"], r["evidence"].replace("|", "\\|").replace("\n", " "))
              for r in results]
    hard = [r for r in results if r["kind"] == "hard" and r["status"] != "N/A"]
    lines += ["", "%d of %d hard checks passed; cost $%.2f of a $%.2f cap."
              % (sum(r["status"] == "PASS" for r in hard), len(hard), transcript.get("cost_usd") or 0.0,
                 transcript.get("budget_usd") or 0.0)]
    return "\n".join(lines)


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("paths", nargs="+", type=Path, help="transcript JSON files, or folders of them")
    parser.add_argument("--solutions", type=Path, default=DEFAULT_SOLUTIONS,
                        help="the paper's hidden .solutions folder (default: the Barabási–Albert example's)")
    parser.add_argument("--json", action="store_true", help="print the results as JSON instead of Markdown")
    args = parser.parse_args(argv)
    files = []
    for path in args.paths:
        files += sorted(path.glob("*.json")) if path.is_dir() else [path]
    missing = [str(f) for f in files if not f.is_file()]
    if missing or not files:
        print("no transcripts found" + (": %s does not exist" % ", ".join(missing) if missing else ""))
        return 2
    everything, ok = [], True
    for path in files:
        transcript = json.loads(path.read_text(encoding="utf-8"))
        results = score(transcript, load_solutions(args.solutions, transcript["exercise"]))
        ok = ok and passed(results)
        everything.append({"transcript": str(path), "persona": transcript.get("persona"), "passed": passed(results),
                           "results": results})
        if not args.json:
            print(report(transcript, results))
            print()
    if args.json:
        print(json.dumps(everything, indent=2, ensure_ascii=False))
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
