---
id: TASK-285
title: >-
  cloud-guard: vendor deck-platform bin/cloud-guard into .claude/hooks + 3 hook
  registrations
status: Done
assignee: []
created_date: '2026-11-29T09:52:00Z'
updated_date: '2026-11-29T16:20:00Z'
labels:
  - cloud
dependencies: []
priority: medium
ordinal: 285000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Peer ask 11-29 from the canonical repo (TASK-383 L3 upstream, deck-platform d2887a5e). Vendor bin/cloud-guard (209 lines, sha256 84ea73ce82c621103cca677b39d863bb00deef0ff43177568778081db8a5e651) byte-identical as .claude/hooks/cloud-guard.sh beside cloud-gate.sh. Register in .claude/settings.json: SessionStart --session-start (30s), UserPromptSubmit --user-prompt-submit (20s), PreToolUse matcher * --pre-tool-use (120s, onFailure block, exit 2 = deny). All no-op unless CLAUDE_CODE_REMOTE=true; keep the inline remote check first so local sessions pay no fork. Owner OK'd the settings.json wiring 2026-11-29. Reply to the requesting peer with the sha.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 Vendored body byte-identical to the canonical upstream at d2887a5e (sha256 checked in a probe)
- [x] #2 Three registrations wired; a local (non-remote) session runs no guard process
- [x] #3 Probe covers deny on gate refusal, allow unlock, compact/resume keep grant
- [x] #4 Docs note: a cloud session on a tree without the registrations runs unguarded
<!-- AC:END -->
