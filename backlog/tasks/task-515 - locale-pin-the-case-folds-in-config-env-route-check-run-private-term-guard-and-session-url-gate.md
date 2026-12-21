---
id: TASK-515
title: >-
  locale-pin the case folds (the lower- and upper-casing parameter expansions)
  across plugins/seyag, as #816 did for dispatch-spec-ledger-gate
status: To Do
assignee: []
created_date: '2026-12-21T02:50:00Z'
labels:
  - hook
  - correctness
dependencies: []
priority: low
ordinal: 515000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
The PR #816 review caught a case fold that follows the caller's locale (a Turkish locale folds the capital I to a dotless i, so a lower-case match can miss). The fix there was a bracket-class regex, which needs no fold. The same expansions appear across `plugins/seyag` (counts from `git grep -n -c -e ',,}' -e '\^\^}' -- plugins/seyag` on 2026-12-20, positive-controlled on `hooks/lib/config-env.sh`): hooks `lib/config-env.sh` 2, `private-term-guard.sh` 2 (line 192 already pins `LC_ALL=C`), `route-check.sh` 1, `run.sh` 1, `session-url-gate.sh` 2 (line 170 already pinned); bin tools `claude-usage` 5, `fixup-push` 2, `scope-drift` 2, `statusline` 2; `git-hooks/pre-push` 1; and `hooks/lib/checks/session-url-gate.py` 1 (a Python file, so likely a different construct: read it). Read each site: a fold of ASCII-only text (a fixed keyword list) is sound under any locale; only a fold of caller-supplied text that is later matched against ASCII needs the pin. For each site decide pin (`LC_ALL=C` around the fold) or bracket-class regex, whichever the match needs, and add one probe row per changed site that fails with the fold left unpinned under a Turkish locale if one is installed (else pin by reading the source line).

Trigger: low priority, rides the next change that touches one of these files; promote to medium if a probe shows a real miss.
<!-- SECTION:DESCRIPTION:END -->
