---
id: TASK-345
title: Make the council/etzah MCP tool prefix configurable (knob, default etzah)
status: Done
assignee: []
created_date: '2026-12-03T22:17:00Z'
updated_date: '2026-12-30T03:59:41Z'
labels: []
dependencies: []
priority: medium
ordinal: 345000
---



## Why

The council MCP server re-registered under the key `etzah` on 2026-12-03 (owner ruling ~17:02, relayed by the coordinator); tools are `mcp__etzah__*` for new sessions. Seyag still hardcodes the old `mcp__council__` prefix in 3 files (the council skill among them), so shipped guidance names a key another install may not use.

## Ask

Make the tool prefix configurable (settings/env knob, default `etzah`), kept generic for the public repo — other users may register the server under any key. Sweep all instances; probes pinning the old prefix change in the same diff. Until it lands, sessions still see the real tool names in their tool list.

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
- Added user-scope knob `SYG_COUNCIL_MCP_SERVER` (group `session`, default `etzah`) to `plugins/seyag/config/knobs.tsv` (raised `user-ceiling` 307 → 308) and regenerated `docs/config.md`.
- Updated `plugins/seyag/hooks/session-start.sh` to announce `SYG_COUNCIL_MCP_SERVER` on `startup`, `clear`, and `compact` (outside `rules` and `driver-lines`, before `SYG_PICK_CMD`) when set and valid (ASCII `[A-Za-z0-9][A-Za-z0-9._-]*` with no `__`, checked under `LC_ALL=C`); invalid values emit a warning without echoing the raw value and fall back to default `etzah`.
- Updated `plugins/seyag/skills/council/SKILL.md` (description, opening note, 15 `mcp__council__` → `mcp__etzah__` replacements, and `## Available Tools` line), `tests/chrome-loss-scan.probe.sh` (`mcp__council__ask` → `mcp__etzah__ask`), `docs/skills.md`, and `docs/hooks.md`.
- Added `SYG_COUNCIL_MCP_SERVER` probe rows (including `runproj` config-loader rows and invalid-value checks) to `plugins/seyag/hooks/session-start.probe.sh`, added `tests/council-skill.probe.sh` (registered in `tests/probe-durations.tsv`), and verified `mcp__council__` has zero remaining hits under `plugins/` and `tests/`.
<!-- SECTION:NOTES:END -->
