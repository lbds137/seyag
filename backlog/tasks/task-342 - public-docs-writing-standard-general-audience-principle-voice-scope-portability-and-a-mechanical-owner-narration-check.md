---
id: TASK-342
title: >-
  Public-docs writing standard: general-audience principle, voice, scope,
  portability, and a mechanical owner-narration check
status: Done
assignee:
  - seyag
created_date: '2026-12-03T17:45:00Z'
updated_date: '2026-12-04T00:02:00Z'
labels:
  - skills
  - probes
  - owner-decision
dependencies: []
priority: high
ordinal: 341000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Owner ruling via the coordinator (12-03): public repos need a standing standard for README and
docs writing. Existing publication checks cover secrets, personal data and naming —
not voice or scope — so docs drift back toward maintainer narration.

Headline principle (owner addendum to the same ruling): public docs are written for
a general audience — a stranger who finds the repo. Every other rule follows from
it: nothing in the docs assumes the reader knows the maintainer, the machine, or
the private workflow.

The standard's home (decided at filing): a section in the going-public skill, plus
the mechanical check below; split into its own skill only if the check grows its
own release cadence (plugin boundary rule).

- Voice: docs address the reader and describe the project; the maintainer is never
  narrated in third person.
- Scope: what the tool does and how to install, configure and use it. The
  maintainer's personal workflow, rulings, machines, model lanes and fleet details
  stay out of public docs or move to private notes.
- Portability: hardware- and vendor-agnostic wording wherever the tool itself is
  portable.
- Redirect: where stripped detail goes instead, and how the public doc points
  there without leaking.
- Check: a cheap mechanical pass flagging owner-narration patterns in tracked docs
  of public repos — in order of preference: extend the private-term guard family
  with a docs mode; a doc-lint probe over tracked *.md; a hook on doc edits.
  Whatever ships pins its rows in a probe and carries its own toggle (component
  rule).

Repos adopting the standard re-check their docs on their periodic hygiene pass.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 The standard ships as a going-public section (or sibling skill) with the general-audience principle as its headline, covering voice, scope, portability and redirect
- [x] #2 The mechanical check runs green on this repo's tracked docs and fails red-first on a fixture carrying third-person maintainer narration
- [x] #3 The check carries its own toggle and probe rows per the component rule
<!-- AC:END -->

## Final Summary

<!-- SECTION:FINAL_SUMMARY:BEGIN -->
Shipped in three PRs: Part A #573 (merged fa645b19; one claude-review round - 5 findings fixed, the 6th resolved by Part B), Part B doc-lint #574 (merged a3f7796), release 0.3.268 #575 (merged 41eaf3e1).
<!-- SECTION:FINAL_SUMMARY:END -->

## Split handoff (2026-12-03, Seyag lane)

Two-part split, disjoint files, separate PRs. Spec: `.claude/dispatch/t342-spec.md` (gitignored — read by absolute path). Part A (Seyag, claim holder): README lines 5/14, rules/core.md pronoun sweep (byte-neutral), rewords in six skills, going-public "The writing standard" section. Part B (Seyag B): `bin/doc-lint` + `tests/doc-lint.probe.sh` + knobs.tsv rows + docs/config.md regen — spec § Task Part B. Ordering: Part A PR lands first; Part B repo-green probe row (R6) goes green on rebase. Done flips only after BOTH parts merge (Seyag flips at the release sweep).
