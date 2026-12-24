---
id: TASK-542
title: backlog-lint enforces the cap on open urgent tasks
status: Done
assignee: []
created_date: '2026-12-22T20:27:00Z'
updated_date: '2026-12-24T11:36:00Z'
labels:
  - seyag
  - backlog
dependencies: []
priority: medium
ordinal: 542000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Requested by a machine-operations session on 2026-12-22, following TASK-516 (#866). The backlog-md skill caps open urgent tasks at 5 per repo (owner ruling, TASK-509), but nothing counts them. Checked on origin/main: backlog-lint's only use of urgent is the deferred check (plugins/seyag/bin/backlog-lint:359).

Work: when backlog/config.yml lists an urgent priority (case-insensitive) and more open tasks than the cap carry it, the lint fails and lists each one's id and title, so the owner can choose which moves down. The message never picks one. A repo whose config does not list it is unaffected.

Decide in the unit:
- The cap is a knob with default 5 (for example SYG_BACKLOG_URGENT_MAX), with an off value, not a fixed number.
- 'Open' uses the lint's own existing meaning of an open task; a deferred urgent task is already its own finding and is not counted twice.
- The finding blocks every commit or push gated on the lint until one task moves down. Say so in the docs row.

Fold in from the #866 review (carried lows, same files): the hint 'high|medium|low (backlog.md's configured priorities)' in hooks/lib/checks/backlog-priority-guard.py and bin/backlog-lint is untrue where a repo configures urgent; a probe row for urgent under a custom deferred status, beside 16c.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 At the cap the lint is clean; one over it fails and names every open urgent task by id and title
- [x] #2 Done and deferred urgent tasks do not count towards the cap
- [x] #3 A store whose config does not list urgent gives the same output as before
- [x] #4 The cap is configurable and can be switched off; the skill, README and knobs table name the knob
- [x] #5 The backlog-md skill says when a found item joins an open task as a checklist line and when it is filed separately
<!-- AC:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
Added 2026-12-22, low, requested by a machine-operations session: the skill (plugins/seyag/skills/backlog-md/SKILL.md, the "Filing a found task" bullet) says to file, and the search bullet covers the same item filed before; neither covers a small, different item in an area that already has an open task. Suggested wording: "If an open task already covers the same tool or file, add a small low or medium item to it as a checklist line, with its evidence and date. File a separate task when the item is high or urgent, security-related, user-visible, asked for by the owner by name, or when no open task fits. Never create a catch-all task." Evidence, reported by that session and not re-counted here: in one downstream store, 82 of 576 tasks filed in three weeks were short low or medium ones whose title named a tool that already had an open task (count by title only). A filing-time check is being tried downstream and is not part of this task.

- Shipped in #956 (d8d33051): over `SYG_BACKLOG_URGENT_MAX` (default 5, 0 allows none, `off` disables) the lint exits 1 and lists every open urgent task by id and title. Only stores whose `priorities:` list holds urgent are counted. The two lows folded in from #866 went with it, and the lint and pre-push lows from #934 and #939.
- For #3: the one change every store sees is the reworded priority hint.
- The review lows from #956 are carried in the lows file.
<!-- SECTION:NOTES:END -->
