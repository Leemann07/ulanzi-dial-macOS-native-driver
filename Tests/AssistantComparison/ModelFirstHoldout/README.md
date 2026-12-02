# Multilingual assistant holdout

The suite contains 52 scenarios and 60 scored turns per driver. English, French, Spanish, and German each have 15 turns. In each language the suite tests three new mappings, four shortcut lookup and follow-up turns, three revisions, three requests involving the selected control, and two profile scope requests. Scenario inputs and expected effects are paired across Dial OSS and Shuttle OSS.

The cases use the three upper Dial buttons, ShuttleXpress Buttons 2–4, and dial or jog turns. Menu and Help records are synthetic. They give all planners the same shortcut evidence without depending on installed apps or the OS language. Two scenarios per language use the assistant's actual previous answer or staged edit for a follow-up. A first-turn failure can therefore affect the second turn.

The suite expects an exact set of mapping and description changes, the attributed shortcut records when requested, and a clarification when the destination profile is undecided. Model calls are measured separately so an extra specialist call does not count as an incorrect edit. The requested response language and the quality of a clarification can be reviewed in the transcripts.

The corpus was authored independently of the planners. The first run revealed eight English Dial prompts whose hardware labels did not match the fixture's top row. The checked-in suite corrects those labels after the planners were frozen. Each strategy reruns every turn in the corrected scenarios. The other prompts, saved mappings, and expectations are identical.

```sh
(cd Tests/AssistantComparison/ModelFirstHoldout && shasum -a 256 -c SHA256SUMS)
./scripts/compare-assistants.sh --suite model-first --validate-only
./scripts/compare-assistants.sh --suite model-first
```

The local comparison [prerequisites and reporting instructions](../README.md) apply. Use all 60 turns for version comparisons and keep targeted diagnostic runs separate.
