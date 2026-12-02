---
name: dial-presets
description: Inspect, draft, validate, and review Dial OSS presets for the Ulanzi D100H with its native profile format and local MCP and ACP helpers.
---

# Dial OSS presets

Use the bundled Dial OSS MCP server to call `describe_preset_schema` and `list_presets` before drafting a preset. Use the reported profile IDs and native schema. Preserve existing device bindings outside the requested changes. Look up app commands with `lookup_app_shortcuts` or `search_app_shortcuts` and retain the source when you present a shortcut.

Export a profile with `export_preset` for a starting point. Save native files with the `.dialoss` extension. Call `validate_backup` and `preview_import`, then review the file before importing it through Settings Files.

For live edits, use `dial-oss-agent acp` or prepare a JSON proposal with `dial-oss-agent prepare proposal.json`. Show the before-and-after review to the user. Apply its review ID only after approval. Discard a declined review. If mappings changed before apply, prepare and show a fresh review.
