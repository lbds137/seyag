---
id: TASK-374
title: >-
  Locale-independent case folding: ${x,,}/${x^^} and [A-Za-z] ranges misbehave
  under tr_TR (guards, config loader)
status: Done
assignee: []
created_date: '2026-12-07T22:40:00Z'
updated_date: '2026-12-08T16:56:00Z'
labels:
  - security
  - locale
dependencies: []
priority: medium
ordinal: 374000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
This is a class sweep from the #637 review (finding 1). Bash's `${x,,}` and `${x^^}` and regex ranges like `[A-Za-z]` follow `LC_CTYPE`/`LC_COLLATE`. Under `tr_TR.UTF-8`, `I` lowercases to a dotless `ı` and `i` uppercases to a dotted `İ`.

Observed on 2026-12-07 with `LC_ALL=tr_TR.UTF-8`:
- `${p,,}` of `.GIT` gave `.gıt` (`od -c`: `. g 304 261 t`).
- `hooks/lib/config-env.sh` warned `malformed key: invalid name` for nine valid keys of a real config file. `_syg_cfg_valid_path` uses `^[A-Za-z0-9_-]+...$`, and `${name^^}` at line 358 would also mis-map `i`. Inferred, not yet probed: the whole config is lost under that locale.

#637 fixes brief-fields itself with bracket patterns (`[gG][iI][tT]`). The class: `git grep -n -e ',,}' -e '\^\^}' -- plugins/seyag/bin plugins/seyag/hooks plugins/seyag/lib` found 11 sites at origin/main 9dccf0aa (positive control: brief-fields:269). The remaining 10:
- `hooks/private-term-guard.sh:196` and `hooks/session-url-gate.sh:170` match `${CMD,,}` against `hookspath|include|alias|...|config`. An uppercase `INCLUDE` or `HOOKSPATH` with an `I` may slip past under tr_TR. These are security sites; probe them first.
- `hooks/lib/config-env.sh:358` (`${name^^}`) plus its `[A-Za-z]` validator (line 132), and the Python twin `lib/config_env.py` (check whether it shares the failure).
- `bin/claude-usage:416,1021`, `bin/fixup-push:278,299`, `bin/scope-drift:189`, `bin/statusline:305` and `hooks/route-check.sh:81`. Each needs a merits check: most compare ASCII identifiers, where a mis-fold mostly fails safe, but read each one.

Fix shape: pin `LC_ALL=C` for the folding (a `local LC_ALL=C` in a function, or a C-locale subshell), or use bracket patterns. Add a probe row per security site, run under tr_TR when the host has it; the #637 probe row in `tests/brief-fields.probe.sh` shows how to find or build the locale.

Start condition: the next PR touching any listed file, or now for the two guard sites, which are security.
<!-- SECTION:DESCRIPTION:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
2026-12-08, 0.3.299: the two guard sites are fixed. `private-term-guard.sh` and `session-url-gate.sh` fold through `fold_cmd` (`local LC_ALL=C`; the caller's locale comes back on return, and an unset `LC_ALL` stays unset; probed under `LC_ALL` and under `LC_CTYPE` alone). Probe rows: `git -c INCLUDE.path=… fetch` and `git -c ALIAS.f=… f` block in the default locale and under tr_TR. Red before the fix: under tr_TR, the original hooks exit 0 on both tr_TR rows.

Still open: `hooks/lib/config-env.sh:358` plus its `[A-Za-z]` validator, the Python twin `lib/config_env.py`, and the seven bin/route-check sites listed above, each with a merits check. Start condition unchanged: the next PR touching any of those files.

Gate coverage gap (#646 review, finding 1; security, so filed rather than carried): when the host has no tr_TR locale and `localedef` can't build one, the tr_TR rows in both guard probes print `SKIP` and the probe still passes. The same goes for the #637 row in `tests/brief-fields.probe.sh`. Unverified whether the gate runs them: the cloud VM is Ubuntu 24.04.5 (`cloud-setup.out`), and `suite.out` lists one line per probe file, so it can't show PASS against SKIP. The GitHub shard logs (`gh api .../jobs/<id>/logs`) printed none of the per-row PASS/SKIP lines. Fix shape: count a missing tr_TR as FAIL under `SYG_PROBE_REQUIRE_SANDBOX=1` (the gate flag), and make sure the cloud setup and CI provide the locale (the `locales` package, or `localedef` with `/usr/share/i18n/locales/tr_TR`). Do this first when the task resumes, before the remaining sites, because their probes rely on the same rows.

2026-12-08 (#647, 0.3.300): gate-coverage gap closed. `tests/tr-locale.sh` finds or builds tr_TR and accepts it only if `I` folds to a dotless i. Under the gate flag, a missing locale FAILS. Cloud run t374g on 3f726837 was green with the flag set, so the Ubuntu VM has a usable tr_TR. The CI shards on #647 answer for the GitHub runners. The helper's reject branch has been checked only at shell level.

2026-12-08, next unit: WIP on local branch `worktree-agent-t374h` (commit ef68ac0c, in worktree `.claude/worktrees/t374g`, unpushed).
- config-env.sh folds and matches in the C locale: `_syg_cfg_valid_path`, `_syg_cfg_number_form` and `_syg_cfg_env_name`. A tr_TR parity row in config-env.probe.sh is green with the fix and red against origin/main. config_env.py needs no change: the parity row shows Python correct under tr_TR.
- claude-usage:1021 (fail-open model cap), fixup-push:278/299, scope-drift:189 and statusline:305 fold through `local LC_ALL=C` helpers. Scope-drift row 2t is red before the fix and green after.
- Merits, no change: claude-usage:416 (`http/`, `retry-after:`) and route-check.sh:81 (`1|true|yes|on`, `0|false|no|off`). No keyword has an `i`, so the match is the same; route-check also fails closed.
- BLOCKER for that unit: fixup-push row p2 is vacuous. Under tr_TR, fixup-push refuses earlier ("origin URL is not a supported host URL") because its `[A-Za-z0-9._-]` URL regexes (lines 149, 241-251) miss. Fix those ranges, then make p2 assert the positive outcome (as case 1 does) before pushing. Also fix the range lines in the same touched files: statusline:441 and claude-usage:342.

Range class (measured 2026-12-08 on the Deck; wider than the `,,`/`^^` sites above). Under `LC_ALL=tr_TR.utf8`, bash `[[ =~ ]]` and `grep -E` ranges `[a-z]`, `[A-Z]` and `[A-Za-z0-9._-]` miss BOTH `i` and `I`. Case globs, sed and awk match. `LC_COLLATE=C` fixes it under `LANG=tr_TR` but not under `LC_ALL=tr_TR` (LC_ALL outranks it). `git grep -nE '\[[^]]*(a-z|A-Z)[^]]*\]'` over bin/hooks/lib shell files gives 177 lines in about 50 files. They include guards: env-print-guard (15), lossy-pipe-guard (10), cwd-drift-guard, push-tree-guard, publish-gate, pr-body-ref-gate. Not every line is a bash regex: some are sed/awk/jq, which are unaffected. Before picking a mechanism, check three things:
1. Is `hooks/run.sh` the single entry for every hook? If so, one pin there replaces about 40.
2. A pin must handle `LC_ALL` (for example `local LC_ALL=C` per match, or rewriting LC_ALL into category variables at entry).
3. Compare a script-wide `C` with `C.UTF-8` on `${#x}`, `${x:0:40}`, `[[:alnum:]]` and child-process output.

2026-12-08 (#648, 0.3.301): the t374h unit ships the config-env, claude-usage (gates-file `KEY=VALUE` match and model cap), fixup-push (origin URL, branch name, nwo), scope-drift, statusline and api-credit-ledger sites. Each has a tr_TR row that is red before the fix and green after. fixup-push p2 now asserts a full push. Real bug found on the way: under tr_TR, claude-usage rejected a whole gates file that set any key with an `I` (`…_ZAI_WEEK_RESERVE`, `…_UNTIL`), and the env gates applied instead.

Range class narrowed (git grep on origin/main after #648 merges, probe files excluded). Most of the 177 lines are embedded Python (`re.compile` in heredocs, e.g. env-print-guard's 188-226), which tr_TR leaves alone: Python `re` was checked under tr_TR and matches `CI_LANE`. What is left for bash:
- 28 lines with a literal range after `=~` (no `LC_ALL=C`) in 15 files: long-job 6, driver-retire 3, push-tree-guard 2, config-env 2 (check whether these sit inside the new pinned helpers), handback-live-task-gate 2, cwd-drift-guard 2, scratch-dir 2, driver-clone 2, and one each in self-matching-pattern-guard, run.sh, route-check, safe-worktree-clean, gate-sandbox, gate-run and claude-role.
- 33 `=~ $VAR` uses whose pattern sits in a variable, such as env-print-guard `_ADMIT_RE` at :168, used at :1242 and :1380. The literal grep misses these, so read each one.
- 1 direct `grep -E` with a range.
Each needs a merits check: does a miss on `i`/`I` fail open or closed?
2026-12-08 (#649, 0.3.302): range class shipped. Mechanism: `hooks/run.sh` exports `LC_ALL=C.UTF-8` (plain `C` when a builtin check shows C.UTF-8 did not take) before any knob read, so every hook it starts matches ranges in ASCII; measured: plain `C` cuts multibyte strings (`${x:0:2}` of `hé…` gives `h \303`), C.UTF-8 does not, and an exported missing locale makes every child bash warn. Bin scripts are not behind run.sh and several launch the user's own commands, so each listed site matches through a per-file `c_match` (`local LC_ALL=C`). Confirmed fail-open fixed: self-matching-pattern-guard `-if`/`-fi`. Fail-closed fixed: driver-clone/driver-retire/scratch-dir/gate-run/gate-sandbox/long-job name checks, safe-worktree-clean URL host parse, user branch regexes. Merits, no change: `worktree-transfer:430` and `probe-red-check:201` (no range), the one `grep -E` range site (a comment, `env-print-guard.sh:48`), and embedded Python `re` (locale-independent). Hook-side per-file helpers (fold_cmd, config-env) stay for direct callers such as probes and `pr-open --check`. Ruled out: a shared `hooks/lib/` fold helper (#646 low 4), because the run.sh pin covers the hook path centrally. Remaining: hooks called directly (not through run.sh) still follow the caller's locale; only `pr-open` does so in production, and the two hooks it calls have no range site.

2026-12-08 closeout: every site in the description and in the range class has shipped (#646 guards, #647 gate coverage, #648 config-env and bin folds, #649 run.sh pin and bin c_match). Direct hook callers re-checked on origin/main 698a5fe2: pr-open is the only bin script that runs hooks directly (git grep for hooks/*.sh in bin), and neither upstream-submission-guard.sh nor pr-body-ref-gate.sh has an =~ or grep -E range. Left over: #649 low 2 (the plain-C fallback can cut multibyte text in guard JSON) is filed as TASK-377 because it touches security. #649 lows 1, 3 and 4 and #646 low 2 ride in next-pr-lows.md.
<!-- SECTION:NOTES:END -->
