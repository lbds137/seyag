#!/bin/bash
# Fixture check for upstream-submission-guard.sh — run after ANY edit to the
# hook. Builds throwaway fixture git repos with FAKE remote URLs under a
# mktemp dir (removed on exit) and a fixture gh hosts.yml, then asserts the
# exit-code table from the spec: a gh submission that would reach a repo the
# owner doesn't own blocks (exit 2); a submission to her own repo, and every
# read, passes (exit 0).
#
# All fixture owners are neutral placeholders (`me-owner`, `other`, `third`,
# `someorg`) — no real GitHub username or org appears here.
#
# Usage: hooks/upstream-submission-guard.probe.sh   (from anywhere)

set -uo pipefail
# Hooks run here directly, not via run.sh: keep bytecode out of hooks/lib.
export PYTHONDONTWRITEBYTECODE=1

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
HOOK="$SCRIPT_DIR/upstream-submission-guard.sh"

TMP=$(mktemp -d) || { echo "FAIL [setup]: mktemp"; exit 1; }
trap 'rm -rf "$TMP"' EXIT
# Hermetic: git must not find a repo above the fixture.
export GIT_CEILING_DIRECTORIES="$TMP"

HOSTS_DIR="$TMP/hosts"
mkdir -p "$HOSTS_DIR"
cat > "$HOSTS_DIR/hosts.yml" <<'EOF'
github.com:
    user: me-owner
    oauth_token: xxxxfaketoken
    git_protocol: https
EOF

# --- fixture repos -----------------------------------------------------------
mk_repo() {
  local dir="$1"
  mkdir -p "$dir"
  git -C "$dir" init -q
}

OWN="$TMP/own"
mk_repo "$OWN"
git -C "$OWN" remote add origin https://github.com/me-owner/x.git

OTHERORG="$TMP/otherorg"
mk_repo "$OTHERORG"
git -C "$OTHERORG" remote add origin https://github.com/someorg/theirrepo.git

FORK="$TMP/fork"
mk_repo "$FORK"
git -C "$FORK" remote add origin https://github.com/me-owner/x.git
git -C "$FORK" remote add upstream https://github.com/other/x.git

FORK_BASE_ORIGIN="$TMP/fork-base-origin"
mk_repo "$FORK_BASE_ORIGIN"
git -C "$FORK_BASE_ORIGIN" remote add origin https://github.com/me-owner/x.git
git -C "$FORK_BASE_ORIGIN" remote add upstream https://github.com/other/x.git
git -C "$FORK_BASE_ORIGIN" config remote.origin.gh-resolved base

FORK_BASE_UPSTREAM="$TMP/fork-base-upstream"
mk_repo "$FORK_BASE_UPSTREAM"
git -C "$FORK_BASE_UPSTREAM" remote add origin https://github.com/me-owner/x.git
git -C "$FORK_BASE_UPSTREAM" remote add upstream https://github.com/other/x.git
git -C "$FORK_BASE_UPSTREAM" config remote.upstream.gh-resolved base

FOREIGN="$TMP/foreign"
mk_repo "$FOREIGN"
git -C "$FOREIGN" remote add origin https://github.com/me-owner/x.git
git -C "$FOREIGN" remote add other-host https://git.example.org/o/x

NOTGIT="$TMP/notgit"
mkdir -p "$NOTGIT"

ALIAS="$TMP/alias-remote"
mk_repo "$ALIAS"
git -C "$ALIAS" remote add origin https://github.com/me-owner/x.git
git -C "$ALIAS" remote add upstream git@github.com-work:other/x.git

TOKENURL="$TMP/token-url"
mk_repo "$TOKENURL"
git -C "$TOKENURL" remote add origin https://github.com/me-owner/x.git
git -C "$TOKENURL" remote add other https://faketok12345:x-oauth-basic@github.com/other/x.git

SSHPORT="$TMP/ssh-port"
mk_repo "$SSHPORT"
git -C "$SSHPORT" remote add origin https://github.com/me-owner/x.git
git -C "$SSHPORT" remote add upstream ssh://git@ssh.github.com:443/other/x.git

CASEHOST="$TMP/case-host"
mk_repo "$CASEHOST"
git -C "$CASEHOST" remote add origin https://github.com/me-owner/x.git
git -C "$CASEHOST" remote add upstream https://GitHub.com/other/x.git

GHRESOLVED_LITERAL="$TMP/gh-resolved-literal"
mk_repo "$GHRESOLVED_LITERAL"
git -C "$GHRESOLVED_LITERAL" remote add origin https://github.com/me-owner/x.git
git -C "$GHRESOLVED_LITERAL" config remote.origin.gh-resolved other/x

NIXOS_FIX="$TMP/nixos-fixture"
mk_repo "$NIXOS_FIX"
git -C "$NIXOS_FIX" remote add origin https://github.com/me-owner/x.git
git -C "$NIXOS_FIX" remote add upstream https://github.com/NixOS/nixpkgs.git

BADBYTE="$TMP/bad-byte"
mk_repo "$BADBYTE"
git -C "$BADBYTE" remote add origin https://github.com/me-owner/x.git
git -C "$BADBYTE" remote add bad https://github.com/other/placeholder.git
git -C "$BADBYTE" config remote.bad.url "$(printf 'https://github.com/other/x\xffbadbyte.git')"

FAILURES=0

# run <expected-exit> <label> <cwd> <extra-env-assigns...> -- <cmd>
run() {
  local expected="$1" label="$2" cwd="$3"
  shift 3
  local envs=()
  while [ "$1" != "--" ]; do
    envs+=("$1")
    shift
  done
  shift
  local cmd="$1"
  printf '%s' "$cmd" \
    | jq -Rsc --arg c "$cwd" '{tool_name:"Bash",tool_input:{command:.},cwd:$c}' \
    | env -u SYG_OWN_OWNERS GH_CONFIG_DIR="$HOSTS_DIR" "${envs[@]}" \
        timeout 20 "$HOOK" >"$TMP/out" 2>&1
  local actual=$?
  if [ "$actual" -eq "$expected" ]; then
    printf 'PASS  (exit %d)  %s\n' "$actual" "$label"
  else
    printf 'FAIL  (exit %d, expected %d)  %s\n' "$actual" "$expected" "$label"
    sed 's/^/      /' "$TMP/out"
    FAILURES=$((FAILURES + 1))
  fi
}

# --- own repo: submissions pass ----------------------------------------------
run 0 "own origin: pr create" "$OWN" -- "gh pr create --fill"
run 0 "own origin: issue create" "$OWN" -- "gh issue create -t x -b y"

# --- non-own origin blocks ----------------------------------------------------
run 2 "someorg origin: pr create" "$OTHERORG" -- "gh pr create --fill"

# --- fork (origin own, upstream not) -----------------------------------------
run 2 "fork, no -R: pr create" "$FORK" -- "gh pr create --fill"
run 0 "fork, -R me-owner/x: pr create" "$FORK" -- "gh pr create -R me-owner/x --fill"
run 0 "fork, --repo=me-owner/x: pr create" "$FORK" -- "gh pr create --repo=me-owner/x --fill"
run 0 "fork, gh-resolved=base on origin" "$FORK_BASE_ORIGIN" -- "gh pr create --fill"
run 2 "fork, gh-resolved=base on upstream" "$FORK_BASE_UPSTREAM" -- "gh pr create --fill"

# --- explicit non-own target from an own repo --------------------------------
run 2 "own repo, -R other/x: pr create" "$OWN" -- "gh pr create -R other/x --fill"
run 2 "own repo, GH_REPO=other/x prefix" "$OWN" -- "GH_REPO=other/x gh pr create --fill"
run 2 "own repo, gh -R other/x issue create" "$OWN" -- "gh -R other/x issue create -t a -b b"

# --- bypass -------------------------------------------------------------------
run 0 "bypass matches target" "$OWN" -- \
  "SYG_UPSTREAM_CHECKED=other/x gh pr create -R other/x --fill"
run 2 "bypass value mismatched" "$OWN" -- \
  "SYG_UPSTREAM_CHECKED=nope/nope gh pr create -R other/x --fill"
run 2 "bypass quote-adjacent (does not count)" "$OWN" -- \
  "echo 'SYG_UPSTREAM_CHECKED=other/x' && gh pr create -R other/x --fill"
run 0 "SYG_ bypass matches target" "$OWN" -- \
  "SYG_UPSTREAM_CHECKED=other/x gh pr create -R other/x --fill"

# --- gh api ---------------------------------------------------------------
run 2 "gh api -X POST to other/x/issues" "$OWN" -- \
  "gh api -X POST repos/other/x/issues -f title=a"
run 2 "gh api --method=patch to other/x/issues/3" "$OWN" -- \
  "gh api --method=patch repos/other/x/issues/3 -f state=closed"
run 2 "gh api implicit POST (-f only) to other/x/issues" "$OWN" -- \
  "gh api -f title=a repos/other/x/issues"
run 0 "gh api GET to other/x/issues" "$OWN" -- \
  "gh api repos/other/x/issues"
run 0 "gh api -X POST to own me-owner/x/issues" "$OWN" -- \
  "gh api -X POST repos/me-owner/x/issues -f title=a"
run 2 "gh api {owner}/{repo} placeholder in the fork" "$FORK" -- \
  "gh api repos/{owner}/{repo}/pulls -f title=a"
run 2 "gh api leading slash, security-advisories" "$OWN" -- \
  "gh api /repos/other/x/security-advisories/reports -f summary=a"

# --- URL operand / reads -------------------------------------------------------
run 2 "gh issue comment on a github.com URL" "$OWN" -- \
  "gh issue comment https://github.com/other/x/issues/5 -b hi"
run 0 "gh pr view -R other/x (a read)" "$OWN" -- \
  "gh pr view 3 -R other/x"
run 0 "gh pr checks in the fork (a read)" "$FORK" -- \
  "gh pr checks 3"

# --- non-GitHub remote only, plus own origin ----------------------------------
run 0 "non-GitHub foreign remote ignored" "$FOREIGN" -- "gh pr create --fill"

# --- cd tracking (compounding) ------------------------------------------------
run 2 "leading cd <fork dir> && gh pr create" "$OWN" -- \
  "cd $FORK && gh pr create --fill"
run 0 "cd ~/nonexistent-literal resolves without crashing" "$OWN" \
  HOME="$TMP/fakehome" -- \
  "cd ~/nonexistent-literal && gh pr create --fill"
run 2 "chained literal cds compound (cd TMP && cd fork)" "$OWN" -- \
  "cd $TMP && cd fork && gh pr create --fill"
# A repo literally named `~other` inside OWN: with no such user bash leaves
# `~other` literal and cd enters OWN/~other, so the gh is judged there, where
# the non-own origin other/x blocks.
TILDE_DIR="$OWN/~other"
mk_repo "$TILDE_DIR"
git -C "$TILDE_DIR" remote add origin https://github.com/other/x.git
run 2 "cd ~other enters a literal OWN/~other repo (bash's fallback)" "$OWN" -- \
  "cd ~other && gh pr create --fill"

# --- own-owners source ----------------------------------------------------------
run 0 "SYG_OWN_OWNERS covers the fork's upstream owner" "$FORK" \
  SYG_OWN_OWNERS="me-owner other" -- "gh pr create --fill"
run 0 "no hosts.yml and no env: fail-open" "$NOTGIT" \
  GH_CONFIG_DIR="$TMP/no-such-dir" -- "gh pr create --fill"

# --- not a real submission shape -------------------------------------------------
run 0 "quoted mention of gh pr create" "$OWN" -- \
  'echo "gh pr create -R other/x"'
run 2 "sudo runner prefix before a blocked gh" "$OWN" -- \
  "sudo gh pr create -R other/x --fill"
run 2 "timeout 5 runner prefix before a blocked gh" "$OWN" -- \
  "timeout 5 gh pr create -R other/x --fill"

# --- fd-3 transport: a > 128 KiB heredoc in front of the gh call -------------
BIG_HEREDOC=$(printf 'x%.0s' $(seq 1 140000))
run 2 "128 KiB heredoc ahead of a blocked gh call (fd-3 transport)" "$OWN" -- \
  "cat <<'BIGEOF'
$BIG_HEREDOC
BIGEOF
gh pr create -R other/x --fill"

# =============================================================================
# Review round 1 additions
# =============================================================================

# --- item 1: -f/-F mean --fill/--body-file for pr/issue, not field flags ----
run 2 "pr create -f -R other/x: -f is --fill, not a field flag" "$OWN" -- \
  "gh pr create -f -R other/x"

# --- item 2: attached -R/-X forms --------------------------------------------
run 2 "attached -Rother/x" "$OWN" -- "gh pr create -Rother/x --fill"
run 2 "attached -R=other/x" "$OWN" -- "gh pr create -R=other/x --fill"
run 2 "gh -Rother/x issue create" "$OWN" -- "gh -Rother/x issue create -t a -b b"
run 2 "gh api --field=k=v implicit POST" "$OWN" -- \
  "gh api repos/other/x/issues --field=k=v"
run 2 "gh api --raw-field=k=v implicit POST" "$OWN" -- \
  "gh api repos/other/x/issues --raw-field=k=v"
run 2 "gh api -ftitle=a implicit POST (attached)" "$OWN" -- \
  "gh api repos/other/x/issues -ftitle=a"
run 2 "gh api --input=file implicit POST" "$OWN" -- \
  "gh api repos/other/x/issues --input=file"
run 2 "gh api -XPOST attached method" "$OWN" -- \
  "gh api -XPOST repos/other/x/issues"

# --- item 3: gh api value flags that must skip their value word -------------
run 2 "gh api -q .id (value flag) then -f title=a" "$OWN" -- \
  "gh api -q .id repos/other/x/issues -f title=a"

# --- item 4: pr new / issue new aliases --------------------------------------
run 2 "gh pr new === create" "$OWN" -- "gh pr new -R other/x --fill"
run 2 "gh issue new === create" "$OWN" -- "gh issue new -R other/x -t a -b b"

# --- item 5: pr/issue close WITH a comment is a submission; api commits/comments
run 2 "gh pr close -c is a submission" "$OWN" -- \
  "gh pr close 3 -c done -R other/x"
run 2 "gh issue close --comment is a submission" "$OWN" -- \
  "gh issue close 3 --comment done -R other/x"
run 0 "gh pr close (bare, no comment) in the fork" "$FORK" -- "gh pr close 3"
run 2 "gh api commits/SHA/comments endpoint" "$OWN" -- \
  "gh api -X POST repos/other/x/commits/abc123/comments -f body=hi"

# --- item 6: gh api literal endpoint wins over GH_REPO -----------------------
run 2 "gh api literal endpoint beats GH_REPO" "$OWN" -- \
  "GH_REPO=me-owner/x gh api -X POST repos/other/x/issues -f a=b"

# --- item 7: URL scan across every operand; -R/GH_REPO and URL both targets -
run 2 "pr edit --add-label bug <url> (url anywhere in operands)" "$OWN" -- \
  "gh pr edit --add-label bug https://github.com/other/x/pull/5"
run 2 "pr comment <url> -R me-owner/x: BOTH are targets, url is non-own" "$OWN" -- \
  "gh pr comment https://github.com/other/x/pull/5 -R me-owner/x -b hi"

# --- item 8: export GH_REPO earlier in the same command text ----------------
run 2 "export GH_REPO=other/x && gh pr create in own repo" "$OWN" -- \
  "export GH_REPO=other/x && gh pr create --fill"

# --- item 9: chained cds compound (own case above); already added above -----

# --- item 10: remote parsing robustness --------------------------------------
run 2 "alias remote (git@github.com-work:o/r)" "$ALIAS" -- "gh pr create --fill"
run 2 "userinfo/token stripped from a remote URL" "$TOKENURL" -- "gh pr create --fill"
run 2 "ssh port form (ssh://git@ssh.github.com:443/...)" "$SSHPORT" -- "gh pr create --fill"
run 2 "GitHub.com host (case-insensitive)" "$CASEHOST" -- "gh pr create --fill"
run 2 "gh-resolved=other/x literal (not base) on origin" "$GHRESOLVED_LITERAL" -- \
  "gh pr create --fill"

# --- item 11: SYG_OWN_OWNERS unions with hosts.yml; case-insensitive both
run 0 "case-insensitive bypass matches mixed-case remote owner" "$NIXOS_FIX" -- \
  "SYG_UPSTREAM_CHECKED=NixOS/nixpkgs gh pr create --fill"
run 2 "SYG_OWN_OWNERS=\",\" parses empty, falls back to hosts.yml" "$FORK" \
  SYG_OWN_OWNERS="," -- "gh pr create --fill"

# --- item 12: bypass read ONLY from the gh command's own prefix --------------
run 0 "bypass value as a quoted argv word" "$OWN" -- \
  'SYG_UPSTREAM_CHECKED="other/x" gh pr create -R other/x'
run 2 "mention via echo, then ; gh — does not bypass" "$OWN" -- \
  'echo " SYG_UPSTREAM_CHECKED=other/x "; gh pr create -R other/x'
run 2 "assignment prefixes a DIFFERENT command (true), not gh" "$OWN" -- \
  "SYG_UPSTREAM_CHECKED=other/x true; gh pr create -R other/x"
run 2 "bypass mention inside a heredoc body does not count" "$OWN" -- \
  "cat <<'HDEOF'
SYG_UPSTREAM_CHECKED=other/x
HDEOF
gh pr create -R other/x --fill"
run 0 "two different non-own targets, two bypass assignments" "$OWN" -- \
  "SYG_UPSTREAM_CHECKED=other/x SYG_UPSTREAM_CHECKED=third/z gh pr comment https://github.com/third/z/pull/1 -R other/x -b hi"
run 2 "two different non-own targets, only one bypassed" "$OWN" -- \
  "SYG_UPSTREAM_CHECKED=other/x gh pr comment https://github.com/third/z/pull/1 -R other/x -b hi"

# --- item 13: robustness on a non-UTF-8 byte in a remote URL -----------------
# The byte decodes (via errors="replace") to a garbled but still non-own repo
# name ("other/x<U+FFFD>badbyte"), so this correctly still BLOCKS — the
# behavior under test is "no crash, no traceback", asserted separately below.
run 2 "non-UTF-8 byte in a remote URL: decodes without crashing" \
  "$BADBYTE" -- "gh pr create --fill"

# --- item 14: word-bounded prefilter -----------------------------------------
run 0 "ls ~/Projects/the-night-house does not spawn python" "$OWN" -- \
  "ls ~/Projects/the-night-house"

# =============================================================================
# Review round 2 additions: per-subcommand flag tables, reopen -c, attached
# -c, api query strings
# =============================================================================
U2=https://github.com/other/x/pull/3
run 2 "pr review -a is a boolean (--approve), URL still scanned" "$OWN" -- \
  "gh pr review -a $U2"
run 2 "pr review -r is a boolean (--request-changes)" "$OWN" -- \
  "gh pr review -r $U2 -b no"
run 2 "pr review -c is a boolean (--comment)" "$OWN" -- \
  "gh pr review -c $U2 -b hi"
run 2 "issue close attached -cbye" "$OWN" -- \
  "gh issue close https://github.com/other/x/issues/5 -cbye"
run 2 "pr close attached -c=bye" "$OWN" -- \
  "gh pr close $U2 -c=bye"
run 2 "issue reopen -c posts a comment" "$OWN" -- \
  "gh issue reopen https://github.com/other/x/issues/5 -c back"
run 2 "pr reopen --comment posts a comment" "$OWN" -- \
  "gh pr reopen $U2 --comment back"
run 2 "gh api endpoint with a query string" "$OWN" -- \
  "gh api -X POST 'repos/other/x/issues?foo=1' -f title=a"
run 0 "control: pr review 3 -a in an own repo" "$OWN" -- \
  "gh pr review 3 -a"
run 0 "control: pr create -a/-r still consume values in an own repo" "$OWN" -- \
  "gh pr create -a someone -r other --fill"
run 0 "control: bare issue reopen (no comment)" "$OWN" -- \
  "gh issue reopen https://github.com/other/x/issues/5"

# =============================================================================
# Review round 3 additions: every review-c/cases4.sh shape (owner names
# swapped for the fixture's), plus message pins
# =============================================================================
mkdir -p "$FORK/sub"
NL=$'\n'

# assert_out <label> <present|absent|first-line> <fixed string>: checks the
# stdout+stderr of the LAST run.
assert_out() {
  local label="$1" mode="$2" s="$3" ok=1
  case "$mode" in
    present) grep -qF -- "$s" "$TMP/out" || ok=0 ;;
    absent) ! grep -qF -- "$s" "$TMP/out" || ok=0 ;;
    first-line) [ "$(head -n 1 "$TMP/out")" = "$s" ] || ok=0 ;;
  esac
  if [ "$ok" = 1 ]; then
    printf 'PASS  (output)  %s\n' "$label"
  else
    printf 'FAIL  (output)  %s\n' "$label"
    sed 's/^/      /' "$TMP/out"
    FAILURES=$((FAILURES + 1))
  fi
}

# --- substitution / capture shapes -------------------------------------------
run 2 "r3: heredoc body in quoted subst" "$OWN" -- \
  "gh pr create -R other/x --title t --body \"\$(cat <<'EOF'${NL}Body line${NL}EOF${NL})\""
run 2 "r3: heredoc body, fork, no -R" "$FORK" -- \
  "gh pr create --title t --body \"\$(cat <<'EOF'${NL}Body${NL}EOF${NL})\""
run 0 "r3: heredoc body, own" "$OWN" -- \
  "gh pr create --title t --body \"\$(cat <<'EOF'${NL}Body${NL}EOF${NL})\""
# A heredoc body is data unless a shell runs it (a script written to disk).
run 0 "r4: script written via heredoc, unverifiable -R in body" "$OWN" -- \
  "cat > x.sh <<'EOF'${NL}url=\$(gh pr create -R \"\$R\" --fill)${NL}EOF"
run 0 "r4: script written via heredoc, non-own -R in body" "$OWN" -- \
  "cat > x.sh <<'EOF'${NL}url=\$(gh pr create -R other/x --fill)${NL}EOF"
run 0 "r4: backtick mention in a commit-message heredoc" "$OWN" -- \
  "git commit -m \"\$(cat <<'EOF'${NL}\`gh pr comment https://github.com/other/x/pull/3\`${NL}EOF${NL})\""
run 0 "r4: \$(gh …) mention in a PR-body heredoc" "$OWN" -- \
  "gh pr create -R me-owner/x --body \"\$(cat <<'EOF'${NL}Mentions \$(gh pr create -R other/x) here${NL}EOF${NL})\""
run 2 "r4: heredoc piped into bash runs" "$OWN" -- \
  "cat <<'EOF' | bash${NL}url=\$(gh pr create -R other/x --fill)${NL}EOF"
run 2 "r4: bash reading a heredoc runs" "$OWN" -- \
  "bash <<'EOF'${NL}gh pr create -R other/x --fill${NL}EOF"
run 2 "r4: real substitution after a heredoc still blocks" "$OWN" -- \
  "cat > x.sh <<'EOF'${NL}inert${NL}EOF${NL}url=\"\$(gh pr create -R other/x --fill)\""
run 2 "r3: unquoted assign capture" "$OWN" -- 'PR=$(gh pr create -R other/x --fill)'
run 2 "r3: quoted assign capture" "$OWN" -- 'url="$(gh pr create -R other/x --fill)"'
run 2 "r3: backtick capture" "$OWN" -- 'x=`gh pr create -R other/x --fill`'
run 2 "r3: echo quoted subst" "$OWN" -- 'echo "$(gh pr create -R other/x --fill)"'
run 2 "r3: eval string" "$OWN" -- 'eval "gh pr create -R other/x --fill"'
# Deferral-state replay: the real call runs in OWN (anchored before the later
# `cd ../fork`), so hypothetical worlds are never walked.
run 0 "r3: unquoted capture, then cd into the fork (in order)" "$OWN" -- \
  'PR=$(gh pr create --fill); cd ../fork'
run 2 "t593 post-cd capture blocks" "$OWN" -- \
  'cd ../fork; PR=$(gh pr create --fill)'
run 2 "t593 heredoc after cd blocks" "$OWN" -- \
  "cd ../fork && cat <<EOF${NL}\$(gh pr create --fill)${NL}EOF"
run 2 "t593r2 heredoc piece-match" "$OWN" -- \
  "echo gh pr create --fill; cd ../fork && cat <<EOF${NL}\$(gh pr create --fill)${NL}EOF"
run 2 "t593r3 heredoc literal capture blocks" "$OWN" -- \
  "echo '\$(gh pr create --fill)'; cd ../fork && cat <<EOF${NL}\$(gh pr create --fill)${NL}EOF"
run 2 "t593 env -C into fork blocks" "$OWN" -- \
  "env -C ../fork gh pr create --fill"
run 2 "r3: cd inside a quoted substitution applies within it" "$OWN" -- \
  'echo "$(cd ../fork && gh pr create --fill)"'
run 0 "r3: cd inside a substitution doesn't leak out" "$OWN" -- \
  'echo "$(cd ../fork)"; gh pr create --fill'
# A substitution inside nested `bash -c` strings: two wrappers walk it inline
# below MAX_WRAPPER_DEPTH (control); three put it at the cap, where it is
# judged through the leftover replay.
run 2 "substitution under two bash -c wrappers, cd fork (below-cap control)" "$OWN" -- \
  'bash -c "bash -c \"echo \\\"\\\$(cd ../fork; gh pr create --fill)\\\"\""'
run 2 "substitution under three bash -c wrappers (at the cap), cd fork" "$OWN" -- \
  'bash -c "bash -c \"bash -c \\\"echo \\\\\\\"\\\\\\\$(cd ../fork; gh pr create --fill)\\\\\\\"\\\"\""'
# The same argv judged at a real position, then a
# cap-depth leftover span repeating it after a cd. The argv-only dedup
# skipped the span occurrence; keyed on (argv, cwd, env) it is judged in
# OTHERORG, whose non-own origin blocks.
run 2 "issue-69 shape: real-position gh pr create, cap-depth span repeats it in otherorg" "$OWN" -- \
  "gh pr create --fill; "'bash -c "bash -c \"bash -c \\\"echo \\\\\\\"\\\\\\\$(cd ../otherorg; gh pr create --fill)\\\\\\\"\\\"\""'
run 0 "issue-69 dedup pin: same argv in the same dir is still deduped" "$OWN" -- \
  "gh pr create --fill; "'bash -c "bash -c \"bash -c \\\"echo \\\\\\\"\\\\\\\$(gh pr create --fill)\\\\\\\"\\\"\""'

# --- URL operand spellings gh accepts ----------------------------------------
run 2 "r3: http://www. URL" "$OWN" -- "gh pr comment http://www.github.com/other/x/pull/3 -b hi"
run 2 "r3: GitHub.com URL" "$OWN" -- "gh pr comment https://GitHub.com/other/x/pull/3 -b hi"
run 2 "r3: www issue URL" "$OWN" -- "gh issue comment https://www.github.com/other/x/issues/5 -b hi"

# --- -R spellings gh accepts, and unverifiable values ------------------------
run 2 "r3: -R ssh:// URL" "$OWN" -- "gh pr create -R ssh://git@github.com/other/x --fill"
run 0 "r3: -R scp form own" "$OWN" -- "gh pr create -R git@github.com:me-owner/x.git --fill"
run 2 "r3: -R scp form other" "$OWN" -- "gh pr create -R git@github.com:other/x.git --fill"
run 0 "r3: -R HOST/OWNER/REPO own" "$OWN" -- "gh pr create -R github.com/me-owner/x --fill"
run 2 "r3: -R \"\$REPO\" is unverifiable (no fallback to own remotes)" "$OWN" -- \
  'gh pr create -R "$REPO" --fill'
assert_out "r3: unverifiable -R names the fix" present \
  "re-run with the literal owner/repo so it can be judged"
run 2 "r3: -R \"\$OWNER/x\" is unverifiable, not owner \$OWNER" "$OWN" -- \
  'gh pr create -R "$OWNER/x" --fill'
assert_out "r3: unverifiable -R never displays \$OWNER as an owner" absent '$OWNER'
run 2 "r3: -R that doesn't parse is unverifiable" "$OWN" -- "gh pr create -R a/b/c/d --fill"
run 2 "r3: GH_REPO=\$(…) prefix is unverifiable" "$OWN" -- \
  'GH_REPO="$(cat f)" gh pr create --fill'
run 0 "r3: empty -R \"\" is unset (own remotes)" "$OWN" -- 'gh pr create -R "" --fill'

# --- a $ target stays unverifiable (TASK-593: resolution ruled out) ------
# Review of a resolver for these values found a stale-value path in every
# round; each command below is one, or a replay hit it was meant to allow.
# All stay blocked: bash can give the name another value than the text shows.
run 2 "exported GH_REPO literal, then -R \$GH_REPO" "$OWN" -- \
  'export GH_REPO=me-owner/x; gh pr edit 5 -R $GH_REPO'
run 2 "literal for-list in a mixed slug" "$OWN" -- \
  'for r in a b; do gh pr create --repo me-owner/$r; done'
run 2 "same-command assignment in a mixed slug" "$OWN" -- \
  'r=x; gh pr create --repo me-owner/$r --fill'
run 2 "unresolvable variable" "$OWN" -- 'gh pr create -R "$MISSING_VAR" --fill'
assert_out "unresolvable variable: unverifiable hint present" present \
  "re-run with the literal owner/repo so it can be judged"
run 2 "env-only name is not tracked state" "$OWN" RUNV=me-owner/x -- \
  'gh pr create -R $RUNV --fill'
run 2 "glob in the value" "$OWN" -- "r='*/me-owner/x'; gh pr create -R \$r --fill"
run 2 "loop-carried reassignment" "$OWN" -- \
  'r=me-owner/x; for i in 1 2; do gh pr create --repo $r --fill; r=other/x; done'
run 2 "while-carried reassignment" "$OWN" -- \
  'r=me-owner/x; while true; do gh pr create --repo $r --fill; r=other/x; done'
run 2 "eval rebinds the name" "$OWN" -- \
  'r=me-owner/x; eval r=other/x; gh pr create --repo $r --fill'
printf 'r=other/x\n' >"$TMP/env.sh"
run 2 "source rebinds the name" "$OWN" -- \
  'r=me-owner/x; . ./env.sh; gh pr create --repo $r --fill'
run 2 "eval in a for body" "$OWN" -- \
  'r=me-owner/x; for i in 1 2; do gh pr create --repo $r --fill; eval r=other/x; done'
run 2 "eval in a while body" "$OWN" -- \
  'r=me-owner/x; while true; do gh pr create --repo $r --fill; eval r=other/x; break; done'
run 2 "function defined in a brace group rebinds" "$OWN" -- \
  '{ f(){ r=other/x; }; }; r=me-owner/x; f; gh pr create --repo $r --fill'
run 2 "function defined in an if body rebinds" "$OWN" -- \
  'if true; then f(){ r=other/x; }; fi; r=me-owner/x; f; gh pr create --repo $r --fill'
run 2 "background for loop never sets the name" "$OWN" -- \
  'for r in me-owner/x; do :; done & gh pr create --repo "$r" --fill'
run 2 "piped for loop never sets the name" "$OWN" -- \
  'for r in me-owner/x; do :; done | cat; gh pr create --repo "$r" --fill'
run 2 "break before an inner for loop" "$OWN" -- \
  'for i in 1; do break; for r in me-owner/x; do :; done; done; gh pr create --repo "$r" --fill'
run 2 "read -ar rebinds the name" "$OWN" -- \
  'r=me-owner/x; read -ar <<<"other/x"; gh pr create --repo "$r" --fill'
run 2 "wait -pr rebinds the name" "$OWN" -- \
  'r=me-owner/x; wait -pr; gh pr create --repo "$r" --fill'
run 2 "source spelled through a variable" "$OWN" -- \
  'r=me-owner/x; c=.; $c ./env.sh; gh pr create --repo "$r" --fill'
run 2 "eval spelled through a variable" "$OWN" -- \
  'r=me-owner/x; c=eval; "${c}" "$(cat f)"; gh pr create --repo "$r" --fill'
run 2 "subshell assignment never reaches gh" "$OWN" -- \
  '( r=me-owner/x ); gh pr create --repo "$r" --fill'
run 2 "pipeline assignment never reaches gh" "$OWN" -- \
  'r=me-owner/x | cat; gh pr create --repo "$r" --fill'
run 2 "short-circuited assignment never reaches gh" "$OWN" -- \
  'false && r=me-owner/x; gh pr create --repo "$r" --fill'
run 2 "zero-iteration while never sets the name" "$OWN" -- \
  'while false; do r=me-owner/x; done; gh pr create --repo "$r" --fill'
run 2 "prefix assignment on gh does not set the name" "$OWN" -- \
  'r=other/x gh pr create --repo "$r" --fill'

# --- api -----------------------------------------------------------------------
run 2 "r3: mixed placeholder repos/other/{repo}" "$OWN" -- \
  "gh api -X POST 'repos/other/{repo}/issues' -f title=a"
run 2 "r3: commit comment edit repos/o/r/comments/ID" "$OWN" -- \
  "gh api -X PATCH repos/other/x/comments/9 -f body=a"
run 2 "r3: api -X after endpoint" "$OWN" -- "gh api repos/other/x/issues -X POST"
run 2 "r3: api query + implicit POST" "$OWN" -- "gh api 'repos/other/x/issues?a=b' -f x=y"
run 0 "r3: api GET with -H value -f" "$OWN" -- "gh api repos/other/x/issues -H 'X: -f'"
run 2 "r3: api --input=-" "$OWN" -- "gh api repos/other/x/issues --input=- <<<'{}'"

# --- cd / dir forms --------------------------------------------------------------
run 0 "r3: bash -c gh then outer cd, cwd own (control)" "$OWN" -- \
  "bash -c 'gh pr create --fill'; cd ../fork"
run 2 "r3: bash -c gh then outer cd, cwd fork" "$FORK" -- \
  "bash -c 'gh pr create --fill'; cd ../own"
run 2 "r3: pushd fork" "$OWN" -- "pushd ../fork && gh pr create --fill"
run 0 "r3: pushd fork, popd back" "$OWN" -- "pushd ../fork && popd && gh pr create --fill"
run 0 "r3: cd -, back to the first dir" "$OWN" -- "cd ../fork && cd - && gh pr create --fill"
run 2 "r3: bare cd goes to HOME" "$OWN" HOME="$FORK" -- "cd && gh pr create --fill"
run 2 "r3: cd -P fork" "$OWN" -- "cd -P ../fork && gh pr create --fill"
run 2 "r3: cd -- fork" "$OWN" -- "cd -- ../fork && gh pr create --fill"
run 2 "r3: builtin cd fork" "$OWN" -- "builtin cd ../fork && gh pr create --fill"
run 2 "r3: cwd subdir of fork" "$FORK/sub" -- "gh pr create --fill"
run 2 "r3: cd fork newline" "$OWN" -- "cd ../fork${NL}gh pr create --fill"
run 0 "r3: gh then cd fork" "$OWN" -- "gh pr create --fill; cd ../fork"
run 2 "r3: GIT_DIR prefix" "$OWN" -- "GIT_DIR=../fork/.git gh pr create --fill"
run 2 "r3: exported GIT_DIR" "$OWN" -- "export GIT_DIR=../fork/.git; gh pr create --fill"
run 2 "r3: false && cd ../own; gh pr create --fill" "$FORK" -- \
  "false && cd ../own; gh pr create --fill"
run 2 "r3: cd ../own & gh pr create --fill" "$FORK" -- \
  "cd ../own & gh pr create --fill"
run 2 "r3: if false; then cd ../own; fi; gh pr create --fill" "$FORK" -- \
  "if false; then cd ../own; fi; gh pr create --fill"
run 2 "r3: cd /nonexistent-dir; gh pr create --fill" "$FORK" -- \
  "cd /nonexistent-dir; gh pr create --fill"
run 0 "r3: cd ../own && gh pr create --fill" "$FORK" -- \
  "cd ../own && gh pr create --fill"
run 0 "r3: cd ../own; gh pr create --fill" "$FORK" -- \
  "cd ../own; gh pr create --fill"
run 0 "r3: cd ../own || exit 1; gh pr create --fill" "$FORK" -- \
  "cd ../own || exit 1; gh pr create --fill"
run 0 "r3: cd ../own && if true; then echo; fi; gh pr create --fill" "$FORK" -- \
  "cd ../own && if true; then echo; fi; gh pr create --fill"
run 0 "r3: cd ../own && for i in 1; do echo; done; gh pr create --fill" "$FORK" -- \
  "cd ../own && for i in 1; do echo; done; gh pr create --fill"
run 0 "r3: cd ../own && case x in x) echo;; esac; gh pr create --fill" "$FORK" -- \
  "cd ../own && case x in x) echo;; esac; gh pr create --fill"
run 0 "r3: cd ../own && while false; do :; done; gh pr create --fill" "$FORK" -- \
  "cd ../own && while false; do :; done; gh pr create --fill"
run 0 "r3: cd ../own && { echo; } | cat; gh pr create --fill" "$FORK" -- \
  "cd ../own && { echo; } | cat; gh pr create --fill"
run 0 "r3: export D=../own; cd \"\$D\" && gh pr create --fill" "$FORK" -- \
  'export D=../own; cd "$D" && gh pr create --fill'
mkdir -p "$OWN/sub"
run 2 'r3: cd "$(git rev-parse --show-toplevel)" from own/sub then cd ../fork' "$OWN/sub" -- \
  'cd "$(git rev-parse --show-toplevel)" && cd ../fork && gh pr create --fill'

# --- env / GH_REPO ---------------------------------------------------------------
run 2 "r3: declare -x GH_REPO" "$OWN" -- "declare -x GH_REPO=other/x; gh pr create --fill"
run 2 "r3: typeset -x GH_REPO" "$OWN" -- "typeset -x GH_REPO=other/x; gh pr create --fill"
run 0 "r3: export then unset GH_REPO" "$OWN" -- \
  "export GH_REPO=other/x; unset GH_REPO; gh pr create --fill"
run 0 "r3: export then unset -v GH_REPO" "$OWN" -- \
  "export GH_REPO=other/x; unset -v GH_REPO; gh pr create --fill"
run 2 "r3: -R twice, last other" "$OWN" -- "gh pr create --repo=me-owner/x -R other/x --fill"
run 0 "r3: -R twice, last own" "$OWN" -- "gh pr create -R other/x --repo=me-owner/x --fill"

# --- TASK-604: eval / source / . / same-text function calls void tracked env ---
# Controls
run 0 "t604: export GH_REPO own (control)" "$OWN" -- \
  "export GH_REPO=me-owner/x; gh pr create --fill"
run 0 "t604: harmless eval with no GH_REPO passes" "$OWN" -- \
  "eval 'echo hi'; gh pr create --fill"
run 0 "t604: bash -c export GH_REPO does not leak to outer shell" "$OWN" -- \
  "bash -c 'export GH_REPO=other/x'; gh pr create --fill"
run 0 "t604: export own after eval re-establishes own target" "$OWN" -- \
  "export GH_REPO=me-owner/x; eval 'export GH_REPO=other/x'; export GH_REPO=me-owner/x; gh pr create --fill"
# eval forms
run 2 "t604: export own then eval re-export blocks" "$OWN" -- \
  "export GH_REPO=me-owner/x; eval 'export GH_REPO=other/x'; gh pr create --fill"
run 2 "t604: export own then builtin eval blocks" "$OWN" -- \
  "export GH_REPO=me-owner/x; builtin eval 'export GH_REPO=other/x'; gh pr create --fill"
run 2 "t604: export own then eval failing into || gh blocks" "$OWN" -- \
  "export GH_REPO=me-owner/x; eval 'export GH_REPO=other/x; false' || gh pr create --fill"
run 2 "t604: export own then eval unset in fork blocks" "$FORK" -- \
  "export GH_REPO=me-owner/x; eval 'unset GH_REPO'; gh pr create --fill"
run 2 "t604: eval export GH_REPO without prior export blocks" "$OWN" -- \
  "eval 'export GH_REPO=other/x'; gh pr create --fill"
# dot / source forms
run 2 "t604: export own then dot-source blocks" "$OWN" -- \
  "export GH_REPO=me-owner/x; . ./env.sh; gh pr create --fill"
run 2 "t604: export own then source blocks" "$OWN" -- \
  "export GH_REPO=me-owner/x; source ./env.sh; gh pr create --fill"
run 2 "t604: dot-source process substitution exporting GH_REPO blocks" "$OWN" -- \
  ". <(echo 'export GH_REPO=other/x'); gh pr create --fill"
# Same-text function call forms
run 2 "t604: same-text function re-exporting GH_REPO blocks" "$OWN" -- \
  "f(){ export GH_REPO=other/x; }; export GH_REPO=me-owner/x; f; gh pr create --fill"
run 2 "t604: function keyword form blocks" "$OWN" -- \
  "function f { export GH_REPO=other/x; }; export GH_REPO=me-owner/x; f; gh pr create --fill"
run 2 "t604: function defined in brace group blocks" "$OWN" -- \
  "{ f(){ export GH_REPO=other/x; }; }; export GH_REPO=me-owner/x; f; gh pr create --fill"
run 2 "t604: function defined in if body blocks" "$OWN" -- \
  "if true; then f(){ export GH_REPO=other/x; }; fi; export GH_REPO=me-owner/x; f; gh pr create --fill"
run 2 "t604: hyphenated function name blocks" "$OWN" -- \
  "set-repo(){ export GH_REPO=other/x; }; export GH_REPO=me-owner/x; set-repo; gh pr create --fill"
run 2 "t604: function called inside command substitution blocks" "$OWN" -- \
  'f(){ export GH_REPO=other/x; }; export GH_REPO=me-owner/x; x=$(f; gh pr create --fill)'
# TASK-670: uncalled function body exports do not leak; calling a function that
# exports GH_REPO without a prior outer export still voids GH_REPO.
run 2 "t670: uncalled function exporting own GH_REPO does not excuse fork" "$FORK" -- \
  "f() { export GH_REPO=me-owner/x; }; gh pr create --fill"
run 2 "t670: calling function exporting other GH_REPO without prior outer export blocks" "$OWN" -- \
  "f() { export GH_REPO=other/x; }; f; gh pr create --fill"
run 0 "t670: uncalled empty function keeps prior own GH_REPO" "$OWN" -- \
  "export GH_REPO=me-owner/x; f() { :; }; gh pr create --fill"
run 0 "t670: uncalled function exporting other GH_REPO does not block own repo" "$OWN" -- \
  "f() { export GH_REPO=other/x; }; gh pr create --fill"
run 2 "t670: caller defined before callee exporting other GH_REPO blocks" "$OWN" -- \
  "f() { g; }; g() { export GH_REPO=other/x; }; f; gh pr create --fill"
run 2 "t670: calling eval-defined function exporting other GH_REPO blocks" "$OWN" -- \
  "eval 'f() { export GH_REPO=other/x; }'; f; gh pr create --fill"
run 0 "t670: uncalled eval-defined function exporting other GH_REPO passes" "$OWN" -- \
  "eval 'f() { export GH_REPO=other/x; }'; gh pr create --fill"
# Indirect / variable-spelled voiding commands
run 2 "t604: eval spelled through variable blocks" "$OWN" -- \
  'export GH_REPO=me-owner/x; c=eval; $c "export GH_REPO=other/x"; gh pr create --fill'
run 2 "t604: dot-source spelled through variable blocks" "$OWN" -- \
  'export GH_REPO=me-owner/x; c=.; $c ./env.sh; gh pr create --fill'
run 2 "t604: unknown variable command after export GH_REPO blocks" "$OWN" -- \
  'export GH_REPO=me-owner/x; "$UNKNOWN_CMD" arg; gh pr create --fill'
# Loop-carried forms
run 2 "t604: eval in for body after gh blocks" "$OWN" -- \
  "export GH_REPO=me-owner/x; for i in 1 2; do gh pr create --fill; eval 'export GH_REPO=other/x'; done"
run 2 "t604: dot-source in while body after gh blocks" "$OWN" -- \
  "export GH_REPO=me-owner/x; while true; do gh pr create --fill; . ./env.sh; break; done"
run 2 "t604: export GH_REPO in for body after gh blocks" "$OWN" -- \
  "export GH_REPO=me-owner/x; for i in 1 2; do gh pr create --fill; export GH_REPO=other/x; done"
run 0 "t604: export own before gh inside for loop still passes" "$OWN" -- \
  "for i in 1 2; do export GH_REPO=me-owner/x; gh pr create --fill; done"
# TASK-498 (#1013 r2-3): nameref alias-export
run 2 "t498: declare -n alias export poisons GH_REPO" "$OWN" -- \
  "export GH_REPO=me-owner/x; declare -n r=GH_REPO; r=other/x; export r; gh pr create --fill"
run 2 "t498: declare -n alias export without prior GH_REPO blocks" "$OWN" -- \
  "declare -n r=GH_REPO; r=other/x; export r; gh pr create --fill"

# --- over-block controls (own repo traffic) --------------------------------------
run 0 "r3: comment body with foreign URL" "$OWN" -- \
  "gh pr comment 3 -b 'see https://github.com/other/x/pull/5'"
run 0 "r3: comment --body= foreign URL" "$OWN" -- \
  "gh pr comment 3 --body=https://github.com/other/x/pull/5"
run 0 "r3: close -c foreign URL" "$OWN" -- \
  "gh issue close 5 -c 'dup of https://github.com/other/x/issues/2'"
run 0 "r3: review -b foreign URL" "$OWN" -- \
  "gh pr review 3 --approve -b 'like https://github.com/other/x/pull/9'"
run 0 "r3: create -b foreign URL" "$OWN" -- \
  "gh pr create --fill -b 'Fixes https://github.com/other/x/issues/1'"
run 0 "r3: issue create title mentions gh" "$OWN" -- \
  "gh issue create --title 'gh pr create -R other/x' -b b"
run 0 "r3: pr create -H other:branch" "$OWN" -- "gh pr create -H other:branch --fill"
run 0 "r3: echo mention" "$OWN" -- "echo gh pr create -R other/x"
run 0 "r3: single-quoted \$(gh …) mention is inert" "$OWN" -- \
  "gh pr create --fill --body 'Mentions \$(gh pr create -R other/x) here'"

# --- wrappers --------------------------------------------------------------------
run 2 "r3: if gh" "$OWN" -- "if gh pr create -R other/x --fill; then echo ok; fi"
run 2 "r3: nohup &" "$OWN" -- "nohup gh pr create -R other/x --fill &"
run 2 "r3: env -i" "$OWN" -- "env -i PATH=/usr/bin gh pr create -R other/x --fill"
run 2 "r3: command gh" "$OWN" -- "command gh pr create -R other/x --fill"
run 2 "r3: quoted program" "$OWN" -- '"gh" pr create -R other/x --fill'
run 2 "r3: for loop var -R" "$OWN" -- \
  'for r in other/x; do gh pr create -R "$r" --fill; done'
run 2 "r3: sh -c nested bash -c" "$OWN" -- \
  "sh -c \"bash -c 'gh pr create -R other/x --fill'\""

# --- token and message pins --------------------------------------------------------
run 2 "r3: token remote blocks" "$TOKENURL" -- "gh pr create --fill"
assert_out "r3: remote token appears nowhere in the output" absent "faketok12345"
run 2 "r3: banner pin case" "$OWN" -- "gh pr create -R other/x --fill"
assert_out "r3: banner first line" first-line \
  "UPSTREAM SUBMISSION GUARD — gh pr create would reach a repo the owner doesn't own: other/x"
assert_out "r3: bypass line" present "    SYG_UPSTREAM_CHECKED=other/x gh …"
assert_out "r3: AI-stance line" present \
  "- Hostile to AI contributions: don't submit. Tell the owner it was skipped"
assert_out "r3: hostile no-deferred-parking ruling" present \
  'A private critical-security report is the ONLY upstream contact: do not'
assert_out "r3: hostile rule-out-citing-stance ruling" present \
  'park "upstreamable later" deferred items — rule them out citing the stance.'
assert_out "r3: security decide-and-approve wording" present \
  "bring it to the owner to decide and approve."
assert_out "r3: approved-draft filing ruling" present \
  "- Filing an approved draft: once the owner has approved a specific draft, the"
assert_out "r3: approved-draft click-not-approval ruling" present \
  "replaces only the click, never the approval."
assert_out "r3: fork hint" present "-R <your-owner>/<repo> (or run \`gh repo set-default\`)"

echo "---"
if [ "$FAILURES" -eq 0 ]; then
  echo "all upstream-submission-guard cases passed"
else
  echo "$FAILURES upstream-submission-guard case(s) failed"
fi

# =============================================================================
# Remote lookups are memoized per hook process: many worlds in one directory
# spawn `git remote` once. A git shim on PATH logs each call whose last word
# is `remote` (the bare listing; get-url and config do not end in it). Each
# `false && X<i>=1 ;` leaves a conditional that splits the walk; the 8 of them
# give 64 worlds (the walker's cap) all in $FORK.
# =============================================================================
SHIM="$TMP/shim"; mkdir -p "$SHIM"
PROBE_REAL_GIT=$(command -v git)
export PROBE_REAL_GIT
export PROBE_REMOTE_LOG="$TMP/remote-calls.log"
cat >"$SHIM/git" <<'SHIMEOF'
#!/bin/bash
[ "$#" -gt 0 ] && [ "${!#}" = remote ] && echo remote >>"$PROBE_REMOTE_LOG"
exec "$PROBE_REAL_GIT" "$@"
SHIMEOF
chmod +x "$SHIM/git"

# many_worlds <label> <cwd> <cmd> [calls]: exit 2 and `git remote` run `calls`
# times (default 1).
many_worlds() {
  local label="$1" cwd="$2" cmd="$3" want="${4:-1}" actual calls
  : >"$PROBE_REMOTE_LOG"
  printf '%s' "$cmd" \
    | jq -Rsc --arg c "$cwd" '{tool_name:"Bash",tool_input:{command:.},cwd:$c}' \
    | env -u SYG_OWN_OWNERS GH_CONFIG_DIR="$HOSTS_DIR" PATH="$SHIM:$PATH" \
        timeout 20 "$HOOK" >"$TMP/out" 2>&1
  actual=$?
  calls=$(wc -l <"$PROBE_REMOTE_LOG" | tr -d ' ')
  if [ "$actual" -eq 2 ] && [ "$calls" -eq "$want" ]; then
    printf 'PASS  (exit 2, git remote x%s)  %s\n' "$calls" "$label"
  else
    printf 'FAIL  (exit %s, expected 2; git remote x%s, expected x%s)  %s\n' "$actual" "$calls" "$want" "$label"
    sed 's/^/      /' "$TMP/out"
    FAILURES=$((FAILURES + 1))
  fi
}
MANY=""
for i in 1 2 3 4 5 6 7 8; do MANY="${MANY}false && X$i=1 ; "; done
many_worlds "many worlds in one directory: one git remote lookup (fork, no -R)" "$FORK" \
  "${MANY}gh pr create --fill"
# Negative controls: the memo must not merge lookups that differ. Two
# directories in one command look up each: two calls. The same directory with
# another repo's GIT_DIR on the trigger reads a different remote list: two calls.
many_worlds "negative: two directories in one command, one lookup each" "$FORK" \
  "cd $FORK && gh pr create --fill; cd $OTHERORG && gh pr create --fill" 2
many_worlds "negative: same directory, GIT_DIR of another repo: a second lookup" "$FORK" \
  "gh pr create --fill; GIT_DIR=$OTHERORG/.git gh pr create --fill" 2

# --- traceback check on the non-UTF-8 byte case (item 13) -------------------
printf '%s' "gh pr create --fill" \
  | jq -Rsc --arg c "$BADBYTE" '{tool_name:"Bash",tool_input:{command:.},cwd:$c}' \
  | env -u SYG_OWN_OWNERS GH_CONFIG_DIR="$HOSTS_DIR" timeout 20 "$HOOK" \
    >"$TMP/out" 2>&1
if grep -q "Traceback" "$TMP/out"; then
  echo "FAIL  non-UTF-8 byte case leaked a python traceback"
  sed 's/^/      /' "$TMP/out"
  FAILURES=$((FAILURES + 1))
else
  echo "PASS  non-UTF-8 byte case: no traceback in output"
fi

# =============================================================================
# --check preflight mode: the script invoked DIRECTLY with argv, no payload
# JSON. A wrapper bin calls it this way before composing its publish command.
# Every case feeds marker text on stdin (a here-string): the preflight must branch before the
# hook's INPUT=$(cat) and leave the caller's stdin unread (the verdict is
# unaffected by what is piped in).
# =============================================================================
CK_OUT="$TMP/ck-out"
CK_ERR="$TMP/ck-err"

# check_run <expected-exit> <label> <cwd> <expected-stdout-first-line>
#   [VAR=val...] -- <argv...>, i.e. it runs the hook with --check argv in cwd, same
#   env seam as run() (SYG_OWN_OWNERS unset, fixture hosts.yml; a later
#   VAR=val in envs overrides the seam's assignment).
check_run() {
  local expected="$1" label="$2" cwd="$3" want="$4"
  shift 4
  local envs=()
  while [ "$1" != "--" ]; do
    envs+=("$1")
    shift
  done
  shift
  (
    cd "$cwd" || exit 99
    # Here-string, not a pipe: the preflight leaves stdin unread, so a pipe writer can die of SIGPIPE.
    env -u SYG_OWN_OWNERS GH_CONFIG_DIR="$HOSTS_DIR" "${envs[@]}" \
      timeout 20 "$HOOK" "$@" >"$CK_OUT" 2>"$CK_ERR" <<<'wrapper stdin the preflight must not consume'
  )
  local actual=$? first
  first=$(head -n 1 "$CK_OUT")
  if [ "$actual" -eq "$expected" ] && [ "$first" = "$want" ]; then
    printf 'PASS  (exit %d, "%s")  %s\n' "$actual" "$first" "$label"
  else
    printf 'FAIL  (exit %d, expected %d; stdout "%s", expected "%s")  %s\n' \
      "$actual" "$expected" "$first" "$want" "$label"
    sed 's/^/      /' "$CK_OUT" "$CK_ERR"
    FAILURES=$((FAILURES + 1))
  fi
}

# --- explicit target argument --------------------------------------------------
check_run 0 "check: explicit own target passes" "$OWN" "PASS" -- \
  --check me-owner/x
check_run 1 "check: explicit non-own target blocks" "$OWN" "BLOCK other/x" -- \
  --check other/x

# --- BLOCK stderr: stance guidance present, bypass prefix absent ---------------
if grep -qF "Hostile to AI contributions" "$CK_ERR" \
  && grep -qF 'A private critical-security report is the ONLY upstream contact: do not' "$CK_ERR" \
  && grep -qF 'park "upstreamable later" deferred items — rule them out citing the stance.' "$CK_ERR" \
  && grep -qF "bring it to the owner to decide and approve." "$CK_ERR" \
  && grep -qF -- "- Filing an approved draft: once the owner has approved a specific draft, the" "$CK_ERR" \
  && grep -qF "replaces only the click, never the approval." "$CK_ERR" \
  && grep -qF "Preflight: bash" "$CK_ERR" \
  && ! grep -qF "SYG_UPSTREAM_CHECKED" "$CK_ERR"; then
  echo "PASS  (stderr)  check: BLOCK stderr has stance guidance + rulings, no bypass prefix"
else
  echo "FAIL  (stderr)  check: BLOCK stderr has stance guidance + rulings, no bypass prefix"
  sed 's/^/      /' "$CK_ERR"
  FAILURES=$((FAILURES + 1))
fi

# --- TASK-531: the printed preflight names a runnable non-absolute command ------
# The BLOCK stderr from the check_run above carries the Preflight line: its
# path must hold no absolute path, no literal home path and no fixture path.
CK_PF_ARG=$(grep -F 'Preflight: bash ' "$CK_ERR" | sed 's/^Preflight: bash //; s/ --check.*//')
if [ -n "$CK_PF_ARG" ] && [ "${CK_PF_ARG#/}" = "$CK_PF_ARG" ] \
  && ! grep -qF "$HOME/" <<<"$CK_PF_ARG" \
  && ! grep -qF "$TMP/" <<<"$CK_PF_ARG"; then
  echo "PASS  (preflight path)  check: printed preflight is non-absolute, no home or fixture path"
else
  echo "FAIL  (preflight path)  check: printed preflight is non-absolute, no home or fixture path"
  printf '      printed: %s\n' "$CK_PF_ARG"
  FAILURES=$((FAILURES + 1))
fi

# --- bare form: cwd remotes resolve ----------------------------------------------
check_run 0 "check: bare form resolves the cwd origin (own)" "$OWN" "PASS" -- \
  --check
check_run 1 "check: bare form resolves the cwd origin (non-own)" "$OTHERORG" \
  "BLOCK someorg/theirrepo" -- --check
check_run 1 "check: bare form judges every GitHub candidate (fork)" "$FORK" \
  "BLOCK other/x" -- --check

# --- GH_REPO env beats cwd remotes ------------------------------------------------
check_run 1 "check: GH_REPO env beats own cwd remotes" "$FOREIGN" \
  "BLOCK other/x" GH_REPO=other/x -- --check
check_run 0 "check: GH_REPO env beats non-own cwd remotes" "$OTHERORG" "PASS" \
  GH_REPO=me-owner/x -- --check

# --- UNKNOWN: fail-closed pins -----------------------------------------------------
check_run 1 "check: bare, no GH_REPO, not a repo" "$NOTGIT" \
  "UNKNOWN no GH_REPO and no parsable GitHub remote in the cwd" -- --check
check_run 1 "check: unparsable target" "$OWN" \
  "UNKNOWN target does not parse as owner/repo: a/b/c/d" -- \
  --check a/b/c/d
check_run 1 "check: no own-owner basis fails closed" "$OWN" \
  "UNKNOWN no own-owner basis (hosts.yml user or SYG_OWN_OWNERS unset)" \
  GH_CONFIG_DIR="$TMP/no-such-dir" -- --check me-owner/x
check_run 1 "check: GH_REPO set but unparsable" "$OWN" \
  "UNKNOWN GH_REPO is set but does not parse as owner/repo" \
  GH_REPO=not-a-target -- --check

# --- control characters fail closed (stdout stays ONE line) --------------------
# git DOES store a remote URL with an embedded newline (verified: `git remote
# add` accepts it and `remote get-url` returns it intact), but
# parse_github_remote_url rejects such a URL (its path regex is not DOTALL),
# so the bare-form fixture fails closed through the no-parsable-remote route,
# BEFORE the control-char gate could see it. The uniform control-char gate in
# the preflight is still code-handled for any remote-derived target a future
# parser could resolve.
NEWLINE_REMOTE="$TMP/newline-remote"
mk_repo "$NEWLINE_REMOTE"
git -C "$NEWLINE_REMOTE" remote add origin "$(printf 'https://github.com/a\nb/c.git')"
check_run 1 "check: control char in the target arg fails closed" "$OWN" \
  "UNKNOWN target holds a control character" -- \
  --check "$(printf 'a/b\nc/d')"
if [ "$(wc -l <"$CK_OUT")" -eq 1 ] && [ "$(cat "$CK_OUT")" = "UNKNOWN target holds a control character" ]; then
  echo "PASS  (stdout)  check: control-char arg yields exactly one UNKNOWN line"
else
  echo "FAIL  (stdout)  check: control-char arg yields exactly one UNKNOWN line"
  sed 's/^/      /' "$CK_OUT" "$CK_ERR"
  FAILURES=$((FAILURES + 1))
fi
check_run 1 "check: newline in a bare-form remote URL fails closed (parser rejects it)" \
  "$NEWLINE_REMOTE" \
  "UNKNOWN no GH_REPO and no parsable GitHub remote in the cwd" -- --check

# --- usage error: three argv words ---------------------------------------------------
check_run 1 "check: --check with 2 args is a usage error" "$OWN" "" -- \
  --check me-owner/x extra
if [ "$(wc -l <"$CK_ERR")" -eq 1 ] && grep -qF "Usage: upstream-submission-guard.sh --check [<owner/repo>]" "$CK_ERR"; then
  echo "PASS  (stderr)  check: usage error prints one Usage line to stderr"
else
  echo "FAIL  (stderr)  check: usage error prints one Usage line to stderr"
  sed 's/^/      /' "$CK_ERR"
  FAILURES=$((FAILURES + 1))
fi

[ "$FAILURES" -eq 0 ]
