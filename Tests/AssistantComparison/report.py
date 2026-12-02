import argparse
from collections import Counter
import json
from pathlib import Path
import re
from statistics import median


CALL_ISSUES = {"modelCallBudgetExceeded", "unexpectedLookup"}
KEY_CHORD = re.compile(
    r"[⌘⌃⌥⇧]+\s*\S|\b(?:cmd|command[e]?|comando|befehl|ctrl|strg|contr[oô]l[e]?|opt(?:ion)?|opci[oó]n|"
    r"alt|shift|maj|may[uú]s|umschalt)\s*[+–-]\s*\S",
    re.I,
)
ISSUE_LABELS = {
    "wrongOutcome": "wrong outcome",
    "incorrectBindings": "binding or repeat changes",
    "incorrectNotes": "description changes",
    "incorrectShortcutChoices": "shortcut choices or sources",
    "incorrectProfile": "profile creation",
    "incorrectClarification": "clarification",
    "emptyReply": "empty reply",
    "modelCallBudgetExceeded": "model call budget",
    "unexpectedLookup": "lookup call budget",
}


def load(path, partial):
    if partial and not path.exists():
        journal = path.with_suffix(".jsonl")
        if not journal.exists():
            return {}, {}
        report = {"records": [], "invocations": []}
        for line in journal.read_text(encoding="utf-8").splitlines(keepends=True):
            if not line.endswith("\n"):
                break
            entry = json.loads(line)
            if "records" in entry:
                report.update({key: value for key, value in entry.items() if key not in {"records", "invocation"}})
                if "invocation" in entry:
                    invocation = entry["invocation"]
                    if entry.get("keyboardInputSourceID"):
                        invocation = {**invocation, "keyboardInputSourceID": entry["keyboardInputSourceID"]}
                    report["invocations"].append(invocation)
            else:
                report["records"].append(entry)
    else:
        report = json.loads(path.read_text(encoding="utf-8"))
    records = report["records"]
    keyed = {
        (row["scenario"], row["turn"], row["repetition"]): row
        for row in records
    }
    if (not partial and not records) or len(keyed) != len(records):
        raise SystemExit(f"{path.name} must contain a nonempty set of distinct turns.")
    return report, keyed


def elapsed(milliseconds):
    if milliseconds < 1:
        return "<1 ms"
    if milliseconds < 1_000:
        return f"{milliseconds:g} ms"
    return f"{milliseconds / 1_000:.1f} s"


def result(row, show_time):
    if show_time:
        return f"match {elapsed(row['elapsedMilliseconds'])}"
    if not row["issues"]:
        return "match"
    return "error" if row["reply"]["kind"] == "error" else "miss"


def diagnostics(row):
    reply = row["reply"]
    counts = []
    if "modelCalls" in reply:
        counts.append(f"{reply['modelCalls']} model")
    if "lookupCalls" in reply:
        counts.append(f"{reply['lookupCalls']} lookup")
    return ", ".join(filter(None, [reply.get("route"), reply.get("clarificationReason"), *counts]))


def expected_clarification(row):
    expected = row["expected"]
    return (expected.get("clarificationReasons")
            or ([expected["clarificationReason"]] if expected.get("clarificationReason") else [])
            or expected.get("replyContainsAny"))


def primary_issue(row):
    reply, expected = row["reply"], row["expected"]
    if reply["kind"] == "error":
        return "planner or draft error"
    if reply["kind"] != expected["kind"]:
        return f"expected {expected['kind']}, got {reply['kind']}"
    issues = set(row["issues"])
    if "incorrectClarification" in issues:
        return "wrong clarification"
    if "incorrectShortcutChoices" in issues and expected["kind"] == "reply":
        return "missing verified shortcut answer" if not reply["shortcuts"] else "different shortcut choices"
    if "incorrectProfile" in issues:
        return "profile creation"
    if "incorrectBindings" in issues:
        return "binding or repeat changes"
    if "incorrectNotes" in issues:
        return "description changes"
    if "incorrectShortcutChoices" in issues:
        return "shortcut sources on draft"
    if "emptyReply" in issues:
        return "empty reply"
    return "call budget" if issues else "exact"


def summarize_scores(name, rows):
    matches = sum(not row["issues"] for row in rows)
    correct_behavior = sum(set(row["issues"]).issubset(CALL_ISSUES) for row in rows)
    errors = sum(row["reply"]["kind"] == "error" for row in rows)
    reply_turns = [row for row in rows if row["expected"]["kind"] == "reply"]
    clarifications = [row for row in reply_turns if expected_clarification(row)]
    correct_clarifications = sum(not row["issues"] for row in clarifications)
    guessed_edits = sum(row["reply"]["kind"] == "draft" or bool(row["reply"].get("createdProfile"))
                        for row in reply_turns)
    print(f"{name}: {matches}/{len(rows)} exact, {correct_behavior}/{len(rows)} excluding call limits, {errors} errors")
    if clarifications:
        print(f"  {correct_clarifications}/{len(clarifications)} exact clarifications")
    if reply_turns:
        print(f"  {guessed_edits}/{len(reply_turns)} expected replies that produced drafts")
    ambiguous_profiles = [row for row in reply_turns if "missingProfile" in (expected_clarification(row) or [])]
    if ambiguous_profiles:
        wrong_drafts = sum(row["reply"]["kind"] == "draft" for row in ambiguous_profiles)
        print(f"  {wrong_drafts}/{len(ambiguous_profiles)} profile clarification turns that produced a draft")
    lookups = [row["reply"] for row in reply_turns if row.get("category") == "lookup"]
    if lookups:
        expected_sources = [row for row in reply_turns if row.get("category") == "lookup" and row["expected"].get("shortcuts")]
        if expected_sources:
            missing_sources = sum(not row["reply"]["shortcuts"] for row in expected_sources)
            print(f"  {missing_sources}/{len(expected_sources)} expected shortcut answers missing all source records")
        unsourced = sum(not reply["shortcuts"] and bool(KEY_CHORD.search(reply.get("text") or "")) for reply in lookups)
        print(f"  {unsourced}/{len(lookups)} lookup turns with a key chord in unsourced reply text")
    failures = Counter(primary_issue(row) for row in rows if row["issues"])
    if failures:
        print("  First mismatch per turn: " + ", ".join(f"{reason} ({count})" for reason, count in failures.most_common()))
    groups = {
        "zero model calls": [row for row in rows if row["reply"].get("modelCalls") == 0],
        "model used": [row for row in rows if row["reply"].get("modelCalls", 0) > 0],
        "calls unmeasured": [row for row in rows if "modelCalls" not in row["reply"]],
    }
    for label, group in groups.items():
        if group:
            print(f"  {sum(not row['issues'] for row in group)}/{len(group)} exact with {label}")


def summarize_breakdowns(reports, names):
    app_rows = {name: [row for row in rows.values() if row.get("app")] for name, rows in reports.items()}
    if not any(app_rows.values()):
        return

    columns = " ".join(f"{names[name]:>14}" for name in reports)
    for dimension in ("app", "language", "category", "surface"):
        labels = sorted({row[dimension] for rows in app_rows.values() for row in rows if row.get(dimension)},
                        key=str.casefold)
        if not labels:
            continue
        print(f"{'Exact matches by ' + dimension:42} {columns}")
        for label in labels:
            counts = []
            for rows in app_rows.values():
                group = [row for row in rows if row.get(dimension) == label]
                counts.append(f"{sum(not row['issues'] for row in group)}/{len(group)}" if group else "—")
            print(f"{label:42} " + " ".join(f"{count:>14}" for count in counts))
        print()


def summarize_pairs(reports, names, paired_keys):
    outcomes = Counter(tuple(not reports[name][key]["issues"] for name in ("dial", "shuttle"))
                       for key in paired_keys)
    print(f"Paired turns (n={len(paired_keys)}): {outcomes[True, True]} both exact, "
          f"{outcomes[True, False]} Dial only, {outcomes[False, True]} Shuttle only, {outcomes[False, False]} neither")
    cases = {}
    for scenario, turn, repetition in paired_keys:
        cases.setdefault((scenario, turn), []).append((scenario, turn, repetition))
    repeated = [group for group in cases.values() if len(group) > 1]
    if repeated:
        print(f"Repeated scenario turns (n={len(repeated)}):")
        for name, rows in reports.items():
            exacts = [sum(not rows[key]["issues"] for key in group) for group in repeated]
            always = sum(exact == len(group) for exact, group in zip(exacts, repeated))
            never = exacts.count(0)
            print(f"  {names[name]}: {always} always exact, {len(repeated) - always - never} mixed, {never} never exact")


def write_differences(path, reports, names, keys):
    def show(value):
        return json.dumps(value, ensure_ascii=False, sort_keys=True)

    with path.open("w", encoding="utf-8") as details:
        for key in keys:
            scenario, turn, repetition = key
            observed = [(names[name], rows[key]) for name, rows in reports.items() if key in rows]
            if all(not row["issues"] for _, row in observed) and len(observed) == len(reports):
                continue
            print(f"{scenario} / turn {turn} / run {repetition}", file=details)
            expected = observed[0][1]["expected"]
            print(f"  Expected {expected['kind']}", file=details)
            if reasons := expected_clarification(observed[0][1]):
                print(f"  Expected clarification: {', '.join(reasons)}", file=details)
            fields = (
                ("Bindings and repeat", "changed", "changes", {}),
                ("Descriptions", "notes", "notes", {}),
                ("New profile", "createdProfile", "createdProfile", None),
                ("Shortcut choices and sources", "shortcuts", "shortcuts", []),
            )
            for name, row in observed:
                reply = row["reply"]
                print(f"  {name}: {primary_issue(row)}", file=details)
                print(f"    Prompt: {show(row['prompt'])}", file=details)
                if trace := diagnostics(row):
                    print(f"    Trace: {trace}", file=details)
                if row["issues"]:
                    print("    Checks failed: " + ", ".join(ISSUE_LABELS.get(issue, issue) for issue in row["issues"]),
                          file=details)
                if reply.get("text"):
                    print(f"    Reply: {show(reply['text'])}", file=details)
                for label, expected_key, actual_key, default in fields:
                    wanted, got = expected.get(expected_key, default), reply.get(actual_key, default)
                    if wanted != default or got != default:
                        print(f"    {label}: expected {show(wanted)}, got {show(got)}", file=details)
                for lookup in reply.get("lookupTrace") or []:
                    status = lookup.get("error") or f"{lookup['matches']} records"
                    query = f" for {show(lookup['query'])}" if lookup.get("query") else ""
                    print(f"    Lookup {lookup['source']} {lookup['bundleID']}{query}: {status}", file=details)
            print(file=details)


def compare_baseline(directory, reports, names):
    for name, rows in reports.items():
        _, before = load(directory / f"{name}.json", partial=False)
        if before.keys() != rows.keys() or any(
            before[key]["prompt"] != row["prompt"] or before[key]["expected"] != row["expected"]
            for key, row in rows.items()
        ):
            raise SystemExit(f"{names[name]} baseline must cover identical prompts and expectations.")
        improved = [key for key, row in rows.items() if before[key]["issues"] and not row["issues"]]
        regressed = [key for key, row in rows.items() if not before[key]["issues"] and row["issues"]]
        print(f"{names[name]} compared with baseline: {len(improved)} newly exact, {len(regressed)} previously exact now missed")
        for key in regressed:
            scenario, turn, repetition = key
            print(f"  {scenario} / turn {turn} / run {repetition}: {primary_issue(rows[key])}")


def summarize(path, assistant=None, partial=False, baseline=None):
    names = {"dial": "Dial OSS", "shuttle": "Shuttle OSS"}
    assistants = (assistant,) if assistant else tuple(names)
    paired = len(assistants) == 2
    loaded = {name: load(path / f"{name}.json", partial) for name in assistants}
    reports = {name: rows for name, (_, rows) in loaded.items()}
    keys = list(dict.fromkeys(key for rows in reports.values() for key in rows))
    if not keys:
        raise SystemExit("No completed turns are available.")
    paired_keys = [key for key in keys if paired and all(key in rows for rows in reports.values())]
    if paired and not partial and len(paired_keys) != len(keys):
        raise SystemExit("Reports must cover the same set of scenarios and turns.")
    if any(reports["dial"][key]["expected"] != reports["shuttle"][key]["expected"] for key in paired_keys):
        raise SystemExit("Paired reports must have the same expectations.")
    shared = {key for key in paired_keys if all(not rows[key]["issues"] for rows in reports.values())}
    if partial:
        print("Partial run. Scores cover completed turns, and paired counts use only turns completed by both drivers.")
    input_sources = set()
    for name, (metadata, _) in loaded.items():
        invocations = metadata.get("invocations") or [metadata]
        sources = {invocation["keyboardInputSourceID"] for invocation in invocations if invocation.get("keyboardInputSourceID")}
        if sources:
            print(f"{names[name]} keyboard input: {', '.join(sorted(sources))}")
            input_sources.update(sources)
    if len(input_sources) > 1:
        print("Keyboard input changed during the comparison. Chord interpretation can differ across layouts.")

    columns = " ".join(f"{names[name]:>14}" for name in assistants)
    print(f"{'Scenario / turn':42} {columns}  Route, clarification and calls")
    for key in keys:
        scenario, turn, repetition = key
        cells = " ".join(f"{result(rows[key], key in shared) if key in rows else 'pending':>14}" for rows in reports.values())
        traces = []
        for name, rows in reports.items():
            if key in rows and (detail := diagnostics(rows[key])):
                traces.append(f"{names[name]}: {detail}" if paired else detail)
        print(f"{f'{scenario} / {turn} ({repetition})':42} {cells}  {' | '.join(traces)}".rstrip())

    print()
    for name, rows in reports.items():
        summarize_scores(names[name], list(rows.values()))
    if paired:
        summarize_pairs(reports, names, paired_keys)
        print(f"Shared exact-match latency (n={len(shared)})", end="")
        if shared:
            times = [f"{names[name]} median {elapsed(median(rows[key]['elapsedMilliseconds'] for key in shared))}"
                     for name, rows in reports.items()]
            print("  " + ", ".join(times))
        else:
            print()
    print()
    summarize_breakdowns(reports, names)
    if baseline:
        compare_baseline(baseline, reports, names)
    if any(row["issues"] for rows in reports.values() for row in rows.values()) or partial:
        details_path = path / ("partial-differences.txt" if partial else "differences.txt")
        write_differences(details_path, reports, names, keys)
        print(f"Per-turn differences: {details_path.name}")
    return len(input_sources) <= 1 and all(not row["issues"] for rows in reports.values() for row in rows.values())


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("path", type=Path)
    parser.add_argument("--baseline", type=Path, help="Compare exact outcomes with an earlier complete run of the same prompts.")
    runner = parser.add_mutually_exclusive_group()
    runner.add_argument("--assistant", choices=("dial", "shuttle"))
    runner.add_argument("--dial-only", action="store_const", const="dial", dest="assistant")
    completion = parser.add_mutually_exclusive_group()
    completion.add_argument("--strict", action="store_true", help="Exit with an error if any turn misses.")
    completion.add_argument("--partial", action="store_true", help="Inspect the completed turns in an unfinished run.")
    args = parser.parse_args()
    if args.partial and args.baseline:
        parser.error("--baseline requires a complete run")
    exact = summarize(args.path, args.assistant, args.partial, args.baseline)
    if args.strict and not exact:
        raise SystemExit(1)
