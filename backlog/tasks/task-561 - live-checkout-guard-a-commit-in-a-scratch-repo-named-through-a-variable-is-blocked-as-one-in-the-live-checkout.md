---
id: TASK-561
title: >-
  live-checkout-guard: a commit in a scratch repo named through a variable is
  blocked as one in the live checkout
status: Done
assignee: []
created_date: '2026-12-23T13:18:00Z'
updated_date: '2026-12-29T22:00:00Z'
labels:
  - guard
dependencies: []
priority: low
ordinal: 561000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
With the session cwd in the live checkout, a command that makes a scratch repo and commits there through a variable is blocked with "git commit in live checkout". Seen twice on 2026-12-23: `R=$(mktemp -d $B/gr.XXXX); git init -q $R; git -C $R ... commit`, and `S=/tmp/...; cd $S/gr && git init -q r && git -C r ... commit`.

Inferred, not checked in the code: the guard cannot resolve the folder and falls back to the cwd. Failing closed is right when the target is unknown, so the fix is to resolve the plain cases (a variable assigned one literal in the same command; a value from mktemp -d, which is never the live checkout), not to let unknown targets through.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 Both commands above pass from a cwd in the live checkout
- [x] #2 A commit whose folder cannot be resolved is still blocked there
<!-- AC:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
2026-12-27: also seen with no variable: one command doing git init on a literal scratch path and then git -C <that path> commit is blocked (likely because the repo does not exist when the hook judges it; not checked in code). Splitting init into its own call passes.

2026-12-29: built. `lib/live_checkout.py` resolves two cases to a new repository: a `$NAME` assigned once from `mktemp -d` (parent outside every live root, NAME written nowhere else in the command), and a path an earlier `git init` in the same command creates outside every live root. Unknown targets still fall back to the cwd and block (a reassigned or read-into variable, a relative or cwd-rooted template, `-p` into a live root, a different unknown path). Not covered, so still blocked: backtick-style `NAME=`mktemp -d``, `cd $NAME`, and `mkdir -p X && cd X` before the commit (the cd target does not exist when the hook judges it).

After review of the PR (round 1): the mktemp binding is now trusted only in a flat command (leading position, no scope or text-running word, no rebinding, base directory exists, TMPDIR not written in the command, only exact mktemp options); git init counts only for a path that does not exist yet (and not in declared-repos mode).

Round 2 (review of the PR): a lone `&` or `|` after the assignment, mktemp forms that fail at run time (too few X, a directory template under -t/-p/--tmpdir, two templates, `-pd`, an unwritable base) and `git init --separate-git-dir` no longer count as scratch. Residual, not covered: a mktemp that fails for a reason the hook cannot see (disk full) leaves the name empty and a later `git -C "$R"` runs in the cwd.

Update (round 3): the quote, comment and heredoc masking now uses the shared lexer view, so an apostrophe cannot hide a word; brace-expanded and quoted-tilde templates stay blocked. Not covered: the hook reads TMPDIR from its own environment, which can differ from the one the command runs in; and a link made earlier in the same command (ln -s or mv) onto a path that is then initialised is recorded as a new repo. Round 4: a quoted, escaped or `$`-started command word after the assignment turns the binding off; `;.` and a quoted tilde base are handled; a literal PATH prefix is not accepted.

Round 5 (review of the PR): the unsafe-word text gate is no longer the only guard. After a mktemp binding, every later command is judged on the argv the walk produces (quotes and escapes already removed): only git, mktemp, echo, cd, pwd, true, false, test and ls keep the binding, anything else drops it. The literal prefix before the assignment may not set PATH, LD_*, BASH_ENV, ENV, IFS or TMPDIR.

Round 6 (review of the PR): shell-managed names (PWD, OLDPWD, RANDOM, UID, HOME, BASH*, and the like) are never bound, since cd or the shell itself rewrites them. Not covered, so still blocked: an ordinary helper command (mkdir, cat, touch) between the binding and the commit drops it; a follow-up could keep external programs safe and deny only builtins.

Round 7 (review of the PR, per the engineering call to stop extending name lists): a name is bound only if it has a lowercase letter, so every special name the shell sets or computes itself (all upper case, or `_`) is refused; the deny-lists for the bound name and for prefix assignments are gone. Any other upper-case name stays blocked, which is a deliberate cost.
<!-- SECTION:NOTES:END -->
