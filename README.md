# seyag

seyag is a Claude Code plugin that helps a coding agent work carefully and report honestly. It adds shared working rules, guards that stop risky shell commands before they run, checks on how a turn ends, and skills for review, testing and delegation. This repo is also the plugin marketplace it installs from.

It is for people who let an agent do real work in their repos and rely on automated checks and agent review instead of reading every diff. In these docs, "the owner" is the person using Claude Code.

## Install

The hooks need bash, `jq`, `python3` and GNU grep. First make a local clone:

```bash
git clone https://github.com/lbds137/seyag ~/Projects/seyag
```

The plugin installs from a local marketplace, and the rules load through a user-level rules link:

```bash
claude plugin marketplace add ~/Projects/seyag
claude plugin install seyag@lbds137 --scope user
mkdir -p ~/.claude/rules && ln -s ~/Projects/seyag/plugins/seyag/rules/core.md ~/.claude/rules/seyag-core.md
```

A session that is already open picks the plugin up after `/reload-plugins`. [docs/install.md](docs/install.md) covers updates, headless runs, the Antigravity CLI, project overrides, and running the hooks without enabling the plugin.

## What you get

- **Rules.** One file of working rules, loaded into every session. A project's own rules win when the two conflict.
- **Guards.** Hooks that block or ask before a risky command, such as a recursive delete, a force push, discarding uncommitted work, printing secrets or publishing a private repo.
- **Turn-end checks.** Hooks that catch a question the owner would not see, or a promise nobody wrote down.
- **Skills.** The procedures listed below, each loaded when a task needs it.
- **Agents.** `implementer` carries out a tight spec and never commits. `reviewer` reads committed code and writes one findings file.
- **Tools.** Commands for waiting on CI, cleaning up worktrees, measuring plan usage, running long jobs and more.

Hooks belong to components. You can switch almost all of them off one at a time, or pick a named set with `SYG_PROFILE`. Many guards also accept a token that lets one command through when the owner approved it.

## Skills

| Skill | What it is for |
|---|---|
| `accessibility` | Contrast, colour and target-size floor for visual work |
| `advisor` | One stronger-model opinion on a stuck problem |
| `backlog-md` | Tracking tasks in a backlog.md store |
| `bug-remediation` | Root cause, class sweep and regression test for a bug |
| `change-lanes` | Deciding how docs-only and bookkeeping changes land, and the `[ledger]` lane-2 declaration |
| `council` | Second opinions from other model families |
| `delegation` | Specs, worktree-isolated workers and diff review |
| `design-boulder` | Architecture design sessions with council review |
| `discord-design-language` | Conventions for Discord bot UI |
| `doc-audit` | Freshness and cost of always-loaded context |
| `driver-choice` | Which model should drive a session |
| `eval` | Pre-registered comparisons of models and tools |
| `going-public` | Checklist before anything becomes public |
| `mcp-server` | Standard for building MCP servers |
| `pr-monitoring` | Watching a PR's CI and reviews through to merge |
| `railway-ops` | Railway deploys, variables and logs |
| `rename-recovery` | Moving session state after a folder rename |
| `reuse-scout` | Finding existing code before writing more |
| `review-response` | Handling PR review findings |
| `security-sweep` | Settling open GitHub security alerts |
| `session-mining` | Learning from past session logs |
| `testing-discipline` | Measuring and fixing slow test suites |
| `usage-audit` | Where your Claude plan usage goes |
| `versioning` | Version bumps and release notes |

## Documentation

- [docs/install.md](docs/install.md): how the pieces load, updates and project overrides.
- [docs/hooks.md](docs/hooks.md): every hook, why it exists and how to turn it off.
- [docs/tools.md](docs/tools.md): the command-line tools, shared libraries and git hooks.
- [docs/skills.md](docs/skills.md): the rules, configuration, skills, agents and reviewer checklists in detail.
- [docs/development.md](docs/development.md): running the tests and reporting issues.

Every environment setting seyag's plugin code mentions, with its default and the files that mention it: [docs/config.md](docs/config.md) (generated from `plugins/seyag/config/knobs.tsv`; `tests/config-reference.probe.sh` keeps it in step with the code).

## AI-assisted development

Development of seyag is AI-assisted, using several AI models from multiple providers, openly labeled as such. Every code change lands by pull request after an independent AI review, the automated probe suite and CI — commits that only touch the task backlog (`backlog/`) are the direct-push exception, lint-checked by procedure; the maintainer decides product and design questions.

## License

MIT, see `LICENSE`.
