---
id: TASK-616
title: 'public docs: a short README with install and hooks pages moved into docs/'
status: Done
assignee:
  - Seyag
created_date: '2026-12-27T15:59:00Z'
updated_date: '2026-12-27T17:54:00Z'
labels:
  - docs
dependencies: []
priority: medium
ordinal: 616000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Relayed from a read-only audit by another session, 2026-12-27; the audit claims are unchecked, verify each. Overlaps TASK-342 (done); TASK-39 goes in the same PR or right after.

- [x] README of 700 to 900 words: what it is, who it is for, install, what you get, a one-line-per-skill table, links.
- [x] docs/install.md and docs/hooks.md (one row per hook: what it blocks, why, how to bypass); move the rest out of the README.
- [x] Install steps include making the local clone; run them once on a clean home folder.
- [x] Define 'the owner' once as the person using Claude Code; fix stale links.
- [x] After merge, repo settings (owner approval was relayed, confirm before changing): description 'Claude Code plugin: guards against risky shell commands, working rules, and skills for review and testing'; topics keep claude, claude-code, developer-tools, replace plugin with claude-code-plugin, add hooks, agent-skills, code-review; add a homepage link.
<!-- SECTION:DESCRIPTION:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
README, docs/install.md, docs/hooks.md and the clean-home install run are done in the TASK-616 PR; left: the repo settings (description, topics, homepage) after merge.
Merged in #985 (dbdab275). The repository description, topics and homepage were set on 2026-12-27 after the owner approved.
<!-- SECTION:NOTES:END -->
