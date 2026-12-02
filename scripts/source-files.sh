# Shared source lists for the app build and string extraction.
core_sources=()
while IFS= read -r -d '' source; do
    core_sources+=("$source")
done < <(/usr/bin/find -s "$root/Sources/DialCore" -type f -name '*.swift' -print0)

shared_sources=()
while IFS= read -r -d '' source; do
    shared_sources+=("$source")
done < <(/usr/bin/find -s "$root/Sources/DialShared" -type f -name '*.swift' -print0)

settings_sources=("${shared_sources[@]}")
for source in "${core_sources[@]}"; do
    case "${source##*/}" in
        D100HDriver.swift) ;;
        *) settings_sources+=("$source") ;;
    esac
done
while IFS= read -r -d '' source; do
    settings_sources+=("$source")
done < <(/usr/bin/find -s "$root/Sources/DialApp" -type f -name '*.swift' -print0)

driver_sources=("${core_sources[@]}" "${shared_sources[@]}" "$root/Sources/DialApp/Application/D100HMenuBarIcon.swift")
while IFS= read -r -d '' source; do
    driver_sources+=("$source")
done < <(/usr/bin/find -s "$root/Sources/DialDriver" -type f -name '*.swift' -print0)

mcp_library_sources=("$root"/Sources/DialApp/SettingsFiles/{ShuttleSettingsBackup,ShuttleSettingsImport}.swift
    "$root"/Sources/DialMCP/{MCPServer,PresetActionSchema,PresetFileSchema,PresetTools}.swift)
helper_sources=("$root"/Sources/DialCore/{D100HProtocol,D100HStatus}.swift "${shared_sources[@]}")
mcp_sources=("${helper_sources[@]}" "${mcp_library_sources[@]}" "$root/Sources/DialMCP/main.swift")
agent_sources=("${helper_sources[@]}" "$root"/Sources/DialAgent/*.swift)
