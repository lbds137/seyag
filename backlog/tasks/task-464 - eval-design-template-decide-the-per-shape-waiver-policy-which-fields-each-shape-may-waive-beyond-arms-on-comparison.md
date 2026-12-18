---
id: TASK-464
title: >-
  Eval design template: decide the per-shape waiver policy (which fields
  each shape may waive beyond arms-on-comparison)
status: To Do
priority: low
created_date: '2026-12-18T15:05:00Z'
labels:
  - eval
---

Filed by the eval design-checking tool built in a consumer repo, whose Known limits records this as template-owner policy, declined in-round: the checker enforces exactly one per-shape waiver rule today.

The checker currently enforces exactly one per-shape waiver rule: `arms` may be waived with `n/a: <shape>` on any non-comparison shape, never on a comparison design; the six core fields (question, decision, decision-rule, sample, tries-per-arm, preregistration) are never waivable; `shape` itself must resolve to a concrete enum value (never waived). Any richer policy — e.g. whether `gate-proof` may be waived on a measurement shape, or `metric` may carry a per-arm waiver — belongs to the template, not the checking tool, and until the template encodes one the check refuses everything beyond the unconditional rule.

Decision wanted: which fields, if any, each shape may waive. If the answer is "none beyond arms", record that here and the tool's behavior stays as documented. If a table lands, encode it in the template itself (a `waivable:` block or per-field notes under `## Design template`) so the checker can parse it at runtime like the field list and shape enum — keeping check and template unable to drift, which is the tool's core invariant.
