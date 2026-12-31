#!/bin/bash
# Probe for role-file-size-guard (PreToolUse: Bash, Edit|Write|MultiEdit|NotebookEdit).
# Verifies:
# - exact UTF-16 rendered-size parity with `claude-role --size --file`
#   (context line, custom / 0-byte / unreadable preamble, custom sections, due lines, non-BMP)
# - Write / Edit / MultiEdit / NotebookEdit verdicts (under/over cap, new file, shrink-allowed,
#   grow-blocked, CRLF, replace_all, unmatched fail-open, non-role, archive, outside role dir)
# - Bash verdicts (>, >>, >|, &>, &>>, heredocs <<'EOF'/<<EOF/<<-EOF, truncate : >,
#   sed -i shrink/grow/sandbox-refusal, cp/mv/install incl. dir target & -t, cat big,
#   tee / tee -a static & dynamic, dynamic/unverifiable writes, cd/VAR/bash -c,
#   sequential compound appends, quoted '>' false-positive pass, claude-role --note pass)
# - SYG_ROLE_SIZE_LIMIT (custom, 0, off, OFF, invalid fallback)
# - run.sh toggles (SYG_DISABLE=role-file-size, SYG_PROFILE=guards, SYG_PROFILE=none, headless)
# - fail-open on malformed JSON / non-object payloads
# Usage: bash plugins/seyag/hooks/role-file-size-guard.probe.sh

set -uo pipefail
export SYG_CONFIG=0
export PYTHONDONTWRITEBYTECODE=1

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
HOOK="$SCRIPT_DIR/role-file-size-guard.sh"
RUN_SH="$SCRIPT_DIR/run.sh"
CLAUDE_ROLE="$SCRIPT_DIR/../bin/claude-role"

unset SYG_ROLE_SIZE_LIMIT SYG_ROLE_CONTEXT_LINE SYG_ROLE_PREAMBLE_FILE \
  SYG_NEEDS_OWNER_SECTION SYG_IN_PERSON_SECTION SYG_ROLE_NOW_EPOCH \
  SYG_DISABLE SYG_ENABLE SYG_PROFILE SYG_ROLE_HEADLESS CLAUDE_CODE_ENTRYPOINT

fail=0
ok() { echo "ok:   $1"; }
bad() { echo "FAIL: $1"; fail=1; }

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
export XDG_CACHE_HOME="$TMP/xdg-cache"
export XDG_STATE_HOME="$TMP/xdg-state"
ROLES="$TMP/roles"
OTHER="$TMP/other"
PROJ="$TMP/proj"
mkdir -p "$ROLES/archive" "$OTHER" "$PROJ"

ROLE_FILE="$ROLES/alpha.md"
OVER_FILE="$ROLES/over.md"
REF_FILE="$ROLES/alpha-reference.md"
ARCH_NAME_FILE="$ROLES/alpha-handoff-archive-2026-12-29.md"
ARCH_DIR_FILE="$ROLES/archive/alpha-copy.md"
OUTSIDE_FILE="$OTHER/beta.md"

make_role() {
  local path=$1 name=$2 body_len=$3
  local pad
  pad=$(python3 -c 'import sys; print("a" * int(sys.argv[1]))' "$body_len")
  printf -- '---\nrole: %s\nsyg_role: true\n---\n\n## Handoff\n%s\n' "$name" "$pad" > "$path"
}

run_hook() {
  local payload=$1
  shift
  OUT_FILE="$TMP/out"
  ERR_FILE="$TMP/err"
  RC=0
  printf '%s' "$payload" | env SYG_CONFIG=0 SYG_ROLE_DIR="$ROLES" "$@" bash "$HOOK" >"$OUT_FILE" 2>"$ERR_FILE" || RC=$?
}

run_via_runsh() {
  local payload=$1
  shift
  OUT_FILE="$TMP/out"
  ERR_FILE="$TMP/err"
  RC=0
  printf '%s' "$payload" | env SYG_CONFIG=0 SYG_ROLE_DIR="$ROLES" CLAUDE_PROJECT_DIR="$PROJ" \
    "$@" bash "$RUN_SH" role-file-size-guard >"$OUT_FILE" 2>"$ERR_FILE" || RC=$?
}

expect_allow() {
  local label=$1
  if [ "$RC" -eq 0 ] && [ ! -s "$OUT_FILE" ] && [ ! -s "$ERR_FILE" ]; then
    ok "$label"
  else
    bad "$label (expected rc=0 silent; got rc=$RC out=$(cat "$OUT_FILE") err=$(cat "$ERR_FILE"))"
  fi
}

expect_block() {
  local label=$1 needle=${2:-}
  if [ "$RC" -eq 2 ] && [ -s "$ERR_FILE" ]; then
    if [ -z "$needle" ] || grep -qF -- "$needle" "$ERR_FILE"; then
      ok "$label"
    else
      bad "$label (rc=2 but stderr missing '$needle': $(cat "$ERR_FILE"))"
    fi
  else
    bad "$label (expected rc=2 with stderr; got rc=$RC err=$(cat "$ERR_FILE"))"
  fi
}

write_payload() {
  jq -nc --arg p "$1" --arg c "$2" --arg d "${3:-$PROJ}" \
    '{tool_name: "Write", tool_input: {file_path: $p, content: $c}, cwd: $d}'
}

edit_payload() {
  jq -nc --arg p "$1" --arg o "$2" --arg n "$3" --argjson ra "${4:-false}" --arg d "${5:-$PROJ}" \
    '{tool_name: "Edit", tool_input: {file_path: $p, old_string: $o, new_string: $n, replace_all: $ra}, cwd: $d}'
}

bash_payload() {
  jq -nc --arg c "$1" --arg d "${2:-$PROJ}" \
    '{tool_name: "Bash", tool_input: {command: $c}, cwd: $d}'
}

# --- Seed fixtures ---
make_role "$ROLE_FILE" "Alpha" 200
make_role "$OVER_FILE" "Over" 10200
printf -- '---\nupdated: 2026-12-29\n---\n\nReference notes\n' > "$REF_FILE"
make_role "$ARCH_NAME_FILE" "Alpha" 100
make_role "$ARCH_DIR_FILE" "Alpha" 100
make_role "$OUTSIDE_FILE" "Beta" 100

BIG_10K=$(python3 -c 'print("x" * 10000)')
BIG_3K=$(python3 -c 'print("y" * 3000)')
BIG_6K=$(python3 -c 'print("z" * 6000)')

# --- 1. Exact parity with claude-role --size --file ---
check_parity() {
  local label=$1 file=$2
  shift 2
  local cr_out cr_n cr_exact_limit hook_n
  cr_out=$(env SYG_CONFIG=0 SYG_ROLE_DIR="$ROLES" "$@" bash "$CLAUDE_ROLE" --size --file "$file" 2>/dev/null)
  cr_n=$(sed -n 's/^[^:]*: \([0-9][0-9]*\)\/[0-9][0-9]* .*/\1/p' <<<"$cr_out")
  if [ -z "$cr_n" ]; then
    bad "$label (could not parse claude-role --size output: $cr_out)"
    return
  fi
  local content
  content=$(cat "$file"; printf x); content=${content%x}
  # At limit == cr_n: Write same content must ALLOW.
  run_hook "$(write_payload "$file" "$content")" "$@" SYG_ROLE_SIZE_LIMIT="$cr_n"
  if [ "$RC" -ne 0 ]; then
    bad "$label (expected allow at exact limit=$cr_n; got rc=$RC err=$(cat "$ERR_FILE"))"
    return
  fi
  # At limit == cr_n - 1: Write same content must BLOCK and report exact cr_n.
  cr_exact_limit=$((cr_n - 1))
  run_hook "$(write_payload "$file" "$content")" "$@" SYG_ROLE_SIZE_LIMIT="$cr_exact_limit"
  hook_n=$(sed -n 's/.* \([0-9][0-9]*\)\/[0-9][0-9]*.*/\1/p' "$ERR_FILE" | head -n 1)
  if [ "$RC" -eq 2 ] && [ "$hook_n" = "$cr_n" ]; then
    ok "$label (exact parity: $cr_n UTF-16 units)"
  else
    bad "$label (expected rc=2 reporting $cr_n; got rc=$RC hook_n=$hook_n err=$(cat "$ERR_FILE"))"
  fi
}

PARITY_FILE="$TMP/roles/parity.md"
cat > "$PARITY_FILE" <<'EOF'
---
role: ParityRole
syg_role: true
---

## Next
- Check due item (due 2026-01-01 09:00)

## Handoff
Emoji check: 😀🚀 and accented: café
EOF
CUSTOM_TPL="$TMP/custom-tpl.md"
printf '[Custom] {role} @ {path} ({needs} / {in_person})\n\n' > "$CUSTOM_TPL"
ZERO_TPL="$TMP/zero-tpl.md"
: > "$ZERO_TPL"
MISSING_TPL="$TMP/no-such-tpl.md"

check_parity "parity: default preamble" "$PARITY_FILE"
check_parity "parity: context line + custom sections + due lines" "$PARITY_FILE" \
  SYG_ROLE_CONTEXT_LINE="Host banner line" \
  SYG_NEEDS_OWNER_SECTION="Owner Queue" \
  SYG_IN_PERSON_SECTION="At Desk" \
  SYG_ROLE_NOW_EPOCH="1800000000"
check_parity "parity: custom SYG_ROLE_PREAMBLE_FILE" "$PARITY_FILE" \
  SYG_ROLE_PREAMBLE_FILE="$CUSTOM_TPL"
check_parity "parity: readable 0-byte SYG_ROLE_PREAMBLE_FILE" "$PARITY_FILE" \
  SYG_ROLE_PREAMBLE_FILE="$ZERO_TPL"
check_parity "parity: unreadable SYG_ROLE_PREAMBLE_FILE falls back to default" "$PARITY_FILE" \
  SYG_ROLE_PREAMBLE_FILE="$MISSING_TPL"

# --- 2. Write / Edit / MultiEdit / NotebookEdit ---
run_hook "$(write_payload "$ROLE_FILE" $'---\nrole: Alpha\nsyg_role: true\n---\n\nShort body\n')"
expect_allow "Write under limit allows"

run_hook "$(write_payload "$ROLE_FILE" $'---\nrole: Alpha\nsyg_role: true\n---\n\n'"$BIG_10K"$'\n')"
expect_block "Write over limit blocks" "role-file-size-guard"

NEW_ROLE="$ROLES/brand-new.md"
run_hook "$(write_payload "$NEW_ROLE" $'---\nrole: BrandNew\nsyg_role: true\n---\n\n'"$BIG_10K"$'\n')"
expect_block "Write creating new role file over limit blocks" "brand-new.md"

run_hook "$(write_payload "$OVER_FILE" $'---\nrole: Over\nsyg_role: true\n---\n\n'"$(python3 -c 'print("a" * 10100)')"$'\n')"
expect_allow "Write shrinking already-over-limit role file allows"

run_hook "$(write_payload "$OVER_FILE" $'---\nrole: Over\nsyg_role: true\n---\n\n'"$(python3 -c 'print("a" * 10250)')"$'\n')"
expect_block "Write growing already-over-limit role file blocks" "over.md"

OVER_CONTENT=$(cat "$OVER_FILE"; printf x); OVER_CONTENT=${OVER_CONTENT%x}
run_hook "$(write_payload "$OVER_FILE" "$OVER_CONTENT")"
expect_block "Write unchanged already-over-limit role file blocks" "over.md"

run_hook "$(write_payload "$REF_FILE" "$BIG_10K$BIG_10K")"
expect_allow "Write non-role markdown in role dir allows"

run_hook "$(write_payload "$ARCH_NAME_FILE" "$BIG_10K$BIG_10K")"
expect_allow "Write dated archive filename in role dir allows"

run_hook "$(write_payload "$ARCH_DIR_FILE" "$BIG_10K$BIG_10K")"
expect_allow "Write file inside archive subdir allows"

run_hook "$(write_payload "$OUTSIDE_FILE" $'---\nrole: Beta\nsyg_role: true\n---\n\n'"$BIG_10K"$'\n')"
expect_allow "Write role-shaped file outside SYG_ROLE_DIR allows"

# Edit
run_hook "$(edit_payload "$ROLE_FILE" "aaaa" "bbbb")"
expect_allow "Edit under limit allows"

run_hook "$(edit_payload "$ROLE_FILE" "aaaa" "$BIG_10K")"
expect_block "Edit pushing over limit blocks" "alpha.md"

run_hook "$(edit_payload "$OVER_FILE" "aaaaaaaaaa" "a")"
expect_allow "Edit shrinking already-over-limit file allows"

run_hook "$(edit_payload "$ROLE_FILE" "no-such-match-xyz" "$BIG_10K")"
expect_allow "Edit unmatched old_string fails open"

# Edit with replace_all
REP_FILE="$ROLES/rep.md"
printf -- '---\nrole: Rep\nsyg_role: true\n---\n\n@@ @@ @@ @@ @@\n' > "$REP_FILE"
run_hook "$(edit_payload "$REP_FILE" "@@" "$(python3 -c 'print("w" * 2000)')" true)"
expect_block "Edit replace_all pushing over limit blocks" "rep.md"

# Edit with CRLF preservation
CRLF_FILE="$ROLES/crlf.md"
printf -- '---\r\nrole: Crlf\r\nsyg_role: true\r\n---\r\n\r\nLINE\r\n' > "$CRLF_FILE"
CRLF_BASE=$(env SYG_CONFIG=0 SYG_ROLE_DIR="$ROLES" bash "$CLAUDE_ROLE" --size --file "$CRLF_FILE" 2>/dev/null | sed -n 's/^[^:]*: \([0-9][0-9]*\)\/.*/\1/p')
run_hook "$(edit_payload "$CRLF_FILE" "LINE" $'LINE\r\nLINE\r\nLINE')" SYG_ROLE_SIZE_LIMIT="$((CRLF_BASE + 11))"
expect_block "Edit CRLF counts \\r\\n accurately (blocks at base+11)" "crlf.md"
run_hook "$(edit_payload "$CRLF_FILE" "LINE" $'LINE\r\nLINE\r\nLINE')" SYG_ROLE_SIZE_LIMIT="$((CRLF_BASE + 12))"
expect_allow "Edit CRLF counts \\r\\n accurately (allows at base+12)"

# MultiEdit
ME_PAYLOAD=$(jq -nc --arg p "$ROLE_FILE" --arg d "$PROJ" --arg a "$BIG_6K" --arg b "$BIG_6K" \
  '{tool_name: "MultiEdit", tool_input: {file_path: $p, edits: [{old_string: "aaaa", new_string: $a}, {old_string: "## Handoff", new_string: ("## Handoff\n" + $b)}]}, cwd: $d}')
run_hook "$ME_PAYLOAD"
expect_block "MultiEdit combined growth over limit blocks" "alpha.md"

ME_SEQ_PAYLOAD=$(jq -nc --arg p "$ROLE_FILE" --arg d "$PROJ" --arg a "$BIG_6K" --arg b "small" \
  '{tool_name: "MultiEdit", tool_input: {file_path: $p, edits: [{old_string: "aaaa", new_string: $a}, {old_string: $a, new_string: $b}]}, cwd: $d}')
run_hook "$ME_SEQ_PAYLOAD"
expect_allow "MultiEdit net under limit allows"

# NotebookEdit passes
NB_PAYLOAD=$(jq -nc --arg p "$ROLE_FILE" --arg d "$PROJ" --arg c "$BIG_10K" \
  '{tool_name: "NotebookEdit", tool_input: {notebook_path: $p, new_source: $c}, cwd: $d}')
run_hook "$NB_PAYLOAD"
expect_allow "NotebookEdit passes"

# --- 3. Bash writes ---
# Redirects: >, >>, >|, &>, &>>
run_hook "$(bash_payload "echo small >> '$ROLE_FILE'")"
expect_allow "Bash small append allows"

run_hook "$(bash_payload "printf '%s\n' '$BIG_10K' > '$ROLE_FILE'")"
expect_block "Bash > over limit blocks" "alpha.md"

run_hook "$(bash_payload "echo '$BIG_10K' >> '$ROLE_FILE'")"
expect_block "Bash >> over limit blocks" "alpha.md"

run_hook "$(bash_payload "echo '$BIG_10K' >| '$ROLE_FILE'")"
expect_block "Bash >| over limit blocks" "alpha.md"

run_hook "$(bash_payload "echo '$BIG_10K' &> '$ROLE_FILE'")"
expect_block "Bash &> over limit blocks" "alpha.md"

run_hook "$(bash_payload "echo '$BIG_10K' &>> '$ROLE_FILE'")"
expect_block "Bash &>> over limit blocks" "alpha.md"

# Truncate
run_hook "$(bash_payload ": > '$OVER_FILE'")"
expect_allow "Bash truncate : > over-limit role file allows"

# Static heredocs
run_hook "$(bash_payload "cat <<'EOF' > '$ROLE_FILE'
---
role: Alpha
syg_role: true
---
$BIG_10K
EOF")"
expect_block "Bash single-quoted heredoc over limit blocks" "alpha.md"

run_hook "$(bash_payload "cat <<EOF > '$ROLE_FILE'
---
role: Alpha
syg_role: true
---
$BIG_10K
EOF")"
expect_block "Bash unquoted static heredoc over limit blocks" "alpha.md"

run_hook "$(bash_payload "cat <<-EOF > '$ROLE_FILE'
	---
	role: Alpha
	syg_role: true
	---
	$BIG_10K
	EOF")"
expect_block "Bash tab-stripped <<-EOF heredoc over limit blocks" "alpha.md"

run_hook "$(bash_payload "cat <<'EOF' > '$ROLE_FILE'
---
role: Alpha
syg_role: true
---
short
EOF")"
expect_allow "Bash static heredoc under limit allows"

# sed -i
run_hook "$(bash_payload "sed -i 's/aaaaaaaaaa/a/' '$OVER_FILE'")"
expect_allow "Bash sed -i shrinking over-limit role file allows"

run_hook "$(bash_payload "sed -i 's/aaaa/$BIG_10K/' '$ROLE_FILE'")"
expect_block "Bash sed -i growing over limit blocks" "alpha.md"

run_hook "$(bash_payload "sed -i 'w $TMP/side' '$ROLE_FILE'")"
expect_block "Bash sed -i sandbox refusal (w) blocks" "alpha.md"

# cp / mv / install (file, dir target, -t DIR)
BIG_SRC="$TMP/big-src.md"
SMALL_SRC="$TMP/small-src.md"
printf -- '---\nrole: Alpha\nsyg_role: true\n---\n\n%s\n' "$BIG_10K" > "$BIG_SRC"
printf -- '---\nrole: Alpha\nsyg_role: true\n---\n\nsmall\n' > "$SMALL_SRC"
ALPHA_BIG_SRC="$TMP/alpha.md"
cp "$BIG_SRC" "$ALPHA_BIG_SRC"

run_hook "$(bash_payload "cp '$BIG_SRC' '$ROLE_FILE'")"
expect_block "Bash cp big file over role blocks" "alpha.md"

run_hook "$(bash_payload "cp '$SMALL_SRC' '$ROLE_FILE'")"
expect_allow "Bash cp small file over role allows"

run_hook "$(bash_payload "mv '$BIG_SRC' '$ROLE_FILE'")"
expect_block "Bash mv big file over role blocks" "alpha.md"

run_hook "$(bash_payload "install -m 644 '$BIG_SRC' '$ROLE_FILE'")"
expect_block "Bash install big file over role blocks" "alpha.md"

run_hook "$(bash_payload "cp '$ALPHA_BIG_SRC' '$ROLES/'")"
expect_block "Bash cp big file into role dir target blocks" "alpha.md"

run_hook "$(bash_payload "cp -t '$ROLES' '$ALPHA_BIG_SRC'")"
expect_block "Bash cp -t role dir blocks" "alpha.md"

# cat big > / >>
run_hook "$(bash_payload "cat '$BIG_SRC' > '$ROLE_FILE'")"
expect_block "Bash cat big > role blocks" "alpha.md"

run_hook "$(bash_payload "cat '$BIG_SRC' >> '$ROLE_FILE'")"
expect_block "Bash cat big >> role blocks" "alpha.md"

# tee / tee -a
run_hook "$(bash_payload "cat <<'EOF' | tee '$ROLE_FILE'
---
role: Alpha
syg_role: true
---
$BIG_10K
EOF")"
expect_block "Bash heredoc | tee over limit blocks" "alpha.md"

run_hook "$(bash_payload "echo '$BIG_10K' | tee -a '$ROLE_FILE'")"
expect_block "Bash echo big | tee -a over limit blocks" "alpha.md"

run_hook "$(bash_payload "echo tiny | tee -a '$ROLE_FILE'")"
expect_allow "Bash echo tiny | tee -a allows"

run_hook "$(bash_payload "some_unknown_cmd | tee -a '$ROLE_FILE'")"
expect_block "Bash dynamic pipe | tee -a blocks as unverifiable" "unverifiable"

# Dynamic / unverifiable writes
run_hook "$(bash_payload "some_unknown_cmd >> '$ROLE_FILE'")"
expect_block "Bash dynamic cmd >> role blocks as unverifiable" "unverifiable"

run_hook "$(bash_payload 'echo "$UNKNOWN_VAR" >> '"'$ROLE_FILE'")"
expect_block "Bash unknown var echo >> role blocks as unverifiable" "unverifiable"

run_hook "$(bash_payload "some_unknown_cmd >> '$REF_FILE'")"
expect_allow "Bash dynamic cmd >> non-role ref file allows"

# cd, VAR, bash -c
run_hook "$(bash_payload "cd '$ROLES' && echo '$BIG_10K' >> alpha.md")"
expect_block "Bash cd + relative redirect blocks" "alpha.md"

run_hook "$(bash_payload "R='$ROLE_FILE'; echo '$BIG_10K' >> \"\$R\"")"
expect_block "Bash VAR expansion redirect blocks" "alpha.md"

run_hook "$(bash_payload "bash -c \"echo '$BIG_10K' >> '$ROLE_FILE'\"")"
expect_block "Bash wrapped bash -c redirect blocks" "alpha.md"

# Sequential compound appends crossing limit on second step
run_hook "$(bash_payload "echo '$BIG_6K' >> '$ROLE_FILE' && echo '$BIG_6K' >> '$ROLE_FILE'")"
expect_block "Bash sequential compound appends crossing limit blocks" "alpha.md"

# Quoted '>' false-positive pass
run_hook "$(bash_payload "echo '>$ROLE_FILE'")"
expect_allow "Bash quoted redirect string allows"

# claude-role --note passes
run_hook "$(bash_payload "claude-role --note 'routine note'")"
expect_allow "Bash claude-role --note allows"

# --- 4. SYG_ROLE_SIZE_LIMIT knob ---
run_hook "$(write_payload "$ROLE_FILE" $'---\nrole: Alpha\nsyg_role: true\n---\n\n'"$BIG_3K"$'\n')" SYG_ROLE_SIZE_LIMIT=2500
expect_block "SYG_ROLE_SIZE_LIMIT=2500 blocks 3k body" "2500"

run_hook "$(write_payload "$ROLE_FILE" $'---\nrole: Alpha\nsyg_role: true\n---\n\n'"$BIG_10K"$'\n')" SYG_ROLE_SIZE_LIMIT=0
expect_allow "SYG_ROLE_SIZE_LIMIT=0 disables guard"

run_hook "$(write_payload "$ROLE_FILE" $'---\nrole: Alpha\nsyg_role: true\n---\n\n'"$BIG_10K"$'\n')" SYG_ROLE_SIZE_LIMIT=off
expect_allow "SYG_ROLE_SIZE_LIMIT=off disables guard"

run_hook "$(write_payload "$ROLE_FILE" $'---\nrole: Alpha\nsyg_role: true\n---\n\n'"$BIG_10K"$'\n')" SYG_ROLE_SIZE_LIMIT=OFF
expect_allow "SYG_ROLE_SIZE_LIMIT=OFF disables guard"

run_hook "$(write_payload "$ROLE_FILE" $'---\nrole: Alpha\nsyg_role: true\n---\n\n'"$BIG_10K"$'\n')" SYG_ROLE_SIZE_LIMIT=abc
expect_block "SYG_ROLE_SIZE_LIMIT=abc falls back to 10000" "/10000"

run_hook "$(write_payload "$ROLE_FILE" $'---\nrole: Alpha\nsyg_role: true\n---\n\n'"$BIG_10K"$'\n')" SYG_ROLE_SIZE_LIMIT=-5
expect_block "SYG_ROLE_SIZE_LIMIT=-5 falls back to 10000" "/10000"

# --- 5. run.sh toggles ---
BIG_WRITE_PAYLOAD=$(write_payload "$ROLE_FILE" $'---\nrole: Alpha\nsyg_role: true\n---\n\n'"$BIG_10K"$'\n')

run_via_runsh "$BIG_WRITE_PAYLOAD" SYG_DISABLE=role-file-size
expect_allow "run.sh SYG_DISABLE=role-file-size disables hook"

run_via_runsh "$BIG_WRITE_PAYLOAD" SYG_PROFILE=guards
expect_block "run.sh SYG_PROFILE=guards keeps hook enabled" "role-file-size-guard"

run_via_runsh "$BIG_WRITE_PAYLOAD" SYG_PROFILE=none
expect_allow "run.sh SYG_PROFILE=none disables hook"

run_via_runsh "$BIG_WRITE_PAYLOAD" SYG_ROLE_HEADLESS=1
expect_block "run.sh SYG_ROLE_HEADLESS=1 keeps hook enabled" "role-file-size-guard"

# --- 6. Round-2 regressions (H1, M1-M3, L2-L5) ---
# H1: /dev/zero and FIFO sources must finish promptly without reading devices/FIFOs
FIFO="$TMP/test-fifo"
mkfifo "$FIFO"
t0=$(date +%s)
run_hook "$(bash_payload "cat /dev/zero | head -c 1")"
t1=$(date +%s)
expect_allow "H1: cat /dev/zero | head -c 1 allows promptly"
if [ $((t1 - t0)) -le 3 ]; then ok "H1: /dev/zero elapsed $((t1 - t0))s <= 3s"; else bad "H1: /dev/zero took $((t1 - t0))s"; fi

t0=$(date +%s)
run_hook "$(bash_payload "cat '$FIFO' | head -n 1")"
t1=$(date +%s)
expect_allow "H1: cat FIFO | head -n 1 allows promptly"
if [ $((t1 - t0)) -le 3 ]; then ok "H1: FIFO elapsed $((t1 - t0))s <= 3s"; else bad "H1: FIFO took $((t1 - t0))s"; fi

t0=$(date +%s)
run_hook "$(bash_payload "cat /dev/zero > '$ROLE_FILE'")"
t1=$(date +%s)
expect_block "H1: cat /dev/zero > role blocks promptly" "unverifiable"
if [ $((t1 - t0)) -le 3 ]; then ok "H1: /dev/zero > role elapsed $((t1 - t0))s <= 3s"; else bad "H1: /dev/zero > role took $((t1 - t0))s"; fi

# M1: $HOME and $SYG_ROLE_DIR env var expansion and unresolved role-dir target
FAKE_HOME="$TMP/fake-home"
mkdir -p "$FAKE_HOME/.local/share/seyag/roles"
HOME_ROLE="$FAKE_HOME/.local/share/seyag/roles/demo.md"
make_role "$HOME_ROLE" "Demo" 100
OUT_FILE="$TMP/out"
ERR_FILE="$TMP/err"
RC=0
printf '%s' "$(bash_payload "cat '$BIG_SRC' >> \"\$HOME/.local/share/seyag/roles/demo.md\"")" \
  | env SYG_CONFIG=0 HOME="$FAKE_HOME" bash "$HOOK" >"$OUT_FILE" 2>"$ERR_FILE" || RC=$?
expect_block "M1: cat big >> \$HOME/.local/share/seyag/roles/demo.md blocks" "demo.md"

run_hook "$(bash_payload "printf '%s\n' '$BIG_10K' > \"\$SYG_ROLE_DIR/alpha.md\"")"
expect_block "M1: printf big > \$SYG_ROLE_DIR/alpha.md blocks" "alpha.md"

run_hook "$(bash_payload "printf '%s\n' 'small' > \"\$SYG_ROLE_DIR/alpha.md\"")"
expect_allow "M1: printf small > \$SYG_ROLE_DIR/alpha.md allows"

run_hook "$(bash_payload "sed -i 's/aaaa/$BIG_10K/' \"\$SYG_ROLE_DIR/alpha.md\"")"
expect_block "M1: sed -i big \$SYG_ROLE_DIR/alpha.md blocks" "alpha.md"

run_hook "$(bash_payload "cd \"\$SYG_ROLE_DIR\" && cat '$BIG_SRC' >> alpha.md")"
expect_block "M1: cd \$SYG_ROLE_DIR && cat big >> alpha.md blocks" "alpha.md"

run_hook "$(bash_payload "echo x > \"\$SYG_ROLE_DIR/\$UNKNOWN_ROLE\"")"
expect_block "M1: unresolved write into \$SYG_ROLE_DIR blocks" "unverifiable"

# M2: printf repeats format until arguments run out
run_hook "$(bash_payload "printf '%s\n' '$BIG_6K' '$BIG_6K' >> '$ROLE_FILE'")"
expect_block "M2: printf repeating format over limit blocks" "alpha.md"

run_hook "$(bash_payload "printf '%s\n' a b c >> '$ROLE_FILE'")"
expect_allow "M2: printf repeating format under limit allows"

# M3: wrappers (sudo, timeout, stdbuf, nice -n 5, xargs, find -exec), loops, >& file, exec >
run_hook "$(bash_payload "sudo tee '$ROLE_FILE' < '$BIG_SRC'")"
expect_block "M3: sudo tee role < big blocks" "alpha.md"

run_hook "$(bash_payload "timeout 5 sed -i 's/aaaa/$BIG_10K/' '$ROLE_FILE'")"
expect_block "M3: timeout 5 sed -i big role blocks" "alpha.md"

run_hook "$(bash_payload "stdbuf -oL tee -a '$ROLE_FILE' < '$BIG_SRC'")"
expect_block "M3: stdbuf -oL tee -a role < big blocks" "alpha.md"

run_hook "$(bash_payload "nice -n 5 tee '$ROLE_FILE' < '$BIG_SRC'")"
expect_block "M3: nice -n 5 tee role < big blocks" "alpha.md"

run_hook "$(bash_payload "echo '$ROLE_FILE' | xargs sed -i 's/aaaa/$BIG_10K/'")"
expect_block "M3: echo role | xargs sed -i blocks" "unverifiable"

run_hook "$(bash_payload "find '$ROLES' -name '*.md' -exec sed -i 's/aaaa/$BIG_10K/' {} +")"
expect_block "M3: find role_dir -exec sed -i blocks" "unverifiable"

run_hook "$(bash_payload "for f in '$ROLES'/*.md; do sed -i 's/aaaa/$BIG_10K/' \"\$f\"; done")"
expect_block "M3: for f in role_dir/*.md; do sed -i blocks" "unverifiable"

run_hook "$(bash_payload "cat '$BIG_SRC' >& '$ROLE_FILE'")"
expect_block "M3: cat big >& role blocks" "alpha.md"

run_hook "$(bash_payload "exec > '$ROLE_FILE'; cat '$BIG_SRC'")"
expect_block "M3: exec > role; cat big blocks" "alpha.md"

run_hook "$(bash_payload "exec > '$ROLE_FILE'; echo ok")"
expect_allow "M3: exec > role; echo ok allows"

# L2: sed -i -f rel.sed runs with cwd=state.cwd
SED_DIR="$TMP/sed-dir"
mkdir -p "$SED_DIR"
printf 's/aaaa/bbbb/\n' > "$SED_DIR/small.sed"
printf 's/aaaa/%s/\n' "$BIG_10K" > "$SED_DIR/big.sed"
run_hook "$(bash_payload "cd '$SED_DIR' && sed -i -f small.sed '$ROLE_FILE'")"
expect_allow "L2: cd sed_dir && sed -i -f small.sed allows"
run_hook "$(bash_payload "cd '$SED_DIR' && sed -i -f big.sed '$ROLE_FILE'")"
expect_block "L2: cd sed_dir && sed -i -f big.sed blocks" "alpha.md"

# L3: unquoted braces and globs are unknown; quoted stays literal
run_hook "$(bash_payload "echo {1..3000} >> '$ROLE_FILE'")"
expect_block "L3: unquoted brace expansion >> role blocks" "unverifiable"

run_hook "$(bash_payload "echo * >> '$ROLE_FILE'")"
expect_block "L3: unquoted glob >> role blocks" "unverifiable"

run_hook "$(bash_payload "echo '{1..3000}' >> '$ROLE_FILE'")"
expect_allow "L3: quoted brace literal >> role allows"

# TASK-654: sed -i judges only its file operands, not the script
run_hook "$(bash_payload "sed -i \"s/x/\$(date +%Y)/\" '$TMP/note.md'")"
expect_allow "654: substituted script, literal non-role file allows"
run_hook "$(bash_payload "f=\$(pick); sed -i '/[ab]/d' \"\$f\"")"
expect_allow "654: bracket script, unresolved file allows"
run_hook "$(bash_payload "sed -i \"/\$pat/d\" '$TMP/x.txt'")"
expect_allow "654: slash-leading variable script allows"
run_hook "$(bash_payload "sed -i \"s/x/\$y/\" '$OUTSIDE_FILE'" "$ROLES")"
expect_allow "654: variable script, non-role file, cwd in role dir allows"
run_hook "$(bash_payload "sed \"s/x/\$(date +%Y)/\" -i '$TMP/note.md'")"
expect_allow "654: script before -i allows"
run_hook "$(bash_payload "sed -i -e \"s/x/\$(date +%Y)/\" '$TMP/note.md'")"
expect_allow "654: -e substituted script allows"
run_hook "$(bash_payload "sed -i \"s/x/\$(date)/\" '$ROLE_FILE'")"
expect_block "654: unresolved script on a role file blocks, naming the file" "$ROLE_FILE"
run_hook "$(bash_payload "sed -i \"s/a/a/\" \"\$SYG_ROLE_DIR/\$n.md\"")"
expect_block "654: unresolved role-dir file operand blocks" "unverifiable"
run_hook "$(bash_payload "sed -i -e s/a/a/ \$OPTS '$ROLE_FILE'")"
expect_block "654: unresolved extra word leaves no trusted sandbox result" "alpha.md"
run_hook "$(bash_payload "sed -i \$ARGS" "$ROLES")"
expect_block "654: lone unquoted script word stays a candidate" "unverifiable"
run_hook "$(bash_payload "sed -i \"\$@\"" "$ROLES")"
expect_block "654: quoted \$@ can split and stays a candidate" "unverifiable"

# L4: compound keywords and braced group redirects
run_hook "$(bash_payload "if true; then echo small >> '$ROLE_FILE'; fi")"
expect_allow "L4: if true; then echo small >> role; fi allows"

run_hook "$(bash_payload "{ echo small; } >> '$ROLE_FILE'")"
expect_allow "L4: { echo small; } >> role allows"

run_hook "$(bash_payload "{ cat '$BIG_SRC'; } >> '$ROLE_FILE'")"
expect_block "L4: { cat big; } >> role blocks" "alpha.md"

# L5: symlinked role dir exact parity with claude-role --size
REAL_ROLES="$TMP/very_long_real_roles_dir_name_for_symlink_parity"
SYM_ROLES="$TMP/r"
mkdir -p "$REAL_ROLES"
ln -s "$REAL_ROLES" "$SYM_ROLES"
SYM_FILE_REAL="$REAL_ROLES/sym.md"
make_role "$SYM_FILE_REAL" "Sym" 200
SYM_CR_OUT=$(env SYG_CONFIG=0 SYG_ROLE_DIR="$SYM_ROLES" bash "$CLAUDE_ROLE" --size --file "$SYM_ROLES/sym.md" 2>/dev/null)
SYM_N=$(sed -n 's/^[^:]*: \([0-9][0-9]*\)\/[0-9][0-9]* .*/\1/p' <<<"$SYM_CR_OUT")
SYM_CONTENT=$(cat "$SYM_FILE_REAL"; printf x); SYM_CONTENT=${SYM_CONTENT%x}
OUT_FILE="$TMP/out"; ERR_FILE="$TMP/err"; RC=0
printf '%s' "$(write_payload "$SYM_FILE_REAL" "$SYM_CONTENT")" \
  | env SYG_CONFIG=0 SYG_ROLE_DIR="$SYM_ROLES" SYG_ROLE_SIZE_LIMIT="$SYM_N" bash "$HOOK" >"$OUT_FILE" 2>"$ERR_FILE" || RC=$?
expect_allow "L5: symlinked role dir allows at exact limit ($SYM_N)"
OUT_FILE="$TMP/out"; ERR_FILE="$TMP/err"; RC=0
printf '%s' "$(write_payload "$SYM_FILE_REAL" "$SYM_CONTENT")" \
  | env SYG_CONFIG=0 SYG_ROLE_DIR="$SYM_ROLES" SYG_ROLE_SIZE_LIMIT="$((SYM_N - 1))" bash "$HOOK" >"$OUT_FILE" 2>"$ERR_FILE" || RC=$?
expect_block "L5: symlinked role dir blocks at limit-1 ($((SYM_N - 1)))" "$SYM_N/"

# --- 7. Round-4 regressions (M1, L1-L3, MultiEdit unmatched) ---
# M1: non-role roles/ paths must pass (extension and resolved prefix checks)
run_hook "$(bash_payload 'echo "$x" > "roles/$r/tasks/main.yml"')"
expect_allow "M1: roles/\$r/tasks/main.yml allows"

run_hook "$(bash_payload 'tee "/etc/ansible/roles/$r/defaults/main.yml" <<< "$x"')"
expect_allow "M1: /etc/ansible/roles/\$r/defaults/main.yml allows"

run_hook "$(bash_payload "sed -i 's/a/b/' \"app/roles/\$f.yaml\"")"
expect_allow "M1: app/roles/\$f.yaml allows"

run_hook "$(bash_payload 'echo "$x" > "roles/$r/README.md"')"
expect_allow "M1: roles/\$r/README.md outside SYG_ROLE_DIR allows"

# L1: nested heredoc in bash -c must not overwrite outer SYGHEREDOC1 body
run_hook "$(bash_payload "bash -c \$'cat <<A\nx\nA'; cat <<'B' >> '$ROLE_FILE'
$BIG_10K
B")"
expect_block "L1: nested bash -c heredoc does not swap outer body" "alpha.md"

# L2: command substitution runs with the state before a later cd
run_hook "$(bash_payload "v=\$(echo '$BIG_10K' >> alpha.md); cd /tmp" "$ROLES")"
expect_block "L2: cmdsub before cd uses pre-cd cwd" "alpha.md"

# L3: find ancestor with non-growing -exec rm allows
run_hook "$(bash_payload "find '$TMP' -name '*.pyc' -exec rm {} +")"
expect_allow "L3: find ancestor -exec rm allows"

# L4: a non-.md name filter cannot reach a role file
for c in \
  "find '$TMP' -name '*.log' -exec gzip -9 {} \\;" \
  "find '$TMP' -iname '*.JPG' -exec cp {} /tmp/pics \\;" \
  "find '$TMP' -name '*.tmp' -exec mv -f {} /tmp/trash/ \\;" \
  "find '$TMP' -type f -name '*.py' -exec sed -i 's/a/b/' {} +" \
  "find '$TMP' -name '*.log' -ok gzip {} \\;" \
  "find '$TMP' -name '*.log' -exec sed -i -e 's/a/b/' {} +" \
  "find '$TMP' -name '*.log' -exec sed -i -s -e 's/a/b/' -e 's/c/d/' {} \\;" \
  "find '$TMP' -name '*.log' -exec sed -se 's/a/b/' -i {} +"; do
  run_hook "$(bash_payload "$c")"
  expect_allow "L4: $c"
done
for c in \
  "find '$TMP' -name '*.md' -exec gzip {} \\;" \
  "find '$TMP' -name '*d' -exec gzip {} \\;" \
  "find '$TMP' -name '*.[m]d' -exec gzip {} \\;" \
  "find '$TMP' -iname '*.MD' -exec gzip {} \\;" \
  "find '$TMP' -name '*.log' -o -name '*.md' -exec gzip {} +" \
  "find '$TMP' ! -name '*.log' -exec gzip {} \\;" \
  "find '$TMP' -exec gzip {} \\; -name '*.log'" \
  "find '$TMP' -name '*.gz' -exec gzip -d {} \\;" \
  "find '$TMP' -name '*.bak' -exec cp {} {}.md \\;" \
  "find '$TMP' -name '*.log' -execdir cp {} alpha.md \\;" \
  "find '$TMP' -name '*.log' -exec cp {} '$ROLES/alpha.md' \\;" \
  "find '$TMP' -name '*.log' -exec sh -c 'cat \"\$1\"' _ {} \\;" \
  "find '$TMP' -name '*.log' -exec sed -i -n '1,\$w $ROLES/alpha.md' {} \\;" \
  "find '$TMP' -name '*.log' -exec sed -i '1e cat big >> $ROLES/alpha.md' {} \\;" \
  "find '$TMP' -name '*.log' -exec sed -i -e 's/a/b/w $ROLES/alpha.md' {} \\;" \
  "find '$TMP' -name '*.log' -exec sed -i -e '1r $ROLES/alpha.md' {} \\;" \
  "find '$TMP' -name '*.log' -exec sed -i -f fix.sed {} \\;" \
  "find '$TMP' -name '*.log' -exec gzip \$X {} \\;" \
  "X='-S .md'; find '$TMP' -name '*.log' -exec gzip \$X {} \\;" \
  "find '$TMP' -name '*.log' -exec cp {} \"\$DEST\" \\;" \
  "find '$TMP' -name '*.log' -exec cp -a {} /tmp/pics \\;" \
  "find '$TMP' -not -name '*.log' -exec gzip {} \\;" \
  "find '$TMP' \\( -name '*.log' \\) -exec gzip {} \\;" \
  "find '$TMP' -name *.log -exec gzip {} \\;"; do
  run_hook "$(bash_payload "$c")"
  expect_block "L4: $c" "unverifiable"
done

# MultiEdit with one unmatched edit fails open
ME_UNMATCHED=$(jq -nc --arg p "$ROLE_FILE" --arg d "$PROJ" --arg a "$BIG_10K" \
  '{tool_name: "MultiEdit", tool_input: {file_path: $p, edits: [{old_string: "aaaa", new_string: $a}, {old_string: "no-such-match-xyz", new_string: "z"}]}, cwd: $d}')
run_hook "$ME_UNMATCHED"
expect_allow "MultiEdit with one unmatched edit fails open"

# --- 8. Fail-open on malformed JSON / non-object ---
run_hook "{not valid json"
expect_allow "Malformed JSON fails open"

run_hook '["list", "not", "dict"]'
expect_allow "Non-object JSON payload fails open"

if [ "$fail" -eq 0 ]; then
  echo "PASS: role-file-size-guard.probe.sh"
  exit 0
fi
exit 1
