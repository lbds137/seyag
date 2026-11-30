---
id: TASK-299
title: >-
  private-term time box: keep SYG_PRIVATE_TERMS_MATCH_SECONDS below the
  PreToolUse hook timeout (fail-open when the harness kills the guard)
status: In Progress
assignee: []
created_date: '2026-11-30T02:06:00Z'
updated_date: '2026-11-30T03:43:00Z'
labels:
  - security
  - hooks
  - lane-a
dependencies: []
priority: medium
ordinal: 299000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
From #500 review low 1. The knob caps at 3600 s, but private-term-guard in hooks.json has no explicit timeout, so the harness default applies (value not verified here: check the Claude Code hook docs). A knob value above that timeout plus a slow match (catastrophic term, huge staged diff) lets the harness kill the hook: non-blocking error, the command runs unchecked. Same fail-open class the 3600 cap closed. Pre-push has no outer timeout, so it only hangs there.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 The guard's effective box is provably below the hook timeout (lower cap, or an explicit hooks.json timeout above the cap), with the chosen numbers cited from a probe or the docs
- [x] #2 A probe pins it: the knob at its max with a slow match still blocks, not passes
- [x] #3 knobs.tsv description states the bound; docs/config.md regenerated
<!-- AC:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
Outer limits verified from the raw hooks docs (code.claude.com/docs/en/hooks.md: command-hook timeout default 600 s; a timed-out PreToolUse hook does not block). hooks.json now pins timeout 600 on private-term-guard; run.sh event mode exports SYG_HOOK_TIMEOUT_SECONDS; the guard bounds its whole check (collection + matching) by min(that, 600) - 3 s and blocks on either bound. Base-side run of the new probe: event mode at knob max exits 0 after 4145 ms (fail open); branch: exit 2 in ~1.4 s. Class-level fix -> TASK-304; _git 10 s timeout -> TASK-305.
<!-- SECTION:NOTES:END -->
