---
name: backlog-md
description: Conventions for a project that opted into backlog.md as its tracking surface (settings env SYG_TRACKING_SURFACE=backlog-md). Use when filing, updating, archiving or reading tasks in the project's backlog/ store, when recording a disposition per the core rules, or when asked to set up the opt-in.
---

# Backlog.md Tracking Surface

Conventions for sessions working in a project that uses `backlog.md` as its durable task tracker.

## 1. Opt-in precondition

This skill applies **only** when the project's tracked `.claude/settings.json` pins the surface:

```json
{
  "env": {
    "SYG_TRACKING_SURFACE": "backlog-md"
  }
}
```

This is a hard precondition. If `.claude/settings.json` has no `"SYG_TRACKING_SURFACE": "backlog-md"` pin, the project has no `backlog.md` surface: do not create one, do not invoke `backlog.md`, and do not offer to set it up unless explicitly asked. The pin is a project decision: only the tracked `.claude/settings.json` counts — a pin in `settings.local.json` or a user-level env does not opt the project in.

## 2. Ownership split

- The adopting project pins `backlog.md` in its own manifest (`package.json`) and owns both the `backlog/` store and the package version.
- Seyag never bundles, installs or updates `backlog.md`, and never assumes a store exists.
- Version-specific CLI behavior is defined strictly by the project's pinned version — check the project's scripts and the CLI's own help output, never memorized flags or subcommands.

## 3. Store layout

By `backlog.md` convention, a `backlog/` directory at the repository root holds `config.yml` and `tasks/`, plus `archive/`, `completed/`, `decisions/`, `docs/` and `drafts/` created by `backlog.md` itself, and `milestones/` where the project uses them.

- `config.yml` carries the project name (e.g. `example-app`), the status list, labels, the task prefix and similar store-wide settings.
- Task files live at `backlog/tasks/task-N - Title.md` with YAML frontmatter fields `id` (`TASK-N`), `title`, `status`, `assignee`, `created_date`, `labels`, `dependencies`, `priority` and `ordinal`.
- Treat this layout and frontmatter as the shape to expect, not a schema this skill enforces.

```markdown
---
id: TASK-12
title: Validate webhook retry backoff in example-app
status: To Do
assignee: []
created_date: '2026-03-15 10:00'
labels:
  - reliability
dependencies: []
priority: medium
ordinal: 1000
---

## Description

Ensure `example-app` bounds retry intervals when downstream endpoints return 503.
```

## 4. CLI conventions

- **Prefer the CLI over hand-editing task files.** The CLI is the writer of record for `id` assignment, `ordinal` ordering and `status` moves.
- Run commands through the project's own wiring (its pinned package and manifest scripts, such as a store validation or lint script), and run the project's lint gate after filing or updating entries.
- **Every task carries a priority.** Creating a task, or moving one into To Do or In Progress, sets `--priority` (high, medium or low; urgent where the repo's `backlog/config.yml` lists it) unless its file already has one; a draft gets its priority (`backlog draft edit <id> --priority <p>`) before `backlog draft promote`. The backlog-priority-guard hook enforces it (statuses: `SYG_BACKLOG_PRIORITY_STATUSES`). A deferred task never carries priority high or urgent — high and urgent both mean scheduled for work now, so drop a deferred task to medium or lower, or schedule it instead; backlog-lint refuses a Deferred task with priority high or urgent.
- **What each priority means.** urgent: broken now or within about 48 hours, and someone is hurt by it (production down, data loss, a security hole on a live surface, no session able to merge); at most 5 open per repo, so at the cap finish or re-rank one before adding another; `backlog-lint` refuses more than `SYG_BACKLOG_URGENT_MAX` (default 5, `off` disables) and lists them, and the owner picks which moves down. high: scheduled for work now. medium: worth doing, no date; the default. low: nice to have. A repo turns urgent on with `priorities: ["Urgent", "High", "Medium", "Low"]` in `backlog/config.yml`; without that line the CLI rejects it. Adding urgent never demotes an existing high.
- **Rank inside a bucket by ordinal.** The next unit comes from the first non-empty bucket of urgent, high, medium, low, listed with `backlog task list --plain --status "<todo status>" --priority <p> --sort ordinal`: lowest ordinal first, lowest numeric id on a tie. Never pick from the unfiltered list; its default sorts ordinal before priority. New tasks keep their CLI-assigned ordinal. A changed ordinal is a deliberate rank within its bucket, set with `backlog task edit <id> --ordinal <n>` only when the owner places the task, with the ruling quoted in its notes.
- Direct file edits are reserved for cases the pinned CLI cannot express, and even then touch only markdown body text and the two wait fields and `merged_into:` below, never frontmatter fields owned by the CLI.
- **Add to notes with `--append-notes`.** `--notes`, `--plan`, `--description`, `--final-summary` and `--acceptance-criteria` replace what is there (checked in backlog.md 1.55.3). `backlog-lint` refuses a changed card that loses notes-section lines compared with `HEAD` (`SYG_BACKLOG_NOTES_CHECK=0` for a deliberate rewrite); `pre-push` refuses a push that drops most of a card's notes (`SYG_PRE_PUSH_NOTES_CHECK=0`).
- **Write a wait as data, not only prose.** A task waiting on the owner names what the owner does or decides (`pick the export format`), never a session, a job or a date. Deferred: frontmatter `trigger: 'owner:<question or action>'`. Any other open status: a `blocked_on:` list entry, `- owner:"<question or action>"`. Other waits keep their own form: `event:` (free text; double-quoted in `blocked_on:` when it carries spaces) in either field, `after:YYYY-MM-DD` or `task:<repo>:TASK-N done` in `trigger:`, `<repo>:TASK-N` in `blocked_on:`. The pinned CLI may have no flag for these two fields; adding them by hand is allowed. A project may collect the `owner:` waits of several repos into one list, oldest first; an entry is never dropped for its age. A task that waits on a `Merged` task waits on its parent: follow `merged_into:` to the last task and judge that one. `Merged` alone never means finished, and a missing parent or a loop never clears a blocker.
  - Keep the text free of `: `, ` #` and quote marks: the double quotes in a `blocked_on:` entry are part of the value (readers strip them), not YAML quoting, so `: ` makes the entry a mapping; an apostrophe in a `trigger:` breaks the frontmatter, and the CLI then cannot find the task.

  A `blocked_on:` list with one entry of each form — a task in another repo's store, a wait on the owner, a wait on an external event (frontmatter; entries carry no trailing comments — a line-based reader may not strip them):

  ```yaml
  blocked_on:
    - example-app:TASK-42
    - owner:"pick the export format"
    - event:"upstream 2.1 tagged"
  ```

## 5. Session-side flows

- **Filing a found task** (core rules § *Fix what you touch, file what you find*): When an out-of-scope defect turns up beyond the edited lines in `example-app` (for example, `"Fix stale cache header on example-app health route"`), file it via the project's wired CLI instead of silently fixing or dropping it. Record the file path and observed evidence in the task body, then run the project's store lint gate. If an open task already covers the same tool or file, add a small low or medium item to it as a checklist line, with its evidence and date. File a separate task when the item is high or urgent, security-related, user-visible, asked for by the owner by name, or when no open task fits. Never create a catch-all task.
- **Preventing ID collisions across parallel lanes**: `backlog task create` assigns the next ID from the local worktree's `backlog/tasks/` files (there is no `--id` flag), so creating a task from a branch behind `origin/<integration>` collides with tasks already pushed by parallel lanes. Before filing a new task, run `git fetch origin` first and either file from a fresh detached worktree cut from `origin/<integration>` (re-fetching and retrying on a rejected push, the same race-safe pattern as § *Claiming across sessions*) or ensure the current branch includes `origin/<integration>`'s latest `backlog/tasks/` commits before creating. Run the store lint gate (`backlog-lint`) before pushing; where `seyag-git-hooks install --global` is active (and not overridden by a repo-local `core.hooksPath`), `seyag`'s `pre-push` hook enforces `backlog-lint` automatically on pushes touching `backlog/**` (`SYG_PRE_PUSH_BACKLOG_LINT=0` disables it). The same `pre-push` also refuses a push that adds a task id the remote's integration tip (`origin/HEAD`, else `main`, else `master`) already uses under another file name (a task that was merged and then renamed on the integration branch passes); it fetches the remote first when the push adds an id, and a failed fetch is judged against the last fetch. `SYG_PRE_PUSH_TASK_ID_CHECK=0` disables that check. It cannot see an id that only an unmerged branch uses, so fetching first remains the primary cross-lane defence. When `SYG_TASK_NEW_CMD` is set (SessionStart announces it), run `<cmd> "<title>" [create options]` from the repository instead of `backlog task create`. If a duplicate ID does occur, the first-pushed ID wins and the later branch renumbers its own file by hand — never run `backlog doctor --fix` automatically (its heuristic can renumber the already-pushed file).
- **Writing a disposition onto an existing entry** (core rules § *Everything not done gets a disposition when you decide*): Every decision not to build an item records one of the five states in the same session: **shipped**, **obsolete** (checked against the code, not assumed), **ruled out** (reason recorded where the next session will look), **merged** (into the task its `merged_into:` names) or **deferred** (with a trigger that promotes it). Apply any status transition through the CLI and write the disposition rationale and evidence into the entry body so it survives compaction. Use merged for a task folded into another task of the same store; its work goes on in the parent. Set the status through the CLI, then add `merged_into: TASK-N` by hand. A store turns this on by listing `Merged` in `statuses:` in `backlog/config.yml`; `backlog-lint` then checks that the parent exists (live, completed or archived) and that the links do not loop.
- **Done and archive flow**: Transition finished or retired entries through the project's CLI so the task moves into `completed/` or `archive/` per the store's workflow. Never delete an entry merely for age, and never reuse an existing `TASK-N` identifier.
- **A claimed card's fate**: the session that claimed a card leaves it Done, boxes ticked, in the PR that claims it. A `Stays open: <what remains> and why` line counts only while that session goes straight on with the rest; once it moves on, the card is Done or split: the finished part closes Done, and the remainder goes to one new card (or a fitting existing one) that names the old card, keeps its priority and takes over its dependents. A near wait stays open with `blocked_on`; a far wait goes Deferred with a scriptable trigger (`after:YYYY-MM-DD`, `task:<repo>:TASK-N done`, `upstream:... closed`, `touches:...`), never a bare `event:` text. `card-fate`, run by `pr-open`, checks the claimed cards.
- **Issues are for outside reporters**: the project's own work is tracked in the backlog; a valid outside issue gets a card filed and linked.
- **Reading the store for the "raised this before" search order** (core rules § *"I've raised this before" is a search order*): Before replying to a prior-art question or filing a new entry, search `tasks/`, `completed/`, `archive/`, `drafts/` and `decisions/` across at least three vocabulary variants. Name the matching entry, its current state and its blocker, and leave parked entries for the owner to promote rather than silently re-filing them.

### Claiming across sessions

When several driver sessions share one store, a session claims a task before starting it: `assignee` set to that session's name (e.g. `assignee: [project-a]`) and `status` moved to `In Progress`. **An unpushed claim is not a claim:** it counts only once that one-file change is on the integration branch's remote copy (`origin/<integration>`, the copy every session reads the store from), so a claim never rides a feature branch, where no other session can see it.

1. `git fetch origin`, then capture the tip once (`base=$(git rev-parse origin/<integration>)`) and read the task at that commit (`git show "$base:<task path>"`), never from the working tree. Other worktrees of the same repository share `origin/<integration>` and can move it at any moment, so every later step uses `$base`, never the ref.
2. `In Progress` under a different assignee: stop and name that assignee; the task is taken. `In Progress` under the same assignee: the claim already stands; do nothing. Anything other than unassigned `To Do`: not claimable; say why.
3. In a temporary detached worktree cut from `$base`, so the session's own branch stays untouched, make the claim through the CLI, commit only that task file, run the project's store lint, and push `origin HEAD:<integration>`.
4. A rejected push: re-fetch. If the tip moved, another push landed first (a lost race shows as a non-fast-forward or as a remote ref-lock error; a push that landed but lost its reply shows up at step 2 as your own claim): restart at step 1 from the new tip, three attempts at most; never rebase and replay the edit. A fetch failure, a rejection on a tip that did not move, or a spent retry budget means no claim; do not start the work.
5. Remove the temporary worktree, then cut the unit's branch from the new `origin/<integration>` so it carries the claim.

Releasing a claim without finishing (status back to `To Do`, assignee cleared) takes the same path, and only for a task step 2 shows as your own; the move to Done rides the unit's PR as usual (§ 5, *A claimed card's fate*). Where the backlog-only direct path is closed (no store lint, the project forbids it, or the branch refuses direct pushes), step 3 cannot land, so no claim exists: the project names its own claim path in `SYG_TASK_CLAIM_CMD`. When that is set (SessionStart announces it), run `<cmd> <task id>` from the repository instead of steps 1–5: exit 0 is the claim; any other exit is no claim, and its output names the holder when the task is taken.

A session never edits another session's in-progress task body; coordination notes go in the task's own description or the project's session role files. Role files keep each session's handoff and progress; the store keeps the queue.

## 6. Guardrails

- **Stale opt-in check:** If `SYG_TRACKING_SURFACE=backlog-md` is pinned in settings but `backlog/` or `backlog/config.yml` is missing, the opt-in is stale — report the missing store and do not initialize or create one.
- **Commit discipline:** Store changes ride the session's working branch: a filed task or written disposition lands in the same PR as the change that prompted it, or in its own commit on that branch, so it survives the merge. Never commit outside the session's own branch — a claim (§ Claiming across sessions) and the backlog-only direct commit below are the two exceptions — and never leave store changes as uncommitted files that a worktree cleanup or transfer could discard.
- **Backlog-only direct commits:** A commit that touches only `backlog/**` may go straight to the project's integration branch (the branch the project merges work into) without a PR, after the project's store lint passes. The direct path needs both conditions: the project has a store lint to pass, and the branch accepts direct pushes — where the project has no lint, its CLAUDE.md forbids the path, or a technical block (branch protection, push rulesets) closes the branch, the change rides the working branch or PR as usual. A store change made as part of other work still rides that work's branch or PR, and the project wins.
