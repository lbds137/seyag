#!/usr/bin/env bash
# Hermetic probe for plugins/seyag/bin/brief-fields: the two tracked fixtures plus specs written
# with printf into a mktemp dir. Covers the valid summary and --json round trip, each missing and
# empty field, block errors (none, two, unclosed), schema and line errors, allowed_paths and
# allowlist checks, unfilled <...> placeholders in each list (and placeholder commands under
# --allowlist), case-insensitive `.git` and `.` path segments (also under a Turkish locale, and
# the NTFS and HFS+ names that resolve to `.git`),
# duplicates in every list, all-problems reporting, the --json invalid contract (nothing on
# stdout) and usage exits.
# Usage: tests/brief-fields.probe.sh   (from anywhere)

set -uo pipefail
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BF="$REPO/plugins/seyag/bin/brief-fields"
FIX="$REPO/tests/fixtures/brief-fields"
[ -x "$BF" ] || { echo "FAIL: $BF is not executable (chmod +x it)"; exit 1; }
command -v jq >/dev/null 2>&1 || { echo "FAIL: jq is required"; exit 1; }

tmp=$(mktemp -d "${TMPDIR:-/tmp}/brief-fields-probe.XXXXXX")
trap 'rm -rf "$tmp"' EXIT
cd "$tmp" || exit 1

fail=0
ok() { echo "ok: $1"; }
bad() {
  fail=$((fail + 1)); echo "FAIL: $1"
  if [ -s err ]; then sed 's/^/      last run stderr: /' err; fi
}

mkdir -p "$tmp/home"
unset SYG_CONFIG
export XDG_CONFIG_HOME="$tmp/xdg-config" HOME="$tmp/home" CLAUDE_PROJECT_DIR="$tmp/no-project"

run() {
  timeout 10 "$@" > out 2> err
  rc=$?
}

# A block body (printf format string) wrapped in the fence lines.
mkspec() {
  local name=$1 body=$2
  printf '# Unit\n\n~~~brief-fields\n' > "$name"
  printf "$body" >> "$name"
  printf '~~~\n' >> "$name"
}
GOOD='schema: 1\nallowed_paths:\n- a/b.sh\nproof_commands:\n- bash t.sh\nred_rows:\n- row one\n'

# 1. valid fixture
run "$BF" "$FIX/valid.md"
if [ "$rc" = 0 ] && [ "$(cat out)" = "brief-fields: ok (3 paths, 2 proof commands, 2 red rows)" ] && [ ! -s err ]; then
  ok "valid fixture: exit 0 and the ok summary line"
else
  bad "valid fixture: exit 0 and the ok summary line (rc=$rc out=$(cat out))"
fi

# 2. valid fixture --json round trip
run "$BF" --json "$FIX/valid.md"
rc2=$rc
q=$(printf '\047')
c2="echo ${q}it${q}\"${q}\"${q}s \`fine\` \\ done${q}"
p3="lib/odd\`name.txt"
r1="ok:   greeting flag: prints \"hello\" for a \`name\` argument"
if [ "$rc2" = 0 ] && [ "$(wc -l < out)" = 1 ] && jq -e . out >/dev/null 2>&1 \
  && jq -e --arg c2 "$c2" --arg p3 "$p3" --arg r1 "$r1" '.schema == 1
    and .allowed_paths == ["src/demo tool.sh", "docs/notes with \"quotes\".md", $p3]
    and .proof_commands == ["bash tests/demo.probe.sh --verbose \"two words\"", $c2]
    and .red_rows == [$r1, "PASS  exit code is 0 when the flag is absent"]
    and (keys == ["allowed_paths", "proof_commands", "red_rows", "schema"])' out >/dev/null 2>&1; then
  ok "valid fixture --json: parses with jq and round-trips every item"
else
  bad "valid fixture --json: parses with jq and round-trips every item (rc=$rc2 out=$(cat out))"
fi

# 3-5. missing fields
mkspec m_paths 'schema: 1\nproof_commands:\n- bash t.sh\nred_rows:\n- row one\n'
run "$BF" m_paths
if [ "$rc" = 1 ] && grep -qxF "brief-fields: m_paths: missing field: allowed_paths" err; then
  ok "missing allowed_paths: exit 1 naming the field"
else
  bad "missing allowed_paths: exit 1 naming the field (rc=$rc)"
fi

mkspec m_cmds 'schema: 1\nallowed_paths:\n- a/b.sh\nred_rows:\n- row one\n'
run "$BF" m_cmds
if [ "$rc" = 1 ] && grep -qxF "brief-fields: m_cmds: missing field: proof_commands" err; then
  ok "missing proof_commands: exit 1 naming the field"
else
  bad "missing proof_commands: exit 1 naming the field (rc=$rc)"
fi

run "$BF" "$FIX/invalid-missing-red-rows.md"
if [ "$rc" = 1 ] && grep -qxF "brief-fields: $FIX/invalid-missing-red-rows.md: missing field: red_rows" err; then
  ok "missing red_rows: exit 1 naming the field"
else
  bad "missing red_rows: exit 1 naming the field (rc=$rc)"
fi

# 6. empty list
mkspec empty 'schema: 1\nallowed_paths:\nproof_commands:\n- bash t.sh\nred_rows:\n- row one\n'
run "$BF" empty
if [ "$rc" = 1 ] && grep -qxF "brief-fields: empty: empty field: allowed_paths" err; then
  ok "empty list: exit 1 naming empty field"
else
  bad "empty list: exit 1 naming empty field (rc=$rc)"
fi

# 7-9. block errors
printf '# Unit\n\nno block here\n' > noblock
run "$BF" noblock
if [ "$rc" = 1 ] && grep -qxF "brief-fields: noblock: no ~~~brief-fields block" err; then
  ok "no block: exit 1"
else
  bad "no block: exit 1 (rc=$rc)"
fi

mkspec one "$GOOD"
cat one one > two
run "$BF" two
if [ "$rc" = 1 ] && grep -qxF "brief-fields: two: more than one ~~~brief-fields block" err; then
  ok "two blocks: exit 1"
else
  bad "two blocks: exit 1 (rc=$rc)"
fi

printf '~~~brief-fields\nschema: 1\nallowed_paths:\n- a\nproof_commands:\n- b\nred_rows:\n- c\n' > unclosed
run "$BF" unclosed
if [ "$rc" = 1 ] && grep -qxF "brief-fields: unclosed: unclosed ~~~brief-fields block" err; then
  ok "unclosed block: exit 1"
else
  bad "unclosed block: exit 1 (rc=$rc)"
fi

# 10. unsupported schema
mkspec schema2 'schema: 2\nallowed_paths:\n- a\nproof_commands:\n- b\nred_rows:\n- c\n'
run "$BF" schema2
if [ "$rc" = 1 ] && grep -qxF "brief-fields: schema2: unsupported schema: 2" err; then
  ok "unsupported schema: exit 1"
else
  bad "unsupported schema: exit 1 (rc=$rc)"
fi

# 11. unrecognized line with its SPEC line number (fence is line 3, so schema 4, stray 5)
mkspec stray 'schema: 1\nwhat is this\nallowed_paths:\n- a\nproof_commands:\n- b\nred_rows:\n- c\n'
run "$BF" stray
if [ "$rc" = 1 ] && grep -qxF "brief-fields: stray: line 5: unrecognized line" err; then
  ok "unrecognized line: exit 1 with its line number"
else
  bad "unrecognized line: exit 1 with its line number (rc=$rc)"
fi

# 12. invalid paths
mkspec paths 'schema: 1\nallowed_paths:\n- ok/file.sh\n- a/../b.sh\n- /abs/file.sh\n- src/*.sh\n- ./rel.sh\n- q?.sh\n- br[x].sh\nproof_commands:\n- b\nred_rows:\n- c\n'
run "$BF" paths
if [ "$rc" = 1 ] \
  && grep -qxF "brief-fields: paths: allowed_paths: invalid path: a/../b.sh" err \
  && grep -qxF "brief-fields: paths: allowed_paths: invalid path: /abs/file.sh" err \
  && grep -qxF "brief-fields: paths: allowed_paths: invalid path: src/*.sh" err \
  && grep -qxF "brief-fields: paths: allowed_paths: invalid path: ./rel.sh" err \
  && grep -qxF "brief-fields: paths: allowed_paths: invalid path: q?.sh" err \
  && grep -qxF "brief-fields: paths: allowed_paths: invalid path: br[x].sh" err \
  && ! grep -qF "invalid path: ok/file.sh" err; then
  ok "invalid path (.., absolute, glob): exit 1 per item"
else
  bad "invalid path (.., absolute, glob): exit 1 per item (rc=$rc)"
fi

# 13. allowlist
printf '# runner allowlist\n\nbash tests/ok.probe.sh   \nmake test\n' > allow
mkspec al_good 'schema: 1\nallowed_paths:\n- a\nproof_commands:\n- bash tests/ok.probe.sh\n- make test VERBOSE=1\nred_rows:\n- c\n'
mkspec al_bad 'schema: 1\nallowed_paths:\n- a\nproof_commands:\n- bash tests/ok.probe.sh\n- make testing\n- rm -rf x\nred_rows:\n- c\n'
run "$BF" --allowlist allow al_good
rc13a=$rc
run "$BF" --allowlist allow al_bad
rc13b=$rc
if [ "$rc13a" = 0 ] && [ "$rc13b" = 1 ] \
  && grep -qxF "brief-fields: al_bad: proof_commands: not on the allowlist: make testing" err \
  && grep -qxF "brief-fields: al_bad: proof_commands: not on the allowlist: rm -rf x" err \
  && ! grep -qF "allowlist: bash tests/ok.probe.sh" err; then
  ok "allowlist: listed command and listed prefix pass, unlisted command fails"
else
  bad "allowlist: listed command and listed prefix pass, unlisted command fails (good=$rc13a bad=$rc13b)"
fi

mkspec al_chain 'schema: 1\nallowed_paths:\n- a\nproof_commands:\n- make test; rm -rf x\nred_rows:\n- c\n'
run "$BF" --allowlist allow al_chain
rc13c=$rc
if [ "$rc13c" = 1 ] \
  && grep -qxF "brief-fields: al_chain: proof_commands: shell control character not allowed under --allowlist: make test; rm -rf x" err; then
  ok "allowlist: a chained command (make test; rm -rf x) is rejected"
else
  bad "allowlist: a chained command (make test; rm -rf x) is rejected (rc=$rc13c)"
fi

mkspec al_meta 'schema: 1\nallowed_paths:\n- a\nproof_commands:\n- make test | cat\n- make test && true\n- make test `id`\n- make test $(id)\n- make test > f\n- make test < f\nred_rows:\n- c\n'
run "$BF" --allowlist allow al_meta
n13=$(grep -c "shell control character not allowed under --allowlist" err)
run "$BF" al_meta
if [ "$n13" = 6 ] && [ "$rc" = 0 ]; then
  ok "allowlist: pipe, &&, backtick, \$( and redirection each rejected"
else
  bad "allowlist: pipe, &&, backtick, \$( and redirection each rejected (rejections=$n13, no-allowlist rc=$rc)"
fi

# 14. duplicate red_row label
mkspec dup 'schema: 1\nallowed_paths:\n- a\nproof_commands:\n- b\nred_rows:\n- same label\n- other\n- same label\n'
run "$BF" dup
if [ "$rc" = 1 ] && grep -qxF "brief-fields: dup: red_rows: duplicate label: same label" err; then
  ok "duplicate red_row label: exit 1 naming the label"
else
  bad "duplicate red_row label: exit 1 naming the label (rc=$rc)"
fi

# 14b. red_rows items are verbatim: spacing kept, whitespace-only rejected
mkspec sp 'schema: 1\nallowed_paths:\n- a\nproof_commands:\n- b\nred_rows:\n-  ok:   a  b  \n'
run "$BF" --json sp
if [ "$rc" = 0 ] && jq -e '.red_rows == [" ok:   a  b  "]' out >/dev/null 2>&1; then
  ok "red_rows: internal multi-space spacing survives --json byte-for-byte"
else
  bad "red_rows: internal multi-space spacing survives --json byte-for-byte (rc=$rc out=$(cat out))"
fi

mkspec trail 'schema: 1\nallowed_paths:\n- a\nproof_commands:\n- b\nred_rows:\n- same line\n- same line \n'
run "$BF" --json trail
if [ "$rc" = 0 ] && jq -e '.red_rows == ["same line", "same line "]' out >/dev/null 2>&1; then
  ok "red_rows: a trailing space is kept, so two lines differing only by it are not duplicates"
else
  bad "red_rows: a trailing space is kept, so two lines differing only by it are not duplicates (rc=$rc out=$(cat out))"
fi

mkspec wsonly 'schema: 1\nallowed_paths:\n- a\nproof_commands:\n- b\nred_rows:\n- c\n-    \n'
run "$BF" wsonly
if [ "$rc" = 1 ] && grep -qxF "brief-fields: wsonly: line 11: empty item" err; then
  ok "red_rows: whitespace-only item: exit 1"
else
  bad "red_rows: whitespace-only item: exit 1 (rc=$rc)"
fi

printf '# Unit\n\n~~~brief-fields\nschema: 1\nallowed_paths:\n- a\nproof_commands:\n- b\nred_rows:\n- ok: c\r\n~~~\n' > crlf
run "$BF" crlf
if [ "$rc" = 1 ] && grep -qxF "brief-fields: crlf: line 10: red_rows item has a control character (CRLF file?)" err; then
  ok "red_rows: an item ending in CR: exit 1 naming the control character"
else
  bad "red_rows: an item ending in CR: exit 1 naming the control character (rc=$rc)"
fi

# 15. all problems reported
mkspec two_missing 'schema: 1\nallowed_paths:\n- a\n'
run "$BF" two_missing
if [ "$rc" = 1 ] \
  && grep -qxF "brief-fields: two_missing: missing field: proof_commands" err \
  && grep -qxF "brief-fields: two_missing: missing field: red_rows" err; then
  ok "all problems reported: a block missing two fields names both"
else
  bad "all problems reported: a block missing two fields names both (rc=$rc)"
fi

# 16. --json on an invalid brief
run "$BF" --json "$FIX/invalid-missing-red-rows.md"
if [ "$rc" = 1 ] && [ ! -s out ] && [ -s err ]; then
  ok "--json on an invalid brief: nothing on stdout"
else
  bad "--json on an invalid brief: nothing on stdout (rc=$rc out=$(cat out))"
fi

# 17. usage
run "$BF"
rc17a=$rc
run "$BF" --bogus "$FIX/valid.md"
rc17b=$rc
run "$BF" "$tmp/no-such-file"
rc17c=$rc
run "$BF" --allowlist "$tmp/no-such-allow" "$FIX/valid.md"
rc17d=$rc
if [ "$rc17a" = 2 ] && [ "$rc17b" = 2 ] && [ "$rc17c" = 2 ] && [ "$rc17d" = 2 ]; then
  ok "usage errors (no SPEC, unknown flag, unreadable SPEC or allowlist) exit 2"
else
  bad "usage errors (no SPEC, unknown flag, unreadable SPEC or allowlist) exit 2 (none=$rc17a flag=$rc17b spec=$rc17c allowlist=$rc17d)"
fi

run "$BF" "$FIX/valid.md" "$FIX/valid.md"
if [ "$rc" = 2 ]; then
  ok "two SPEC arguments: exit 2"
else
  bad "two SPEC arguments: exit 2 (rc=$rc)"
fi

run "$BF" --allowlist
if [ "$rc" = 2 ]; then
  ok "--allowlist with no file: exit 2"
else
  bad "--allowlist with no file: exit 2 (rc=$rc)"
fi

run "$BF" --help
if [ "$rc" = 0 ] && grep -qF "brief-fields [--json] [--allowlist FILE] SPEC" out; then
  ok "--help: exit 0 and prints usage"
else
  bad "--help: exit 0 and prints usage (rc=$rc)"
fi

# 18. structure errors
mkspec dupschema 'schema: 1\nschema: 1\nallowed_paths:\n- a\nproof_commands:\n- b\nred_rows:\n- c\n'
run "$BF" dupschema
if [ "$rc" = 1 ] && grep -qxF "brief-fields: dupschema: line 5: duplicate key: schema" err; then
  ok "duplicate schema: line: exit 1"
else
  bad "duplicate schema: line: exit 1 (rc=$rc)"
fi

mkspec dupkey 'schema: 1\nallowed_paths:\n- a\nallowed_paths:\n- a2\nproof_commands:\n- b\nred_rows:\n- c\n'
run "$BF" dupkey
if [ "$rc" = 1 ] && grep -qxF "brief-fields: dupkey: line 7: duplicate key: allowed_paths" err; then
  ok "duplicate list key: exit 1"
else
  bad "duplicate list key: exit 1 (rc=$rc)"
fi

printf '# Unit\n\n~~~brief-fields\n- x\nschema: 1\nallowed_paths:\n- a\nproof_commands:\n- b\nred_rows:\n- c\n~~~\n' > early
run "$BF" early
if [ "$rc" = 1 ] && grep -qxF "brief-fields: early: line 4: unrecognized line" err; then
  ok "item before any key: exit 1"
else
  bad "item before any key: exit 1 (rc=$rc)"
fi

# 19. item and key hygiene (fence is line 3: schema 4, allowed_paths 5, its item 6, ...)
mkspec ctl 'schema: 1\nallowed_paths:\n- a\001b\nproof_commands:\n- b\nred_rows:\n- c\n'
run "$BF" ctl
if [ "$rc" = 1 ] && grep -qxF "brief-fields: ctl: line 6: allowed_paths item has a control character (CRLF file?)" err; then
  ok "allowed_paths: a control character: exit 1"
else
  bad "allowed_paths: a control character: exit 1 (rc=$rc)"
fi

mkspec keyws 'schema: 1  \nallowed_paths: \n- a\nproof_commands:\t\n- b\nred_rows:  \n- c\n'
run "$BF" keyws
rc19a=$rc
mkspec nospace 'schema:1\nallowed_paths:\n- a\nproof_commands:\n- b\nred_rows:\n- c\n'
run "$BF" nospace
if [ "$rc19a" = 0 ] && [ "$rc" = 1 ] \
  && grep -qxF 'brief-fields: nospace: line 4: schema line must be exactly "schema: 1"' err; then
  ok "key line with trailing whitespace is accepted"
else
  bad "key line with trailing whitespace is accepted (ws=$rc19a nospace=$rc)"
fi

mkspec badpaths 'schema: 1\nallowed_paths:\n- fine/file.sh\n- dir/\n- a//b.sh\n- ~/x.sh\n- $HOME/x.sh\n- a\\b.sh\nproof_commands:\n- b\nred_rows:\n- c\n'
run "$BF" badpaths
if [ "$rc" = 1 ] \
  && grep -qxF "brief-fields: badpaths: allowed_paths: invalid path: dir/" err \
  && grep -qxF "brief-fields: badpaths: allowed_paths: invalid path: a//b.sh" err \
  && grep -qxF "brief-fields: badpaths: allowed_paths: invalid path: ~/x.sh" err \
  && grep -qxF 'brief-fields: badpaths: allowed_paths: invalid path: $HOME/x.sh' err \
  && grep -qxF 'brief-fields: badpaths: allowed_paths: invalid path: a\b.sh' err \
  && ! grep -qF "invalid path: fine/file.sh" err; then
  ok "allowed_paths: trailing slash, //, ~, \$ and backslash each rejected"
else
  bad "allowed_paths: trailing slash, //, ~, \$ and backslash each rejected (rc=$rc)"
fi

mkspec cmdcr 'schema: 1\nallowed_paths:\n- a\nproof_commands:\n- b\r\nred_rows:\n- c\n'
run "$BF" cmdcr
if [ "$rc" = 1 ] && grep -qxF "brief-fields: cmdcr: line 8: proof_commands item has a control character (CRLF file?)" err; then
  ok "proof_commands: an item ending in CR: exit 1 naming the control character"
else
  bad "proof_commands: an item ending in CR: exit 1 naming the control character (rc=$rc)"
fi

mkspec u8a 'schema: 1\nallowed_paths:\n- a\377.sh\nproof_commands:\n- b\nred_rows:\n- c\n'
mkspec u8b 'schema: 1\nallowed_paths:\n- a\nproof_commands:\n- b \300\nred_rows:\n- c\n'
mkspec u8c 'schema: 1\nallowed_paths:\n- a\nproof_commands:\n- b\nred_rows:\n- ok: \377\376\n'
run "$BF" --json u8a
rc18a=$rc
run "$BF" u8b
rc18b=$rc
grep -qxF "brief-fields: u8b: line 8: proof_commands item is not valid UTF-8" err && u8b_ok=1 || u8b_ok=0
run "$BF" --json u8c
if [ "$rc18a" = 1 ] && [ "$rc18b" = 1 ] && [ "$u8b_ok" = 1 ] && [ "$rc" = 1 ] && [ ! -s out ] \
  && grep -qxF "brief-fields: u8c: line 10: red_rows item is not valid UTF-8" err; then
  ok "non-UTF-8 item: exit 1"
else
  bad "non-UTF-8 item: exit 1 (a=$rc18a b=$rc18b b_msg=$u8b_ok c=$rc)"
fi

# 20. unfilled placeholders, .git and . segments, duplicates
mkspec ph 'schema: 1\nallowed_paths:\n- <repo-relative file>\nproof_commands:\n-   <command>  \nred_rows:\n- <full pass line>\n'
run "$BF" ph
if [ "$rc" = 1 ] \
  && grep -qxF "brief-fields: ph: allowed_paths: unfilled template placeholder: <repo-relative file>" err \
  && grep -qxF "brief-fields: ph: proof_commands: unfilled template placeholder: <command>" err \
  && grep -qxF "brief-fields: ph: red_rows: unfilled template placeholder: <full pass line>" err \
  && ! grep -q 'empty field' err; then
  ok "placeholders: an unfilled template item in each list is rejected"
else
  bad "placeholders: an unfilled template item in each list is rejected (rc=$rc)"
fi

mkspec gitseg 'schema: 1\nallowed_paths:\n- .git/config\n- a/.git/x\n- a/./b\n- .\nproof_commands:\n- b\nred_rows:\n- c\n'
mkspec gitok 'schema: 1\nallowed_paths:\n- .gitignore\n- a/.github/x\n- .git-blame-ignore-revs\nproof_commands:\n- b\nred_rows:\n- c\n'
run "$BF" gitseg
rc_gs=$rc
n_gs=$(grep -c 'allowed_paths: invalid path:' err)
if [ "$rc_gs" = 1 ] && [ "$n_gs" = 4 ] \
  && grep -qxF "brief-fields: gitseg: allowed_paths: invalid path: .git/config" err \
  && grep -qxF "brief-fields: gitseg: allowed_paths: invalid path: a/.git/x" err \
  && grep -qxF "brief-fields: gitseg: allowed_paths: invalid path: a/./b" err \
  && grep -qxF "brief-fields: gitseg: allowed_paths: invalid path: ." err; then
  run "$BF" gitok
  if [ "$rc" = 0 ]; then
    ok "allowed_paths: .git and . segments rejected, .gitignore and .github kept"
  else
    bad "allowed_paths: .git and . segments rejected, .gitignore and .github kept (good spec rc=$rc)"
  fi
else
  bad "allowed_paths: .git and . segments rejected, .gitignore and .github kept (bad spec rc=$rc_gs invalid=$n_gs)"
fi

mkspec gitcase 'schema: 1\nallowed_paths:\n- .GIT/config\n- a/.Git/x\n- b/.gIt\nproof_commands:\n- b\nred_rows:\n- c\n'
mkspec gitcaseok 'schema: 1\nallowed_paths:\n- .GITHUB/x\n- a/.Gitignore\nproof_commands:\n- b\nred_rows:\n- c\n'
run "$BF" gitcase
rc_gc=$rc
n_gc=$(grep -c 'allowed_paths: invalid path:' err)
if [ "$rc_gc" = 1 ] && [ "$n_gc" = 3 ] \
  && grep -qxF "brief-fields: gitcase: allowed_paths: invalid path: .GIT/config" err \
  && grep -qxF "brief-fields: gitcase: allowed_paths: invalid path: a/.Git/x" err \
  && grep -qxF "brief-fields: gitcase: allowed_paths: invalid path: b/.gIt" err; then
  run "$BF" gitcaseok
  if [ "$rc" = 0 ]; then
    ok "allowed_paths: a .git segment in any case is rejected, .GITHUB and .Gitignore kept"
  else
    bad "allowed_paths: a .git segment in any case is rejected, .GITHUB and .Gitignore kept (good spec rc=$rc)"
  fi
else
  bad "allowed_paths: a .git segment in any case is rejected, .GITHUB and .Gitignore kept (bad spec rc=$rc_gc invalid=$n_gc)"
fi

# The .git check must not follow the locale: under tr_TR, `I` lowercases to a dotless i.
# shellcheck source=tests/tr-locale.sh
. "$REPO/tests/tr-locale.sh"
if ! syg_tr_locale "$tmp/loc"; then
  if syg_tr_required; then
    : > err   # bad() echoes the last run's stderr, which is not this row's
    bad "allowed_paths: no tr_TR locale on this host, and SYG_PROBE_REQUIRE_SANDBOX=1 requires the Turkish-locale row"
  else
    echo "skip: allowed_paths: no tr_TR locale on this host"
  fi
else
  env "${SYG_TR_ENV[@]}" timeout 10 "$BF" gitcase > out 2> err
  rc=$?
  if [ "$rc" = 1 ] \
    && grep -qxF "brief-fields: gitcase: allowed_paths: invalid path: .GIT/config" err \
    && grep -qxF "brief-fields: gitcase: allowed_paths: invalid path: a/.Git/x" err \
    && grep -qxF "brief-fields: gitcase: allowed_paths: invalid path: b/.gIt" err; then
    ok "allowed_paths: a .git segment is rejected under a Turkish locale"
  else
    bad "allowed_paths: a .git segment is rejected under a Turkish locale (rc=$rc env=${SYG_TR_ENV[*]})"
  fi
fi

# NTFS and HFS+ resolve more names to the git dir; look-alikes stay valid.
mkspec gitalias 'schema: 1\nallowed_paths:\n- .git./config\n- a/.git /x\n- GIT~1/config\n- b/.git:ads\n- c/.g\xe2\x80\x8cit/x\n- d/.GIT../x\n- e/\xe2\x80\x8c.git/x\n- f/.gi\xef\xbb\xbft/x\n- git~1/config\nproof_commands:\n- b\nred_rows:\n- c\n'
mkspec gitaliasok 'schema: 1\nallowed_paths:\n- .git-blame-ignore-revs\n- .git.bak/x\n- git~10/x\n- a/.gitattributes\n- .github/x\n- e/zw\xe2\x80\x8cj/x\nproof_commands:\n- b\nred_rows:\n- c\n'
run "$BF" gitalias
rc_ga=$rc
n_ga=$(grep -c 'allowed_paths: invalid path:' err)
zw=$(printf '\xe2\x80\x8c')
bom=$(printf '\xef\xbb\xbf')
if [ "$rc_ga" = 1 ] && [ "$n_ga" = 9 ] \
  && grep -qxF "brief-fields: gitalias: allowed_paths: invalid path: .git./config" err \
  && grep -qxF "brief-fields: gitalias: allowed_paths: invalid path: a/.git /x" err \
  && grep -qxF "brief-fields: gitalias: allowed_paths: invalid path: GIT~1/config" err \
  && grep -qxF "brief-fields: gitalias: allowed_paths: invalid path: b/.git:ads" err \
  && grep -qxF "brief-fields: gitalias: allowed_paths: invalid path: c/.g${zw}it/x" err \
  && grep -qxF "brief-fields: gitalias: allowed_paths: invalid path: d/.GIT../x" err \
  && grep -qxF "brief-fields: gitalias: allowed_paths: invalid path: e/${zw}.git/x" err \
  && grep -qxF "brief-fields: gitalias: allowed_paths: invalid path: f/.gi${bom}t/x" err \
  && grep -qxF "brief-fields: gitalias: allowed_paths: invalid path: git~1/config" err; then
  run "$BF" gitaliasok
  if [ "$rc" = 0 ]; then
    ok "allowed_paths: NTFS and HFS+ aliases of .git are rejected, look-alikes kept"
  else
    bad "allowed_paths: NTFS and HFS+ aliases of .git are rejected, look-alikes kept (good spec rc=$rc)"
  fi
else
  bad "allowed_paths: NTFS and HFS+ aliases of .git are rejected, look-alikes kept (bad spec rc=$rc_ga invalid=$n_ga)"
fi

# A placeholder command is already reported by the placeholder check; under --allowlist it must
# not also draw the metacharacter or not-on-allowlist errors.
mkspec phallow 'schema: 1\nallowed_paths:\n- a\nproof_commands:\n- <command>\n- make test\nred_rows:\n- c\n'
run "$BF" --allowlist allow phallow
if [ "$rc" = 1 ] \
  && [ "$(grep -cF '<command>' err)" = 1 ] \
  && grep -qxF "brief-fields: phallow: proof_commands: unfilled template placeholder: <command>" err \
  && ! grep -q 'shell control character' err \
  && ! grep -q 'not on the allowlist' err; then
  ok "allowlist: a placeholder command is reported once, as a placeholder only"
else
  bad "allowlist: a placeholder command is reported once, as a placeholder only (rc=$rc)"
fi

mkspec dups 'schema: 1\nallowed_paths:\n- a\n- b\n- a\n- a\nproof_commands:\n- c\n- c\nred_rows:\n- r\n'
run "$BF" dups
if [ "$rc" = 1 ] \
  && [ "$(grep -cxF "brief-fields: dups: allowed_paths: duplicate item: a" err)" = 1 ] \
  && [ "$(grep -cxF "brief-fields: dups: proof_commands: duplicate item: c" err)" = 1 ] \
  && [ "$(grep -c 'duplicate item' err)" = 2 ]; then
  ok "duplicates: a repeated path and a repeated command are each reported once"
else
  bad "duplicates: a repeated path and a repeated command are each reported once (rc=$rc)"
fi

echo "brief-fields probe: $fail failed"
exit "$fail"
