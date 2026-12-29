#!/bin/bash
# PreToolUse hook: before `gh pr merge <N>`, fetch the latest claude[bot] review
# comment for that PR and dump its content into Claude's context. Blocks the
# merge on first invocation per (PR, review-comment-id, its updated_at);
# allows on retry once that same review comment has been "acked" (i.e.,
# already injected once).
#
# This enforces context-presence of the review before any merge call lands.
# The agent can still ignore what it sees — but the content is structurally
# in the context window, removing the "I forgot to fetch" path. The rule this
# backstops predates the hook and relied on agent attention; this file is the
# structural version.
#
# The first-call block need not land on the merge call: on a CI_COMPLETE outcome
# (unless SYG_CI_WAIT_PRIME_REVIEW=0 or an automerge job is configured)
# pr-ci-wait runs THIS hook through hooks/run.sh with a synthetic `gh pr merge N`
# payload, before it prints the CI_COMPLETE line, so the block, and its acks,
# land in pr-ci-wait's output ahead of that line and the
# session's own first `gh pr merge` proceeds. The default-branch reminder below
# is excluded from priming (pr-ci-wait sets SYG_MERGE_REVIEW_PRIMING=1): it and
# its RELEASE ack stay for the real merge call. Residuals: (a) a runner that does
# not stream pr-ci-wait's stdout into the agent's context (the pr-monitoring
# skill's background-Bash fallback) acks a review nobody read; (b) the ack is
# per user, not per session, so another session, or a post-/clear context, then
# merges unblocked.
#
# It also carries the default-branch merge reminder for PRs based on the
# repo's default branch, on the same blocking channel: non-blocking
# PostToolUse output never reaches the agent, so a reminder that rides it
# prints into a void. This hook fires on the same `gh pr merge` command and
# blocks, and blocking-path stderr does reach the agent.
#
# A `gh pr merge` naming its PR some other way arms the gate too. gh accepts
# `number | url | branch` as the selector (a leading `#` is stripped), so a
# positional non-flag argument is resolved with the same `gh pr view <selector>`
# gh itself would use. Only an invocation with NO positional argument at all is
# numberless: gh then infers the PR from the current branch, and the hook
# resolves it the same way, in this hook's cwd. Any lookup failure fails open
# (except the review fetch and an unscoped repository lookup, which refuse on
# failure).
# Residual: a switch inside a quoted or backtick substitution, a wrapper string
# (`bash -c`, `eval`) or a script file is listed after the merge, or not at
# all, so it is not seen; a comment holding an unterminated opener, then a
# merge with a substitution in its repo flag, stays unrefused, because the span
# scan runs past the comment. Over-refusal (accepted): `git checkout file.txt;
# gh pr merge` refuses as `MERGE BRANCH MOVED` because a pathspec with no `--`
# cannot be told from a branch here, and the banner says to pass the number.
#
# Fail-open surfaces: gh lookups that cannot run (except the review fetch and
# an unscoped repository lookup, which refuse on failure; the gate only means
# something when there is content to surface or a reminder to deliver), a
# missing claim-shape lib (the hook stands down entirely). Exceptions inside
# `extract`, `scan_invocations`, `root_sub_merge`, `deep_wrapper_args`, and
# `sub_view` propagate to the runner and fail closed under `run.sh`. The
# ack-state WRITE on
# a healthy state file fails CLOSED with the escape named: an allow would print
# the review to a stream nobody sees. The ack state itself fails CLOSED: a
# symlink or an unreadable file at the state path is treated as NOT acked and
# is never written through — see the state section below.
#
# The extraction tokenizer, every refusal banner, the ack state, the review
# fetch and the inject block live in
# lib/checks/pr-merge-review-check.py's check(), which returns
# (rc, stdout, stderr) with the same bytes this file used to print. This
# wrapper keeps only the cheap prefilters (tool_name, the merge substring)
# and the claim-shape stand-down, so python stays off the non-merge path in
# fork mode; bundle mode (hooks/run.sh with runner "python") runs check()
# directly and never sees this file. Only Python stdlib is imported there
# (plus lib/json_fields.py, lib/shell_quotes.py, lib/outbound.py and
# lib/pr_claim_diff.py, put on sys.path by the loaders, plus
# plugins/seyag/lib/control_chars.py via lib/pr_claim_diff.py), so -I -B writes
# zero bytecode.

set -uo pipefail

# A missing lib fails OPEN: the hook stands down entirely (a blocking gate
# must not die on infrastructure). The lib's presence — and the claim scan
# that needs it — is pinned by this hook's probe.
# shellcheck source=/dev/null
source "$(dirname "${BASH_SOURCE[0]}")/lib/claim-shapes.sh" || exit 0

INPUT=$(cat)
TOOL_NAME=$(jq -r '.tool_name // empty' <<<"$INPUT" 2>/dev/null || echo "")
COMMAND=$(jq -r '.tool_input.command // empty' <<<"$INPUT" 2>/dev/null || echo "")

[ "$TOOL_NAME" != "Bash" ] && exit 0

# Cheap Bash-level reject FIRST. This hook is registered on every Bash call,
# so without this guard a python3 process would start for `ls`, `git status`,
# and every other command in the session — on a RAM-constrained machine, for
# a check that is irrelevant to them. The tokenizer (now in
# lib/checks/pr-merge-review-check.py, which repeats this test) runs on
# commands that pass this check.
# Deliberately PERMISSIVE: a substring test on `merge` after stripping quotes,
# backslashes, and newlines, which catches quote-split, backslash-split, and
# line-continuation-split spellings.
# Documented holes it does not catch: `$'\x6derge'`, `$M`, `eval "$CMD"`, and
# empty-expansion splits such as `m$()erge`. The cost is one python spawn for a
# command that merely mentions merge (`git merge`, `git merge-base`, prose) —
# over-matching costs a spawn, under-matching costs a merge.
if [[ ${COMMAND//[\"\'\\$'\n']/} != *merge* ]]; then
    exit 0
fi

# Fail open when python3 itself is missing (the old inline extraction's
# `|| MERGE_EXTRACT=""` stood the hook down the same way — no tokenizer, no
# gate).
command -v python3 >/dev/null 2>&1 || exit 0

HOOKS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
exec python3 -I "${SYG_PY_CACHE_ARG:--B}" "$HOOKS_DIR/lib/cli_runner.py" checks/pr-merge-review-check <<<"$INPUT"
