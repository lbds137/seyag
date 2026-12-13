---
id: TASK-427
title: Move bin/ agy step-record parsers onto hooks/lib/agy_transcript.py
status: To Do
assignee: []
created_date: '2026-12-13T23:59:00Z'
labels:
  - bin
  - agy
dependencies:
  - TASK-420
priority: low
type: chore
ordinal: 427000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
TASK-420 adds hooks/lib/agy_transcript.py with user_body() (a port of session-log's _agy_user_body) and the step-record classification the Stop converter uses. bin/session-log, bin/relay-ruling, bin/session-context and bin/session-stalled each keep their own agy parser, so the two sides can drift (peer-mail skip, USER_REQUEST unwrapping, ask_question answer headers). Move the shared pieces into the lib module and import it from the bin scripts; keep each script's output unchanged (their probes pin it).
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 One definition of the agy user-body and peer-mail rules, imported by hooks and bin scripts
- [ ] #2 session-log, relay-ruling, session-context and session-stalled probes pass unchanged
<!-- AC:END -->
