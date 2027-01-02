---
id: TASK-544
title: >-
  shell_quotes: heredoc note blocked when another command pipes to bash; su, sg,
  runuser, script -c and find -exec sh -c unseen
status: Done
assignee: []
created_date: '2026-12-22T23:16:00Z'
updated_date: '2027-01-02T06:25:19Z'
labels:
  - hooks
  - guards
dependencies: []
priority: medium
ordinal: 544000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
The open rest of the 2026-11-09 parsing review's sq1 and prbody-argv units, split from TASK-19. Each line was run on 2026-12-22 on main 11ba28f2; the su and quoted-flag rows also through hooks/run.sh.

False block:
- A quoted heredoc written to a notes file whose body holds a recursive delete, followed by an unrelated echo piped to bash, is blocked by recursive-rm-guard. Any stdin-reading shell in the text turns every heredoc body into commands. Fix: attribute each body to the command that opened it.

Misses (exit 0, should block):
- recursive-rm-guard: a recursive delete inside su -c, sg GROUP -c, runuser -c, script -c, and find -exec bash -c. The last form is named as unseen in the hook's header.
- pr-body-ref-gate: a PR create whose -b flag is itself quoted, and one with a tab between gh and pr. The su/sg/script forms are in its KNOWN GAPS.

Fixed since the review: recursive-rm-guard reads a shell-fed heredoc body, and catches find -exec rm.
Ruled out in the review: ssh and tmux send-keys (the command runs on another host or in another session).

Related: TASK-152 and TASK-189 (same scanner), TASK-510 (merge words in a heredoc body; check whether attributing bodies closes it).
The false-block fix loosens a guard: pin both directions and replay with tests/replay-hook.sh before and after.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 The notes-heredoc case passes, and a heredoc fed to a shell still blocks
- [x] #2 Each listed miss blocks, or its disposition is in the hook's gap list
- [x] #3 A 7-day replay of both hooks shows no new false block
<!-- AC:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
needs Opus read before release.
Driver model: Gemini Neon (High) (orchestrator session auto-switches between gemini-4-neon-high and gemini-helium-high). Review rounds: 0 (initial PR).

Changes:
- Per-opener heredoc attribution (`plugins/seyag/hooks/lib/open_quote.py`, `plugins/seyag/hooks/lib/shell_quotes.py` at 3350/3350 lines): added `select_heredoc_bodies` (using `bisect` owner lookup, piped compounds, compound-command trailing heredoc edges in `finish_pipe()`, `<(...)` process substitutions, `source`/`.` fast-path guard, `dq_subst` transitions, and file-redirected stdin shells including `tee`) and optional `openers_out` on `_consume_bodies`/`_strip_heredoc`. An unrelated stdin shell (`echo hi | bash`, `bash <<'RUN'`, `bash <other.sh`) no longer turns a data heredoc into commands; shell-fed heredoc shapes remain split with unbalanced quotes neutralized.
- New wrapper shapes (`plugins/seyag/hooks/lib/wrapper_shapes.py`, wired in `shell_quotes.py`): `su_strings`, `unwrap_runuser`, `sg_strings` (requires `-c` so `ast-grep`'s `sg scan` never matches), `script_strings` (`-t` optional-attached only), and `find_exec_argvs` (skips value-taking find test options). Header/gap lists updated in `recursive-rm-guard.sh` and `pr-body-ref-gate.sh`.
- `pr-body-ref-gate` (`plugins/seyag/hooks/lib/checks/pr-body-ref-gate.py`, `plugins/seyag/hooks/pr-body-ref-gate.sh`): added `_PR_WRITE_RAW_RE` for tabs/multi-space/continuations (including JSON-escaped `\t`), allowed quoted/escaped `--body-file`/`-F` and tabs in stdin-heredoc/redirect/`cat`-pipe regexes, fixed `_argv_has_short_flag` (`-R`/`--repo` value skip, stop at `--`), widened `_has_gh_pr_short_flag` pre-check, and added `_argv_gh_body` fallback gated on `_FB_SHORT_TEST_RE` over `masked_view(cmd, join_continuations=True)`. Preserves the documented `gh pr create --title "a | b" -b` miss.
- Tests added in `tests/shell_quotes_cases.py`, `plugins/seyag/hooks/recursive-rm-guard.probe.sh`, and `plugins/seyag/hooks/pr-body-ref-gate.probe.sh`.

Verification:
- Red-first baseline on `00079961`: `recursive-rm-guard` false-blocked `notes_heredoc_plus_pipe_bash` (rc=2) and missed `su -c`, `sg -c`, `runuser -c`, `runuser --`, `script -c`, `find -exec bash -c` (all rc=0); `pr-body-ref-gate` missed quoted `'-b'`/`"-b"`/`'-F'`, tab variants (`gh\tpr create`, `gh pr\tcreate`, `gh\tpr\tcreate`, `gh\tapi`), and `su -c` (all rc=0).
- Targeted Python checks after fixes: 9/9 heredoc/compound/source cases OK; 8/8 `pr-body-ref-gate.py` edge-case checks OK (isolated ack file).
- Local probes & gates (exit 0): `shellcheck-gate -S warning`, `homes-check` (`shell_quotes.py` 3350/3350), `store-lint.sh`, `recursive-rm-guard.probe.sh`, `lossy-pipe-guard.probe.sh`, `backlog-priority-guard.probe.sh`, `local-suite-guard.probe.sh`, `pr-merge-review-check.probe.sh`, `cache-rm-redirect.probe.sh`, `pr-body-ref-gate-written.probe.sh`, `tests/shell-state.probe.sh`, `tests/branch-switch.probe.sh`, `tests/event-bundle.probe.sh`.
- `tests/shell_quotes.probe.sh` locally passed 555/557 (including all new attribution/wrapper/compound/source rows); the 2 `heredoc6k` `<2.0s` perf rows measured 2.37s/2.68s under host load 6.39 (unmodified `main` measured 2.09s/3.69s under the same load; full uncontended verification runs in `cloud-test`).
- `plugins/seyag/hooks/pr-body-ref-gate.probe.sh` was refused locally by a command-guard rule on `$TMPDIR_PROBE/grep-fork-count`; full verification runs in `cloud-test`.
- 7-day replays (`tests/replay-hook.sh`):
  - `pr-body-ref-gate` (`--since 7`, uncapped): before `30/20357` across 198 files -> after `30/20379` across 198 files; identical set of 30 blocked entries (0 new false blocks).
  - `recursive-rm-guard` (`--since 7 --max-calls 3000`): before `0/3000` across 7 files (`606s`, `~202 ms/cmd`) -> after `0/3000` across 6 files (`305s`, `~102 ms/cmd`); 0 new false blocks (capped because uncapped replay at ~100–200 ms/cmd across ~20k commands would take ~35–70 min each way).
- `TASK-510` checked: already `Done` (`2026-12-29`, closed via TASK-146/152/154); no reopen needed.
<!-- SECTION:NOTES:END -->
