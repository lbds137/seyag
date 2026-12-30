---
id: TASK-461
title: >-
  eval skill: sampling and decision rules, so a small comparison can't be
  settled by luck
status: Done
assignee:
  - seyag
created_date: '2026-12-17T20:24:00Z'
updated_date: '2026-12-17T21:21:00Z'
labels:
  - seyag
  - skills
dependencies: []
priority: high
ordinal: 461000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
The eval skill fixes blinding, pre-registration and gate proof, but says almost nothing about choosing the sample. A real comparison showed the gap: two models replayed five recorded turns, one seed each. The turns had been picked for an earlier question (long thinking), so they barely exercised the work being decided on (edits). The rule rejected the candidate on any single wrong action, had no 'cannot decide' outcome, and was written after the runs, before grading. One bad draw decided it, and the baseline's own error rate was unknown.

Add a short Sample section and tighten the decision rule. Proposed content:
1. Sample for this decision. Name the work the decision covers and show the sample contains it. A sample reused from another eval is re-justified or replaced.
2. Distinct items before repeats. Repeats of one item measure luck on that item; only different items say anything about the work in general. Count results by item as well as by run.
3. Same number of tries for every arm, the baseline included. An error rate is only read against the baseline's own.
4. No one-strike rule on a sampled model, unless a single failure truly disqualifies any arm, the baseline included. Otherwise compare rates.
5. State before running what gap would count as clear and what is too close, and what the sample cannot detect (zero failures in n independent tries still allows a true rate of roughly 3/n).
6. The frozen design is written before the first run, not before the first grade.
7. Machine checks before judges wherever the output can be checked.
8. Single-step replay makes a candidate only; adopting needs whole-task runs.
9. One fresh-context review of the design before the freeze.
10. Every outcome of the decision rule is reachable. Before the freeze, run the rule on a few plausible truths (arms equal, candidate better, candidate worse) and check it can return each outcome. A design whose pass needs the baseline to fail often can never pass against a good baseline. (the coordinator, 12-17)
11. Match the rule's strictness to the next step. If the next step is a cheap, reversible trial, the eval is a screen: stop a candidate that is clearly worse, let the rest through. Save the strict bar for the step that adopts. (the coordinator, 12-17)
12. The design template gains its own fields for "what the sample cannot detect" and the rules for voiding a run, following the structure of a prereg doc in a sibling private repo (structure only, no details carried). (the coordinator, 12-17)
Keep the skill near its present length: cut what these replace. The wording stays generic.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 The skill has a Sample section covering items 1-3 and 5, and the decision-rule item covers 4 and 'cannot decide' as a required outcome
- [x] #2 Pre-registration names the moment: committed before the first run of any scored arm
- [x] #3 Replay-only evidence is limited to 'candidate', with whole-task runs needed to adopt
- [x] #4 A design review before the freeze is a listed step
- [x] #5 A copyable design template with one line per required field ships with the skill, so a tool can check a design against it
<!-- AC:END -->
