---
id: TASK-585
title: One parameterized control and bidi class home for _MARKED and CONTROL_RE
status: Done
assignee: []
created_date: '2026-12-24T20:25:00Z'
labels:
  - seyag
  - review-lows
dependencies: []
priority: medium
ordinal: 585000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Finding 2 of #965 claude-review round 1 (BLOCK): the control and bidi set is two hand-written classes - _MARKED in plugins/seyag/hooks/lib/pr_claim_diff.py (display-preserving: it keeps tab and newline visible so claim text renders) and CONTROL_RE in plugins/seyag/lib/agy_discovery.py (scrub-all: it replaces every control including tab and newline with _ in untrusted titles and paths). A shared home needs a parameterized class (a scrub-all variant and a keep-tab-newline variant), so an import is not a drop-in; bin/statusline keeps a third, jq copy that cannot import (excepted in the homes row). #965 raised the homes shown-text-control-set max to 3 and wrote the reason into its decided; this card carries the dedup. Home module and import direction are open: lib/ exporting both variants with hooks/lib importing it, or a new shared module.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 One module defines the two class variants and both spellings import it
- [x] #2 The homes shown-text-control-set row returns to max 2 with its decided naming only the jq copy
- [x] #3 A probe row pins the variant difference (tab and newline marked by one, replaced by the other)
<!-- AC:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
Red-first check (before implementation): `tests/control-chars.probe.sh` failed with `ModuleNotFoundError: No module named 'control_chars'` (rc=1), and `homes-check --report` reported `shown-text-control-set` at `3 / 3`.

- Added stdlib-only `plugins/seyag/lib/control_chars.py` (no top-level side effects, `\x`/`\u` escapes only) defining `_COMMON`, `control_re(*, keep_tab_newline=False)`, `SCRUB_RE`, and `VISIBLE_RE` — following the `plugins/seyag/lib/backlog_notes.py` cross-layer precedent (`plugins/seyag/hooks/lib/` imports from `../../lib`).
- `plugins/seyag/lib/agy_discovery.py` now imports `SCRUB_RE as CONTROL_RE`; `plugins/seyag/hooks/lib/pr_claim_diff.py` now imports `VISIBLE_RE as _MARKED` via a temporary `sys.path` entry removed in `finally:` (no persistent `sys.path` leak).
- Updated `plugins/seyag/hooks/pr-merge-review-check.sh` and `plugins/seyag/bin/statusline` comments to reference `plugins/seyag/lib/control_chars.py`.
- Lowered `.github/homes.toml` `shown-text-control-set` from `max = 3` to `max = 2` with `decided` naming `lib/control_chars.py` as home and only `bin/statusline` (jq copy) as the exception.
- Updated `tests/event-bundle.probe.sh` `make_tree()` to copy `plugins/seyag/lib/*.py` into `$dest/lib/` so staged bundle trees resolve `../../lib/control_chars.py` for `pr_claim_diff.py`.
- `tests/control-chars.probe.sh` (registered in `tests/probe-durations.tsv` at `0.1`) pins factory/constant parity, exhaustive BMP code-point sets (symmetric difference `{0x09, 0x0A}`), importer identity, the variant difference (`agy_discovery._scrub` replaces `\t`/`\n` with `_`; `pr_claim_diff.visible` keeps `\t`/`\n` verbatim while marking ESC/bidi and normalizing CRLF to LF), and `sys.path` cleanliness.
<!-- SECTION:NOTES:END -->

## Final Summary

<!-- SECTION:FINAL_SUMMARY:BEGIN -->
Consolidated the control and bidi character class regex into `plugins/seyag/lib/control_chars.py` (`control_re(*, keep_tab_newline=False)`, `SCRUB_RE`, `VISIBLE_RE`), migrated both `agy_discovery.py` and `pr_claim_diff.py` to import from it, lowered `.github/homes.toml` `shown-text-control-set` back to `max = 2` (only the `bin/statusline` jq copy remains), updated `tests/event-bundle.probe.sh` `make_tree()` to stage `plugins/seyag/lib/*.py`, and added `tests/control-chars.probe.sh`.
<!-- SECTION:FINAL_SUMMARY:END -->
