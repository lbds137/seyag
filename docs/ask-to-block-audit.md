# Ask-to-block audit

Every hook under `plugins/seyag/hooks/` that emits `permissionDecision: "ask"`,
with a verdict per ask: `could-switch-to-block` (the session has a mechanical
safe route it could follow itself; named in one line) or `must-stay-ask`
(genuine owner judgment). Found by grep over the hooks and their judge libs:
the emitters are `discard-guard.sh` (via `hooks/lib/discard.py`),
`force-push-guard.sh` (via `hooks/lib/force_push.py`) and `command-rules-guard.sh` (via `hooks/lib/checks/command-rules-guard.py`). `run.sh` only forwards a
child guard's ask; `lib/agy_adapter.py` re-shapes one for another harness, and
under agy it turns an ask into a deny unless `SYG_AGY_ASK=ask`. As of TASK-402 (owner decision 2026-12-10)
the switch is applied: rows 1 and 3 switched to `deny`; row 2 stays ask (its
verdict row unchanged); row 4 stays ask pending conscious supersession of the
ask-before-force-push rule.

| Hook | What it asks about | Verdict | Route / reason |
|---|---|---|---|
| `discard-guard.sh` | A path-scoped `git checkout <ref> -- <paths>` / `git restore` where a named path is dirty, staged, untracked, or (for a non-HEAD/index source) sits beneath a non-directory entry in the worktree (a clean named path passes silently since TASK-395) | switched-to-deny (TASK-402; non-dir ancestor TASK-638) | Commit or snapshot (stash) the named paths (or move/rename the non-directory ancestor) first, then retry the checkout/restore; both steps are mechanical and the retry is then a silent pass — a session hitting the deny does this itself |
| `discard-guard.sh` | A `reset --hard`/`--merge`, a working-tree `clean`, a forced/patch/ours/theirs checkout, or a `switch --discard-changes` that would discard uncommitted work | must-stay-ask | Only the owner knows whether the work about to be destroyed is wanted; no mechanical route can decide that or make the destruction reversible |
| `discard-guard.sh` | The delegation step-0 heal failing — the deny names the failing tree condition in a `Cause: ` sentence (WT path resolving to no repo, another repo's tree, the main tree, an unreadable or non-matching branch incl. a detached HEAD, a dirty tree, skip-worktree/assume-unchanged files that differ from git's copy or could not be compared with it, or a target ref whose tree would overwrite an ignored file or directory on disk, which plain `git status` cannot report); a judged reset whose effective tree is neither the validated WT path nor the payload cwd still asks | switched-to-deny (TASK-402; the cause sentences, the blind-tag check and the tree join folded 2026-12-12: TASK-395-r2, #680-final, #682, #680-round-5; target-tree ignored collision TASK-638) | Commit or snapshot the tree's changes (or move/save the colliding ignored entry) first, then rerun the step-0 self-heal command; the self-heal's own checks then pass or stop on their own — a session hitting the deny does this itself (the matcher allows the shipped joined fence or the bare heal command; anything not shaped exactly like a shipped form asks) |
| `force-push-guard.sh` | A hand-typed `git push` that forces (`-f`, `--force`, a bare `--force-with-lease`, or a `+refspec`) to a branch the owner has not allow-listed | could-switch-to-block | Push a backup ref of the remote branch first (e.g. `refs/force-push-backup/<branch>-<sha>`), then force-push with `--force-with-lease=<ref>:<sha>`; the rewrite becomes recoverable and the lease pins it. Note: the guard's WHY cites the owner's standing ask-before-force-push rule — switching needs that rule consciously superseded, an owner call |
| `command-rules-guard.sh` | A command that matches an `ask` rule the user wrote in their own command-rules file (`SYG_COMMAND_RULES_FILE`) | must-stay-ask | The user chose `ask` for that pattern, so the verdict is theirs; no mechanical route can stand in for it, and the guard's text says so |

## discard-guard after TASK-402

What the hook does now, per form (TASK-395; pinned by `discard-guard.probe.sh`):

- **Path-scoped `checkout <ref> -- <paths>` / `restore`, clean named paths:** silent pass. Nothing under the named paths differs from HEAD or the index, so the command changes no work.
- **Path-scoped, a named path dirty or staged:** deny. The deny's reason carries a second line, `route: commit or snapshot the named paths first, then retry`; the retry is then a silent pass.
- **Path-scoped, a named path git hides from porcelain:** a path-scoped checkout/restore of a named path tagged skip-worktree or assume-unchanged (the `S` or lowercase tags of `git ls-files -v`) denies even when porcelain is clean if the file differs from git's copy (content, type or executable bit) or cannot be compared with it, because the command would overwrite changes git does not report. A hidden file identical to git's copy passes (TASK-434), and one absent from disk (a sparse-checkout entry outside the cone) does not count: nothing local can be lost. The comparison reads raw bytes and runs no git filters, so an unchanged file that a filter or line-ending conversion rewrites on checkout still denies (fails safe). A repo with `core.ignoreStat=true` gets assume-unchanged tags on touched files; step-0 heals and path-scoped checkout/restore deny there only for the files that differ or cannot be compared.
- **Path-scoped, only untracked (or, for a ref source, only ignored) named paths:** deny with the plain reason and no route line. There is nothing to commit or snapshot; the over-deny is a known low, parked with the owner.
- **Path-scoped ref source with a non-directory ancestor (TASK-638):** deny even when path status is empty if a proper ancestor inside the worktree (or the path itself when written with trailing `/`, `/.`, or `/..`, respecting `:/`, `:(top)`, and signature-less `:` short magic such as `:p/q` / `:./p/q`) exists on disk as a non-directory (regular file, symlink including a symlink to a directory, FIFO, etc.). The reason carries `Cause: an ancestor of a named path exists in the worktree and is not a directory, so checking it out from another ref would replace that local entry.` Unsupported pathspec magic such as `:(icase)` fails closed to an ask; a clean tracked non-directory ancestor also denies (fail-safe over-deny alongside the ignored-file over-deny).
- **Plain branch checkout (`git checkout <branch>`, `checkout -b`):** silent pass by design. It moves HEAD; it does not discard paths. The forced form (`checkout -f <branch>`) still asks.
- **Delegation step-0 block:** silent pass when the `WT=` tree is a clean linked worktree on a branch matching `SYG_WORKTREE_BRANCH_RE` and the reset target does not overwrite an ignored file or directory on disk; deny otherwise, and each deny names its cause: a dirty tree, porcelain-blind files that differ from git's copy or could not be compared with it, a target ref whose tree would overwrite an ignored file or directory (`Cause: resetting to '<target>' would overwrite an ignored file or directory in the WT tree (git status without --ignored cannot report it).`), a branch mismatch or detached HEAD, a different repository, or an unresolvable WT path. An unknown reset target ref fails closed to an ask; a stale ref in a fetch-then-reset chain is judged against the hook-time tree. Anything appended after the step-0 block (e.g. `; cd "$WT" && make test`) drops the step-0 allowance, so expect an ask there.

### The live-stop class and its cause

Sessions running the delegation step-0 block were stopped by the deny. One
stop (2026-12-11, 23:20 local) was verified at runtime: the block ran verbatim
with every allowance condition holding except one — the unit worktree's
`git status --porcelain --untracked-files=all` was non-empty (one entry). The
tree was dirty, so the self-heal's reset was unreachable even without the guard.
The deny was correct, but its reason did not say why. The first line of the
reason now ends with the cause sentence `Cause: the WT tree is dirty (git status --porcelain --untracked-files=all is non-empty).`,
and a second line carries the route:

`route: commit or clean the unit worktree (N path(s) dirty), then rerun the step-0 self-heal command (the second step-0 command) - the self-heal's reset is unreachable while the tree is dirty`

The `N` is the hook-time entry count. The trailing clause (`- the self-heal's reset
is unreachable while the tree is dirty`) appears only when the judged text
still carries the self-heal's own clean check ahead of its reset.

Four earlier stops the same day (16:28 to 19:03) had a different cause,
reconstructed from the worktree reflog rather than observed at runtime: the
worktree's branch name fell outside the configured `SYG_WORKTREE_BRANCH_RE`
pattern, and the block's own branch check would have stopped it too. Those
denies now name the cause on the first line (`Cause: the WT tree's branch '<b>' does not match SYG_WORKTREE_BRANCH_RE.`) and carry no route line. Route: a project whose unit branches are named
differently sets its own pattern through `SYG_WORKTREE_BRANCH_RE`.

### Notes for anyone replaying or switching the guard off

- **`SYG_DISABLE=discard` written inside the command does not reach the hook.**
  An inline assignment (`SYG_DISABLE=discard REQ=... && ...`) is part of the
  command text; it sets the variable for that one command only. The hook is
  spawned by the harness and reads the session's environment, so the guard
  still judges the command.
- **A replay is judged against the trees as they are now.**
  `tests/replay-hook.sh` re-runs recorded commands through the hook, and the
  step-0 verdict depends on the named worktree's current state. A run that
  passed live replays as denied once its worktree has been removed (the `WT=`
  path no longer resolves) or has grown dirty since. A replay deny is evidence
  about today's tree, not about the live verdict.
