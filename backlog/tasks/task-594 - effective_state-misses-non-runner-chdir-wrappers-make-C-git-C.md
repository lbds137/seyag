---
id: TASK-594
title: effective_state misses non-runner chdir wrappers (make -C, git -C)
status: Ruled Out
assignee: []
created_date: '2026-12-25T15:31:00Z'
updated_date: '2027-01-02T11:33:29Z'
labels:
  - hooks
dependencies: []
priority: medium
ordinal: 594000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Found in the TASK-593 review round 1 (PR #971), deferred there: `effective_state()` (plugins/seyag/hooks/lib/shell_state.py) corrects a recorded state for runner wrappers by applying `unwrap_runners()`'s `info["chdir"]` (plugins/seyag/hooks/lib/shell_quotes.py), so both consuming guards (push_tree replay and checks/upstream-submission-guard.py) judge the inner command in the directory it actually ran in. Wrappers outside the runner set that move the effective cwd for their inner command — `make -C dir`, `git -C dir`, `tar -C`, container `-w` — are not unwrapped: a state recorded for a command under such a wrapper anchors and replays with the shell's cwd, not the wrapper's.

Work: (1) falsification pass first — replay local session logs for these wrappers under commands that also carry substitution spans; if none appear, record that here and close as Ruled Out. (2) If they appear: a shared unwrap_runners change (both guards consume it), one probe per added wrapper, and the deferral-anchor docs updated in the same diff.
<!-- SECTION:DESCRIPTION:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
2027-01-02 (Seyag B): ruled out per Work (1) falsification pass (Driver: Gemini Neon (High); Review rounds: 0 — backlog-only close).

Replayed across all local transcripts, subagent transcripts, and agy transcripts (~287,900 JSONL lines) via `session-log grep --role tool --subagents --no-archive --no-history --no-corpus --scan-stats`, anchored to `^(?:Bash |run_command: )`:

- Positive control (`git -C <dir>`): **1,108 hits** (121 transcripts, 39 agy transcripts; 92,516 decoded).
- `make -C` / `--directory`: 3 hits total — 1 `make -C <dir> -n` dry-run with **0** substitution spans, and 2 self-hits from the grep commands themselves. **0** hits with substitution spans or inner commands.
- `tar -C` / `--directory`: 14 hits (subst after) and 17 hits (subst before), all archive/extract pipelines (`git archive ... | tar -x -C` or `tar -C ... -cf - | tar -C ... -xf -`) with unrelated substitutions elsewhere in the shell command; **0** hits executing an inner command (`--to-command` / `--checkpoint-action`: **0 hits**, 35,160 decoded).
- Container `-w`/`--workdir` and sandbox `--chdir`: `podman` **0 hits** (537 decoded), `docker` **0 hits** (652 decoded), `distrobox` **0 hits** (226 decoded), `bwrap --chdir` **0 hits** (70 decoded).
- `git -C` inner-command forms (plain `git -C <dir> commit|push` is already parsed directly by `commit_diff.parse_git`): `rebase --exec`/`-x` **0 hits** (5,629 decoded), `submodule foreach` **0 hits** (100 decoded), `-c alias.` **0 hits** (4,685 decoded).

Shell semantics: `$(...)` and backtick substitutions on a `make -C`, `git -C`, or `tar -C` command line expand in the outer shell's cwd before the wrapper starts, so anchoring them at the shell's cwd is accurate; none of those three is a trailing-argv runner suitable for `unwrap_runners`, and container `-w` names a container-interior path rather than necessarily a host path.

Reopen trigger: container/sandbox `-w`/`--chdir` wrappers executing inner `git`/`gh` commands appear in real traffic.
<!-- SECTION:NOTES:END -->
