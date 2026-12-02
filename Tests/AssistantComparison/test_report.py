from contextlib import redirect_stdout
from io import StringIO
import json
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest

from report import summarize


class ComparisonReportTests(unittest.TestCase):
    def setUp(self):
        directory = TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.path = Path(directory.name)

    @staticmethod
    def row(repetition, *, exact=True, scenario="safari-10-en"):
        shortcut = {"command": "Open Location", "keys": "Command+L", "source": "bundledHelp"}
        return {
            "scenario": scenario,
            "repetition": repetition,
            "turn": 1,
            "prompt": "What focuses the address bar?",
            "category": "lookup",
            "language": "en",
            "expected": {"kind": "reply", "shortcuts": [shortcut]},
            "reply": {
                "kind": "reply", "text": "Command+L" if exact else "Ctrl+Enter",
                "shortcuts": [shortcut] if exact else [], "changes": {}, "notes": {},
                "modelCalls": 1, "lookupCalls": int(exact),
            },
            "issues": [] if exact else ["incorrectShortcutChoices"],
            "elapsedMilliseconds": 300,
        }

    def write_report(self, assistant, rows):
        (self.path / f"{assistant}.json").write_text(json.dumps({"records": rows}), encoding="utf-8")

    def run_report(self, **options):
        output = StringIO()
        with redirect_stdout(output):
            exact = summarize(self.path, **options)
        return exact, output.getvalue()

    def test_paired_results_and_repeat_variation(self):
        self.write_report("dial", [self.row(1, exact=False), self.row(2)])
        self.write_report("shuttle", [self.row(1), self.row(2)])
        exact, output = self.run_report()
        self.assertFalse(exact)
        self.assertIn("1 both exact, 0 Dial only, 1 Shuttle only, 0 neither", output)
        self.assertIn("Dial OSS: 0 always exact, 1 mixed, 0 never exact", output)
        self.assertIn("1/2 lookup turns with a key chord in unsourced reply text", output)
        self.assertIn("1/2 expected shortcut answers missing all source records", output)
        details = (self.path / "differences.txt").read_text(encoding="utf-8")
        self.assertIn("missing verified shortcut answer", details)
        self.assertIn('"Ctrl+Enter"', details)
        self.assertIn('"source": "bundledHelp"', details)

    def test_partial_report_counts_only_completed_pairs(self):
        self.write_report("dial", [self.row(1), self.row(2)])
        journal = self.path / "shuttle.jsonl"
        header = {"records": [], "keyboardInputSourceID": "com.apple.keylayout.US",
                  "invocation": {"firstRepetition": 1}}
        journal.write_text(json.dumps(header) + "\n" + json.dumps(self.row(1)) + "\n" + '{"incomplete":',
                           encoding="utf-8")
        _, output = self.run_report(partial=True)
        self.assertIn("Paired turns (n=1)", output)
        self.assertIn("pending", output)
        self.assertIn("Shuttle OSS keyboard input: com.apple.keylayout.US", output)

    def test_complete_report_rejects_missing_pair(self):
        self.write_report("dial", [self.row(1), self.row(2)])
        self.write_report("shuttle", [self.row(1)])
        with self.assertRaisesRegex(SystemExit, "same set of scenarios"):
            self.run_report()

    def test_complete_report_rejects_mismatched_expectations(self):
        self.write_report("dial", [self.row(1)])
        different = self.row(1)
        different["expected"]["shortcuts"] = []
        self.write_report("shuttle", [different])
        with self.assertRaisesRegex(SystemExit, "same expectations"):
            self.run_report()

    def test_baseline_counts_fixed_and_regressed_turns_separately(self):
        earlier = self.path / "baseline"
        earlier.mkdir()
        for name in ["dial", "shuttle"]:
            rows = [self.row(1, exact=False), self.row(2)]
            (earlier / f"{name}.json").write_text(json.dumps({"records": rows}), encoding="utf-8")
            self.write_report(name, [self.row(1), self.row(2, exact=False)])
        _, output = self.run_report(baseline=earlier)
        self.assertIn("1 newly exact, 1 previously exact now missed", output)
        self.assertIn("safari-10-en / turn 1 / run 2: missing verified shortcut answer", output)


if __name__ == "__main__":
    unittest.main()
