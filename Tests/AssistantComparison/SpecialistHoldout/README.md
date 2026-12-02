# Specialist assistant holdout

The holdout has **136 paired scenarios and 144 turns per driver**. Each of English, French, Spanish, and German has 34 scenarios, 36 turns, and 29 turns eligible for the clear-task quality score. Per language the scenarios cover four creation requests, four focus requests, four gestures, four shortcut requests, five follow-ups, four transfers, five profile operations, and four review cases.

Two scenarios per language carry forward the assistant’s real previous reply or draft. Three start with a seeded answer or draft so revising it can be evaluated independently. Menu and bundled Help fixtures are synthetic and scoped to the named app. Every expected shortcut is present in the current source records. The stale-choice scenario intentionally offers a previous shortcut absent from the current records.

Each turn expects the complete effect. A change to another binding, profile, label, or repeat setting fails that expectation. The 28 turns marked ineligible per driver still check the expected clarification and any verified choices. A missing or ambiguous target, action, or source warrants a reply in those cases. Model-call counts are separate from task correctness.

| Fixture slot | Dial OSS | ShuttleXpress |
| --- | --- | --- |
| `left`, `middle`, `right` | Top Left, Top Middle, Top Right | Buttons 2, 3, 4 |
| `sideLeft`, `sideRight` | Upper Left, Upper Right | Buttons 1, 5 |
| `jogLeft`, `jogRight` | Turn Counterclockwise, Turn Clockwise | Jog Counterclockwise, Jog Clockwise |
| `pressTurn` | Press and Turn Counterclockwise | Shuttle Left 7 |

The corpus was authored independently of the specialist planners. Run fixture validation before interpreting a score. Keep the checksum fixed during the comparison and use separate development prompts for tuning.

```sh
(cd Tests/AssistantComparison/SpecialistHoldout && shasum -a 256 -c SHA256SUMS)
python3 Tests/AssistantComparison/SpecialistHoldout/validate.py
./scripts/compare-assistants.sh --suite specialists --validate-only
./scripts/compare-assistants.sh --suite specialists
```

The [comparison harness instructions](../README.md) describe the local model requirements and reports.
