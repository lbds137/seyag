---
id: TASK-673
title: "merge _body_commands into shell_quotes._pipelines_context when the size ceiling makes room"
status: To Do
assignee: []
created_date: '2027-01-01T16:10:00Z'
updated_date: '2027-01-01T16:10:00Z'
labels:
  - hooks
  - delegation
  - walk
  - tech-debt
dependencies: []
priority: low
ordinal: 673000
---

`loop_rebinds._body_commands` deliberately re-derives child/compound context instead of reusing `shell_quotes._pipelines_context`: the inputs differ (the rebind scan consumes a body token list that retains nested-loop keywords, `_pipelines_context` consumes whole pieces), and `shell_quotes.py` sits against its 3350-line ceiling so a shared helper there was unavailable. Both facts are documented in `_body_commands`'s docstring.

The copy has already missed cases the shared walker handles twice (review rounds on TASK-662's PR: the piped/backgrounded group child-marking needed a bespoke pending-ids mechanism, and the opener table needed a local select map). When `shell_quotes.py` makes room:

- Re-derive `_body_commands`'s classification from `_pipelines_context` (or a shared core both call), keeping the retained-keyword input contract.
- Fold in `shell_quotes._pipelines_context`'s own gap while there: its opener table (`_COMPOUND_OPENERS`) lacks `select`, so a piped or backgrounded `select … done` is mis-classified there too — pre-existing, first noted in the same review.
- Delete the local `_OPENERS` map in loop_rebinds.py when the shared table covers select.

Origin: the TASK-662 PR review (round 4, findings 4 and 5). Trigger: any edit that moves `shell_quotes.py` meaningfully below its ceiling, or the next defect in this copy.
