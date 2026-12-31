#!/usr/bin/env bash
# Probe for section-write-guard.sh (PreToolUse Edit|Write|MultiEdit).
# Exercises inert fast paths, zero-python-fork verification, path matching,
# allowed vs blocked Edit/Write/MultiEdit cases, fenced blocks, heading suffixes,
# new-file empty stubs, hint knob, run.sh component toggle, agy harness adapter,
# SIGPIPE stdin draining, and fail-open behavior.

set -uo pipefail
# Hooks run directly in most cases: keep bytecode out of hooks/lib.
export PYTHONDONTWRITEBYTECODE=1
unset SYG_SECTION_GUARD_PATHS_FILE SYG_SECTION_GUARD_HINT

HOOK_DIR="$(cd "$(dirname "$0")" && pwd)"
HOOK="$HOOK_DIR/section-write-guard.sh"
RUN="$HOOK_DIR/run.sh"

TMP=$(mktemp -d) || exit 1
trap 'rm -rf "$TMP"' EXIT

pass=0
fail=0
OUT=""
RC=0

ok() { pass=$((pass + 1)); }
bad() {
  fail=$((fail + 1))
  echo "FAIL [$1]: $2" >&2
}

# run_hook CFG PAYLOAD [VAR=VALUE ...]: sets OUT and RC.
run_hook() {
  local cfg=$1 payload=$2
  shift 2
  OUT=$(printf '%s' "$payload" | env -i PATH="$PATH" HOME="$TMP/home" \
    PYTHONDONTWRITEBYTECODE=1 SYG_SECTION_GUARD_PATHS_FILE="$cfg" "$@" \
    bash "$HOOK" 2>&1)
  RC=$?
}

pass_case() {
  local label=$1
  shift
  run_hook "$@"
  if [ "$RC" = 0 ] && [ -z "$OUT" ]; then
    ok
  else
    bad "$label" "expected pass (exit 0, silent), got rc=$RC out=$OUT"
  fi
}

block_case() {
  local label=$1 section=$2
  shift 2
  run_hook "$@"
  if [ "$RC" = 2 ] \
    && grep -qF -- "section-write-guard" <<<"$OUT" \
    && grep -qF -- "single-writer" <<<"$OUT" \
    && grep -qF -- "add/done" <<<"$OUT" \
    && grep -qF -- "$section" <<<"$OUT"; then
    ok
  else
    bad "$label" "expected block (exit 2) naming '$section', single-writer, add/done; got rc=$RC out=$OUT"
  fi
}

jq_edit() { # FILE OLD NEW [REPLACE_ALL]
  local ra=${4:-false}
  jq -cn --arg f "$1" --arg o "$2" --arg n "$3" --arg c "$TMP" --argjson r "$ra" \
    '{tool_name: "Edit", cwd: $c, tool_input: {file_path: $f, old_string: $o, new_string: $n, replace_all: $r}}'
}

jq_write() { # FILE CONTENT
  jq -cn --arg f "$1" --arg n "$2" --arg c "$TMP" \
    '{tool_name: "Write", cwd: $c, tool_input: {file_path: $f, content: $n}}'
}

jq_multi() { # FILE OLD1 NEW1 OLD2 NEW2
  jq -cn --arg f "$1" --arg o1 "$2" --arg n1 "$3" --arg o2 "$4" --arg n2 "$5" --arg c "$TMP" \
    '{tool_name: "MultiEdit", cwd: $c, tool_input: {file_path: $f, edits: [{old_string: $o1, new_string: $n1}, {old_string: $o2, new_string: $n2}]}}'
}

# --- Fixtures ---------------------------------------------------------------
mkdir -p "$TMP/roles" "$TMP/other" "$TMP/home/docs" "$TMP/cfg" "$TMP/cache" "$TMP/proj"
ln -s "$TMP/roles" "$TMP/roles-link"

ROLE="$TMP/roles/project-a.md"
cat >"$ROLE" <<'EOF'
---
status: active
---
# Project A

## Handoff

- handoff note one
- shared token X

## Needs Owner

- approve release plan
- shared token X

### Subsection

- sub-detail item

```bash
echo "inside protected fence"
```

## Needs Ownership

- near-miss heading note

## In Person

- verify hardware cable

# Top Level

- after top level H1

## Fence Sample

```markdown
## Needs Owner

- example bullet inside code fence
```
EOF

ROLE_EOF="$TMP/roles/eof-protected.md"
cat >"$ROLE_EOF" <<'EOF'
# Role EOF

## Handoff

- summary line

## Needs Owner

- waiting on sign-off
EOF

ROLE_COUNT="$TMP/roles/counted.md"
cat >"$ROLE_COUNT" <<'EOF'
# Counted Role

## Needs Owner (2)

- item one
- item two
EOF

OTHER="$TMP/other/project-b.md"
cat >"$OTHER" <<'EOF'
# Other

## Needs Owner

- editable here
EOF

CFG="$TMP/cfg/armed.txt"
printf '# section-write-guard config\n\n%s\nsection: Needs Owner\nsection: In Person\n' \
  "$TMP/roles/*.md" >"$CFG"

CFG_MISSING="$TMP/cfg/does-not-exist.txt"
CFG_EMPTY="$TMP/cfg/empty.txt"
: >"$CFG_EMPTY"
CFG_GLOBS_ONLY="$TMP/cfg/globs-only.txt"
printf '%s\n' "$TMP/roles/*.md" >"$CFG_GLOBS_ONLY"
CFG_SECTIONS_ONLY="$TMP/cfg/sections-only.txt"
printf '# only sections\nsection: Needs Owner\nsection: In Person\n' >"$CFG_SECTIONS_ONLY"
CFG_TILDE="$TMP/cfg/tilde.txt"
printf '%s\nsection: Needs Owner\n' \~/docs/'*.md' >"$CFG_TILDE"

BLOCKING_EDIT=$(jq_edit "$ROLE" '- approve release plan' $'- approve release plan\n- added directly')

# --- 1. Inert fast paths & zero-python-fork verification --------------------
pass_case "inert: missing config file" "$CFG_MISSING" "$BLOCKING_EDIT"
pass_case "inert: empty config file" "$CFG_EMPTY" "$BLOCKING_EDIT"
pass_case "inert: globs-only config (no section: lines)" "$CFG_GLOBS_ONLY" "$BLOCKING_EDIT"
pass_case "inert: sections-only config (no globs)" "$CFG_SECTIONS_ONLY" "$BLOCKING_EDIT"

# Zero-python-fork check: minimal PATH with bash/grep only (no python3) plus
# decoy python3 check proving python3 is never invoked on inert configs.
MINBIN="$TMP/minbin"
mkdir -p "$MINBIN"
ln -s "$(command -v bash)" "$MINBIN/bash"
ln -s "$(command -v grep)" "$MINBIN/grep"
for inert_cfg in "$CFG_MISSING" "$CFG_EMPTY" "$CFG_GLOBS_ONLY" "$CFG_SECTIONS_ONLY"; do
  OUT=$(printf '%s' "$BLOCKING_EDIT" | env -i PATH="$MINBIN" HOME="$TMP/home" \
    SYG_SECTION_GUARD_PATHS_FILE="$inert_cfg" "$MINBIN/bash" "$HOOK" 2>&1)
  RC=$?
  if [ "$RC" = 0 ] && [ -z "$OUT" ]; then
    ok
  else
    bad "zero-python-fork ($(basename "$inert_cfg"))" "expected exit 0 silent with no python3 on PATH, got rc=$RC out=$OUT"
  fi
done

DECOYBIN="$TMP/decoybin"
mkdir -p "$DECOYBIN"
ln -s "$(command -v bash)" "$DECOYBIN/bash"
ln -s "$(command -v grep)" "$DECOYBIN/grep"
MARKER="$TMP/py-forked"
cat >"$DECOYBIN/python3" <<EOF
#!/bin/bash
: >"$MARKER"
exit 99
EOF
chmod +x "$DECOYBIN/python3"
for inert_cfg in "$CFG_MISSING" "$CFG_EMPTY" "$CFG_GLOBS_ONLY" "$CFG_SECTIONS_ONLY"; do
  rm -f "$MARKER"
  OUT=$(printf '%s' "$BLOCKING_EDIT" | env -i PATH="$DECOYBIN" HOME="$TMP/home" \
    SYG_SECTION_GUARD_PATHS_FILE="$inert_cfg" "$DECOYBIN/bash" "$HOOK" 2>&1)
  RC=$?
  if [ "$RC" = 0 ] && [ -z "$OUT" ] && [ ! -e "$MARKER" ]; then
    ok
  else
    bad "decoy python3 not forked ($(basename "$inert_cfg"))" "rc=$RC out=$OUT marker=$([ -e "$MARKER" ] && echo yes || echo no)"
  fi
done

# Early-exit stdin drain: large payload must not SIGPIPE the writer.
BIG=$(head -c 70000 /dev/zero | tr '\0' a)
BIGPAYLOAD='{"tool_name":"Write","tool_input":{"file_path":"'"$ROLE"'","content":"'"$BIG"'"}}'
for inert_cfg in "$CFG_MISSING" "$CFG_GLOBS_ONLY" "$CFG_SECTIONS_ONLY"; do
  printf '%s' "$BIGPAYLOAD" | env -i PATH="$PATH" HOME="$TMP/home" \
    SYG_SECTION_GUARD_PATHS_FILE="$inert_cfg" bash "$HOOK" >/dev/null 2>&1
  pst=("${PIPESTATUS[@]}")
  if [ "${pst[0]}" != 141 ] && [ "${pst[1]}" = 0 ]; then
    ok
  else
    bad "stdin drain on early exit ($(basename "$inert_cfg"))" "writer=${pst[0]} hook=${pst[1]}"
  fi
done

# --- 2. Unmatched file path -------------------------------------------------
pass_case "unmatched file path passes even when editing protected section name" \
  "$CFG" "$(jq_edit "$OTHER" '- editable here' '- changed freely')"

# --- 3. Matched file — allowed edits ----------------------------------------
pass_case "Edit modifying ## Handoff passes" \
  "$CFG" "$(jq_edit "$ROLE" '- handoff note one' '- handoff note updated')"
pass_case "Edit modifying frontmatter passes" \
  "$CFG" "$(jq_edit "$ROLE" 'status: active' 'status: paused')"
pass_case "Edit appending ## Notes after protected section at EOF passes" \
  "$CFG" "$(jq_edit "$ROLE_EOF" '- waiting on sign-off' $'- waiting on sign-off\n\n## Notes\n\n- appended section')"
block_case "Edit modifying text after # Top Level H1 following protected H2 blocks" "In Person" \
  "$CFG" "$(jq_edit "$ROLE" '- after top level H1' '- updated after H1')"

ROLE_REWRITE=$(sed 's/- handoff note one/- handoff rewritten/' "$ROLE")
pass_case "Write rewriting unprotected section with protected sections identical passes" \
  "$CFG" "$(jq_write "$ROLE" "$ROLE_REWRITE")"

NEW_STUB="$TMP/roles/brand-new-stub.md"
pass_case "Write creating brand-new file with empty protected section stubs passes" \
  "$CFG" "$(jq_write "$NEW_STUB" $'# New Role\n\n## Handoff\n\n- initial\n\n## Needs Owner\n\n## In Person\n')"

pass_case "MultiEdit modifying two unprotected sections passes" \
  "$CFG" "$(jq_multi "$ROLE" '- handoff note one' '- handoff one updated' '- near-miss heading note' '- near-miss heading updated')"

pass_case "Edit modifying text under ## Needs Owner inside fenced code block passes" \
  "$CFG" "$(jq_edit "$ROLE" '- example bullet inside code fence' '- edited example inside code fence')"

pass_case "Edit modifying near-miss ## Needs Ownership passes" \
  "$CFG" "$(jq_edit "$ROLE" '- near-miss heading note' '- near-miss heading updated')"

# --- 4. Matched file — blocked edits ----------------------------------------
block_case "Edit adding bullet inside ## Needs Owner blocks" "Needs Owner" \
  "$CFG" "$(jq_edit "$ROLE" '- approve release plan' $'- approve release plan\n- extra owner item')"

block_case "Edit modifying bullet inside ## Needs Owner blocks" "Needs Owner" \
  "$CFG" "$(jq_edit "$ROLE" '- approve release plan' '- approve release plan v2')"

block_case "Edit deleting bullet inside ## In Person blocks" "In Person" \
  "$CFG" "$(jq_edit "$ROLE" $'- verify hardware cable\n' '')"

block_case "Edit striking through bullet inside ## In Person blocks" "In Person" \
  "$CFG" "$(jq_edit "$ROLE" '- verify hardware cable' '- ~~verify hardware cable~~')"

block_case "Edit under ### Subsection inside ## Needs Owner blocks" "Needs Owner" \
  "$CFG" "$(jq_edit "$ROLE" '- sub-detail item' '- sub-detail item changed')"

block_case "Edit inside fenced block inside real ## Needs Owner blocks" "Needs Owner" \
  "$CFG" "$(jq_edit "$ROLE" 'echo "inside protected fence"' 'echo "changed inside protected fence"')"

block_case "Edit modifying ## Needs Owner (2) suffixed heading blocks" "Needs Owner" \
  "$CFG" "$(jq_edit "$ROLE_COUNT" '- item one' '- item one edited')"

block_case "Edit deleting ## Needs Owner heading blocks" "Needs Owner" \
  "$CFG" "$(jq_edit "$ROLE_EOF" $'## Needs Owner\n\n- waiting on sign-off' '')"

block_case "Edit renaming ## Needs Owner heading blocks" "Needs Owner" \
  "$CFG" "$(jq_edit "$ROLE_EOF" '## Needs Owner' '## Needs Review')"

block_case "Edit with replace_all landing in ## Handoff and ## Needs Owner blocks" "Needs Owner" \
  "$CFG" "$(jq_edit "$ROLE" '- shared token X' '- shared token Y' true)"

ROLE_MOD_PROT=$(sed 's/- approve release plan/- modified via write/' "$ROLE")
block_case "Write modifying ## Needs Owner blocks" "Needs Owner" \
  "$CFG" "$(jq_write "$ROLE" "$ROLE_MOD_PROT")"

NEW_NONEMPTY="$TMP/roles/brand-new-nonempty.md"
block_case "Write creating brand-new file with non-empty bullet in ## Needs Owner blocks" "Needs Owner" \
  "$CFG" "$(jq_write "$NEW_NONEMPTY" $'# New Role\n\n## Needs Owner\n\n- direct bullet\n')"

block_case "MultiEdit edit 1 on ## Handoff and edit 2 on ## In Person blocks" "In Person" \
  "$CFG" "$(jq_multi "$ROLE" '- handoff note one' '- handoff edited' '- verify hardware cable' '- verify cable changed')"

# Additional path-matching & edge cases: tilde glob, symlink realpath, relative path, unmatched old_string.
TILDE_FILE="$TMP/home/docs/item.md"
printf '# Doc\n\n## Needs Owner\n\n- pending\n' >"$TILDE_FILE"
block_case "tilde glob matches under HOME" "Needs Owner" \
  "$CFG_TILDE" "$(jq_edit "$TILDE_FILE" '- pending' '- changed')"

block_case "symlinked dir matches through realpath" "Needs Owner" \
  "$CFG" "$(jq_edit "$TMP/roles-link/project-a.md" '- approve release plan' '- symlink edit')"

block_case "relative file_path resolves against cwd" "Needs Owner" \
  "$CFG" "$(jq_edit "roles/project-a.md" '- approve release plan' '- relative edit')"

block_case "unmatched old_string introducing non-empty protected section blocks" "Needs Owner" \
  "$CFG" "$(jq_edit "$ROLE" 'does-not-exist-in-file' $'## Needs Owner\n\n- sneaky item')"

pass_case "unmatched old_string with unrelated text passes" \
  "$CFG" "$(jq_edit "$ROLE" 'does-not-exist-in-file' $'## Notes\n\n- harmless')"

# --- 5. Hint knob -----------------------------------------------------------
HINT_TEXT="Use role-cli --need / --need-done."
run_hook "$CFG" "$BLOCKING_EDIT" "SYG_SECTION_GUARD_HINT=$HINT_TEXT"
if [ "$RC" = 2 ] && grep -qF -- "$HINT_TEXT" <<<"$OUT"; then
  ok
else
  bad "hint knob appears in block stderr" "rc=$RC out=$OUT"
fi

run_hook "$CFG" "$BLOCKING_EDIT"
if [ "$RC" = 2 ] && ! grep -qF -- "$HINT_TEXT" <<<"$OUT"; then
  ok
else
  bad "hint omitted when unset" "rc=$RC out=$OUT"
fi

# --- 6. Component toggle via run.sh -----------------------------------------
OUT=$(printf '%s' "$BLOCKING_EDIT" | env -i PATH="$PATH" HOME="$TMP/home" \
  XDG_CACHE_HOME="$TMP/cache" CLAUDE_PROJECT_DIR="$TMP/proj" \
  SYG_CONFIG=0 SYG_DISABLE=section-write SYG_SECTION_GUARD_PATHS_FILE="$CFG" \
  bash "$RUN" section-write-guard 2>&1)
RC=$?
if [ "$RC" = 0 ] && [ -z "$OUT" ]; then
  ok
else
  bad "run.sh SYG_DISABLE=section-write allows" "rc=$RC out=$OUT"
fi

OUT=$(printf '%s' "$BLOCKING_EDIT" | env -i PATH="$PATH" HOME="$TMP/home" \
  XDG_CACHE_HOME="$TMP/cache" CLAUDE_PROJECT_DIR="$TMP/proj" \
  SYG_CONFIG=0 SYG_SECTION_GUARD_PATHS_FILE="$CFG" \
  bash "$RUN" section-write-guard 2>&1)
RC=$?
if [ "$RC" = 2 ] && grep -qF -- "Needs Owner" <<<"$OUT"; then
  ok
else
  bad "run.sh enabled blocks" "rc=$RC out=$OUT"
fi

# --- 7. End-to-end agy adapter check via run.sh -----------------------------
AGY_DENY_EDIT=$(jq -cn --arg cwd "$TMP" --arg p "$ROLE" \
  '{hookEventName:"PreToolUse",conversationId:"c1",cwd:$cwd,toolCall:{id:"tc1",name:"edit_file",args:{Path:$p,Target:"- approve release plan",Replacement:"- edited via agy"}}}')
OUT=$(printf '%s' "$AGY_DENY_EDIT" | env -i PATH="$PATH" HOME="$TMP/home" \
  XDG_CACHE_HOME="$TMP/cache" CLAUDE_PROJECT_DIR="$TMP/proj" \
  SYG_CONFIG=0 SYG_SECTION_GUARD_PATHS_FILE="$CFG" \
  bash "$RUN" --event PreToolUse --harness agy --only section-write-guard 2>"$TMP/agy1.err")
RC=$?
DEC=$(printf '%s' "$OUT" | jq -r '.decision // ""' 2>/dev/null)
REA=$(printf '%s' "$OUT" | jq -r '.reason // ""' 2>/dev/null)
if [ "$RC" = 0 ] && [ "$DEC" = "deny" ] && grep -qF -- "Needs Owner" <<<"$REA"; then
  ok
else
  bad "agy edit_file protected section returns deny JSON" "rc=$RC out=$OUT err=$(cat "$TMP/agy1.err")"
fi

AGY_ALLOW_EDIT=$(jq -cn --arg cwd "$TMP" --arg p "$ROLE" \
  '{hookEventName:"PreToolUse",conversationId:"c1",cwd:$cwd,toolCall:{id:"tc2",name:"edit_file",args:{Path:$p,Target:"- handoff note one",Replacement:"- handoff note agy"}}}')
OUT=$(printf '%s' "$AGY_ALLOW_EDIT" | env -i PATH="$PATH" HOME="$TMP/home" \
  XDG_CACHE_HOME="$TMP/cache" CLAUDE_PROJECT_DIR="$TMP/proj" \
  SYG_CONFIG=0 SYG_SECTION_GUARD_PATHS_FILE="$CFG" \
  bash "$RUN" --event PreToolUse --harness agy --only section-write-guard 2>"$TMP/agy2.err")
RC=$?
DEC=$(printf '%s' "$OUT" | jq -r '.decision // ""' 2>/dev/null)
if [ "$RC" = 0 ] && [ "$DEC" != "deny" ]; then
  ok
else
  bad "agy edit_file unprotected section allows" "rc=$RC out=$OUT err=$(cat "$TMP/agy2.err")"
fi

AGY_DENY_WRITE=$(jq -cn --arg cwd "$TMP" --arg p "$NEW_NONEMPTY" \
  --arg body $'# New Role\n\n## Needs Owner\n\n- written via agy\n' \
  '{hookEventName:"PreToolUse",conversationId:"c1",cwd:$cwd,toolCall:{id:"tc3",name:"write_file",args:{Path:$p,Content:$body}}}')
OUT=$(printf '%s' "$AGY_DENY_WRITE" | env -i PATH="$PATH" HOME="$TMP/home" \
  XDG_CACHE_HOME="$TMP/cache" CLAUDE_PROJECT_DIR="$TMP/proj" \
  SYG_CONFIG=0 SYG_SECTION_GUARD_PATHS_FILE="$CFG" \
  bash "$RUN" --event PreToolUse --harness agy --only section-write-guard 2>"$TMP/agy3.err")
RC=$?
DEC=$(printf '%s' "$OUT" | jq -r '.decision // ""' 2>/dev/null)
REA=$(printf '%s' "$OUT" | jq -r '.reason // ""' 2>/dev/null)
if [ "$RC" = 0 ] && [ "$DEC" = "deny" ] && grep -qF -- "Needs Owner" <<<"$REA"; then
  ok
else
  bad "agy write_file non-empty protected section returns deny JSON" "rc=$RC out=$OUT err=$(cat "$TMP/agy3.err")"
fi

# --- 8. Fail-open cases -----------------------------------------------------
pass_case "fail-open: malformed JSON" "$CFG" 'not valid json {'
pass_case "fail-open: missing file_path" "$CFG" \
  '{"tool_name":"Edit","tool_input":{"old_string":"a","new_string":"## Needs Owner\n- x"}}'
pass_case "fail-open: Bash tool ignored" "$CFG" \
  '{"tool_name":"Bash","tool_input":{"command":"echo hi"}}'
pass_case "fail-open: Read tool ignored" "$CFG" \
  "{\"tool_name\":\"Read\",\"tool_input\":{\"file_path\":\"$ROLE\"}}"

# --- 9. CRLF files with LF old_string (Edit and MultiEdit) ------------------
CRLF_ROLE="$TMP/roles/crlf-role.md"
printf '# Role\r\n\r\n## Handoff\r\n- note\r\n\r\n## Needs Owner\r\n- approve crlf\r\n- second line\r\n' >"$CRLF_ROLE"
block_case "Edit CRLF file protected section blocks" "Needs Owner" \
  "$CFG" \
  "$(jq -cn --arg p "$CRLF_ROLE" '{tool_name:"Edit",tool_input:{file_path:$p,old_string:"- approve crlf\n- second line",new_string:"- edited crlf\n- second line"}}')"
block_case "MultiEdit CRLF file protected section blocks" "Needs Owner" \
  "$CFG" \
  "$(jq -cn --arg p "$CRLF_ROLE" '{tool_name:"MultiEdit",tool_input:{file_path:$p,edits:[{old_string:"- approve crlf\n- second line",new_string:"- multi crlf\n- second line"}]}}')"
pass_case "Edit CRLF file outside the protected section passes" "$CFG" \
  "$(jq -cn --arg p "$CRLF_ROLE" '{tool_name:"Edit",tool_input:{file_path:$p,old_string:"## Handoff\n- note",new_string:"## Handoff\n- note two"}}')"

# A "\r\r\n" line in a protected section: Edit and MultiEdit compare two
# CRLF-normalized texts, so only the edit's own effect counts.
CRCR_ROLE="$TMP/roles/crcr-role.md"
printf '# Role\r\n\r\n## Handoff\r\n- note\r\n\r\n## Needs Owner\r\n- approve crcr\r\r\n- second line\r\n' >"$CRCR_ROLE"
pass_case "Edit outside the protected section of a file with a CR CR LF line passes" \
  "$CFG" "$(jq_edit "$CRCR_ROLE" '- note' '- note two')"
pass_case "MultiEdit outside the protected section of a file with a CR CR LF line passes" \
  "$CFG" "$(jq_multi "$CRCR_ROLE" '- note' '- note two' '## Handoff' '## Handoff (later)')"
block_case "Edit inside the protected section of a file with a CR CR LF line blocks" "Needs Owner" \
  "$CFG" "$(jq_edit "$CRCR_ROLE" '- second line' '- second line edited')"

# --- 10. Section end: only an unfenced column-0 "## " (or a protected heading) ---
ROLE_END="$TMP/roles/section-end.md"
printf '# Role\n\n## Needs Owner\n\n- kept item\n\n## Other\n\n- other item\n' >"$ROLE_END"

block_case "item added after an H1 line stays in ## Needs Owner" "Needs Owner" \
  "$CFG" "$(jq_edit "$ROLE_END" '- kept item' $'- kept item\n\n# x\n\n- item')"
block_case "item added after an indented H2 line stays in ## Needs Owner" "Needs Owner" \
  "$CFG" "$(jq_edit "$ROLE_END" '- kept item' $'- kept item\n\n  ## x\n\n- item')"
block_case "item added after a ##<TAB> line stays in ## Needs Owner" "Needs Owner" \
  "$CFG" "$(jq_edit "$ROLE_END" '- kept item' $'- kept item\n\n##\tx\n\n- item')"
block_case "item added after a lone-CR ## inside a line stays in ## Needs Owner" "Needs Owner" \
  "$CFG" "$(jq_edit "$ROLE_END" '- kept item' $'- kept item\n\r## x\n- item')"
pass_case "text added under a following column-0 ## Other passes" \
  "$CFG" "$(jq_edit "$ROLE_END" '- other item' $'- other item\n- more other')"

ROLE_FM="$TMP/roles/frontmatter-fence.md"
printf -- '---\nnote: |\n  ```\n---\n\n## Needs Owner\n\n- kept item\n' >"$ROLE_FM"
block_case "a fence marker in frontmatter does not hide ## Needs Owner" "Needs Owner" \
  "$CFG" "$(jq_edit "$ROLE_FM" '- kept item' $'- kept item\n- item')"

block_case "an unmatched fragment opening with --- is not read as frontmatter" "Needs Owner" \
  "$CFG" "$(jq_edit "$ROLE_FM" 'text not on disk' $'---\n## Needs Owner\n\n- added\n---')"

pass_case "Write changing only a fenced example in frontmatter passes" \
  "$CFG" "$(jq_write "$ROLE_FM" $'---\nnote: |\n  ~~~\n---\n\n## Needs Owner\n\n- kept item\n')"
block_case "Write under unclosed frontmatter still protects ## Needs Owner" "Needs Owner" \
  "$CFG" "$(jq_write "$ROLE_FM" $'---\nnote: x\n\n## Needs Owner\n\n- rewritten\n')"

# A lib tree without next_due.py: the import of fence_scan fails and the guard allows.
mkdir -p "$TMP/nolib/hooks/lib"
cp "$HOOK_DIR/lib/section_write_guard.py" "$TMP/nolib/hooks/lib/"
printf '%s' "$BLOCKING_EDIT" | env -i PATH="$PATH" HOME="$TMP/home" PYTHONDONTWRITEBYTECODE=1 \
  SYG_SECTION_GUARD_PATHS_FILE="$CFG" python3 "$HOOK_DIR/lib/section_write_guard.py" >/dev/null 2>&1
RC=$?
[ "$RC" = 2 ] && ok || bad "fail-open control: the real lib blocks this payload" "rc=$RC"
OUT=$(printf '%s' "$BLOCKING_EDIT" | env -i PATH="$PATH" HOME="$TMP/home" PYTHONDONTWRITEBYTECODE=1 \
  SYG_SECTION_GUARD_PATHS_FILE="$CFG" python3 "$TMP/nolib/hooks/lib/section_write_guard.py" 2>&1)
RC=$?
if [ "$RC" = 0 ] && [ -z "$OUT" ]; then ok; else bad "fail-open: fence_scan cannot be imported" "rc=$RC out=$OUT"; fi

[ "$fail" -eq 0 ] || { echo "FAIL: section-write-guard ($fail failed, $pass passed)"; exit 1; }
echo "PASS: section-write-guard ($pass cases)"
