---
id: TASK-465
title: >-
  claude-usage readings.jsonl self-clean: 35-day retention,
  env-overridable, 200-line floor
status: To Do
assignee: []
created_date: '2026-12-18T16:20:00Z'
labels:
  - bin
  - tests
dependencies: []
priority: high
ordinal: 465000
---

## Description

`plugins/seyag/bin/claude-usage`'s `log_reading()` grows `readings.jsonl`
unboundedly (~33 lines/day, 2723 lines / 464K since 2026-09-27; 7 consumers,
all month-scale — steady state after the cap: ~1200 lines / ~200K).

Add a retention pass INSIDE `log_reading()`'s existing flock subshell, AFTER
the append (so prune failure can never cost a reading): keep lines whose
`"epoch":<n>` value is newer than `now - RETENTION*86400` via one awk pass to
`${log}.retain.tmp.$$` + `mv -f`; floor at the most recent 200 lines no
matter their age (clock-jump guard). `CLAUDE_USAGE_READINGS_RETENTION_DAYS`
overrides; unset, non-integer, `0` and any invalid value fall back to 35 —
`0` is invalid BY DESIGN (prune-to-nothing is a footgun and would fight the
floor; settled with the dispatching session 2026-12-18). The writer's
contract is inviolable: never fails, never blocks, never prints.

Three red-first probe rows in `tests/claude-usage.probe.sh` (`ok:   ` pass
format): prune drops older-than-window lines; floor keeps exactly the last
200; invalid env falls back to 35 (36-day-old line vanishes).

Adopted by the owner via AUQ in the dispatching peer session 2026-12-18
("Adopt — dispatch to Seyag"), verified in that session's transcript by the
Seyag driver. Spec of record: `.claude/dispatch/ret35-spec.md` on the
Seyag session's machine (gitignored); the substance above is the whole unit.

PR body must carry: the fleet usage-meter heartbeat branch stays
UNPRUNED by design (revisit if its .git share passes ~50MB or end of Q1
2027); `usage-sweep` with an explicit `--since` older than ~35 days finds no
readings after this lands (accepted in the design AUQ); line COUNTS only in
any repo surface — usage figures never leave the machine.

Bump: resolved at PR-open time (0.3.332 if 0.3.331 has merged, else hold the
PR until it has — the two PRs must not collide on plugin.json/CHANGELOG).

## Notes

- MUST NOT change: `plugins/seyag/bin/usage-sweep`, any consumer outside
  this repo, `tests/usage-sweep.probe.sh`, `tests/zai-usage.probe.sh`,
  `docs/` beyond the CHANGELOG.
- No knobs.tsv row (hooks-config knob list; claude-usage env vars are
  documented in PR body + CHANGELOG per existing treatment).
