---
id: TASK-404
title: Harvest Claude-lane best practices into seyag for the other vendor lanes
status: To Do
assignee: []
created_date: '2026-12-11T03:12:00Z'
updated_date: '2026-12-11T03:15:00Z'
due_date: '2026-12-13'
labels: []
dependencies: []
priority: medium
type: enhancement
ordinal: 404000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Owner directive (2026-12-10, relayed by the platform session; refined same evening): when the Claude lanes return (Sun 2026-12-13 01:00), harvest Claude-lane best practices into seyag so the other vendor lanes GAIN the capabilities, not lose them.

Scope sketch:
- Audit rules, skills and hooks for Claude-only assumptions: model or harness names in prose, behaviors only one harness has (extended thinking, context-compaction semantics, tool naming, hosted artifacts), lane economics keyed to one vendor's meters.
- For EVERY harvested item, exactly one of three dispositions — never a silent skip:
  (a) port the practice generically into seyag rules/skills/hooks;
  (b) build the vendor-neutral equivalent outside seyag (a self-hosted pages surface, a local tool, or another lane's native path) and wire it — the proven in-house template is claude.ai Artifacts (Anthropic-only) being replaced by self-hosted pages;
  (c) only if genuinely unbuildable, record it Ruled Out with the reason and the Anthropic-only dependency named.
- Relay/gate mechanics, review gates and the mining-to-rules pipeline are believed vendor-neutral already — verify each against the code before building on it; the real harvest is Claude-side working habits that never got genericized (review-response discipline, structural-fix and lesson-claim rules, dispatch and subagent patterns, evidence and claim-shape rules).
- Evidence base: run the session-mining skill over Claude-lane sessions for the habits worth porting; memory and intuition are not the source.
- The platform side points its own Sun-reset sessions at the same theme; keep the split clean — seyag owns the plugin surfaces (rules/skills/hooks), the platform owns lane and session tooling — so the two sides do not file duplicate rulings.

Deliverable: a mapped table, Claude capability → generic equivalent (existing pointer or a new build task), so vendor lanes gain the capability instead of losing it.

Trigger: Sun 2026-12-13 01:00 (Claude lane reset), not before; the queue ahead of it is unaffected.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 Audit lists every Claude-only assumption found in rules/skills/hooks, each with a port / build-equivalent / ruled-out disposition
- [ ] #2 Ported patterns ship as generic mechanisms (env var, config, frontmatter) per the plugin's public-repo rule
- [ ] #3 The evidence base is a named session-mining run over Claude-lane sessions, cited in the task or its PR
- [ ] #4 The deliverable table maps every Claude-only capability to a generic equivalent (existing pointer or new build task), or Ruled Out with the dependency named
<!-- AC:END -->
