# Ask-to-block audit

Every hook under `plugins/seyag/hooks/` that emits `permissionDecision: "ask"`,
with a verdict per ask: `could-switch-to-block` (the session has a mechanical
safe route it could follow itself; named in one line) or `must-stay-ask`
(genuine owner judgment). Found by grep over the hooks and their judge libs:
the emitters are `discard-guard.sh` (via `hooks/lib/discard.py`) and
`force-push-guard.sh` (via `hooks/lib/force_push.py`). `run.sh` only forwards a
child guard's ask and `lib/agy_adapter.py` only re-shapes one for another
harness; neither decides anything. As of TASK-402 (owner decision 2026-12-10)
the switch is applied: rows 1 and 3 switched to `deny`; row 2 stays ask (its
verdict row unchanged); row 4 stays ask pending conscious supersession of the
ask-before-force-push rule.

| Hook | What it asks about | Verdict | Route / reason |
|---|---|---|---|
| `discard-guard.sh` | A path-scoped `git checkout <ref> -- <paths>` / `git restore` where a named path is dirty, staged or untracked (a clean named path passes silently since TASK-395) | switched-to-deny (TASK-402) | Commit or snapshot (stash) the named paths first, then retry the checkout/restore; both steps are mechanical and the retry is then a silent pass — a session hitting the deny does this itself |
| `discard-guard.sh` | A `reset --hard`/`--merge`, a working-tree `clean`, a forced/patch/ours/theirs checkout, or a `switch --discard-changes` that would discard uncommitted work | must-stay-ask | Only the owner knows whether the work about to be destroyed is wanted; no mechanical route can decide that or make the destruction reversible |
| `discard-guard.sh` | The delegation step-0 heal failing — the deny names the failing tree condition in a `Cause: ` sentence (WT path resolving to no repo, another repo's tree, the main tree, an unreadable or non-matching branch incl. a detached HEAD, a dirty tree, or skip-worktree/assume-unchanged files porcelain cannot report); a judged reset whose effective tree is neither the validated WT path nor the payload cwd still asks | switched-to-deny (TASK-402; the cause sentences, the blind-tag check and the tree join folded 2026-12-12: TASK-395-r2, #680-final, #682, #680-round-5) | Commit or snapshot the tree's changes first, then rerun the step-0 block; the block's own checks then pass or stop on their own — a session hitting the deny does this itself |
| `force-push-guard.sh` | A hand-typed `git push` that forces (`-f`, `--force`, a bare `--force-with-lease`, or a `+refspec`) to a branch the owner has not allow-listed | could-switch-to-block | Push a backup ref of the remote branch first (e.g. `refs/force-push-backup/<branch>-<sha>`), then force-push with `--force-with-lease=<ref>:<sha>`; the rewrite becomes recoverable and the lease pins it. Note: the guard's WHY cites the owner's standing ask-before-force-push rule — switching needs that rule consciously superseded, an owner call |
