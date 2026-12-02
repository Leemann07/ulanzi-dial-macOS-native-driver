#!/bin/bash
set -euo pipefail

usage() {
    printf 'Usage: %s [--native] [--all] [output-directory]\n' "$0"
}

root="$(cd "$(dirname "$0")/.." && pwd -P)"
capture_mode=appkit
while [[ $# -gt 0 ]]; do
    case "$1" in
        --native) capture_mode=native ;;
        --all) ;; # The same seven images serve the website and Help.
        --help|-h) usage; exit 0 ;;
        --) shift; break ;;
        -*) usage >&2; exit 2 ;;
        *) break ;;
    esac
    shift
done
if [[ $# -gt 1 ]]; then
    usage >&2
    exit 2
fi
output="${1:-$root/site/images}"

mkdir -p "$root/build"
work="$(mktemp -d "$root/build/.screenshots.XXXXXXXX")"
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/images"

source "$root/scripts/source-files.sh"
capture_sources=()
for source_file in "${settings_sources[@]}"; do
    if [[ "$source_file" != "$root/Sources/DialApp/main.swift" ]]; then
        capture_sources+=("$source_file")
    fi
done
sdk="$(xcrun --sdk macosx --show-sdk-path)"
deployment_target="$(plutil -extract LSMinimumSystemVersion raw "$root/Resources/Info.plist")"
capture_flags=(-D DOCUMENTATION_SCREENSHOTS)
if [[ "$capture_mode" == appkit ]]; then
    # Liquid Glass layers require the window compositor that native capture uses.
    capture_flags+=(-D SCREENSHOT_OFFSCREEN)
fi
xcrun swiftc -sdk "$sdk" -module-cache-path "$root/build/.module-cache" \
    -target "$(uname -m)-apple-macosx$deployment_target" -whole-module-optimization "${capture_flags[@]}" \
    "${capture_sources[@]}" "$root"/scripts/Documentation{Screenshots,SettingsScreenshots,EditorScreenshots}.swift \
    -o "$work/capture"
"$work/capture" "$work/images" "$capture_mode"

filenames=(dial-oss-{settings,macros,combinations,virtual-shuttle,shuttle-import,profile-preview,apple-intelligence}.png)
for filename in "${filenames[@]}"; do
    if [[ ! -s "$work/images/$filename" ]]; then
        printf 'Missing screenshot: %s\n' "$filename" >&2
        exit 1
    fi
done
staged=("$work/images/"*.png)
if [[ "${#staged[@]}" -ne "${#filenames[@]}" ]]; then
    printf 'Unexpected files in the staged screenshot set.\n' >&2
    exit 1
fi

mkdir -p "$output"
cp "${staged[@]}" "$output/"
printf 'Saved %s screenshots to %s\n' "${#staged[@]}" "$output"
