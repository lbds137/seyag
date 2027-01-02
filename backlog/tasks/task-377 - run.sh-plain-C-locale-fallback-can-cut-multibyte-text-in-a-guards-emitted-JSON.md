---
id: TASK-377
title: >-
  run.sh plain-C locale fallback can cut multibyte text in a guard's emitted
  JSON
status: Done
assignee: []
created_date: '2026-12-08T16:56:00Z'
updated_date: '2027-01-02T02:13:10Z'
labels:
  - security
  - locale
dependencies: []
priority: medium
ordinal: 377000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
From the #649 review (low 2), filed instead of carried because it touches a guard's output path. hooks/run.sh syg_c_locale pins LC_ALL=C.UTF-8 and falls back to plain C when a builtin check shows C.UTF-8 did not take (run.sh:212-222). Measured in #649: under plain C, ${x:0:2} of 'hé…' gives 'h \303', a cut multibyte character. Review claim, not yet probed: a guard that truncates a message with ${x:0:N} and emits it in hook JSON would then emit invalid UTF-8, and if Claude Code fails to parse that output the guard's decision may be lost (possible fail-open). Unverified which hosts take the fallback: the host and the Ubuntu cloud VM both have C.UTF-8. Fix options from the review: (a) in the fallback, keep the caller's UTF-8 LC_CTYPE and set LC_COLLATE=C with LC_ALL unset (moving a set LC_ALL into LANG first; #649 measured that LC_COLLATE=C fixes ranges under LANG=tr_TR); measure ranges under tr_TR before choosing; (b) a probe that forces the fallback and asserts every emitted JSON parses. Start condition: the next run.sh touch, or before any report of a host without C.UTF-8.
<!-- SECTION:DESCRIPTION:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
Review leftovers that belong to this task (read against the code 2026-12-17, still open then):
- L081.1 run-sh dispatcher: Fix the plain-C locale fallback per TASK-377 (possible invalid UTF-8 in emitted hook JSON). [entry item 2: the plain-C fallback can cut a guard's multibyte message into invalid JSON; filed as TASK-377, which is open in the backlog]

Resolved (2027-01-02, disproved + pinned):
- Fail-open claim disproved across all 164 hook/lib files under `plugins/seyag/hooks/`:
  - All 5 PreToolUse JSON-decision guards (`command-rules-guard`, `discard-guard`, `force-push-guard`, `lossy-pipe-guard`, `worktree-branch-guard`) are Python (`json.dumps` / `json_fields.dumps`, Unicode code-point slicing, PEP 540 UTF-8 mode under `LC_ALL=C`). The 1 bash JSON-decision hook (`limitation-disposition-check.sh`) emits a static ASCII `$MSG` via `jq -nc --arg`.
  - Every dynamic bash JSON emitter (`claim-shape-guard.sh`, `context-size-reminder.sh`, `limitation-disposition-check.sh`, `route-check.sh`, `session-start.sh`, `status-claim-cite.sh`, `run.sh:541,688`) uses `jq --arg`, which replaces cut UTF-8 bytes (`0xc3`) with `U+FFFD` (`0xef 0xbf 0xbd`) and emits strictly valid UTF-8 JSON. The remaining non-`jq` bash JSON emitters are static ASCII literals (`run.sh:474,476,482,568,570`).
  - All bash slicing sites (`route-check.sh:84,178`, `claim-shape-guard.sh:222` `awk substr`, `dispatch-spec-ledger-gate.sh:314`, `queued-message-receipt.sh:354,359`, `lib/config-env.sh:172`) either pass through `jq --arg`, emit exit-2 stderr (not JSON), emit advisory plain stdout (documented at `queued-message-receipt.sh:50-52`), or emit stderr warnings.
  - `run.sh:1011` event merge reads hook stdout/stderr with `jq --rawfile`, replacing dangling UTF-8 bytes with `U+FFFD` even for a non-`jq` hook emitting raw invalid UTF-8 inside JSON or on exit-2 stderr, preserving blocks. `lib/agy_adapter.py` reads `--out-file`/`--err-file` with `encoding="utf-8", errors="replace"` and emits ASCII `json.dumps`.
- Option (a) (`LC_COLLATE=C` with caller `LC_CTYPE` and `LC_ALL` unset) ruled out by measurement under `tr_TR.UTF-8` (`LC_CTYPE=tr_TR.UTF-8`, `LC_COLLATE=C`): ranges `[a-z]`/`[A-Z]` work, but case folding stays broken (`shopt -s nocasematch; [[ GIT =~ git ]]` fails for `lossy-pipe-guard.sh:297`; `${x,,}` folds `GIT` -> `gıt` for `route-check.sh:81`, `role-file-size-guard.sh:35`, `run.sh:812`, `lib/prepush-direct.sh:69`; `${x^^}` folds `git` -> `GİT`; `awk tolower` folds `GIT` -> `gıt` for `claim-shape-guard.sh:221`). Plain `LC_ALL=C` stays the fallback.
- Option (b) shipped: documented rationale on `syg_c_locale` in `plugins/seyag/hooks/run.sh`, added forced plain-`C` regression rows in `plugins/seyag/hooks/run.probe.sh` section 8f (strict `UTF-8` + `json.loads` assertions on single-hook, Claude event merge, raw invalid-UTF-8 deny JSON, `--harness agy`, `route-check.sh`, and `dispatch-spec-ledger-gate.sh`). Also folded carried low `#838` on `syg_manifest_fail`.
<!-- SECTION:NOTES:END -->
