---
id: TASK-384
title: >-
  seyag installs as a native agy (Antigravity) plugin with working guards, rules
  and agent
status: Done
assignee: []
created_date: 2026-12-09 01:35
updated_date: '2026-12-12T23:27:00Z'
labels:
  - agy
  - hooks
dependencies: []
priority: medium
ordinal: 384000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Today agy reaches seyag through a bridge: hooks wired by hand in the agy config call the dispatcher with `--harness agy`, and the rules are injected at session start. A native `agy plugin install <plugin dir>` (agy CLI 1.5.27, probed 2026-12-08 in an isolated HOME) converts the Claude Code plugin but carries only the skills in working form:

- Skills: all 23 copied as-is; `delegation`, `review-response` and `session-mining` exceed agy's 24000-byte skill body cap and load truncated (delegation is ~51.6 KB).
- `rules/core.md`: copied, but `agy plugin validate` reports "no valid trigger in the frontmatter, so the rule never applies. Set trigger to always_on, model_decision, glob, manual".
- `agents/implementer.md`: skipped, "Invalid model tier opus".
- Hooks: PreToolUse, PostToolUse (Bash -> `run_command`), SessionStart and Stop map; `${CLAUDE_PLUGIN_ROOT}` becomes `./hooks/run.sh`. UserPromptSubmit, SessionEnd, PostToolUseFailure and PostToolUse(AskUserQuestion) are dropped (no agy event or tool). The converted commands never pass `--harness agy`, so the agy adapter (`hooks/lib/agy_adapter.py`) is never selected: an agy-shaped PreToolUse payload for `env` exits 0 with no output (allowed), while the same command with `--harness agy` returns a deny. agy documents PreToolUse hooks as fail-open, so a stock native install guards nothing, silently.
- Install is a snapshot copy (no link or dev mode; `agy plugin link` is for marketplaces), so every release needs a reinstall; agy documents `/skills reload` but no plugin-wide reload.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 `agy-plugin-build OUT` writes a native agy tree whose root `hooks.json` passes `--harness agy` on every command and wires PreInvocation; `tests/agy-plugin-build.probe.sh` row "generated PreToolUse hook denies env" feeds an agy-shaped payload through the generated command and asserts the deny
- [x] #2 the build adds `trigger: always_on` to its copy of `rules/core.md` (the Claude Code source is untouched); `agy plugin validate` on a built tree reports rules 1
- [x] #3 the build maps the implementer's `model: opus` to agy's `pro` (sonnet to flash, haiku to flash_lite; the source keeps opus); validate reports agents 1
- [x] #4 every skill body is under agy's 24000-byte cap (detail moved verbatim into reference files), with `tests/skill-body-cap.probe.sh` failing when one grows past it
- [x] #5 the README documents the agy install route, including that each release needs a rebuild and `agy plugin install` again (snapshot copy) and which hook events agy cannot carry
- [x] #6 verified end to end in an isolated HOME: `agy plugin validate` clean, and a live agy session blocks a guarded command through the native plugin; the live agy config is not switched until the owner says so
<!-- AC:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
- Shape (owner, 2026-12-09): a generated build (`agy-plugin-build`) rather than one folder serving both harnesses. In-place would have changed the implementer's Claude Code model (opus to inherit) and put agy frontmatter on the always-loaded core.md.
- #6: validate on a built tree passed (agents 1, rules 1, hooks 1; skill-cap warnings cleared by #4). The live-session half waits on an agy login in a scratch HOME. Copying the OAuth token file there could rotate the live token, so that step is the owner's.
- Shipped: #665 (0.3.315, a595f3c6). Its five review lows are carried. Open: #6's live-session half only (owner login in a scratch HOME).

AC #6 verified end to end (2026-12-12): owner ran a live agy session in an isolated scratch HOME with the built native plugin installed and confirmed a guarded command (env) was blocked by the PreToolUse hook (ENV-PRINT BLOCKED).
<!-- SECTION:NOTES:END -->
