# Session-mining reference: closure re-check

A `shipped` disposition is provisional until post-ship transcripts show the underlying signal actually dropped. This keeps partial fixes (covering one path while leaving another open) from staying silently closed across runs.

## Closure-row format

Write every newly shipped disposition in the slug's `reports/README.md` as pending:

```
shipped (pending re-check) <commit/PR> · shipped_at <YYYY-MM-DDTHH:MM> · recheck_after <YYYY-MM-DD> · baseline_window <from>..<to> · baseline <hits>/<N> <unit> (<rate>) · signal <exact reproducible command/count recipe>
```

- **`shipped_at`:** Timestamp (`YYYY-MM-DDTHH:MM`, local time or trailing `Z` for UTC, matching `session-log --since` `Times T`) recording when the fix **went live** (for example, release install/reload or live deployment, not merely the PR merge date). A bare date defaults to local midnight in `session-log --since`, which would leak same-day pre-fix events into the post-ship count.
- **Default window:** `recheck_after` = `<YYYY-MM-DD>`, default 7 calendar days after `shipped_at`. A low-frequency workflow may record a longer window with an explicit reason at ship time.
- **`baseline_window` and `baseline`:** Record `baseline_window <from>..<to>` and an explicit denominator unit in `<hits>/<N> <unit> (<rate>)` (for example, `baseline_window 2026-12-01..2026-12-14 · baseline 8/16 sessions (0.50/session)` or `6/1200 turns (0.50/100 turns)`) so rate normalization and `< 4`-hit window-length comparisons are self-contained.
- **`signal`:** An exact, reproducible command or count recipe including every source and scope flag so before/after re-runs change **only** `--since` (and optional `--until`). Require **`--no-corpus`** on every `session-log grep` signal so mined-corpus files (including `reports/README.md`, which holds `signal <PATTERN>` verbatim with a post-ship mtime, plus older `SYNTHESIS-*.md` and extracts) cannot inflate post-ship hits. State source and scope flags explicitly (`--no-history`, `--no-agy`, `--no-archive`, `--role`, `--project`). Examples: `session-log grep --no-corpus --no-archive --no-history --project <slug> --role <role> --since <T> <PATTERN>`, a `session-log stats --since <T>` hook/class row, or a `session-log asks --since <T>` category row.
- **Verified state (passed re-check):**
  ```
  shipped (verified <YYYY-MM-DD>) <commit/PR> · before <rate> · after <rate> (<hits>/<N> <unit>) · signal <...>
  ```
- **Reopened state (failed re-check):**
  ```
  partial (reopened <YYYY-MM-DD>) <commit/PR> · before <rate> · after <rate> (<hits>/<N> <unit>) · signal <...>
  ```
- **Unverifiable state (deferral cap):**
  ```
  shipped (unverifiable <YYYY-MM-DD>) <commit/PR> · deferred <runs> runs / <days>d · signal <...>
  ```
  After **3 consecutive mining runs or 60 days past `recheck_after`** of `insufficient post-ship sample`, stop deferring and surface the row to the owner in `## Closure Re-checks` for an explicit close or keep-pending decision.
- **Legacy rows** predating this format: backfill from `SYNTHESIS-*.md` when a reproducible signal exists; otherwise mark `shipped (legacy, no signal)` once rather than fabricating a signal.

## Re-check procedure

Run in **Step 0** before launching miners or reporting new findings. For every `shipped (pending re-check)` row with `recheck_after <= today` (local `date`):

1. Confirm the commit/PR landed and went live.
2. Re-run `signal` with its exact recorded flags and `--since <shipped_at>` (changing only the time bound; `session-log --since <YYYY-MM-DDTHH:MM>` filters per event against the live timestamp so earlier same-day pre-fix events are excluded).
3. Check post-ship sample sufficiency before judging: if the post-ship window has `< 3` active sessions and `< 50` user turns on the slug — or, for rare signals with `< 4` baseline hits, a post-ship window shorter than `baseline_window` — keep the row `shipped (pending re-check)` and note `deferred: insufficient post-ship sample` in the run report so an idle week cannot verify a broken fix. Up to the cap (**3 consecutive runs or 60 days past `recheck_after`**), keep deferring; once reached, surface it to the owner as `shipped (unverifiable <YYYY-MM-DD>)` for an explicit close or keep-pending decision.
4. Record every evaluated row (verified, reopened, deferred, or capped-unverifiable) in a leading `## Closure Re-checks` section of `SYNTHESIS-<date>.md` and present it to the owner **before** new findings.

## Reopening as `partial`

- **Failed re-check** (due row with sufficient sample that misses the material-drop threshold):
  - Change the README disposition to `partial (reopened <YYYY-MM-DD>)` with both before and after rates.
  - List it in `## Closure Re-checks` with before/after rates, sample window, and at least one post-ship hit showing the uncovered path.
  - File or reopen a tracking entry in Step 4 for the remaining path (never leave a `partial` row un-tracked).
  - When the follow-up fix lands, it opens a fresh `shipped (pending re-check)` cycle.
- **Passed or closed:** Update a passing row's README disposition to `shipped (verified <YYYY-MM-DD>)`. `shipped (verified ...)`, `shipped (unverifiable ...)`, and `shipped (legacy, no signal)` stay closed and need no further automatic re-checks unless reopened by the owner.

## Material-drop threshold

- **Threshold:** The normalized post-ship rate must drop by **at least 75% relative to baseline** (`rate_after <= 0.25 * rate_before`, i.e., `>= 4x` reduction) over a sufficient post-ship sample (`>= 3` active sessions or `>= 50` user turns since `shipped_at`). For low-count baselines (`< 4` hits), require **`0` post-ship hits** over a post-ship window at least as long as `baseline_window` (1 remaining hit out of 2 is a 50% drop indistinguishable from an uncovered path or noise).
- **Reasoning:**
  1. Mining dispositions are structural fixes (hooks, guards, scripts), not soft reminders: a partial fix covering one of two comparable paths removes roughly half the hits, where week-to-week mix variation can push a 50% bar into a false pass. A 75% drop (`>= 4x` reduction) catches half-fixes while still tolerating occasional stragglers or coarse-grep false positives on high-volume signals.
  2. The sample floor prevents an idle week from verifying an unexercised fix.
  3. Rate normalization avoids window-length distortion between quiet and busy periods.
  4. A row may record a stricter per-row bar (for example, `0 hits` for a hard safety invariant) or a longer window at ship time, before re-check runs.
