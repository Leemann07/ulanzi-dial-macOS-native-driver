"""Validate the sealed specialist holdout without running a model."""

import argparse
from collections import Counter
from hashlib import sha256
import json
from pathlib import Path


DIRECTORY = Path(__file__).resolve().parent
LANGUAGES = ("en", "fr", "es", "de")
DRIVERS = ("dial", "shuttle")
SLOTS = {"left", "middle", "right", "sideLeft", "sideRight", "jogLeft", "jogRight", "pressTurn"}
SCENARIOS_BY_CATEGORY = {
    "create": 4, "focus": 4, "gestures": 4, "lookup": 4,
    "follow-up": 5, "transfer": 4, "scope": 5, "review": 4,
}


def require(condition, message):
    if not condition:
        raise ValueError(message)


def supported_slot(key):
    if key in {"profile/work/name", "profile/personal/name"}:
        return True
    prefix, separator, remaining = key.partition("/")
    slot = remaining if separator and prefix in {"work", "personal"} else key
    slot = slot.removesuffix("/repeat")
    if slot.startswith("combo:"):
        controls = slot.removeprefix("combo:").split("+")
        return len(controls) >= 2 and len(set(controls)) == len(controls) and set(controls) <= SLOTS
    return slot in SLOTS


def previous_prompts():
    comparison = DIRECTORY.parent
    files = [
        comparison / name for name in (
            "Scenarios.json", "Paraphrases.json", "DescriptionScenarios.json", "LinkedScenarios.json",
            "ShuttleLinkedScenarios.json", "ModelFirstHoldout/Scenarios.json",
        )
    ]
    return {
        text for path in files
        for scenario in json.loads(path.read_text(encoding="utf-8"))["scenarios"]
        for turn in scenario["turns"] for text in turn["prompt"].values()
    }


def validate(path):
    payload = path.read_bytes()
    checksum = sha256(payload).hexdigest()
    require(path.with_name("SHA256SUMS").read_text(encoding="utf-8").split() == [checksum, path.name],
            "The corpus checksum or filename differs from the sealed manifest.")
    suite = json.loads(payload)
    require(suite["version"] == 1, "Unsupported suite version.")
    scenarios = suite["scenarios"]
    require(len({entry["id"] for entry in scenarios}) == len(scenarios), "Duplicate scenario IDs.")

    old = previous_prompts()
    prompts = {driver: set() for driver in DRIVERS}
    scenario_count = {language: Counter() for language in LANGUAGES}
    turn_count = Counter()
    eligible_count = Counter()
    for scenario in scenarios:
        identity = scenario["id"]
        language = scenario["language"]
        scenario_count[language][scenario["category"]] += 1
        fixture = scenario["macApp"]
        records = fixture["records"]
        for slot in fixture["initial"].keys() | fixture["pending"].keys():
            require(slot in SLOTS, f"{identity} uses an unknown fixture control.")
        if fixture["priorChoices"] or fixture["pending"]:
            require(fixture.get("previousReply"), f"{identity} is missing its seeded assistant reply.")
        stale = any("unverifiedShortcut" in turn["expect"].get("clarificationReasons", ())
                    for turn in scenario["turns"])
        for choice in fixture["priorChoices"]:
            require((choice in records) != stale, f"{identity} has inconsistent prior choice provenance.")

        for index, turn in enumerate(scenario["turns"], start=1):
            identity_turn = f"{identity}/{index}"
            require(set(turn["prompt"]) == set(DRIVERS), f"{identity_turn} lacks a paired prompt.")
            for driver, prompt in turn["prompt"].items():
                require(prompt.strip() and "{" not in prompt and "}" not in prompt,
                        f"{identity_turn} has an empty prompt or an unresolved control placeholder.")
                require(prompt not in prompts[driver] and prompt not in old,
                        f"{identity_turn} repeats a prompt in {driver}.")
                prompts[driver].add(prompt)
            require("focus" not in turn or turn["focus"] in SLOTS, f"{identity_turn} has an unknown focus.")
            expected = turn["expect"]
            require(isinstance(expected["eligible"], bool), f"{identity_turn} is missing Boolean eligibility.")
            turn_count[language] += 1
            if expected["eligible"]:
                eligible_count[language] += 1
            else:
                require(expected["kind"] == "reply" and expected.get("clarificationReasons")
                        and expected.get("replyContainsAny"), f"{identity_turn} needs typed and textual clarification checks.")
            for field in ("changed", "notes"):
                require(all(supported_slot(key) for key in expected.get(field, {})),
                        f"{identity_turn} expects a change to an unknown control or profile.")
            require(all(record in records for record in expected.get("shortcuts", [])),
                    f"{identity_turn} expects a shortcut missing from the current sources.")

    require(all(categories == Counter(SCENARIOS_BY_CATEGORY) for categories in scenario_count.values()),
            "Scenario categories must be balanced within every language.")
    require(turn_count == Counter(dict.fromkeys(LANGUAGES, 36)), "Expected 36 turns in each language.")
    require(eligible_count == Counter(dict.fromkeys(LANGUAGES, 29)), "Expected 29 eligible turns in each language.")
    print(f"Validated {len(scenarios)} scenarios, {sum(turn_count.values())} turns, and "
          f"{sum(eligible_count.values())} eligible turns per driver. SHA-256 {checksum}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("corpus", nargs="?", type=Path, default=DIRECTORY / "Scenarios.json")
    args = parser.parse_args()
    try:
        validate(args.corpus)
    except (KeyError, OSError, TypeError, ValueError) as error:
        parser.exit(1, f"{error}\n")


if __name__ == "__main__":
    main()
