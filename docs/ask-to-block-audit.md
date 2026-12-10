# Ask-to-block audit

Every hook under `plugins/seyag/hooks/` that emits `permissionDecision: "ask"`,
with a verdict per ask: `could-switch-to-block` (the session has a mechanical
safe route it could follow itself; named in one line) or `must-stay-ask`
(genuine owner judgment). Found by grep over the hooks and their judge libs:
the emitters are `discard-guard.sh` (via `hooks/lib/discard.py`) and
`force-push-guard.sh` (via `hooks/lib/force_push.py`). `run.sh` only forwards a
child guard's ask and `lib/agy_adapter.py` only re-shapes one for another
harness; neither decides anything. Audit only — no guard's behavior changed in
the unit that filed this. The switch decision itself is made after this PR.

| Hook | What it asks about | Verdict | Route / reason |
|---|---|---|---|
| `discard-guard.sh` | A path-scoped `git checkout <ref> -- <paths>` / `git restore` where a named path is dirty, staged or untracked (a clean named path passes silently since TASK-395) | could-switch-to-block | Commit or snapshot (stash) the named paths first, then retry the checkout/restore; both steps are mechanical and the retry is then a silent pass |
| `discard-guard.sh` | A `reset --hard`/`--merge`, a working-tree `clean`, a forced/patch/ours/theirs checkout, or a `switch --discard-changes` that would discard uncommitted work | must-stay-ask | Only the owner knows whether the work about to be destroyed is wanted; no mechanical route can decide that or make the destruction reversible |
| `discard-guard.sh` | The delegation step-0 heal failing (the judged reset names a dirty, wrong-branch or non-linked tree) | could-switch-to-block | Commit or snapshot the tree's changes first, then rerun the step-0 block; the block's own checks then pass or stop on their own |
| `force-push-guard.sh` | A hand-typed `git push` that forces (`-f`, `--force`, a bare `--force-with-lease`, or a `+refspec`) to a branch the owner has not allow-listed | could-switch-to-block | Push a backup ref of the remote branch first (e.g. `refs/force-push-backup/<branch>-<sha>`), then force-push with `--force-with-lease=<ref>:<sha>`; the rewrite becomes recoverable and the lease pins it. Note: the guard's WHY cites the owner's standing ask-before-force-push rule — switching needs that rule consciously superseded, an owner call |
