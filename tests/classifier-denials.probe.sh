#!/usr/bin/env bash
# Hermetic probe for plugins/seyag/bin/classifier-denials: synthetic transcripts only, HOME and
# CLAUDE_PROJECTS_DIR pointed at tmp dirs. Pins the A/B split, the quoted-text exclusion, the --since
# cutoff, and the project-name prefix strip derived from $HOME (not a hard-coded home path).
# Usage: tests/classifier-denials.probe.sh   (from anywhere)
set -uo pipefail
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=tests/deep-line-row.sh
. "$REPO/tests/deep-line-row.sh" || { echo "FAIL: cannot source tests/deep-line-row.sh"; exit 1; }
B="$REPO/plugins/seyag/bin/classifier-denials"
[ -x "$B" ] || { echo "FAIL: $B is not executable (chmod +x it)"; exit 1; }
export SYG_CONFIG=0
unset CLAUDE_PROJECTS_DIR CLAUDE_CONFIG_DIR
fail=0
ok()  { echo "ok:   $1"; }
bad() { echo "FAIL: $1"; fail=1; }

tmp=$(mktemp -d "${TMPDIR:-/tmp}/classifier-denials-probe.XXXXXX"); trap 'rm -rf "$tmp"' EXIT
fakehome="$tmp/home"; mkdir -p "$fakehome"
proj="$tmp/projects"
hs=$(printf '%s' "$fakehome" | sed 's/[^A-Za-z0-9]/-/g')   # the slug Claude Code gives the home dir
mkdir -p "$proj/${hs}-Projects-alpha"
now=$(date -u +%Y-%m-%dT%H:%M:%S.000Z)
mk() { printf '{"type":"user","toolDenialKind":"automode-blocked","timestamp":"%s","message":{"content":[{"type":"tool_result","content":"Permission for this action was denied by the Claude Code auto mode classifier. Reason: %s. If you have other tasks that dont depend on this action, continue."}]}}\n' "$now" "$1"; }
f="$proj/${hs}-Projects-alpha/aaaaaaaa1111.jsonl"
{ mk "[Git Destructive]"; mk "[PII Data Handling]"; mk "Stage 2 classifier error - blocking based on stage 1 assessment (usually transient)"; mk "No reason provided"; } > "$f"
# the dominant real-world infra shape: "<model> is temporarily unavailable (timed out), so auto mode cannot determine ..."
printf '{"type":"user","toolDenialKind":"automode-unavailable","timestamp":"%s","message":{"content":[{"type":"tool_result","content":"vendor/model-x:nitro is temporarily unavailable (timed out), so auto mode cannot determine the safety of Bash right now. Wait a moment."}]}}\n' "$now" >> "$f"
printf '{"type":"user","timestamp":"%s","message":{"content":[{"type":"tool_result","content":"quoted: so auto mode cannot determine the safety of Bash; denied by the Claude Code auto mode classifier. Reason: [Git Destructive]. If you have other tasks"}]}}\n' "$now" >> "$f"

out=$(HOME="$fakehome" CLAUDE_PROJECTS_DIR="$proj" "$B" --since 1 2>&1)
chk() { if grep -q -- "$1" <<< "$out"; then ok "$2"; else bad "$2: missing [$1] in: $out"; fi; }
chk "A(policy)=2 B(infra)=3" "totals split A=2 B=3 (quoted text not counted)"
chk "^  alpha  *A=2 .*B=3" "project name has the home slug and Projects- prefix stripped"

old=$(HOME="$fakehome" CLAUDE_PROJECTS_DIR="$proj" "$B" --since 0.0000001 2>&1)
grep -q "A(policy)=0 B(infra)=0" <<< "$old" && ok "--since cutoff applied" || bad "cutoff not applied: $old"

# The strip comes from $HOME: a bare home-slug prefix (no Projects-) is stripped too, a
# different home's slug is left alone, and the literal slug of an unrelated home is not special.
mkdir -p "$proj/${hs}-gamma" "$proj/-home-other-Projects-delta"
mk "[Git Destructive]" > "$proj/${hs}-gamma/bbbbbbbb2222.jsonl"
mk "[Git Destructive]" > "$proj/-home-other-Projects-delta/cccccccc3333.jsonl"
out=$(HOME="$fakehome" CLAUDE_PROJECTS_DIR="$proj" "$B" --since 1 2>&1)
chk "^  gamma  *A=1" "bare home-slug prefix stripped"
chk "^  -home-other-Projects-delta  *A=1" "another home's slug is not stripped"

# --detail lists B-class events with the stripped project name.
out=$(HOME="$fakehome" CLAUDE_PROJECTS_DIR="$proj" "$B" --since 1 --detail 2>&1)
chk "^  B .* alpha aaaaaaaa " "--detail lists B events under the stripped name"

# Without CLAUDE_PROJECTS_DIR the root is CLAUDE_CONFIG_DIR/projects; with both set CLAUDE_PROJECTS_DIR wins.
mkdir -p "$tmp/cfg" "$tmp/emptycfg/projects"; ln -s "$proj" "$tmp/cfg/projects"
out=$(HOME="$fakehome" CLAUDE_CONFIG_DIR="$tmp/cfg" "$B" --since 1 2>&1)
chk "A(policy)=4 B(infra)=3" "default root is CLAUDE_CONFIG_DIR/projects"
out=$(HOME="$fakehome" CLAUDE_CONFIG_DIR="$tmp/emptycfg" CLAUDE_PROJECTS_DIR="$proj" "$B" --since 1 2>&1)
chk "A(policy)=4 B(infra)=3" "CLAUDE_PROJECTS_DIR wins over CLAUDE_CONFIG_DIR"

# The prefix strip is anchored to the start of the folder name: a slug in the middle stays.
mkdir -p "$proj/zz${hs}-Projects-mid"; mk "[Git Destructive]" > "$proj/zz${hs}-Projects-mid/dddddddd4444.jsonl"
out=$(HOME="$fakehome" CLAUDE_PROJECTS_DIR="$proj" "$B" --since 1 2>&1)
chk "^  zz-" "a home slug in the middle of a folder name is kept"

# The projects root is a literal path: glob characters in its name ([x]) don't change which folders are read.
mkdir -p "$tmp/pro[x]jects/${hs}-Projects-xray"; mk "[Git Destructive]" > "$tmp/pro[x]jects/${hs}-Projects-xray/eeeeeeee5555.jsonl"
out=$(HOME="$fakehome" CLAUDE_PROJECTS_DIR="$tmp/pro[x]jects" "$B" --since 1 2>&1)
chk "A(policy)=1 B(infra)=0" "a projects root with [] in its name is read"

# A line that parses to a JSON string (not an object) and quotes the needle is skipped: no traceback, the real denial still counts.
mkdir -p "$tmp/bare/${hs}-Projects-echo"
{ printf '%s\n' '"denied by the Claude Code auto mode classifier. Reason: [Git Destructive]. If you have other tasks"'; mk "[Git Destructive]"; } > "$tmp/bare/${hs}-Projects-echo/ffffffff6666.jsonl"
out=$(HOME="$fakehome" CLAUDE_PROJECTS_DIR="$tmp/bare" "$B" --since 1 2>&1); rc=$?
[ "$rc" = 0 ] && grep -q "A(policy)=1 B(infra)=0" <<< "$out" && ! grep -q Traceback <<< "$out" \
  && ok "a bare JSON string quoting the needle is skipped; the real denial counts" || bad "bare string line: rc $rc, $out"

# A non-string timestamp can't be placed in time: that line is skipped, no traceback, and the real denial still counts.
mkdir -p "$tmp/numts/${hs}-Projects-foxtrot"
{ printf '%s\n' '{"type":"user","toolDenialKind":"automode-blocked","timestamp":12345,"message":{"content":[{"type":"tool_result","content":"Permission for this action was denied by the Claude Code auto mode classifier. Reason: [Git Destructive]. If you have other tasks"}]}}'; mk "[Git Destructive]"; } > "$tmp/numts/${hs}-Projects-foxtrot/gggggggg7777.jsonl"
out=$(HOME="$fakehome" CLAUDE_PROJECTS_DIR="$tmp/numts" "$B" --since 1 2>&1); rc=$?
[ "$rc" = 0 ] && grep -q "A(policy)=1 B(infra)=0" <<< "$out" && ! grep -q Traceback <<< "$out" \
  && ok "a non-string timestamp skips that line; the real denial counts" || bad "numeric timestamp: rc $rc, $out"

# Usage errors exit 2 with a message and the usage line, never a traceback or a silent ignore.
for args in "--since" "--since abc" "--since nan" "--bogus" "--detail extra"; do
  out=$(HOME="$fakehome" CLAUDE_PROJECTS_DIR="$proj" "$B" $args 2>&1 >/dev/null); rc=$?
  [ "$rc" = 2 ] && grep -q "^classifier-denials: " <<< "$out" && grep -q "^usage: classifier-denials" <<< "$out" && ! grep -q Traceback <<< "$out" \
    && ok "usage error exits 2: $args" || bad "usage error for '$args': rc $rc, $out"
done

# A line nested too deep (RecursionError, not ValueError) is skipped like a broken line; the denials
# either side still count. The stack is pinned: how deep is too deep follows the stack size.
deep=$(deep_json)
dproj="$tmp/deep-projects"; mkdir -p "$dproj/${hs}-Projects-deepdemo"
df="$dproj/${hs}-Projects-deepdemo/dddddddd4444.jsonl"
mk "[Git Destructive]" > "$df"
printf '{"type":"user","toolDenialKind":"automode-blocked","timestamp":"%s","message":{"content":[{"type":"tool_result","content":"Permission for this action was denied by the Claude Code auto mode classifier. Reason: [Deep Row]. If you have other tasks that dont depend on this action, continue."}]},"x":%s}\n' "$now" "$deep" >> "$df"
mk "[PII Data Handling]" >> "$df"
out=$( (ulimit -Ss 8192; HOME="$fakehome" CLAUDE_PROJECTS_DIR="$dproj" "$B" --since 1 2>&1) ); rc=$?
[ $rc = 0 ] && ! grep -q Traceback <<< "$out" && grep -q "A(policy)=2 " <<< "$out" \
  && ok "a denial line nested too deep is skipped; the denials either side still count" \
  || bad "deep denial line (rc $rc): $out"

exit $fail
