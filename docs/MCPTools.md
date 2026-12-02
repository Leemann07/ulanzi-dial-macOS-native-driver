# Dial OSS MCP tool reference

Dial OSS bundles `dial-oss-mcp`, a local stdio server for inspecting presets, checking shortcuts, and previewing imports. Choose **Help → Copy MCP Configuration** to get the command for your installed copy. [Connect a client](UserGuide.md#connect-a-local-mcp-client)

## Tools

| Tool | Arguments | Result |
| --- | --- | --- |
| `describe_preset_schema` | None | Native backup and approved-edit proposal formats, D100H control identifiers, supported actions, and examples |
| `get_preset_starting_point` | `starting_point` set to `blank` or `all_applications` | A portable starter profile with its dependencies |
| `list_presets` | None | Saved profile IDs, names, app associations, and automatic defaults |
| `lookup_app_shortcuts` | Command `query` and either `profile_id` or `bundle_id` | Matching shortcuts and their sources |
| `search_app_shortcuts` | One to eight workflow `terms` and either `profile_id` or `bundle_id` | Relevant shortcuts and their sources |
| `export_preset` | `profile_id` from `list_presets` | Profile backup JSON with linked profiles and macros |
| `validate_backup` | Absolute `path` to a local `.dialoss` file | Format validation, archive version, and profile and macro counts |
| `preview_import` | Absolute `path` to a local `.dialoss` or `.contourshuttle` file. For a Shuttle backup with multiple models, supply `model` as `express`, `proV1`, or `proV2`. | Profile and macro changes from a merge, plus skipped mapping counts for Shuttle backups |

The shortcut tools can read live menus through the running driver with Accessibility access, and shortcut tables from installed Help. The `documentation_urls` field lists references declared by the target app.

## Review and apply

Use `describe_preset_schema` to plan mappings, `validate_backup` to check a native file, and `preview_import` to see its effect on your settings. MCP reads saved mappings and previews changes in memory. Apply the reviewed backup through **Settings Files → Import Settings**, or prepare an explicit proposal and approve it through ACP or the local command. [Settings files](UserGuide.md#settings-files) · [Approved live edits](UserGuide.md#apply-approved-preset-edits)
