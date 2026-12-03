---
id: TASK-345
title: Make the council/etzah MCP tool prefix configurable (knob, default etzah)
status: To Do
assignee: []
created_date: '2026-12-03T22:17:00Z'
labels: []
dependencies: []
priority: medium
ordinal: 345000
---



## Why

The council MCP server re-registered under the key `etzah` on 2026-12-03 (owner ruling ~17:02, relayed by Deck); tools are `mcp__etzah__*` for new sessions. Seyag still hardcodes the old `mcp__council__` prefix in 3 files (the council skill among them), so shipped guidance names a key another install may not use.

## Ask

Make the tool prefix configurable (settings/env knob, default `etzah`), kept generic for the public repo — other users may register the server under any key. Sweep all instances; probes pinning the old prefix change in the same diff. Until it lands, sessions still see the real tool names in their tool list.
