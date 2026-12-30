---
id: TASK-328
title: 'lossy-pipe-guard rule 1 widen: filtered state-changing non-git commands'
status: Done
assignee: []
created_date: '2026-12-02T21:42:00Z'
updated_date: '2026-12-03T07:35:00Z'
labels:
  - hooks
dependencies: []
priority: low
ordinal: 328000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Why: rule 1 blocks lossy pipes only for git commit and push. Any other state-changing CLI piped through tail/head/grep still hides its failure. Observed 2026-12-02 in a machine-local fleet session: a config-stamping CLI call piped through tail -1 hid an unknown-argument usage error, so the caller read the usage line as an env refusal and hand-edited the file the tool owns - the exact hand-edit-over-format-drift class the stamp tool exists to prevent. Same failure shape as the swallowed commitlint rejection rule 1 already blocks, one step outside git.

What: widen rule 1 (the ANY-filter family) to state-changing non-git commands. Suggested shape, mirroring the gh WRAPPERS mechanism: a project-declared token list (e.g. SYG_LOSSY_PIPE_STATE_CMDS) naming mutating command words; block lossy filter stages after a listed token; document that read-only commands stay allowed; keep the no-bypass-token stance of the hook header. Design freedom stands - the rule could instead name a curated default set plus the env opt-in.

Acceptance: a listed state-changing command piped into tail is blocked with a message naming the rule; a read-only command piped the same way passes; the probe suite covers both cases; a note records that the source project's .claude/hooks/lossy-pipe-guard.sh port needs the same widening after this lands.
<!-- SECTION:DESCRIPTION:END -->

## Final Summary

<!-- SECTION:FINAL_SUMMARY:BEGIN -->
Shipped by #559 (merge 19b6a58b, released in 0.3.265 #561 merge da085a35): `SYG_LOSSY_PIPE_STATE_CMDS` widens rule 1 to project-listed state-changing non-git commands — a listed word's piped output blocks with its own banner (`block:state`), unset/empty is byte-identical to before; a read-only command piped the same way passes (probe-pinned both directions). Probe 228 green incl. whitespace-only-list and banner exit-2 pins; red-first 9 at base; both token-boundary mutations canaried; replay over 7 days of logs: 1,516 blocks, 0 state-family (off by default, list unset fleet-wide). Two claude-review rounds PASS; review lows carried in docs/local/next-pr-lows.md. NOTE (acceptance): The source project `.claude/hooks/lossy-pipe-guard.sh` port needs the same widening — the source-project session was pinged on 2026-12-03 when this landed.
<!-- SECTION:FINAL_SUMMARY:END -->
