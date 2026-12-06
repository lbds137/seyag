---
id: TASK-354
title: 'doc-lint: widen scan to extensionless tracked scripts'
status: Done
assignee: []
created_date: '2026-12-06T05:28:00Z'
updated_date: '2026-12-06T10:21:09Z'
labels:
  - bin
  - tests
dependencies: []
priority: low
ordinal: 354000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
plugins/seyag/bin/doc-lint currently enumerates tracked files via git ls-files -z -- "*.md" "*.sh" (plugins/seyag/bin/doc-lint:182), which misses extensionless tracked scripts such as plugins/seyag/bin/*. During doc-lint v2 (PR #579), an owner-narration comment in plugins/seyag/bin/statusline was caught only by a manual grep over plugins/seyag/bin/ because statusline carries no .sh suffix.

Widen the doc-lint scan universe to cover extensionless tracked scripts (for example, tracked files with executable mode 100755 or a #! shebang, excluding binaries and built-in excludes) while preserving self-exclusion (self_rel), NUL-byte non-text refusal, and green repo-scan coverage in tests/doc-lint.probe.sh.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 doc-lint scans extensionless tracked scripts (e.g. executable shebang scripts under bin/) in addition to *.md and *.sh, while continuing to exclude itself and built-in excludes
- [x] #2 tests/doc-lint.probe.sh pins an extensionless script fixture (narration finding, clean pass, self-exclusion, and NUL-byte refusal) and passes against this repository
<!-- AC:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
- Widened `plugins/seyag/bin/doc-lint` to enumerate via `git ls-files -s -z`, scanning tracked `*.md`, `*.sh`, and regular extensionless (`100644`/`100755`, no `.` in basename) `#!` scripts via `is_shebang` while skipping symlinks (`120000`), gitlinks (`160000`), dotfiles, binaries, and non-shebang files.
- Folded PR #579 carried lows: single-pass `tr -dc '\0' | wc -c` NUL check (zero SIGPIPE under `pipefail`), preserved caller-supplied `--root` (`ROOT_DISPLAY`) in error output, documented grep binary fallback branches, retired the R6 hooks-state carve-out with hermetic env and `>= 140` scanned-file floor, and added `R-subdir` and `R-symlink-root` probes.
- Added extensionless probes (`R-ext1`, `R-ext2`, `R-ext-self`, `R-ext-bin`) in `tests/doc-lint.probe.sh`, updated `SYG_DOC_LINT` in `plugins/seyag/config/knobs.tsv`, regenerated `docs/config.md`, and verified with `probe-red-check --both`, `mutation-canary`, `config-reference.py --check`, `shellcheck-gate`, and `store-lint.sh`.
<!-- SECTION:NOTES:END -->
