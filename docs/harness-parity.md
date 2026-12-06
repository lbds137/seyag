# Harness Parity Matrix

This matrix tracks feature parity between Claude Code and Antigravity (`agy`) across `seyag`'s portable harness layer. Every row maps a user-visible surface to its tracked source files, its implementation in each harness, the shared mechanism, and its current parity state.

## Drift rule

Enforcement is automated by `plugins/seyag/bin/parity-matrix-lint` in CI probes and PR drift checks: any change to a file matched by a row's `Files` globs must either update the corresponding matrix row or cite the row ID (for example `SYG-01`) in the PR body or commit message.

In CI, `Probes` / `parity-drift` runs on `pull_request` (`opened`, `synchronize`, `reopened`) and reads the live PR body via `gh pr view` into a temp file. Editing the PR body alone does not trigger a new workflow run, so re-run the `parity-drift` job (or push a new commit) to clear a failing check after adding a row citation.

## Matrix

| Row | Surface | Files | Claude | agy | Shared mechanism | State |
| --- | --- | --- | --- | --- | --- | --- |
| `SYG-01` | Hook dispatcher & event adapter | `plugins/seyag/hooks/run.sh`, `plugins/seyag/hooks/hooks.json`, `plugins/seyag/hooks/lib/agy_adapter.py` | Native plugin `hooks.json` + `run.sh --event` | JSON adapter mode (`run.sh --harness agy --event <E> [--only/--exclude]`) | `plugins/seyag/hooks/run.sh`, `plugins/seyag/hooks/lib/agy_adapter.py` | `parity (#585)` |
| `SYG-02` | Always-loaded core rules | `plugins/seyag/rules/core.md` | Loaded via user rules dir | Loaded via harness startup hook (`core.md` harness-neutral) | `plugins/seyag/rules/core.md` | `parity (#582)` |
| `SYG-03` | Portable skills library | `plugins/seyag/skills/*/SKILL.md` | Auto-discovered from plugin `skills/` | Valid `name`/`description` frontmatter for `skills.json`; all 23 skills harness-neutral (#582, #584) | `plugins/seyag/skills/` | `parity (#582, #584)` |
| `SYG-04` | Session scratch directory | `plugins/seyag/bin/scratch-dir` | Resolves `SYG_SESSION_ID` -> `CLAUDE_CODE_SESSION_ID` / `CLAUDE_JOB_DIR` | Resolves `SYG_SESSION_ID` -> `CLAUDE_CODE_SESSION_ID` -> `ANTIGRAVITY_CONVERSATION_ID` | `plugins/seyag/bin/scratch-dir` | `parity (#583)` |
| `SYG-05` | Owner-ruling relay verification | `plugins/seyag/bin/relay-ruling` | Reads Claude JSONL / `AskUserQuestion` | Reads Antigravity transcripts (`USER_INPUT`, `ask_question`, `<peer_message>`) + harness-neutral session discovery | `plugins/seyag/bin/relay-ruling` | `parity (#583)` |
| `SYG-06` | Parallel lane cloning | `plugins/seyag/bin/driver-clone` | Generates Charter with harness-neutral `'by peer message'` | Generates Charter with harness-neutral `'by peer message'` | `plugins/seyag/bin/driver-clone` | `parity (#583)` |
| `SYG-07` | Cross-harness transcript search | `plugins/seyag/bin/session-log`, `plugins/seyag/bin/agy-extract` | `session-log` searches Claude JSONL | `agy-extract` exports Antigravity transcripts; `session-log grep` searches `SYG_AGY_BRAIN_DIR` (#587) | `plugins/seyag/bin/session-log`, `plugins/seyag/bin/agy-extract` | `parity (#587)` |
| `SYG-08` | Role file & handoff manager | `plugins/seyag/bin/claude-role` | SessionStart hook + `--set`/`--stamp` CLI | Invoked by harness startup hook + `--set`/`--stamp` CLI | `plugins/seyag/bin/claude-role` | `parity` |
| `SYG-09` | Status line & plan meter | `plugins/seyag/bin/statusline`, `plugins/seyag/bin/claude-usage` | Claude status line + Anthropic plan meter | Host harness provides its own status line and quota meter | `plugins/seyag/bin/statusline` | `by-design: harness-specific UI and vendor quota APIs` |
| `SYG-10` | Worker/gate sandbox | `plugins/seyag/bin/gate-sandbox`, `plugins/seyag/bin/worker-sandbox` | Runs `bwrap` directly on host | Nested `bwrap` inside outer mount/user namespaces fails with EPERM | `plugins/seyag/bin/gate-sandbox` | `gap: TASK-242` |
| `SYG-11` | Transcript-parsing Stop & prompt hooks | `plugins/seyag/hooks/blocking-question-channel-check.sh`, `plugins/seyag/hooks/ask-command-echo-check.sh`, `plugins/seyag/hooks/turn-end-shape-gate.sh`, `plugins/seyag/hooks/promise-ledger-check.sh`, `plugins/seyag/hooks/lesson-claim-check.sh`, `plugins/seyag/hooks/handoff-pick-check.sh`, `plugins/seyag/hooks/queued-message-receipt.sh`, `plugins/seyag/hooks/context-size-reminder.sh` | Native Claude JSONL transcript + `Stop`/`UserPromptSubmit` | Host harness owns transcript-format Stop/PreInvocation adapters | `plugins/seyag/hooks/lib/ask_detect.py`, `plugins/seyag/hooks/lib/turn_scan.py` | `by-design: transcript wire format differs by harness` |
| `SYG-12` | Parity matrix enforcement | `plugins/seyag/bin/parity-matrix-lint`, `docs/harness-parity.md` | Enforced in probe suite & PR drift checks | Enforced in probe suite & PR drift checks | `plugins/seyag/bin/parity-matrix-lint` | `parity` |
| `SYG-13` | Settings slash command | `-` | Planned plugin slash command for `SYG_*` settings & palette tokens | Planned harness slash command for `SYG_*` settings & palette tokens | `plugins/seyag/config/knobs.tsv` | `gap: TASK-353` |
| `SYG-14` | Session context & stall monitoring | `plugins/seyag/bin/session-context`, `plugins/seyag/bin/session-stalled` | Reads Claude `claude agents --json` + JSONL transcripts under `CLAUDE_PROJECTS_DIR` | Native presence-lock discovery (`SYG_AGY_PRESENCE_DIR`) + bounded tail transcript & `conversation_summaries.db` parsing (`SYG_AGY_BRAIN_DIR`, `SYG_AGY_SUMMARIES_DB`) | `plugins/seyag/bin/session-context`, `plugins/seyag/bin/session-stalled` | `parity (#590)` |
