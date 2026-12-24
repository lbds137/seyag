---
id: TASK-576
title: >-
  Hooks that parse their own input end without a verdict when it is nested too
  deep
status: To Do
assignee: []
created_date: '2026-12-24T02:23:00Z'
labels:
  - hooks
dependencies: []
priority: low
type: bug
ordinal: 576000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Left over from TASK-573, which fixed the transcript readers. Hooks that parse their own input catch only `ValueError`, so an input nested too deep ends the hook without a verdict: `cwd-drift-guard`, `env-print-guard`, `grep-escaped-dollar-guard`, `live-checkout-guard`, `lossy-pipe-guard`, `pipe-status-guard`, `pr-body-ref-gate`, `python-heredoc-edit-guard`, `repo-declaration-guard`, `upstream-submission-guard`, and three parses in `plugins/seyag/hooks/lib/agy_adapter.py`. From reading; only the next one was run.

Measured on `pipe-status-guard`, run directly with a nested extra field in the payload: it blocks at depth 0 and 300 and passes silently at 5,000, 20,000 and 100,000. 5,000 is far below the depth where `json.loads` fails (above 50,000 with an 8 MB stack), so something else gives up first. Find that before choosing the fix.

Low: a Bash call has no nested field, so this needs a tool input that nests.

Also: `tests/json-line-readers.probe.sh` does not read code inside `python3 -c '...'`.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 The step that gives up at 5,000 levels in pipe-status-guard is named
- [ ] #2 Each listed hook gives the same verdict with and without a deep extra field, or the reason to leave it is recorded
<!-- AC:END -->
