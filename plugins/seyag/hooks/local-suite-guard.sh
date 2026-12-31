#!/bin/bash
# PreToolUse:Bash hook (seyag plugin): refuse to run the full test suite on
# the local machine in a repo that adopted cloud-first tests. The presence of
# .claude/cloud/suite.md above the runner's repo root MEANS the repo adopted
# cloud-first — full local runs are refused; the marker is the only
# configuration. The ruling it enforces is the
# adopter's: once a repo's suite is cloud-green, full suites and gate runs go
# through the repo's cloud entry point (see .claude/cloud/suite.md; a green
# run there becomes the push-gate stamp), and the local machine stops loading
# for nothing. Single probes stay local by design, and a cloud VM session is
# exempt (CLAUDE_CODE_REMOTE=true, Claude Code's cloud-session environment
# variable): the ruling bans LOCAL suite loading, so the cloud VM's own suite
# launch must not block itself.
#
# WHAT IT BLOCKS (exit 2, message on stderr), per command:
#   - the suite runner with no probe-name arguments — the full suite. The
#     runner word is matched as `tests/run` (any spelling that ends in a
#     runner path: `./tests/run`, `<abs>/tests/run`), behind VAR=val
#     assignments or runner prefixes (env, nice, sudo, timeout, xargs — lib
#     unwrap_runners), behind a file-form shell (`bash tests/run`; option
#     words skipped, `-c` strings the walker judges itself), in any chain or
#     pipeline position. Redirections are stripped before judging, so
#     `tests/run >/tmp/out` is the full suite, not a probe named /tmp/out.
#     Adoption is judged on the RUNNER's repo root — the runner word is
#     resolved against the command's effective cwd and the marker is looked
#     up above that — so `/other/repo/tests/run` from inside an adopted repo
#     is allowed and an absolute runner path from outside it is not.
#   - a job-runner `run` payload (`<wrapper> run NAME -- tests/run …`),
#     judged with the same full-vs-named rule: the payload's own runner word
#     resolves the repo root adoption is judged on (not the session cwd), a
#     single named probe through the wrapper stays ALLOWED, and a full run
#     blocks. A runner mention inside a payload can OVER-BLOCK, and the
#     bypass covers it: a runner word at any payload position, even as an
#     argument to another command (`run j -- echo tests/run` — the runner
#     word reads as the payload's runner with nothing named after it), and
#     a runner inside one payload word (a `bash -c` string the lexer
#     cannot open) gets the same full-vs-named rule on its whitespace
#     tokens — shell operators cut the segments, redirections are
#     stripped — judged as text against the wrapper's own cwd.
#     Wrappers: `long-job` by default — seyag's own job runner — plus the
#     basename of SYG_LONG_JOB_CMD's first word (the alias lossy-pipe-guard
#     and long-job-chain-guard already refuse); extend with
#     SYG_LOCAL_SUITE_JOB_WRAPPERS (project scope for a repo's runner).
#   - a shard/selection or probe-name word the hook cannot expand from the
#     walk state (`--shard $s` with s unbound or set by a command
#     substitution), a positional (`$1`), a name bash sets itself (`$RANDOM`
#     and friends), or any `$` word once a nameref disabled expansion: judged
#     as the full suite, fail closed.
#
# ALLOWED: the runner WITH probe names or globs (`tests/run probe-a`,
# `tests/run 'probe-*'`) — the local single-probe canary; a SUBSET selection —
# a known selector flag (`--class`, `--shard`, `--only`, `--filter`, `--grep`,
# `--for-diff`, plus a repo's own selection flags named by
# SYG_LOCAL_SUITE_SELECTION_FLAGS; `--shard I/1` is the exception — one shard
# of one, leading zeros included: N == 1 selects the whole suite and reads as
# a full run, while I/N with N > 1 is a slice) or a no-op flag
# (`-h`, `--help`, `--dry-run`, `--list`, `--version`);
# value-taking non-selectors (`-j 4`, `--durations-out FILE`) are consumed and leave
# the run full; an informational mention (`type`/`which`, or
# `command`/`builtin` reporting with `-v`/`-V` — otherwise they run what
# follows and are judged); a syntax check, which runs nothing (a file-form
# shell with noexec set before the script: `bash -n tests/run`, `-xn`,
# `-o noexec`, also as a job-runner payload); any command in a repo without
# the adoption marker; the cloud entry point itself.
#
# RUNNERS: `tests/run` and `tests/run-probes.sh` by default; SYG_LOCAL_SUITE_RUNNERS
# names extra runner paths (repo-root-relative or absolute, colon-, comma- or
# whitespace-separated) that join the set, read wherever the variable is set
# (user scope). An absolute entry must live inside the repo it gates: the
# adoption walk starts at the entry's own directory, so an entry outside
# never adopts.
#
# SELECTORS: `--class`, `--shard`, `--only`, `--filter`, `--grep`,
# `--for-diff` by default; SYG_LOCAL_SUITE_SELECTION_FLAGS names extra flags
# a repo's own runner uses to mark a subset run, joined to the set (colon-,
# comma- or whitespace-separated, read from the hook's environment — a settings
# env block, or a seyag config file at user or project scope; prefer project
# scope for flags specific to one repo; unset or empty leaves the built-ins —
# no disable path). A knob entry or a command word may carry a `=value` suffix;
# matching is by flag name. SELECTORS is checked before VALUE_FLAGS, so listing
# a value-taking flag (`-j`, `--jobs`, `--durations-out`) treats it as a subset
# selector.
#
# Deliberately NOT matched: bare program names from other ecosystems
# (`pytest`, `vitest`, `make test`, `pnpm test` — lossy-pipe-guard already
# treats those as suites for pipe truncation); a variable-held runner and a
# runner path assembled by substitution are not judged.
#
# ACTIVATION: per repo, by the marker file — nothing to configure, and the
# guard is inert everywhere else.
#
# BYPASS: SYG_ALLOW_LOCAL_FULL_SUITE anywhere in the command text (the bare
# name counts — even as NAME=0 or inside another value, a plain substring
# match by intent, so a job runner can carry the name through its env
# passthrough, e.g. `RUNNER run j --env SYG_ALLOW_LOCAL_FULL_SUITE -- …`).
#
# BACKUP MODE: config-time switch for when cloud runs are unavailable, without
# injecting SYG_ALLOW_LOCAL_FULL_SUITE=1 into every command:
#   - SYG_LOCAL_SUITE_MODE (user or project config.toml, or env; default
#     `cloud`): `local` exits 0 immediately before the prefilter (zero forks);
#     `held` refuses with a message that suites are on hold, naming no other
#     route; `cloud` enforces cloud-first and never runs SYG_LOCAL_SUITE_MODE_CMD;
#     `auto` (or unset/empty) delegates to SYG_LOCAL_SUITE_MODE_CMD when set.
#     Any other value fails closed to `cloud` with a stderr note.
#   - SYG_LOCAL_SUITE_MODE_CMD (user config or env only — refused from project
#     `.claude/seyag.toml`): run via `bash -c` with cwd set to the command's
#     cwd and passed as `$1` (`</dev/null`, stderr discarded) ONLY when a
#     command would otherwise block. Exit 0 printing `local` (ASCII-trimmed)
#     allows; `held` refuses with a message that suites are on hold, naming no
#     other route; `cloud` blocks quietly; other output, non-zero exit, or timeout
#     enforces `cloud` with a stderr note.
#     A project's `.claude/settings.json` `env` block can still set it, as it
#     can any `_CMD` knob: that file is trusted with the repo.
#   - SYG_LOCAL_SUITE_MODE_CMD_TIMEOUT (internal, default 5; ASCII integer
#     1..600 of at most 8 digits, else 5): timeout in seconds for the mode probe.
#
# WHERE COMMANDS ARE FOUND: lib/shell_state.walk, the same execution-order
# walker as publish-gate and backlog-priority-guard (`cd X && tests/run`,
# newlines, `bash -c '…'` and `$(…)` included; cd/pushd/popd tracked). A
# `$(…)`/backtick span the walker could not place at a command is judged
# against every state the text passes through, as in backlog-priority-guard.
# A relative or unresolvable payload cwd allows everything, and a `cd` whose
# target the walker cannot resolve leaves the command running at the payload
# cwd — judged there, which may block an adopted-repo command whose cd went
# elsewhere; fail-open beats fail-closed on uncertainty. Quoted prose is
# skipped when prose_skip.prose_skip_safe holds, decided once per command;
# ACCEPTED OVER-BLOCK, as in backlog-priority-guard: a single-quoted span
# that holds a shell word elsewhere in the command (a commit subject like
# `git commit -m 'bash: run tests/run first'` next to any shell word) is
# still judged and can block; the usual heredoc commit and PR-body shapes
# pass.
#
# FAIL-OPEN (exit 0): no jq/python3, unparsable JSON or empty command, lib
# import failure, any python exception, a relative or missing cwd. The
# payload reaches python on the delegating exec's stdin, never through the
# environment (Linux caps one env string at 128 KiB).
#
# The walk, the full-vs-named judgment, the job-runner payload judgment, the
# backup-mode probe and the banner live in lib/checks/local-suite-guard.py's
# check(), which returns (rc, stdout, stderr) with the same bytes this file
# used to print. This wrapper keeps only the cheap prefilters (the bypass
# substring, the cloud-session exemption, SYG_LOCAL_SUITE_MODE=local's
# zero-fork exit, the runner-token prefilter) and delegates; bundle mode
# (hooks/run.sh with runner "python") runs check() directly and never sees
# this file. Only Python stdlib is imported there (plus lib/json_fields.py,
# which the loaders put on sys.path), so -I -B writes zero bytecode.
#
# ACCEPTED GAPS (not fixed here):
#   - suite runners the runner list does not name: add them to
#     SYG_LOCAL_SUITE_RUNNERS;
#   - names fed to the runner on stdin (`… | xargs tests/run`) are judged as
#     a full run: the stdin words are not lexed;
#   - `cd tests && ./run` (a runner the list does not name under another
#     path) and a glob-only selection that still runs everything
#     (`tests/run '*'`) read as a named canary / subset;
#   - job-runner-shaped wrappers other than the wrapper list's names, wrapper
#     scripts and child processes running the suite out of sight of the
#     command text, suite invocations inside `script -c` / `flock -c` /
#     `systemd-run` / `tmux new -d` / `ssh` / `printf … | bash` (the
#     delegation skill's wrapper caveat applies);
#   - a directory change carried by a prefix the runner unwrapper does not
#     map (`env -C` and `sudo -D` are mapped; `distrobox-enter` and a
#     wrapper script's own cd are not): the runner then resolves against
#     the session cwd;
#   - inside a job-runner payload string: a `cd` (the payload's adoption is
#     judged at the wrapper's cwd, not at a cd inside the string), an
#     operator glued into a word whose left side ends on an operator
#     character (`tests/run&&echo` as one word), chained chdir prefixes
#     keeping only the last one, and a `~` chdir value joining literally;
#   - the CLI's MCP/browser surfaces.
#
# Fixture check: run hooks/local-suite-guard.probe.sh after ANY edit.

set -uo pipefail
command -v jq >/dev/null 2>&1 || exit 0
command -v python3 >/dev/null 2>&1 || exit 0

INPUT=$(cat)
CMD=$(jq -r '.tool_input.command // empty' <<<"$INPUT" 2>/dev/null) || CMD=""
[ -n "$CMD" ] || exit 0

# Bypass: a cloud outage, or a deliberate local full run. The bare name
# counts — even as NAME=0 or inside another value, a plain substring match
# by intent — so a job runner can carry it with --env.
case "$CMD" in *SYG_ALLOW_LOCAL_FULL_SUITE*) exit 0 ;; esac
# Cloud sessions are exempt: the ruling bans LOCAL suite loading, and the
# cloud VM's own suite launch (which loads this plugin like any session)
# must not block itself. CLAUDE_CODE_REMOTE=true is Claude Code's
# cloud-session environment variable (set in Claude Code cloud/remote
# sessions); the plugin loads in repos with no cloud setup of their own, so
# the signal is read from the environment, never from a repo file.
[ "${CLAUDE_CODE_REMOTE:-}" = true ] && exit 0
# Config-time backup mode: fork mode keeps only `local`'s zero-fork exit;
# the rest of the mode ladder (cloud / auto / the mode probe / the notes)
# lives in lib/checks/local-suite-guard.py, which bundle mode runs directly.
case "${SYG_LOCAL_SUITE_MODE:-}" in
  local) exit 0 ;;
esac
# Cheap prefilter: nothing to judge without a runner mention. The runners
# SYG_LOCAL_SUITE_RUNNERS names join the default token, so the shortcut
# survives the knob; a command mentioning none of them exits 0 before python.
hit=
# Knob entries are matched literally: no pathname expansion against the cwd.
set -f
for t in tests/run $(printf %s "${SYG_LOCAL_SUITE_RUNNERS:-}" | tr ',:' '  '); do
  case "$CMD" in *"$t"*) hit=1; break ;; esac
done
set +f
[ -n "$hit" ] || exit 0

CWD=$(jq -r '.cwd // empty' <<<"$INPUT" 2>/dev/null) || CWD=""
[ -n "$CWD" ] || CWD=$PWD

HOOKS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
exec python3 -I "${SYG_PY_CACHE_ARG:--B}" "$HOOKS_DIR/lib/cli_runner.py" checks/local-suite-guard <<<"$INPUT"
