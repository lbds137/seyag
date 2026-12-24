---
id: TASK-571
title: Warn when a subagent's model alias resolves to another model family
status: Done
assignee: []
created_date: '2026-12-23T23:19:00Z'
updated_date: '2026-12-24T01:49:00Z'
labels:
  - hooks
dependencies: []
priority: high
ordinal: 571000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Asked for by another session on this machine. As it reports: on 2026-12-04 a session on a lane that remaps the aliases started a subagent with model `fable`; it ran on another family for 380 turns while the caller believed it was on Anthropic, and nothing said so.

Read here: `hooks/launch-record.sh` warns only when the slots MIX families, or when a non-Anthropic slot sits on the default endpoint. A lane with its own endpoint that maps every alias to one other family gets no warning.

Wanted: a PreToolUse hook on the Agent tool.

- The model, in the documented order (https://code.claude.com/docs/en/sub-agents, "Choose a model"): the call's `model`, the agent definition's `model` field (`inherit` included), `CLAUDE_CODE_SUBAGENT_MODEL`, then the main conversation's model, which needs no warning. With `CLAUDE_CODE_SUBAGENT_MODEL_FORCE` on, the variable replaces the first two; with only FORCE set, the main conversation's model is used.
- An alias resolves through its `ANTHROPIC_DEFAULT_*_MODEL` variable.
- When that model is not a Claude model, add context naming the alias and the real model, before any token is spent. A warning, never a block.
- Once per session and alias: a cheap alias going to a cheap model is deliberate on such a lane.
- Fails open; silent where no alias is remapped.

Notes for the build:
- `family_of` is a closure inside launch-record's inline Python, so sharing it means moving it to `hooks/lib` first, with launch-record's output unchanged.
- It returns `unknown` for a bare id such as `glm-5.4[1m]`, so the text must name the model id, not the family. It also returns `unknown` for a provider-prefixed Claude id such as `us.anthropic.claude-…`: that must not warn.
- `hooks.json` has no matcher for the Agent tool today (its matchers are `Bash` and `AskUserQuestion`).
- The docs say the built-in Explore and Plan agents, forks and skills that run in a subagent have their own rules; decide which of them the hook reads and list the rest as known gaps.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 A remapped alias in the call warns once, naming the alias and the real model; the same alias again in that session is silent; another remapped alias warns
- [x] #2 The same for an alias from an agent definition and from `CLAUDE_CODE_SUBAGENT_MODEL`, with one row for FORCE
- [x] #3 Silent: no remap, a full `claude-…` id, a provider-prefixed Claude id, `inherit`, broken input (exit 0)
- [x] #4 It has its own toggle, and launch-record's probe passes unchanged
<!-- AC:END -->

## Final Summary

<!-- SECTION:FINAL_SUMMARY:BEGIN -->
Done in #931 (b3b13547). New hook `subagent-alias-notice`, component `subagent-alias`, `full` profile. It adds context to an Agent call whose model setting leads to an id that is not a Claude id, once per caller and alias, and never blocks.

- "Once per session" is per caller: a subagent that starts its own subagents gets its own notice.
- `family_of` was not shared. The hook only needs "is this a Claude id", which is in the new `hooks/lib/model_id.py`; `launch-record.sh` is unchanged, and its false warning on `us.anthropic.claude-…` ids is TASK-574.
- Read: the call, project and user definitions, this plugin's own agents, the built-in agents with a default of their own, and `CLAUDE_CODE_SUBAGENT_MODEL` with FORCE. The gaps are listed in the hook's header.
- 55 probe cases; eight broken copies each fail the row written for them.

Not done: a live run on a remapped lane. The eight review lows are on the carried-lows list.
<!-- SECTION:FINAL_SUMMARY:END -->
