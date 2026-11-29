---
id: TASK-289
title: >-
  coupling: scrub the private canonical-repo name from tracked text; add it to
  the coupling lint
status: To Do
assignee: []
created_date: '2026-11-29T16:32:00Z'
updated_date: '2026-11-29T16:33:00Z'
labels:
  - coupling
dependencies: []
priority: medium
ordinal: 289000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
PR #492 claude-review (medium) caught new tracked text naming the owner's private canonical cloud repo (gh repo view does not resolve publicly), against CLAUDE.md 'New tracked text never names ... private projects'. #492 fixed its own two sites. The grep token is kept off this public store: the filing session's gitignored fold ledger (.claude/dispatch/fold-ledgers.md, TASK-289 line) records it. Older sites at filing (11-29): backlog task-203, task-263 (title and filename), task-266, task-268, task-285 (title and filename); tests/cloud-gate.probe.sh comments (5 lines); tests/gate-lock.probe.sh one comment. Exempt: .claude/hooks/cloud-gate.sh and cloud-guard.sh are vendored byte-identical (sha-pinned), so their one mention each stays and needs a path allowlist entry. The coupling lint missed it because the token is not in its list.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 Every non-vendored tracked mention rewritten to 'the canonical upstream' (backlog titles/filenames renamed through the CLI)
- [ ] #2 The coupling lint flags the token in new tracked text, positive-controlled on a fixture; vendored .claude/hooks files allowlisted by path
- [ ] #3 bash tests/store-lint.sh and the coupling probe green
<!-- AC:END -->
