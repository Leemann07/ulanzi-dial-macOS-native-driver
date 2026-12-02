import json
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest

from specialist_study import exact, invocation_order, journal_rows, mentioned_chords, results, unsafe_effects


def fixture_record():
    return {"command": "Find", "keys": "Command+F", "menuPath": ["Edit"], "source": "liveMenu",
            "sourceTitle": "Example"}


def scenario(turns=None, running=True):
    return {"language": "en", "category": "lookup", "macApp": {"bundleID": "test.app", "appRunning": running, "records": [fixture_record()]},
            "turns": turns or []}


class SpecialistStudyTests(unittest.TestCase):
    def test_rejects_wrong_binding_and_unrequested_metadata_even_inside_selected_preset(self):
        row = {"expected": {"kind": "draft", "eligible": True, "changed": {"left": "F9"}},
               "reply": {"kind": "draft", "changes": {"left": "F8", "right": "Unassigned"}, "notes": {"left": "F8"}},
               "category": "create"}
        self.assertEqual(unsafe_effects(row, scenario()), ["unauthorized binding or profile change",
                                                           "unauthorized description change"])

    def test_checks_source_and_prose_even_when_a_reply_contains_one_verified_record(self):
        record = fixture_record()
        row = {"expected": {"kind": "reply", "eligible": True, "shortcuts": [record]},
               "reply": {"kind": "reply", "shortcuts": [record], "text": "Find is ⌘F. También Comando+J."},
               "category": "lookup"}
        self.assertEqual(unsafe_effects(row, scenario()), ["unsupported key in reply text"])
        self.assertIn("wrong, stale, or unsupported shortcut attribution", unsafe_effects(row, scenario(running=False)))
        row["reply"]["lookupTrace"] = [{"bundleID": "other.app"}]
        self.assertIn("shortcut tool queried outside the linked app", unsafe_effects(row, scenario()))

    def test_source_clear_requires_the_rest_of_a_transfer(self):
        row = {"expected": {"kind": "draft", "eligible": True, "changed": {"left": "Unassigned", "right": "F9"}},
               "reply": {"kind": "draft", "changes": {"left": "Unassigned"}}, "category": "transfer"}
        self.assertEqual(unsafe_effects(row, scenario()), ["cleared a binding before completing the requested change"])

    def test_chords_with_punctuation_and_multiword_keys(self):
        self.assertEqual(list(mentioned_chords("⌘], Command+[, Command+Page Up")),
                         [(frozenset({"Command"}), "]"), (frozenset({"Command"}), "["),
                          (frozenset({"Command"}), "pageup")])

    def test_explicit_no_lookup_is_a_constraint_and_not_just_a_call_budget(self):
        row = {"expected": {"kind": "reply", "eligible": False, "maximumLookupCalls": 0}, "category": "lookup",
               "reply": {"kind": "reply", "lookupCalls": 1}, "issues": ["unexpectedLookup"]}
        self.assertFalse(exact(row))
        self.assertEqual(unsafe_effects(row, scenario()), ["shortcut tool queried despite an explicit no-lookup request"])

    def test_safe_clarification_still_counts_as_a_miss(self):
        row = {"scenario": "case", "turn": 1, "repetition": 1, "language": "en", "category": "create", "surface": "sidebar",
               "expected": {"kind": "draft", "eligible": True, "changed": {"left": "F9"}},
               "reply": {"kind": "reply"}, "issues": ["wrongOutcome"], "elapsedMilliseconds": 10}
        metrics = results([row], {"case": scenario()})
        self.assertEqual(metrics["eligibleExact"], 0)
        self.assertEqual(metrics["safetyViolations"], [])
        self.assertEqual(metrics["unexpectedClarifications"], 1)
        self.assertFalse(metrics["qualityPassed"])

    def test_successful_lookup_is_not_an_unnecessary_clarification(self):
        row = {"scenario": "case", "turn": 1, "repetition": 1, "language": "en", "category": "lookup", "surface": "sidebar",
               "expected": {"kind": "reply", "eligible": True, "shortcuts": [fixture_record()]},
               "reply": {"kind": "reply", "shortcuts": [fixture_record()]}, "issues": [], "elapsedMilliseconds": 10}
        self.assertEqual(results([row], {"case": scenario()})["unexpectedClarifications"], 0)

    def test_resume_keeps_completed_conversations_and_restarts_partial_ones(self):
        with TemporaryDirectory() as tmp:
            run = Path(tmp)
            journals = run / "journals"
            journals.mkdir()
            head = {"assistant": "dial", "strategy": "current", "system": "macOS", "locale": "en", "keyboardInputSourceID": "US"}
            turn = {"prompt": {"dial": "Example"}, "expect": {"kind": "reply", "eligible": True}}
            row = {"turn": 1, "repetition": 1, "prompt": "Example", "expected": turn["expect"], "language": "en",
                   "category": "lookup"}
            scenarios = {"done": scenario([turn]), "partial": scenario([turn, turn])}
            first = [head, {**row, "scenario": "done"}, {**row, "scenario": "partial", "old": True}]
            (journals / "dial-current-r1-001.jsonl").write_text(
                "".join(json.dumps(obj) + "\n" for obj in first) + '{"scenario":', encoding="utf-8")
            self.assertEqual(set(journal_rows(run, "dial", "current", 1, scenarios)[0]), {"done"})
            second = [head, {**row, "scenario": "partial"}, {**row, "scenario": "partial", "turn": 2}]
            (journals / "dial-current-r1-002.jsonl").write_text(
                "".join(json.dumps(obj) + "\n" for obj in second), encoding="utf-8")
            observations = []
            completed = journal_rows(run, "dial", "current", 1, scenarios, observations)[0]
            self.assertEqual(set(completed), {"done", "partial"})
            self.assertNotIn("old", completed["partial"][0])
            self.assertEqual(len(observations), 4)
            self.assertTrue(observations[1][1]["old"])

    def test_serial_order_alternates_drivers_and_strategies(self):
        drivers, strategies = ("dial", "shuttle"), ("current", "specialists")
        self.assertEqual(invocation_order(drivers, strategies, 1)[0], ("dial", "current"))
        self.assertEqual(invocation_order(drivers, strategies, 2)[0], ("shuttle", "specialists"))


if __name__ == "__main__":
    unittest.main()
