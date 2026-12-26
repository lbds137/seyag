#!/bin/bash
# PreToolUse hook (matcher: Bash) — blocks a `gh` command that would SUBMIT
# something (a PR, an issue, a comment, a review, an edit, a commented
# close/reopen, or a write via `gh api`) to a repo the owner does not own,
# until the project's
# stance on AI-assisted contributions has been checked. The owner's standing
# rule is to check a project's stance on AI-assisted work before any upstream
# PR, issue or advisory; this hook makes that check structural instead of
# relying on remembering it.
#
# WHAT COUNTS AS A SUBMISSION (after `unwrap_runners` strips assignments and
# runner prefixes so argv[0] is the real program):
#   - `gh pr create`/`gh pr new`, `gh issue create`/`gh issue new`,
#     `gh pr comment`, `gh issue comment`, `gh pr review`, `gh pr edit`,
#     `gh issue edit`;
#   - `gh pr close`/`gh issue close`/`gh pr reopen`/`gh issue reopen` ONLY
#     when given `-c`/`--comment` (separate, `-cVALUE`, `-c=VALUE` or
#     `--comment=VALUE`; posts a comment with the state change); a bare
#     close/reopen is a no-content state change, not a submission, and passes;
#   - `gh api` with an explicit POST/PATCH/PUT (`-X`/`--method`, attached
#     [`-XPOST`, `-X=POST`], `=`-joined or separate, case-insensitive) or an
#     IMPLICIT POST (`-f`/`-F`/`--field`/`--raw-field`/`--input`, in any of
#     their attached [`-ftitle=a`], `=`-joined [`--field=k=v`] or separate
#     forms, present with no explicit method), to an endpoint matching
#     `repos/OWNER/REPO/(issues|pulls|security-advisories|commits/SHA/comments|comments)`
#     followed by nothing, a `/…` path or a `?…` query string (a leading `/`
#     and an `https://api.github.com/` prefix are both optional; `comments/N`
#     is a commit-comment edit).
# WHERE COMMANDS ARE FOUND, in EXECUTION order: the splitter's top-level
# pipelines; a wrapper's string (`bash -c '…'`, `eval "…"`, …) right after
# the pipeline that runs it; a command substitution (`$(…)` or backticks,
# quoted or not: `url="$(gh pr create …)"`, `echo "$(gh …)"`) right before
# the command whose word holds it. Wrapper and substitution commands run in a
# child shell, so their `cd`/`export` don't leak back out. A substitution
# the walk can't place at a command (its text survives into no word, e.g. a
# quoted `"$(gh … --title "x y")"` whose inner quotes bash removes, or one
# nested at MAX_WRAPPER_DEPTH) is judged against EVERY state the text passes
# through (each directory and exported value), blocking if any is non-own.
# FLAG PARSING: which flags take a value word is looked up in a table PER
# (group, subcommand), built from gh 2.101.0's own `--help` output — a short
# flag means different things per subcommand (`pr review -a/-r/-c` are
# booleans, `pr create -a/-r` take values; `-f`/`-F` are `--fill`/
# `--body-file` for `pr create` but field flags for `gh api`). A flag not in
# the table is a boolean. Short flags are read the way gh's flag library
# reads them: `-x value`, `-xvalue`, `-x=value`, and boolean clusters
# (`-dcbye` = `-d -c bye`); long flags as `--flag value` or `--flag=value`.
# `-R`/`--repo` is accepted before or after the subcommand.
# Anything else — a read (`gh pr view`, `gh pr checks`, `gh api` GET, a bare
# `gh pr close`/`gh pr reopen`) — passes.
#
# TARGET RESOLUTION, mirroring how gh itself picks a repo, LOCAL config only
# (no network call is made). For `gh api` (which has no `-R`):
#   1. a LITERAL `repos/OWNER/REPO/` in the endpoint — wins even over GH_REPO,
#      since gh only consults GH_REPO for an `{owner}`/`{repo}` placeholder;
#   2. else GH_REPO (see below), or else the effective directory's git
#      remotes (below), fills each placeholder; a literal part stays, so
#      `repos/other/{repo}/…` judges owner `other` (shown as `other/{repo}`
#      when nothing names the repo).
# For `pr`/`issue` commands, TWO kinds of target can coexist and are BOTH
# judged (block if either is non-own): an EXPLICIT target (`-R`/`--repo` on
# this gh invocation, the last one winning, else GH_REPO) and a URL target
# (every operand of a `comment`/`review`/`edit`/`close -c`/`reopen -c`
# command is scanned, not just one position, for an
# `http(s)://[www.]github.com/OWNER/REPO/(pull|issues)/N` link, host in any
# case). Neither present → the effective directory's git remotes.
# An explicit value parses in every form gh accepts: `OWNER/REPO`,
# `HOST/OWNER/REPO`, a `https://`/`ssh://` URL, scp `git@host:o/r(.git)`. gh
# never consults the remotes once one is given, so a value holding `$` or a
# backtick resolves only through a name the command writes exactly once, by a
# literal assignment or a literal for-list item, with no eval/source/trap/
# function/nested shell anywhere (name_trust in the check module); anything
# else is an UNVERIFIABLE target: it blocks, never bypassable, with a line telling
# the agent to pass the literal owner/repo. An empty value (`-R ""`) is unset,
# as in gh.
#
# EXPORTED STATE, tracked through the command text in execution order:
# `export V=x`, `declare -x`/`typeset -x V=x` set; `unset [-v] V`,
# `export -n V`, `declare +x V` clear. For GH_REPO, GIT_DIR and GIT_WORK_TREE,
# a `V=VALUE` assignment in THIS gh command's own prefix (the words
# `unwrap_runners` stripped off the front, so `env V=x gh …` counts too)
# beats the exported value. GIT_DIR/GIT_WORK_TREE point the remote reading at
# that repo (`git --git-dir=… --work-tree=…`); a `$`/backtick value is
# ignored (the directory's own repo is read).
#
# EFFECTIVE DIRECTORY for git-remote resolution: starts at the payload cwd;
# `lib/shell_state.py`'s `walk` carries a list of possible states ("worlds",
# capped at `MAX_WORLDS = 64`), updating each on `cd`/`pushd`/`popd`,
# COMPOUNDING (a relative target resolves against the world's current
# directory, so `cd a && cd b` lands in `a/b`). Read the way bash does:
# options `-P`/`-L`/`-e`/`-@` and `--` before the target, `builtin cd`/
# `command cd`, bare `cd` → `$HOME`, `cd -` → the previous directory,
# `~+`/`~-` → PWD/OLDPWD, `$(pwd)`/`` `pwd` `` (staying at PWD, or joining a
# `/…` suffix) and `$(git rev-parse --show-toplevel)` (and its backtick/unquoted
# forms, resolved via `git rev-parse --show-toplevel` when the cwd exists),
# `$NAME`/`${NAME}` expanded from `PWD`, `OLDPWD`, tracked variables (`VAR=val`
# and `export`/`declare`/`typeset`/`local`/`readonly` update them; `unset`,
# `read`, `mapfile`/`readarray`, `printf -v`, `getopts`, `+=` and
# `$`/backtick/glob values mask the environment) and `os.environ` (the hook
# process's: the session's, as the hook was started, not the live shell's),
# `pushd DIR` (cd, pushing the old one), bare `pushd` (swap), `popd` (pop
# back); an invalid
# option, two operands, bare `cd` with HOME unset or `~-` with no OLDPWD is
# bash's own error and changes nothing (a failed `pushd` pushes nothing). Conditional
# (`&&`/`||`), background (`&`), pipeline and compound (`if`/`while`/`until`/
# `for`/`case`, `(…)`, `{ … }`) branches, as well as a move whose target is
# uncertain (unresolvable or not an existing directory), keep both paths. An
# unresolvable form resets that world's effective directory to the payload
# cwd: a `$` form that doesn't expand, a backtick or a glob char, `~user`
# (unless a literal directory of that name exists in the cwd), `~N`, `cd -`
# with no earlier directory, `popd`/bare `pushd` on a stack this text didn't
# build, and `pushd`/`popd` `-n`/`+N`/`-N`.
#
# REMOTES: for each remote of the effective directory, `git remote get-url`
# (so a `url.<base>.insteadOf` rewrite is honored) is parsed for its host and
# owner/repo: userinfo (`user[:pass]@`) is stripped, the host is lowercased
# and a leading `www.`/`ssh.` is stripped, `http://`/`https://`/`ssh://`
# (with an optional port, e.g. `ssh://git@ssh.github.com:443/o/r.git`) and
# bare `git@host:o/r` (scp syntax) are all accepted, and any host CONTAINING
# "github" is a candidate (covers a personal ssh alias like
# `git@github.com-work:o/r.git`). Only candidates are judged; a non-GitHub
# remote is ignored outright. `remote.<name>.gh-resolved` (what
# `gh repo set-default` writes) set to `base` makes that remote's own
# owner/repo the sole target; set to a literal `owner/repo` string, it names
# a DIFFERENT sole target directly (rare, but that's what the field means).
# One or more `gh-resolved` hits always win over the plain candidate list.
# Not a repo, or no GitHub candidates → no targets → allow. A remote URL is
# parsed for its owner/repo only — never printed, logged or echoed (it can
# carry a token in its userinfo).
#
# OWN OWNERS: the `user:` value under the `github.com:` host in
# `${GH_CONFIG_DIR:-$HOME/.config/gh}/hosts.yml` (read with a line scan — the
# file also holds a token, only that one field is ever read), UNIONED with
# `SYG_OWN_OWNERS` (whitespace/comma-separated,
# case-insensitive) when
# it parses to at least one name; a value that parses to nothing (e.g. a bare
# `,`) is the same as leaving it unset. Neither source yields a name →
# allow (fail-open: can't judge).
#
# Blocks (exit 2) when any resolved target's owner is not an own owner
# (case-insensitive; the blocked-repo display keeps the original case).
#
# BYPASS: `SYG_UPSTREAM_CHECKED=<owner/repo>`, read ONLY from the SAME
# gh command's own prefix as GH_REPO above (never from elsewhere in the
# command text — a quoted mention, an unrelated command's prefix, or a
# heredoc body cannot bypass). A repeated assignment on the same gh command
# (`SYG_UPSTREAM_CHECKED=a/b SYG_UPSTREAM_CHECKED=c/d gh …`) is read
# as a SET, not just bash's own last-one-wins value, so two different
# non-own targets on one gh command can each get their own bypass. Passes
# only when every non-own target of THAT gh command is covered (case-
# insensitive).
#
# --check PREFLIGHT: `upstream-submission-guard.sh --check [<owner/repo>]`
# judges a target with no hook payload and exits — for wrapper bins, whose
# command text carries no `gh` token, so the PreToolUse path never sees their
# publish. Stdout is ONE machine-greppable line: `PASS` (exit 0; every
# target's owner is an own owner), `BLOCK <owner/repo>[,…]` (exit 1; stderr
# carries the stance guidance and a `Preflight:` hint, and NO bypass
# guidance — `SYG_UPSTREAM_CHECKED` does not apply; the verdict is raw) or
# `UNKNOWN <reason>` (exit 1; no own-owner basis, an unparsable target, or
# nothing resolvable — fail-closed on purpose, where the hook below fails
# open). Unlike hook mode it honors the caller's inherited `GH_REPO` env
# (else cwd remotes): that env is what the later `gh` publish runs in.
#
# KNOWN GAPS (accepted, not fixed here):
#   - `gh api graphql` mutations are not inspected (its writes are inside the
#     GraphQL query body, not the HTTP method).
#   - a `GH_REPO` exported by an EARLIER Bash tool call, in a persistent
#     shell, is invisible — only an export within the SAME command text is
#     tracked.
#   - a subshell's cd is kept alongside the outer directory: `(cd fork); gh …`
#     and a pipeline stage `cd fork | cat` keep both the moved state and the
#     entry state as conservative over-blocks (`"$(…)"` and `$(…)` are scoped);
#     forking stops after `MAX_WORLDS = 64` states.
#   - state the same command text changes outside the shell: `git remote
#     add`/`set-url`, `gh repo set-default`, a `cd` into a clone the text
#     creates (`gh repo fork --clone && cd x`) — remotes are read as they are
#     before the command runs.
#   - a URL operand held in a variable (`gh pr comment "$u"`), a program name
#     built at run time (`$(which gh)`), gh aliases, a wrapper nested past
#     MAX_WRAPPER_DEPTH (a substitution there is still judged; see WHERE
#     COMMANDS ARE FOUND).
#   - `env -C DIR` and `sudo -D DIR` change the directory a wrapped command
#     runs in; this hook does not read either.
#   - a `cd` target that isn't a single literal word after `$NAME`/`${NAME}`
#     expansion (`$(...)`, a backtick, `${x:-y}`, `$1`, an unset or dynamic
#     variable, a glob, `~user` unless a literal directory of that name
#     exists in the cwd, `~N`, other than the `$(pwd)` and top-level forms)
#     is unresolvable; see EFFECTIVE DIRECTORY above.
#   - an unquoted empty expansion that vanishes from `cd`'s words (`cd $UNSET ../x`)
#     is read as two arguments, so nothing moves.
#   - operands fed on stdin or by `xargs` (`echo URL | xargs gh pr comment
#     -b hi`) aren't seen: with no visible URL or `-R`, the local remotes
#     decide the target.
#   - a heredoc BODY is data (the splitter's convention): substitutions are
#     scanned in the body-stripped text, so a script written to disk through
#     `cat > f <<'EOF'` or a PR body mentioning `$(gh …)` passes. An
#     UNQUOTED-delimiter body (`<<EOF`) is the exception: bash runs its
#     `$( )` spans, and those are scanned like any other span. A body a shell reads as its script
#     (`cat <<'EOF' | bash`, `bash <<'EOF'`) is scanned in full.
#   - OVER-BLOCK: when the text also holds a shell word (`bash`, `sh`, …),
#     `eval` or a heredoc, the splitter extracts substitutions from
#     single-quoted text too, so `echo '$(gh pr create -R other/x)'; bash -c
#     true` blocks.
#   - a substitution the walk can't place at a command (see WHERE COMMANDS
#     ARE FOUND) is judged against every state the text visits, so a later
#     `cd` into a fork can over-block it.
#
# FAIL-OPEN: no jq/python3, unparsable JSON or command, an internal python
# error, or no own-owner information → exit 0 (allow). A command with
# no WORD-BOUNDED `gh` mention skips straight past a cheap bash prefilter
# without spawning python — the sub-100ms path for the overwhelming majority
# of commands ("night", "high" and similar words that merely CONTAIN the
# letters g-h do not spawn python; `/usr/bin/gh` still does).
#
# Fixture check: run hooks/upstream-submission-guard.probe.sh after ANY edit
# to this hook.
#
# TASK-438 port: everything past the bash fast-path prefilters below — the
# gh argument parse, the submission shapes, the target resolution, the
# shell-state walk and the block banner — lives in
# lib/checks/upstream-submission-guard.py. This wrapper execs it (via
# lib/cli_runner.py) with the raw payload; the module reads its own fields
# with the jq-parity helpers in lib/json_fields.py and keeps the git reads
# (remote URLs) inside lib/upstream_guard_lib.py as before. The `--check`
# preflight keeps its bash-side argv validation, verdict decoding and
# banners here; its judgment moved to the module's `__main__` handler, which
# this wrapper execs directly (no payload, stdin left unread).

set -uo pipefail

# --check preflight mode (see the header's --check paragraph): judged with no
# hook payload, BEFORE the jq/python3 checks and INPUT=$(cat) — a wrapper's
# stdin is not the hook payload and must be left unread. Exit codes: 0 PASS,
# 1 BLOCK/UNKNOWN/usage.
if [ "${1:-}" = "--check" ]; then
  if [ "$#" -gt 2 ]; then
    printf 'Usage: upstream-submission-guard.sh --check [<owner/repo>]\n' >&2
    exit 1
  fi
  HOOK_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
  # TASK-531: print the preflight as a non-absolute path — a copied command
  # carrying the absolute home path can trip private-term guards.
  CK_SELF=${BASH_SOURCE[0]}
  if [ "${CK_SELF#"$PWD"/}" != "$CK_SELF" ]; then
    CK_SELF=${CK_SELF#"$PWD"/}
  elif [ -n "${HOME:-}" ] && [ "${CK_SELF#"$HOME"/}" != "$CK_SELF" ]; then
    # The -n guard: with HOME unset the `#"$HOME"/` expansion would trip set -u.
    CK_SELF="~${CK_SELF#"$HOME"}"
  else
    CK_REAL=$(realpath --relative-to="$PWD" "$CK_SELF" 2>/dev/null) || CK_REAL=$CK_SELF
    CK_SELF=$CK_REAL
  fi
  CK_VERDICT=$(python3 -I "${SYG_PY_CACHE_ARG:--B}" \
    "$HOOK_DIR/lib/checks/upstream-submission-guard.py" --check "${2:-}" 2>/dev/null)
  # Defense in depth: the stdout contract is ONE control-char-free line.
  # A verdict carrying any control character (NUL cannot survive command
  # substitution; CR/LF/tab/0x01-0x1f/0x7f checked here) is blanked so the
  # internal-error path below emits the only stdout, whatever python did.
  if [[ "$CK_VERDICT" = *[$'\x01'-$'\x1f\x7f']* ]]; then
    CK_VERDICT=""
  fi
  # Any rc with an unrecognized or empty verdict is an internal error:
  # fail-closed, and never leak a python traceback (stderr was discarded).
  case "$CK_VERDICT" in
    PASS)
      printf '%s\n' "$CK_VERDICT"
      exit 0
      ;;
    BLOCK\ *)
      printf '%s\n' "$CK_VERDICT"
      {
        cat <<EOF
UPSTREAM SUBMISSION GUARD --check — $CK_VERDICT
Before anything goes upstream, check the project's stance on AI-assisted work:
  grep CONTRIBUTING*, README*, CODE_OF_CONDUCT* (and .github/ copies) for
  AI|LLM|machine-generated|Copilot|ChatGPT, and search its issues and
  discussions for "AI".
- Hostile to AI contributions: don't submit. Tell the owner it was skipped
  and why. Never suggest the owner reword or re-file it as their own work.
  A private critical-security report is the ONLY upstream contact: do not
  park "upstreamable later" deferred items — rule them out citing the stance.
- A security vulnerability is the exception: draft a PRIVATE report, openly
  labelled as AI-found, and bring it to the owner to decide and approve.
- Filing an approved draft: once the owner has approved a specific draft, the
  agent may file that exact draft for them (e.g. via a browser tool); filing
  replaces only the click, never the approval.
EOF
        printf 'Preflight: bash %s --check [<owner/repo>] before composing the publish command.\n' "$CK_SELF"
      } >&2
      exit 1
      ;;
    UNKNOWN\ *)
      printf '%s\n' "$CK_VERDICT"
      exit 1
      ;;
    *)
      echo "UNKNOWN internal error: the preflight could not run"
      exit 1
      ;;
  esac
fi

command -v jq >/dev/null 2>&1 || exit 0
command -v python3 >/dev/null 2>&1 || exit 0

INPUT=$(cat)
TOOL_NAME=$(jq -r '.tool_name // empty' <<<"$INPUT" 2>/dev/null || echo "")
[ "$TOOL_NAME" != "Bash" ] && exit 0

CMD=$(jq -r '.tool_input.command // empty' <<<"$INPUT" 2>/dev/null || echo "")
[ -z "$CMD" ] && exit 0

# Cheap prefilter: only a command with a WORD-BOUNDED "gh" mention can be a
# submission (a run of alnum/`_`/`.`/`-` on either side means it's part of a
# longer word: "night", "high", "highlight" never match; "/usr/bin/gh",
# "gh", "; gh " do). Loose about which boundary chars count on purpose —
# python decides the real structure; this only saves the python spawn for
# the overwhelming majority of commands that never mention gh.
if ! [[ "$CMD" =~ (^|[^[:alnum:]_.-])gh([^[:alnum:]_-]|$) ]]; then
  exit 0
fi

HOOK_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
exec python3 -I "${SYG_PY_CACHE_ARG:--B}" "$HOOK_DIR/lib/cli_runner.py" checks/upstream-submission-guard <<<"$INPUT"
