---
id: TASK-281
title: 'testing-discipline: test-tier taxonomy and pyramid mechanisms'
status: Done
assignee: []
created_date: '2026-11-28T23:43:31Z'
updated_date: '2026-11-29T09:20:00Z'
labels:
  - skills
dependencies: []
priority: medium
ordinal: 281000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Requested by a peer session on 2026-11-28, relaying an owner ruling: the testing-pyramid discipline one project built should move into seyag wholesale, as generic mechanisms. The project keeps its wiring (suffix map, datastore choice, runner commands, e2e harness). Sibling of TASK-280. It goes into plugins/seyag/skills/testing-discipline/ (a references/ file, or a sibling skill if it outgrows one).

What to lift:
1. **Tier taxonomy** (Toby Clemson, martinfowler.com/articles/microservice-testing), five tiers, most isolated first:
   - Unit: solitary or sociable.
   - Component: one service, its datastore inside the unit (an in-process DB), externals stubbed.
   - Integration: one module against ONE real external dependency (protocol, serialization, errors).
   - Contract: consumer-driven agreement on one interface, neither service booted.
   - E2E: the deployed system run as user journeys.
2. **Which tier for which logic:** business logic goes to unit; cross-boundary and application logic go to contract and component, plus integration against live dependencies. Don't over-mock cross-boundary logic.
3. **"Contract" disambiguated:** a schema accept/reject test is unit-tier. "Contract test" means two parties agreeing.
4. **Golden-fixture contract pattern** for parties that can't import each other: the producer half snapshots a committed JSON fixture from the real producer (unit-tier); the consumer half validates the same fixture against the consumer's real schemas and code (contract-tier). A legitimate change regenerates the fixture deliberately and commits the diff.
5. **Decision flowchart:**
   - No real infrastructure needed: unit.
   - An interface agreement: contract.
   - One service over an in-process DB: component.
   - Real external dependencies: integration.
6. **Mechanism:** a pure suffix check maps each file to its tier, with a configurable map (one suffix per tier). A guard keeps the doc's tier table and the classifier's list in sync, and a command prints the per-package tier distribution (the pyramid's shape). This is a seyag component, so it ships with its toggle (opt-in) and invented fixture names.
7. **Orthogonal kinds, same chapter:**
   - Property-based tests (arbitraries over wire shapes).
   - Mutation testing as a ratchet (already named in the skill; cross-reference it, don't duplicate).
   - Snapshot tests, and when they mislead.
   - Smoke tests and manual human verification as a last resort, with a rule for what may reach a human.
   - Per-tier triggers ("run tier X after a change of kind Y", for tiers outside the default run).
   - A definition-of-done checklist per new file kind.

Constraints:
- No project names or paths in tracked text (coupling lint).
- Check what tests/*.probe.sh pin in the skill before editing.
- SKILL.md stays lean: the taxonomy goes in a reference file the skill points to.
- Run the plugin-boundary check before adding item 6's guard and command.

Promote when: with or right after TASK-280, in the first A-lane batch after the 2026-11-29 01:00 reset that follows TASK-277.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 taxonomy, tier-for-logic guidance, contract disambiguation, golden-fixture pattern and flowchart are in the skill (or its reference file)
- [x] #2 the orthogonal kinds and per-tier triggers are covered, the mutation section cross-referenced, not duplicated
- [ ] #3 the suffix classifier, the doc/classifier sync guard and the distribution command ship generic, configurable and toggled, with probes
- [x] #4 probes green; coupling lint clean
- [x] #5 the requesting session is told the version it shipped in
<!-- AC:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
2026-11-29: item 6 (classifier, sync guard, distribution command) split to TASK-283 (bin/**, lane B); AC #3 tracks there. Items 1-5 and 7 ship in the TASK-280 batch.

Shipped 0.3.248 (#481); the source project told. AC #3 is carried by TASK-283.
<!-- SECTION:NOTES:END -->
