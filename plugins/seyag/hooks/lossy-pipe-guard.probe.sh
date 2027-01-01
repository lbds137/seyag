#!/bin/bash
# Fixture check for lossy-pipe-guard.sh — run after ANY edit to the
# hook. Asserts the exit-code table over the shapes that matter: a git
# commit/push whose output feeds a filter blocks (exit 2); the same command
# unpiped or feeding a pure pass-through passes; a filter on some OTHER
# pipeline passes; and the plumbing subcommands (`git commit-tree`,
# `git commit-graph`) are not commits and must never block.
#
# This hook reads no git state — it decides purely from the command text —
# so the probe needs no fixture repo, only the JSON payload shape the
# PreToolUse hook receives on stdin.
#
# Ported from the source project's .claude/hooks/lossy-pipe-guard.probe.sh; the gh wrapper
# cases were rewritten for SYG_LOSSY_PIPE_GH_WRAPPERS.
#
# Suite-family note (accepted false negatives): a quoted script path such as
# `bash "tests/run-probes.sh" | tail` collapses to `bash S` under `strip_quoted`
# before `SUITE_TARGET` runs and is missed; bare-target runners (`npm test`,
# `yarn test`, `pnpm test`, `make test`) and `nice`/`sudo` prefixes are also not
# matched.
#
# Usage: hooks/lossy-pipe-guard.probe.sh   (from anywhere)

set -uo pipefail
# Hooks run here directly, not via run.sh: keep bytecode out of hooks/lib.
export PYTHONDONTWRITEBYTECODE=1

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
HOOK="$SCRIPT_DIR/lossy-pipe-guard.sh"
# shellcheck source=tests/cpu-time.sh
. "$SCRIPT_DIR/../../../tests/cpu-time.sh"

# Hermetic by default: a wrapper list, suite/job toggle or runner alias set in
# the caller's environment would change the verdicts below.
unset SYG_LOSSY_PIPE_GH_WRAPPERS SYG_LOSSY_PIPE_STATE_CMDS SYG_LOSSY_PIPE_SUITES SYG_LONG_JOB_CMD SYG_LOSSY_PIPE_JOBS SYG_LOSSY_PIPE_GATES SYG_LOSSY_PIPE_GATE_CMDS SYG_LOSSY_PIPE_GATE_DISCARDS SYG_LOSSY_PIPE_GATE_LAUNCH_CMDS SYG_LOSSY_PIPE_REWRITE

FAILURES=0

# run <expected-exit> <label> <command>
run() {
  local expected="$1" label="$2" cmd="$3"
  # The command reaches jq on stdin, not argv, so a case past 128 KiB is not capped by exec.
  printf '%s' "$cmd" | jq -Rs '{tool_name:"Bash",tool_input:{command:.}}' \
    | "$HOOK" >/dev/null 2>&1
  local actual=$?
  if [ "$actual" -eq "$expected" ]; then
    printf 'PASS  (exit %d)  %s\n' "$actual" "$label"
  else
    printf 'FAIL  (exit %d, expected %d)  %s\n' "$actual" "$expected" "$label"
    FAILURES=$((FAILURES + 1))
  fi
}

# run_wrappers <wrapper-list> <expected-exit> <label> <command> — the same
# check with SYG_LOSSY_PIPE_GH_WRAPPERS set to <wrapper-list> for this call.
run_wrappers() {
  local wrappers="$1" expected="$2" label="$3" cmd="$4"
  jq -n --arg c "$cmd" '{tool_name:"Bash",tool_input:{command:$c}}' \
    | SYG_LOSSY_PIPE_GH_WRAPPERS="$wrappers" "$HOOK" >/dev/null 2>&1
  local actual=$?
  if [ "$actual" -eq "$expected" ]; then
    printf 'PASS  (exit %d)  %s\n' "$actual" "$label"
  else
    printf 'FAIL  (exit %d, expected %d)  %s\n' "$actual" "$expected" "$label"
    FAILURES=$((FAILURES + 1))
  fi
}

# run_wrappers_syg — the same opt-in through SYG_LOSSY_PIPE_GH_WRAPPERS, the
# primary spelling since 0.3.20.
run_wrappers_syg() {
  local wrappers="$1" expected="$2" label="$3" cmd="$4"
  jq -n --arg c "$cmd" '{tool_name:"Bash",tool_input:{command:$c}}' \
    | SYG_LOSSY_PIPE_GH_WRAPPERS="$wrappers" "$HOOK" >/dev/null 2>&1
  local actual=$?
  if [ "$actual" -eq "$expected" ]; then
    printf 'PASS  (exit %d)  %s\n' "$actual" "$label"
  else
    printf 'FAIL  (exit %d, expected %d)  %s\n' "$actual" "$expected" "$label"
    FAILURES=$((FAILURES + 1))
  fi
}

# run_jobs <SYG_LONG_JOB_CMD> <expected-exit> <label> <command> — the same
# check with SYG_LONG_JOB_CMD set to <value> for this call, so the job
# family's runner-alias opt-in (the value's first word) can be pinned. The
# alias name is the invented `jobrun`, never a real machine tool.
run_jobs() {
  local ljc="$1" expected="$2" label="$3" cmd="$4"
  jq -n --arg c "$cmd" '{tool_name:"Bash",tool_input:{command:$c}}' \
    | SYG_LONG_JOB_CMD="$ljc" "$HOOK" >/dev/null 2>&1
  local actual=$?
  if [ "$actual" -eq "$expected" ]; then
    printf 'PASS  (exit %d)  %s\n' "$actual" "$label"
  else
    printf 'FAIL  (exit %d, expected %d)  %s\n' "$actual" "$expected" "$label"
    FAILURES=$((FAILURES + 1))
  fi
}

# run_state <list> <expected-exit> <label> <command> — the same check with
# SYG_LOSSY_PIPE_STATE_CMDS set to <list> for this call.
run_state() {
  local toks="$1" expected="$2" label="$3" cmd="$4"
  jq -n --arg c "$cmd" '{tool_name:"Bash",tool_input:{command:$c}}' \
    | SYG_LOSSY_PIPE_STATE_CMDS="$toks" "$HOOK" >/dev/null 2>&1
  local actual=$?
  if [ "$actual" -eq "$expected" ]; then
    printf 'PASS  (exit %d)  %s\n' "$actual" "$label"
  else
    printf 'FAIL  (exit %d, expected %d)  %s\n' "$actual" "$expected" "$label"
    FAILURES=$((FAILURES + 1))
  fi
}

# A heredoc past Linux's 128 KiB cap on one env string (MAX_ARG_STRLEN) in front of a case.
BIGDOC=$'git commit -F - <<\'EOF\'\n'"$(printf '%*s' 214000 '' | tr ' ' x)"$'\nEOF\n'
run 2 "a piped push past 128 KiB still blocks" "${BIGDOC}git push | tail"

# The read-wrapper list the source-project original hard-coded, used by the opt-in cases.
OPS_READS='gh:pr-all gh:pr-comments gh:pr-conversation gh:pr-info gh:pr-reviews gh:ci-gate'

# --- blocking shapes: a filter downstream of a commit/push -----------------
run 2 "commit piped to tail"                  'git commit -m "x" | tail'
run 2 "commit piped to grep"                  'git commit -m "x" | grep -i error'
run 2 "push piped to tail"                    'git push | tail'
run 2 "push piped to head"                    'git push origin develop | head -5'
run 2 "git -C global-flag commit piped"       'git -C /some/path commit -m "x" | tail'
# A plain newline is a statement boundary, like `;`.
run 2 "piped push on the line after another command" $'ls\ngit push | tail -3'
run 0 "a newline separates a push from a later filtered pipeline" $'git push\nls | tail -3'
run 2 "filter behind a pass-through stage"    'git commit -m "x" | cat | tail'
run 2 "commit piped via |& shorthand"         'git commit -m "x" |& grep fatal'

# --- plumbing subcommands are NOT `git commit` ----------------------------
# `-` is a non-word character, so a bare `commit\b` matched these and blocked
# a tree-writing plumbing call that this guard has no business touching.
run 0 "plumbing: commit-tree piped to tail"   'git commit-tree abc1234 | tail'
run 0 "plumbing: commit-graph piped to tail"  'git commit-graph write | tail'
run 0 "plumbing: commit-tree behind -C flag"  'git -C /some/path commit-tree abc1234 | head -1'
# The lookahead sits outside the (commit|push) alternation, so it guards the
# push branch too — `push-all` was a false positive under the bare \b form.
run 0 "plumbing: push-all piped to tail"      'git push-all origin | tail'

# --- non-blocking shapes --------------------------------------------------
run 0 "unpiped commit"                        'git commit -m "x"'
run 0 "unpiped push"                          'git push origin develop'
run 0 "commit into a pure pass-through"       'git commit -m "x" | cat'
run 0 "filter on an unrelated pipeline"       'git status | grep ts && git commit -m "x"'
run 0 "non-git command with a filter"         'pnpm test | tail -20'
run 0 "git log piped to a filter"             'git log --oneline | head -5'
run 0 "commit message merely mentions a pipe" 'git commit -m "fix: stop piping git push | tail"'

# --- rule 2: gh READ commands × TRUNCATION only ---------------------------
# Both directions are pinned per target. Testing only the BLOCK side is how an
# allow-list silently becomes a block-list: the guard would still look correct
# while firing on the very query it is meant to leave alone.
#
# The incident this rule exists for: `gh pr checks 2000 | tail -30` cut a red
# `lint` row off the TOP of the list and a failing release PR read as green.
run 2 "gh pr checks piped to tail"            'gh pr checks 2000 | tail -30'
run 2 "gh pr checks piped to head"            'gh pr checks 2000 | head -20'
run 2 "gh pr view piped to tail"              'gh pr view 2000 | tail -40'
run 2 "gh run list piped to head"             'gh run list --limit 50 | head -10'
run 2 "plain gh pr checks piped to tail -5"   'gh pr checks 1 | tail -5'
# Wrapper forms are NOT targets by default; opting them in through
# SYG_LOSSY_PIPE_GH_WRAPPERS makes the same commands block.
run 0 "wrapper gh:pr-comments, var unset: passes"  'pnpm ops gh:pr-comments 2013 | tail -50'
run_wrappers "$OPS_READS" 2 "wrapper gh:pr-comments, var set: blocks" 'pnpm ops gh:pr-comments 2013 | tail -50'
run 0 "wrapper gh:pr-reviews, var unset: passes"   'pnpm ops gh:pr-reviews 2013 | head -30'
run_wrappers "$OPS_READS" 2 "wrapper gh:pr-reviews, var set: blocks"  'pnpm ops gh:pr-reviews 2013 | head -30'
# The SYG_ spelling (primary since 0.3.20) opts in the same way, both directions:
# the truncator blocks, SELECTION stays allowed.
run_wrappers_syg "$OPS_READS" 2 "wrapper gh:pr-comments, SYG spelling: blocks" 'pnpm ops gh:pr-comments 2013 | tail -50'
run_wrappers_syg "$OPS_READS" 0 "opted-in wrapper piped to grep, SYG spelling" 'pnpm ops gh:pr-comments 2013 | grep "^## claude"'
run 2 "sed -n windowing counts as truncation" "gh pr checks 2000 | sed -n '5,20p'"
run 2 "truncator behind a pass-through"       'gh pr checks 2000 | cat | tail -5'

# SELECTION stays allowed — this is the correct query for the same command,
# and a guard that fires on it gets routed around.
run 0 "gh pr checks piped to awk predicate"   'gh pr checks 2000 | awk -F"\t" "\$2 != \"pass\""'
run 0 "gh pr checks piped to grep"            'gh pr checks 2000 | grep -v pass'
run 0 "gh pr checks piped to grep -c"         'gh pr checks 2000 | grep -cv pass'
run_wrappers "$OPS_READS" 0 "opted-in wrapper piped to grep" 'pnpm ops gh:pr-comments 2013 | grep "^## claude"'
run 0 "gh pr checks unpiped"                  'gh pr checks 2000'

# `gh api` is scoped to comment/review fetches, and that arm is decided from
# the RAW command because the URL carrying the discriminator is quoted and is
# stripped before the structural scan.
run 2 "gh api comments piped to tail"         'gh api "repos/o/r/issues/1/comments" | tail -5'
run 0 "gh api runs piped to head is allowed"  'gh api "repos/o/r/actions/runs?head_sha=abc" --jq ".x" | head -3'

# A gh read on an unrelated pipeline segment must not block.
run 0 "truncator on a different segment"      'gh pr checks 2000 && ls -la | head -3'
# Non-gh commands keep their truncators.
run 0 "pnpm output piped to head"             'pnpm test | head -20'

# --- escaped quotes must not swallow the pipeline ------------------------
# A GATE BYPASS, measured before the fix: the quote-stripping passes pair raw
# `"` characters left to right with no notion of escaping, so a token like
# `grep "a\""` contributes an ODD count. The unpaired quote pairs with the next
# real quote later in the command and everything between — a real `|` and the
# lossy stage after it — collapses into one `S`, so the scan sees no lossy
# stage at all.
#
# The git case is the important one: it predates the gh rule entirely, and a
# commit message containing an escaped quote is an ordinary thing to write.
run 2 "odd escaped-quote count, gh rule"      'gh pr checks 2000 | grep "a\"" | tail "-5"'
run 2 "odd escaped-quote count, git rule"     'git commit -m "a\"" | tail "-5"'
# EVEN backslash run. `\\` is one LITERAL backslash and leaves the closing
# quote unescaped — so neutralizing backslash-quote by presence rather than by
# parity eats the message's real closing quote, the opening quote pairs with a
# quote later in the command, and a real pipe plus its lossy stage disappear
# into one token. This exact input exited 0 under the odd-backslash fix while
# the PRE-FIX hook blocked it: a regression, caught in review, not a gap.
run 2 "even backslash run, git rule"          'git commit -m "path\\" | grep -i "error"'
# All three carry a QUOTED argument on the trailing stage. That is load-bearing,
# not decoration: the mangled quote has to have a later quote to pair with
# before anything gets swallowed. Without one, these pass even under the broken
# version — measured by canary, after writing two cases that pinned nothing.
run 2 "even backslash run, push"              'git push origin "b\\" | grep -i "error"'
run 2 "even backslash run, gh rule"           'gh pr checks 2000 | grep "x\\" | tail "-5"'
# The single-quote MIRROR of the bug above, and the reason `\'` is NOT
# neutralized: bash gives backslash no meaning inside `'...'`, so `'a\'` is a
# complete string. Treating it as an escape orphaned the opener, which then
# paired with grep's quote and swallowed the pipe — measured at exit 0.
#
# (The case this replaces asserted a verdict for `-m 'it\''`, which is not
# valid bash at all: that opens a second quote which never closes. It only ever
# passed because the buggy neutralization made it look terminated.)
run 2 "backslash before a closing single quote" "git commit -m 'a\\' | grep 'x'"

# --- a target hidden inside a command substitution ------------------------
# The quote strip replaces a quoted argument WHOLE, so a `$(…)` nested inside
# one disappears while bash still runs it — the stage scan saw `echo S | tail`
# and matched no target. The pipe here is real and at the top level, so `tail`
# does truncate the commit output that `echo` prints.
run 2 "quoted substitution hides the commit from the pipe scan" 'echo "$(git commit -m x)" | tail -5'
run 2 "same via a backtick substitution"                        'echo "`git push origin b`" | head -3'
run 2 "commit beside a \${x:-a #b} in one substitution"         'echo "$(echo ${x:-a #b}; git commit -m x | tail -5)"'
# RULE 2 gets the SAME span protection: a gh read captured via a substitution and
# piped to a truncator truncates the read exactly as the direct pipe would, so it
# must block too — the git-only version of this scan left it exposed.
run 2 "quoted substitution hides the gh read from the pipe scan" 'echo "$(gh pr checks 2000)" | tail -5'
# And the complement: heredoc bodies come off the span before it is scanned, so
# a commit MESSAGE that merely discusses the phrase is not a target. Without the
# strip this blocks an ordinary `echo`.
run 0 "a heredoc BODY inside a span is not a target" 'echo "$(cat <<'"'"'EOF'"'"'
notes about git commit habits
EOF
)" | tail -5'
# And the non-heredoc complement: a quoted argument inside a span that merely
# mentions the target is inert prose, because the span is strip_quoted before
# scanning, exactly as the top-level pipe scan strips it. Capturing a gh command
# whose --body says "git push" then filtering the output must not block.
run 0 "quoted prose in a span is not a target" 'echo "$(gh pr comment 5 --body "remember to git push")" | tail -5'
# A BARE heredoc body mentioning $(git push), piped to a filter — inert data, so
# the helper strips it from the whole raw command before span extraction and the
# pipe does not block. Without the global strip the span scan would pull the
# $(git push) out of the heredoc and arm the git rule for the trailing filter.
run 0 "a bare heredoc body mentioning a push substitution is data" 'cat <<'"'"'EOF'"'"' | tail -5
notes: we closed the $(git push) bypass
EOF'
# BYPASS REGRESSION: an UNTERMINATED `<<WORD` in earlier quoted prose must not
# truncate a real gh/git target substitution + pipe that follows. The whole-
# command heredoc strip keeps the tail on an unterminated opener.
run 2 "unterminated heredoc opener does not truncate a later piped target" 'echo "notes: <<EOF"
echo "$(git push origin b)" | tail -5'
run 2 "comment-hidden opener does not swallow piped target" $'# <<x\ngit push | tail -5\nx'
run 2 "quote-hidden opener does not swallow piped target" $'echo "<<x"\ngit push | tail -5\nx'
# THE ACCEPTED OVER-BLOCK, pinned as behaviour rather than left in a comment.
# The span scan is command-wide because the stage split runs on the STRIPPED
# text, where the span no longer exists to be tied back to its stage — so a
# target-bearing substitution in one segment arms the git rule for a filtered
# pipeline in another. Named here so the false positive is recognisable.
run 2 "the span scan is command-wide, not per-stage" 'echo "$(git commit -m x)" && ls | head -3'
# SINGLE-quoted content being WRITTEN is not executed: a backticked or $(…)
# git command inside it is prose, so it arms nothing even beside a filtered
# pipeline. This used to block (the span scan read single-quoted text too),
# which false-blocked ordinary note- and description-writing commands.
run 0 "a backticked push in single-quoted content is prose" 'printf '"'"'%s\n'"'"' '"'"'always run `git push` last'"'"' > notes.md && ls | head -3'
run 0 "a \$( ) commit in single-quoted content is prose" 'printf '"'"'%s\n'"'"' '"'"'see $(git commit -m x)'"'"' > notes.md && ls | head -3'
# The true-positive half: the SAME content in DOUBLE quotes really executes the
# push, so the command-wide span scan still arms the git rule and blocks.
run 2 "the same backticked push in double quotes still blocks" 'printf '"'"'%s\n'"'"' "always run `git push` last" > notes.md && ls | head -3'
run 2 "the same \$( ) commit in double quotes still blocks" 'printf '"'"'%s\n'"'"' "see $(git commit -m x)" > notes.md && ls | head -3'
# The single-quote skip FAILS CLOSED. Each row below is a shape where bash runs
# the push inside a substitution but a quote-tracking skip that did not know the
# construct would have skipped it; the fixtures are read from here-documents so
# the invoking command line never carries the target text. The `$$`, comment
# and ANSI-C rows are fixed by the scanner's closing and comment rules rather
# than a fallback trigger, or are also caught by the top-level strip, so a
# fallback-only mutation leaves them green; tests/shell_quotes_cases.py pins
# those triggers directly.
read -r -d '' SKIP_BYPASS_DOLLAR_DOLLAR <<'FIX'
echo $$'a\' "$(git push)" 'b' | tail
FIX
run 2 "skip bypass: \$\$ is not an ANSI-C opener" "$SKIP_BYPASS_DOLLAR_DOLLAR"
read -r -d '' SKIP_BYPASS_COMMENT <<'FIX'
true # x\
echo "
it's $(git push)" 'z' | tail
FIX
run 2 "skip bypass: a comment's trailing backslash does not continue it" "$SKIP_BYPASS_COMMENT"
read -r -d '' SKIP_BYPASS_EARLY_SPAN <<'FIX'
echo "$(echo ")")" x "y' $(git push) 'z" | tail
FIX
run 2 "skip bypass: a span that ends early cannot desync the quote state" "$SKIP_BYPASS_EARLY_SPAN"
# The heredoc is left UNTERMINATED here (its last line is not the bare marker),
# which is the shape the whole-command heredoc strip keeps rather than drops, so
# the body text reaches the span scan. A TERMINATED unquoted-marker body is
# stripped before the scan on every version of the helper (its `$( )` spans
# come back through `heredoc_body_spans`), so it could not exercise the skip at all.
read -r -d '' SKIP_BYPASS_HEREDOC <<'FIX'
cat <<EOF | tail
it's $(git push) 'x'
EOF | tail
FIX
run 2 "skip bypass: an apostrophe in a kept heredoc body cannot hide a span" "$SKIP_BYPASS_HEREDOC"
read -r -d '' SKIP_BYPASS_WRAPPER <<'FIX'
bash -c 'echo $(git push)' | tail
FIX
run 2 "skip bypass: bash -c executes its single-quoted argument" "$SKIP_BYPASS_WRAPPER"
read -r -d '' SKIP_BYPASS_EVAL <<'FIX'
eval 'echo $(git push)' | tail
FIX
run 2 "skip bypass: eval executes its single-quoted argument" "$SKIP_BYPASS_EVAL"
read -r -d '' SKIP_BYPASS_ANSI_C <<'FIX'
echo $'a\'' $(git push) 'x' | tail
FIX
run 2 "skip bypass: a real ANSI-C escaped quote cannot hide a live span" "$SKIP_BYPASS_ANSI_C"

# --- case and leading redirects ------------------------------------------
# Both were live bypasses. Case: the bash PRE-FILTER is checked first, so making
# only the python regexes case-insensitive would have fixed nothing — the
# command exits before the tokenizer runs. Redirect: `| 2>&1 tail` is valid bash
# and identical to redirecting before the pipe, but leaves the stage text
# starting with `2>&1`, which the anchored patterns miss.
run 2 "uppercase filter name"                 'git commit -m "x" | TAIL -5'
run 2 "uppercase target command"              'GIT COMMIT -m "x" | tail -5'
# Rule 2 needs the same pin. Case-insensitivity was itself a measured bypass
# fixed in the original, and without a gh-side case a future edit that drops (?i)
# from GH_READ_TARGET — or narrows the pre-filter glob — regresses silently.
run 2 "uppercase gh target and filter"        'GH PR CHECKS 2000 | TAIL -30'
run 2 "leading redirect before the filter"    'git push origin b | 2>&1 tail -20'
run 2 "leading redirect, gh rule"             'gh pr checks 2000 | 2>&1 tail -5'
run 0 "unrelated command still unaffected"    'ls -la | tail'

# An escaped STRUCTURAL character is not syntax. `x\\|tail` is a literal
# argument, and bash runs no pipeline — re-emitting the bare `|` made the
# splitter invent a stage and false-block the commit.
run 0 "escaped pipe is a literal, not a stage" 'git commit -m x\|tail'
run 2 "a real pipe still blocks"               'git commit -m x | tail'

# --- escaped characters keep their value ---------------------------------
# Outside quotes bash lets a backslash escape any character, and the character
# keeps its own value. Collapsing every escape to a placeholder hid command
# names from the scan: a commit piped into this spelling of tail exited 0 while
# bash ran it as tail exactly as written.
run 2 "escaped filter name still detected"    'git commit -m "x" | t\ail -5'
run 2 "same on the gh rule"                   'gh pr checks 2000 | t\ail -5'

# --- ordinary apostrophes must not swallow the pipeline -------------------
# The two-pass quote strip paired the apostrophe in one double-quoted argument
# with the apostrophe in a later one, erasing the closing quote, the real pipe
# and the filter between them. Measured at exit 0 — rule 1's exact protected
# shape, allowed because someone wrote a contraction. The mirror (a literal
# double quote inside single-quoted arguments) failed the same way with the
# pass order swapped, which is why the fix is a stateful scan rather than a
# reordering.
run 2 "apostrophes in two double-quoted args" 'git commit -m "it'"'"'s" | grep "isn'"'"'t"'
run 2 "same shape on the gh rule"             'gh pr checks 2000 | grep "it'"'"'s" | tail "isn'"'"'t"'
run 2 "mirror: quotes inside single-quoted"   "git commit -m 'say \"hi\"' | grep 'say \"bye\"'"

# --- pathological flag runs must not hang the session ---------------------
# The flag-tolerance construct backtracked exponentially when the overall match
# FAILED: 26 dummy flags took 231ms, doubling every two, so ~34 would hang for
# minutes. PreToolUse on every Bash call makes that a session hang, not a slow
# command. Pinned with a wall-clock bound rather than a verdict, because the
# verdict was always correct — it just took forever to reach.
# DOUBLE dash, and each flag carries a value. Both details are load-bearing and
# neither was here before: `-x0 -x1 …` gives `-{1,2}` exactly one parse, so the
# re-partitioning that actually blows this pattern up is never reached, and the
# case passed in ~2ms while the real shape ran for minutes. A timing case that
# cannot reach the ambiguity measures nothing.
long_flags=$(python3 -c "print(' '.join(f'--flag{i} val{i}' for i in range(60)))")
# GIT_TARGET and GH_READ_TARGET are separately compiled, so each needs its OWN
# timed window. The git-side call originally sat outside the gh timer: its label
# promised a 2s bound it never asserted, and an independent regression there
# would have hung the probe instead of printing the FAIL this case exists for.
# The invocation runs UNDER `timeout`, and that is the whole point rather than
# belt-and-braces: a wall clock read AFTER the call cannot catch a hang, it can
# only report one that already finished. Catastrophic backtracking does not
# finish — measured, ~34 flags runs for minutes — so a post-hoc measurement
# would leave the probe wedged with no diagnostic, which is exactly the failure
# this case exists to report. `timeout` converts the hang into exit 124.
#
# GIT_TARGET and GH_READ_TARGET compile separately, so each gets its own call.
# The bound is the hook's CPU time (tests/cpu-time.sh), not elapsed time: a busy machine
# makes a wall clock fail with no defect, and CPU time does not move with load. The 60 s
# `timeout` is only the hang backstop; the 2000 ms CPU limit is what catches backtracking.
BOUNDED_CPU_LIMIT_MS=2000
bounded_run() { # <label> <command> [want-rc, default 0] [cpu-limit-ms, default BOUNDED_CPU_LIMIT_MS]
  local label="$1" cmd="$2" want="${3:-0}" limit="${4:-$BOUNDED_CPU_LIMIT_MS}" json cpu_ms rc
  json=$(jq -n --arg c "$cmd" '{tool_name:"Bash",tool_input:{command:$c}}')
  syg_cpu_run timeout 60 "$HOOK" <<<"$json" >/dev/null 2>&1
  rc=$?
  cpu_ms=$SYG_CPU_MS
  if [ "$rc" -eq 124 ]; then
    printf 'FAIL  (timed out at 60s)  %s is backtracking\n' "$label"
    FAILURES=$((FAILURES + 1))
  elif [ "$rc" -ne "$want" ]; then
    printf 'FAIL  (exit %d, expected %d)  %s\n' "$rc" "$want" "$label"
    FAILURES=$((FAILURES + 1))
  elif [ "$cpu_ms" -lt 0 ] || [ "$cpu_ms" -ge "$limit" ]; then
    printf 'FAIL  (cpu %dms, expected <%dms)  %s is backtracking\n' "$cpu_ms" "$limit" "$label"
    FAILURES=$((FAILURES + 1))
  else
    printf 'PASS  (cpu %dms)  %s stays well inside the bound\n' "$cpu_ms" "$label"
  fi
}

# Flags sit BETWEEN `gh` and its subcommand — the only place GH_FLAGS can
# consume them. The previous spelling was `gh pr $long_flags`, which fails the
# match immediately and timed a path the flag group never entered.
#
# The trailing `pr` is not decoration: without a pr/run/api token the BASH
# pre-filter exits before python and the case times a process that never
# compiled the regex. Caught by canary — the reverted pattern still "passed"
# this case in 12ms. `pr nomatch` clears the pre-filter and still fails the
# match at `(checks|view)`, which is what forces the full backtrack.
bounded_run "60 dummy flags, gh side"  "gh $long_flags pr nomatch | tail -5"
bounded_run "60 dummy flags, git side" "git $long_flags nocommit | tail -5"

# Every listed wrapper is covered, not just the first two: gh:pr-info and
# gh:ci-gate were once left out of an enumeration, and ci-gate ends by printing
# the final check list, which is exactly the incident shape.
run 0 "wrapper gh:pr-info, var unset: passes" 'pnpm ops gh:pr-info 2013 | tail -5'
run_wrappers "$OPS_READS" 2 "wrapper gh:pr-info, var set: blocks" 'pnpm ops gh:pr-info 2013 | tail -5'
run 0 "wrapper gh:ci-gate, var unset: passes" 'pnpm ops gh:ci-gate 2013 | head -3'
run_wrappers "$OPS_READS" 2 "wrapper gh:ci-gate, var set: blocks" 'pnpm ops gh:ci-gate 2013 | head -3'
run_wrappers "$OPS_READS" 0 "opted-in wrapper with a predicate" 'pnpm ops gh:pr-info 2013 | grep state'
# A WRITE wrapper must not be swept in — its output is a confirmation line, not
# rows that can hide a failure. Tokens match exactly, so listing the reads does
# not cover gh:pr-edit, the write command a `gh:[a-z-]+` glob once caught.
run_wrappers "$OPS_READS" 0 "unlisted write wrapper is out of scope" 'pnpm ops gh:pr-edit 2013 --title x | tail -3'
# Exact tokens, not prefixes: naming one wrapper covers that one alone.
run_wrappers "gh:pr-info" 0 "a wrapper not in the list passes"       'pnpm ops gh:ci-gate 2013 | head -3'
# The list is whitespace-separated in any form, newlines included, and matched
# case-insensitively like every other target.
run_wrappers $'gh:pr-info\n\tgh:ci-gate' 2 "newline/tab-separated list"  'pnpm ops gh:ci-gate 2013 | head -3'
# gh:ci-gate on purpose: its text holds no gh…pr/run/api fragment, so only the
# wrapper arm of the bash pre-filter can let it through to the scan.
run_wrappers "$OPS_READS" 2 "opted-in wrapper, uppercase"               'PNPM OPS GH:CI-GATE 2013 | HEAD -3'
# The opted-in wrapper is a gh target in the substitution scan too.
run_wrappers "$OPS_READS" 2 "opted-in wrapper inside a quoted substitution" 'echo "$(pnpm ops gh:pr-info 2013)" | tail -5'

# --- gh global flags between the command and its subcommand --------------
# `--repo`/`-R` is gh's standard way to target another repo, and an
# adjacency-only match missed every one of these. Note the trap this exposed:
# the bash PRE-FILTER also required adjacency, so tightening only the python
# regex left the bypass fully open — a pre-filter is a second gate.
run 2 "gh --repo before pr checks, truncated"  'gh --repo owner/name pr checks 2000 | tail -5'
run 2 "gh -R shorthand, truncated"             'gh -R owner/name pr checks 2000 | head -5'
run 2 "gh --repo before run list, truncated"   'gh --repo owner/name run list | head -3'
run 0 "gh --repo with a predicate is allowed"  'gh --repo owner/name pr checks 2000 | grep -v pass'

# --- the grep FAMILY, not just the literal word --------------------------
# Rule 1 blocks any filter on commit/push output. `egrep`/`fgrep`/`zgrep` are
# the same tool under another name and were slipping through, which is a bypass
# of the ORIGINAL rule — older than the gh rule and reachable by habit.
run 2 "push piped to egrep"                   'git push origin b | egrep fatal'
run 2 "commit piped to fgrep"                 'git commit -m x | fgrep error'
run 2 "push piped to zgrep"                   'git push origin b | zgrep warn'

# --- heredoc commit + a GENUINE trailing truncator ------------------------
# The decoy cases above pin that a truncator NAMED INSIDE the message is
# ignored. This pins the other half: a real truncator after the closing quote
# must still block, in both heredoc spellings. It survives because the
# double-quote strip spans newlines and collapses the whole $(cat …) — not
# because the MSG regex matched, which is why the indented form works too.
run 2 "heredoc message + real trailing tail"  'git commit -m "$(cat <<'"'"'EOF'"'"'
feat: x
EOF
)" | tail -5'
run 2 "INDENTED heredoc + real trailing tail" 'git commit -m "$(cat <<-'"'"'EOF'"'"'
	feat: x
	EOF
)" | tail -5'

# The indented heredoc must be stripped BY DESIGN, not by accident. The quoted
# forms above survive either way, because the double-quote strip spans newlines
# and collapses the whole $(...) span. Drop the surrounding quotes and that
# accident stops helping: without `<<-?` in the MSG regex this exits 0 — a
# BYPASS, measured, not a false block.
run 2 "UNQUOTED indented heredoc + trailing tail" 'git commit -m $(cat <<-EOF
	feat: x
	EOF
) | tail -5'

# --- the rejoin's boundaries ----------------------------------------------
# A here-string (`<<<WORD`) is NOT a heredoc opener: it takes its data from the
# word itself and introduces no body, so there is nothing to rejoin. The shared
# opener pattern carries a `(?<!<)` lookbehind for exactly this, and the rejoin
# composes from that pattern so it inherits the guard. Written out a second time
# without it, the trailing `<` plus the bare word matched, the newline after it
# was eaten, and the NEXT statement was glued onto this one — the two lines
# below then read as a single `git commit … | head` pipeline and blocked, though
# bash runs them as two statements and pipes nothing into the commit. Drop the
# lookbehind and this case exits 2.
run 0 "here-string is not a heredoc opener to rejoin" 'git commit -F - <<<Fixup
git log --oneline | head -3'

# The complement, and an ACCEPTED OVER-BLOCK rather than a bug. The rejoin's
# trailing `\n+\s*` matches whatever follows the emptied opener line and never
# checks that the text CONTINUES the statement, so the base case needs only ONE
# heredoc: the commit's opener line is glued onto the next statement, and an
# unrelated `find … | tail` there lands in the same scan segment as the commit.
# Bash runs the two separately and pipes the commit into nothing. This is the
# whole accepted class; the two-heredoc case below is one instance of it, not
# its edge. Pinned as behaviour, not endorsed as correct — a rejoin that fires
# only on a statement-continuing remainder turns both of these into 0s, and that
# should show up as a deliberate probe change rather than a silent one.
run 2 "single heredoc rejoins onto an unrelated following statement" "git commit -F - <<'MSG'
fix: x
MSG
find . -name '*.log' | tail -20"

# Two SEQUENTIAL heredocs: the same substitution collapses both, so the commit
# from the first statement and the `tail` from the second meet in one segment.
run 2 "back-to-back heredocs merge onto one scan line" "git commit -F - <<'MSG'
feat: x
MSG
cat <<'NOTES' | tail -5
notes
NOTES"
run 2 "terminated heredoc before piped heredoc commit + later matching line (M4)" $'cat <<done\nx\ndone\ngit commit -m $(cat <<B\nb\nB\n) | tail\nfor i in 1; do :\ndone'
# The rejoin keeps the whole opener text: a partly quoted <<E"OF" delimiter is
# not cut down to <<E on the joined line.
run 2 "partly quoted <<E\"OF\" heredoc inside \$(…) + trailing tail" 'git commit -m $(cat <<E"OF"
feat: x
EOF
) | tail -5'
# The rejoin also sees heredoc openers inside backtick spans, whose bodies
# strip_heredoc_bodies already stripped inside the span.
run 2 "backtick heredoc on git push + trailing tail" $'git push `: <<EOF\nx\nEOF\n` | tail -5'
run 2 "backtick <<-EOF heredoc on git push + trailing tail" $'git push `: <<-EOF\nx\nEOF\n` | tail -5'
run 2 "backtick heredoc commit message + trailing tail" $'git commit -m `cat <<EOF\nfeat: x\nEOF\n` | tail -5'
run 0 "unpiped backtick heredoc is allowed" $'echo `: <<EOF\nx\nEOF\n`'
# Span interiors are blanked before chain/stage splitting, so newlines inside a
# substitution no longer invent segment boundaries that separate the target from
# its trailing filter.
# Backtick span with a comment-hidden <<EOF and newlines stays one pipeline segment.
run 2 "backtick # <<EOF in span + trailing tail" $'git push `: # <<EOF\nx\nEOF\n` | tail -5'
# $(…) twin: a comment-hidden <<EOF and newlines inside $(…) no longer split segments.
run 2 "\$(…) # <<EOF in span + trailing tail" $'git push $(: # <<EOF\nx\nEOF\n) | tail -5'
# Multi-line command substitution on git push no longer splits segments at the inner newline.
run 2 "multi-line \$(…) on git push + trailing tail" $'git push $(echo a\necho b) | tail -5'
# Control: a multi-line substitution with no git/gh target stays allowed.
run 0 "multi-line \$(…) without a target is allowed" $'echo $(: # c\n) | tail -5'
# A fallback-extracted span whose opener sits inside single quotes must NOT be
# blanked: blanking from `'use $('` to the comment's `)` would erase the real
# `| tail -5` pipe between them.
run 2 "single-quoted \$( with trailing # ) does not blank the real pipe" \
  "git commit -m 'use \$(' 2>&1 | tail -5   # see )"
# A quoted `(` makes the safe path flag a desync; the fallback re-extracts the
# same span terminated at the subshell `)`, outside single quotes — a desynced
# span must not be blanked either, or the outer `| tail -5` disappears.
run 2 "quoted-paren overrun span does not blank the outer pipe" \
  $'( git commit -m "$(echo \'step (1\')" 2>&1 | tail -5 )'
# The fallback treats a mid-word `#` as a comment and skips quote tracking from
# there, so the span after it reads as outside single quotes; the desync check
# (the span interior holds an unbalanced quote) is what keeps the pipe visible.
run 2 "mid-word # before a quote does not blank the real pipe" \
  $'git commit -m a#b\'use $(\' 2>&1 | tail -5 # )'
# A substitution interior is a pipeline bash runs; blanking hid it from the
# stage split. The interior scan must block each form, including the quoted
# one, which the quote strip erased before the interior scan existed.
run 2 "unquoted \$(…) interior holds a push piped to tail" \
  $'x=$(git push 2>&1 | tail -5); echo "$x"'
run 2 "backtick interior holds a push piped to tail" \
  $'out=`git push 2>&1 | tail -5`'
run 2 "gh-rule interior: checks piped to a truncator" \
  $'out=$(gh pr checks 5 | tail -3)'
run 2 "quoted interior holds a push piped to tail (gap closed from main)" \
  $'echo "$(git push 2>&1 | tail -5)"'
# The |& shorthand is normalized per scan: an interior carrying it blocks too.
run 2 "pipe-amp inside a substitution interior blocks" \
  $'x=$(git commit -m x |& grep fatal)'
run 2 "pipe-amp gh interior blocks" \
  $'out=$(gh pr checks 5 |& tail -3)'
# Quoted text inside an interior is data, not code: a commit message quoting a
# push pipe stays prose (strip_quoted runs on interiors like the outer scan).
run 0 "a quoted mention of a push pipe inside a substitution is prose" \
  "git commit -m \"\$(echo 'fix: git push | tail hid errors')\""
# A `#` that bash does not read as a comment (parameter expansion, mid-word)
# leaves quote tracking ON, so a later single-quoted region is never blanked
# and the real outer pipe stays visible to the stage split.
run 2 "parameter-expansion hash does not blank the later pipe" \
  $'n=${#f[@]}; git commit -m \'use $(\' 2>&1 | tail -5; echo \'a)\''
run 2 "mid-word hash with an apostrophed comment does not blank the pipe" \
  $'git commit -m a#b\'use $(\' 2>&1 | tail -5 # it\'s )'

# --- Span-boundary shapes ----------------------------------------------------
# S6: the span's `)` sat inside a $() comment bash never runs, so the span
# ended a line early and the invented boundary separated the push from its
# filter. The lib's span walk now skips word-start comments; the guard's
# blanking then keeps the pipeline whole. S7: the interior scan blanks a
# nested span before its own split, so the inner span's newline cannot invent
# a chain boundary inside the interior either.
run 2 "S6: early-end # span does not separate the push from its filter" \
  $'git push $(echo # )\n) | tail -5'
run 2 "S7: nested multi-line span inside the interior keeps one pipeline" \
  $'x=$(git push $(echo a\necho b) | tail -5)'
run 0 "control: a single-line span assignment pipes nothing" \
  'x=$(git push origin main)'
# At the depth cap the interior is scanned UNBLANKED (the textual
# split) instead of blanked with nothing left to surface what the blanking
# hid, so nesting deeper than the cap no longer loses the innermost pipeline.
# The 5-level row puts the pipe INSIDE a span at the cap depth (the shape
# the per-level blanking erased); the 4-level row pins
# that the plain shape keeps blocking too.
run 2 "4-level nested \$( still surfaces the pushed pipeline" \
  'x=$(a $(b $(c $(git push | tail -5))))'
run 2 "5-level nested \$( with the pipe inside the cap-depth span still surfaces it" \
  'x=$(a $(b $(c $(d $(git push | tail -5)))))'

# A quoted # inside the span is literal (the depth walk tracks quotes),
# so the span terminates and the interior scan sees the push pipeline; a
# quote-blind walk left the span unterminated and dropped it.
run 2 "quoted # inside the span keeps the interior scan" \
  "echo \"\$(git push 2>&1 | grep -v 'a #b' | tail -5)\""

# Rejoin regression bound: N=128000 unterminated `cat <<A` lines + `git push | tail`
# stays linear (~4 s CPU; quadratic slicing ran ~10 s at half this N, so ~40 s here). Sent via
# stdin so the ~1 MB command never hits Linux's 128 KiB MAX_ARG_STRLEN cap.
rejoin_128k=$(python3 -c "print('cat <<A\n' * 128000 + 'git push | tail', end='')")
# The jq wrap runs before the timed call, so the CPU reading is the hook's own.
rejoin_json=$(printf '%s' "$rejoin_128k" | jq -Rs '{tool_name:"Bash",tool_input:{command:.}}')
syg_cpu_run timeout 60 "$HOOK" <<<"$rejoin_json" >/dev/null 2>&1
rejoin_rc=$?
rejoin_cpu_ms=$SYG_CPU_MS
REJOIN_CPU_LIMIT_MS=16000
if [ "$rejoin_rc" -eq 124 ]; then
  printf 'FAIL  (timed out at 60s)  rejoin on 128k <<A openers is quadratic\n'
  FAILURES=$((FAILURES + 1))
elif [ "$rejoin_rc" -ne 2 ]; then
  printf 'FAIL  (exit %d, expected 2)  rejoin on 128k <<A openers + git push | tail\n' "$rejoin_rc"
  FAILURES=$((FAILURES + 1))
elif [ "$rejoin_cpu_ms" -lt 0 ] || [ "$rejoin_cpu_ms" -ge "$REJOIN_CPU_LIMIT_MS" ]; then
  printf 'FAIL  (cpu %dms, expected <%dms)  rejoin on 128k <<A openers is quadratic\n' "$rejoin_cpu_ms" "$REJOIN_CPU_LIMIT_MS"
  FAILURES=$((FAILURES + 1))
else
  printf 'PASS  (cpu %dms, exit 2)  rejoin on 128k <<A openers stays linear (<%dms CPU)\n' "$rejoin_cpu_ms" "$REJOIN_CPU_LIMIT_MS"
fi

# Every queued interior is blanked again over its own full text,
# so `$(`×N nesting made the interior queue quadratic — N=20000 did not
# finish inside a 120 s bound. The queue is now capped at the lib's
# MAX_WRAPPER_DEPTH: past the cap an interior is scanned UNBLANKED in one
# linear pass instead of blanked with nothing left to surface the
# blanking's leavings, so the deep pipeline is still SEEN and the row blocks
# within the time bound — only the per-level re-blanking stops.
nest_20k=$(python3 -c "print('\$('*20000 + 'git push | tail -5' + ')'*20000, end='')")
# CPU limit 4000 ms: this row measured 701 ms CPU once; the regression it guards ran past 120 s.
bounded_run "20k nested \$( around a pushed pipeline" "$nest_20k" 2 4000

# --- a BARE heredoc body is prose, not a pipeline -------------------------
# The reproducer: writing up the incident this guard exists for — a body line
# carrying a gh read, a pipe and a truncator all together — blocked the write.
# A bare `cat <<'TAG'` redirect has no $(...) wrapper for the quote strip to
# collapse, so before the body came off the whole command each body line was
# its own pipeline segment and the prose read as a real command.
run 0 "prose quoting a gh read inside a bare heredoc" 'cat <<'"'"'TAG'"'"'
the documented example is: gh pr checks 42 | tail -30
TAG'
# Markdown fences inside a heredoc body pair up as backtick spans
# for a structural scanner. This guard strips bodies before its own blanking,
# so it was never exposed — the row pins that; the twin rows in
# recursive-rm/env-print pin it at the lib level.
run 0 "fenced git push | tail inside a heredoc body is data" $'cat > notes.md <<\'EOF\'\n```sh\ngit push | tail\n```\nEOF'
# The load-bearing complement. Without it the case above only proves the guard
# can be made quiet, not that it still fires — a fix that simply disarmed the
# gh rule would pass the prose case identically.
run 2 "the SAME text as a real command still blocks" 'gh pr checks 42 | tail -30'
# An UNQUOTED delimiter's body is stripped too, but bash substitutes inside
# it: its `$( )` spans come back through `heredoc_body_spans` (the rows after
# this one). Plain prose in it stays inert; pinned so a future narrowing of
# the stripper to quoted delimiters alone shows up as a probe change.
run 0 "prose inside an UNQUOTED-delimiter heredoc"   'cat <<TAG
the documented example is: gh pr checks 42 | tail -30
TAG'
run 2 "a piped push substituted in an UNQUOTED-delimiter body" $'cat <<E\n\'$(git push | tail -3)\'\nE'
run 0 "a piped push under a quoted delimiter: not substituted" $'cat <<\'E\'\n\'$(git push | tail -3)\'\nE'

# --- sed truncation in its real spellings --------------------------------
# `\b` cannot fire mid-token, so a standalone-first-flag regex matched none of
# these — while all three truncate exactly like the tidy `sed -n '5,20p'` form.
run 2 "sed combined -ne"                      "gh pr checks 2000 | sed -ne '5,20p'"
run 2 "sed combined -rn"                      "gh pr checks 2000 | sed -rn '5,20p'"
run 2 "sed with -n not first"                 "gh pr checks 2000 | sed --posix -n '5,20p'"
# sed is blocked OUTRIGHT on a gh read, substitution included. The narrower
# rule rested on "without -n, sed prints every line", which `sed "5q"` disproves
# — and the script is quoted, so by scan time the stage reads `sed S` and no
# content check is possible. Block-all is the only honest option left.
run 2 "sed bare q truncates without -n"       'gh pr checks 2000 | sed "5q"'
run 2 "sed Q also truncates"                  'gh pr checks 2000 | sed "5Q"'
run 2 "sed substitution blocked too (cost)"   "gh pr checks 2000 | sed -e 's/a/b/'"

# awk stays allowed even though `awk "NR<=5"` truncates identically — blocking
# it would block the query this rule's own message recommends, and a guard that
# fires on its own recommended query gets routed around. Named as a gap in the
# hook header rather than closed.
run 0 "awk NR truncation is a NAMED gap"      'gh pr checks 2000 | awk "NR<=5"'

# --- raw-payload pre-check boundary ---------------------------------------
# The hook exits before forking jq when the RAW stdin lacks a pipe, or lacks
# the git+commit / git+push token pair. These pin that the fast path never
# swallows a command the decoded checks would have caught, and that the slow
# path is still reached when it must be.
run 0 "pre-check: pipe but no git token"      'ls -la | tail'
run 0 "pre-check: git commit but no pipe"     'git commit --amend --no-edit'
run 2 "pre-check: tokens split across a &&"   'echo commit && git push | tail'

# --- check-suite commands × TRUNCATION only -------------------------------
# Project check/probe suites and test runners piped into head/tail/sed drop
# failing rows earlier in the output; predicate selection (grep/awk) stays allowed.
run 2 "check-suite: bash tests/run-probes.sh -j 4 piped to tail" 'bash tests/run-probes.sh -j 4 | tail -30'
SUITE_ERR=$(printf '%s' 'bash tests/run-probes.sh -j 4 | tail -30' \
  | jq -Rs '{tool_name:"Bash",tool_input:{command:.}}' \
  | "$HOOK" 2>&1 >/dev/null)
if grep -qF "LOSSY PIPE GUARD — check-suite output truncated" <<<"$SUITE_ERR" \
  && grep -qF "grep -E '^(FAILED|ERROR)'" <<<"$SUITE_ERR" \
  && grep -qF "redirect to a file and read it whole" <<<"$SUITE_ERR" \
  && grep -qF 'pytest -q > "${CLAUDE_JOB_DIR:-/tmp}/suite-$$.out" 2>&1; rc=$?; cat "${CLAUDE_JOB_DIR:-/tmp}/suite-$$.out"; echo "rc=$rc"' <<<"$SUITE_ERR" \
  && ! grep -qF "&& cat" <<<"$SUITE_ERR" \
  && grep -qF "A project that does not want this family" <<<"$SUITE_ERR" \
  && grep -qF "sets syg_lossy_pipe_suites = 0 in .claude/seyag.toml" <<<"$SUITE_ERR" \
  && grep -qF "(or SYG_LOSSY_PIPE_SUITES=0 in settings.json env)." <<<"$SUITE_ERR"; then
  printf 'PASS  (banner)  check-suite block prints check-suite banner and remedies\n'
else
  printf 'FAIL  (banner missing check-suite header/remedies)  check-suite block banner\n'
  FAILURES=$((FAILURES + 1))
fi
GH_ERR=$(printf '%s' 'gh pr checks 2000 | tail -30' \
  | jq -Rs '{tool_name:"Bash",tool_input:{command:.}}' \
  | "$HOOK" 2>&1 >/dev/null)
if grep -qF "LOSSY PIPE GUARD — gh read output truncated" <<<"$GH_ERR" \
  && grep -qF "gh pr checks N | awk" <<<"$GH_ERR"; then
  printf 'PASS  (banner)  gh read block keeps its exact gh banner\n'
else
  printf 'FAIL  (banner missing gh read header/remedies)  gh read block banner\n'
  FAILURES=$((FAILURES + 1))
fi
run 2 "check-suite: individual .probe.sh piped to head"          'bash tests/hook-wiring.probe.sh | head -20'
run 2 "check-suite: pytest piped to tail"                        'pytest -q | tail -20'
run 2 "check-suite: vitest piped to sed"                         "vitest run | sed -n '1,20p'"
run 2 "check-suite: python3 -m pytest piped to tail"             'python3 -m pytest -q | tail -20'
run 2 "check-suite: uv run pytest piped to head"                 'uv run pytest | head -20'
run 2 "check-suite: npx vitest piped to tail"                    'npx vitest run | tail -20'
run 2 "check-suite: cargo test piped to tail"                    'cargo test | tail -20'
run 2 "check-suite: go test piped to head"                       'go test ./... | head -20'
run 2 "check-suite: substitution arm echo \"\$(pytest -q)\" | tail" 'echo "$(pytest -q)" | tail'
run 2 "check-suite: env-assignment prefix FOO=1 pytest | tail"   'FOO=1 pytest | tail'
run 2 "check-suite: timeout 600 pytest -q piped to tail"         'timeout 600 pytest -q | tail -20'
run 2 "check-suite: time bash tests/run-probes.sh piped to tail" 'time bash tests/run-probes.sh | tail -5'
run 2 "check-suite: chained invocation cd x && pytest | tail"    'cd x && pytest | tail'
# shellcheck disable=SC2088 # the tilde is the literal command text under test; it must not expand
run 2 'check-suite: ~/ runner prefix piped to tail'               '~/run-probes.sh | tail -30'
run 2 'check-suite: $HOME/ runner prefix piped to tail'            '$HOME/run-probes.sh | tail -30'
run 2 'check-suite: ${HOME}/ runner prefix piped to tail'          '${HOME}/run-probes.sh | tail -30'
# shellcheck disable=SC2088 # the tilde is the literal command text under test; it must not expand
run 2 'check-suite: ~/ nested runner path piped to tail'          '~/proj/tests/run-probes.sh | tail -30'
run 2 'check-suite: $HOME/ nested runner path piped to tail'       '$HOME/proj/tests/run-probes.sh | tail -30'
run 2 'check-suite: bash with nested home runner piped to tail'    'bash $HOME/x/run-probes.sh | tail -30'
# shellcheck disable=SC2088 # the tilde is the literal command text under test; it must not expand
run 2 'check-suite: ~/ home-relative probe script piped to tail'   '~/x/foo.probe.sh | tail -5'
run 2 'job: ${HOME}/ long-job run piped to tail'                   '${HOME}/bin/long-job run x -- y | tail -5'
run 2 'job: $HOME/ nested long-job run piped to tail'              '$HOME/bin/long-job run x -- y | tail -5'
# Accepted command-wide over-block (consistent with git/gh): substitution_spans_matching
# scans raw_cmd command-wide, so a suite in $(...) arms the suite rule for an
# unrelated truncated pipeline in another segment.
run 2 "check-suite: command-wide substitution over-block"        'x=$(pytest --version); ls | head'
run 0 "check-suite: run-probes piped to grep predicate allowed"  'bash tests/run-probes.sh -j 4 | grep "^FAIL"'
run 0 "check-suite: run-probes unpiped allowed"                  'bash tests/run-probes.sh -j 4'
# Mentions of suite tokens in argument position (wc/ls/cat/git log/grep) are
# ordinary reads, not suite invocations, and must not block when truncated.
run 0 "check-suite mention: wc -l x.probe.sh piped to tail"      'wc -l x.probe.sh | tail'
run 0 "check-suite mention: ls tests/*.probe.sh piped to head"   'ls tests/*.probe.sh | head'
run 0 "check-suite mention: cat pytest.ini piped to head"        'cat pytest.ini | head'
run 0 "check-suite mention: timeout 600 cat pytest.ini to head"  'timeout 600 cat pytest.ini | head -20'
run 0 "check-suite mention: git log -- jest.config.js to head"   'git log -- jest.config.js | head'
run 0 "check-suite mention: grep -rn pytest pyproject.toml"      'grep -rn pytest pyproject.toml | head'
run 0 "check-suite help read: npx vitest --help | grep | head"  'npx vitest --help 2>&1 | grep reporter | head -8'
run 0 "check-suite help read: pytest -h piped to head"          'pytest -h | head -40'
run 0 "check-suite version read: vitest --version piped to tail" 'vitest --version | tail -1'
run 2 "check-suite help control: npx vitest run (no help flag) | head" 'npx vitest run | head -8'
run 2 "check-suite help control: --help-ish word is not a help flag" 'pytest --helpful-plugin | tail'
run 2 "check-suite help control: help read does not exempt git push" 'git push --help | head'
run 2 "check-suite help control: a probe script ignores --help and runs in full" 'bash plugins/x/foo.probe.sh --help | tail -5'
run 2 "check-suite help control: --version beside a span-carried suite still blocks" 'echo "$(pytest tests/)" --version | head'
run 0 "check-suite help read: run-probes.sh --help piped to head" 'bash tests/run-probes.sh --help | head'
run 0 "check-suite help read: cargo test --help piped to head"   'cargo test --help | head'
run 0 "check-suite help read: go test -h piped to head"          'go test -h | head'
run 0 "check-suite help read: a flag-runner stage holding a span stays a flag read" 'pytest --version $(bash a.probe.sh) | head'
# SYG_LOSSY_PIPE_SUITES=0 disables the check-suite family while leaving gh/git on.
printf '%s' 'bash tests/run-probes.sh -j 4 | tail -30' \
  | jq -Rs '{tool_name:"Bash",tool_input:{command:.}}' \
  | SYG_LOSSY_PIPE_SUITES=0 "$HOOK" >/dev/null 2>&1
if [ $? -eq 0 ]; then
  printf 'PASS  (exit 0)  SYG_LOSSY_PIPE_SUITES=0 disables check-suite family\n'
else
  printf 'FAIL  SYG_LOSSY_PIPE_SUITES=0 should allow check-suite truncation\n'
  FAILURES=$((FAILURES + 1))
fi
printf '%s' 'echo gh pr && pytest -q | tail -20' \
  | jq -Rs '{tool_name:"Bash",tool_input:{command:.}}' \
  | SYG_LOSSY_PIPE_SUITES=0 "$HOOK" >/dev/null 2>&1
if [ $? -eq 0 ]; then
  printf 'PASS  (exit 0)  SYG_LOSSY_PIPE_SUITES=0 disables suite rule in python too\n'
else
  printf 'FAIL  SYG_LOSSY_PIPE_SUITES=0 should disable suite rule in python scan\n'
  FAILURES=$((FAILURES + 1))
fi
printf '%s' 'gh pr checks 2000 | tail -30' \
  | jq -Rs '{tool_name:"Bash",tool_input:{command:.}}' \
  | SYG_LOSSY_PIPE_SUITES=0 "$HOOK" >/dev/null 2>&1
if [ $? -eq 2 ]; then
  printf 'PASS  (exit 2)  SYG_LOSSY_PIPE_SUITES=0 keeps gh read rule blocking\n'
else
  printf 'FAIL  SYG_LOSSY_PIPE_SUITES=0 must not disable gh read rule\n'
  FAILURES=$((FAILURES + 1))
fi

# --- long-job runner run × ANY filter (rule name `job`) ---------------------
# `<runner> run NAME -- CMD | grep …` hid a memory-gate refusal the runner
# prints BEFORE the job started; the session read "no output" as "running
# fine". The alias cases use the invented runner name `jobrun`.
run 2 "job: long-job run piped to tail"          'long-job run x -- sleep 1 | tail -5'
run 2 "job: long-job run --heavy piped to grep"  'long-job run x --heavy -- make | grep FAIL'
run 2 "job: path-prefixed runner piped to head"  '/opt/bin/long-job run x -- y | head'
run 2 "job: env-prefixed runner piped to awk"    "env A=1 long-job run x -- y | awk '{print}'"
run_jobs "jobrun run" 2 "job: SYG_LONG_JOB_CMD alias piped to sed" 'jobrun run x -- y | sed -n 1p'
run_jobs "/usr/local/bin/jobrun run" 2 "job: alias from a path value piped to tail" 'jobrun run x -- y | tail'
run 2 "job: substitution arm echo \"\$(long-job run x -- y)\" | tail" 'echo "$(long-job run x -- y)" | tail'
JOB_ERR=$(printf '%s' 'long-job run x -- y | tail' \
  | jq -Rs '{tool_name:"Bash",tool_input:{command:.}}' \
  | "$HOOK" 2>&1 >/dev/null)
if grep -qF "LOSSY PIPE GUARD — long-job runner output filtered" <<<"$JOB_ERR" \
  && grep -qF "Run it UNFILTERED" <<<"$JOB_ERR" \
  && grep -qF "SYG_LONG_JOB_CMD names" <<<"$JOB_ERR" \
  && grep -qF "syg_lossy_pipe_jobs = 0 in .claude/seyag.toml" <<<"$JOB_ERR" \
  && grep -qF "(or SYG_LOSSY_PIPE_JOBS=0 in settings.json env)." <<<"$JOB_ERR"; then
  printf 'PASS  (banner)  job block prints the long-job runner banner and remedies\n'
else
  printf 'FAIL  (banner missing long-job runner header/remedies)  job block banner\n'
  FAILURES=$((FAILURES + 1))
fi
run 0 "job: long-job run unpiped allowed"        'long-job run x -- y'
run 0 "job: long-job run into a pass-through"    'long-job run x -- y | cat'
run 0 "job: long-job status is not run"          'long-job status x | tail'
run 0 "job: long-job log is not run"             'long-job log x | tail'
run 0 "job: argument-position mention allowed"   'echo long-job run | grep run'
run 0 "job: pipe inside the quoted job body"     "long-job run x -- bash -c 'y | tail'"
# TASK-188: runner words inside a quoted for-list item or a quoted argument are data; the pipe
# to a filter belongs to an unrelated command.
run 0 "job: runner words in a quoted for-list item, loop body pipes an echo" 'for c in "long-job run x -- a && b" "y"; do echo "$c" | head -1; done'
run 0 "job: runner words in a quoted -d argument, unrelated command piped" 'backlog task create "t" -d "the long-job run runner named in text" | head -3'
run 0 "job: runner words in a quoted echo argument piped to head" 'echo "long-job run x -- a" | head -1'
run 2 "job: a real runner after an unrelated command still blocks" 'echo hi; long-job run x -- a | head -1'
# TASK-652: judge runners inside loop/compound bodies and loop-level pipes (`done | <lossy>`).
# AC #1: inside loop / compound body
run 2 "job: a real runner in a for-loop body piped to a filter blocks" 'for c in a b; do long-job run x -- $c | tail -1; done'
run 2 "job: runner in a while-loop body piped to grep blocks" 'while read -r c; do long-job run x -- $c | grep FAIL; done'
run 2 "job: runner in an if-then body piped to tail blocks" 'if true; then long-job run x -- a | tail -1; fi'
run 2 "job: runner in a brace group piped to tail blocks" '{ long-job run x -- a | tail -1; }'
run 2 "job: negated runner piped to tail blocks" '! long-job run x -- a | tail -1'
run_jobs "jobrun run" 2 "job: alias in a for-loop body piped to tail blocks" 'for c in a b; do jobrun run x -- $c | tail -1; done'
run 2 "check-suite: pytest in a for-loop body piped to tail blocks" 'for t in a b; do pytest $t | tail -5; done'
run 0 "check-suite help read: pytest --help in a for-loop body piped to head passes" 'for t in a b; do pytest --help | head -5; done'
run 0 "job: echo mentioning runner inside a for-loop body passes" 'for c in a b; do echo long-job run | grep run; done'
run 0 "job: do_tool mentioning runner passes (word boundary)" 'do_tool long-job run | tail -1'
# AC #2: loop-level pipe (`done | <lossy>`)
run 2 "job: for-loop with runner in body piped to tail blocks" 'for c in a b; do long-job run x -- $c; done | tail -1'
run 2 "job: multi-line for-loop with runner piped to tail blocks" $'for c in a b; do\n  long-job run x -- $c\ndone | tail -1'
run 2 "job: for-loop with runner piped via |& blocks" 'for c in a b; do long-job run x -- $c; done |& tail -1'
run 2 "job: for-loop with runner, done 2>&1 piped to grep blocks" 'for c in a b; do long-job run x -- $c; done 2>&1 | grep FAIL'
run 2 "job: for-loop with runner piped through pass-through to tail blocks" 'for c in a b; do long-job run x -- $c; done | cat | tail -1'
run 2 "job: c-style for-loop with runner piped to head blocks" 'for ((i=0; i<3; i++)); do long-job run x -- $i; done | head -5'
run 2 "job: piped-in while-read loop with runner piped to tail blocks" 'cat list | while read -r c; do long-job run x -- $c; done | tail -1'
run 2 "job: until-loop with runner piped to tail blocks" 'until test -f /tmp/stop; do long-job run x -- a; done | tail -1'
run 2 "job: select-loop with runner piped to tail blocks" 'select c in a b; do long-job run x -- $c; done | tail -1'
run 2 "job: runner in while-condition with piped loop blocks" 'while long-job run x -- a; do :; done | tail -1'
run 2 "job: piped-in runner in while-condition with piped loop blocks" 'cat list | while long-job run x -- a; do :; done | tail -1'
run 2 "job: comment line with '; done' does not pop enclosing loop" $'for c in a b; do\n  # build; done later\n  long-job run x -- $c\ndone | tail -1'
run 2 "gh: while-condition inner pipe into piped loop over-blocks (documented)" 'while gh pr view 1 | grep -q open; do sleep 5; done | tail -1'
run 2 "job: nested loop outer piped to tail blocks" 'for a in 1; do for b in 2; do long-job run x -- $b; done; done | tail -1'
run 2 "job: loop inside command substitution piped to tail blocks" 'x=$(for c in a b; do long-job run x -- $c; done | tail -1)'
run_jobs "jobrun run" 2 "job: alias inside piped for-loop blocks" 'for c in a b; do jobrun run x -- $c; done | tail -1'
run 2 "git: for-loop with git push piped to tail blocks" 'for b in a b; do git push origin $b; done | tail -1'
run 2 "gh: for-loop with gh pr view piped to tail blocks" 'for n in 1 2; do gh pr view $n; done | tail -1'
run 0 "gh: for-loop with gh pr view piped to grep passes (predicate)" 'for n in 1 2; do gh pr view $n; done | grep title'
run 2 "check-suite: for-loop with pytest piped to tail blocks" 'for t in a b; do pytest $t; done | tail -5'
run 0 "check-suite: for-loop with pytest piped to grep passes (predicate)" 'for t in a b; do pytest $t; done | grep FAIL'
run 0 "check-suite: for-loop with pytest --help piped to head passes" 'for t in a b; do pytest --help; done | head -5'
run 0 "job: unpiped for-loop with runner passes" 'for c in a b; do long-job run x -- $c; done'
run 0 "job: for-loop with runner piped to pass-through cat passes" 'for c in a b; do long-job run x -- $c; done | cat'
run 0 "job: unpiped runner before unrelated piped loop passes" 'long-job run x -- a; for c in 1 2; do echo $c; done | tail -1'
run 0 "job: unpiped inner loop before unrelated piped loop passes" 'for a in 1; do long-job run x -- $a; done; for c in 1 2; do echo $c; done | tail -1'
run 0 "job: quoted runner words in for-list of piped loop passes" 'for c in "long-job run x -- a && b" "y"; do echo "$c"; done | head -1'
run 0 "job: unquoted runner words in for-list of piped loop passes" 'for c in long-job run; do echo $c; done | tail -1'
run 0 "git: unquoted git push in nested for-list of piped loop passes" 'for a in 1; do for b in git push; do echo $b; done; done | tail -1'
run 0 "git: commented git push in piped loop body passes" $'for c in a b; do\n  # git push origin main\n  echo "$c"\ndone | tail -1'
run 0 "job: echo done inside piped loop with no runner passes" 'for c in a b; do echo done; done | tail -1'
run 0 "job: alias not armed when SYG_LONG_JOB_CMD unset" 'jobrun run x -- y | tail'
# SYG_LOSSY_PIPE_JOBS=0 disables the job family while leaving the others on.
printf '%s' 'long-job run x -- y | tail' \
  | jq -Rs '{tool_name:"Bash",tool_input:{command:.}}' \
  | SYG_LOSSY_PIPE_JOBS=0 "$HOOK" >/dev/null 2>&1
if [ $? -eq 0 ]; then
  printf 'PASS  (exit 0)  SYG_LOSSY_PIPE_JOBS=0 disables the job family\n'
else
  printf 'FAIL  SYG_LOSSY_PIPE_JOBS=0 should allow long-job run truncation\n'
  FAILURES=$((FAILURES + 1))
fi
# `echo gh pr` passes the bash pre-filter, so this pins the python-side toggle.
printf '%s' 'echo gh pr && long-job run x -- y | tail' \
  | jq -Rs '{tool_name:"Bash",tool_input:{command:.}}' \
  | SYG_LOSSY_PIPE_JOBS=0 "$HOOK" >/dev/null 2>&1
if [ $? -eq 0 ]; then
  printf 'PASS  (exit 0)  SYG_LOSSY_PIPE_JOBS=0 disables the job rule in python too\n'
else
  printf 'FAIL  SYG_LOSSY_PIPE_JOBS=0 should disable the job rule in python scan\n'
  FAILURES=$((FAILURES + 1))
fi
printf '%s' 'git push | tail' \
  | jq -Rs '{tool_name:"Bash",tool_input:{command:.}}' \
  | SYG_LOSSY_PIPE_JOBS=0 "$HOOK" >/dev/null 2>&1
if [ $? -eq 2 ]; then
  printf 'PASS  (exit 2)  SYG_LOSSY_PIPE_JOBS=0 keeps the git rule blocking\n'
else
  printf 'FAIL  SYG_LOSSY_PIPE_JOBS=0 must not disable the git rule\n'
  FAILURES=$((FAILURES + 1))
fi
printf '%s' 'for c in a b; do long-job run x -- $c; done | tail -1' \
  | jq -Rs '{tool_name:"Bash",tool_input:{command:.}}' \
  | SYG_LOSSY_PIPE_JOBS=0 "$HOOK" >/dev/null 2>&1
if [ $? -eq 0 ]; then
  printf 'PASS  (exit 0)  SYG_LOSSY_PIPE_JOBS=0 disables loop-piped job rule\n'
else
  printf 'FAIL  SYG_LOSSY_PIPE_JOBS=0 should allow loop-piped long-job run truncation\n'
  FAILURES=$((FAILURES + 1))
fi

# --- rule 1 widen: listed state-changing commands × ANY filter -------------
# A listed word is treated exactly like git commit/push: any filter
# downstream blocks. Off by default: unset or empty leaves only git.
# Fixture tokens are INVENTED (`stamp-cli`, `db:seed`) — this is a public
# repo; never name a real machine-local tool here.
run 0 "state: var unset, listed-shape command passes" 'stamp-cli init --force | tail -5'
run_state '' 0 "state: empty list passes" 'stamp-cli init --force | tail -5'
run_state $'\t\n  ' 0 "state: whitespace-only list passes (both layers collapse to no list)" 'stamp-cli init --force | tail -5'
run_state 'stamp-cli' 2 "state: listed command piped to tail blocks" 'stamp-cli init --force | tail -5'
run_state 'stamp-cli' 2 "state: grep selection blocks too (rule 1 ANY-filter family)" 'stamp-cli init | grep -i error'
run_state 'stamp-cli' 2 "state: filter behind a pass-through stage" 'stamp-cli init | cat | tail -5'
run_state 'stamp-cli' 2 "state: pipe-amp shorthand" 'stamp-cli init |& grep fatal'
run_state 'stamp-cli' 2 "state: uppercase target and filter" 'STAMP-CLI INIT | TAIL -5'
run_state 'stamp-cli' 0 "state: unlisted sibling token passes (exact tokens)" 'stamp-cli-edit config | tail -5'
run_state 'stamp-cli' 0 "state: word-prefixed token passes (exact tokens)" 'pstamp-cli init | tail -5'
run_state 'stamp-cli' 0 "state: unlisted read-only command piped passes" 'cat notes.txt | tail -5'
run_state 'stamp-cli' 2 "state: git rule still armed with the list set" 'git push | tail'
run_state 'stamp-cli' 0 "state: filter on a different segment passes" 'stamp-cli init && ls -la | head -3'
run_state 'stamp-cli db:seed' 2 "state: multi-entry list, first entry blocks" 'stamp-cli init | tail -5'
run_state 'stamp-cli db:seed' 2 "state: multi-entry list, second entry blocks" 'pnpm ops db:seed | tail -3'
run_state $'stamp-cli\tdb:seed' 2 "state: tab-separated list" 'db:seed x | tail -3'
run_state $'stamp-cli\ndb:seed' 2 "state: newline-separated list" 'stamp-cli init | tail -5'
# The unpiped `noop-cli` passes the bash fast path, so python's split runs on this row.
run_state $'stamp-cli\xc2\xa0db:seed noop-cli' 0 "state: NBSP is not a separator (one dead token, documented)" 'noop-cli x; stamp-cli init | tail -5'
run_state 'stamp-cli' 0 "state: listed command unpiped passes" 'stamp-cli init --force'
run_state 'a.b-cli wxyz' 2 "state: regex metachar in token matches literally" 'a.b-cli x | tail -5'
run_state 'a.b-cli wxyz' 0 "state: re.escape holds: dot does not match another char" 'wxyz; aXb-cli x | tail -5'
run_state 's' 2 "state: one-char token collides with the quote placeholder (accepted, documented)" 'echo "notes" | tail -5'
run_state 'db:seed' 2 "state: wrapper-style token mid-invocation" 'pnpm ops db:seed | tail -3'
run_state 'db:seed' 2 "state: quoted substitution carries the token" 'echo "$(pnpm ops db:seed)" | tail -5'
run_state 'db:seed' 0 "state: quoted prose mentioning the token is data" 'echo "run db:seed after migrate" | tail -3'
run_state 'db:seed' 2 "state: unquoted prose mention blocks (accepted over-block)" 'echo run db:seed then verify | tail -3'
STATE_ERR=$(printf '%s' 'stamp-cli init | tail' \
  | jq -Rs '{tool_name:"Bash",tool_input:{command:.}}' \
  | SYG_LOSSY_PIPE_STATE_CMDS="stamp-cli" "$HOOK" 2>&1 >/dev/null); STATE_RC=$?
if [ "$STATE_RC" -eq 2 ] \
  && grep -qF "LOSSY PIPE GUARD — state-changing command output filtered" <<<"$STATE_ERR" \
  && grep -qF "Run it UNFILTERED" <<<"$STATE_ERR" \
  && grep -qF "SYG_LOSSY_PIPE_STATE_CMDS" <<<"$STATE_ERR" \
  && grep -qF "stopped the WHOLE command" <<<"$STATE_ERR"; then
  printf 'PASS  (banner)  state block prints the state-command banner and remedies\n'
else
  printf 'FAIL  (banner missing state header/remedies)  state block banner\n'
  FAILURES=$((FAILURES + 1))
fi

# --- gate family (rule 5): a gate piped to a filter whose status is consumed ---
# run_gate <env-assignment|-> <expected-exit> <label> <command> — the same check
# with one env assignment (`NAME=value`, `-` for none) applied for this call.
run_gate() {
  local envspec="$1" expected="$2" label="$3" cmd="$4"
  local -a envs=()
  [ "$envspec" != "-" ] && envs=("$envspec")
  jq -n --arg c "$cmd" '{tool_name:"Bash",tool_input:{command:$c}}' \
    | env "${envs[@]}" "$HOOK" >/dev/null 2>&1
  local actual=$?
  if [ "$actual" -eq "$expected" ]; then
    printf 'PASS  (exit %d)  %s\n' "$actual" "$label"
  else
    printf 'FAIL  (exit %d, expected %d)  %s\n' "$actual" "$expected" "$label"
    FAILURES=$((FAILURES + 1))
  fi
}
run_gate - 2 "gate: mem-gate | tail && go blocks" 'mem-gate | tail -1 && echo go'
run_gate - 2 "gate: load-gate | grep || exit blocks" 'load-gate | grep -q go || exit 1'
run_gate - 2 "gate: if-condition pipeline blocks" 'if mem-gate | grep -q ok; then echo go; fi'
run_gate - 2 "gate: while-condition pipeline blocks" 'while load-gate | grep -q busy; do sleep 1; done'
run_gate - 2 "gate: negated if-condition blocks" 'if ! mem-gate | grep -q ok; then echo stop; fi'
run_gate - 2 "gate: claude-usage --ok | tail && blocks" 'claude-usage --ok | tail -1 && echo go'
run_gate - 2 "gate: gate-run | sed && blocks" 'gate-run x | sed s/a/b/ && echo go'
run_gate - 2 "gate: pass-through stage then filter blocks" 'mem-gate | cat | tail -1 && echo go'
run_gate - 2 "gate: pipe-amp shorthand blocks" 'mem-gate |& tail -1 && echo go'
run_gate - 2 "gate: uppercase gate and filter block" 'MEM-GATE | TAIL -1 && echo go'
run_gate - 2 "gate: gate later in a chain blocks" 'cd x && mem-gate | tail -1 && echo go'
run_gate - 2 "gate: multi-line chain blocks" $'echo a\nmem-gate | tail -1 && echo go'
run_gate SYG_LOSSY_PIPE_GATE_CMDS=my-gate 2 "gate: knob-listed custom token blocks" 'my-gate | tail -1 && run'
run_gate SYG_LOSSY_PIPE_GATE_CMDS=my-gate 0 "gate: knob replaces the default list" 'mem-gate | tail -1 && echo go'
run_gate - 0 "gate: unlisted custom token passes (knob unset)" 'my-gate | tail -1 && run'
run_gate - 0 "gate: unpiped gate chain passes" 'mem-gate && echo go'
run_gate - 0 "gate: piped gate with no consumer passes" 'mem-gate | tail -1'
run_gate - 0 "gate: piped gate ended by semicolon passes" 'mem-gate | tail -1; echo done'
run_gate - 0 "gate: piped gate ended by newline passes" $'mem-gate | tail -1\necho done'
run_gate - 0 "gate: piped gate only PRECEDED by && passes" 'echo a && mem-gate | tail -1'
run_gate - 0 "gate: set -o pipefail before exempts" 'set -o pipefail; mem-gate | tail -1 && echo go'
run_gate - 0 "gate: set -euo pipefail before exempts" 'set -euo pipefail; load-gate | grep -q go || exit 1'
run_gate - 0 "gate: set -o errexit -o pipefail before exempts" 'set -o errexit -o pipefail; mem-gate | tail -1 && echo go'
run_gate - 0 "gate: pipefail set in the same && chain exempts" 'set -o pipefail && mem-gate | tail -1 && echo go'
run_gate - 2 "gate: pipefail set AFTER the pipeline does not exempt" 'mem-gate | tail -1 && echo go; set -o pipefail'
run_gate - 2 "gate: set -e without pipefail does not exempt" 'set -e; mem-gate | tail -1 && echo go'
run_gate SYG_LOSSY_PIPE_GATES=0 0 "gate: toggle off passes" 'mem-gate | tail -1 && echo go'
run_gate SYG_LOSSY_PIPE_GATE_CMDS= 0 "gate: set-but-empty list passes" 'mem-gate | tail -1 && echo go'
run_gate - 0 "gate: quoted prose is inert data" 'echo "mem-gate | tail -1 && go"'
run_gate - 0 "gate: sibling token with a dash suffix passes" 'mem-gate-x | tail -1 && echo go'
run_gate - 0 "gate: gate in argument position of a non-gate stage still needs a filter" 'echo hi | mem-gate && echo go'
run_gate - 2 "gate: brace group then && blocks" '{ mem-gate | tail -1; } && go'
run_gate - 2 "gate: brace group then || blocks" '{ load-gate | grep -q go; } || exit 1'
run_gate - 2 "gate: brace group as if-condition blocks" 'if { mem-gate | grep -q ok; }; then echo y; fi'
run_gate - 0 "gate: brace group then ; passes" '{ mem-gate | tail -1; }; go'
run_gate - 0 "gate: reader cat of a gate file passes" 'cat bin/claude-usage | grep foo && echo ok'
run_gate - 0 "gate: reader git grep for a gate name passes" 'git grep claude-usage | head -3 && echo ok'
run_gate - 0 "gate: reader git -C log then pass-throughs passes" 'git -C /x log -- bin/mem-gate | cat | tail -1 && echo ok'
run_gate - 0 "gate: reader grep on a gate file as if-condition passes" 'if grep -c x bin/load-gate | grep -q 1; then echo y; fi'
run_gate - 2 "gate: reader feeding a shell still blocks" 'cat bin/mem-gate | bash | tail -1 && echo go'
run_gate - 2 "gate: reader check does not cover a bash-run gate" 'bash bin/mem-gate | tail -1 && echo go'
run_gate - 2 "gate: reader check does not cover a timeout-run gate" 'timeout 5 mem-gate | tail -1 && echo go'
run_gate - 2 "gate: reader check does not cover a path-run gate" './bin/mem-gate | tail -1 && echo go'
run_gate - 2 "gate: reader upstream of a piped gate blocks" 'cat log | mem-gate | tail -1 && echo go'
run_gate - 2 "gate: reader list excludes git bisect" 'git bisect run mem-gate | tail -1 && echo go'
run_gate - 2 "gate: reader then a background & does not hide a gate" 'cat x & mem-gate | tail -1 && echo go'
run_gate - 2 "gate: reader on a process substitution still blocks" 'cat <(mem-gate) | tail -1 && echo go'
run_gate - 0 "gate: reader with 2>&1 still passes" 'cat bin/mem-gate 2>&1 | tail -1 && echo ok'
run_gate - 2 "gate: reader feeding awk system() blocks" "ls bin/mem-gate | awk '{system(\$0)}' | tail -1 && echo go"
run_gate - 2 "gate: reader feeding sed e blocks" 'cat bin/mem-gate | sed e | tail -1 && echo go'
run_gate - 2 "gate: reader feeding a plain sed over-blocks (sed can run its input)" 'cat bin/mem-gate | sed -n 1,5p && echo ok'
run_gate - 2 "gate: git grep -O runs a program, blocks" 'git grep -Osh mem-gate | tail -1 && echo go'
run_gate - 2 "gate: git grep bundled -nO blocks" 'git grep -nOsh mem-gate | tail -1 && echo go'
run_gate - 2 "gate: git grep -3O, a context count bundled before -O, blocks" 'git grep -3Osh mem-gate | tail -1 && echo go'
run_gate - 2 "gate: git grep bundled -n3O blocks" 'git grep -n3Osh mem-gate | tail -1 && echo go'
run_gate - 0 "gate: git grep -n3 with no -O still passes" 'git grep -n3 mem-gate | head -3 && echo ok'
run_gate - 0 "gate: git grep -3o (digit bundle, lowercase -o) still passes" 'git grep -3o mem-gate | head -3 && echo ok'
run_gate - 2 "gate: git grep --open-files-in-pager blocks" 'git grep --open-files-in-pager=sh mem-gate | tail -1 && echo go'
run_gate - 2 "gate: git grep abbreviated --open blocks" 'git -C /x grep --open=sh mem-gate | tail -1 && echo go'
run_gate - 0 "gate: git grep -o (only-matching) still passes" 'git grep -o mem-gate | head -3 && echo ok'
run_gate - 0 "gate: git grep --only-matching still passes" 'git grep --only-matching mem-gate | head -3 && echo ok'
run_gate - 2 "gate: git grep single-quoted -O blocks" "git grep '-Osh' mem-gate | tail -1 && echo go"
run_gate - 2 "gate: git grep double-quoted --open-files-in-pager blocks" 'git grep "--open-files-in-pager=sh" mem-gate | tail -1 && echo go'
run_gate - 2 "gate: git grep partly quoted -O blocks" "git grep -'O'sh mem-gate | tail -1 && echo go"
run_gate - 0 "gate: git grep quoted -n still passes" "git grep '-n' mem-gate | head -3 && echo ok"
run_gate - 2 "gate: git grep ANSI-C quoted -O blocks" "git grep \$'-Osh' mem-gate | tail -1 && echo go"
run_gate - 2 "gate: git grep ANSI-C escaped dash blocks" "git grep \$'\\x2dOsh' mem-gate | tail -1 && echo go"
run_gate - 2 "gate: git grep locale-quoted --open blocks" 'git grep $"--open-files-in-pager=sh" mem-gate | tail -1 && echo go'
run_gate - 2 "gate: a -O word elsewhere over-blocks a git grep" 'curl -O u; git grep mem-gate | head -3 && echo ok'
run_gate - 2 "gate: reader feeding sort over-blocks (sort can run a program)" 'cat bin/mem-gate | sort | tail -1 && echo go'
run_gate - 0 "gate: reader then keep-tail passes" 'cat bin/mem-gate | keep-tail 3 && echo ok'
run_gate - 0 "gate: head as the first reader passes" 'head -5 bin/mem-gate | grep x && echo ok'
run_gate - 0 "gate: tail as the first reader passes" 'tail -5 bin/mem-gate | grep x && echo ok'
run_gate - 2 "gate: git family verdict unchanged" 'git push | tail'
GIT_FAMILY_ERR=$(printf '%s' 'git push | tail' \
  | jq -Rs '{tool_name:"Bash",tool_input:{command:.}}' \
  | "$HOOK" 2>&1 >/dev/null)
if grep -qF "LOSSY PIPE GUARD — commit/push output filtered" <<<"$GIT_FAMILY_ERR"; then
  printf 'PASS  (banner)  git family block still prints the git banner\n'
else
  printf 'FAIL  (banner missing git header)  git family banner\n'
  FAILURES=$((FAILURES + 1))
fi

# --- gate discards (rule 5 sub-check, TASK-439): `;`/newline throws the gate's
# verdict away before a launch ---
run_gate - 2 "gate-discard: piped gate; suite launch blocks" 'mem-gate | tail -1; bash tests/run-probes.sh -j 0'
run_gate - 2 "gate-discard: piped gate; long-job launch blocks" 'mem-gate | tail -n 1; long-job run x -- make'
run_gate - 2 "gate-discard: unpiped gate; pytest launch blocks" 'mem-gate; pytest -q'
run_gate SYG_LOSSY_PIPE_GATE_LAUNCH_CMDS=my-launch 2 "gate-discard: knob-listed launch word blocks" 'mem-gate | tail -1; my-launch go'
run_gate - 2 "gate-discard: newline form blocks" $'mem-gate | tail -1\npytest -q'
run_gate - 2 "gate-discard: launch two segments later blocks" 'mem-gate | tail -1; cd x; pytest -q'
run_gate - 2 "gate-discard: and-list guards only an echo, then launch blocks" 'mem-gate && echo ok; pytest -q'
run_gate - 2 "gate-discard: || true swallows the verdict, then launch blocks" 'mem-gate || true; pytest -q'
run_gate - 2 "gate-discard: and-list then newline launch blocks" $'mem-gate && echo ok\npytest -q'
run_gate - 0 "gate-discard: && x || exit 1 honours the verdict" 'mem-gate && echo ok || exit 1; pytest -q'
run_gate - 0 "gate-discard: || return 1 honours the verdict" 'mem-gate || return 1; pytest -q'
run_gate - 0 "gate-discard: launch inside the and-or list passes" 'mem-gate && pytest -q; echo done'
run_gate - 2 "gate-discard: set -e does not cover an and-list" 'set -e; mem-gate && echo ok; pytest -q'
run_gate - 2 "gate-discard: set -e does not cover || true" 'set -e; mem-gate || true; pytest -q'
run_gate - 2 "gate-discard: set -euo pipefail does not cover an and-list" 'set -euo pipefail; mem-gate && echo ok; pytest -q'
run_gate - 0 "gate-discard: set -o errexit before a bare gate passes" 'set -o errexit; mem-gate; pytest -q'
run_gate - 2 "gate-discard: echo rc=\$? is not a status test" 'mem-gate; echo rc=$?; pytest -q'
run_gate - 2 "gate-discard: echo \$? in the and-list is not a status test" 'mem-gate && echo $?; pytest -q'
run_gate - 0 "gate-discard: [ \$? ] test honours the verdict" 'mem-gate; [ $? -eq 0 ] && pytest -q'
run_gate - 0 "gate-discard: (( \$? )) test honours the verdict" 'mem-gate; (( $? == 0 )) && pytest -q'
run_gate - 0 "gate-discard: local rc=\$? capture honours the verdict" 'mem-gate; local rc=$?; [ $rc -eq 0 ] && pytest -q'
run_gate - 2 "gate-discard: piped gate's \$? is the filter's, not the gate's" 'mem-gate | tail -1; rc=$?; [ $rc -eq 0 ] && pytest -q'
run_gate - 0 "gate-discard: piped gate PIPESTATUS test honours the verdict" 'mem-gate | tail -1; [ ${PIPESTATUS[0]} -eq 0 ] && pytest -q'
run_gate - 2 "gate-discard: launch after || runs on STOP, blocks" 'mem-gate || pytest -q; echo done'
run_gate - 0 "gate-discard: pipe-less non-gate chain passes" 'git status; git log'
run_gate - 0 "gate-discard: pipe-less gate chain with no launch passes" 'mem-gate; echo hi'
run_gate - 0 "gate-discard: || { echo; exit 1; } group honours the verdict" 'mem-gate || { echo fail; exit 1; }; pytest -q'
run_gate - 0 "gate-discard: multi-line || { ...; exit 1; } group honours" $'mem-gate || { echo fail >&2; exit 1; }\npytest -q'
run_gate - 0 "gate-discard: || { return 1; } group honours the verdict" 'mem-gate || { return 1; }; pytest -q'
run_gate - 0 "gate-discard: \${x} in a group is not its closer" 'mem-gate || { echo ${x}; exit 1; }; pytest -q'
run_gate - 2 "gate-discard: || { echo; } group without exit blocks" 'mem-gate || { echo fail; }; pytest -q'
run_gate - 2 "gate-discard: || ( ...; exit 1 ) subshell does not stop the outer shell" 'mem-gate || (echo f; exit 1); pytest -q'
run_gate - 2 "gate-discard: gate in an if body blocks" 'if x; then mem-gate; pytest -q; fi'
run_gate - 2 "gate-discard: gate in a for body blocks" 'for t in a; do mem-gate; pytest -q; done'
run_gate - 0 "gate-discard: if-condition gate still passes" 'if mem-gate; then pytest -q; fi'
run_gate - 0 "gate-discard: quoted \"\$?\" test honours the verdict" 'mem-gate; [ "$?" -eq 0 ] || exit 1; pytest -q'
run_gate - 0 "gate-discard: quoted rc=\"\$?\" capture then test honours" 'mem-gate; rc="$?"; [ $rc -eq 0 ] && pytest -q'
run_gate - 2 "gate-discard: launch in a for-loop body blocks" 'mem-gate; for t in a b; do pytest $t; done'
run_gate - 2 "gate-discard: launch in a while body blocks" 'mem-gate; while true; do pytest -q; done'
run_gate - 0 "gate-discard: if [ \$? ] test then exit honours the verdict" 'mem-gate; if [ $? -ne 0 ]; then exit 1; fi; pytest -q'
run_gate - 0 "gate-discard: if [[ \$? ]] test then exit honours the verdict" 'mem-gate; if [[ $? != 0 ]]; then exit 1; fi; pytest -q'
run_gate - 0 "gate-discard: KNOWN GAP bare rc=\$? capture with no test is exempt" 'mem-gate; rc=$?; pytest -q'
run_gate - 2 "gate-discard: launch after an in-list launch blocks" 'mem-gate && pytest a; pytest b'
run_gate - 0 "gate-discard: || exit 1 then two launches passes" 'mem-gate || exit 1; pytest a; pytest b'
run_gate - 2 "gate-discard: set -e does not cover a negated gate" 'set -e; ! mem-gate; pytest -q'
run_gate - 0 "gate-discard: piped gate; cat read passes" 'mem-gate | tail -1; cat out.txt'
run_gate - 0 "gate-discard: gate && launch passes" 'mem-gate && pytest -q'
run_gate - 0 "gate-discard: gate || exit 1; launch passes" 'mem-gate || exit 1; pytest -q'
run_gate - 0 "gate-discard: captured rc=\$? then test passes" 'mem-gate; rc=$?; [ $rc -eq 0 ] && pytest -q'
run_gate - 0 "gate-discard: set -e before an unpiped gate passes" 'set -e; mem-gate; pytest -q'
run_gate - 2 "gate-discard: set -e alone does not cover a piped gate" 'set -e; mem-gate | tail -1; pytest -q'
run_gate - 0 "gate-discard: set -eo pipefail covers a piped gate" 'set -eo pipefail; mem-gate | tail -1; pytest -q'
run_gate - 0 "gate-discard: gate as an if condition passes" 'if mem-gate; then pytest -q; fi'
run_gate - 0 "gate-discard: gate in argument position passes" 'echo mem-gate; pytest -q'
run_gate SYG_LOSSY_PIPE_GATE_DISCARDS=0 0 "gate-discard: toggle off passes" 'mem-gate; pytest -q'
run_gate SYG_LOSSY_PIPE_GATES=0 0 "gate-discard: gate family off passes" 'mem-gate; pytest -q'
run_gate - 0 "gate-discard: unlisted launch word passes (knob unset)" 'mem-gate; my-launch go'
run_gate - 0 "gate-discard: if-gate-then-launch in a for body passes" 'for i in 1 2; do if mem-gate; then pytest -q; fi; done'
run_gate - 0 "gate-discard: if-gate-then-launch in a while body passes" 'while true; do if mem-gate; then pytest -q; break; fi; sleep 5; done'
run_gate - 0 "gate-discard: if-gate-then-launch in a multi-line loop passes" $'for i in 1 2; do\n  if mem-gate; then\n    pytest -q\n  fi\ndone'
run_gate - 0 "gate-discard: if-gate-then-launch in a then and an else body passes" 'if x; then if mem-gate; then pytest a; fi; else if mem-gate; then pytest b; fi; fi'
run_gate - 0 "gate-discard: wait-for-the-gate loop in a for body passes" 'for t in a b; do while ! mem-gate; do sleep 5; done; pytest $t; done'
run_gate - 2 "gate-discard: bare gate then launch in a while body blocks" 'while true; do mem-gate; pytest -q; done'
run_gate - 2 "gate-discard: bare gate in a loop's then body blocks" 'for t in a; do if x; then mem-gate; pytest -q; fi; done'
run_gate - 2 "gate: piped if-condition in a loop body blocks" 'for t in a; do if mem-gate | tail -1; then echo go; fi; done'
run_gate SYG_LOSSY_PIPE_GATE_LAUNCH_CMDS=my-launch 0 "gate-discard: gate && launch in a loop, then a status read passes" 'while [ ! -s f ]; do mem-gate >/dev/null 2>&1 && my-launch go; [ -s f ] || sleep 20; done; my-launch status x'
run_gate SYG_LOSSY_PIPE_GATE_LAUNCH_CMDS=my-launch 0 "gate-discard: a launch word's help read is not a launch" 'mem-gate; my-launch --help'
run_gate SYG_LOSSY_PIPE_GATE_LAUNCH_CMDS=my-launch 2 "gate-discard: a status read does not hide a later launch" 'mem-gate; my-launch status x; my-launch go'
run_gate SYG_LOSSY_PIPE_GATE_LAUNCH_CMDS=my-launch 2 "gate-discard: a name starting with a read verb is a launch" 'mem-gate; my-launch status-page'

# --- TASK-620: wait-loop exhaustion blocks, launch --help reads, bounded exit-on-failure ---
# Item 1: bounded wait loops that run out of tries and launch anyway block.
run_gate - 2 "gate-discard: for-in wait loop falling through to launch blocks" 'for i in 1 2 3; do if mem-gate; then break; fi; sleep 5; done; pytest -q'
run_gate - 2 "gate-discard: c-style for wait loop falling through blocks" 'for ((i=0; i<5; i++)); do if mem-gate; then break; fi; sleep 5; done; pytest -q'
run_gate - 2 "gate-discard: counted while loop with if-gate break blocks" 'while [ $i -lt 5 ]; do if mem-gate; then break; fi; i=$((i+1)); sleep 5; done; pytest -q'
run_gate - 2 "gate-discard: until gate || count bound blocks" 'until mem-gate || [ $i -ge 5 ]; do i=$((i+1)); sleep 5; done; pytest -q'
run_gate - 2 "gate-discard: until count bound || gate blocks" 'until [ $i -ge 5 ] || mem-gate; do i=$((i+1)); sleep 5; done; pytest -q'
run_gate - 2 "gate-discard: while ! gate && count bound blocks" 'while ! mem-gate && [ $i -lt 5 ]; do i=$((i+1)); sleep 5; done; pytest -q'
run_gate - 2 "gate-discard: while count bound && ! gate blocks" 'while [ $i -lt 5 ] && ! mem-gate; do i=$((i+1)); sleep 5; done; pytest -q'
run_gate - 2 "gate-discard: while ! gate with break inside body blocks" 'while ! mem-gate; do i=$((i+1)); [ $i -ge 5 ] && break; sleep 5; done; pytest -q'
run_gate - 2 "gate-discard: until gate with break inside body blocks" 'until mem-gate; do i=$((i+1)); [ $i -ge 5 ] && break; sleep 5; done; pytest -q'
run_gate - 2 "gate-discard: non-negated while gate exits on STOP, blocks" 'while mem-gate; do sleep 5; done; pytest -q'
run_gate - 2 "gate-discard: piped while ! gate without pipefail blocks" 'while ! mem-gate | cat; do sleep 5; done; pytest -q'
run_gate - 2 "gate-discard: for loop with && { ok=1; break; } and no guard blocks" 'for i in 1 2 3; do mem-gate && { ok=1; break; }; sleep 5; done; pytest -q'
run_gate - 2 "gate-discard: exit in if-gate success arm does not guard failure" 'for i in 1 2 3; do if mem-gate; then exit 0; fi; sleep 5; done; pytest -q'
run_gate - 2 "gate-discard: exit in && success arm does not guard failure" 'for i in 1 2 3; do mem-gate && exit 0; sleep 5; done; pytest -q'
run_gate - 2 "gate-discard: subshell exit after exhausted loop blocks" 'for i in 1 2 3; do if mem-gate; then break; fi; sleep 5; done; (exit 1); pytest -q'
run_gate - 2 "gate-discard: || (subshell exit) after exhausted loop blocks" 'for i in 1 2 3; do if mem-gate; then break; fi; sleep 5; done; [ "$ok" = 1 ] || (echo fail; exit 1); pytest -q'
run_gate - 2 "gate-discard: different gate || exit 1 does not excuse exhausted mem-gate" 'for i in 1 2 3; do if mem-gate; then break; fi; sleep 5; done; load-gate || exit 1; pytest -q'
run_gate - 2 "gate-discard: discarded fresh gate after exhausted loop blocks" 'for i in 1 2 3; do if mem-gate; then break; fi; sleep 5; done; mem-gate; pytest -q'
run_gate - 2 "gate-discard: second unguarded launch after if [ ok = 1 ] ... fi blocks" 'for i in 1 2 3; do if mem-gate; then ok=1; break; fi; sleep 5; done; if [ "$ok" = 1 ]; then pytest a; fi; pytest b'
run_gate - 2 "gate-discard: second unguarded launch after [ ok = 1 ] && launch; blocks" 'for i in 1 2 3; do if mem-gate; then ok=1; break; fi; sleep 5; done; [ "$ok" = 1 ] && pytest a; pytest b'
run_gate - 2 "gate-discard: bare discarded gate in loop with post-loop exit still blocks" 'for i in 1 2 3; do mem-gate; sleep 5; done; [ "$ok" = 1 ] || exit 1; pytest -q'
run_gate - 2 "gate-discard: non-loop unrelated if exit does not honour gate" 'mem-gate; if [ -f foo ]; then exit 1; fi; pytest -q'

# Item 2: launch word --help / -h / --version reads (before -- in launch stage).
run_gate SYG_LOSSY_PIPE_GATE_LAUNCH_CMDS=my-launch 0 "gate-discard: my-launch run --help is not a launch" 'mem-gate; my-launch run --help'
run_gate SYG_LOSSY_PIPE_GATE_LAUNCH_CMDS=my-launch 0 "gate-discard: my-launch --flag --help is not a launch" 'mem-gate; my-launch --flag --help'
run_gate SYG_LOSSY_PIPE_GATE_LAUNCH_CMDS=my-launch 0 "gate-discard: my-launch run -h is not a launch" 'mem-gate; my-launch run -h'
run_gate - 0 "gate-discard: long-job run --help is not a launch" 'mem-gate; long-job run --help'
run_gate - 0 "gate-discard: long-job run -h is not a launch" 'mem-gate; long-job run -h'
run_gate - 0 "gate-discard: long-job run --version is not a launch" 'mem-gate; long-job run --version'
run_gate - 2 "gate-discard: long-job --help after -- still blocks" 'mem-gate; long-job run x -- make --help'
run_gate SYG_LOSSY_PIPE_GATE_LAUNCH_CMDS=my-launch 2 "gate-discard: my-launch --help in later pipe stage still blocks" 'mem-gate; my-launch go | grep --help'
run_gate SYG_LOSSY_PIPE_GATE_LAUNCH_CMDS=my-launch 2 "gate-discard: my-launch -- --help still blocks" 'mem-gate; my-launch -- --help'
run_gate - 2 "gate-discard: probe script ignores --help, still blocks" 'mem-gate; bash tests/foo.probe.sh --help'
run_gate - 2 "gate-discard: pytest --help in later pipe stage still blocks" 'mem-gate; pytest -q | grep --help'

# Item 3: strictly unbounded wait loops and bounded loops exiting/guarding on failure pass.
run_gate - 0 "gate-discard: strictly unbounded while ! gate passes" 'while ! mem-gate; do sleep 5; done; pytest -q'
run_gate - 0 "gate-discard: strictly unbounded until gate passes" 'until mem-gate; do sleep 5; done; pytest -q'
run_gate - 0 "gate-discard: bounded loop && { ok=1; break; } with || exit 1 passes" 'for i in 1 2 3; do mem-gate && { ok=1; break; }; sleep 5; done; [ "$ok" = 1 ] || exit 1; pytest -q'
run_gate - 0 "gate-discard: bounded loop multi-line brace group with || exit 1 passes" $'for i in 1 2 3; do\n  mem-gate && {\n    ok=1\n    break\n  }\n  sleep 5\ndone\n[ "$ok" = 1 ] || exit 1\npytest -q'
run_gate - 0 "gate-discard: bounded loop with last-try && exit 1 passes" 'for i in 1 2 3; do mem-gate && break; [ "$i" -eq 3 ] && exit 1; sleep 5; done; pytest -q'
run_gate - 0 "gate-discard: bounded loop with if last-try exit 1 passes" 'for i in 1 2 3; do if mem-gate; then break; fi; if [ "$i" -eq 3 ]; then exit 1; fi; sleep 5; done; pytest -q'
run_gate - 0 "gate-discard: bounded loop with post-loop if ok != 1 exit 1 passes" 'for i in 1 2 3; do if mem-gate; then ok=1; break; fi; sleep 5; done; if [ "$ok" -ne 1 ]; then exit 1; fi; pytest -q'
run_gate - 0 "gate-discard: bounded loop with || { echo; exit 1; } passes" 'for i in 1 2 3; do if mem-gate; then ok=1; break; fi; sleep 5; done; [ "$ok" = 1 ] || { echo fail >&2; exit 1; }; pytest -q'
run_gate - 0 "gate-discard: bounded loop with [ ok = 1 ] && launch passes" 'for i in 1 2 3; do if mem-gate; then ok=1; break; fi; sleep 5; done; [ "$ok" = 1 ] && pytest -q'
run_gate - 0 "gate-discard: bounded loop with if [ ok = 1 ]; then launch; fi passes" 'for i in 1 2 3; do if mem-gate; then ok=1; break; fi; sleep 5; done; if [ "$ok" = 1 ]; then pytest -q; fi'
run_gate - 0 "gate-discard: bounded loop followed by fresh gate || exit 1 passes" 'for i in 1 2 3; do if mem-gate; then break; fi; sleep 5; done; mem-gate || exit 1; pytest -q'
run_gate - 0 "gate-discard: bounded loop followed by fresh gate && launch passes" 'for i in 1 2 3; do if mem-gate; then break; fi; sleep 5; done; mem-gate && pytest -q'
run_gate - 0 "gate-discard: while count && ! gate with post-loop exit 1 passes" 'while [ $i -lt 5 ] && ! mem-gate; do i=$((i+1)); sleep 5; done; [ $i -lt 5 ] || exit 1; pytest -q'
run_gate - 0 "gate-discard: negated if ! gate with exit in then arm passes" 'for i in 1 2 3; do if ! mem-gate; then [ "$i" -eq 3 ] && exit 1; else break; fi; sleep 5; done; pytest -q'
run_gate - 2 "gate-discard: exit in negated gate || success arm does not guard failure" 'for i in 1 2 3; do ! mem-gate || exit 0; sleep 5; done; pytest -q'
run_gate - 2 "gate-discard: || true in loop discards verdict despite && ok=1" 'for i in 1 2 3; do mem-gate || true && ok=1; sleep 5; done; [ "$ok" = 1 ] || exit 1; pytest -q'
run_gate - 0 "gate-discard: redirected brace closer inside bounded loop passes" 'for i in 1 2 3; do mem-gate && { ok=1; break; } >/dev/null; sleep 5; done; [ "$ok" = 1 ] || exit 1; pytest -q'
run_gate - 2 "gate-discard: negated gate && launch runs on STOP, blocks" '! mem-gate && pytest -q; echo done'
run_gate - 2 "gate-discard: negated gate && launch inside loop blocks" 'for i in 1 2 3; do ! mem-gate && pytest -q; done'
run_gate - 0 "gate-discard: piped while ! gate with pipefail passes" 'set -o pipefail; while ! mem-gate | cat; do sleep 5; done; pytest -q'
run_gate - 2 "gate-discard: nested loop break 2 breaks outer while ! gate, blocks" 'while ! mem-gate; do for x in 1 2; do break 2; done; sleep 5; done; pytest -q'
run_gate - 2 "gate-discard: bounded select loop falling through blocks" 'select x in a b; do if mem-gate; then break; fi; done; pytest -q'
run_gate - 2 "gate-discard: subshell-wrapped loop exit does not guard outer launch" '( for i in 1 2 3; do if mem-gate; then break; fi; sleep 5; done; exit 1 ); pytest -q'
BANNER_DISCARD_ERR=$(printf '%s' 'mem-gate; pytest -q' \
  | jq -Rs '{tool_name:"Bash",tool_input:{command:.}}' \
  | "$HOOK" 2>&1 >/dev/null); BANNER_DISCARD_RC=$?
if [ "$BANNER_DISCARD_RC" -eq 2 ] \
  && grep -qF "LOSSY PIPE GUARD — gate verdict discarded before a launch" <<<"$BANNER_DISCARD_ERR" \
  && grep -qF "syg_lossy_pipe_gate_discards = 0" <<<"$BANNER_DISCARD_ERR" \
  && grep -qF "SYG_LOSSY_PIPE_GATE_LAUNCH_CMDS" <<<"$BANNER_DISCARD_ERR" \
  && grep -qF "stopped the WHOLE command" <<<"$BANNER_DISCARD_ERR"; then
  printf 'PASS  (banner)  gate-discard block prints its banner and remedies\n'
else
  printf 'FAIL  (banner missing gate-discard header/remedies)  gate-discard block banner\n'
  FAILURES=$((FAILURES + 1))
fi
if grep -qF '[ ${PIPESTATUS[0]} -eq 0 ] && <launch>' <<<"$BANNER_DISCARD_ERR"; then
  printf 'PASS  (banner)  gate-discard banner shows the piped PIPESTATUS remedy\n'
else
  printf 'FAIL  (banner missing PIPESTATUS remedy)  gate-discard block banner\n'
  FAILURES=$((FAILURES + 1))
fi

# --- #761 carried lows folded into rule 5 ---
run_gate - 2 "gate: newline after a pipe still blocks git" $'git push |\n  tail -5'
run_gate - 2 "gate: newline after a pipe blocks a consumed gate" $'mem-gate |\n tail -1 && go'
run_gate - 2 "gate: parenthesised group then && blocks" '( mem-gate | tail -1; ) && go'
run_gate - 0 "gate: || true is not a consumer" 'mem-gate | grep -c x || true'
run_gate - 0 "gate: || : is not a consumer" 'mem-gate | grep -c x || :'
run_gate - 2 "gate: || true && go still consumes the status" 'mem-gate | grep -c x || true && go'
run_gate - 2 "gate: elif condition blocks" 'if false; then :; elif mem-gate | grep -q ok; then echo y; fi'
run_gate - 2 "gate: until condition blocks" 'until load-gate | grep -q ok; do sleep 1; done'
run_gate - 2 "gate: negated chain head blocks" '! mem-gate | grep -q ok && echo y'
run_gate - 2 "gate: subshell then && blocks" '( mem-gate | tail -1 ) && go'
run_gate - 2 "gate: path-qualified gate blocks" './bin/mem-gate | tail -1 && go'
BANNER_GATE_ERR=$(printf '%s' 'mem-gate | tail -1 && echo go' \
  | jq -Rs '{tool_name:"Bash",tool_input:{command:.}}' \
  | "$HOOK" 2>&1 >/dev/null); BANNER_GATE_RC=$?
if [ "$BANNER_GATE_RC" -eq 2 ] \
  && grep -qF "LOSSY PIPE GUARD — gate status piped away" <<<"$BANNER_GATE_ERR" \
  && grep -qF "set -o pipefail" <<<"$BANNER_GATE_ERR" \
  && grep -qF "syg_lossy_pipe_gates = 0" <<<"$BANNER_GATE_ERR"; then
  printf 'PASS  (banner)  gate block prints the gate banner and remedies\n'
else
  printf 'FAIL  (banner missing gate header/remedies)  gate block banner\n'
  FAILURES=$((FAILURES + 1))
fi

# --- the rewrite (SYG_LOSSY_PIPE_REWRITE=1): still exit 2, plus updatedInput ---
# rw <label> <command> <want> [ENV=V...] — the hook run directly with the knob
# on. <want> is the exact new command; "" means a plain block, stdout empty.
# The rewrite needs keep-tail on the hook's PATH, so every row puts the plugin's
# bin/ first; ENV=V (PATH included) comes after and wins.
PLUGIN_BIN="$SCRIPT_DIR/../bin"
rw() {
  local label="$1" cmd="$2" want="$3" out rc
  shift 3
  out=$(printf '%s' "$cmd" | jq -Rs '{tool_name:"Bash",tool_input:{command:.,description:"d é",timeout:5}}' \
    | env SYG_LOSSY_PIPE_REWRITE=1 PATH="$PLUGIN_BIN:$PATH" "$@" "$HOOK" 2>/dev/null; echo "rc=$?")
  rc=${out##*rc=}
  out=${out%rc=*}
  if [ -n "$want" ]; then
    # Compared inside jq: $(...) would drop the command's trailing newlines.
    jq -e --arg w "$want" --arg c "$cmd" '. == {hookSpecificOutput:{hookEventName:"PreToolUse",
      updatedInput:{command:$w,description:"d é",timeout:5}}}' <<<"$out" >/dev/null 2>&1 || rc="$rc, wrong stdout: $out"
  elif [ -n "$out" ]; then
    rc="$rc, stdout not empty: $out"
  fi
  if [ "$rc" = 2 ]; then
    printf 'PASS  (exit 2)  %s\n' "$label"
  else
    printf 'FAIL  (exit %s)  %s\n' "$rc" "$label"
    FAILURES=$((FAILURES + 1))
  fi
}
rw "rewrite: knob 0 blocks with empty stdout" 'git push | tail -5' '' SYG_LOSSY_PIPE_REWRITE=0
out=$(jq -n '{tool_name:"Bash",tool_input:{command:"git push | tail -5"}}' | "$HOOK" 2>/dev/null; echo "rc=$?")
if [ "$out" = rc=2 ]; then
  printf 'PASS  (exit 2)  rewrite: knob unset blocks with empty stdout\n'
else
  printf 'FAIL  (%s)  rewrite: knob unset blocks with empty stdout\n' "$out"
  FAILURES=$((FAILURES + 1))
fi
rw "rewrite: git" 'git push 2>&1 | tail -5' 'git push 2>&1 | keep-tail 5'
rw "rewrite: gh" 'gh pr checks 5 | tail -n 20' 'gh pr checks 5 | keep-tail 20'
rw "rewrite: suite" 'pytest -q | tail -n3; echo done' 'pytest -q | keep-tail 3; echo done'
rw "rewrite: job" 'long-job run x -- make | tail --lines=7' 'long-job run x -- make | keep-tail 7' SYG_LONG_JOB_CMD=long-job
rw "rewrite: --lines N" 'git push | tail --lines 7' 'git push | keep-tail 7'
rw "rewrite: head" 'gh pr checks 5 | head -3' 'gh pr checks 5 | keep-tail --head 3'
rw "rewrite: |&" 'git push |& tail -5' 'git push |& keep-tail 5'
rw "rewrite: no blanks around the pipe" 'git push|tail -5' 'git push|keep-tail 5'
rw "rewrite: default count, tail" 'git push | tail' 'git push | keep-tail 10'
rw "rewrite: default count, head" 'git push | head; git status' 'git push | keep-tail --head 10; git status'
rw "rewrite: largest count" 'git push | tail -99999' 'git push | keep-tail 99999'
rw "rewrite: quoted text that looks like the pipe is untouched" \
  'git commit -m "a | tail -5" | tail -5' 'git commit -m "a | tail -5" | keep-tail 5'
rw "rewrite: ANSI-C quoted text is untouched" $'git commit -m $\'a\\n | tail -5\' | tail -5' \
  $'git commit -m $\'a\\n | tail -5\' | keep-tail 5'
rw "no rewrite: escaped quote inside ANSI-C quotes (the scan over-blocks it)" $'git push $\'\\\'a | tail -5; b\' | tail -5' ''
rw "rewrite: heredoc message plus the real tail" \
  $'git commit -F - <<\'EOF\' 2>&1 | tail -3\nit\'s (x) | tail -5\nEOF\ngit log -1' \
  $'git commit -F - <<\'EOF\' 2>&1 | keep-tail 3\nit\'s (x) | tail -5\nEOF\ngit log -1'
rw "rewrite: only the guilty tail of two is swapped" 'ls | tail -5; git push | tail -5' 'ls | tail -5; git push | keep-tail 5'
rw "rewrite: trailing newlines survive" $'git push | tail -5\n\n' $'git push | keep-tail 5\n\n'
rw "rewrite: && before the pipeline" 'git add x && git push | tail -5' 'git add x && git push | keep-tail 5'

rw "no rewrite: status consumed by &&" 'git push | tail -1 && x' ''
rw "no rewrite: status consumed by ||" 'git push | tail -1 || x' ''
rw "no rewrite: if condition" 'if git push | tail -1; then x; fi' ''
rw "no rewrite: substitution" 'x=$(git push | tail -5)' ''
rw "no rewrite: subshell" '(git push | tail -5; x)' ''
rw "no rewrite: brace group" '{ git push | tail -1; } && x' ''
rw "no rewrite: loop body" $'for i in 1 2; do\ngit push | tail -5\ndone' ''
rw "no rewrite: negated pipeline" '! git push | tail -5' ''
rw "no rewrite: exec" 'exec 2>f; git push | tail -5' ''
rw "no rewrite: tail -n +5" 'git push | tail -n +5' ''
rw "no rewrite: tail -f" 'git push | tail -f' ''
rw "no rewrite: tail -c 50" 'git push | tail -c 50' ''
rw "no rewrite: tail -5f" 'git push | tail -5f' ''
rw "no rewrite: tail with a file operand" 'git push | tail -5 f' ''
rw "no rewrite: count 0" 'git push | tail -0' ''
rw "no rewrite: count 100000" 'git push | tail -100000' ''
rw "no rewrite: grep" 'git push | grep x' ''
rw "no rewrite: redirect" 'git push | tail -5 > f' ''
rw "no rewrite: a further pipe" 'git push | tail -5 | cat' ''
rw "no rewrite: background" 'git push | tail -5 &' ''
rw "no rewrite: line continuation then &&" $'git push | tail -5 \\\n && x' ''
rw "no rewrite: two guilty pipelines" 'git push | tail -5; git commit -m x | tail -5' ''
rw "no rewrite: clobber redirect to a file named tail" 'git push >| tail -5' ''
rw "no rewrite: PATH set in the command" 'export PATH=/x; git push | tail -5' ''
rw "no rewrite: PATH unset in the command" 'unset PATH; git push | tail -5' ''
# PATH without any entry holding an executable keep-tail.
NOBIN=""
IFS=: read -r -a path_entries <<<"$PATH"
for d in "${path_entries[@]}"; do
  [ -x "${d:-.}/keep-tail" ] || NOBIN+="${NOBIN:+:}$d"
done
rw "no rewrite: keep-tail is not on PATH" 'git push | tail -5' '' PATH="$NOBIN"
rw "no rewrite: unterminated heredoc" $'git commit -F - <<EOF\ngit push | tail -5' ''
rw "no rewrite: open quote" "git commit -m 'open | tail -3" ''
rw "rewrite: an escaped pipe is not a stage" 'echo \| tail -5; git push | tail -5' 'echo \| tail -5; git push | keep-tail 5'
rw "no rewrite: more than 8 candidate stages" \
  'ls|tail;ls|tail;ls|tail;ls|tail;ls|tail;ls|tail;ls|tail;ls|tail;git push|tail' ''
rw "no rewrite: over 100000 characters" "$(printf 'git push | tail -5; echo %0100000d' 0)" ''
rw "no rewrite: a state command" 'stamp-cli | tail -5' '' SYG_LOSSY_PIPE_STATE_CMDS=stamp-cli
rw "no rewrite: gate" 'mem-gate | tail -1 && x' ''
rw "no rewrite: gate discard" 'mem-gate; run-probes -j 0' ''
rw "no rewrite: a git tail beside a gate block" 'git push | tail -1; mem-gate | tail -1 && x' ''
rw "keep-tail does not hide a gate from &&" 'mem-gate | keep-tail 1 && go' ''
rw "keep-tail does not hide a gate from if" 'if mem-gate | keep-tail 1; then x; fi' ''
rw "keep-tail does not hide a gate discard" 'mem-gate | keep-tail 1; run-probes -j 0' ''
run 0 "keep-tail on git output passes" 'git push | keep-tail 5'
# TASK-614: substitutions inside shell-read / executed heredoc bodies still block.
run 2 "t614: filtered push in subst inside bash heredoc blocks" $'bash <<\'EOF\'\necho "$(git push | tail -5)"\nEOF\n'
run 2 "t614: filtered push in subst inside cat|sh heredoc blocks" $'cat <<\'EOF\' | sh\necho "$(git push | tail -5)"\nEOF\n'
run 2 "t614: filtered push in subst inside nested bash heredoc blocks" $'echo "$(bash <<\'EOF\'\necho "$(git push | tail -5)"\nEOF\n)"'
run 2 "t614: filtered push in subst inside eval cat heredoc blocks" $'eval "$(cat <<\'EOF\'\necho "$(git push | tail -5)"\nEOF\n)"'
run 2 "t614: filtered push in subst inside nested eval cat heredoc blocks" $'echo "$(eval "$(cat <<\'EOF\'\necho "$(git push | tail -5)"\nEOF\n)")"'
run 2 "t614: unbalanced apostrophe before subst in bash heredoc still blocks" $'bash <<\'EOF\'\necho \'unclosed\necho "$(git push | tail -5)"\nEOF\n'
run 2 "t614: unquoted bash heredoc with single-quoted subst blocks" $'bash <<EOF\n\'$(git push | tail -5)\'\nEOF\n'
run 0 "t614: data heredoc cat <<'EOF' with filtered push in subst passes" $'cat <<\'EOF\'\necho "$(git push | tail -5)"\nEOF\n'
run 0 "t614: data heredoc echo \$(cat <<'EOF') with filtered push in subst passes" $'echo "$(cat <<\'EOF\'\necho "$(git push | tail -5)"\nEOF\n)"'
# Through the python runner: the wrapper's own jq refuses a lone surrogate.
for esc in 'x\u0000 | tail -5' 'x | tail -5\ud800' 'x | tail -5","description":"\ud800'; do
  out=$(printf '{"tool_name":"Bash","tool_input":{"command":"git push %s"}}' "$esc" \
    | SYG_LOSSY_PIPE_REWRITE=1 PATH="$PLUGIN_BIN:$PATH" python3 -I -B "$SCRIPT_DIR/lib/cli_runner.py" checks/lossy-pipe-guard 2>/dev/null; echo "rc=$?")
  if [ "$out" = rc=2 ]; then
    printf 'PASS  (exit 2)  no rewrite: input %s\n' "$esc"
  else
    printf 'FAIL  (%s)  no rewrite: input %s\n' "$out" "$esc"
    FAILURES=$((FAILURES + 1))
  fi
done
for c in 'git push | tail -5' 'gh pr checks 5 | tail -5' 'pytest -q | tail -5' 'long-job run x -- make | tail -5'; do
  err=$(jq -n --arg c "$c" '{tool_name:"Bash",tool_input:{command:$c}}' | SYG_LONG_JOB_CMD=long-job "$HOOK" 2>&1 >/dev/null)
  # shellcheck disable=SC2016  # the banner's own backticks
  if [ "$(grep -cF 'pipe into `keep-tail N`' <<<"$err")" = 1 ]; then
    printf 'PASS  (banner)  names keep-tail: %s\n' "$c"
  else
    printf 'FAIL  (banner)  names keep-tail: %s\n' "$c"
    FAILURES=$((FAILURES + 1))
  fi
done

# --- malformed / non-Bash input fails OPEN --------------------------------
printf '{"tool_name":"Read","tool_input":{"file_path":"x"}}' | "$HOOK" >/dev/null 2>&1
if [ $? -eq 0 ]; then
  printf 'PASS  (exit 0)  non-Bash tool passes\n'
else
  printf 'FAIL  non-Bash tool should pass\n'
  FAILURES=$((FAILURES + 1))
fi

printf 'not json at all' | "$HOOK" >/dev/null 2>&1
if [ $? -eq 0 ]; then
  printf 'PASS  (exit 0)  malformed tool-input fails open\n'
else
  printf 'FAIL  malformed tool-input should fail open\n'
  FAILURES=$((FAILURES + 1))
fi

printf '' | "$HOOK" >/dev/null 2>&1
if [ $? -eq 0 ]; then
  printf 'PASS  (exit 0)  empty stdin fails open\n'
else
  printf 'FAIL  empty stdin should fail open\n'
  FAILURES=$((FAILURES + 1))
fi

if [ "$FAILURES" -gt 0 ]; then
  printf '\n%d probe(s) FAILED\n' "$FAILURES" >&2
  exit 1
fi
printf '\nAll probes passed\n'
