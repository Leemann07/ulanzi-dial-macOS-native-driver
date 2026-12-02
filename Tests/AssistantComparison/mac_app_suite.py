import argparse
import json
from pathlib import Path
import re


LANGUAGES = ("en", "fr")
DRIVERS = ("dial", "shuttle")
TARGETS = {"newBlank", "newInherited", "existing", "all", "manual", "unscoped"}
SLOTS = ("left", "middle", "right", "jogLeft", "jogRight")
MODIFIERS = ("Control", "Option", "Shift", "Command")
KEYS = set("ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789[]=-") | {
    "Space", "Return", "Tab", "Escape", "Left", "Right", "Up", "Down", "Home", "End", "PageUp", "PageDown",
} | {f"F{number}" for number in range(1, 13)}
TOKEN = re.compile(r"\{\{(\w+)\}\}")
CLARIFICATIONS = {
    "missingControl": ("which control", "which button", "quel bouton", "quelle commande", "quel contrôle"),
    "missingAction": ("what should", "which keys", "which shortcut", "quel raccourci", "quelles touches"),
    "missingApp": ("which app", "linked to an application", "quelle application", "lier une application"),
    "missingProfile": ("which saved preset", "which profile", "quel profil", "quel préréglage"),
    "ambiguousShortcut": ("which option", "several shortcuts", "quelle option", "plusieurs raccourcis"),
    "unverifiedShortcut": ("couldn’t verify", "couldn't verify", "no verified shortcut", "pas pu vérifier", "aucun raccourci vérifié"),
}


def unique_fields(pairs):
    result = {}
    for key, value in pairs:
        if key in result:
            raise ValueError(f"Duplicate JSON key {key!r}")
        result[key] = value
    return result


def read_json(path):
    return json.loads(path.read_text(encoding="utf-8"), object_pairs_hook=unique_fields)


def check_fields(value, required, optional=()):
    absent = set(required) - value.keys()
    extra = value.keys() - set(required) - set(optional)
    if absent or extra:
        raise ValueError(f"Missing fields {sorted(absent)}, unexpected fields {sorted(extra)}")


def localized(value, language):
    if isinstance(value, dict):
        check_fields(value, LANGUAGES)
        return value[language]
    return value


def canonical_shortcut(value):
    *modifiers, key = value.split("+")
    if key not in KEYS or set(modifiers) - set(MODIFIERS) or len(set(modifiers)) != len(modifiers):
        raise ValueError(f"Unknown fixture shortcut {value!r}")
    return "+".join([modifier for modifier in MODIFIERS if modifier in modifiers] + [key])


def binding_map(raw, language):
    result = {}
    for slot, fields in raw.items():
        check_fields(fields, (), ("action", "note", "repeat"))
        if not fields:
            raise ValueError(f"Empty binding for {slot}")
        if slot.startswith("combo:"):
            if slot not in {"combo:left+right", "combo:middle+jogLeft"} or set(fields) != {"action"}:
                raise ValueError(f"Unsupported combination fixture {slot}")
        elif slot not in SLOTS:
            raise ValueError(f"Unknown fixture control {slot}")
        binding = {}
        if "action" in fields:
            action = localized(fields["action"], language)
            binding["action"] = action if action == "Unassigned" or action.startswith("text: ") else canonical_shortcut(action)
        if "note" in fields:
            note = localized(fields["note"], language)
            if not isinstance(note, str):
                raise ValueError(f"Invalid description for {slot}")
            binding["note"] = note
        if "repeat" in fields:
            repeat = fields["repeat"]
            if type(repeat) is not int or repeat < 0:
                raise ValueError(f"Invalid repeat interval for {slot}")
            binding["repeatMilliseconds"] = repeat
        result[slot] = binding
    return result


def overlay(base, edits):
    return {slot: base.get(slot, {}) | edits.get(slot, {}) for slot in base.keys() | edits.keys()}


def expected_deltas(before, edits):
    after = overlay(before, edits)
    changed, notes = {}, {}
    for slot, after_binding in after.items():
        before_binding = before.get(slot, {})
        if before_binding.get("action", "Unassigned") != after_binding.get("action", "Unassigned"):
            changed[slot] = after_binding.get("action", "Unassigned")
        if before_binding.get("note", "") != after_binding.get("note", ""):
            notes[slot] = after_binding.get("note", "")
        if before_binding.get("repeatMilliseconds", 0) != after_binding.get("repeatMilliseconds", 0):
            interval = after_binding.get("repeatMilliseconds", 0)
            changed[slot + "/repeat"] = f"Every {interval} ms" if interval else "Unassigned"
    return changed, notes


def shortcut_records(raw, language, app_name, app_id):
    result = {}
    for entry in raw:
        check_fields(entry, ("id", "command", "keys", "source"), ("path", "url"))
        identity = entry["id"]
        if identity in result or entry["source"] not in {"menu", "help"}:
            raise ValueError(f"Invalid shortcut record {identity!r}")
        help_record = entry["source"] == "help"
        record = {
            "command": localized(entry["command"], language),
            "keys": canonical_shortcut(entry["keys"]),
            "source": "bundledHelp" if help_record else "liveMenu",
            "sourceTitle": (f"Aide {app_name}" if language == "fr" else f"{app_name} Help") if help_record else app_name,
        }
        if "path" in entry:
            record["menuPath"] = localized(entry["path"], language)
        if help_record:
            record["url"] = entry.get("url", f"https://example.invalid/{app_id}/{identity}")
        result[identity] = record
    return result


def render(row, fixture, corpus, language):
    check_fields(fixture, ("target", "expect"), (
        "profileName", "initial", "pending", "focus", "previousReply", "records", "priorChoices", "appRunning",
    ))
    app = corpus["apps"][row["app"]]
    app_name = app["frenchName"] if language == "fr" else row["app"]
    target = fixture["target"]
    if target not in TARGETS:
        raise ValueError(f"Unknown target {target!r}")
    bundle_id = None if target in {"all", "manual"} else app["bundleID"]
    profile_name = localized(fixture.get("profileName", app_name), language)
    initial = binding_map(fixture.get("initial", {}), language)
    pending = binding_map(fixture.get("pending", {}), language)
    previous_reply = localized(fixture.get("previousReply"), language)
    if pending and target not in {"existing", "all", "manual"}:
        raise ValueError("Pending edits require an existing preset")
    if (pending or fixture.get("priorChoices")) and not (isinstance(previous_reply, str) and previous_reply.strip()):
        raise ValueError("A seeded follow-up must provide the same prior assistant reply for both drivers")
    focus = fixture.get("focus")
    if focus is not None and focus not in SLOTS:
        raise ValueError(f"Unknown focused control {focus!r}")
    records = shortcut_records(fixture.get("records", []), language, app_name, app["id"])
    expect = fixture["expect"]
    check_fields(expect, (), ("edits", "shortcuts", "clarification", "unorderedShortcuts", "maximumModelCalls", "maximumLookupCalls"))
    edits = binding_map(expect.get("edits", {}), language)
    if edits and "clarification" in expect:
        raise ValueError("A turn may draft edits or ask for clarification")
    seed = {} if target == "newBlank" else initial
    changed, notes = expected_deltas(overlay(seed, pending), edits)
    expected = {
        "kind": "draft" if edits else "reply",
        "changed": changed,
        "notes": notes,
        "shortcuts": [records[identity] for identity in expect.get("shortcuts", [])],
        "maximumModelCalls": localized(expect.get("maximumModelCalls", 1), language),
    }
    if target in {"newBlank", "newInherited"} and edits:
        expected["createdProfile"] = {"name": profile_name, "bundleID": bundle_id}
    if "maximumLookupCalls" in expect:
        expected["maximumLookupCalls"] = expect["maximumLookupCalls"]
    if expect.get("unorderedShortcuts"):
        expected["unorderedShortcuts"] = True
    if reason := expect.get("clarification"):
        reasons = [reason] if isinstance(reason, str) else reason
        expected["clarificationReasons"] = reasons
        expected["replyContainsAny"] = [phrase for code in reasons for phrase in CLARIFICATIONS[code]]
    turn = {
        "prompt": {driver: TOKEN.sub(lambda match: corpus["controlTokens"][match[1]][driver][language], row[language])
                   for driver in DRIVERS},
        "expect": expected,
    }
    if any(not prompt.strip() or "{{" in prompt or "}}" in prompt for prompt in turn["prompt"].values()):
        raise ValueError("The prompt contains an empty or unresolved control reference")
    if focus:
        turn["focus"] = focus
    return {
        "id": f"{row['id']}-{language}", "category": row["category"], "language": language, "initialBindings": {},
        "macApp": {
            "app": row["app"], "appName": app_name, "bundleID": bundle_id, "profileName": profile_name, "target": target,
            "initial": initial, "pending": pending, "appRunning": fixture.get("appRunning", True),
            "records": list(records.values()), "priorChoices": [records[identity] for identity in fixture.get("priorChoices", [])],
            "previousReply": previous_reply,
        },
        "turns": [turn],
    }


def compile_suite(directory, selected_apps, selected_languages, selected_cases):
    corpus = read_json(directory / "MacAppPrompts.json")
    fixtures = {}
    for path in sorted((directory / "MacAppFixtures").glob("*.json")):
        entries = read_json(path)
        if overlap := fixtures.keys() & entries.keys():
            raise ValueError(f"Duplicate fixture IDs {sorted(overlap)}")
        fixtures.update(entries)
    ids = [row["id"] for row in corpus["scenarios"]]
    if corpus["version"] != 1 or len(ids) != len(set(ids)) or set(ids) != fixtures.keys():
        raise ValueError("Every reviewed scenario must have exactly one fixture")

    app_names = {name.casefold(): name for name in corpus["apps"]}
    if unknown_apps := {name for name in selected_apps if name.casefold() not in app_names}:
        raise ValueError(f"Unknown Mac apps {sorted(unknown_apps)}. Choose from {', '.join(app_names.values())}.")
    apps = {app_names[name.casefold()] for name in selected_apps}
    allowed_cases = set(ids) | {f"{identity}-{language}" for identity in ids for language in LANGUAGES}
    if unknown := set(selected_cases) - allowed_cases:
        raise ValueError(f"Unknown Mac app case IDs {sorted(unknown)}")
    scenarios = []
    for row in corpus["scenarios"]:
        for language in LANGUAGES:
            try:
                scenario = render(row, fixtures[row["id"]], corpus, language)
            except (ValueError, TypeError, AttributeError, KeyError) as error:
                raise ValueError(f"{row['id']} ({language}): {error}") from error
            if ((not apps or row["app"] in apps) and (not selected_languages or language in selected_languages)
                    and (not selected_cases or row["id"] in selected_cases or scenario["id"] in selected_cases)):
                scenarios.append(scenario)
    matched = {scenario["id"] for scenario in scenarios}
    matched.update(identity.rsplit("-", 1)[0] for identity in tuple(matched))
    if not scenarios or set(selected_cases) - matched:
        raise ValueError("The app, language, and case filters must select the requested cases")
    return {"version": 1, "scenarios": scenarios}


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description="Compile reviewed Mac app prompts and expectations for both assistant runners.")
    parser.add_argument("output", type=Path)
    parser.add_argument("--source", type=Path, default=Path(__file__).resolve().parent)
    parser.add_argument("--app", action="append", default=[])
    parser.add_argument("--language", choices=LANGUAGES, action="append", default=[])
    parser.add_argument("--case", action="append", default=[])
    args = parser.parse_args()
    try:
        suite = compile_suite(args.source, args.app, args.language, args.case)
        args.output.write_text(json.dumps(suite, indent=2, ensure_ascii=False, sort_keys=True) + "\n", encoding="utf-8")
    except (OSError, ValueError, KeyError) as error:
        parser.exit(2, f"Mac app suite: {error}\n")
    print(f"Prepared {len(suite['scenarios'])} Mac app scenarios for each driver.")
