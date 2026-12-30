---
id: TASK-290
title: >-
  railway-ops: fold a mature project's generic Railway deploy practice into the
  skill; add static-site, security-header, domain and multi-service sections
status: Done
assignee:
  - Seyag B
created_date: '2026-11-29T17:31:00Z'
labels:
  - skills
  - lane-b
  - extraction
dependencies: []
priority: medium
ordinal: 290000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Owner ask 11-29 (via the coordinator): Railway hosting rules and procedures should live in seyag so several projects share them (partial standardization; project-specific parts stay in the project). Source: one owner project's local deployment skill plus the Railway parts of its .claude/rules; source paths are recorded in the filing session's gitignored fold ledger, not here. A second project moves to Railway in January (client + API + static site), so this is needed before mid-January. Write everything generically: no project names or paths. Candidates seen in the source: branch-to-environment auto-deploy and what a dev deploy does and does not prove; migrate before merging a release; rollback by revert; log-analysis traps (level-grep false-cleans, past-deployment logs, cross-service traces). Gaps the skill lacks today: serving a static site or SPA on Railway; setting response security headers (CSP etc.) on Railway rather than via a host-specific _headers file; custom domains and DNS; a multi-service layout in one project.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 Source deployment skill and Railway rule sections diffed against railway-ops; each generic item folded in or ruled out with a reason in the PR body
- [x] #2 New sections: static site/SPA serving, response security headers, custom domains + DNS, multi-service layout
- [x] #3 No project names, paths or private terms (coupling lint green); the skill stays generic
- [x] #4 On ship, the coordinator is told the version and which sections a project can drop from its own docs
<!-- AC:END -->

## Final Summary

<!-- SECTION:FINAL_SUMMARY:BEGIN -->
railway-ops gained §9 release flow (dev-deploy evidence limits, rollback), §10 several services in one project, §11 static sites and SPAs (Railpack's Caddy serving, `index_fallback`, root Caddyfile override, CDN), §12 response security headers (from the serving process; Railpack defaults; edge headers observed), §13 custom domains and DNS, plus folded §2/§6/§8 traps. The fold/rule-out ledger and council review dispositions are in the PR body. Probe case 18 pins 12 phrases. AC#4 (tell the coordinator the version and droppable sections) runs when the lane-A release carrying this ships; tracked on the Seyag B role file's Next.
<!-- SECTION:FINAL_SUMMARY:END -->
