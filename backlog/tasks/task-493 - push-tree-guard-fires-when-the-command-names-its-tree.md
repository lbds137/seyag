---
id: TASK-493
title: >-
  push-tree guard fires when the command names its own tree
status: Done
assignee: []
created_date: '2026-12-20T11:46:08Z'
updated_date: '2026-12-22T07:33:00Z'
labels:
  - hooks
  - mining
dependencies: []
priority: low
ordinal: 493000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Weekly mining row w1220-18, approved by the owner on 2026-12-20 (relayed by the the coordinator session). Counts and probes are the sweep's, not re-checked here. 12 trips in 8 transcripts; the 8 labelled ones were all the right tree. Skip when the command names its tree with cd or -C. Guard logic: the strong-tier model builds it, with a probe row showing the true catch still blocks.

Reply to the coordinator with "w1220-18 SHIPPED <sha>", "RULED-OUT <reason>" or "JUDGMENT <question + recommendation>".
<!-- SECTION:DESCRIPTION:END -->

## Final Summary

<!-- SECTION:FINAL_SUMMARY:BEGIN -->
A push whose tree differs from the shell's own directory is named by the command (`cd`, `git -C`) and is skipped. A bare push from a drifted shell still blocks, and so does a command that commits in one tree and pushes another. In the local logs since 2026-11-23, 36 of 67 trips were of the skipped kind and none of them also committed; the other 31 pushed from the shell's own directory and still ask for a re-run.
<!-- SECTION:FINAL_SUMMARY:END -->
