---
id: TASK-63
title: 'ask-command-echo-check: #365 PASS-round lows'
status: Done
assignee: []
created_date: '2026-11-21T13:00:00Z'
updated_date: '2026-12-23T03:58:49Z'
labels:
  - ask-command-echo
  - review-lows
dependencies: []
priority: medium
ordinal: 63000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Six lows from the #365 PASS review (claude-review on ecddab1): (1) url_re keeps a trailing `**`/`__`: add `*_` to the rstrip set, and let bare_url_line accept leading `<` and `*`; (2) a bang followed by a backtick (`` ! `cmd` ``) is undetected: pin it as fire or silent; (3) last_assistant_message may carry PRE-ask text when no text follows the last ask: use it only when the transcript has no text after the last ask yet, plus a probe case; (4) URL substring containment is undocumented in the hook header; (5) the closing message is the last text block only: document it; (6) add the probe to tests/probe-durations.tsv.

Note (12-09, per the owner): the GPU attempt qf-sy-63-bold-url (and -r2) stalled twice on an unchanged brief and is abandoned. Before the next GPU attempt (z.ai or later), re-ground the brief or split it smaller. Do not requeue the same brief.
<!-- SECTION:DESCRIPTION:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
2026-12-22, closed with #879 (c1ec8c74, ee5bd2f2). (1), (2), (4) and (5) shipped: emphasis marks are stripped from a link and allowed around a repeat, and the header states the limits. (6) was already done. (3) is ruled out: ignoring a closing equal to the pre-ask text also discards a real repeat when the transcript lags, and the hook cannot tell the two apart; a probe row pins that such a closing passes. The three lows from the last review are carried.
<!-- SECTION:NOTES:END -->
