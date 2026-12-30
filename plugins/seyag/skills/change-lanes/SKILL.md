---
name: change-lanes
description: 'Three lanes and change-class classifier for docs-only and bookkeeping changes. Use when deciding where a docs or bookkeeping change lands, setting up policy, wiring CI skips, or replaying in report mode.'
---

# Change lanes (`change-lanes`)

Keep two questions separate:
1. **Lane question:** *May this ref update bypass branch/PR review?*
2. **Classifier question:** *Which heavy CI checks are irrelevant to this tree diff?*

Answering them together either runs full code CI on closeout bookkeeping or weakens review on standalone prose changes.

## 1. The three lanes

| Change | Lane | CI | Review |
|---|---|---|---|
| **1. Closeout bookkeeping** (tracker, backlog, or status updates that close a unit) | Rides on the unit's own PR | No extra CI run (shares the unit PR's run) | Reviewed with the unit PR |
| **2. Standalone ledger data** (`backlog/`, `tracker/`, or status files only) | Direct to the integration branch **only** where the repo opts in and a pre-push lane guard enforces the class | Push CI still runs (saves PR overhead, not CI) | Bypasses PR only under the guard + store lint |
| **3. Prose docs** (`docs/**`, root `*.md`) | PR in every repo | In-run `change-class` step may skip heavy code jobs; one always-reporting required gate | AI review always runs (`paths-ignore` only for wholly optional workflows, never review) |

### Lane 2 boundaries
- A repo declares lane 2 with a `[ledger]` table in its tracked policy (§3). Consumers (such as a claim tool or seyag's `git-hooks/pre-push` direct-push check) read it at a trusted ref with `change-class ledger --policy-ref REF`. The dedicated store-lint-running pre-push lane guard is still deferred in this repo's backlog, so until it lands each consumer or pushing session runs `store_lint` itself (and repos outside seyag's direct-push check keep their own direct-push hook).
- A local pre-push guard is an **accident guard, not branch protection**: a ruleset admin bypass is actor-wide.
- `[ledger]` requires `store_lint`, so no repo opens lane 2 without one. The consumer runs that argv from the classified tree's root. A temp worktree has no installed dependencies, so the lint must be dependency-free. A pass is exit 0 with no output. `change-class` reports the argv and never runs it.

## 2. The classifier (`change-class`)

```sh
change-class classify [--repo DIR] --base REV --head REV (--policy FILE | --policy-ref REV) [--policy-path PATH] [--json] [--timeout SECS]
```

Default stdout emits six `key=value` lines in fixed order for `$GITHUB_OUTPUT`:

```text
verdict=exempt|full
classes=<comma-separated class names, sorted; empty when full>
skip=true|false
mode=report|enforce|none
policy=<git blob sha of the policy bytes, or none>
reason=<one short line, no newlines>
```

- `skip=true` only when `verdict=exempt` **and** `mode=enforce`.
- `--json` emits one JSON object with the same six keys (`skip` as a boolean) plus the four ledger keys (`ledger`, `ledger_reason`, `store_lint`, `bypass_rules`) and `paths` (`path`, `status`, `old_mode`, `new_mode`, `class`, `reason`).
- Exit code is `0` for any verdict (`full` included) and `2` for usage errors.

### Ledger subcommand (`change-class ledger`)

```sh
change-class ledger [--repo DIR] --base REV --head REV (--policy FILE | --policy-ref REV) [--policy-path PATH] [--json] [--timeout SECS]
```

Default stdout emits three `key=value` lines in fixed order:

```text
ledger=match|no-match|no-table|no-policy|error
policy=<git blob sha of the policy bytes, or none>
reason=<one short line, no newlines>
```

`--json` prints the same JSON object as `classify --json` (including `ledger`, `ledger_reason`, `store_lint`, `bypass_rules`, and `paths`).

- **Exit codes:**
  - `0` (`match`): every changed path is a regular `100644` file under a `[ledger].paths` glob, is not hard-denied or policy-denied, is valid UTF-8 with no ASCII control characters (`< 0x20` or `0x7F`) and no empty/`.`/`..` segments, and is not binary. Deletes (`D`) match only when `allow_delete = true`.
  - `1` (`no-match`): reasons `unledgered:`, `mode:`, `denied:`, `binary:`, `path-encoding:`, and `empty-diff:`.
  - `2` (usage error): invalid/missing arguments, Python `< 3.11`, or `change-class ledger --help` / `-h` (exit `0` is reserved for a match).
  - `3` (`no-table`): valid policy has no `[ledger]` table.
  - `4` (`no-policy`): **only** when no policy file exists at that path or ref.
  - `5` (`error`): invalid or unreadable policy (including a non-blob at `--policy-path` or an existing unreadable file), a `--policy-ref` that cannot be resolved to a commit, unknown `--base` or `--head`, a git error, or a timeout.
- **Independent of `verdict` and `[limits]`:** `[ledger]` is evaluated independently of `verdict` and `[limits]` — a ledger `match` can accompany `verdict=full`, and push CI still runs.
- **Consumer contract:**
  - `match` means eligible for the store lint, not authorized to push.
  - Require exit `0` **and** `ledger=match` (line or JSON field); treat every non-zero exit (`1`–`5`) as no lane.
  - Classify each pushed commit against its parent (`<commit>^..<commit>`).
  - Pin `--base`, `--head`, and `--policy-ref` to the exact commit object IDs being pushed (and the server-advertised remote tip for `--policy-ref`).
  - A push guard or claim tool always calls `change-class ledger --policy-ref <trusted ref>`, never `--policy FILE` — a working-tree file is something a pushed commit can control.
  - Run `store_lint` directly as argv (never via a shell) from the classified tree's root in a scrubbed environment with no bypass credentials; require exit `0` with no output.
  - The `store_lint[0]` checks (no leading `/`, no `..` segment, no leading whitespace) are not a sandbox: `["sh", "-c", "..."]` passes them, and a bare `[0]` resolves on the consumer's `PATH`. The real control is reading the policy at a trusted ref under the hard-denied `.github/**`.
  - Absent `bypass_rules` is **fail-closed**: a `[ledger]` table without `bypass_rules` (`null` in JSON) bypasses no ruleset rules, so a consumer enforcing ruleset bypasses refuses unless the rule type (e.g. `pull_request`) is explicitly listed. A bare string, empty list, or duplicate entry in `bypass_rules` is rejected as `policy-invalid` (exit `5`).
  - Single-file claim/writer consumers pushing to a protected branch: pre-write check classifies `base..base` and requires exit `1` (`no-match`) with reason `empty-diff:` (confirming `[ledger]` parses and `bypass_rules` covers the branch's rules); the commit gate requires exit `0` + `ledger=match`, one parent equal to `base`, a raw diff of only the target file at mode `100644`, a committed blob equal to the written bytes, and a clean tree, then runs `store_lint` as argv in a scrubbed env (exit `0`, no output) and pushes with `--force-with-lease=<branch>:<base>`.

### Fail-to-full rules
`change-class` inspects `git diff-tree -r -z --no-renames` (`--raw` and `--numstat`) and fails to `verdict=full` on the first tripwire:
- **Whole-diff checks (1–9):** `policy-missing:`, `policy-invalid:`, `unknown-base:` / `unknown-head:`, `git-error:`, `timeout:`, `empty-diff:`, `too-many-files:` (`> limits.max_files`), `too-many-lines:` (`> limits.max_lines`) or `file-too-large: <path>` (`> limits.max_file_lines`), `binary: <path>`.
- **Per-path checks in diff order (10–13):**
  - `mode: <path>` — status outside `A`/`M`/`D`, any old or new mode not `100644` (rejects symlinks `120000`, gitlinks `160000`, executable files `100755`, type/mode changes), or a `D` entry in a class without `allow_delete = true`.
  - `path-encoding: <path>` — path bytes are not valid UTF-8.
  - `denied: <path>` — matches a built-in hard-deny glob or a policy `deny` glob (deny wins over every class).
  - `unclassed: <path>` — matches no declared class.

### Hard-deny families and glob semantics
- **Hard-deny families (case-insensitive, never loosenable by policy):**
  - Control files: `.github/**`, `**/.git*` (`.gitattributes`, `.gitmodules`, `.gitignore`, `.github`), `**/CODEOWNERS`.
  - Agent instructions: `**/.claude/**`, `**/CLAUDE.md`, `**/CLAUDE.local.md`, `**/AGENTS.md`, `**/GEMINI.md`, `**/.cursorrules`, `**/.cursor/**`.
  - Hooks: `**/.husky/**`, `**/.pre-commit-config.yaml`, `**/lefthook.yml`, `**/lefthook.yaml`, `**/.githooks/**`, `**/hooks/**`.
- **Glob semantics:** anchored at the repo root against `/`-separated paths. `**` as a whole segment matches zero or more segments; `*` matches non-`/` characters; `?` matches one non-`/` character; all other characters are literal. `*.md` matches root-level Markdown only; `**/*.md` matches any depth. Class globs are case-sensitive.

## 3. Policy format (`.github/change-class.toml`)

```toml
version = 1
mode = "report"            # "report" (default when absent) | "enforce"
deny = ["docs/generated/**"]   # optional extra deny globs

[limits]                   # optional table; defaults shown
max_files = 50
max_lines = 2000
max_file_lines = 300

[class.docs]
paths = ["docs/**", "*.md"]
allow_delete = false       # optional, default false

[class.ledger]
paths = ["backlog/**"]

[ledger]                                   # optional top-level lane-2 declaration
paths = ["backlog/**"]                     # required; globs every changed path must match
store_lint = ["tests/store-lint.sh"]       # required; argv run from tree root (exit 0, no output)
allow_delete = false                       # optional, default false
bypass_rules = ["pull_request"]            # optional; ruleset rule types allowed to bypass (absent = fail-closed, bypasses nothing)
```

`[ledger]` is a top-level table, unrelated to a class named `ledger` (`[class.ledger]`), which only feeds the exempt verdict. Absent `bypass_rules` is fail-closed (bypasses no ruleset rules); a bare string or empty list is rejected as `policy-invalid`.

## 4. Trust rules and rollout

- **Read policy from the base:** CI must pass `--policy-ref <base sha>` (reading `.github/change-class.toml` via `git cat-file blob <base>:.github/change-class.toml`), never the PR head or working tree.
- **Base/head pair in CI:** pass the base tip with the PR merge commit (`github.sha` on `pull_request`), or the merge-base with the PR head, so a behind PR branch does not diff newer base commits in reverse.
- **Upgrade order for `[ledger]`:** a `change-class` older than `[ledger]` treats `[ledger]` as an unknown key, making the whole policy `policy-invalid` and forcing `full` CI; update every copy that reads the policy, vendored CI copies included, before adding `[ledger]`.
- **Self-guarding policy path:** `.github/change-class.toml` lives under `.github/**` (hard-denied), so any PR that edits the policy always runs `full` CI.
- **No verdict reuse across base changes:** re-classify against the current base commit on every run.
- **Report-first rollout (`change-class replay`):**
  1. Start with `mode = "report"`.
  2. Replay historical merged PRs with `change-class replay --repo DIR --policy FILE` over `ID<TAB>BASE<TAB>HEAD` pairs from each merged PR's landed range (for rebase-merged PRs, `mergeCommit~N..mergeCommit` where `N` is the PR's commit count).
  3. Switch to `mode = "enforce"` only after the replay clears the repo's decision rule: projected billed minutes saved over the threshold the repo sets, **and** zero false exempts (an exempt PR whose historical heavy jobs failed, with every hit hand-read).
