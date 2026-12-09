---
id: TASK-384
title: >-
  seyag installs as a native agy (Antigravity) plugin with working guards,
  rules and agent
status: To Do
assignee: []
created_date: '2026-12-09 01:35'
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
- [ ] #1 an agy-native hooks variant ships with the plugin: every hook command passes `--harness agy`, and the adapter's PreInvocation (the agy counterpart of UserPromptSubmit) is wired; a probe feeds an agy-shaped PreToolUse payload through the installed command and asserts a deny for a guarded command
- [ ] #2 `rules/core.md` carries frontmatter agy accepts (`trigger: always_on`) without changing how Claude Code loads it; `agy plugin validate` on the installed copy reports rules 1
- [ ] #3 the implementer agent declares a model tier agy accepts (or an agy-only variant), and validate reports agents 1
- [ ] #4 every skill body is under agy's 24000-byte cap (split detail into reference files), with a probe or lint that fails when one grows past it
- [ ] #5 the README documents the agy install route, including that each release needs `agy plugin install` again (snapshot copy) and which hook events agy cannot carry
- [ ] #6 verified end to end in an isolated HOME: `agy plugin validate` clean, and a live agy session blocks a guarded command through the native plugin; the live agy config is not switched until the owner says so
<!-- AC:END -->
