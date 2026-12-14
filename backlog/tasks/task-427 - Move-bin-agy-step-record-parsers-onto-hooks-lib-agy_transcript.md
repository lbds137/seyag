---
id: TASK-427
title: Move bin/ agy step-record parsers onto hooks/lib/agy_transcript.py
status: Done
assignee:
  - Seyag B
created_date: '2026-12-13T23:59:00Z'
updated_date: '2026-12-14T03:34:38Z'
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
- [x] #1 One definition of the agy user-body and peer-mail rules, imported by hooks and bin scripts
- [x] #2 session-log, relay-ruling, session-context and session-stalled probes pass unchanged
<!-- AC:END -->

## Final Summary

<!-- SECTION:FINAL_SUMMARY:BEGIN -->
Shipped in PR #734 (`ccc01381`, cloud suite `b427-e8fa04598e-20261214T032035Z` green & recorded, `claude[bot]` PASS `e8fa0459`): exported `is_peer_mail`, `parse_ask_answers`, and `AGY_STEP_TYPES` from `plugins/seyag/hooks/lib/agy_transcript.py` (lane exception per Seyag A 12-13 21:10; exports-only + moving `:128` peer-mail check onto `is_peer_mail` with zero Stop conversion behavior change) and imported them from `plugins/seyag/bin/session-log`, `plugins/seyag/bin/relay-ruling`, and `plugins/seyag/bin/session-stalled`. Audited `plugins/seyag/bin/session-context` (already shares `lib/agy_discovery.py`; no `user_body`, peer-mail, `ask_question` answer-header, or `AGY_STEP_TYPES` duplication). Added 7 export rows (sections 16–18) to `tests/agy-transcript.probe.sh`, folded `#583` low 2 in `relay-ruling`, and verified all four bin probes plus `agy-transcript`, `agy-adapter`, and `hooks/run` probes unchanged alongside 7/7 `mutation-canary` runs.
<!-- SECTION:FINAL_SUMMARY:END -->
