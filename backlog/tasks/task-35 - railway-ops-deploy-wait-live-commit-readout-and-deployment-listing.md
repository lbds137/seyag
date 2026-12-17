---
id: TASK-35
title: 'railway-ops: wait for a redeploy to go healthy, and show the live commit'
status: Deferred
assignee: []
created_date: '2026-11-19T21:08:00Z'
updated_date: '2026-12-17T20:08:00Z'
labels:
  - bin
  - skills
dependencies: []
ordinal: 35000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
railway-ops fires redeploys and returns: nothing confirms the new deployment reached SUCCESS, and nothing says which commit is live. Add (1) a wait (poll serviceInstance.latestDeployment until the new id reaches SUCCESS; fail fast on FAILED/CRASHED/REMOVED/SKIPPED/NEEDS_APPROVAL; a superseding id ends the wait), usable by redeploy and rotate-secret, and (2) a live deployment id/status/commit readout per service. Deployment LISTING is NOT a gap: railway CLI 4.11.2 has deployment list --json -e/-s (probed 2026-11-19); the skill's dashboard-ids pointer is a skill-text fix. Depends on TASK-34 (which mutation the wait follows). DEFERRED, trigger: the second customer lands on Railway, or a deploy incident (same trigger as the TASK-7 report's G2 wait-verb deferral). A reference deployment has both over the public GraphQL API.
<!-- SECTION:DESCRIPTION:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
Review leftovers that belong to this task (read against the code 2026-12-17, still open then):
- L169.6 railway-ops: Fold #443's six railway-ops lows (caller-dependent rebuild hints, TOCTOU partial-failure line, hedged measurements, missing-commitHash probe, wake-first Rotate line, except-branch probe) into TASK-35. [bin/railway-ops:477-484 refusals say 'or pass --rebuild' while the rotate-secret usage line :11 has no --rebuild; partial-failure path :731-747; SKILL.md:20 still unhedged '(1-28 min per service measured)'/'14 s ...]
- L179.4 railway-ops: Fold #496's railway-ops SKILL.md lows (§9 pointer, lane naming in the summary, §10/§13 anchors, --grep service scope; item 2's missed #443 fold is covered by the L169 line) into TASK-35. [plugins/seyag/skills/railway-ops/SKILL.md: grep finds no 'but see §9' pre-deploy bullet; the 2025-10-16 IPv4/IPv6 note (:162) and domain counts carry no anchors; the logs --grep config-services note exists (:99) but ...]
<!-- SECTION:NOTES:END -->
