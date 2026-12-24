---
id: TASK-573
title: One transcript line nested too deep switches Stop hooks off
status: Done
assignee: []
created_date: '2026-12-24T00:56:00Z'
updated_date: '2026-12-24T02:23:00Z'
labels:
  - hooks
dependencies: []
priority: medium
ordinal: 573000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
`json.loads` raises `RecursionError` on text nested too deep, and the hooks that read the transcript catch only `ValueError` or `JSONDecodeError`. The hook then ends with a traceback and exit 0, so its check does not run while that line is in the part it reads.

Shown by a run: a transcript whose last message claims a lesson makes `lesson-claim-check.sh` block (exit 2). The same transcript with one line of 100,000 nested brackets before that message: traceback from `turn_scan.load_records`, exit 0. `blocking-question-channel-check.sh` ends in the same traceback at its own `json.loads` (line 40 of its inline Python). Both ran with `ulimit -Ss 8192`; with a 16 MB stack the text parses.

Sites (the first two shown, the rest read in the code):

- `hooks/lib/turn_scan.py` `load_records` (used by lesson-claim-check, promise-ledger-check, handoff-pick-check and others)
- `hooks/blocking-question-channel-check.sh` line 121
- `hooks/handoff-pick-check.sh` line 369
- `hooks/ask-command-echo-check.sh` line 159
- `hooks/lib/checks/ask-pretext-guard.py` line 105, `hooks/lib/checks/ask-pretext-reminder.py` line 66
- `hooks/lib/compaction_streak.py` line 60, `hooks/lib/handback_tasks.py` line 174, `hooks/lib/agy_transcript.py` `_parse`
- `bin/price-table` `confirmed_line` (line 510): a report tool, same fix

Check which of these read the transcript and which read the hook's own input (`hooks/lib/agy_adapter.py` line 363 and maybe some above): the input is a separate question, since a hook that cannot read its input has nothing to judge.

Fix shape: `except (ValueError, RecursionError)` at each site, as #927 and #930 did for the tools. The pattern is now written in many places, so a `homes.toml` count row or one shared loader would keep new readers from missing it.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 Each hook above gives the same answer with and without a deep line in the transcript, with a row that was red first and pins the stack at 8 MB
- [x] #2 `price-table` skips the line and still counts the good ones around it
- [x] #3 A new transcript reader that catches only `ValueError` is caught by a check, or the reason for not adding one is recorded here
<!-- AC:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
Done in #932 (3cd07d0b). Every listed site gave a different answer with a deep line before the fix and the same one after. tests/json-line-readers.probe.sh is the check for new readers; its header lists what it cannot see. Parses of a hook's own input are a separate task.
<!-- SECTION:NOTES:END -->
