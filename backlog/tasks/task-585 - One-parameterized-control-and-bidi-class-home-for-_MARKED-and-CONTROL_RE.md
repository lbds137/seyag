---
id: TASK-585
title: One parameterized control and bidi class home for _MARKED and CONTROL_RE
status: To Do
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
- [ ] #1 One module defines the two class variants and both spellings import it
- [ ] #2 The homes shown-text-control-set row returns to max 2 with its decided naming only the jq copy
- [ ] #3 A probe row pins the variant difference (tab and newline marked by one, replaced by the other)
<!-- AC:END -->
