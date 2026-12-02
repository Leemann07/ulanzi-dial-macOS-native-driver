#!/bin/bash
set -euo pipefail

if [[ $# != 2 || ! -d "$1" || "$2" != *.dmg || -d "$2" ]]; then
    printf 'Usage: %s "path/to/Dial OSS.app" path/to/installer.dmg\n' "$0" >&2
    exit 2
fi

app="$(cd "$1" && pwd -P)"
app_name="${app##*/}"
driver_path='Contents/Library/LoginItems/Dial OSS Driver.app'
executable_name="$(plutil -extract CFBundleExecutable raw "$app/Contents/Info.plist")"
architecture="$(xcrun lipo -archs "$app/Contents/MacOS/$executable_name")"
deployment_target="$(plutil -extract LSMinimumSystemVersion raw "$app/Contents/Info.plist")"
case "$architecture" in
    arm64) volume_name='Dial OSS (Apple silicon)' ;;
    x86_64) volume_name='Dial OSS (Intel)' ;;
    *) printf 'Expected an arm64-only or x86_64-only app, found %s.\n' "$architecture" >&2; exit 1 ;;
esac

verify_bundle() {
    local bundle="$1"
    if [[ ! -d "$bundle/$driver_path" ]]; then
        printf 'Dial OSS is missing its bundled driver.\n' >&2
        exit 1
    fi

    local item plist executable actual_arch actual_target
    for item in "$bundle" "$bundle/$driver_path"; do
        plist="$item/Contents/Info.plist"
        executable="$item/Contents/MacOS/$(plutil -extract CFBundleExecutable raw "$plist")"
        actual_arch="$(xcrun lipo -archs "$executable")"
        if [[ "$actual_arch" != "$architecture" ]]; then
            printf 'Expected %s to contain only %s code, found %s.\n' "${item##*/}" "$architecture" "$actual_arch" >&2
            exit 1
        fi
        actual_target="$(xcrun vtool -arch "$architecture" -show-build "$executable" | awk '$1 == "minos" {print $2}')"
        if [[ "$actual_target" != "$deployment_target" ||
              "$(plutil -extract LSMinimumSystemVersion raw "$plist")" != "$deployment_target" ]]; then
            printf 'Expected %s to target macOS %s.\n' "${item##*/}" "$deployment_target" >&2
            exit 1
        fi
    done
    codesign --verify --deep --strict --all-architectures "$bundle"
}

verify_bundle "$app"
mkdir -p "$(dirname "$2")"
output="$(cd "$(dirname "$2")" && pwd -P)/$(basename "$2")"
work="$(mktemp -d "$(dirname "$output")/.package-dmg.XXXXXXXX")"
stage="$work/stage"
mount_point="$work/mount"
mounted=false
cleanup() {
    if "$mounted"; then
        hdiutil detach -quiet "$mount_point" || hdiutil detach -force -quiet "$mount_point" || return
    fi
    rm -rf "$work"
}
trap cleanup EXIT

mkdir -p "$stage" "$mount_point"
ditto "$app" "$stage/$app_name"
ln -s /Applications "$stage/Applications"

image="$work/Dial OSS.dmg"
hdiutil create -srcfolder "$stage" -volname "$volume_name" -fs HFS+ -format UDZO "$image" >&2
hdiutil verify "$image" >&2
hdiutil attach -readonly -nobrowse -noverify -mountpoint "$mount_point" "$image" >&2
mounted=true
if [[ "$(readlink "$mount_point/Applications")" != /Applications ]]; then
    printf 'Disk image is missing the Applications shortcut.\n' >&2
    exit 1
fi
verify_bundle "$mount_point/$app_name"
hdiutil detach -quiet "$mount_point"
mounted=false

mv -f "$image" "$output"
printf '%s\n' "$output"
