---
id: TASK-96
title: 'session-log grep: #371 review lows (corpus stat race, tilde in corpus knob, history dedup role, per-entry hit, memory and chunksize)'
status: Done
assignee: []
created_date: '2026-11-22T18:10:00Z'
updated_date: '2026-12-14T10:15:00Z'
labels:
  - session-mining
dependencies: []
priority: low
ordinal: 96000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
These are the low findings from the #371 review (verdict PASS), still open:

1. `corpus_files` (`os.lstat`) and `grep_tasks` (`os.stat`) do not catch `OSError`. A corpus file that is renamed away mid-walk crashes grep with a traceback. Fix: skip the file and warn, as `scan_file` does.
2. `SYG_SESSION_LOG_CORPUS` entries are not tilde-expanded. A `~/...` value set in an env file silently matches nothing. Fix: apply `os.path.expanduser` per entry.
3. The 2 s history dedup in `merge_grep` counts transcript hits of any role. Under `--role all`, a nearby agent or tool hit can hide a history hit. Fix: restrict `near` to hits whose role starts with `user`.
4. `_history_hits` can print two lines for one prompt (display plus a pasted body) while the tail counts it once. Fix: stop at the first match per entry, or document the behaviour.
5. `scan_file` reads the whole file, and `-i` adds a lowered copy. Peak memory per worker is therefore about 2× the largest file, with up to 4 workers. `ex.map` also runs with `chunksize=1` over thousands of small files. Measure streaming against whole-file reads, and try a chunksize.

Probes: one case each for items 1–4, plus a timing note for item 5.

Recorded here, not code: the #371 core.md edit also removed "and enumerate the parts if that helps" (§ Answer her questions first), and "task files" and "before replying" from the "raised this before" line. The PR body named only the net byte change.
<!-- SECTION:DESCRIPTION:END -->

## Final Summary

<!-- SECTION:FINAL_SUMMARY:BEGIN -->
Shipped in PR #749 (`bffbe8d9`, cloud suite `b96-6d0670b2d5-20261214T095722Z` 170/170 green, `claude[bot]` PASS `6d0670b2`):
- Caught `OSError` around `os.lstat(full)` in `corpus_files()` and `os.stat(full)` in `grep_tasks()`, warning `cannot stat <path>: ...` and skipping vanished/inaccessible files instead of crashing.
- Applied `os.path.expanduser` to colon-separated `SYG_SESSION_LOG_CORPUS` entries (skipping empty segments) and `Path.expanduser()` to `SYG_SESSION_LOG_HISTORY`.
- Restricted 2 s history dedup in `merge_grep()` to `h[3].startswith("user")` (`user` and `user[mid-turn]`) so `agent`/`tool` hits under `--role all` never hide nearby history prompts.
- Added `break` after the first match in `_history_hits()` so one history entry emits at most one hit (preferring `display` over `pastedContents`), matching the tail prompt count.
- Switched `scan_file()` to 256 KB line-aligned chunk streaming (`SCAN_CHUNK_BYTES`) with deferred `bridge-session` flushing and added byte-capped / file-capped batching (`_pool_batches`, max 16 files / 256 KB) in `run_scan()`. Measured on synthetic mixed corpus (800 x 4 KB + 8 x 10 MB, 4 fork workers, `-i`): whole-file `cs=1` `0.376s` / `35188 KB` peak worker RSS (`+16.9 MB` above parent) vs chunk+batch `0.301s` (`-20%`) / `18152 KB` peak RSS (`+0 KB` above parent); 2000 x 4 KB small files `cs=1` `0.280s` vs `cs=16` `0.078s` (`-72%`).
- Added 11 probe cases in `tests/session-log.probe.sh` covering items 1–5 plus folded `#738` carried lows 1–3 (bounded `HOOK_BLOCK_PAT`, `--no-text` `--help` wording, `asks --json` `hook-block`/`unmeasured` pin).
<!-- SECTION:FINAL_SUMMARY:END -->
