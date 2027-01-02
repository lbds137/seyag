---
id: TASK-668
title: 'backlog-lint: validate blocked_on entry shapes (TASK-343 lint half, lane B)'
status: Done
assignee:
  - Seyag B
created_date: '2027-01-01T10:48:00Z'
updated_date: '2027-01-02T00:14:00Z'
labels:
  - bin
  - tests
dependencies: []
priority: medium
ordinal: 668000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Lint half of TASK-343, split at claim (2027-01-01, lane rule: bin/** is Seyag Bs while both lanes run; the parent keeps the field definition and the skill examples). backlog-lint (plugins/seyag/bin/backlog-lint) validates frontmatter blocked_on: entries and rejects malformed ones. The parent card scope pre-decisions stand: shape validation only (a task In Progress whose prose names a blocker is not flagged), and owner: entries do not gate any status move.

The grammar is settled de facto: the platform side's fleet brief (lib/fleet_brief.py:3823, its TASK-453 scope 2) ships BLOCKED_ON_FORMS = '<repo>:TASK-N | owner:"TEXT" | event:"TEXT"' with a working parser whose comment cites this repo's TASK-343 lint as the shared grammar. Mirror it: <repo>:TASK-N unquoted; owner:"TEXT" and event:"TEXT" carry double quotes that are part of the value (readers strip them), so spaces inside the quotes are legal; an unquoted entry containing spaces, an empty entry, a bare TASK-N without a repo prefix, and an unknown prefix are malformed.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 backlog-lint validates blocked_on entry shapes and rejects malformed ones (empty entry, missing repo prefix on a TASK-N form, unquoted spaces in an owner: or event: line, unknown prefix), red-first with probe coverage
- [x] #2 Legal entries for all three forms pass the lint, including a foreign-repo prefix, on a fixture carrying both valid and invalid stores
<!-- AC:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
2027-01-01 (Seyag, split from TASK-343 at claim): lane B card (bin/backlog-lint + its probe); parent TASK-343 keeps the skill half (field definition, examples). Grammar reference: the platform side's lib/fleet_brief.py:3823-3881 (TASK-453 scope 2) already parses this exact grammar fleet-wide, and its blocked_on resolver and ask_stale depend on it — keep the two byte-compatible. Red-first: the probe rows land before the lint change.
Fold, low, from the coordinator (2027-01-01, verified by Seyag A against this repo at `82020056`): the `has_priority` check at `bin/backlog-lint:189` uses `^\s*priority:` and so matches indented keys — a nested `field_updated_at:` block's indented `priority:` line (a backlog.md 2.x shape) would pass a card that has no real top-level priority. The same unanchored regex sits at `hooks/lib/checks/backlog-priority-guard.py:101`; whole-class sweep (`git grep -n 's\*priority:' -- plugins/seyag/bin plugins/seyag/hooks`) finds exactly these two sites, and the reads at `bin/backlog-lint:448` and `:453` are anchored and fine. Ride: anchor both to the line start, add a probe row with a nested key.
Done 2027-01-01 (Seyag B): `plugins/seyag/bin/backlog-lint` now validates frontmatter `blocked_on:` entries against `<repo>:TASK-N | owner:"TEXT" | event:"TEXT"` (empty forms `[]`, bare key, `null`, `~`, `none` pass; prose is never scanned; `owner:` never gates status moves) and prints a distinct-file summary count. Both `has_priority` regexes (`plugins/seyag/bin/backlog-lint:206` and `plugins/seyag/hooks/lib/checks/backlog-priority-guard.py:101`) are anchored to line start (`^priority:`). Rebased onto `92cf5f87` (TASK-678); our `blocked_on` probe rows sit at `case 22a`, `case 22b`, `case 22c` (and `case 4b` passes `SYG_BACKLOG_EXTRA_KEYS=field_updated_at`). Red-first confirmed via `probe-red-check` at `92cf5f87` (`case 4b`, `case 22b`, `case 22c`). Canaries (verified on pre-rebase tree, plugin logic unchanged): purpose canary 13 new FAIL lines; `backlog-lint` anchor canary 1 new FAIL; `backlog-priority-guard.py` anchor canary 1 new FAIL; `_cut_yaml_comment` canary 3 new FAIL.
Round 1 (2027-01-01): rejected unquoted trailing `#` comments on `blocked_on:` entries (keeping `#` inside quotes and header-only comments legal), kept and documented single-entry scalar form, enforced exact lowercase `blocked_on:`/`owner:`/`event:`, cross-referenced `_cut_yaml_comment` from `_strip_comment`, flagged unclosed leading quotes in `owner:`/`event:` text, checked every duplicate `blocked_on:` key in frontmatter, declined a dedicated `SYG_BACKLOG_BLOCKED_ON_CHECK` toggle as `[residue]`, and added probe rows (`case 22a` scalar valid, `case 22b` tasks 12-20, `case 22d` missing priority + malformed `blocked_on`).
Round 2 (2027-01-01): factored shared `_scan_yaml_quotes` (`backlog-lint:585`) for `_cut_yaml_comment` (`:634`) and `_split_flow_list` (`:642`) opening quotes only at scalar start (aligning with YAML plain-scalar rules: plain-scalar `: `, ` #`, and flow-list `,` rejected; whole-entry YAML quoting `"owner:TEXT"` / `'event:TEXT'` accepted and documented), dropped `none` and quoted `"[]"` from empty forms, flagged block items missing a space after `-`, reported duplicate `blocked_on:` keys even when valid, and updated `case 22a`/`22b` (`task-12`, `task-20`..`task-28`). Reconciliation: `Done` note's `backlog-lint:206` and `_cut_yaml_comment` canary `3 new FAIL` were pre-Round-1 values; Round 1 was `:210` / `6 new FAIL`; Round 2 final `has_priority` line is `plugins/seyag/bin/backlog-lint:214` (and `backlog-priority-guard.py:101`) and `_cut_yaml_comment` canary is `8 new FAIL`.
Round 3 (2027-01-01): rejected whole-entry YAML quoting (quote only the text: `owner:"TEXT"` or `event:"TEXT"`), deleting `_scan_yaml_quotes`, `_cut_yaml_comment`, and `_split_flow_list` (~60 lines) and dropping the dangling `_cut_yaml_comment` reference from `_strip_comment` (`backlog-lint:150`). Accepted tab or space after `-` in block items, tightened empty null forms to exact YAML `null`/`Null`/`NULL`/`~` (rejecting `nUlL`), folded `task-20`'s duplicate-key check into `case 22b`'s spec loop, and updated `docs/tools.md:75` plus `case 22a`/`22b` (`task-4`, `task-5`, `task-12`, `task-15`..`task-16`, `task-26`, `task-29`..`task-32`). Final `has_priority` regex line is `plugins/seyag/bin/backlog-lint:212` (and `backlog-priority-guard.py:101`); trailing-comment canary yields `8 new FAIL`; `probe-red-check` at `92cf5f87` yields `39 FAIL`.
<!-- SECTION:NOTES:END -->
