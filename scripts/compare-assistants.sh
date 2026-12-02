#!/bin/bash
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd -P)"
dial_root="$root"
shuttle_root="$root/../contour-shuttle-macOS-native-driver"
shuttle_archive=""
repeats=1
explicit_repeat=false
study_strategy=""
initial_current=""
cases=()
filters=()
suite=baseline
assistant=""
requested_assistant=""
mac_app_source=""
mac_app_fixtures=false
validate_only=false
strict=false

usage() {
    printf 'Usage: %s [--suite baseline|paraphrases|descriptions|linked|shuttle-linked|mac-apps|holdout|model-first|specialists]\n' "$0"
    printf '       [--dial CHECKOUT] [--shuttle CHECKOUT] [--shuttle-archive SETTINGS_FILES_DIRECTORY]\n'
    printf '       [--assistant dial|shuttle] [--case ID]... [--repeat N] [--strict]\n'
    printf '       Mac app suite options: [--app APP]... [--language en|fr] [--validate-only]\n'
    printf '       Frozen suites also support --validate-only. Choose --strategy current|specialists for a development run.\n'
    printf '       The specialists suite also supports --strategy compare and --initial-current RUN.\n'
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --dial|--shuttle|--shuttle-archive|--assistant|--case|--repeat|--suite|--app|--language|--strategy|--initial-current)
            if [[ $# -lt 2 || "$2" == --* || -z "$2" ]]; then
                usage >&2
                exit 2
            fi
            case "$1" in
                --dial) dial_root="$2" ;;
                --shuttle) shuttle_root="$2" ;;
                --shuttle-archive) shuttle_archive="$2" ;;
                --assistant) requested_assistant="$2" ;;
                --case) cases+=("$2") ;;
                --repeat) repeats="$2"; explicit_repeat=true ;;
                --suite) suite="$2" ;;
                --strategy) study_strategy="$2" ;;
                --initial-current) initial_current="$2" ;;
                --app|--language) filters+=("$1" "$2") ;;
            esac
            shift 2
            ;;
        --validate-only) validate_only=true; shift ;;
        --strict) strict=true; shift ;;
        --help|-h) usage; exit 0 ;;
        *) usage >&2; exit 2 ;;
    esac
done

case "$suite" in
    baseline) scenarios=Scenarios.json ;;
    paraphrases) scenarios=Paraphrases.json ;;
    descriptions) scenarios=DescriptionScenarios.json ;;
    linked) scenarios=LinkedScenarios.json; assistant=dial ;;
    shuttle-linked) scenarios=ShuttleLinkedScenarios.json; assistant=shuttle ;;
    mac-apps) mac_app_source=.; mac_app_fixtures=true ;;
    holdout) mac_app_source=Holdout; mac_app_fixtures=true ;;
    model-first) scenarios=ModelFirstHoldout/Scenarios.json; mac_app_fixtures=true ;;
    specialists) scenarios=SpecialistHoldout/Scenarios.json; mac_app_fixtures=true ;;
    *) usage >&2; exit 2 ;;
esac

if [[ "$suite" == specialists ]]; then
    case "${study_strategy:-compare}" in
        compare) strategies=(current specialists) ;;
        current|specialists) strategies=("$study_strategy") ;;
        *) usage >&2; exit 2 ;;
    esac
    if [[ -n "$shuttle_archive" ]]; then
        if [[ -n "$study_strategy" ]]; then usage >&2; exit 2; fi
        strategies=(legacy)
    fi
    if ! "$explicit_repeat" && ! "$validate_only"; then repeats=3; fi
else
    if [[ -n "$initial_current" ]]; then usage >&2; exit 2; fi
    case "${study_strategy:-current}" in
        current|specialists) ;;
        *) usage >&2; exit 2 ;;
    esac
fi
if [[ -n "$shuttle_archive" && "$study_strategy" == specialists ]]; then usage >&2; exit 2; fi

if [[ -n "$requested_assistant" ]]; then
    if [[ "$requested_assistant" != dial && "$requested_assistant" != shuttle ]] ||
       [[ -n "$assistant" && "$assistant" != "$requested_assistant" ]]; then
        printf 'Choose an assistant supported by the selected suite.\n' >&2
        exit 2
    fi
    assistant="$requested_assistant"
fi

if [[ ! "$repeats" =~ ^[1-9][0-9]*$ ]] || ! [ "$repeats" -le 9223372036854775807 ] 2>/dev/null; then
    printf 'Use a positive repetition count.\n' >&2
    exit 2
fi
if [[ -z "$mac_app_source" ]] && { [[ ${#filters[@]} -gt 0 ]] || { "$validate_only" && [[ "$suite" != model-first && "$suite" != specialists ]]; }; }; then
    printf 'App and language filters are available for mac-apps and holdout. Frozen suites support validation.\n' >&2
    exit 2
fi

fixture="$root/Tests/AssistantComparison"
reports="$root/build/assistant-comparison"
mkdir -p "$reports"
run="$(mktemp -d "$reports/run.XXXXXXXX")"
printf 'Results will be written to %s\n' "$run"
if [[ -n "$mac_app_source" ]]; then
    for id in "${cases[@]+${cases[@]}}"; do filters+=(--case "$id"); done
    python3 "$fixture/mac_app_suite.py" "$run/scenarios.json" --source "$fixture/$mac_app_source" "${filters[@]+${filters[@]}}"
    cases=()
    if "$validate_only"; then exit 0; fi
else
    if [[ "$suite" == model-first || "$suite" == specialists ]]; then
        (cd "$fixture/${scenarios%/*}" && shasum -a 256 -c SHA256SUMS)
    fi
    if [[ "$suite" == specialists ]]; then
        PYTHONDONTWRITEBYTECODE=1 python3 "$fixture/SpecialistHoldout/validate.py"
    fi
    cp "$fixture/$scenarios" "$run/scenarios.json"
fi

host_arch="$(uname -m)"
if [[ "$(uname -s)" != Darwin ]] || { ! "$validate_only" && [[ "$host_arch" != arm64 ]]; }; then
    printf 'Compiling the runners requires macOS. Live comparison also requires Apple silicon and Apple Intelligence.\n' >&2
    exit 1
fi
if [[ "$assistant" != dial || -n "$shuttle_archive" ]]; then
    if [[ ! -f "$shuttle_root/Sources/ShuttleApp/SettingsFiles/AppleIntelligenceDraftModel.swift" ]]; then
        printf 'Pass the path to the Shuttle OSS checkout with --shuttle.\n' >&2
        exit 2
    fi
    shuttle_root="$(cd "$shuttle_root" && pwd -P)"
    if { [[ "$suite" == shuttle-linked ]] || "$mac_app_fixtures"; } && [[ -z "$shuttle_archive" && ! -f "$shuttle_root/Sources/ShuttleApp/SettingsFiles/AppleIntelligenceDraftRouting.swift" ]]; then
        printf 'This suite requires a current Shuttle checkout or an archived specialist assistant.\n' >&2
        exit 2
    fi
fi
work="$(mktemp -d "$reports/.compile.XXXXXXXX")"
trap 'rm -rf "$work"' EXIT

swiftc="$(xcrun --find swiftc)"
sdk="$(xcrun --sdk macosx --show-sdk-path)"
options=(-sdk "$sdk" -target "$host_arch-apple-macosx15.0" -module-cache-path "$root/build/.module-cache")

comparison_sources=("$fixture"/{Comparison,ShortcutFixture}.swift)
if [[ "$assistant" != shuttle && -z "$shuttle_archive" ]]; then
    checkout_root="$root"
    root="$(cd "$dial_root" && pwd -P)"
    source "$root/scripts/source-files.sh"
    dial_sources=(
        "$root"/Sources/DialCore/{D100HProtocol,D100HStatus}.swift "${shared_sources[@]}"
        "$root"/Sources/DialApp/SettingsFiles/{AssistantRequestSyntax,DialIntelligencePlanner,DialRequestGrounding,PresetEditTransaction}.swift
    )
    root="$checkout_root"
    dial_options=("${options[@]}")
    for file in "$dial_root"/Sources/DialApp/SettingsFiles/DialModelFirst*.swift; do
        if [[ -f "$file" ]]; then dial_sources+=("$file"); fi
    done
    if [[ -f "$dial_root/Sources/DialApp/SettingsFiles/DialAssistantSpecialists.swift" ]]; then
        dial_sources+=("$dial_root"/Sources/DialApp/SettingsFiles/DialAssistantSpecialist*.swift)
        dial_options+=(-D DIAL_SPECIALIST_ASSISTANT)
    elif { [[ "$study_strategy" == specialists ]] || [[ "$suite" == specialists && "${study_strategy:-compare}" == compare ]]; } && ! "$validate_only"; then
        printf 'The Dial checkout does not contain the specialist pipeline.\n' >&2
        exit 2
    fi

    if [[ "$suite" == specialists ]]; then shasum -a 256 "${dial_sources[@]}" > "$run/dial-sources.sha256"; fi
    "$swiftc" "${dial_options[@]}" -module-name DialComparison "${dial_sources[@]}" \
        "${comparison_sources[@]}" "$fixture/DialRunner.swift" -o "$work/dial" &
    dial_build=$!
fi
if [[ "$assistant" != dial || -n "$shuttle_archive" ]]; then
    shuttle_settings="$shuttle_root/Sources/ShuttleApp/SettingsFiles"
    shuttle_sources=(
        "$shuttle_root/Sources/ShuttleCore/ShuttleReport.swift"
        "$shuttle_root"/Sources/ShuttleShared/{Bindings,SharedDriverSettings,ShuttleCombinations,AppShortcut,AppShortcutLookup,AppShortcutDocumentation,AppShortcutGuideOrigins,DriverIPC,PresetEditProtocol}.swift
        "$shuttle_settings"/{SettingsFiles,LegacyV4,LegacyV5,AppleIntelligenceDraftContext,AppleIntelligenceDraftReview}.swift
        "$shuttle_root/Sources/ShuttleApp/Mappings/DiagramPreview.swift"
    )
    shuttle_options=("${options[@]}")
    if [[ -n "$shuttle_archive" ]]; then
        python3 "$fixture/prepare_legacy_shuttle.py" "$shuttle_archive" "$work/archive"
        cp "$work/archive/archive.sha256" "$run/archive.sha256"
        shuttle_sources+=("$work"/archive/*.swift "$fixture/LegacyShuttleHooks.swift" "$shuttle_root/Sources/ShuttleShared/PresetCatalog.swift")
        shuttle_options+=(-D SHUTTLE_GROUNDED_ASSISTANT -D SHUTTLE_LEGACY_ASSISTANT -D SHUTTLE_MAC_APP_FIXTURES)
    else
        shuttle_sources+=("$shuttle_settings"/{AppleIntelligenceDraft,AppleIntelligenceDraftIntent,AppleIntelligenceDraftModel,AppleIntelligenceDraftPlanner,AppleIntelligenceDraftShortcuts}.swift)
    fi
    if [[ -z "$shuttle_archive" && -f "$shuttle_settings/AppleIntelligenceDraftRouting.swift" ]]; then
        shuttle_sources+=("$shuttle_root"/Sources/ShuttleApp/SettingsFiles/{AppleIntelligenceDraftRouting,ShuttleRequestGrounding}.swift)
        shuttle_options+=(-D SHUTTLE_GROUNDED_ASSISTANT)
        for file in "$shuttle_settings"/ShuttleModelFirst*.swift; do
            if [[ -f "$file" ]]; then shuttle_sources+=("$file"); fi
        done
        if [[ -f "$shuttle_settings/ShuttleAssistantSpecialists.swift" ]]; then
            shuttle_sources+=("$shuttle_settings"/ShuttleAssistantSpecialist*.swift)
            shuttle_options+=(-D SHUTTLE_SPECIALIST_ASSISTANT)
        elif { [[ "$study_strategy" == specialists ]] || [[ "$suite" == specialists && "${study_strategy:-compare}" == compare ]]; } && ! "$validate_only"; then
            printf 'The Shuttle checkout does not contain the specialist pipeline.\n' >&2
            exit 2
        fi
        if "$mac_app_fixtures"; then
            shuttle_sources+=("$shuttle_root/Sources/ShuttleShared/PresetCatalog.swift"
                "$shuttle_root"/Sources/ShuttleApp/SettingsFiles/{PresetEditPlanner,PresetEditFocusPlanner,PresetEditTransaction}.swift)
            shuttle_options+=(-D SHUTTLE_MAC_APP_FIXTURES)
            if rg -q 'trace: AppleIntelligenceDraftModel.Tracer\? = nil' "$shuttle_settings/PresetEditPlanner.swift"; then
                shuttle_options+=(-D SHUTTLE_SCOPE_TRACE)
            fi
        fi
    elif [[ -z "$shuttle_archive" ]]; then
        shuttle_sources+=("$shuttle_root"/Sources/ShuttleApp/SettingsFiles/{AppleIntelligenceDraftBindingAgent,AppleIntelligenceDraftExchangeRecovery,AppleIntelligenceDraftReviewer,AppleIntelligenceDraftSession,AppleIntelligenceDraftTransferIntent}.swift)
    fi
    if [[ -f "$shuttle_root/Sources/ShuttleApp/SettingsFiles/AssistantRequestSyntax.swift" ]]; then
        shuttle_sources+=("$shuttle_root/Sources/ShuttleApp/SettingsFiles/AssistantRequestSyntax.swift")
    fi
    if [[ "$suite" == specialists ]]; then shasum -a 256 "${shuttle_sources[@]}" > "$run/shuttle-sources.sha256"; fi
    "$swiftc" "${shuttle_options[@]}" -module-name ShuttleComparison "${shuttle_sources[@]}" \
        "${comparison_sources[@]}" "$fixture/ShuttleRunner.swift" -o "$work/shuttle" &
    shuttle_build=$!
fi

build_failed=0
if [[ -n "${dial_build:-}" ]]; then
    wait "$dial_build" || build_failed=1
fi
if [[ -n "${shuttle_build:-}" ]]; then
    wait "$shuttle_build" || build_failed=1
fi
if [[ "$build_failed" != 0 ]]; then exit 1; fi
if [[ -n "$shuttle_archive" && "$assistant" != shuttle ]]; then cp "$work/shuttle" "$work/dial"; fi

# Run one planner at a time and rotate the order of paired repetitions.
assistants=(dial shuttle)
if [[ "$suite" == specialists ]] && ! "$validate_only"; then
    if [[ -n "$assistant" ]]; then assistants=("$assistant"); fi
    mkdir -p "$run/bin"
    for name in "${assistants[@]}"; do mv "$work/$name" "$run/bin/$name"; done
    {
        "$swiftc" --version
        xcrun --sdk macosx --show-sdk-version
        sw_vers
    } > "$run/toolchain.txt"
    study_args=()
    if [[ -n "$initial_current" ]]; then study_args+=(--initial-current "$initial_current"); fi
    if "$strict"; then study_args+=(--strict); fi
    if [[ ${#cases[@]} -gt 0 ]]; then
        for id in "${cases[@]}"; do study_args+=(--case "$id"); done
    fi
    PYTHONDONTWRITEBYTECODE=1 python3 "$fixture/specialist_study.py" "$run" \
        --drivers "${assistants[@]}" --strategies "${strategies[@]}" --repetitions "$repeats" "${study_args[@]+"${study_args[@]}"}"
    exit
fi
active_runner=""
stop_runner() {
    if [[ -n "$active_runner" ]]; then
        kill -TERM "$active_runner" 2>/dev/null || true
        wait "$active_runner" 2>/dev/null || true
    fi
    printf 'Comparison interrupted. Completed turns are in the JSON Lines files in %s.\n' "$run" >&2
    exit "$1"
}
trap 'stop_runner 130' INT
trap 'stop_runner 143' TERM

run_assistant() {
    local name="$1" first="$2" count="$3" order="$4" status=0
    local projection=0
    local strategy="${study_strategy:-current}"
    if [[ -n "$shuttle_archive" && "$name" == dial ]]; then projection=1; fi
    if [[ -n "$shuttle_archive" ]]; then strategy=legacy; fi
    local args=("$run/scenarios.json" "$count")
    if [[ ${#cases[@]} -gt 0 ]]; then args+=("${cases[@]}"); fi
    DIAL_OSS_COMPARISON_VALIDATE_ONLY="$validate_only" DIAL_OSS_COMPARISON_PROJECT_DIAL="$projection" \
        DIAL_OSS_COMPARISON_STRATEGY="$strategy" \
        DIAL_OSS_COMPARISON_STREAM=1 DIAL_OSS_COMPARISON_FIRST_REPETITION="$first" \
        DIAL_OSS_COMPARISON_ORDER_IN_REPETITION="$order" \
        "$work/$name" "${args[@]}" >> "$run/$name.jsonl" &
    active_runner=$!
    wait "$active_runner" || status=$?
    active_runner=""
    if [[ "$status" != 0 ]]; then
        printf '%s stopped during run %s. Completed turns are in %s/%s.jsonl.\n' "$name" "$first" "$run" "$name" >&2
        return "$status"
    fi
}

if [[ -n "$assistant" ]]; then
    assistants=("$assistant")
    run_assistant "$assistant" 1 "$repeats" 1
else
    for ((offset = 0; offset < repeats; offset++)); do
        repetition=$((offset + 1))
        first="${assistants[offset % 2]}"
        second="${assistants[(offset + 1) % 2]}"
        printf 'Run %s of %s · %s first, then %s\n' "$repetition" "$repeats" "$first" "$second" >&2
        run_assistant "$first" "$repetition" 1 1
        run_assistant "$second" "$repetition" 1 2
    done
fi

if "$validate_only"; then exit 0; fi

# Keep the usual JSON reports for tooling and retain the journals for inspection.
python3 - "$run" "${assistants[@]}" <<'PY'
import json
from pathlib import Path
import sys

run = Path(sys.argv[1])
for assistant in sys.argv[2:]:
    report = None
    invocations = []
    records = []
    with (run / f"{assistant}.jsonl").open(encoding="utf-8") as journal:
        for line in journal:
            entry = json.loads(line)
            if "records" in entry:
                invocation = entry.pop("invocation")
                if input_source := entry.get("keyboardInputSourceID"):
                    invocation["keyboardInputSourceID"] = input_source
                invocations.append(invocation)
                if report is None:
                    report = entry
            else:
                records.append(entry)
    if report is None or not records:
        raise SystemExit(f"No completed turns in {assistant}.jsonl")
    report["invocations"] = invocations
    report["records"] = records
    output = run / f"{assistant}.json"
    scratch = output.with_suffix(".json.tmp")
    scratch.write_text(json.dumps(report, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
    scratch.replace(output)
PY

report_args=("$run")
if [[ -n "$assistant" ]]; then report_args+=(--assistant "$assistant"); fi
if "$strict"; then report_args+=(--strict); fi
python3 "$fixture/report.py" "${report_args[@]}" | tee "$run/summary.txt"
