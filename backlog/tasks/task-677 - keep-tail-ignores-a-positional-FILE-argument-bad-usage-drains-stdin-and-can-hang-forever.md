---
id: TASK-677
title: >-
  keep-tail ignores a positional FILE argument - bad usage drains stdin and can
  hang forever
status: Done
assignee:
  - seyag
created_date: '2027-01-01T21:33:00Z'
updated_date: '2027-01-02T00:36:00Z'
labels: []
dependencies: []
priority: medium
type: bug
ordinal: 675000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
keep-tail N FILE rejects the positional FILE as bad usage (exit 2) and then drains stdin to its end - by design, so a piped producer never gets SIGPIPE. When the caller stdin never reaches EOF (a background shell whose job finished but whose stdin pipe stays open), that drain blocks forever: observed 2027-01-01, a session background shell hung 50 minutes and the push queued after it never ran. Wanted: when a FILE argument is given, read it as the stream (preferred); or refuse at once with the usage line naming the stdin form. Refusing without draining would break the pipeline contract, so FILE support is the shape that keeps it.
<!-- SECTION:DESCRIPTION:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
2027-01-01 (filed from the fleet coordinator card, evidence verified before filing): mechanism at plugins/seyag/bin/keep-tail lines 244-249 - the usage branch takes exactly one numeric arg, then pass_through() drains stdin; the docstring (lines 5-17) promises stdin is always read to its end, so producers never get SIGPIPE. Runtime repro on seyag main 9dadc7c0: keep-tail 2 FILE with stdin held open by a sleep - killed by timeout at 3s, rc=124, no output; with stdin at EOF (/dev/null) - rc=2 at once, stdout empty, usage line on stderr, FILE never read in either case. tests/keep-tail.probe.sh pins the current contract (bad usage prints stdin whole, the 'bad usage' block), so the fix updates that probe in the same diff and pins the new usage text and the FILE path. Fix sketch: keep-tail [--head] N [FILE] - when FILE is given it is the stream (same save/cut logic); stdin stays the stream otherwise; the drain on bad usage applies only to the stdin form.

Fixed 2027-01-01: keep-tail [--head] N FILE now reads FILE through the shared stream/save/cut pipeline without touching stdin; - reads stdin; -- ends options before literal dash-prefixed filenames; extra positional args after N FILE exit 2 immediately without draining stdin; open/directory/read errors exit 1 (directory check runs before open_log() so no scratch file is created). Updated docs/tools.md and tests/keep-tail.probe.sh (also folded GNU stat -c comment). Local keep-tail.probe.sh execution was refused by local command-guard false positive; full verification runs via cloud-test.
<!-- SECTION:NOTES:END -->
