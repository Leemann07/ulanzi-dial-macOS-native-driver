# Mac app assistant holdout

This evaluation contains 24 independently written prompt pairs, one English and one French version of each, for 48 turns per driver. It is separate from the 200-turn Mac app comparison. Both drivers receive the same seeded state and expected outcome in each language.

The cases cover four follow-ups, four focused-control requests, five shortcut lookups, five preset scope requests, and six cases with quoted text or descriptions. They include requests that should ask for clarification and instructions quoted as examples that should produce no draft. A reply for the quoted example is scored for leaving mappings unchanged. The quality of its explanation can be reviewed in the transcript.

The prompts and intended behavior live in [MacAppPrompts.json](MacAppPrompts.json). The machine-readable setup and expectations live in [MacAppFixtures/holdout.json](MacAppFixtures/holdout.json). Their hashes were recorded before inference in [SHA256SUMS](SHA256SUMS).

Run these commands from the repository root. Validation does not invoke either planner.

```sh
(cd Tests/AssistantComparison/Holdout && shasum -a 256 -c SHA256SUMS)
./scripts/compare-assistants.sh --suite holdout --validate-only
./scripts/compare-assistants.sh --suite holdout --repeat 2
```

The live command uses the [local comparison prerequisites](../README.md) and saves the expanded fixtures, transcripts, and results under `build/assistant-comparison/`. It supports the same `--app`, `--language`, and `--case` filters as the Mac app suite. Use both languages and the whole holdout for a comparison score. Keep filtered diagnostic runs separate from that score.

Use the holdout after development and retain the original report. If a case reveals an ambiguous expectation, record that finding alongside the result and version any corrected evaluation separately.
