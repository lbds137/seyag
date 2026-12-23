---
id: TASK-566
title: relay-ruling refuses an excerpt of text typed into a structured question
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
When the owner ticks options in a multi-select question and also types text, `toolUseResult.answers[<question>]` is a list with the typed text as its own last item (seen by a peer session in one Claude Code transcript, versions 2.1.353 to 2.1.357; other versions not checked). In a single-select question the value is a plain string: the label, or the typed text alone.

`plugins/seyag/bin/relay-ruling` run on an invented transcript of that shape:

- the whole typed text: found, exit 0, but shown as something the owner "picked", under "all the options they picked"
- an excerpt of the typed text: exit 3, as if the owner never said it
- the text the asking session sees, where the items are joined with a bare comma: exit 3

`answers()` treats every item as an option label, and a label must match whole, so that "allow" cannot match "Don't allow". Typed text needs no such rule: an item that equals no `questions[].options[].label` is the owner's own words and can match like a turn. Do not split the comma-joined copy: labels and typed text can hold commas.

Until then: quote the whole typed text.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 An excerpt of the typed item in a mixed list answer is found, marked as an excerpt, and the relay shows the ticked options with it; red before the fix
- [ ] #2 The same holds for typed text that is the whole answer to a single-select question
- [ ] #3 Typed text is introduced as written by the owner, not picked
- [ ] #4 A fragment of an option label still exits 3, alone and in a mixed answer
- [ ] #5 An entry without option labels in `questions` keeps the whole-item rule
<!-- AC:END -->
