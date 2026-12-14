---
id: TASK-32
title: 'asks lens follow-up batch: review-r3 lows on #348'
status: Done
assignee: []
created_date: '2026-11-19T19:33:00Z'
updated_date: '2026-12-14T05:35:15Z'
labels:
  - bin
  - mining
dependencies: []
priority: medium
ordinal: 80
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Seven PASS-review lows (claude-review, 2026-11-19, PR #348 merged 396d1fb). One follow-up PR when promoted.
1. A rejected AskUserQuestion counts twice: the rejection tool_result emits deny AND the auq stays pending until the next owner turn. Fix: skip the deny match when the result's tool_use_id is in auq_pending; add fixture.
2. Clockless archive asks (_created_at only) report wait_s=None + expired=1 and add to unanswered/expired in --summary; unknowable, not unanswered. Decide: separate state (empty expired / unmeasured count) or skill-text note.
3. Hook blocks from seyag's own guards match blocked-by-hook and inflate deny with agent-facing corrections. Decide: skill note, or own filterable category.
4. BANG matches shell negation in fenced code (re-raise of round-3 L6, declined: trades rare noise for missed handoffs). Fixture only if bang counts start driving build-the-check decisions.
5. ask_category runs on the full deny body while detection reads body[:600]; classify on body[:600] for consistency.
6. Optional perf: --app could bridge_id(path)-skip non-matching files before scanning (cmd_grep has the same shape).
7. Docs: --no-text parenthetical (it/rows disagreement, nested parens) in SKILL.md + CHANGELOG - rewrite as 'omit the text column; project name and 8-char session id remain'.
<!-- SECTION:DESCRIPTION:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
Shipped in PR #738 (`9437341c`, 2026-12-14):
- Item 1: `asks_file` tracks `auq_ids` (all emitted `AskUserQuestion` `tool_use_id`s) and passes `skip_deny_ids=auq_ids` to `detect_ask`, skipping only matching `tool_result` entries (covers bare rejection, rejection with owner text, and clockless archive rejection while preserving sibling denials).
- Item 2: clockless archive asks and clockless answers (`_created_at` without a real `timestamp`) are marked `_unmeasured` (`expired` empty in TSV / `null` in `--json`, excluded from `unanswered`/`expired`, counted in a new `unmeasured` summary column/field, and cleared from `pending` so later real-clock turns cannot mis-pair).
- Item 3: added dedicated filterable `hook-block` category (`HOOK_BLOCK_RE` on `kind == "deny"`, checked before `ASK_CATEGORIES`; accepted by `--category hook-block`; non-deny asks unaffected).
- Item 4: remains declined (trades rare noise for missed handoffs; `bang` was 11/112 asks in a 2-day local sample).
- Item 5: `deny` rows classify via `ask_category(clean(body[:600], a.raw), kind)`, matching `DENY.search(body[:600])`.
- Item 6: `cmd_asks` prefilters local transcripts with `raw_bridge_id(path)` when `--app` is set so non-matching files are not JSON-decoded.
- Item 7: added `asks:` block to `plugins/seyag/bin/session-log` `--help`; `skills/session-mining/SKILL.md` wording and CHANGELOG notes forwarded to the release lane.
- Folded PR #734 lows (1) (session-log half) and (2); 4 PR #738 review lows (2 code/doc lows + 2 release-note items) carried/forwarded.
<!-- SECTION:NOTES:END -->
