#!/bin/bash
# Fixture check for .claude/hooks/cloud-gate.sh (the cloud session's usage gate) and its SessionStart hook line
# in .claude/settings.json — run after ANY edit to either. A local bare repo stands in for GitHub: each case
# writes a usage.json onto its usage-meter branch, or hands the gate a file with --file. Never touches the
# network or the real branch. Also pins the vendored copy's body-sha256 marker against the canonical upstream's
# digest as the re-vendor guard.
#
# Usage: tests/cloud-gate.probe.sh   (from anywhere)

set -uo pipefail

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
GATE="$SCRIPT_DIR/../.claude/hooks/cloud-gate.sh"
SETTINGS="$SCRIPT_DIR/../.claude/settings.json"

t=$(mktemp -d)
trap 'rm -rf "$t"' EXIT
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 GIT_AUTHOR_NAME=p GIT_AUTHOR_EMAIL=p@invalid \
  GIT_COMMITTER_NAME=p GIT_COMMITTER_EMAIL=p@invalid
fail=0
ok() { echo "ok:   $1"; }
bad() { echo "FAIL: $1"; fail=1; }

# meter JSON: publish JSON as usage.json on the bare repo's usage-meter branch (no JSON: a branch without it).
R=$t/gh.git
git init -q --bare "$R"
meter() {
  local tree
  if [ -n "$1" ]; then
    tree=$(printf '100644 blob %s\tusage.json\n' "$(printf '%s\n' "$1" | git -C "$R" hash-object -w --stdin)" | git -C "$R" mktree)
  else
    tree=$(git -C "$R" mktree </dev/null)
  fi
  git -C "$R" update-ref refs/heads/usage-meter "$(git -C "$R" commit-tree "$tree" -m meter)"
}
reading() { printf '{"as_of":%s,"verdict":"%s","week_pct":%s,"wind_down_pct":75}' $(($(date +%s) - $2)) "$1" "${3:-44}"; }

# Re-vendor guard: the copy is byte-identical to the canonical upstream's body. The marker line
# pins the body digest (first 16 hex of sha256 over every line after the marker). The canonical upstream's
# bin/cloud-gate changes first, this copy re-vendors after, and this constant moves in the same PR
# as the re-copy (canonical also pins it as CLOUD_GATE_BODY_DIGEST in the canonical upstream's bin/cloud-launch).
want_digest=11841805391ef023
markers=$(grep -c '^# body-sha256: [0-9a-f]\{16\}' "$GATE")
[ "$markers" = 1 ] && ok "the vendored copy carries exactly one body-sha256 marker" || bad "body-sha256 marker count: $markers"
hdr=$(sed -n 's/^# body-sha256: \([0-9a-f]\{16\}\).*/\1/p' "$GATE")
got=$(sed '1,/^# body-sha256:/d' "$GATE" | sha256sum | cut -c1-16)
[ -n "$hdr" ] && [ "$hdr" = "$got" ] && ok "the vendored body hashes to its own marker ($hdr)" || bad "body/marker mismatch (marker '$hdr', body '$got')"
[ "$hdr" = "$want_digest" ] && ok "the vendored body matches the canonical digest" || bad "stale vendor: body '$hdr' != canonical '$want_digest' (re-copy from the canonical upstream's bin/cloud-gate)"

# Through git, as on the VM: a clone's origin carries the branch.
git init -q "$t/vm" && git -C "$t/vm" remote add origin "$R"
meter "$(reading go 60 46)"
out=$(cd "$t/vm" && "$GATE" 2>&1); rc=$?
[ $rc = 0 ] && grep -q "go week=46%" <<<"$out" && ok "passes on a fresh go read through git" || bad "git go (rc $rc: $out)"
meter ""
out=$(cd "$t/vm" && "$GATE" 2>&1); rc=$?
[ $rc = 1 ] && grep -q "has no usage.json" <<<"$out" && ok "refuses a usage-meter branch with no usage.json" || bad "no usage.json (rc $rc: $out)"
# A real remote that lacks the branch, so the fetch fails on the refspec, not on a missing repo.
git init -q --bare "$t/none.git"
git init -q "$t/empty" && git -C "$t/empty" remote add origin "$t/none.git"
out=$(cd "$t/empty" && "$GATE" 2>&1); rc=$?
[ $rc = 1 ] && grep -q "no usage reading" <<<"$out" && ok "refuses when the branch is missing" || bad "missing branch (rc $rc: $out)"
# A time-out is a slow machine, not a missing reading; any other fetch failure is.
real_git=$(command -v git)
mkdir -p "$t/slowgit"
printf '#!/bin/bash\nif [ "$1" = fetch ]; then exec sleep 30; fi\nexec %s "$@"\n' "$real_git" >"$t/slowgit/git"
chmod +x "$t/slowgit/git"
git init -q "$t/slow1" && git -C "$t/slow1" remote add origin "$R"
meter "$(reading go 60 46)"
(cd "$t/slow1" && "$GATE") >/dev/null 2>&1
meter "$(reading stop 60 90)"
err=$t/slow1.err
out=$(cd "$t/slow1" && PATH="$t/slowgit:$PATH" CLOUD_GATE_FETCH_S=1 "$GATE" 2>"$err"); rc=$?
[ $rc = 0 ] && grep -q "go week=46%" <<<"$out" && grep -q "judging the last reading fetched" "$err" && ! grep -q "judging the last reading fetched" <<<"$out" \
  && ok "a timed-out fetch judges the last reading fetched" || bad "timed-out fetch (rc $rc: $out / stderr: $(cat "$err"))"
git init -q "$t/slow2" && git -C "$t/slow2" remote add origin "$R"
meter "$(reading go 3000 46)"
(cd "$t/slow2" && "$GATE") >/dev/null 2>&1
out=$(cd "$t/slow2" && PATH="$t/slowgit:$PATH" CLOUD_GATE_FETCH_S=1 "$GATE" 2>&1); rc=$?
[ $rc = 1 ] && grep -q "past the 30 min implementation bound" <<<"$out" && ok "a timed-out fetch does not extend a reading's age limit" || bad "timed-out stale (rc $rc: $out)"
git init -q "$t/slow3" && git -C "$t/slow3" remote add origin "$R"
out=$(cd "$t/slow3" && PATH="$t/slowgit:$PATH" CLOUD_GATE_FETCH_S=1 "$GATE" 2>&1); rc=$?
[ $rc = 1 ] && grep -q "no usage reading" <<<"$out" && grep -q "timed out after 1 s" <<<"$out" && ok "a timed-out fetch with no earlier reading refuses" || bad "timed-out no reading (rc $rc: $out)"
meter "$(reading go 60 46)"
(cd "$t/slow1" && "$GATE") >/dev/null 2>&1
have=$(git -C "$t/slow1" rev-parse -q --verify refs/cloud-gate/usage-meter)
git -C "$t/slow1" remote set-url origin "$t/none.git"
out=$(cd "$t/slow1" && "$GATE" 2>&1); rc=$?
[ -n "$have" ] && [ $rc = 1 ] && grep -q "no usage reading" <<<"$out" && ok "a fetch that fails for another reason refuses, even with an earlier reading" || bad "fetch fails other reason (rc $rc: $out)"

# Staleness tiers (default 30 min / 2 h).
j=$t/u.json
tier() { reading "$1" "$2" >"$j"; "$GATE" --file "$j" 2>&1; }
out=$(tier go 60); rc=$?; [ $rc = 0 ] && ok "fresh go passes" || bad "fresh go (rc $rc: $out)"
out=$(tier stop 60); rc=$?; [ $rc = 1 ] && grep -q "the published verdict was stop (week=44% gate 75%" <<<"$out" && ok "fresh stop fails" || bad "fresh stop (rc $rc: $out)"
# The implementation class judges fresh-only: past the 30 min bound refuses whatever the verdict says.
out=$(tier go 3000); rc=$?; [ $rc = 1 ] && grep -q "past the 30 min implementation bound" <<<"$out" && ok "past 30 min refuses even on go (fresh-only)" || bad "stale go (rc $rc: $out)"
out=$(tier stop 3000); rc=$?; [ $rc = 1 ] && grep -q "past the 30 min implementation bound" <<<"$out" && ok "past 30 min refuses a stop the same way (staleness judged first)" || bad "stale stop (rc $rc: $out)"
out=$(tier go 8000); rc=$?; [ $rc = 1 ] && grep -q "past the 120 min limit" <<<"$out" && ok "over 2 h refuses even on go" || bad "over 2 h (rc $rc: $out)"
out=$(tier go -120); rc=$?; [ $rc = 0 ] && ok "a reading 2 min in the future (skew) passes" || bad "small skew (rc $rc: $out)"
out=$(tier go -86400); rc=$?; [ $rc = 1 ] && grep -q "in the future" <<<"$out" && ok "a reading a day in the future fails closed" || bad "future (rc $rc: $out)"
# Implementation re-derives the gate from the reading's own wind_down_pct: a go verdict can't wave a
# week through at or over that gate; a reading with no gate judges by the verdict alone.
printf '{"as_of":%s,"verdict":"go","week_pct":63,"wind_down_pct":61}' "$(($(date +%s) - 60))" >"$j"
out=$("$GATE" --file "$j" 2>&1); rc=$?
[ $rc = 1 ] && grep -q "week=63% at or over the published gate 61%" <<<"$out" && ok "a fresh go at the reading's own gate still refuses" || bad "impl gate seam (rc $rc: $out)"
printf '{"as_of":%s,"verdict":"go","week_pct":61,"wind_down_pct":61}' "$(($(date +%s) - 60))" >"$j"
out=$("$GATE" --file "$j" 2>&1); rc=$?
[ $rc = 1 ] && grep -q "week=61% at or over the published gate 61%" <<<"$out" && ok "a fresh go AT the reading's own gate refuses (equality included)" || bad "impl gate equality (rc $rc: $out)"
printf '{"as_of":%s,"verdict":"go","week_pct":44,"wind_down_pct":75}' "$(($(date +%s) - 60))" >"$j"
out=$("$GATE" --file "$j" 2>&1); rc=$?
[ $rc = 0 ] && grep -q "go week=44%" <<<"$out" && ok "a fresh go under the reading's own gate passes" || bad "impl under gate (rc $rc: $out)"
printf '{"as_of":%s,"verdict":"go","week_pct":63,"wind_down_pct":null}' "$(($(date +%s) - 60))" >"$j"
out=$("$GATE" --file "$j" 2>&1); rc=$?
[ $rc = 0 ] && grep -q "go week=63%" <<<"$out" && ok "a reading with no gate judges by the verdict alone" || bad "impl null wind (rc $rc: $out)"
reading go 60 >"$j"; out=$("$GATE" --quiet --file "$j" 2>&1); rc=$?
[ $rc = 0 ] && [ -z "$out" ] && ok "--quiet prints nothing on go" || bad "--quiet (rc $rc: $out)"
now=$(date +%s)
for r in junk null '[]' '{"as_of":Infinity,"verdict":"go","week_pct":4}' '{"as_of":true,"verdict":"go","week_pct":4}' \
  "{\"as_of\":$now,\"verdict\":\"go\"}" "{\"as_of\":$now,\"verdict\":\"go\",\"week_pct\":null}" \
  "{\"as_of\":$now,\"verdict\":\"maybe\",\"week_pct\":4}" '{"as_of":0,"verdict":"go","week_pct":4}' \
  '{"as_of":0.5,"verdict":"go","week_pct":4}' "{\"as_of\":$now,\"verdict\":\"go\",\"week_pct\":4,\"wind_down_pct\":NaN}" \
  "{\"as_of\":$now,\"verdict\":\"go\",\"week_pct\":4,\"wind_down_pct\":Infinity}" \
  "{\"as_of\":$now,\"verdict\":\"go\",\"week_pct\":4,\"wind_down_pct\":-10}" \
  "{\"as_of\":$now,\"verdict\":\"go\",\"week_pct\":4,\"wind_down_pct\":101}"; do
  printf '%s\n' "$r" >"$j"; out=$("$GATE" --file "$j" 2>&1); rc=$?
  # Fails for being bad, not by falling through to the staleness check.
  [ $rc = 1 ] && grep -qE "stop: the usage reading is (unreadable|malformed)" <<<"$out" && ! grep -q Traceback <<<"$out" \
    && ok "reading '$r' fails closed as bad" || bad "reading '$r' (rc $rc: $out)"
done
"$GATE" --bogus >/dev/null 2>&1; [ $? = 2 ] && ok "'--bogus' exits 2" || bad "usage error"
"$GATE" --file "" >/dev/null 2>&1; [ $? = 2 ] && ok "--file '' exits 2" || bad "empty --file"
CLOUD_GATE_WARN_S=x "$GATE" --file "$j" >/dev/null 2>&1; [ $? = 2 ] && ok "a non-integer CLOUD_GATE_WARN_S exits 2" || bad "warn validation"
"$GATE" --class bogus --file "$j" >/dev/null 2>&1; [ $? = 2 ] && ok "--class bogus exits 2" || bad "--class validation"
"$GATE" --class >/dev/null 2>&1; [ $? = 2 ] && ok "--class without a value exits 2" || bad "--class arity"
CLOUD_GATE_WARN_S=7201 CLOUD_GATE_MAX_S=7200 "$GATE" --file "$j" >/dev/null 2>&1; [ $? = 2 ] && ok "CLOUD_GATE_WARN_S exceeding CLOUD_GATE_MAX_S exits 2" || bad "warn>max validation"
CLOUD_GATE_FETCH_S=0 "$GATE" --file "$j" >/dev/null 2>&1; [ $? = 2 ] && ok "CLOUD_GATE_FETCH_S=0 exits 2" || bad "fetch_s lower bound"
CLOUD_GATE_FETCH_S=41 "$GATE" --file "$j" >/dev/null 2>&1; [ $? = 2 ] && ok "CLOUD_GATE_FETCH_S=41 exits 2" || bad "fetch_s upper bound"
CLOUD_GATE_WEEK_STOP=0 "$GATE" --file "$j" >/dev/null 2>&1; [ $? = 2 ] && ok "CLOUD_GATE_WEEK_STOP=0 exits 2" || bad "week_stop lower bound"
CLOUD_GATE_WEEK_STOP=100 "$GATE" --file "$j" >/dev/null 2>&1; [ $? = 2 ] && ok "CLOUD_GATE_WEEK_STOP=100 exits 2" || bad "week_stop upper bound"

# --class test-only judges week_pct >= the effective stop -- the CLOUD_GATE_WEEK_STOP seam when
# set, else 98, or the reading's stop_pct when that is higher (at most 99) -- and ignores the verdict: the
# cloud-test exemption. A stop_pct under 98 judges nothing here and is never
# displayed; the displayed stop is always the effective stop.
printf '{"as_of":%s,"verdict":"go","week_pct":88,"wind_down_pct":75,"stop_pct":80}' "$(($(date +%s) - 60))" >"$j"
out=$(CLOUD_GATE_WEEK_STOP=50 "$GATE" --class test-only --file "$j" 2>&1); rc=$?
[ $rc = 1 ] && grep -q "week=88% stop 50%, test-only" <<<"$out" && ! grep -q "80%" <<<"$out" \
  && ok "test-only refuses a go reading over the seam (the reading's stop_pct never displays)" || bad "test-only over (rc $rc: $out)"
printf '{"as_of":%s,"verdict":"stop","week_pct":40,"wind_down_pct":75,"stop_pct":90}' "$(($(date +%s) - 60))" >"$j"
out=$(CLOUD_GATE_WEEK_STOP=50 "$GATE" --class test-only --file "$j" 2>&1); rc=$?
[ $rc = 0 ] && grep -q "go week=40% stop 50%, test-only" <<<"$out" && ok "test-only passes under the seam, ignoring a stop verdict" || bad "test-only under (rc $rc: $out)"
printf '{"as_of":%s,"verdict":"go","week_pct":70,"wind_down_pct":75,"stop_pct":60}' "$(($(date +%s) - 60))" >"$j"
out=$("$GATE" --class test-only --file "$j" 2>&1); rc=$?
[ $rc = 0 ] && grep -q "go week=70% stop 98%, test-only" <<<"$out" && ok "test-only without a seam judges the fleet hard stop 98" || bad "test-only no seam (rc $rc: $out)"
printf '{"as_of":%s,"verdict":"go","week_pct":90,"wind_down_pct":75,"stop_pct":80}' "$(($(date +%s) - 60))" >"$j"
out=$("$GATE" --class test-only --file "$j" 2>&1); rc=$?
[ $rc = 0 ] && grep -q "go week=90% stop 98%, test-only" <<<"$out" && ok "F3: stop_pct 80 must not refuse week 90 (the old chain's red case)" || bad "test-only F3 (rc $rc: $out)"
printf '{"as_of":%s,"verdict":"go","week_pct":50,"wind_down_pct":75,"stop_pct":10}' "$(($(date +%s) - 60))" >"$j"
out=$(CLOUD_GATE_WEEK_STOP=50 "$GATE" --class test-only --file "$j" 2>&1); rc=$?
[ $rc = 1 ] && grep -q "week=50% stop 50%, test-only" <<<"$out" && ok "test-only at the seam still refuses (week >= eff)" || bad "test-only at seam (rc $rc: $out)"
printf '{"as_of":%s,"verdict":"go","week_pct":98,"wind_down_pct":75,"stop_pct":5}' "$(($(date +%s) - 60))" >"$j"
out=$("$GATE" --class test-only --file "$j" 2>&1); rc=$?
[ $rc = 1 ] && grep -q "week=98% stop 98%, test-only" <<<"$out" && ok "test-only at the fleet 98 still refuses (week >= eff)" || bad "test-only at 98 (rc $rc: $out)"
printf '{"as_of":%s,"verdict":"go","week_pct":45,"wind_down_pct":75,"stop_pct":40}' "$(($(date +%s) - 60))" >"$j"
out=$(CLOUD_GATE_WEEK_STOP=50 "$GATE" --class test-only --file "$j" 2>&1); rc=$?
[ $rc = 0 ] && grep -q "go week=45% stop 50%, test-only" <<<"$out" && ok "test-only: the seam overrides the reading's stop_pct" || bad "seam over stop_pct (rc $rc: $out)"
# A published stop above 98 raises the test-only stop with it, never past 99.
stop_row() { # week_pct stop_pct want_rc want_stop label
  printf '{"as_of":%s,"verdict":"stop","week_pct":%s,"wind_down_pct":75,"stop_pct":%s}' "$(($(date +%s) - 60))" "$1" "$2" >"$j"
  out=$("$GATE" --class test-only --file "$j" 2>&1); rc=$?
  [ $rc = "$3" ] && grep -q "week=$1% stop $4%, test-only" <<<"$out" && ok "$5" || bad "$5 (rc $rc: $out)"
}
stop_row 98 99 0 99 "test-only: a published stop of 99 lets week 98 pass"
stop_row 99 99 1 99 "test-only: week 99 is refused at a published stop of 99"
stop_row 99 100 1 99 "test-only: a published stop of 100 is capped at 99"
printf '{"as_of":%s,"verdict":"go","week_pct":40,"wind_down_pct":75,"stop_pct":80}' "$(($(date +%s) - 2400))" >"$j"
err=$t/stale-under.err
out=$(CLOUD_GATE_WEEK_STOP=50 "$GATE" --class test-only --file "$j" 2>"$err"); rc=$?
[ $rc = 0 ] && grep -q "go (stale) week=40% stop 50%, test-only" <<<"$out" && grep -q "week under the test-only stop" "$err" \
  && ! grep -q "meter stale" <<<"$out" \
  && ok "test-only stale under the seam passes, warning on stderr only" || bad "test-only stale under (rc $rc: $out / stderr: $(cat "$err"))"
printf '{"as_of":%s,"verdict":"go","week_pct":60,"wind_down_pct":75}' "$(($(date +%s) - 2400))" >"$j"
out=$(CLOUD_GATE_WEEK_STOP=50 "$GATE" --class test-only --file "$j" 2>&1); rc=$?
[ $rc = 1 ] && grep -q "is at or over the test-only stop 50%" <<<"$out" && grep -q "meter stale since" <<<"$out" \
  && ok "test-only stale over the seam still refuses" || bad "test-only stale over (rc $rc: $out)"

# --- Class resolution on --session-start (ported from the canonical upstream's tests/cloud-gate.probe.sh rows
# --- R1-R12): without an explicit --class the hook resolves the run's class from git state — a
# --- cloud-test/* branch on the checkout, or a refs/heads/cloud-test/base-<sha10> ref for HEAD on
# --- origin — and judges test-only; anything else, including a failed or timed-out lookup, judges
# --- implementation. Each row carries its own bare origin + clone, so the rows stay hermetic in CI
# --- and in a cloud suite alike.
r=0
gitcfg() { git -C "$1" config user.email p@x && git -C "$1" config user.name p; }
# newmeter <verdict> <week> <wind> [age_s]: a bare origin whose refs/heads/usage-meter carries
# usage.json in the judging block's schema, dated now minus age_s. Sets ORIGIN.
newmeter() {
  r=$((r + 1)); ORIGIN="$t/r$r.git"
  git init -q --bare "$ORIGIN"
  d="$t/r$r-seed"
  mkdir -p "$d"
  (cd "$d" && git init -q && gitcfg "$d" &&
    printf '{"as_of":%s,"verdict":"%s","week_pct":%s,"wind_down_pct":%s}\n' \
      "$(($(date +%s) - ${4:-0}))" "$1" "$2" "${3:-75}" >usage.json &&
    git add usage.json && git commit -qm meter &&
    git push -q "$ORIGIN" HEAD:refs/heads/usage-meter) >/dev/null 2>&1
  rm -rf "$d"
}
# newclone <name>: a clone of $ORIGIN on its unborn main, padded with one commit so HEAD has a
# sha. Sets CLONE.
newclone() {
  CLONE="$t/$1"
  git clone -q "$ORIGIN" "$CLONE" 2>/dev/null
  gitcfg "$CLONE"
  (cd "$CLONE" && echo x >pad.txt && git add pad.txt && git commit -qm pad) >/dev/null
}
# basepush: push refs/heads/cloud-test/base-<sha10> for the clone's HEAD, as bin/cloud-test does
# before launching (its run branch's base pointer).
basepush() {
  bs=$(git -C "$CLONE" rev-parse --short=10 HEAD)
  git -C "$CLONE" push -q origin "HEAD:refs/heads/cloud-test/base-$bs" 2>/dev/null
}
# run_in <dir> [args...]: the hook invocation, from dir, capturing out/err/rc for the checks.
run_in() {
  d=$1; shift
  so=$(cd "$d" && printf '{"session_id":"s1","hook_event_name":"SessionStart"}' |
    CLAUDE_CODE_REMOTE=true CLAUDE_PROJECT_DIR="$d" bash "$GATE" --session-start "$@" 2>"$t/se"); rc=$?
}
has() { grep -qF -- "$1" <<<"$so"; }
not_has() { ! grep -qF -- "$1" <<<"$so"; }
check() { if eval "$2"; then ok "$1"; else bad "$1"; fi; }

# --- R1: a launched test run's detached VM session (bin/cloud-launch seeds --ref SHA): the base ref
# --- resolves, the session passes where implementation would stop (week 80 under the 75 wind-down).
newmeter stop 80 75
newclone r1
bs=$(git -C "$CLONE" rev-parse --short=10 HEAD)
basepush
git -C "$CLONE" checkout -q --detach HEAD
run_in "$CLONE"
check "R1: exit 0" '[ $rc -eq 0 ]'
check "R1: the resolution note names the base ref" 'has "cloud-gate: session-start: cloud-test run (refs/heads/cloud-test/base-$bs on origin): judged --class test-only"'
check "R1: judged test-only and passed (verdict stop, week 80 under gate 75 would stop implementation)" \
  'has "cloud-gate: go week=80% stop 98%, test-only" && not_has "USAGE GATE STOP"'

# --- R2: the same, at the week hard stop: the note still prints, then the stop and its instruction
newmeter stop 98 75
newclone r2
basepush
run_in "$CLONE"
check "R2: hook exit 0 even on a stop" '[ $rc -eq 0 ]'
check "R2: the resolution note prints before the stop" 'has "cloud-gate: session-start: cloud-test run (refs/heads/cloud-test/base-$bs on origin): judged --class test-only"'
check "R2: the note is the first line of the hook's output" '[ "${so%%$'"'"'\n'"'"'*}" = "cloud-gate: session-start: cloud-test run (refs/heads/cloud-test/base-$bs on origin): judged --class test-only" ]'
check "R2: the test-only stop at week 98" 'has "cloud-gate: stop: week=98% stop 98%, test-only"'
check "R2: the USAGE GATE STOP instruction to start no work" 'has "USAGE GATE STOP" && has "Do not start the task"'

# --- R3: an ordinary branch, no base ref: no note, implementation judging
newmeter stop 80 75
newclone r3
git -C "$CLONE" checkout -q -b feature/x
run_in "$CLONE"
check "R3: exit 0, no resolution note" '[ $rc -eq 0 ] && not_has "session-start:"'
check "R3: judged implementation (published verdict stop at week 80)" \
  'has "cloud-gate: stop: the published verdict was stop (week=80% gate 75%" && not_has "test-only" && has "USAGE GATE STOP"'

# --- R4: a detached HEAD with no base ref: no note, implementation judging
newmeter stop 80 75
newclone r4
git -C "$CLONE" checkout -q --detach HEAD
run_in "$CLONE"
check "R4: exit 0, no resolution note on a plain detached head" '[ $rc -eq 0 ] && not_has "session-start:"'
check "R4: judged implementation" 'has "cloud-gate: stop: the published verdict was stop (week=80% gate 75%" && not_has "test-only"'

# --- R5: a failed lookup (origin does not exist): no note, fail closed to implementation
newmeter stop 80 75
newclone r5
git -C "$CLONE" remote set-url origin "$t/gone.git"
run_in "$CLONE"
check "R5: exit 0, no resolution note when the lookup fails" '[ $rc -eq 0 ] && not_has "session-start:"'
check "R5: the gate's own fetch fails and it stops without a reading" 'has "cloud-gate: stop: no usage reading" && not_has "judged --class"'

# --- R6: not a git checkout at all (rev-parse fails): no note; the gate's no-reading stop; exit 0
mkdir -p "$t/plain"
run_in "$t/plain"
check "R6: exit 0 outside a git repo" '[ $rc -eq 0 ] && not_has "session-start:"'
check "R6: the gate stops on its missing reading (pinned line)" 'has "cloud-gate: stop: no usage reading (git fetch origin usage-meter failed: fatal: not a git repository"'

# --- R7: an explicit --class wins untouched, even implementation with the base ref present
newmeter stop 80 75
newclone r7
basepush
run_in "$CLONE" --class implementation
check "R7: exit 0, no resolution note with an explicit --class" '[ $rc -eq 0 ] && not_has "session-start:"'
check "R7: judged implementation despite the base ref" 'has "cloud-gate: stop: the published verdict was stop (week=80% gate 75%" && not_has "test-only"'

# --- R8: the branch-name signal, no network at all: cloud-test/* branch on the clone resolves
newmeter stop 80 75
newclone r8
git -C "$CLONE" checkout -q -b cloud-test/probe-run
run_in "$CLONE"
check "R8: exit 0 with the branch-shape note" '[ $rc -eq 0 ] && has "cloud-gate: session-start: cloud-test/* branch cloud-test/probe-run: judged --class test-only"'
check "R8: judged test-only and passed" 'has "cloud-gate: go week=80% stop 98%, test-only" && not_has "USAGE GATE STOP"'

# --- R9: the documented edge — a session on main whose sha10 still carries a base ref (a test-pushed
# --- commit that never merged keeps its ref until prune; rare in a rebase-merge repo, self-healing at
# --- prune, and the mild direction: judged by the week hard stop until then)
newmeter stop 80 75
newclone r9
bs=$(git -C "$CLONE" rev-parse --short=10 HEAD)
basepush
run_in "$CLONE"
check "R9: exit 0, the ref note on a main checkout" '[ $rc -eq 0 ] && has "cloud-gate: session-start: cloud-test run (refs/heads/cloud-test/base-$bs on origin): judged --class test-only"'
check "R9: judged test-only (the accepted edge)" 'has "cloud-gate: go week=80% stop 98%, test-only"'

# --- R10: regression, off the VM the hook does nothing at all
so=$(printf '{"session_id":"s1","hook_event_name":"SessionStart"}' | env -u CLAUDE_CODE_REMOTE bash "$GATE" --session-start 2>&1); rc=$?
check "R10: CLAUDE_CODE_REMOTE unset: exit 0, no output" '[ $rc -eq 0 ] && [ -z "$so" ]'

# --- R11: regression, a continuing session is not judged
so=$(printf '{"session_id":"s1","hook_event_name":"SessionStart","source":"compact"}' | CLAUDE_CODE_REMOTE=true bash "$GATE" --session-start 2>&1); rc=$?
check "R11: source compact: exit 0, no output" '[ $rc -eq 0 ] && [ -z "$so" ]'

# --- R12: the age tiers still apply to a resolved test-only session: a 40 min reading warns and passes
newmeter stop 80 75 2400
newclone r12
basepush
run_in "$CLONE"
check "R12: exit 0 on the stale-but-under-stop test-only reading" '[ $rc -eq 0 ] && has "cloud-gate: session-start: cloud-test run (refs/heads/cloud-test/base-$bs on origin): judged --class test-only"'
check "R12: the stale warning and the (stale) go" 'has "warning: meter stale since" && has "cloud-gate: go (stale) week=80% stop 98%, test-only"'

# The real VM call shape: --session-start with no --file (an empty args array under set -u) through
# git. The label names the argument shape, not the class: the class depends on the checkout's refs,
# the argument parsing does not.
out=$(cd "$t/vm" && CLAUDE_CODE_REMOTE=true "$GATE" --session-start </dev/null 2>&1); rc=$?
[ $rc = 0 ] && grep -q "cloud-gate: go week=46%" <<<"$out" && ! grep -q "USAGE GATE STOP" <<<"$out" \
  && ok "--session-start with empty args under set -u passes a go through git" || bad "session-start empty args (rc $rc: $out)"
# --session-start: silent off the VM, an instruction on stop on the VM, exit 0 either way. stdin is
# /dev/null everywhere: the hook reads stdin when it isn't a tty, and a held-open runner stdin would
# stall these cases (or swallow the runner's input).
reading stop 60 >"$j"
out=$(env -u CLAUDE_CODE_REMOTE "$GATE" --session-start --file "$j" </dev/null 2>&1); rc=$?
[ $rc = 0 ] && [ -z "$out" ] && ok "--session-start is silent without CLAUDE_CODE_REMOTE" || bad "session-start local (rc $rc: $out)"
out=$(CLAUDE_CODE_REMOTE=true "$GATE" --session-start --class implementation --file "$j" </dev/null 2>&1); rc=$?
[ $rc = 0 ] && grep -q "USAGE GATE STOP" <<<"$out" && ok "--session-start on the VM tells a stopped session not to start" || bad "session-start remote stop (rc $rc: $out)"
reading go 60 >"$j"
out=$(CLAUDE_CODE_REMOTE=true "$GATE" --session-start --class implementation --file "$j" </dev/null 2>&1); rc=$?
[ $rc = 0 ] && grep -q "cloud-gate: go" <<<"$out" && ! grep -q "USAGE GATE STOP" <<<"$out" && ok "--session-start on the VM passes a go quietly" || bad "session-start remote go (rc $rc: $out)"
out=$(CLAUDE_CODE_REMOTE=true CLOUD_GATE_WARN_S=x "$GATE" --session-start --class implementation --file "$j" </dev/null 2>&1); rc=$?
[ $rc = 0 ] && grep -q "USAGE GATE STOP" <<<"$out" && ok "--session-start exits 0 and stops the session on a bad setting" || bad "session-start bad env (rc $rc: $out)"
cp "$GATE" "$t/cg-noexec" && chmod 644 "$t/cg-noexec"
out=$(CLAUDE_CODE_REMOTE=true bash "$t/cg-noexec" --session-start --class implementation --file "$j" </dev/null 2>&1); rc=$?
[ $rc = 0 ] && grep -q "cloud-gate: go" <<<"$out" && ! grep -q "USAGE GATE STOP" <<<"$out" \
  && ok "--session-start works from a copy without the exec bit (the hook runs bash FILE)" || bad "session-start noexec (rc $rc: $out)"
# The continuing-session skip: compact and resume are continuing units and judge nothing; clear and a
# missing source are not (a clear starts a new unit) — judged against the stop reading, they instruct.
reading stop 60 >"$j"
out=$(printf '{"source":"compact"}' | CLAUDE_CODE_REMOTE=true "$GATE" --session-start --file "$j" 2>&1); rc=$?
[ $rc = 0 ] && [ -z "$out" ] && ok "session-start compact skips the judgment (silent)" || bad "compact skip (rc $rc: $out)"
out=$(printf '{"source":"resume"}' | CLAUDE_CODE_REMOTE=true "$GATE" --session-start --file "$j" 2>&1); rc=$?
[ $rc = 0 ] && [ -z "$out" ] && ok "session-start resume skips the judgment (silent)" || bad "resume skip (rc $rc: $out)"
out=$(printf '{"source":"clear"}' | CLAUDE_CODE_REMOTE=true "$GATE" --session-start --class implementation --file "$j" 2>&1); rc=$?
grep -q "USAGE GATE STOP" <<<"$out" && ok "session-start clear is judged (a clear starts a new unit)" || bad "clear judged (rc $rc: $out)"
out=$(printf '{}' | CLAUDE_CODE_REMOTE=true "$GATE" --session-start --class implementation --file "$j" 2>&1); rc=$?
grep -q "USAGE GATE STOP" <<<"$out" && ok "session-start with no source is judged" || bad "no-source judged (rc $rc: $out)"

# The hook line itself, read from settings.json: no process and no output off the VM, exit 0 on the VM even
# when the script is missing (an older checkout), and a STOP on the VM with no reading.
hookcmd=$(python3 -I -c '
import json, sys
for group in json.load(open(sys.argv[1]))["hooks"]["SessionStart"]:
    for h in group["hooks"]:
        if "cloud-gate" in h["command"]:
            print(h["command"])
' "$SETTINGS")
[ -n "$hookcmd" ] && ok "settings.json has a SessionStart cloud-gate hook" || bad "no SessionStart cloud-gate hook in settings.json"
# Off the VM, against a project whose gate is a canary: the line's own CLAUDE_CODE_REMOTE check must stop it
# before any script starts (the gate's internal check would hide a missing one, so it isn't the real gate).
mkdir -p "$t/canary/.claude/hooks" && printf '#!/bin/bash\necho spawned\nexit 1\n' >"$t/canary/.claude/hooks/cloud-gate.sh"
out=$(cd / && env -u CLAUDE_CODE_REMOTE CLAUDE_PROJECT_DIR=$t/canary bash -c "$hookcmd" 2>&1); rc=$?
[ $rc = 0 ] && [ -z "$out" ] && ok "the hook line starts no script off the VM" || bad "hook line local (rc $rc: $out)"
out=$(cd / && CLAUDE_CODE_REMOTE=true CLAUDE_PROJECT_DIR=$t/nowhere bash -c "$hookcmd" 2>&1); rc=$?
[ $rc = 0 ] && [ -z "$out" ] && ok "the hook line exits 0 on the VM when the project dir is missing" || bad "hook line bad cd (rc $rc: $out)"
mkdir -p "$t/nogate"
out=$(cd / && CLAUDE_CODE_REMOTE=true CLAUDE_PROJECT_DIR=$t/nogate bash -c "$hookcmd" 2>&1); rc=$?
[ $rc = 0 ] && [ -z "$out" ] && ok "the hook line exits 0 silently on the VM when cloud-gate.sh is missing" || bad "hook line missing gate (rc $rc: $out)"
mkdir -p "$t/proj/.claude/hooks" && cp "$GATE" "$t/proj/.claude/hooks/" && git init -q "$t/proj" && git -C "$t/proj" remote add origin "$t/none.git"
out=$(cd / && CLAUDE_CODE_REMOTE=true CLAUDE_PROJECT_DIR=$t/proj bash -c "$hookcmd" 2>&1); rc=$?
[ $rc = 0 ] && grep -q "USAGE GATE STOP" <<<"$out" && ok "the hook line stops a VM session with no reading (from any cwd)" || bad "hook line VM (rc $rc: $out)"

[ $fail = 0 ] && echo "cloud-gate.probe: all passed" || echo "cloud-gate.probe: FAILURES"
exit $fail
