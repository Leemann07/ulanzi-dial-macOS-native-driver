"""Prepare the archived Shuttle assistant for fixture-backed benchmarking."""

import argparse
import hashlib
from pathlib import Path
import re


ARCHIVED_FILES = (
    "AppleIntelligenceDraft", "AppleIntelligenceDraftBindingAgent", "AppleIntelligenceDraftExchangeRecovery",
    "AppleIntelligenceDraftIntent", "AppleIntelligenceDraftModel", "AppleIntelligenceDraftPlanner",
    "AppleIntelligenceDraftReviewer", "AppleIntelligenceDraftSession", "AppleIntelligenceDraftShortcuts",
    "AppleIntelligenceDraftTransferIntent", "PresetEditFocusPlanner", "PresetEditPlanner", "PresetEditTransaction",
)


def instrument(name, source):
    source = source.replace("await AppShortcutLookup.menuShortcuts(", "await LegacyComparisonHooks.menu(")
    source = source.replace("await AppShortcutDocumentation.lookUp(", "await LegacyComparisonHooks.documentedShortcuts(")
    source = source.replace("await AppShortcutDocumentation.catalog(", "await LegacyComparisonHooks.catalog(")
    if name == "AppleIntelligenceDraftModel":
        entry = "        let models = devices.map(\\.model)"
        if source.count(entry) != 1:
            raise ValueError("The archived Shuttle draft entry point does not match the adapter")
        source = source.replace(entry, "        let targetName = LegacyComparisonHooks.projectedTargetName(targetName)\n" + entry)
    if name == "PresetEditFocusPlanner":
        source = source.replace("await AppShortcutLookup.discover(", "await LegacyComparisonHooks.discover(")
    source = re.sub(r"^( +)([^\n]*\btry await session\.respond\()", r"\1LegacyComparisonHooks.recordModelCall()\n\1\2",
                    source, flags=re.MULTILINE)
    if name == "AppleIntelligenceDraft":
        # Use the same thread-safe layout snapshot as the current product. This preserves legacy key translation.
        start = source.index("        guard key.count == 1, let source = TISCopyCurrentKeyboardLayoutInputSource()")
        codes = source.index("        let keyCodes =", start)
        source = source[:start] + (
            "        guard key.count == 1, let (data, keyboardType) = Shortcut.keyboardLayoutSnapshot() else { return nil }\n"
        ) + source[codes:]
        source = source.replace(
            "return withExtendedLifetime((source, data)) {",
            "return data.withUnsafeBytes { bytes in\n"
            "            guard let layout = bytes.baseAddress?.assumingMemoryBound(to: UCKeyboardLayout.self) else { return nil }",
        )
    return source


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("archive", type=Path, help="Archived Sources/ShuttleApp/SettingsFiles directory")
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    args.output.mkdir(parents=True, exist_ok=True)
    manifest = []
    for name in ARCHIVED_FILES:
        path = args.archive / f"{name}.swift"
        original = path.read_bytes()
        manifest.append(f"{hashlib.sha256(original).hexdigest()}  {path.name}\n")
        (args.output / path.name).write_text(instrument(name, original.decode("utf-8")), encoding="utf-8")
    (args.output / "archive.sha256").write_text("".join(manifest), encoding="utf-8")


if __name__ == "__main__":
    main()
