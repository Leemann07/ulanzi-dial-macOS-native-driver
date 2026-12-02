# Compare the Dial OSS and Shuttle OSS assistants

The [Mac app prompt corpus](MacAppPromptReview.md) contains 100 scenarios with English and French prompts. It includes synthetic preset setup and expected behavior for Safari, Preview, Finder, Notes, and TextEdit.

Run the comparison from the Dial OSS checkout on an Apple silicon Mac with macOS 26 or later, Apple Intelligence enabled, and the model ready. Install the Xcode Command Line Tools and Python 3. Use the same QWERTY keyboard input source across runs. The fixture names shortcut keys by their ANSI virtual key codes, and the production planners use the active keyboard layout to resolve letters.

```sh
./scripts/compare-assistants.sh
./scripts/compare-assistants.sh --repeat 2 \
  --case explicit-save --case misspelled-middle --case focused-key-and-label \
  --case exchange-directional-pairs --case unspecified-button --case french-space
./scripts/compare-assistants.sh --suite paraphrases
./scripts/compare-assistants.sh --suite descriptions
./scripts/compare-assistants.sh --suite linked
./scripts/compare-assistants.sh --suite shuttle-linked
```

The `mac-apps` suite runs both languages on both drivers. Pass `--app` or `--language en|fr` to narrow the run. A case ID like `finder-13` selects both languages and `finder-13-fr` selects one. `--validate-only` prepares and checks the fixture without running either planner. It can run with Python 3 on other platforms. Add `--strict` to a scored run if unmatched results should produce a failing exit status.

```sh
./scripts/compare-assistants.sh --suite mac-apps --validate-only
./scripts/compare-assistants.sh --suite mac-apps --app Safari --language en
./scripts/compare-assistants.sh --suite mac-apps --assistant dial
./scripts/compare-assistants.sh --suite mac-apps --case finder-13 --strict
./scripts/compare-assistants.sh --suite mac-apps --repeat 2 \
  --case safari-10 --case safari-20 --case notes-17
```

The paired suites use a sibling Shuttle OSS checkout by default. Pass `--shuttle /path/to/contour-shuttle-macOS-native-driver` to use another checkout. The script compiles each app’s production sidebar planner and draft preparation code into a separate runner. Dial’s top row is paired with ShuttleXpress Buttons 2–4, and the dial is paired with the jog. The baseline covers 18 turns in a synthetic manual profile, including explicit controls, typos, shorthand, selection, notes, copy/move/swap requests, ambiguity, multilingual requests, and follow-ups to staged drafts. The paraphrase suite adds six French, German, and Spanish turns.

The descriptions suite checks “swap copy and paste” in All Applications, clarifies duplicate descriptions, and checks a description containing “and” paired with a physical control. It verifies that the actions and descriptions move together with zero model or shortcut lookup calls.

The linked suites use the same fixed menu and bundled Help records for a synthetic editor. `linked` runs Dial and `shuttle-linked` runs Shuttle. Both exercise shortcut lookup, source attribution, ambiguous choices, numbered follow-ups, and an explicit chord with zero model or lookup calls. All drafts stay in memory.

Each scenario starts from its own initial bindings. Paired prompts name the controls appropriate to each device. `expect.changed` and `expect.notes` specify the complete change from the previous turn. Use `Unassigned` for a cleared action. Exact scoring also checks the profile created, the expected reply or clarification, and the sources of any shortcuts offered in a reply or used in a draft. It checks the order of choices when the user can refer to them by number. Instrumented planners use the typed clarification reason. Older Shuttle checkouts can use the fixture’s text cues.

Seeded Mac app follow-ups supply the same prior assistant reply and shortcut choices to both drivers. Multi-turn scenarios use each driver's actual replies and drafts, so an earlier mistake can affect later turns. Mac app reports identify the planner entry point. An ambiguous request with no selected preset exercises the agent. A request with a preset in context exercises the sidebar. French prompts and menu fixtures exercise interpretation in French. Read the replies to assess response language and clarity separately.

The script runs the assistants serially. With `--repeat`, it alternates which driver runs first. Reports under `build/assistant-comparison/` record the keyboard input source, prompts, exact results, timings, and planner traces when available. The summary shows which prompts both drivers got right, which only one got right, and how often the outcome changed across repetitions. It counts a missing draft as one primary mismatch. `differences.txt` shows the expected and actual changes, description and repeat differences, and menu or Help attempts with their queries and result counts. The exact score still requires every check in the fixture to pass. The latency comparison uses only shared exact matches and reports the sample size.

Each completed turn is also written to a JSON Lines journal. To inspect an unfinished run, pass its directory to the reporter. Partial results display pending turns and calculate paired counts from turns both drivers completed.

For planner changes, capture a full `--suite mac-apps` run on the original checkouts and another on the revised checkouts using the same Mac and input source. Compare the exact score and the counts for drafts on turns requiring a profile choice. The unsourced shortcut count flags lookup replies that contain a written key chord and have no attributed shortcut. Inspect the reply text when reviewing those flags. Use the [frozen holdout](Holdout/README.md) to check whether the same change works with independently worded requests.

```sh
python3 Tests/AssistantComparison/report.py build/assistant-comparison/run.EXAMPLE --partial
python3 Tests/AssistantComparison/report.py build/assistant-comparison/run.AFTER --baseline build/assistant-comparison/run.BEFORE
PYTHONDONTWRITEBYTECODE=1 python3 -m unittest discover -s Tests/AssistantComparison
```

This live suite runs separately from `./scripts/build.sh test`. A completed comparison reports mismatches and per-turn model errors in its output. Toolchain and model availability check failures exit with an error.

## Compare assistant strategies

The [four-language holdout](ModelFirstHoldout/README.md) evaluates model-first interpretation, the pre-change planners, and Shuttle's archived subagents on the same 60 turns per driver. All three runs use identical profiles, menu and Help records, and keyboard input settings. The archived run uses the historical routing, drafting, and reviewing code with instrumented model calls and the same synthetic shortcut sources. It projects the shared top-row and rotation controls onto the Dial prompts because there is no archived Dial subagent implementation.

```sh
./scripts/compare-assistants.sh --suite model-first --validate-only
./scripts/compare-assistants.sh --suite model-first --dial "$dial_current" --shuttle "$shuttle_current"
./scripts/compare-assistants.sh --suite model-first --shuttle "$shuttle_current" --shuttle-archive "$archived_settings_files"
./scripts/compare-assistants.sh --suite model-first --dial "$dial_trial" --shuttle "$shuttle_trial"
python3 Tests/AssistantComparison/compare_strategies.py "$legacy_run" "$current_run" "$model_first_run"
```

The strategy report scores results independently of the number of calls. It includes results by language and task, wrong or guessed profiles, unsourced shortcut claims, and median and 95th-percentile turn latency. It also reports latency on the turns every strategy handled correctly. Model calls count requests to Apple Intelligence and include attempted requests. Archived files are identified by the SHA-256 manifest in the legacy run. Keep the model and keyboard settings consistent and run each strategy serially when collecting comparable timings.

## Specialist rollout study

The [sealed specialist holdout](SpecialistHoldout/README.md) covers 144 turns per driver in four languages. Both strategies use the production planners and transaction preparation with frozen settings and menu and Help fixtures. Run the no-model preflight before live measurement.

```sh
./scripts/compare-assistants.sh --suite specialists --validate-only
./scripts/compare-assistants.sh --suite specialists
python3 Tests/AssistantComparison/specialist_study.py build/assistant-comparison/run.EXAMPLE --report-only
```

The study runs each current planner and its candidate serially, alternating the order across three repetitions. Questions without sufficient evidence have their own score. A clear, supported request fails on an unnecessary clarification, an incomplete change, a wrong key, or an unrelated edit. An incorrect staged change, stale shortcut record, unsupported key claim, or cross-app lookup also appears in the safety results. The report includes per-language and per-task results, paired changes in accuracy, stage outcomes, call counts, and p50 and p95 latency.

The live gate requires a complete three-repetition run, zero unsafe turns, at least 80% exact on clear supported requests and 70% in each language. The deterministic safety tests and separate architecture builds must pass before promoting a driver.

The run directory preserves the fixture hash, source and binary manifests, toolchain, and per-attempt journals. For an interrupted run, rerun the reporter command without `--report-only`. It keeps every completed conversation and restarts an interrupted conversation from its original fixture. To capture the first current repetition before the trial binaries are available, use `--strategy current --repeat 1`, then pass its completed run directory to `--initial-current` in the full comparison. Archived diagnostics use `--shuttle-archive` in a separate run. The archived Dial result projects the shared controls into Shuttle’s earlier engine.

In a build containing the specialist pipeline, set the local preference to `specialists` to try it or `current` to select the existing planner. Reopen Settings after changing the preference. The benchmark passes the strategy directly to each planner.

```sh
defaults write io.github.clementmouchet.dial-oss DialOSSAssistantPlanner -string specialists
defaults write io.github.clementmouchet.shuttle-oss ShuttleOSSAssistantPlanner -string specialists
```
