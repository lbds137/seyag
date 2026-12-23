---
id: TASK-566
title: relay-ruling cannot match an answer that joins a ticked option with typed text
status: To Do
assignee: []
created_date: '2026-12-23T17:33:42Z'
labels:
  - tooling
dependencies: []
priority: low
type: bug
ordinal: 566000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
When the owner ticks an option in a structured question and also types text, the log stores both in one answer string. `plugins/seyag/bin/relay-ruling` then exits 3 for a quote of the typed part, as if the owner never said it. Reported by a peer session on 2026-12-23; the exact joined string has not been looked at here.

By code reading: `answers()` keeps a string answer as one label, and a pick matches only when the quote equals a whole label. That is on purpose: "allow" must not match "Don't allow". So a plain excerpt match on picks is not the fix. The log entry also holds `questions` with the option labels, so the typed part can be told apart from the ticked ones.

Until then: paraphrase, and say that it is a paraphrase.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 A fixture copies the shape of a real logged answer (option plus typed text), with invented wording
- [ ] #2 A quote of the whole typed part is found, and the relay also shows the ticked option
- [ ] #3 A fragment of an option label still exits 3, alone and in a joined answer
<!-- AC:END -->
