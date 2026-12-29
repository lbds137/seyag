---
id: TASK-634
title: >-
  backlog-lint: fail when a changed card loses notes-section lines compared with
  HEAD
status: Done
assignee: []
created_date: '2026-12-28T03:33:00Z'
updated_date: '2026-12-29T06:37:46Z'
labels:
  - tests
dependencies: []
priority: medium
ordinal: 634000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
backlog-lint should fail when a changed card loses lines from its notes section compared with HEAD: a plain notes edit replaces the whole section, and earlier notes vanish unnoticed. The message names the card and the number of lost lines and points to --append-notes. A deliberate rewrite needs a documented way through. Tests: lines lost, lines only added, the documented way through, a new card. Requested by a peer session.
<!-- SECTION:DESCRIPTION:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
Extracted shared notes-section extraction and multiset line-loss counting into plugins/seyag/lib/backlog_notes.py and reused it in both plugins/seyag/hooks/lib/prepush_backlog.py and plugins/seyag/bin/backlog-lint. Added SYG_BACKLOG_NOTES_CHECK (default 1; 0 disables for a deliberate rewrite) to knobs.tsv and docs/config.md. backlog-lint now diffs backlog/tasks/ against HEAD (renames and unstaged retitles with matching id: included), ignores non-git stores/unborn HEAD/new cards, and reports lost non-blank notes-section lines naming the card, count, --append-notes, and SYG_BACKLOG_NOTES_CHECK=0. Added section 20 (20a-20i) to tests/backlog-lint.probe.sh and updated tests/store-lint.probe.sh, docs/tools.md, and plugins/seyag/skills/backlog-md/SKILL.md.
Round 2: ran git diff/show/cat-file from git_top with --no-relative (fixing subdir stores and diff.relative=true), added stderr warning on git diff failure, kept hooks/lib ahead of lib on sys.path (insert(1)), documented uncommitted-only scope and backlog_notes dependency, and added probes 20j-20l. Round 3: stripped GIT_DIR/GIT_WORK_TREE/GIT_INDEX_FILE/GIT_COMMON_DIR/GIT_PREFIX in _git_stdout, set SYG_BACKLOG_NOTES_CHECK=0 in prepush_backlog.lint_commits, and added probe 20m plus git-hooks probe B17.
<!-- SECTION:NOTES:END -->
