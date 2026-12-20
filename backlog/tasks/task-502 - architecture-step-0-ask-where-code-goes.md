---
id: TASK-502
title: 'architecture practice step 0: ask where new code goes, in review and in the spec'
status: Done
assignee: []
created_date: '2026-12-20T16:45:00Z'
updated_date: '2026-12-20T22:22:00Z'
labels:
  - architecture
  - skills
dependencies:
  - TASK-501
priority: high
ordinal: 502000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
First step of the approved design for TASK-77. Text only, nothing to run; useful even if no later step happens. Small PR, with an Opus review.

1. This repo's review workflow prompt gets two bullets:
   - **Placement and reuse:** for each new function, module, table, queue, timer or setting, say where it was put and why, and name the existing helper that does the same or a nearby job, or say what was searched. If `.github/homes.toml` exists, read it; a new copy of a listed job is at least a medium finding.
   - **Loosened limits:** a raised `max` or size ceiling, a new `allowed` entry or a twin marked unpinned is quoted and judged; a twin notice is answered.
2. The delegation spec template gets two Premise-ledger rows after `Already built?`: `Existing home?` (search by what the code does, in three wordings, and read the homes file) and `Open tasks on these files?`.

Other repos' review templates belong to their own sessions.

A PR that changes the review workflow merges by hand. The spec-gate change that requires the `Existing home?` row is in TASK-504.
<!-- SECTION:DESCRIPTION:END -->

## Implementation Notes

Shipped: #811 (0.3.352). Four review lows carried for TASK-504 and TASK-77 step 3 (homes file read from the merge-ref; twin-notice wording; one probe comment; padding wording).
