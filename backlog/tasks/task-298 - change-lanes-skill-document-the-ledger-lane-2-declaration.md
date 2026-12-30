---
id: TASK-298
title: >-
  change-lanes skill: document the [ledger] lane-2 declaration (TASK-295
  follow-up)
status: Done
assignee: []
created_date: '2026-11-30T01:43:33Z'
updated_date: '2026-12-30T00:30:17Z'
labels:
  - docs
  - lane-a
dependencies:
  - TASK-295
priority: medium
ordinal: 298000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
TASK-295 (PR #499) adds a top-level `[ledger]` table and a `change-class ledger` subcommand. `plugins/seyag/skills/change-lanes/SKILL.md` belongs to lane A, so lane B drafted the text below. The shape is frozen and has been sent to the consumer platform session; the wording is open. Land it with the release that carries #499, and fold in #499's release lines.

1. § "Lane 2 boundaries": replace the first and third bullets.
   - First bullet: "A repo declares lane 2 with a `[ledger]` table in its tracked policy (§3). Consumers (a claim tool, a push guard) read it at a trusted ref with `change-class ledger --policy-ref REF`. The pre-push lane guard itself is still deferred (backlog), so until it lands a repo keeps its own direct-push hook."
   - Third bullet: "`[ledger]` requires `store_lint`, so no repo opens lane 2 without one. The consumer runs that argv from the classified tree's root. A temp worktree has no installed dependencies, so the lint must be dependency-free. A pass is exit 0 with no output. `change-class` reports the argv and never runs it."
2. § 2, after the classify usage block: add `change-class ledger [--repo DIR] --base REV --head REV (--policy FILE | --policy-ref REV) [--policy-path PATH] [--json] [--timeout SECS]`.
   - Output: it prints `ledger=`, `policy=` and `reason=` lines. `--json` prints the classify object.
   - Exit codes:
     - `match` 0: every changed path is a `100644` file under a `[ledger].paths` glob, isn't hard-denied or policy-denied, is valid UTF-8 with no control characters, and isn't binary. A delete matches only with `allow_delete`.
     - `no-match` 1: the reasons are `unledgered:`, `mode:`, `denied:`, `binary:`, `path-encoding:` and `empty-diff:`.
     - usage 2: `ledger --help` also exits 2.
     - `no-table` 3.
     - `no-policy` 4: only when no policy file exists at that path or ref.
     - `error` 5: an invalid or unreadable policy, a policy ref that can't be resolved, an unknown base or head, a git error or a timeout.
   - `classify --json` also carries `ledger`, `ledger_reason`, `store_lint` and `bypass_rules`.
   - Consumer contract:
     - `match` means eligible for the store lint, not authorized to push.
     - Require exit 0 AND a `ledger=match` line.
     - Classify each pushed commit against its parent.
     - Pin base, head and the policy ref to the object ids you push.
     - Run the lint as argv, with no bypass credentials in its environment.
     - Treat every non-zero exit as no lane.
     - A push guard calls `ledger --policy-ref <trusted ref>`, never `--policy FILE`. A working-tree file is something a pushed commit can control. (This is #499 review low 3.)
     - The `store_lint[0]` checks (no leading `/`, no `..`, no leading whitespace) are not a sandbox: `["sh", "-c", "…"]` passes them, and a bare `[0]` resolves on the consumer's PATH. The real control is that the policy is read at a trusted ref under the hard-denied `.github/**`. (This is #499 review low 2.)
   - The ledger lane is independent of `verdict`: a match can come with `verdict=full`, and push CI still runs. `[limits]` doesn't apply to the ledger.
3. § 3 policy example: append a `[ledger]` block (`paths`, `store_lint`, `allow_delete`, `bypass_rules`, each with a one-line comment). Add one line under it: "`[ledger]` is a top-level table, unrelated to a class named `ledger` (`[class.ledger]`), which only feeds the exempt verdict."
4. § 4 trust rules: add an upgrade-order bullet. A `change-class` older than the table reads `[ledger]` as an unknown key, so the whole policy is `policy-invalid` and CI runs full. Update every copy that reads the policy, vendored CI copies included, before adding `[ledger]`.
5. README skill row for change-lanes: add "the `[ledger]` lane-2 declaration".
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 SKILL.md carries items 1–4 (wording may change; the exit map and consumer contract must not)
- [x] #2 The README change-lanes row names the `[ledger]` declaration
- [x] #3 Lands in or after the release that carries #499
<!-- AC:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
2026-11-30 from the downstream task-claim consumer of the ledger lane (now live). The doc must say: (1) an absent `bypass_rules` is FAIL-CLOSED: a [ledger] table without it bypasses nothing, so a claim on a protected branch exits 11. (2) The consumer's contract: the pre-write check classifies base..base and needs rc 1 with reason `empty-diff:`; the gate needs rc 0 + ledger=match, one parent equal to base, a raw delta of exactly the task file kept at 100644, a committed blob equal to the written bytes, and a clean tree; store_lint runs as argv in a scrubbed env and must exit 0 with no output; the push carries --force-with-lease=<branch>:<base>. change-class rejects a string bypass_rules as policy-invalid (rc 5). (3) Live: a seyag claim exits 11 no-policy (no repo declares [ledger] yet); the happy path has run only in fixtures.
<!-- SECTION:NOTES:END -->

## Final Summary

<!-- SECTION:FINAL_SUMMARY:BEGIN -->
Documented the `[ledger]` lane-2 declaration and `change-class ledger` subcommand in `plugins/seyag/skills/change-lanes/SKILL.md` (lane 2 boundaries, usage, stdout format, exit codes 0–5 verified against `plugins/seyag/bin/change-class`, independence from `verdict`/`[limits]`, consumer contract including fail-closed absent `bypass_rules` and single-file writer contract, `[ledger]` TOML example, and upgrade order), updated the `change-lanes` rows in `README.md` and `docs/skills.md`, and folded `TASK-131` item 1 (`change-lanes` §4 base/head pair in CI) and `#788` round-2 lows (2)+(3) (`README.md` disclosure phrasing). PR `#499` had already shipped in an earlier release (`CHANGELOG.md:1691`, follow-up at `CHANGELOG.md:924`), so no release-line fold was needed.
<!-- SECTION:FINAL_SUMMARY:END -->
