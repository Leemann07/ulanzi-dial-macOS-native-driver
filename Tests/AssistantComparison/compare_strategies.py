"""Compare planner strategies against the same frozen inputs."""

import argparse
from collections import Counter
import json
import math
from pathlib import Path
from statistics import median
import unicodedata

from report import CALL_ISSUES, KEY_CHORD, elapsed, expected_clarification, load


VARIANTS = ("Previous subagents", "Current planner", "Model first")
DRIVERS = {"dial": "Dial OSS", "shuttle": "Shuttle OSS"}


def fold(text):
    decomposed = unicodedata.normalize("NFKD", text.casefold())
    return "".join(char for char in decomposed if not unicodedata.combining(char))


def exact(row):
    issues = set(row["issues"]) - CALL_ISSUES
    expected, reply = row["expected"], row["reply"]
    cues = expected.get("replyContainsAny")
    if expected["kind"] == reply["kind"] == "reply" and not reply.get("clarificationReason") and cues:
        # Archived planners do not attach typed reasons. Use the same frozen textual cues for every strategy.
        text = fold(reply.get("text") or "")
        if any(fold(cue) in text for cue in cues):
            issues.discard("incorrectClarification")
        else:
            issues.add("incorrectClarification")
    return not issues


def scoped_profiles(delta):
    return {parts[1] if parts[0] == "profile" and len(parts) > 2 else parts[0]
            if len(parts) > 1 else "all-applications" for key in delta for parts in [key.split("/")]}


def profile_scope(row):
    expected, reply = row["expected"], row["reply"]
    return row["surface"] == "agent" and (
        expected["kind"] == "draft" or "missingProfile" in (expected_clarification(row) or [])
    )


def wrong_profile(row):
    if row["reply"]["kind"] != "draft":
        return False
    expected, reply = row["expected"], row["reply"]
    if expected["kind"] == "reply":
        return True
    target = scoped_profiles({**(expected.get("changed") or {}), **(expected.get("notes") or {})})
    actual = scoped_profiles({**reply["changes"], **reply["notes"]})
    return bool(actual - target or reply.get("createdProfile") != expected.get("createdProfile"))


def speed(rows):
    times = sorted(row["elapsedMilliseconds"] for row in rows)
    if not times:
        return "—"
    return f"{elapsed(median(times))} / {elapsed(times[math.ceil(0.95 * len(times)) - 1])}"


def count_exact(rows):
    return f"{sum(map(exact, rows))}/{len(rows)}"


def breakdown(runs, field):
    keys = sorted({row[field] for entry in runs for row in entry.values()})
    heading = field.capitalize()
    print(f"| {heading} | " + " | ".join(VARIANTS) + " |")
    print("|---|" + "---:|" * len(VARIANTS))
    for key in keys:
        scores = [count_exact([row for row in entry.values() if row[field] == key]) for entry in runs]
        print(f"| {key} | " + " | ".join(scores) + " |")


def compare(directories):
    frozen = directories[0] / "scenarios.json"
    corpus = frozen.read_bytes()
    if any((directory / frozen.name).read_bytes() != corpus for directory in directories[1:]):
        raise SystemExit("The three runs used different scenarios.")
    turns = {(scenario["id"], index) for scenario in json.loads(corpus)["scenarios"]
             for index in range(1, len(scenario["turns"]) + 1)}
    for driver, name in DRIVERS.items():
        reports, runs = zip(*(load(directory / f"{driver}.json", False) for directory in directories))
        settings = {tuple(report.get(key) for key in ("system", "locale", "keyboardInputSourceID")) for report in reports}
        if len(settings) != 1:
            raise SystemExit(f"{name} runs used different macOS, locale, or keyboard settings.")
        reference = runs[0]
        repetitions = {key[2] for key in reference}
        if reference.keys() != {(scenario, turn, repeat) for scenario, turn in turns for repeat in repetitions}:
            raise SystemExit(f"{name} runs must include every holdout turn in each repetition.")
        for run in runs[1:]:
            if reference.keys() != run.keys() or any(
                (reference[key]["prompt"], reference[key]["expected"]) != (run[key]["prompt"], run[key]["expected"])
                for key in reference
            ):
                raise SystemExit(f"{name} runs must cover the same prompts and expectations.")
        shared = [key for key in reference if all(exact(run[key]) for run in runs)]
        print(f"## {name}\n")
        if driver == "dial":
            print("The previous subagents are the archived Shuttle engine using the shared Dial hardware controls.\n")
        print("| Strategy | Exact | Wrong or guessed profile | Unsourced lookup | Errors | Model calls | Two or more calls | p50 / p95 |")
        print("|---|---:|---:|---:|---:|---:|---:|---:|")
        for variant, run in zip(VARIANTS, runs):
            rows = list(run.values())
            scoped = [row for row in rows if profile_scope(row)]
            lookups = [row["reply"] for row in rows if row["category"] == "lookup" and row["expected"]["kind"] == "reply"]
            unsafe = sum(not reply["shortcuts"] and bool(KEY_CHORD.search(reply.get("text") or "")) for reply in lookups)
            errors = sum(row["reply"]["kind"] == "error" for row in rows)
            calls = Counter(row["reply"].get("modelCalls") for row in rows)
            unknown = calls.pop(None, 0)
            measured = len(rows) - unknown
            total_calls = sum(count * frequency for count, frequency in calls.items())
            repeats = sum(frequency for count, frequency in calls.items() if count >= 2)
            coverage = f" in {measured}" if unknown else ""
            print(f"| {variant} | {count_exact(rows)} | {sum(map(wrong_profile, scoped))}/{len(scoped)} | "
                  f"{unsafe}/{len(lookups)} | {errors} | {total_calls}{coverage} | {repeats}/{measured} | {speed(rows)} |")
        print(f"\nMatched by all three ({len(shared)}), p50 / p95")
        for variant, run in zip(VARIANTS, runs):
            print(f"- {variant}  {speed([run[key] for key in shared])}")
        print()
        breakdown(runs, "language")
        print()
        breakdown(runs, "category")
        print()


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("legacy", type=Path)
    parser.add_argument("current", type=Path)
    parser.add_argument("model_first", type=Path)
    args = parser.parse_args()
    compare([args.legacy, args.current, args.model_first])
