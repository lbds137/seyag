---
id: TASK-537
title: >-
  session-log asks: the hook-block category matches no real hook block
status: Done
assignee: []
created_date: '2026-12-22T12:06:39Z'
updated_date: '2026-12-23T07:26:10Z'
labels:
  - bin
  - mining
dependencies: []
priority: low
type: bug
ordinal: 537000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
`session-log asks` files a `deny` row as `hook-block` when the tool result says "blocked by … hook". The harness writes hook blocks as `PreToolUse:Bash hook error: […]: …`, which that pattern never matches. Counted on one machine's top-level transcripts, 7 days to 2026-12-22: 2,723 results in the harness wording, none in the wording the pattern looks for. So the category is empty, and the session-mining skill's sentence that hook blocks form a filterable category is not true in practice.

`session-log stats` already counts these blocks per hook, and they are corrections to the agent rather than asks to the owner. Two ways out: drop the category and say in the skill and the help that hook blocks are in `stats`, or match the real wording and leave the rows out of the default output. The first is simpler and loses nothing.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 the category is removed, or a fixture in the harness's real wording lands in it
- [x] #2 the help text and the session-mining skill say where hook blocks are counted
<!-- AC:END -->

## Final Summary

<!-- SECTION:FINAL_SUMMARY:BEGIN -->
Done in #890: the category is gone, and the help and the session-mining skill say that `stats` counts local hook blocks reported as `hook error: [<hook>]:`, any other wording as `other`.

Premise corrected: over the whole local corpus the old pattern matched four errors, not none. One was a real hook block (counted by `stats`), two were tool output quoting the words, and one was a classifier denial. That denial no longer shows in `asks`; TASK-549 covers the denial wordings `asks` misses.
<!-- SECTION:FINAL_SUMMARY:END -->
