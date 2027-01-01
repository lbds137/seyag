# Delegation reference: roles

Moved from SKILL.md § Roles to keep the skill body under the 24,000-byte skill cap; `SKILL.md` § Roles points here.

| Role | Does | Never |
|---|---|---|
| **Driver** (orchestrator model) | Grounds the unit, re-verifies the premise ledger, writes the spec, dispatches; keeps everything needing secrets, `.env`, a local DB or live services; reads the FULL diff itself; transfers; runs main-tree gates; commits, pushes, opens PRs. | Delegates the diff read to a verifier subagent. |
| **Worker** (`seyag:implementer`) | Executes the spec in its own worktree, runs the gates, reports. Contract: `plugins/seyag/agents/implementer.md`. | Commits, designs, spawns subagents. |

When the worker runs on the same provider as the driver, prefer a visible subagent to a headless worker: the owner can see what it is doing. Headless commands are for reaching another provider.

In Claude Code, every single-hop dispatch passes `subagent_type: "seyag:implementer"`, `isolation: "worktree"`, and `model` explicitly (the agent's own default is the most expensive tier). On harnesses without built-in worktree isolation (or when crossing lanes), hand-make the unit worktree on a `worktree-agent-<unit>` branch under `<repo>/.claude/worktrees/<unit>` (never under user-level `~/.claude`, where Claude Code refuses edits as sensitive files; matching the Step 0 self-heal and cleanup layout in SKILL.md § Worktree contract) and dispatch via the harness's subagent tool or a configured first-party worker CLI, passing the target model explicitly where supported:

- **Worker tier (`model: "sonnet"`)** is the default for units whose spec describes the edit precisely: renames, sweeps, fixture updates, applying a settled pattern.
- **Strongest tier (`model: "opus"`)** for semantic or risky units: design judgment inside the diff, concurrency, security, data migrations, large-context semantic edits.
- **On a routed gateway the tier names lie.** Aliases resolve through `ANTHROPIC_DEFAULT_<ALIAS>_MODEL`, so any alias, `opus` included, can reach a smaller or different model. Run `for v in $(env | cut -s -d= -f1 | grep '^ANTHROPIC_DEFAULT_.*_MODEL$'); do printf '%s=%s\n' "$v" "$(printenv "$v")"; done` (the loop prints each alias's model ID via keyed reads; no guard bypass involved) once per session (no output: the aliases mean what they say) and pass the alias that reaches the tier you mean.
- **A project may configure a first-party worker command** — a headless CLI dispatch on another route — for lanes whose subagent tool cannot spawn the right tier. It takes the unit's spec or review prompt, works in the unit's worktree, and the driver flow (full-diff read, review per core rules, transfer, gates) is unchanged; review rounds re-dispatch fresh unless the worker CLI supports `--resume <id>` (use it when available).
- **Nested** (one `general-purpose` strongest-tier orchestrator in the worktree that hands the edits to a worker-tier agent with NO isolation flag, editing the orchestrator's tree) only for large multi-step units. Single hop is the default: it is cheaper, and the driver's read is the gate either way.

Name roles, not model versions, in project docs: a new tier slots in without rewriting. Inline default split: the strongest tier handles judgment and big-picture orchestration, the mid/orchestrator tier drives routine orchestration and work where cheap fails, and cheap workers + verification gates handle bounded tasks; machine-local role splits and weekly budget targets come from `SYG_POSTURE_CMD` when SessionStart names one.

`isolation: "worktree"` cuts the worktree from the DRIVER's own repo. When the unit targets another repo, create the worktree yourself (`git -C <repo> worktree add -b worktree-agent-<unit> <repo>/.claude/worktrees/<unit> <base sha>`, and add `.claude/worktrees/` to that repo's `.git/info/exclude`), then dispatch WITHOUT the isolation flag, naming the worktree's absolute path as the only place to work.
