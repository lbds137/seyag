---
id: TASK-95
title: 'claude-role --set --handoff: accept a file without the heading or given positionally, or print the one-line fix'
status: Done
assignee: []
created_date: '2026-11-22T17:10:00Z'
labels:
  - session
dependencies: []
priority: low
ordinal: 95000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Mining row w1122-27 (3/3, 3/3, 4/3 items/sessions across three shapes). `claude-role --set … --handoff FILE` fails in two cases:
- the file lacks the leading `## Handoff` heading;
- the file is given positionally.

A third shape is a nonexistent `--file` flag.

Fix:
- Accept a handoff file without the heading, and add the heading itself.
- For a positional or unknown argument, print the exact corrected command in the error.

Probes: one for each of the three shapes.
<!-- SECTION:DESCRIPTION:END -->

## Final Summary

<!-- SECTION:FINAL_SUMMARY:BEGIN -->
Shipped in 0.3.284. Headingless handoff file: `claude-role --set --handoff FILE` now prepends `## Handoff` instead of exiting; the second-section and unclosed-fence checks still run after it. Positional file: `--set FILE` exits 2 with "'FILE' is a file; a handoff file goes after --handoff: claude-role --set --handoff 'FILE'" and no usage dump; any other unknown argument keeps its message and usage. Third shape ("nonexistent --file flag"): obsolete against the code, because `--set` accepts `--file` today (the `--file)` arm of the --set argument loop); its probe slot pins instead that an unknown argument such as `--bogus` keeps its message. Probe: the needs-heading row is replaced by "adds a missing heading", plus "--set FILE prints the --handoff fix" and "unknown --set argument keeps its message". On the unfixed code exactly the heading and positional rows FAIL; on the fix 302 PASS, 0 FAIL; the #631 review fold (leading blank lines dropped, the fix line names `--stamp`) took it to 304. 0.3.285 restores the old "must start with a `## Handoff` heading" error for a first line that is another `## ` heading, and a second file after `--handoff` gets the unknown-argument message. Gemma worker lane: FAIL, stalled. It made the four claude-role edits correctly, then never opened the probe file and spent about 30 min re-reading claude-role at shifting offsets (64 min, 81 tool calls, peak context 32.3k); the driver stopped it and wrote the probe rows.
<!-- SECTION:FINAL_SUMMARY:END -->
