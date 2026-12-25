---
id: TASK-591
title: >-
  guard walkers: ctx.judged dedup keys on argv alone - a cap-depth span's gh is
  skipped when an identical argv was judged earlier
status: To Do
assignee: []
created_date: '2026-12-25T05:21:00Z'
labels:
  - hooks
dependencies: []
priority: high
ordinal: 591000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
From GitHub issue #69 (outside reporter, 7c step-2 review of PR #68; the issue closes with a pointer here once this card exists). Both submission guards dedupe judgments with the same argv-only key, so a leftover-replayed occurrence of an identical gh argv is skipped as already judged even though it runs in a different directory: upstream-submission-guard in plugins/seyag/hooks/lib/checks/upstream-submission-guard.py:472-478, publish-gate inline in plugins/seyag/hooks/publish-gate.sh:861-866 (its python lives in the hook heredoc; no lib/checks module - checked 2026-12-25). The dedup fires before judge(), so the replay judges against every visited state but never sees the skipped occurrence.

Runtime-confirmed shape from the issue: gh pr create --fill; then a triple-nested bash -c containing the same gh pr create --fill after cd ../other-repo - the nested occurrence is not judged. Code reading confirms the same suppression can hit below-cap leftover spans (inner-quote shapes); runtime-confirmed only for the at-cap shape.

Fix shape (from the issue, for the unit that takes this): key the dedup on (argv, directory) instead of argv alone, or judge leftover-replayed occurrences unconditionally (the replay exists because the position is uncertain). Either changes guard behavior: probe-pinned unit, old-red cases first at BOTH sites, dual replay against session logs after. Fail-open direction: a skipped judgment is an ungated gh command, which for publish-gate means an ungated publish.

Acceptance sketch:

- [ ] #1 Red-first rows at both sites: the issue's runtime shape (identical gh argv judged at a real position, then a cap-depth leftover span repeating it after a cd) fails before the fix and fires/passes correctly after, pinned in both probes
- [ ] #2 The chosen dedup key change is pinned by probe rows for the same-argv-same-directory case (dedup still applies) and the same-argv-different-directory case (judged again)
- [ ] #3 Dual replay against session logs shows no new firings on ordinary traffic (the number goes in the PR body)
<!-- SECTION:DESCRIPTION:END -->
