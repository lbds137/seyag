---
id: TASK-354
title: 'doc-lint: widen scan to extensionless tracked scripts'
status: To Do
assignee: []
created_date: '2026-12-06T05:28:00Z'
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
- [ ] #1 doc-lint scans extensionless tracked scripts (e.g. executable shebang scripts under bin/) in addition to *.md and *.sh, while continuing to exclude itself and built-in excludes
- [ ] #2 tests/doc-lint.probe.sh pins an extensionless script fixture (narration finding, clean pass, self-exclusion, and NUL-byte refusal) and passes against this repository
<!-- AC:END -->
