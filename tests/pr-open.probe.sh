#!/bin/bash
# Fixture check for plugins/seyag/bin/pr-open — run after ANY edit to it.
#
# The real pr-body-ref-gate and the real hook libs (session_link.py,
# private_terms.py) run in every case — no fakes for them. The real
# upstream-submission-guard runs in every case too (called by pr-open's
# preflight; the fixture's own-owner remote + SYG_OWN_OWNERS make it
# PASS), no fake for it. Only `gh` is
# faked: a shim on PATH that logs its args to a file and prints one canned
# PR URL (the fake-gh shim shape of tests/pr-ci-wait.probe.sh). A failed
# preflight must exit before gh is called once, so every failing case
# asserts the log is empty.
#
# HERMETIC: every pr-open call runs under `env -i` with an isolated HOME,
# so no ambient SYG_* var (this checkout's settings inject several) or
# global git config can flip a case's repo flag, terms file or base ref.
# All names here are invented (coupling-lint scans this file).
#
# Usage: tests/pr-open.probe.sh   (from anywhere)

set -uo pipefail
export SYG_CONFIG=0

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
BIN="$SCRIPT_DIR/../plugins/seyag/bin/pr-open"
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
fail=0
ok() { echo "ok:   $1"; }
bad() { echo "FAIL: $1"; fail=1; }

# --- the gh shim -------------------------------------------------------------
mkdir "$T/bin"
cat > "$T/bin/gh" <<'SHIM'
#!/bin/bash
printf '%s\n' "$*" >> "$FAKE_GH_LOG"
printf 'Creating pull request for example\n'
if [ "${FAKE_GH_NO_URL:-0}" = 1 ]; then
  exit "${FAKE_GH_EXIT:-0}"
fi
printf 'https://github.com/example/example/pull/42\n'
exit "${FAKE_GH_EXIT:-0}"
SHIM
chmod +x "$T/bin/gh"
GH_LOG="$T/gh-calls.log"
export FAKE_GH_LOG="$GH_LOG"

# --- the fixture repo and terms ----------------------------------------------
R="$T/repo"
mkdir -p "$R"
git -C "$R" init -q -b main
git -C "$R" config user.email t@t
git -C "$R" config user.name t
echo base > "$R/f.txt" && git -C "$R" add f.txt
git -C "$R" commit -qm base
git -C "$R" remote add origin https://github.com/fixowner/fixrepo.git

TERMS="$T/terms"
printf 'lumina-vault\n' > "$TERMS"   # an invented term; this file's fixtures are the only text that matches it (cases 4, 10, 13, 22, 23)
mkdir "$T/home"

# The base env every case runs under: isolated HOME (no hosts.yml, no
# ambient SYG_*), the terms fixture, an own owner for the upstream
# preflight (the guard lib unions SYG_OWN_OWNERS with hosts.yml; under
# env -i only the env can supply the basis).
BASE_ENV=(HOME="$T/home" PATH="$T/bin:$PATH" TERM=dumb FAKE_GH_LOG="$GH_LOG"
  SYG_PRIVATE_TERMS_FILE="$TERMS" SYG_PR_BODY_BASE_REF=no-such-ref
  SYG_OWN_OWNERS=fixowner)

# run_open TITLE BODYFILE [REPO-DIR] — binary tuned via OPEN_BIN (defaults to
# $BIN), env tuned via OPEN_ENV (array) and OPEN_ARGS (array); captures
# combined output in `out`, rc in `rc`, resets the gh log. A later OPEN_ENV
# assignment wins over the base env (case 7 pins that env -i property).
OPEN_BIN=""
OPEN_ENV=()
OPEN_ARGS=()
run_open() {
  : > "$GH_LOG"
  out=$(cd "${3:-$R}" && env -i \
    "${BASE_ENV[@]+"${BASE_ENV[@]}"}" \
    ${FAKE_GH_EXIT:+FAKE_GH_EXIT=$FAKE_GH_EXIT} \
    ${FAKE_GH_NO_URL:+FAKE_GH_NO_URL=$FAKE_GH_NO_URL} \
    "${OPEN_ENV[@]+"${OPEN_ENV[@]}"}" "${OPEN_BIN:-$BIN}" --title "$1" --body-file "$2" \
    "${OPEN_ARGS[@]+"${OPEN_ARGS[@]}"}" 2>&1)
  rc=$?
}

# Case 1 — positive control: public repo, non-matching term, clean body.
printf 'Clean body describing the change.\n' > "$T/b1.md"
git -C "$R" config seyag.publicRepo true
run_open "Clean title" "$T/b1.md"
[ "$rc" -eq 0 ] && ok "case1: rc 0" || bad "case1: rc $rc: $out"
first_line=$(printf '%s\n' "$out" | sed -n '1p')
[ "$first_line" = "PR #42: https://github.com/example/example/pull/42" ] \
  && ok "case1: PR line first" || bad "case1: first line: $first_line"
[[ "$out" == *"cd '$R' && pr-ci-wait 42 --sha \$(git rev-parse 'refs/heads/main')"* ]] \
  && ok "case1: arm line, substitution literal" \
  || bad "case1: arm line missing/mangled: $out"
[ "$(wc -l < "$GH_LOG")" -eq 1 ] && ok "case1: exactly one gh call" \
  || bad "case1: gh calls: $(wc -l < "$GH_LOG")"

# Case 2 — session link in the body: blocked before gh, id masked.
# The fixture link is assembled at runtime: a literal session_* id in this
# tracked text would trip session-url-gate on every commit touching it.
LINK='https://claude.ai/code/session_'"fixt1234"
printf 'See %s for the log.\n' "$LINK" > "$T/b2.md"
git -C "$R" config seyag.publicRepo false
run_open "Clean title" "$T/b2.md"
first_line=$(printf '%s\n' "$out" | sed -n '1p')
[[ "$rc" -eq 1 && "$first_line" == "pr-open: BLOCK: session link in body line 1: "* ]] \
  && ok "case2: session-link body block" || bad "case2: rc $rc, first: $first_line"
[[ "$out" == *"claude.ai/code/session_…"* && "$out" != *"fixt1234"* ]] \
  && ok "case2: link masked, id absent" || bad "case2: mask leak: $out"
[ ! -s "$GH_LOG" ] && ok "case2: gh never called" || bad "case2: gh called"
# Case 3 — session link in the title.
run_open "Title with $LINK in it" "$T/b2.md"
first_line=$(printf '%s\n' "$out" | sed -n '1p')
[[ "$rc" -eq 1 && "$first_line" == "pr-open: BLOCK: session link in title line 1: "* ]] \
  && ok "case3: session-link title block" || bad "case3: rc $rc, first: $first_line"
[ ! -s "$GH_LOG" ] && ok "case3: gh never called" || bad "case3: gh called"

# Case 4 — private term in the body of a public repo.
printf 'Ships the lumina-vault rewrite.\n' > "$T/b4.md"
git -C "$R" config seyag.publicRepo true
run_open "Clean title" "$T/b4.md"
first_line=$(printf '%s\n' "$out" | sed -n '1p')
[[ "$rc" -eq 1 && "$first_line" == "pr-open: BLOCK: private term in body line 1: "* ]] \
  && ok "case4: private-term block" || bad "case4: rc $rc, first: $first_line"
[[ "$out" == *"[private term #1]"* && "$out" != *"lumina-vault rewrite."* ]] \
  && ok "case4: match rendered as placeholder" || bad "case4: term leak: $out"
[ ! -s "$GH_LOG" ] && ok "case4: gh never called" || bad "case4: gh called"

# Case 5 — non-public repo: the term scan is skipped, PR still created.
git -C "$R" config seyag.publicRepo false
run_open "Clean title" "$T/b4.md"
[ "$rc" -eq 0 ] && ok "case5: non-public skips the scan, rc 0" \
  || bad "case5: rc $rc: $out"
[ "$(wc -l < "$GH_LOG")" -eq 1 ] && ok "case5: PR created" \
  || bad "case5: gh calls: $(wc -l < "$GH_LOG")"

# Case 6 — seyag.publicRepo set but not boolean: fail closed.
git -C "$R" config seyag.publicRepo maybe
run_open "Clean title" "$T/b1.md"
first_line=$(printf '%s\n' "$out" | sed -n '1p')
[ "$rc" -eq 1 ] && [ "$first_line" = "pr-open: BLOCK: seyag.publicRepo is set but not a boolean" ] \
  && ok "case6: non-boolean flag fails closed" || bad "case6: rc $rc, first: $first_line"
[ ! -s "$GH_LOG" ] && ok "case6: gh never called" || bad "case6: gh called"

# Case 7 — terms file with a line that does not compile: names the line,
# never the term text.
printf 'proj-[\n' > "$T/badterms"   # an unclosed bracket, not a valid regex
git -C "$R" config seyag.publicRepo true
OPEN_ENV=(SYG_PRIVATE_TERMS_FILE="$T/badterms")
run_open "Clean title" "$T/b1.md"
first_line=$(printf '%s\n' "$out" | sed -n '1p')
[ "$rc" -eq 1 ] && [ "$first_line" = "pr-open: BLOCK: terms file line 1 does not compile" ] \
  && ok "case7: non-compiling term line named by number" \
  || bad "case7: rc $rc, first: $first_line"
[[ "$out" != *"proj-["* ]] && ok "case7: term text never printed" \
  || bad "case7: term text leaked: $out"
[ ! -s "$GH_LOG" ] && ok "case7: gh never called" || bad "case7: gh called"
OPEN_ENV=()

# Case 8 — the ref gate blocks: the base branch carries a POPULATED
# tracker dir (an absent tracker dir fail-opens in the gate: an empty
# ls-tree listing is infrastructure, never evidence a specific id is
# missing — so the pinned shape is a populated listing with the id absent).
git -C "$R" checkout -qb tracker-base
mkdir -p "$R/tracker/tasks"
echo t > "$R/tracker/tasks/TASK-1.md"
git -C "$R" add -A
git -C "$R" commit -qm tracker
git -C "$R" checkout -q main
printf 'Ships the fix, filed as TASK-999.\n' > "$T/b8.md"
OPEN_ENV=(SYG_PR_BODY_BASE_REF=tracker-base)
run_open "Clean title" "$T/b8.md"
[ "$rc" -eq 2 ] && ok "case8: ref-gate rc passes through (2)" \
  || bad "case8: rc $rc"
[[ "$out" == *"pr-open: BLOCK: pr-body-ref-gate failed (rc 2)"* ]] \
  && ok "case8: pr-open names the gate failure" || bad "case8: line missing: $out"
[[ "$out" == *"unresolved tracker reference"* ]] \
  && ok "case8: the gate's own banner passes through" || bad "case8: no gate banner"
[ ! -s "$GH_LOG" ] && ok "case8: gh never called" || bad "case8: gh called"
OPEN_ENV=()

# Case 9 — gh itself fails: pr-open exits with gh's rc, no arm line.
printf 'Clean body.\n' > "$T/b9.md"
git -C "$R" config seyag.publicRepo true
FAKE_GH_EXIT=1
run_open "Clean title" "$T/b9.md"
FAKE_GH_EXIT=
[ "$rc" -eq 1 ] && ok "case9: gh's rc passes through" || bad "case9: rc $rc"
[[ "$out" != *"PR #42"* ]] && ok "case9: no arm line" || bad "case9: arm line: $out"

# Case 10 — the pre-push fallback: SYG_PRIVATE_TERMS_FILE empty, the term
# list found via global git config seyag.privateTermsFile (isolated HOME).
printf 'Ships the lumina-vault rewrite.\n' > "$T/b10.md"
HOME="$T/home" git config --global seyag.privateTermsFile "$TERMS"
OPEN_ENV=(SYG_PRIVATE_TERMS_FILE=)
git -C "$R" config seyag.publicRepo true
run_open "Clean title" "$T/b10.md"
OPEN_ENV=()
first_line=$(printf '%s\n' "$out" | sed -n '1p')
[[ "$rc" -eq 1 && "$first_line" == "pr-open: BLOCK: private term in body line 1: "* ]] \
  && ok "case10: global-config fallback supplies the terms" \
  || bad "case10: rc $rc, first: $first_line"
[ ! -s "$GH_LOG" ] && ok "case10: gh never called" || bad "case10: gh called"

# Case 11 — fallback off: empty env var and no global config -> no term
# check, PR still created (the hook's own fail mode for no terms).
mkdir "$T/home2"
OPEN_ENV=(SYG_PRIVATE_TERMS_FILE= HOME="$T/home2")
run_open "Clean title" "$T/b10.md"
OPEN_ENV=()
[ "$rc" -eq 0 ] && ok "case11: no terms anywhere -> no term check, rc 0" \
  || bad "case11: rc $rc: $out"
[ "$(wc -l < "$GH_LOG")" -eq 1 ] && ok "case11: PR created" \
  || bad "case11: gh calls: $(wc -l < "$GH_LOG")"

# Case 12 — a toplevel holding an apostrophe: the arm line escapes it the
# pr-monitor-reminder way so the printed command pastes cleanly.
R2="$T/repo'fix"
mkdir -p "$R2"
git -C "$R2" init -q -b main
git -C "$R2" config user.email t@t && git -C "$R2" config user.name t
echo base > "$R2/f.txt" && git -C "$R2" add f.txt && git -C "$R2" commit -qm base
git -C "$R2" remote add origin https://github.com/fixowner/fixrepo.git
git -C "$R2" config seyag.publicRepo false
printf 'Clean body.\n' > "$T/b12.md"
run_open "Clean title" "$T/b12.md" "$R2"
[ "$rc" -eq 0 ] && ok "case12: rc 0 with an apostrophe toplevel" \
  || bad "case12: rc $rc: $out"
[[ "$out" == *"repo'\\''fix'"* ]] \
  && ok "case12: embedded quote escaped in the arm line" \
  || bad "case12: arm line: $(printf '%s\n' "$out" | sed -n '2p')"

# Case 13 — the time box, shortened to 1 s (SYG_PRIVATE_TERMS_MATCH_SECONDS;
# default 5 s): a catastrophic pattern blocks with a message naming the terms
# file, the pattern text never printed (the hook's fixture).
REDOS="$T/redos"
printf '%s\n' '(a+)+$' > "$REDOS"
printf '%s\n' "$(printf 'a%.0s' {1..40})b" > "$T/b13.md"
OPEN_ENV=(SYG_PRIVATE_TERMS_FILE="$REDOS" SYG_PRIVATE_TERMS_MATCH_SECONDS=1)
git -C "$R" config seyag.publicRepo true
run_open "Clean title" "$T/b13.md"
OPEN_ENV=()
[ "$rc" -eq 1 ] \
  && [[ "$out" == *"pr-open: BLOCK: matching the terms took over 1 s; simplify the patterns in $REDOS"* ]] \
  && ok "case13: time-box message names the terms file" \
  || bad "case13: rc $rc, out: $out"
[[ "$out" != *"(a+)+"* ]] && ok "case13: pattern text never printed" \
  || bad "case13: pattern leaked: $out"
[ ! -s "$GH_LOG" ] && ok "case13: gh never called" || bad "case13: gh called"

# Case 13b — a tiny time box never fails open: with a 1 µs box and a body
# that hits a plain term, pr-open blocks (timeout or hit message) and never calls gh.
printf '%s\n' 'secretword' > "$T/plain13b"
printf '%s\n' 'has secretword here' > "$T/b13b.md"
OPEN_ENV=(SYG_PRIVATE_TERMS_FILE="$T/plain13b" SYG_PRIVATE_TERMS_MATCH_SECONDS=0.000001)
run_open "Clean title" "$T/b13b.md"
OPEN_ENV=()
[ "$rc" -eq 1 ] && [[ "$out" == *"pr-open: BLOCK: "* ]] \
  && ok "case13b: tiny box still blocks" \
  || bad "case13b: rc $rc, out: $out"
[ ! -s "$GH_LOG" ] && ok "case13b: gh never called" || bad "case13b: gh called"

# Case 13c — the late seam: a sleep right after first_hit returns and before the timer is disarmed,
# so the alarm lands after the match returned. case13b can pass by either block message; 13c pins the late one.
SEAM="$T/seam"
mkdir -p "$SEAM/bin"
sed '/^        message = first_hit()$/a\        __import__("time").sleep(2)' "$BIN" > "$SEAM/bin/pr-open"
chmod +x "$SEAM/bin/pr-open"
ln -s "$(cd "$SCRIPT_DIR/.." && pwd)/plugins/seyag/hooks" "$SEAM/hooks"
ln -s "$(cd "$SCRIPT_DIR/.." && pwd)/plugins/seyag/lib" "$SEAM/lib"
[ "$(grep -cxF '        __import__("time").sleep(2)' "$SEAM/bin/pr-open")" -eq 1 ] \
  && ok "case13c: the seam copy has exactly one sleep line" \
  || bad "case13c: the seam copy does not have exactly one sleep line"
printf 'Clean body.\n' > "$T/b13c.md"
OPEN_BIN="$SEAM/bin/pr-open"
OPEN_ENV=(SYG_PRIVATE_TERMS_FILE="$T/plain13b" SYG_PRIVATE_TERMS_MATCH_SECONDS=0.3)
run_open "Clean title" "$T/b13b.md"
[ "$rc" -eq 1 ] && [[ "$out" == *"pr-open: BLOCK: matching the terms took over"* ]] && [ ! -s "$GH_LOG" ] \
  && ok "case13c: hitting body, alarm after the match returned: blocks with the time-box message, gh never called" \
  || bad "case13c hit: rc $rc, out: $out"
run_open "Clean title" "$T/b13c.md"
[ "$rc" -eq 1 ] && [[ "$out" == *"pr-open: BLOCK: matching the terms took over"* ]] && [ ! -s "$GH_LOG" ] \
  && ok "case13c: clean body, alarm after the match returned: blocks with the time-box message, gh never called" \
  || bad "case13c clean: rc $rc, out: $out"
OPEN_ENV=()
OPEN_BIN=""

# Case 14 — every supported option forwards to gh in one call: the shim
# logs the whole command line, so one positive control pins the five.
printf 'Clean body.\n' > "$T/b14.md"
git -C "$R" config seyag.publicRepo false
OPEN_ARGS=(--base dev --head main --draft)
run_open "Clean title" "$T/b14.md"
OPEN_ARGS=()
[ "$rc" -eq 0 ] && ok "case14: all-options run rc 0" || bad "case14: rc $rc: $out"
logged=$(sed -n '1p' "$GH_LOG")
[[ "$logged" == *"--title Clean title"* && "$logged" == *"--body-file $T/b14.md"* \
  && "$logged" == *"--base dev"* && "$logged" == *"--head main"* \
  && "$logged" == *"--draft"* ]] \
  && ok "case14: the five supported options forwarded to gh" || bad "case14: gh line: $logged"

# Case 15 — detached HEAD without --head: named error before any scan,
# gh never called (the branch state is restored right after the run).
printf 'Clean body.\n' > "$T/b15.md"
git -C "$R" checkout -q --detach
run_open "Clean title" "$T/b15.md"
git -C "$R" checkout -q main
first_line=$(printf '%s\n' "$out" | sed -n '1p')
[ "$rc" -eq 2 ] && [ "$first_line" = "pr-open: detached HEAD; pass --head BRANCH" ] \
  && ok "case15: detached HEAD named" || bad "case15: rc $rc, first: $first_line"
[ ! -s "$GH_LOG" ] && ok "case15: gh never called" || bad "case15: gh called"

# Case 16 — --head on a detached checkout: the arm line names the ref the
# flag chose (the escaped-quote shape since the branch-escape fix; plain
# main carries no quote, so the plain text asserts the same bytes).
git -C "$R" checkout -q --detach
OPEN_ARGS=(--head main)
run_open "Clean title" "$T/b15.md"
OPEN_ARGS=()
git -C "$R" checkout -q main
[ "$rc" -eq 0 ] && ok "case16: --head main accepted, rc 0" || bad "case16: rc $rc: $out"
[[ "$out" == *"refs/heads/main"* ]] && ok "case16: arm line uses the --head ref" \
  || bad "case16: arm line: $(printf '%s\n' "$out" | sed -n '2p')"

# Case 17 — the fork form of --head: rejected before gh (the arm line
# cannot watch a fork ref from this checkout).
OPEN_ARGS=(--head someone:main)
run_open "Clean title" "$T/b15.md"
OPEN_ARGS=()
first_line=$(printf '%s\n' "$out" | sed -n '1p')
[ "$rc" -eq 2 ] && [[ "$first_line" == *"fork form"* ]] \
  && ok "case17: fork-form --head rejected" || bad "case17: rc $rc, first: $first_line"
[ ! -s "$GH_LOG" ] && ok "case17: gh never called" || bad "case17: gh called"

# Case 18 — usage errors: an unknown flag, a flag missing its value, and an
# unreadable body file each exit 2 with an empty gh log.
OPEN_ARGS=(--bogus)
run_open "Clean title" "$T/b15.md"
OPEN_ARGS=()
[ "$rc" -eq 2 ] && ok "case18a: unknown flag rc 2" || bad "case18a: rc $rc: $out"
[ ! -s "$GH_LOG" ] && ok "case18a: gh never called" || bad "case18a: gh called"
OPEN_ARGS=(--title)
run_open "Clean title" "$T/b15.md"
OPEN_ARGS=()
[ "$rc" -eq 2 ] && ok "case18b: missing value rc 2" || bad "case18b: rc $rc: $out"
[ ! -s "$GH_LOG" ] && ok "case18b: gh never called" || bad "case18b: gh called"
printf 'Clean body.\n' > "$T/noread.md"
chmod 000 "$T/noread.md"
run_open "Clean title" "$T/noread.md"
first_line=$(printf '%s\n' "$out" | sed -n '1p')
[ "$rc" -eq 2 ] && [[ "$first_line" == "pr-open: cannot read body file: "* ]] \
  && ok "case18c: unreadable body rc 2" || bad "case18c: rc $rc, first: $first_line"
[ ! -s "$GH_LOG" ] && ok "case18c: gh never called" || bad "case18c: gh called"
chmod 644 "$T/noread.md"

# Case 19 — gh succeeds but prints no pull URL: rc 1, the missing URL
# named on stderr, no arm line (FAKE_GH_NO_URL trims the shim's URL line).
printf 'Clean body.\n' > "$T/b19.md"
FAKE_GH_NO_URL=1
run_open "Clean title" "$T/b19.md"
FAKE_GH_NO_URL=
[ "$rc" -eq 1 ] && ok "case19: missing URL rc 1" || bad "case19: rc $rc: $out"
[[ "$out" == *"no PR URL in gh's output"* ]] && ok "case19: missing URL named" \
  || bad "case19: no message: $out"
[[ "$out" != *"PR #42"* ]] && ok "case19: no arm line" || bad "case19: arm line: $out"

# Case 20 — python3 missing: the scans fail open but the skip is named on
# stderr, and the PR still creates (a command the user runs explicitly, so
# the skip must be visible). A python3-free PATH: a pruned mirror of the
# system bin dirs (python*/pip*/idle*/pydoc* dropped), with the shim dir
# first so gh still resolves to the fake.
NOPY="$T/nopy"
mkdir "$NOPY"
for d in /usr/bin /bin; do
  for f in "$d"/*; do
    b=${f##*/}
    case $b in python* | pip* | idle* | pydoc*) continue ;; esac
    [ -e "$NOPY/$b" ] || ln -s "$f" "$NOPY/$b" 2>/dev/null
  done
done
if [ -e "$NOPY/bash" ] && [ -e "$NOPY/git" ] && [ -e "$NOPY/sed" ] \
  && ! env PATH="$T/bin:$NOPY" bash -c 'command -v python3' >/dev/null 2>&1; then
  OPEN_ENV=(PATH="$T/bin:$NOPY")
  run_open "Clean title" "$T/b15.md"
  OPEN_ENV=()
  [ "$rc" -eq 0 ] && ok "case20: no python3 -> scans skipped, rc 0" \
    || bad "case20: rc $rc: $out"
  [[ "$out" == *"pr-open: python3 missing; the upstream check and the session-link and private-term scans were skipped"* ]] \
    && ok "case20: the skip named on stderr" || bad "case20: no skip note: $out"
  [ -s "$GH_LOG" ] && ok "case20: PR created" || bad "case20: gh not called"
else
  bad "case20: could not build a python3-free PATH on this machine"
fi

# Case 21 — --repo refused outright (owner ruling): this wrapper stays
# own-repo-scoped (the guard judges the checkout's default path via --check);
# gh log stays empty.
printf 'Clean body.\n' > "$T/b21.md"
git -C "$R" config seyag.publicRepo false
OPEN_ARGS=(--repo example/other)
run_open "Clean title" "$T/b21.md"
OPEN_ARGS=()
[ "$rc" -eq 2 ] && ok "case21: --repo refused, rc 2" || bad "case21: rc $rc: $out"
first_line=$(printf '%s\n' "$out" | sed -n '1p')
[[ "$first_line" == "pr-open: --repo is not supported"* ]] \
  && ok "case21: refusal names upstream-submission-guard" \
  || bad "case21: first line: $first_line"
[ ! -s "$GH_LOG" ] && ok "case21: gh never called" || bad "case21: gh called"

# Case 22 — private term in the TITLE only (the body clean): the block
# names the title-side hit, same label shape as the session-link scan's
# title case (case 3); gh never called.
printf 'Clean body.\n' > "$T/b22.md"
git -C "$R" config seyag.publicRepo true
run_open "Mentions lumina-vault" "$T/b22.md"
first_line=$(printf '%s\n' "$out" | sed -n '1p')
[[ "$rc" -eq 1 && "$first_line" == "pr-open: BLOCK: private term in title line 1: "* ]] \
  && ok "case22: private-term title block" || bad "case22: rc $rc, first: $first_line"
[ ! -s "$GH_LOG" ] && ok "case22: gh never called" || bad "case22: gh called"

# Case 23 — private term on line 2 of the body: the block reports line 2
# (line 1 clean, title clean — only the line-2 hit).
printf 'Line one is clean.\nShips the lumina-vault rename.\n' > "$T/b23.md"
run_open "Clean title" "$T/b23.md"
first_line=$(printf '%s\n' "$out" | sed -n '1p')
[[ "$rc" -eq 1 && "$first_line" == "pr-open: BLOCK: private term in body line 2: "* ]] \
  && ok "case23: body hit reported by its line number" \
  || bad "case23: rc $rc, first: $first_line"
[ ! -s "$GH_LOG" ] && ok "case23: gh never called" || bad "case23: gh called"

# Case 24 — --head naming a branch with no local refs/heads entry: the
# arm line omits --sha (pr-ci-wait then resolves the PR's current head,
# the form skills/pr-monitoring documents) and a one-line note lands on
# stderr; stdout stays the parseable PR line + arm line.
printf 'Clean body.\n' > "$T/b24.md"
git -C "$R" config seyag.publicRepo false
OPEN_ARGS=(--head fixt-branch)
run_open "Clean title" "$T/b24.md"
OPEN_ARGS=()
[ "$rc" -eq 0 ] && ok "case24: rc 0" || bad "case24: rc $rc: $out"
first_line=$(printf '%s\n' "$out" | sed -n '1p')
[ "$first_line" = "PR #42: https://github.com/example/example/pull/42" ] \
  && ok "case24: PR line first" || bad "case24: first line: $first_line"
arm_line=$(printf '%s\n' "$out" | grep -Fx "cd '$R' && pr-ci-wait 42")
[ "$arm_line" = "cd '$R' && pr-ci-wait 42" ] \
  && ok "case24: arm line omits --sha" || bad "case24: arm line: $arm_line"
[[ "$out" == *"pr-open: refs/heads/fixt-branch not found locally; arming without --sha (pr-ci-wait watches the PR head)"* ]] \
  && ok "case24: fallback note printed" || bad "case24: note missing: $out"
[ "$(wc -l < "$GH_LOG")" -eq 1 ] && ok "case24: exactly one gh call" \
  || bad "case24: gh calls: $(wc -l < "$GH_LOG")"
# The note is on STDERR, not stdout: a second run captures the streams
# apart and checks both sides (stdout = exactly the two parseable lines).
: > "$GH_LOG"
(cd "$R" && env -i \
  "${BASE_ENV[@]}" \
  "$BIN" --title "Clean title" --body-file "$T/b24.md" --head fixt-branch \
  > "$T/case24.out" 2> "$T/case24.err")
printf '%s\n' "PR #42: https://github.com/example/example/pull/42" \
  "cd '$R' && pr-ci-wait 42" > "$T/case24.want"
cmp -s "$T/case24.out" "$T/case24.want" \
  && ok "case24: stdout is exactly the PR + arm lines" \
  || bad "case24: stdout: $(cat "$T/case24.out")"
[ "$(cat "$T/case24.err")" = "pr-open: refs/heads/fixt-branch not found locally; arming without --sha (pr-ci-wait watches the PR head)" ] \
  && ok "case24: note on stderr only" || bad "case24: stderr: $(cat "$T/case24.err")"

# Case 25 — the upstream preflight blocks a non-own origin: the guard's
# verdict line and stance banner pass through, pr-open names the failure,
# gh never called. (publicRepo is false from case 24; the remote flip is
# restored after case 28.)
git -C "$R" remote set-url origin https://github.com/nonown/fixrepo.git
run_open "Clean title" "$T/b15.md"
[ "$rc" -eq 1 ] && ok "case25: rc 1" || bad "case25: rc $rc: $out"
grep -qxF "BLOCK nonown/fixrepo" <<<"$out" \
  && ok "case25: the guard's verdict line passes through" \
  || bad "case25: verdict missing: $out"
grep -qF "Hostile to AI contributions" <<<"$out" \
  && ok "case25: the stance banner passes through" \
  || bad "case25: stance banner missing: $out"
grep -qF "pr-open: BLOCK: upstream-submission-guard --check failed (rc 1)" <<<"$out" \
  && ok "case25: pr-open names the failure" \
  || bad "case25: naming line missing: $out"
[ ! -s "$GH_LOG" ] && ok "case25: gh never called" || bad "case25: gh called"

# Case 26 — no own-owner basis is UNKNOWN and blocks (fail-closed --check):
# an empty SYG_OWN_OWNERS override empties the basis (no hosts.yml under
# the isolated HOME), whatever the remotes say.
OPEN_ENV=(SYG_OWN_OWNERS=)
run_open "Clean title" "$T/b15.md"
OPEN_ENV=()
[ "$rc" -eq 1 ] && ok "case26: rc 1" || bad "case26: rc $rc: $out"
grep -qF "UNKNOWN no own-owner basis" <<<"$out" \
  && ok "case26: UNKNOWN no-basis verdict passes through" \
  || bad "case26: verdict missing: $out"
[ ! -s "$GH_LOG" ] && ok "case26: gh never called" || bad "case26: gh called"

# Case 27 — SYG_PR_OPEN_UPSTREAM_CHECK=0 skips the preflight entirely:
# the non-own origin from case 25 no longer blocks, the PR creates.
OPEN_ENV=(SYG_PR_OPEN_UPSTREAM_CHECK=0)
run_open "Clean title" "$T/b15.md"
OPEN_ENV=()
[ "$rc" -eq 0 ] && ok "case27: toggle off skips the check, rc 0" \
  || bad "case27: rc $rc: $out"
[ "$(wc -l < "$GH_LOG")" -eq 1 ] && ok "case27: PR created" \
  || bad "case27: gh calls: $(wc -l < "$GH_LOG")"

# Case 28 — python3 missing skips the upstream check with the scans
# (fail-open parity: the guard's hook mode fails open without python3
# too), so the non-own origin still creates.
# ($NOPY's python3-free property is case 20's build guard, not re-proven
# here; the created-PR + skip-note asserts below fail if python3 ran.)
if [ -e "$NOPY/bash" ]; then
  OPEN_ENV=(PATH="$T/bin:$NOPY")
  run_open "Clean title" "$T/b15.md"
  OPEN_ENV=()
  [ "$rc" -eq 0 ] && ok "case28: no python3 -> upstream check skipped too, rc 0" \
    || bad "case28: rc $rc: $out"
  grep -qF "pr-open: python3 missing; the upstream check and the session-link and private-term scans were skipped" <<<"$out" \
    && ok "case28: the skip note names the upstream check" \
    || bad "case28: note missing: $out"
  [ -s "$GH_LOG" ] && ok "case28: PR created" || bad "case28: gh not called"
else
  bad "case28: no python3-free PATH available (case20 built none)"
fi
git -C "$R" remote set-url origin https://github.com/fixowner/fixrepo.git

# Case 29 — user config.toml sets syg_private_terms_file: blocks a PR body
# containing a term from that file before gh is called.
git -C "$R" config seyag.publicRepo true
mkdir -p "$T/cfg-xdg/seyag" "$T/cfg-proj"
printf 'cobalt-zephyr\n' > "$T/cfg-terms"
printf 'syg_private_terms_file = "%s/cfg-terms"\n' "$T" > "$T/cfg-xdg/seyag/config.toml"
printf 'Body mentioning cobalt-zephyr.\n' > "$T/b29.md"
: > "$GH_LOG"
out=$(cd "$R" && env -i \
  HOME="$T/home" XDG_CONFIG_HOME="$T/cfg-xdg" CLAUDE_PROJECT_DIR="$T/cfg-proj" \
  PATH="$T/bin:$PATH" TERM=dumb FAKE_GH_LOG="$GH_LOG" \
  SYG_PR_BODY_BASE_REF=no-such-ref SYG_OWN_OWNERS=fixowner \
  "$BIN" --title "Clean title" --body-file "$T/b29.md" 2>&1)
rc=$?
[ "$rc" -ne 0 ] && [ ! -s "$GH_LOG" ] && [[ "$out" == *cobalt-zephyr* || "$out" == *private* ]] \
  && ok "case29: config.toml syg_private_terms_file blocks matching PR body before gh" \
  || bad "case29: rc=$rc gh=$(wc -l < "$GH_LOG") out=$out"

# Case 30 — chained symlink invocation resolves PLUGIN_ROOT through symlinks
# so both the clean preflight (30a) and hooks/lib private-term scan (30b) work.
mkdir -p "$T/symbin"
ln -s "$BIN" "$T/symbin/pr-open"
ln -s "$T/symbin/pr-open" "$T/symbin/pr-open-chain"
git -C "$R" config seyag.publicRepo true
OPEN_BIN="$T/symbin/pr-open-chain"
run_open "Clean title" "$T/b1.md"
first_line=$(printf '%s\n' "$out" | sed -n '1p')
[ "$rc" -eq 0 ] \
  && [ "$first_line" = "PR #42: https://github.com/example/example/pull/42" ] \
  && [ "$(wc -l < "$GH_LOG")" -eq 1 ] \
  && ok "case30a: symlinked invocation passes preflight and creates PR" \
  || bad "case30a: rc=$rc first=$first_line gh=$(wc -l < "$GH_LOG") out=$out"

run_open "Clean title" "$T/b23.md"
first_line=$(printf '%s\n' "$out" | sed -n '1p')
[[ "$rc" -eq 1 && "$first_line" == "pr-open: BLOCK: private term in body line 2: "* ]] \
  && [ ! -s "$GH_LOG" ] \
  && ok "case30b: symlinked invocation resolves hooks/lib and blocks private term" \
  || bad "case30b: rc=$rc first=$first_line gh=$(wc -l < "$GH_LOG") out=$out"
OPEN_BIN=""

# Parity fixture (TASK-486): its own repo and remote, a one-row docs/harness-parity.md on main
# (origin/main pinned to it), and a feat branch whose commit changes tool.sh, the row's Files glob.
P="$T/parity"
mkdir -p "$P/docs"
git -C "$P" init -q -b main
git -C "$P" config user.email t@t
git -C "$P" config user.name t
git -C "$P" remote add origin https://github.com/fixowner/parityrepo.git
printf '# Harness parity\n\n| Row | Surface | Files | Claude | agy | Shared mechanism | State |\n| --- | --- | --- | --- | --- | --- | --- |\n| EX-01 | Example tool | `tool.sh` | runs | runs | shared script | parity |\n' > "$P/docs/harness-parity.md"
echo tool1 > "$P/tool.sh"
git -C "$P" add -A
git -C "$P" commit -qm "main: matrix and tool"
git -C "$P" update-ref refs/remotes/origin/main HEAD
git -C "$P" checkout -q -b feat
echo tool2 > "$P/tool.sh"
git -C "$P" commit -qam "feat: change the tool"

# Case 31 — the parity check is non-blocking: a body that does not name the impacted row
# EX-01 still opens the PR (rc 0, one gh call), and the output names the row and the
# not-blocking line.
printf 'Changes the tool without naming its row.\n' > "$T/p31.md"
run_open "Parity title" "$T/p31.md" "$P"
[ "$rc" -eq 0 ] && [ "$(wc -l < "$GH_LOG")" -eq 1 ] \
  && [[ "$out" == *"EX-01"* ]] \
  && [[ "$out" == *"pr-open: parity check (not blocking): cite the row ids above in the PR body or update their rows, or CI's parity check fails"* ]] \
  && ok "case31: missing parity row named, PR still created" \
  || bad "case31: rc=$rc gh=$(wc -l < "$GH_LOG") out=$out"

# Case 32 — a body that cites EX-01 satisfies the check: rc 0, one gh call, no parity text.
printf 'Changes the tool; the parity row EX-01 covers it.\n' > "$T/p32.md"
run_open "Parity title" "$T/p32.md" "$P"
[ "$rc" -eq 0 ] && [ "$(wc -l < "$GH_LOG")" -eq 1 ] && [[ "$out" != *"parity check"* ]] \
  && ok "case32: cited parity row prints nothing" \
  || bad "case32: rc=$rc gh=$(wc -l < "$GH_LOG") out=$out"

# Case 33 — an unresolvable --base skips the parity check with a note; the PR is still created.
OPEN_ARGS=(--base nosuch)
run_open "Parity title" "$T/p31.md" "$P"
OPEN_ARGS=()
[ "$rc" -eq 0 ] && [ "$(wc -l < "$GH_LOG")" -eq 1 ] \
  && [[ "$out" == *"pr-open: parity check skipped: base ref origin/nosuch not found"* ]] \
  && ok "case33: unresolvable base ref skips the parity check with a note" \
  || bad "case33: rc=$rc gh=$(wc -l < "$GH_LOG") out=$out"

# Case 34 — case 31 again with the streams captured apart: the parity note goes to stderr only,
# stdout is exactly the PR line and the arm line (the feat ref is local, so the arm line keeps --sha).
: > "$GH_LOG"
(cd "$P" && env -i \
  "${BASE_ENV[@]}" \
  "$BIN" --title "Parity title" --body-file "$T/p31.md" \
  > "$T/case34.out" 2> "$T/case34.err")
printf '%s\n' "PR #42: https://github.com/example/example/pull/42" \
  "cd '$P' && pr-ci-wait 42 --sha \$(git rev-parse 'refs/heads/feat')" > "$T/case34.want"
cmp -s "$T/case34.out" "$T/case34.want" && [[ "$(cat "$T/case34.err")" == *"EX-01"* ]] \
  && ok "case34: parity note on stderr only; stdout is exactly the PR and arm lines" \
  || bad "case34: stdout: $(cat "$T/case34.out") stderr: $(cat "$T/case34.err")"

# parity_base DIR MATRIX-TEXT — a repo on main with the matrix and tool.sh, origin/main pinned to it,
# and an origin remote. Callers add their own branches.
parity_base() {
  mkdir -p "$1/docs"
  git -C "$1" init -q -b main
  git -C "$1" config user.email t@t
  git -C "$1" config user.name t
  git -C "$1" remote add origin https://github.com/fixowner/parityrepo.git
  printf '%s' "$2" > "$1/docs/harness-parity.md"
  echo tool1 > "$1/tool.sh"
  git -C "$1" add -A
  git -C "$1" commit -qm "main: matrix and tool"
  git -C "$1" update-ref refs/remotes/origin/main HEAD
}
GOOD_MATRIX='# Harness parity

| Row | Surface | Files | Claude | agy | Shared mechanism | State |
| --- | --- | --- | --- | --- | --- | --- |
| EX-01 | Example tool | `tool.sh` | runs | runs | shared script | parity |
'

# Case 35 — drift alone gets the row hint and never the format hint.
run_open "Parity title" "$T/p31.md" "$P"
[ "$rc" -eq 0 ] && [[ "$out" == *"cite the row ids above"* ]] && [[ "$out" != *"fix the matrix format errors"* ]] \
  && ok "case35: drift prints the row hint only" \
  || bad "case35: rc=$rc out=$out"

# Case 36 — --head naming a branch that exists only as refs/remotes/origin/feat2: its diff is judged,
# not HEAD's. HEAD (side) changes no tool.sh, so the old HEAD-based check finds no drift.
Q="$T/originonly"
parity_base "$Q" "$GOOD_MATRIX"
git -C "$Q" checkout -q -b feat2
echo tool2 > "$Q/tool.sh"
git -C "$Q" commit -qam "feat2: change the tool"
git -C "$Q" update-ref refs/remotes/origin/feat2 HEAD
git -C "$Q" checkout -q main
git -C "$Q" checkout -q -b side
echo side > "$Q/side.txt"
git -C "$Q" add side.txt
git -C "$Q" commit -qm "side: unrelated file"
git -C "$Q" branch -D -q feat2
OPEN_ARGS=(--head feat2)
run_open "Parity title" "$T/p31.md" "$Q"
OPEN_ARGS=()
[ "$rc" -eq 0 ] && [ "$(wc -l < "$GH_LOG")" -eq 1 ] && [[ "$out" == *"EX-01"* ]] \
  && [[ "$out" == *"cite the row ids above"* ]] \
  && ok "case36: --head judged on its origin ref, not HEAD" \
  || bad "case36: rc=$rc gh=$(wc -l < "$GH_LOG") out=$out"

# Case 37 — --head naming a branch with no ref at all: the skip note names it, the PR is still created.
OPEN_ARGS=(--head ghost)
run_open "Parity title" "$T/p31.md" "$Q"
OPEN_ARGS=()
[ "$rc" -eq 0 ] && [ "$(wc -l < "$GH_LOG")" -eq 1 ] \
  && [[ "$out" == *"pr-open: parity check skipped: no local or origin ref for ghost"* ]] \
  && ok "case37: branch with no ref skips the parity check with a note; PR created" \
  || bad "case37: rc=$rc gh=$(wc -l < "$GH_LOG") out=$out"

# Case 38 — a matrix format error (the table lacks its required columns) gets the format hint, never the row hint.
F="$T/badmatrix"
parity_base "$F" '# Harness parity

| Row | Surface |
| --- | --- |
| EX-01 | Example tool |
'
git -C "$F" checkout -q -b feat
echo tool2 > "$F/tool.sh"
git -C "$F" commit -qam "feat: change the tool"
run_open "Parity title" "$T/p31.md" "$F"
[ "$rc" -eq 0 ] && [ "$(wc -l < "$GH_LOG")" -eq 1 ] \
  && [[ "$out" == *"pr-open: parity check (not blocking): fix the matrix format errors above, or CI's parity check fails"* ]] \
  && [[ "$out" != *"cite the row ids above"* ]] \
  && ok "case38: format error prints the format hint only" \
  || bad "case38: rc=$rc gh=$(wc -l < "$GH_LOG") out=$out"

# Card fixture (TASK-600): a backlog.md store on main (origin/main pinned to it) with one claimed
# card, and a feat branch that leaves the card alone.
C="$T/cards"
mkdir -p "$C/backlog/tasks"
git -C "$C" init -q -b main
git -C "$C" config user.email t@t
git -C "$C" config user.name t
git -C "$C" remote add origin https://github.com/fixowner/cardrepo.git
printf 'project_name: "example-app"\n' > "$C/backlog/config.yml"
printf -- '---\nid: TASK-1\nstatus: In Progress\nassignee: [lane-a]\n---\n\n## Description\n' \
  > "$C/backlog/tasks/task-1 - example.md"
git -C "$C" add -A
git -C "$C" commit -qm "main: store"
git -C "$C" update-ref refs/remotes/origin/main HEAD
git -C "$C" checkout -q -b feat
echo work > "$C/work.txt"
git -C "$C" add -A
git -C "$C" commit -qm "feat: work"
printf 'Clean body.\n' > "$T/p39.md"

# Case 39 — card-fate refuses the claimed, untouched card: its line passes through, pr-open
# names the block, gh is never called.
run_open "TASK-1: do the work" "$T/p39.md" "$C"
[ "$rc" -eq 1 ] \
  && [[ "$out" == *"card-fate: TASK-1 (backlog/tasks/task-1 - example.md): not changed by this PR"* ]] \
  && [[ "$out" == *"pr-open: BLOCK: card-fate refused"* ]] \
  && ok "case39: card refusal named and blocked" || bad "case39: rc=$rc out=$out"
[ ! -s "$GH_LOG" ] && ok "case39: gh never called" || bad "case39: gh called"

# Case 40 — the card check cannot run (no base ref, no ref for --head): one note, PR created.
OPEN_ARGS=(--base nosuch)
run_open "TASK-1: do the work" "$T/p39.md" "$C"
OPEN_ARGS=()
[ "$rc" -eq 0 ] && [ "$(wc -l < "$GH_LOG")" -eq 1 ] \
  && [[ "$out" == *"pr-open: card check skipped: base ref origin/nosuch not found"* ]] \
  && ok "case40a: no base ref skips the card check; PR created" \
  || bad "case40a: rc=$rc gh=$(wc -l < "$GH_LOG") out=$out"
OPEN_ARGS=(--head ghost)
run_open "TASK-1: do the work" "$T/p39.md" "$C"
OPEN_ARGS=()
[ "$rc" -eq 0 ] && [ "$(wc -l < "$GH_LOG")" -eq 1 ] \
  && [[ "$out" == *"pr-open: card check skipped: no local or origin ref for ghost"* ]] \
  && ok "case40b: no head ref skips the card check; PR created" \
  || bad "case40b: rc=$rc gh=$(wc -l < "$GH_LOG") out=$out"
if [ -e "$NOPY/bash" ]; then
  OPEN_ENV=(PATH="$T/bin:$NOPY")
  run_open "TASK-1: do the work" "$T/p39.md" "$C"
  OPEN_ENV=()
  [ "$rc" -eq 0 ] && [ -s "$GH_LOG" ] \
    && [[ "$out" == *"pr-open: card check skipped: python3 missing"* ]] \
    && ok "case40c: no python3 skips the card check; PR created" \
    || bad "case40c: rc=$rc out=$out"
else
  bad "case40c: no python3-free PATH available (case20 built none)"
fi
# A card-fate that cannot run (here: absent beside the copied wrapper) never blocks.
mkdir -p "$T/nocf/bin"
cp "$BIN" "$T/nocf/bin/pr-open"
ln -s "$(cd "$SCRIPT_DIR/.." && pwd)/plugins/seyag/hooks" "$T/nocf/hooks"
ln -s "$(cd "$SCRIPT_DIR/.." && pwd)/plugins/seyag/lib" "$T/nocf/lib"
OPEN_BIN="$T/nocf/bin/pr-open"
run_open "TASK-1: do the work" "$T/p39.md" "$C"
OPEN_BIN=""
[ "$rc" -eq 0 ] && [ -s "$GH_LOG" ] \
  && [[ "$out" == *"pr-open: card check skipped: card-fate could not run (rc 127)"* ]] \
  && ok "case40d: a card-fate that cannot run skips; PR created" \
  || bad "case40d: rc=$rc out=$out"

# Case 41 — the card left Done passes: PR created, nothing about cards printed.
printf -- '---\nid: TASK-1\nstatus: Done\nassignee: []\n---\n\n## Description\n' \
  > "$C/backlog/tasks/task-1 - example.md"
git -C "$C" commit -qam "feat: close the card"
run_open "TASK-1: do the work" "$T/p39.md" "$C"
[ "$rc" -eq 0 ] && [ "$(wc -l < "$GH_LOG")" -eq 1 ] && [[ "$out" != *"card"*"skipped"* ]] \
  && [[ "$out" != *"card-fate"* ]] \
  && ok "case41: a Done card passes silently; PR created" \
  || bad "case41: rc=$rc gh=$(wc -l < "$GH_LOG") out=$out"

echo "---"
if [ "$fail" -eq 0 ]; then
  echo "all ok"
else
  echo "$fail failing case group(s)"
fi
exit "$fail"
