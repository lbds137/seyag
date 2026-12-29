---
id: TASK-628
title: >-
  broad-walk-guard and backlog-priority-guard: match the approval word per
  command, not as a substring
status: Done
assignee: []
created_date: '2026-12-27T19:36:00Z'
updated_date: '2026-12-29T21:53:36Z'
labels: []
dependencies: []
priority: medium
ordinal: 628000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
0.12.19 scoped SYG_ALLOW_RM and SYG_ALLOW_CACHE_RM to the command they prefix (lib/approval_token.py). These two guards still accept the token anywhere in the command text, so a comment or a quoted string approves.
<!-- SECTION:DESCRIPTION:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
#987 review L2: approval_token keys an approval on the pipeline word tuple, so an approved inner pipeline also approves an identical unapproved one elsewhere (match by occurrence). L9: fold outbound._carries_bypass and the private-term, session-url and temporal approval tokens into the same helper.

Shipped per-command approval scoping for `broad-walk-guard` and `backlog-priority-guard`, occurrence-scoped pipeline marking (#987 L2), and consolidated bypass helpers (#987 L9):
- `lib/shell_quotes.py`: added `with_index` to `_wrapped_strings` and keyword-only `mark` / inherited-approval threading to `command_pipelines` and `_command_pipelines_context`.
- `lib/approval_token.py`: expanded with `own_prefix`, `prefix_approves` (last assignment wins), `carries_bypass`, `pipeline_approved`, `marked_pipelines`, and index-aware `unapproved`.
- `lib/delete_commands.py`: added `pipeline_index` to `analyze()` hit dicts for `rm` and `find`.
- `lib/outbound.py` and `lib/checks/temporal-marker-guard.py`: reused `approval_token` helpers and removed `_carries_bypass` / `ASSIGN_RE`.
- `lib/shell_state.py`: added optional `approve` / `_approved` threading to `walk()`, single-quoted wrapper-span approval tracking (`sq_spans`), guarded leftover deferral, and lazy `ctx.approved` assignment.
- `broad-walk-guard.sh` / `lib/checks/broad-walk-guard.py` and `backlog-priority-guard.sh` / `lib/checks/backlog-priority-guard.py`: removed substring bypass prefilters and switched to `marked_pipelines` / `walk(..., approve=...)`.
- `plugins/seyag/config/knobs.tsv` and regenerated `docs/config.md`: updated `SYG_ALLOW_BROAD_WALK` and `SYG_ALLOW_NO_PRIORITY` descriptions.
- Probes updated: `broad-walk-guard.probe.sh`, `backlog-priority-guard.probe.sh`, `recursive-rm-guard.probe.sh`, `cache-rm-redirect.probe.sh`, `temporal-marker-guard.probe.sh`, `private-term-guard.probe.sh`, `session-url-gate.probe.sh`, and `tests/event-bundle.probe.sh`.
<!-- SECTION:NOTES:END -->
