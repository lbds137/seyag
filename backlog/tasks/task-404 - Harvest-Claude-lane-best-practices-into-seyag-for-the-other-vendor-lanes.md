---
id: TASK-404
title: Harvest Claude-lane best practices into seyag for the other vendor lanes
status: To Do
assignee: []
created_date: '2026-12-11T03:12:00Z'
updated_date: '2026-12-14T22:58:00Z'
due_date: '2026-12-13'
labels: []
dependencies: []
priority: medium
type: enhancement
ordinal: 404000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Owner directive (2026-12-10, relayed by the platform session; refined same evening): when the Claude lanes return (Sun 2026-12-13 01:00), harvest Claude-lane best practices into seyag so the other vendor lanes GAIN the capabilities, not lose them.

Scope sketch:
- Audit rules, skills and hooks for Claude-only assumptions: model or harness names in prose, behaviors only one harness has (extended thinking, context-compaction semantics, tool naming, hosted artifacts), lane economics keyed to one vendor's meters.
- For EVERY harvested item, exactly one of three dispositions — never a silent skip:
  (a) port the practice generically into seyag rules/skills/hooks;
  (b) build the vendor-neutral equivalent outside seyag (a self-hosted pages surface, a local tool, or another lane's native path) and wire it — the proven in-house template is claude.ai Artifacts (Anthropic-only) being replaced by self-hosted pages;
  (c) only if genuinely unbuildable, record it Ruled Out with the reason and the Anthropic-only dependency named.
- Relay/gate mechanics, review gates and the mining-to-rules pipeline are believed vendor-neutral already — verify each against the code before building on it; the real harvest is Claude-side working habits that never got genericized (review-response discipline, structural-fix and lesson-claim rules, dispatch and subagent patterns, evidence and claim-shape rules).
- Evidence base: run the session-mining skill over Claude-lane sessions for the habits worth porting; memory and intuition are not the source.
- The platform side points its own Sun-reset sessions at the same theme; keep the split clean — seyag owns the plugin surfaces (rules/skills/hooks), the platform owns lane and session tooling — so the two sides do not file duplicate rulings.

Deliverable: a mapped table, Claude capability → generic equivalent (existing pointer or a new build task), so vendor lanes gain the capability instead of losing it.

Trigger: Sun 2026-12-13 01:00 (Claude lane reset), not before; the queue ahead of it is unaffected.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 Audit lists every Claude-only assumption found in rules/skills/hooks, each with a port / build-equivalent / ruled-out disposition
- [ ] #2 Ported patterns ship as generic mechanisms (env var, config, frontmatter) per the plugin's public-repo rule
- [x] #3 The evidence base is a named session-mining run over Claude-lane sessions, cited in the task or its PR
- [x] #4 The deliverable table maps every Claude-only capability to a generic equivalent (existing pointer or new build task), or Ruled Out with the dependency named
<!-- AC:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
Audit and table, 2026-12-13.

Method (AC#1): git grep of plugins/seyag/{rules,skills,hooks} for model names, Claude Code tool names, harness vocabulary, hook event names, hosted surfaces and vendor meters, positive-controlled on core.md's own "Claude Code: AskUserQuestion; agy: ask_question" line, then classified by hand. Rules and skills mostly already name the agy equivalent or say "where the toolset has one". The Claude-only assumptions concentrate in hooks.

Premise checked: the z.ai (GLM) lanes run inside the Claude Code harness (682 local Claude Code transcripts carry glm-* model turns with Claude tool_use blocks, and 80 of the first 200 hold PreToolUse hook blocks), so hook and tool-name gaps are agy-harness gaps, not model gaps.

Evidence base (AC#3): the weekly fleet session-mining run of 2026-12-13 (window 2026-12-06..12-13, all three lenses, coverage check clean), whose theme table splits each theme by Claude and agy session counts. Strongest agy-heavy themes: headless workers rediscovering gated command forms; agy-side command-guard quoting denials; a blocked action re-done through a harness with no classifier.

| # | Claude-only capability | Disposition |
|---|---|---|
| 1 | Hook event coverage (agy wires SessionStart, PreInvocation->UserPromptSubmit, PreToolUse, PostToolUse, Stop; no SessionEnd, PreCompact; SessionStart source always "startup") | Pointer TASK-384 (native build), TASK-397 (stray hooks.json); NEW TASK-421 (per-harness coverage column) |
| 2 | Rule/skill prose that relies on a hook firing | NEW TASK-421 (no-hook fallback clause) |
| 3 | Hooks match Claude Code tool names | GENERIC for PreToolUse via agy_adapter renames (run_command, read_file, edit_file, write_file, ask_question, invoke_subagent, send_message). Remaining matchers are transcript-side: NEW TASK-420. Third harness: deferred (trigger: one is adopted) |
| 4 | Stop gates parse Claude Code transcript JSONL | NEW TASK-420 (high): fail open on agy-shaped transcripts, runtime-confirmed for blocking-question-channel-check |
| 5 | Auto-mode permission classifier | force-push-guard, discard-guard already reach agy (pointer TASK-380); NEW TASK-422 config-fed guard for the remainder; free-form classifier judgment Ruled Out (depends on the host's model-based classifier) |
| 6 | Session-boundary verbs /clear, /compact, keep | NEW TASK-423 |
| 7 | Compaction recovery (SessionStart source=compact) | Folded into TASK-423 |
| 8 | Monitor / ToolSearch / TaskStop watcher flow | GENERIC: pr-monitoring PATH B (run_command async). Message text: NEW TASK-424 |
| 9 | Subagent dispatch, worktree isolation, model tiers | GENERIC skill (hand-made worktree path); tiers: pointer TASK-384 AC#3; message text: TASK-424 |
| 10 | Usage meter and week gates | GENERIC via SYG_POSTURE_CMD; usage-audit skill Ruled Out (depends on the Claude plan meter) |
| 11 | Cloud VM units and cloud session-URL gate | Ruled Out (depends on Claude Code cloud sessions); the gate is inert elsewhere |
| 12 | Session-mining extraction | GENERIC: agy-extract (pointer). Third harness: deferred |
| 13 | Thinking-block / signed-empty closing handling | Ruled Out (Anthropic API response shape); code-reading: turn_scan.is_signed_empty never matches agy records, harmless |
| 14 | Blocking ask + formal channel | GENERIC (core.md names both tools; adapter maps ask_question). Its Stop-side check is TASK-420. Whether agy hides prose behind the ask dialog: deferred (trigger: an agy ask observed live) |
| 15 | Habit gaps concentrated off Claude | Existing mining closure rows; the agy command-guard lives on the platform side (relayed, not filed here) |
| 16 | KEEP habits weaker on agy | NEW TASK-425 (role-normalised measurement, deferred to the next weekly run) |

AC#2 stays open: it is met as TASK-420..425 ship generic mechanisms (knob, config list, adapter, components column).

12-14 17:58 EST (fleet claim-stale): claim released, status To Do. The owning lane is stopped until its next scheduled restart; re-claim then.
<!-- SECTION:NOTES:END -->
