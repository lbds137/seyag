# Session-mining reference: closure re-check

A `shipped` disposition is provisional until post-ship transcripts show the underlying signal actually dropped. This keeps partial fixes (covering one path while leaving another open) from staying silently closed across runs.

## Closure-row format

Write every newly shipped disposition in the slug's `reports/README.md` as pending:

```
shipped (pending re-check) <commit/PR> · shipped_at <YYYY-MM-DD> · recheck_after <YYYY-MM-DD> · baseline <hits>/<denominator> (<rate>) · signal <exact reproducible query/count recipe>
```

- **Default window:** `recheck_after` = `shipped_at + 7 days`. A low-frequency workflow may record a longer window with an explicit reason at ship time.
- **`signal`:** An exact, reproducible command or count recipe (for example, `session-log grep --since <T> <PATTERN>`, a `session-log stats --since <T>` hook/class row, or a `session-log asks --since <T>` category row) plus the denominator unit (active sessions, active days, or per 100 user turns) — never prose.
- **Verified state (passed re-check):**
  ```
  shipped (verified <YYYY-MM-DD>) <commit/PR> · before <rate> · after <rate> (<hits>/<denominator>) · signal <...>
  ```
- **Reopened state (failed re-check):**
  ```
  partial (reopened <YYYY-MM-DD>) <commit/PR> · before <rate> · after <rate> (<hits>/<denominator>) · signal <...>
  ```
- **Legacy rows** predating this format: backfill from `SYNTHESIS-*.md` when a reproducible signal exists; otherwise mark `shipped (legacy, no signal)` once rather than fabricating a signal.

## Re-check procedure

Run in **Step 0** before launching miners or reporting new findings. For every `shipped (pending re-check)` row with `recheck_after <= today` (local `date`):

1. Confirm the commit/PR landed.
2. Re-run `signal` strictly on transcripts newer than `shipped_at` (`--since <shipped_at>`, excluding sessions that ended before the fix landed so pre-fix hits cannot contaminate the post-ship count).
3. Check post-ship sample sufficiency before judging: if the post-ship window has `< 3` active sessions and `< 50` user turns on the slug — or, for rare signals with `< 4` baseline hits, a post-ship window shorter than the baseline window — keep the row `shipped (pending re-check)` and note `deferred: insufficient post-ship sample` in the run report so an idle week cannot verify a broken fix.
4. Record every evaluated row in a leading `## Closure Re-checks` section of `SYNTHESIS-<date>.md` and present it to the owner **before** new findings.

## Reopening as `partial`

- **Failed re-check** (due row with sufficient sample that misses the material-drop threshold):
  - Change the README disposition to `partial (reopened <YYYY-MM-DD>)` with both before and after rates.
  - List it in `## Closure Re-checks` with before/after rates, sample window, and at least one post-ship hit showing the uncovered path.
  - File or reopen a tracking entry in Step 4 for the remaining path (never leave a `partial` row un-tracked).
  - When the follow-up fix lands, it opens a fresh `shipped (pending re-check)` cycle.
- **Passed re-check:** Update the README disposition to `shipped (verified <YYYY-MM-DD>)`; it stays closed and needs no further automatic re-checks.

## Material-drop threshold

- **Threshold:** The normalized post-ship rate must drop by **at least 75% relative to baseline** (`rate_after <= 0.25 * rate_before`, i.e., `>= 4x` reduction) over a sufficient post-ship sample (`>= 3` active sessions or `>= 50` user turns since `shipped_at`). For low-count baselines (`< 4` hits), require **`0` post-ship hits** over a post-ship window at least as large as the baseline window (1 remaining hit out of 2 is a 50% drop indistinguishable from an uncovered path or noise).
- **Reasoning:**
  1. Mining dispositions are structural fixes (hooks, guards, scripts), not soft reminders: a partial fix covering one write path while leaving the main path open commonly removes 10–40% of hits, so a 50% bar would false-pass half-fixes under normal week-to-week mix noise, while a 75% drop catches half-fixes yet tolerates occasional stragglers or coarse-grep false positives on high-volume signals.
  2. The sample floor prevents an idle week from verifying an unexercised fix.
  3. Rate normalization avoids window-length distortion between quiet and busy periods.
  4. A row may record a stricter per-row bar (for example, `0 hits` for a hard safety invariant) or a longer window at ship time, before re-check runs.
