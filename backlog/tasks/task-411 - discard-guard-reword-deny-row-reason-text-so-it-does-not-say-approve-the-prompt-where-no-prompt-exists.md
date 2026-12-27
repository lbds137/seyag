---
id: TASK-411
title: >-
  discard-guard: reword deny-row reason text so it does not say 'approve the
  prompt' where no prompt exists
status: Done
assignee: []
created_date: '2026-12-12T23:14:00Z'
updated_date: '2026-12-27T22:34:00Z'
labels:
  - hooks
  - guards
dependencies: []
priority: medium
ordinal: 411000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Follow-up to PR #682 (TASK-402): plugins/seyag/hooks/lib/discard.py currently reuses the ask-row sentence 'If the owner already said yes, approve the prompt.' on deny verdicts, where no confirmation prompt exists. Reword the deny-verdict reason text in plugins/seyag/hooks/lib/discard.py so ask verdicts keep prompt wording and deny verdicts state accurate deny-path guidance (safe recovery route or off-switch), and update discard-guard.probe.sh accordingly.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 Ask verdicts keep accurate prompt-approval wording; deny verdicts no longer say 'approve the prompt'
- [x] #2 plugins/seyag/hooks/discard-guard.probe.sh pins the distinct ask vs deny reason text
<!-- AC:END -->
