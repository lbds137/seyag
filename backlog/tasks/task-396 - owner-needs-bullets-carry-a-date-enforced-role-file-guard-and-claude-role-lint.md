---
id: TASK-396
title: >-
  section-write-guard: single-writer enforcement for CLI-managed markdown
  sections (role files)
status: Done
assignee:
  - seyag
created_date: 2026-12-10 13:56
updated_date: '2026-12-13T03:08:00Z'
labels:
  - hooks
  - role-files
dependencies: []
priority: high
ordinal: 396000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Enforce single-writer ownership on CLI-managed markdown sections (such as owner-needs and in-person sections in role files) via a generic, inert-by-default PreToolUse hook on Edit|Write|MultiEdit. Direct Edit/Write/MultiEdit calls that modify any configured protected section are blocked and directed to the role/file CLI's structured add/done verbs (configurable CLI hint). Edits to unprotected sections of the same file pass untouched. Strictly generic and public-safe: no private names, host paths, or downstream repo names in code, defaults, or docs. Downstream tooling coordinates the matching write-time validation, parser hardening, and --lint backfill.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 PreToolUse hook (Edit|Write|MultiEdit) is inert with zero python forks until configured via a paths/sections config file (glob lines + section: NAME lines, following clock-stamp-guard conventions)
- [x] #2 Blocks any Edit, Write, or MultiEdit on a matched file that adds, removes, renames, or alters content inside any configured protected H2 section (respecting fenced code blocks), while allowing edits that leave all protected sections unchanged (and allowing a brand-new file with empty protected-section stubs)
- [x] #3 Block message names the modified protected section(s) and directs callers to the CLI's structured add/done verbs, appending an optional configurable hint knob when set
- [x] #4 Wired into events.json, components.tsv (dedicated component toggle in full + guards profiles), knobs.tsv (with updated user-ceiling and regenerated docs/config.md), README.md, and verified end-to-end through both Claude Code and agy adapter payloads
<!-- AC:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
- Filed from the coordinator's cross-session task (2026-12-10 13:53); owner decision behind it relayed by the coordinator, not typed by the owner in this session.
- Env names in the coordinator's ask (`SYG_ROLE_DIR`, `SYG_NEEDS_OWNER_SECTION`) are placeholders to pin at spec time against what the role tooling actually reads.
- The lint half touches the `claude-role` bin in its own repo; keep this task's AC there coordinate-shaped so either repo can close its half without stalling the other.

2026-12-12: Promoted to high priority and widened from undated-bullet-only enforcement to full single-writer enforcement on protected sections (owner ruling).
<!-- SECTION:NOTES:END -->

## Final Summary

<!-- SECTION:FINAL_SUMMARY:BEGIN -->
Shipped `section-write-guard` in PR #694 (`fc41f4b7`, merged `cfe055a6`):
- PreToolUse hook (`plugins/seyag/hooks/section-write-guard.sh`) + pure-Python section diff library (`plugins/seyag/hooks/lib/section_write_guard.py`) enforcing single-writer ownership on configured H2 sections across `Edit`, `Write`, and `MultiEdit`.
- Zero-python disarm path when `SYG_SECTION_GUARD_PATHS_FILE` is unset/empty/missing or file path is outside configured globs; fail-open on internal errors; optional `SYG_SECTION_GUARD_HINT` block-message suffix.
- Wired in `events.json`, `components.tsv` (`section-write` in `full` + `guards`), `knobs.tsv` (`user-ceiling 243 -> 245`), regenerated `docs/config.md`, and `README.md`.
- Verified by 54-case `plugins/seyag/hooks/section-write-guard.probe.sh` (Claude Code + agy adapter payloads, decoy-python3 zero-fork proof, SIGPIPE drain), full 166/166 probe suite, and 15/15 CI checks + `claude-review` VERDICT: PASS.
- Companion `claude-role` hardening tracked separately in TASK-413.
<!-- SECTION:FINAL_SUMMARY:END -->
