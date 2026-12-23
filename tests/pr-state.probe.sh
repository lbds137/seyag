#!/bin/bash
# Hermetic probe for plugins/seyag/bin/pr-state against a fake `gh` shim and
# isolated HOME/XDG_CONFIG_HOME (via `env -i`). Never touches GitHub.
#
# Usage: bash tests/pr-state.probe.sh   (from anywhere)

set -uo pipefail
SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
BIN="$SCRIPT_DIR/../plugins/seyag/bin/pr-state"

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

HOME_DIR="$WORK/home"
XDG_DIR="$WORK/xdg"
FAKE_BIN="$WORK/fakebin"
mkdir -p "$HOME_DIR" "$XDG_DIR" "$FAKE_BIN"

cat > "$FAKE_BIN/gh" <<'SHIM'
#!/bin/bash
set -uo pipefail
CMD=${1:-}; shift || true
[ -n "${FAKE_GH_CALL_LOG:-}" ] && echo "$CMD $*" >> "$FAKE_GH_CALL_LOG"
case "$CMD" in
  pr)
    SUB=${1:-}; shift || true
    case "$SUB" in
      view)
        if [ "${FAKE_PR_VIEW_EXIT:-0}" -ne 0 ]; then
          echo "${FAKE_PR_VIEW_ERR:-gh: GraphQL: Could not resolve to a PullRequest}" >&2
          exit "$FAKE_PR_VIEW_EXIT"
        fi
        cat "${FAKE_PR_VIEW_JSON:?FAKE_PR_VIEW_JSON unset}"
        exit 0
        ;;
      *)
        echo "fake-gh: unhandled pr subcommand: $SUB" >&2
        exit 64
        ;;
    esac
    ;;
  api)
    ENDPOINT=""
    for arg in "$@"; do
      case "$arg" in
        repos/*) ENDPOINT="$arg"; break ;;
      esac
    done
    case "$ENDPOINT" in
      */actions/runs*)
        if [ "${FAKE_RUNS_EXIT:-0}" -ne 0 ]; then
          echo "${FAKE_RUNS_ERR:-gh: HTTP 502}" >&2
          exit "$FAKE_RUNS_EXIT"
        fi
        if [ -n "${FAKE_RUNS_JSON:-}" ]; then
          cat "$FAKE_RUNS_JSON"
        else
          printf '[]'
        fi
        exit 0
        ;;
      */check-runs*)
        if [ "${FAKE_CHECKS_EXIT:-0}" -ne 0 ]; then
          echo "${FAKE_CHECKS_ERR:-gh: HTTP 502}" >&2
          exit "$FAKE_CHECKS_EXIT"
        fi
        if [ -n "${FAKE_CHECKS_JSON:-}" ]; then
          cat "$FAKE_CHECKS_JSON"
        else
          printf '[]'
        fi
        exit 0
        ;;
      */issues/*/comments*)
        if [ "${FAKE_COMMENTS_EXIT:-0}" -ne 0 ]; then
          echo "${FAKE_COMMENTS_ERR:-gh: HTTP 502}" >&2
          exit "$FAKE_COMMENTS_EXIT"
        fi
        if [ -n "${FAKE_COMMENTS_JSON:-}" ]; then
          cat "$FAKE_COMMENTS_JSON"
        else
          printf '[[]]'
        fi
        exit 0
        ;;
      *)
        echo "fake-gh: unhandled api endpoint: $ENDPOINT ($*)" >&2
        exit 64
        ;;
    esac
    ;;
  *)
    echo "fake-gh: unhandled command: $CMD" >&2
    exit 64
    ;;
esac
SHIM
chmod +x "$FAKE_BIN/gh"

fail=0
ok()  { echo "ok:   $1"; }
bad() { echo "FAIL: $1"; fail=1; }

OUT=""
RC=0
RUN_CWD="$WORK"
run_case() {
  local -a env_vars=()
  while [ "$#" -gt 0 ]; do
    if [ "$1" = "--" ]; then
      shift
      break
    fi
    env_vars+=("$1")
    shift
  done
  OUT=$(cd "$RUN_CWD" && timeout 60 env -i \
    PATH="$FAKE_BIN:$PATH" \
    HOME="$HOME_DIR" \
    XDG_CONFIG_HOME="$XDG_DIR" \
    PYTHONDONTWRITEBYTECODE=1 \
    ${env_vars[@]+"${env_vars[@]}"} \
    "$BIN" "$@" 2>&1)
  RC=$?
}

SHA_HEAD="1111111111111111111111111111111111111111"
SHA_OLD="2222222222222222222222222222222222222222"
SHA8="${SHA_HEAD:0:8}"

# --- 1. Usage errors -> exit 2, zero gh calls --------------------------------
LOG1="$WORK/gh-1.log"
run_case FAKE_GH_CALL_LOG="$LOG1" --
u1_noargs=$RC
run_case FAKE_GH_CALL_LOG="$LOG1" -- 0
u1_zero=$RC; u1_zero_out="$OUT"
run_case FAKE_GH_CALL_LOG="$LOG1" -- -1
u1_neg=$RC; u1_neg_out="$OUT"
run_case FAKE_GH_CALL_LOG="$LOG1" -- abc
u1_abc=$RC
run_case FAKE_GH_CALL_LOG="$LOG1" -- 42 --repo ../evil
u1_repo1=$RC; u1_repo1_out="$OUT"
run_case FAKE_GH_CALL_LOG="$LOG1" -- 42 --repo onlyone
u1_repo2=$RC; u1_repo2_out="$OUT"
if [ "$u1_noargs" -eq 2 ] && [ "$u1_zero" -eq 2 ] && [ "$u1_neg" -eq 2 ] && [ "$u1_abc" -eq 2 ] \
  && [ "$u1_repo1" -eq 2 ] && [ "$u1_repo2" -eq 2 ] \
  && grep -qF "pr-state: PR number must be positive" <<<"$u1_zero_out" \
  && grep -qF "pr-state: PR number must be positive" <<<"$u1_neg_out" \
  && grep -qF 'pr-state: invalid --repo "../evil"' <<<"$u1_repo1_out" \
  && grep -qF 'pr-state: invalid --repo "onlyone"' <<<"$u1_repo2_out" \
  && [ ! -s "$LOG1" ]; then
  ok "usage errors: all invalid invocations exit 2 with zero gh calls"
else
  bad "usage errors (rc=$u1_noargs/$u1_zero/$u1_neg/$u1_abc/$u1_repo1/$u1_repo2)"
fi

# --- 2. --help -> exit 0, usage text, zero gh calls -------------------------
LOG2="$WORK/gh-2.log"
run_case FAKE_GH_CALL_LOG="$LOG2" -- --help
if [ "$RC" -eq 0 ] && grep -qF "pr-state N" <<<"$OUT" && grep -qF "usage:" <<<"$OUT" && [ ! -s "$LOG2" ]; then
  ok "--help: exits 0, prints usage text, zero gh calls"
else
  bad "--help (rc=$RC out=$OUT)"
fi

# --- 3. Healthy MERGEABLE open PR -------------------------------------------
PR3="$WORK/pr3.json"
RUNS3="$WORK/runs3.json"
CHECKS3="$WORK/checks3.json"
COMMENTS3="$WORK/comments3.json"
jq -nc --arg sha "$SHA_HEAD" \
  '{number:42,state:"OPEN",isDraft:false,mergeable:"MERGEABLE",mergeStateStatus:"CLEAN",headRefName:"feat/x",headRefOid:$sha,baseRefName:"main",url:"https://github.example/acme/widget/pull/42",reviews:[]}' \
  > "$PR3"
printf '[{"id":101,"name":"CI","status":"completed","conclusion":"success","event":"pull_request"}]' > "$RUNS3"
printf '[{"name":"test","status":"completed","conclusion":"success"}]' > "$CHECKS3"
jq -nc --arg sha "$SHA_HEAD" \
  '[[{id:501,user:{login:"claude[bot]"},created_at:"2026-08-01T10:00:00Z",updated_at:"2026-08-01T10:01:00Z",body:("All good.\nVERDICT: PASS " + $sha)}]]' \
  > "$COMMENTS3"
run_case FAKE_PR_VIEW_JSON="$PR3" FAKE_RUNS_JSON="$RUNS3" FAKE_CHECKS_JSON="$CHECKS3" FAKE_COMMENTS_JSON="$COMMENTS3" -- 42
if [ "$RC" -eq 0 ] \
  && grep -qF "PR #42: OPEN feat/x -> main @ $SHA_HEAD" <<<"$OUT" \
  && grep -qF "mergeable: MERGEABLE (mergeStateStatus: CLEAN)" <<<"$OUT" \
  && grep -qF "workflow runs ($SHA8): 1" <<<"$OUT" \
  && grep -qF "  completed success CI (run 101, event pull_request)" <<<"$OUT" \
  && grep -qF "check runs ($SHA8): 1" <<<"$OUT" \
  && grep -qF "  completed success test" <<<"$OUT" \
  && grep -qF "review (claude[bot]): VERDICT: PASS $SHA_HEAD (matches head, comment 501, updated 2026-08-01T10:01:00Z)" <<<"$OUT" \
  && grep -qF "pr reviews: none" <<<"$OUT"; then
  ok "healthy MERGEABLE PR: prints metadata, runs, check runs, matching verdict, and no PR reviews"
else
  bad "healthy MERGEABLE PR (rc=$RC out=$OUT)"
fi

# --- 4. CONFLICTING PR with 0 runs and 0 check runs -------------------------
PR4="$WORK/pr4.json"
EMPTY_LIST="$WORK/empty-list.json"
EMPTY_PAGES="$WORK/empty-pages.json"
printf '[]' > "$EMPTY_LIST"
printf '[[]]' > "$EMPTY_PAGES"
jq -nc --arg sha "$SHA_HEAD" \
  '{number:43,state:"OPEN",isDraft:false,mergeable:"CONFLICTING",mergeStateStatus:"DIRTY",headRefName:"feat/y",headRefOid:$sha,baseRefName:"develop",url:"https://github.example/acme/widget/pull/43",reviews:[]}' \
  > "$PR4"
run_case FAKE_PR_VIEW_JSON="$PR4" FAKE_RUNS_JSON="$EMPTY_LIST" FAKE_CHECKS_JSON="$EMPTY_LIST" FAKE_COMMENTS_JSON="$EMPTY_PAGES" -- 43
if [ "$RC" -eq 0 ] \
  && grep -qF "⚠️  CONFLICTING: GitHub does not dispatch pull_request workflows while a PR has merge conflicts — rebase onto develop and push before diagnosing silent CI." <<<"$OUT" \
  && grep -qF "workflow runs ($SHA8): 0" <<<"$OUT" \
  && grep -qF "check runs ($SHA8): 0" <<<"$OUT" \
  && [ "$(grep -cF '  (none)' <<<"$OUT")" -eq 2 ] \
  && grep -qF "review (claude[bot]): none" <<<"$OUT"; then
  ok "CONFLICTING PR: prints CONFLICTING callout naming base branch"
else
  bad "CONFLICTING PR (rc=$RC out=$OUT)"
fi

# --- 5. Draft PR + UNKNOWN mergeable + formal PR reviews --------------------
PR5="$WORK/pr5.json"
jq -nc --arg sha "$SHA_HEAD" \
  '{number:44,state:"OPEN",isDraft:true,mergeable:"UNKNOWN",mergeStateStatus:"UNKNOWN",headRefName:"feat/draft",headRefOid:$sha,baseRefName:"main",url:"https://github.example/acme/widget/pull/44",reviews:[{state:"APPROVED",author:{login:"alice"},submittedAt:"2026-08-01T11:00:00Z"},{state:"CHANGES_REQUESTED",author:{login:"bob"},submittedAt:"2026-08-01T12:00:00Z"}]}' \
  > "$PR5"
run_case FAKE_PR_VIEW_JSON="$PR5" FAKE_RUNS_JSON="$EMPTY_LIST" FAKE_CHECKS_JSON="$EMPTY_LIST" FAKE_COMMENTS_JSON="$EMPTY_PAGES" -- 44
if [ "$RC" -eq 0 ] \
  && grep -qF "PR #44: OPEN (draft) feat/draft -> main @ $SHA_HEAD" <<<"$OUT" \
  && grep -qF "mergeable: UNKNOWN (mergeStateStatus: UNKNOWN)" <<<"$OUT" \
  && grep -qF "GitHub is still computing mergeable" <<<"$OUT" \
  && grep -qF "pr reviews: 2" <<<"$OUT" \
  && grep -qF "  APPROVED by alice (2026-08-01T11:00:00Z)" <<<"$OUT" \
  && grep -qF "  CHANGES_REQUESTED by bob (2026-08-01T12:00:00Z)" <<<"$OUT"; then
  ok "draft + UNKNOWN + formal PR reviews: prints draft tag, UNKNOWN with the still-computing note, and all reviews"
else
  bad "draft + UNKNOWN + formal PR reviews (rc=$RC out=$OUT)"
fi

# --- 5b. MERGED PR with UNKNOWN mergeable: no still-computing note (the note is OPEN-only)
PR5B="$WORK/pr5b.json"
jq -nc --arg sha "$SHA_HEAD" \
  '{number:46,state:"MERGED",isDraft:false,mergeable:"UNKNOWN",mergeStateStatus:"UNKNOWN",headRefName:"feat/merged",headRefOid:$sha,baseRefName:"main",url:"https://github.example/acme/widget/pull/46",reviews:[]}' \
  > "$PR5B"
run_case FAKE_PR_VIEW_JSON="$PR5B" FAKE_RUNS_JSON="$EMPTY_LIST" FAKE_CHECKS_JSON="$EMPTY_LIST" FAKE_COMMENTS_JSON="$EMPTY_PAGES" -- 46
if [ "$RC" -eq 0 ] \
  && grep -qF "mergeable: UNKNOWN (mergeStateStatus: UNKNOWN)" <<<"$OUT" \
  && ! grep -qF "GitHub is still computing mergeable" <<<"$OUT"; then
  ok "MERGED + UNKNOWN: prints UNKNOWN without the still-computing note"
else
  bad "MERGED + UNKNOWN (rc=$RC out=$OUT)"
fi

# --- 6. VERDICT: BLOCK wrapped in markdown **\`...\`**\\r\\n ---------------
COMMENTS6="$WORK/comments6.json"
jq -nc --arg sha "$SHA_HEAD" \
  '[[{id:601,user:{login:"claude[bot]"},created_at:"2026-08-01T10:00:00Z",updated_at:"2026-08-01T10:02:00Z",body:("Findings:\r\n**`VERDICT: BLOCK " + $sha + "`**\r\n\r\n")}]]' \
  > "$COMMENTS6"
run_case FAKE_PR_VIEW_JSON="$PR3" FAKE_RUNS_JSON="$RUNS3" FAKE_CHECKS_JSON="$CHECKS3" FAKE_COMMENTS_JSON="$COMMENTS6" -- 42
if [ "$RC" -eq 0 ] \
  && grep -qF "review (claude[bot]): VERDICT: BLOCK $SHA_HEAD (matches head, comment 601, updated 2026-08-01T10:02:00Z)" <<<"$OUT"; then
  ok "markdown-wrapped BLOCK verdict: stripped and matched"
else
  bad "markdown-wrapped BLOCK verdict (rc=$RC out=$OUT)"
fi

# --- 7. Stale verdict (older SHA) -------------------------------------------
COMMENTS7="$WORK/comments7.json"
jq -nc --arg old "$SHA_OLD" \
  '[[{id:701,user:{login:"claude[bot]"},created_at:"2026-08-01T09:00:00Z",updated_at:"2026-08-01T09:00:00Z",body:("VERDICT: PASS " + $old)}]]' \
  > "$COMMENTS7"
run_case FAKE_PR_VIEW_JSON="$PR3" FAKE_RUNS_JSON="$RUNS3" FAKE_CHECKS_JSON="$CHECKS3" FAKE_COMMENTS_JSON="$COMMENTS7" -- 42
if [ "$RC" -eq 0 ] \
  && grep -qF "review (claude[bot]): VERDICT: PASS $SHA_OLD (STALE — head is $SHA_HEAD, comment 701, updated 2026-08-01T09:00:00Z)" <<<"$OUT"; then
  ok "stale verdict: flags STALE with current head SHA"
else
  bad "stale verdict (rc=$RC out=$OUT)"
fi

# --- 8. VERDICT only mid-body -> last line is not an exact VERDICT line -----
COMMENTS8="$WORK/comments8.json"
jq -nc --arg sha "$SHA_HEAD" \
  '[[{id:801,user:{login:"claude[bot]"},created_at:"2026-08-01T10:00:00Z",updated_at:"2026-08-01T10:05:00Z",body:("VERDICT: PASS " + $sha + "\nTrailing explanation line.")}]]' \
  > "$COMMENTS8"
run_case FAKE_PR_VIEW_JSON="$PR3" FAKE_RUNS_JSON="$RUNS3" FAKE_CHECKS_JSON="$CHECKS3" FAKE_COMMENTS_JSON="$COMMENTS8" -- 42
if [ "$RC" -eq 0 ] \
  && grep -qF 'review (claude[bot]): comment 801 present (updated 2026-08-01T10:05:00Z), last line is not an exact "VERDICT: PASS|BLOCK <sha>"' <<<"$OUT"; then
  ok "mid-body VERDICT: reports the last line is not an exact VERDICT line"
else
  bad "mid-body VERDICT (rc=$RC out=$OUT)"
fi

# --- 9. Earlier BLOCK verdict + later non-BLOCK comment ---------------------
COMMENTS9="$WORK/comments9.json"
jq -nc --arg sha "$SHA_HEAD" \
  '[[{id:901,user:{login:"claude[bot]"},created_at:"2026-08-01T10:00:00Z",updated_at:"2026-08-01T10:00:00Z",body:("VERDICT: BLOCK " + $sha)},{id:902,user:{login:"claude[bot]"},created_at:"2026-08-01T11:00:00Z",updated_at:"2026-08-01T11:00:00Z",body:"Follow-up note without verdict"}]]' \
  > "$COMMENTS9"
run_case FAKE_PR_VIEW_JSON="$PR3" FAKE_RUNS_JSON="$RUNS3" FAKE_CHECKS_JSON="$CHECKS3" FAKE_COMMENTS_JSON="$COMMENTS9" -- 42
if [ "$RC" -eq 0 ] \
  && grep -qF 'review (claude[bot]): comment 902 present (updated 2026-08-01T11:00:00Z), last line is not an exact "VERDICT: PASS|BLOCK <sha>"' <<<"$OUT" \
  && grep -qF "⚠️  earlier BLOCK verdict for head $SHA_HEAD in comment 901 (a BLOCK for the head SHA stands until a new commit is pushed)" <<<"$OUT"; then
  ok "earlier BLOCK: warns that earlier BLOCK verdict stands for head SHA"
else
  bad "earlier BLOCK (rc=$RC out=$OUT)"
fi

# --- 8b. near-miss last lines are not an exact VERDICT line: each its own fixture, no head match
# The PR's head SHA has letters, so the upper-case variant differs from it.
SHA_LETTERS="abcdef0123456789abcdef0123456789abcdef01"
PR8B="$WORK/pr8b.json"
jq -nc --arg sha "$SHA_LETTERS" \
  '{number:47,state:"OPEN",isDraft:false,mergeable:"MERGEABLE",mergeStateStatus:"CLEAN",headRefName:"feat/near",headRefOid:$sha,baseRefName:"main",url:"https://github.example/acme/widget/pull/47",reviews:[]}' \
  > "$PR8B"
N8B=0
for near in "verdict: PASS $SHA_LETTERS" "VERDICT:  PASS $SHA_LETTERS" \
  "VERDICT: PASS  $SHA_LETTERS" " VERDICT: PASS $SHA_LETTERS" "VERDICT: PASS ${SHA_LETTERS^^}"; do
  N8B=$((N8B + 1))
  C8B="$WORK/comments8b-$N8B.json"
  jq -nc --arg body "$near" --argjson cid "$((8100 + N8B))" \
    '[[{id:$cid,user:{login:"claude[bot]"},created_at:"2026-08-01T10:00:00Z",updated_at:"2026-08-01T10:00:00Z",body:$body}]]' \
    > "$C8B"
  run_case FAKE_PR_VIEW_JSON="$PR8B" FAKE_RUNS_JSON="$RUNS3" FAKE_CHECKS_JSON="$CHECKS3" FAKE_COMMENTS_JSON="$C8B" -- 47
  if [ "$RC" -eq 0 ] && grep -qF 'last line is not an exact "VERDICT: PASS|BLOCK <sha>"' <<<"$OUT" \
    && ! grep -qF "matches head" <<<"$OUT"; then
    ok "8b-$N8B: near-miss last line is not an exact VERDICT line, no head match"
  else
    bad "8b-$N8B: near-miss last line ($near) (rc=$RC out=$OUT)"
  fi
done

# --- 8c. trailing blanks after the SHA still match head (the review workflow's own rule)
C8C="$WORK/comments8c.json"
jq -nc --arg sha "$SHA_LETTERS" \
  '[[{id:8201,user:{login:"claude[bot]"},created_at:"2026-08-01T10:00:00Z",updated_at:"2026-08-01T10:00:00Z",body:("VERDICT: PASS " + $sha + "  \t")}]]' \
  > "$C8C"
run_case FAKE_PR_VIEW_JSON="$PR8B" FAKE_RUNS_JSON="$RUNS3" FAKE_CHECKS_JSON="$CHECKS3" FAKE_COMMENTS_JSON="$C8C" -- 47
if [ "$RC" -eq 0 ] && grep -qF "review (claude[bot]): VERDICT: PASS $SHA_LETTERS (matches head, comment 8201, updated 2026-08-01T10:00:00Z)" <<<"$OUT"; then
  ok "8c: trailing blanks after the SHA still match head"
else
  bad "8c: trailing blanks after the SHA (rc=$RC out=$OUT)"
fi

# --- 10. Multi-page --paginate --slurp comments -----------------------------
COMMENTS10="$WORK/comments10.json"
jq -nc --arg sha "$SHA_HEAD" --arg old "$SHA_OLD" \
  '[[{id:1001,user:{login:"claude[bot]"},created_at:"2026-08-01T09:00:00Z",updated_at:"2026-08-01T09:00:00Z",body:("VERDICT: BLOCK " + $old)},{id:1002,user:{login:"alice"},created_at:"2026-08-01T12:00:00Z",updated_at:"2026-08-01T12:00:00Z",body:("VERDICT: PASS " + $sha)}],[{id:1003,user:{login:"claude[bot]"},created_at:"2026-08-01T10:00:00Z",updated_at:"2026-08-01T10:00:00Z",body:("VERDICT: PASS " + $sha)},{id:1004,user:{login:"bob"},created_at:"2026-08-01T13:00:00Z",updated_at:"2026-08-01T13:00:00Z",body:"human note"}]]' \
  > "$COMMENTS10"
run_case FAKE_PR_VIEW_JSON="$PR3" FAKE_RUNS_JSON="$RUNS3" FAKE_CHECKS_JSON="$CHECKS3" FAKE_COMMENTS_JSON="$COMMENTS10" -- 42
if [ "$RC" -eq 0 ] \
  && grep -qF "review (claude[bot]): VERDICT: PASS $SHA_HEAD (matches head, comment 1003, updated 2026-08-01T10:00:00Z)" <<<"$OUT"; then
  ok "multi-page slurp: ignores non-bot comments and selects newest bot comment on page 2"
else
  bad "multi-page slurp (rc=$RC out=$OUT)"
fi

# --- 11. SYG_MERGE_REVIEW_LOGIN override via env and .claude/seyag.toml -----
COMMENTS11="$WORK/comments11.json"
jq -nc --arg sha "$SHA_HEAD" \
  '[[{id:1101,user:{login:"claude[bot]"},created_at:"2026-08-01T09:00:00Z",updated_at:"2026-08-01T09:00:00Z",body:("VERDICT: BLOCK " + $sha)},{id:1102,user:{login:"review-bot[bot]"},created_at:"2026-08-01T10:00:00Z",updated_at:"2026-08-01T10:00:00Z",body:("VERDICT: PASS " + $sha)}]]' \
  > "$COMMENTS11"
run_case SYG_MERGE_REVIEW_LOGIN="review-bot[bot]" \
  FAKE_PR_VIEW_JSON="$PR3" FAKE_RUNS_JSON="$RUNS3" FAKE_CHECKS_JSON="$CHECKS3" FAKE_COMMENTS_JSON="$COMMENTS11" -- 42
if [ "$RC" -eq 0 ] \
  && grep -qF "review (review-bot[bot]): VERDICT: PASS $SHA_HEAD (matches head, comment 1102, updated 2026-08-01T10:00:00Z)" <<<"$OUT"; then
  ok "SYG_MERGE_REVIEW_LOGIN env override: uses custom bot login"
else
  bad "SYG_MERGE_REVIEW_LOGIN env override (rc=$RC out=$OUT)"
fi

PROJ11="$WORK/proj11"
mkdir -p "$PROJ11/.claude"
printf 'syg_merge_review_login = "review-bot[bot]"\n' > "$PROJ11/.claude/seyag.toml"
run_case CLAUDE_PROJECT_DIR="$PROJ11" \
  FAKE_PR_VIEW_JSON="$PR3" FAKE_RUNS_JSON="$RUNS3" FAKE_CHECKS_JSON="$CHECKS3" FAKE_COMMENTS_JSON="$COMMENTS11" -- 42
if [ "$RC" -eq 0 ] \
  && grep -qF "review (review-bot[bot]): VERDICT: PASS $SHA_HEAD (matches head, comment 1102, updated 2026-08-01T10:00:00Z)" <<<"$OUT"; then
  ok "SYG_MERGE_REVIEW_LOGIN config.toml override: loads from CLAUDE_PROJECT_DIR/.claude/seyag.toml"
else
  bad "SYG_MERGE_REVIEW_LOGIN config.toml override (rc=$RC out=$OUT)"
fi

# --- 12. -R owner/repo forwarding -------------------------------------------
LOG12="$WORK/gh-12.log"
run_case FAKE_GH_CALL_LOG="$LOG12" \
  FAKE_PR_VIEW_JSON="$PR3" FAKE_RUNS_JSON="$RUNS3" FAKE_CHECKS_JSON="$CHECKS3" FAKE_COMMENTS_JSON="$COMMENTS3" -- 42 -R acme/widget
if [ "$RC" -eq 0 ] \
  && grep -qF "pr view 42 --repo acme/widget" "$LOG12" \
  && grep -qF "repos/acme/widget/actions/runs?head_sha=$SHA_HEAD&per_page=100" "$LOG12" \
  && grep -qF "repos/acme/widget/commits/$SHA_HEAD/check-runs?per_page=100" "$LOG12" \
  && grep -qF "repos/acme/widget/issues/42/comments?per_page=100" "$LOG12"; then
  ok "-R owner/repo: forwards --repo on pr view and repos/owner/repo on api calls"
else
  bad "-R owner/repo (rc=$RC log=$(cat "$LOG12" 2>/dev/null))"
fi

# --- 13. Failures -> exit 1 -------------------------------------------------
run_case FAKE_PR_VIEW_EXIT=1 -- 42
if [ "$RC" -eq 1 ] && grep -qF "pr-state: cannot read PR #42:" <<<"$OUT"; then
  ok "failure (pr view): exits 1 with diagnostic"
else
  bad "failure (pr view) (rc=$RC out=$OUT)"
fi

run_case FAKE_PR_VIEW_JSON="$PR3" FAKE_RUNS_EXIT=1 FAKE_CHECKS_JSON="$CHECKS3" FAKE_COMMENTS_JSON="$COMMENTS3" -- 42
if [ "$RC" -eq 1 ] \
  && grep -qF "workflow runs ($SHA8): unavailable (" <<<"$OUT" \
  && grep -qF "check runs ($SHA8): 1" <<<"$OUT" \
  && grep -qF "review (claude[bot]): VERDICT: PASS $SHA_HEAD" <<<"$OUT"; then
  ok "failure (actions/runs): prints unavailable, continues to checks and review, exits 1"
else
  bad "failure (actions/runs) (rc=$RC out=$OUT)"
fi

run_case FAKE_PR_VIEW_JSON="$PR3" FAKE_RUNS_JSON="$RUNS3" FAKE_CHECKS_JSON="$CHECKS3" FAKE_COMMENTS_EXIT=1 -- 42
if [ "$RC" -eq 1 ] && grep -qF "review (claude[bot]): unavailable (" <<<"$OUT"; then
  ok "failure (comments): prints review unavailable and exits 1"
else
  bad "failure (comments) (rc=$RC out=$OUT)"
fi

PR13D="$WORK/pr13d.json"
jq -nc '{number:45,state:"OPEN",isDraft:false,mergeable:"MERGEABLE",mergeStateStatus:"CLEAN",headRefName:"feat/bad",headRefOid:"not-a-40-hex-sha",baseRefName:"main",url:"https://github.example/acme/widget/pull/45",reviews:[]}' \
  > "$PR13D"
COMMENTS13D="$WORK/comments13d.json"
jq -nc --arg sha "$SHA_HEAD" \
  '[[{id:1301,user:{login:"claude[bot]"},created_at:"2026-08-01T10:00:00Z",updated_at:"2026-08-01T10:00:00Z",body:("VERDICT: PASS " + $sha)}]]' \
  > "$COMMENTS13D"
run_case FAKE_PR_VIEW_JSON="$PR13D" FAKE_COMMENTS_JSON="$COMMENTS13D" -- 45
if [ "$RC" -eq 1 ] \
  && grep -qF "workflow runs: skipped (missing valid 40-char headRefOid)" <<<"$OUT" \
  && grep -qF "check runs: skipped (missing valid 40-char headRefOid)" <<<"$OUT" \
  && grep -qF "head SHA unknown, so not compared" <<<"$OUT" \
  && ! grep -qF "STALE" <<<"$OUT"; then
  ok "failure (malformed headRefOid): skips runs and checks, verdict not compared, exits 1"
else
  bad "failure (malformed headRefOid) (rc=$RC out=$OUT)"
fi

# --- 14. Page-ceiling warning when actions/runs returns 100 items -----------
RUNS14="$WORK/runs14.json"
jq -nc '[range(1; 101) | {id: ., name: "CI", status: "completed", conclusion: "success", event: "pull_request"}]' > "$RUNS14"
run_case FAKE_PR_VIEW_JSON="$PR3" FAKE_RUNS_JSON="$RUNS14" FAKE_CHECKS_JSON="$CHECKS3" FAKE_COMMENTS_JSON="$COMMENTS3" -- 42
if [ "$RC" -eq 0 ] \
  && grep -qF "workflow runs ($SHA8): 100 (page ceiling 100 reached; list may be truncated)" <<<"$OUT"; then
  ok "page ceiling: warns when actions/runs returns 100 items"
else
  bad "page ceiling (rc=$RC out=$OUT)"
fi

exit "$fail"
