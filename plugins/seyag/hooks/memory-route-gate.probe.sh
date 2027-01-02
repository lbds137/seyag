#!/usr/bin/env bash
# Probe for memory-route-gate.sh (PreToolUse Write).
# Every row runs under env -i with an invented HOME and CLAUDE_CONFIG_DIR under
# mktemp, so the real settings and memory are never read. The hook sits next to this
# file; a copy of this probe beside a stub hook that always allows exercises the
# purpose canary (the probe must FAIL against it).

set -uo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
HOOK="${MRG_PROBE_HOOK:-$HERE/memory-route-gate.sh}"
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

HOME_D="$TMP/home"
CONF="$TMP/conf"
CWD="$TMP/work"
MEM="$CONF/projects/-invented-proj/memory"
mkdir -p "$HOME_D/mem" "$CONF" "$CWD" "$MEM/roles" "$TMP/elsewhere"

MSG='MEMORY ROUTE GATE: new memory file'

# run_hook PAYLOAD [VAR=VALUE ...]: sets OUT and RC.
run_hook() {
  local payload=$1
  shift
  OUT=$(printf '%s' "$payload" | env -i PATH="$PATH" HOME="$HOME_D" CLAUDE_CONFIG_DIR="$CONF" "$@" \
    bash "$HOOK" 2>&1)
  RC=$?
}

# block_case LABEL PAYLOAD [VAR=VALUE ...]: exit 2 with the gate message.
block_case() {
  local label=$1
  shift
  run_hook "$@"
  if [ "$RC" = 2 ] && grep -qF -- "$MSG" <<<"$OUT" && grep -qF -- 'why-memory: <at least three words>' <<<"$OUT"; then
    ok
  else
    bad "$label" "expected block (exit 2) with the gate message, got rc=$RC out=$OUT"
  fi
}

# pass_case LABEL PAYLOAD [VAR=VALUE ...]: exit 0, silent.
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

jq_write() { # FILE CONTENT [CWD]
  jq -cn --arg f "$1" --arg n "$2" --arg c "${3:-$CWD}" \
    '{tool_name: "Write", cwd: $c, tool_input: {file_path: $f, content: $n}}'
}

PLAIN=$'# Note\n\nbody\n'
FM_OK=$'---\nname: x\nwhy-memory: a pointer to an external dashboard\n---\nbody\n'
FM_NESTED=$'---\nname: x\nmetadata:\n  type: reference\n  why-memory: a pointer to an external dashboard\n---\nbody\n'
FM_EMPTY=$'---\nname: x\nwhy-memory: ""\n---\nbody\n'
FM_SHORT=$'---\nname: x\nwhy-memory: too short\n---\nbody\n'
FM_QUOTED=$'---\nname: x\nwhy-memory: \'a pointer elsewhere\'\n---\nbody\n'
FM_UNCLOSED=$'---\nname: x\nwhy-memory: a pointer to an external dashboard\nbody\n'
FM_OUTSIDE=$'---\nname: x\n---\nwhy-memory: a pointer to an external dashboard\n'

# --- 1-4. Default per-project memory dir --------------------------------------------
block_case "1: new file, no frontmatter" "$(jq_write "$MEM/a.md" "$PLAIN")"
pass_case "2: top-level why-memory, 3+ words" "$(jq_write "$MEM/a.md" "$FM_OK")"
pass_case "3: why-memory indented under metadata:" "$(jq_write "$MEM/a.md" "$FM_NESTED")"
block_case "4a: why-memory empty string" "$(jq_write "$MEM/a.md" "$FM_EMPTY")"
block_case "4b: why-memory with two words" "$(jq_write "$MEM/a.md" "$FM_SHORT")"
pass_case "4c: one pair of quotes is stripped, 3 words remain" "$(jq_write "$MEM/a.md" "$FM_QUOTED")"
block_case "4d: frontmatter never closed" "$(jq_write "$MEM/a.md" "$FM_UNCLOSED")"
block_case "4e: why-memory sits after the frontmatter, not in it" "$(jq_write "$MEM/a.md" "$FM_OUTSIDE")"
# A glob value must not expand against the hook's working directory into 3+ "words".
mkdir -p "$TMP/globdir" && touch "$TMP/globdir/f1" "$TMP/globdir/f2" "$TMP/globdir/f3"
pushd "$TMP/globdir" >/dev/null || exit 1
block_case "4f: why-memory: * is one word, not a glob" "$(jq_write "$MEM/a.md" $'---\nwhy-memory: *\n---\n')"
popd >/dev/null || exit 1
# A large body after a valid block must not change the verdict (no SIGPIPE under pipefail).
{ printf '%s' "$FM_OK"; head -c 3000000 /dev/zero | tr '\0' 'x'; } >"$TMP/big.md"
BIG_PAYLOAD=$(jq -cn --arg f "$MEM/a.md" --rawfile n "$TMP/big.md" --arg c "$CWD" \
  '{tool_name: "Write", cwd: $c, tool_input: {file_path: $f, content: $n}}')
[ "${#BIG_PAYLOAD}" -gt 3000000 ] || bad "4g" "fixture payload not built (${#BIG_PAYLOAD} bytes)"
pass_case "4g: valid frontmatter, 3 MB body" "$BIG_PAYLOAD"
pass_case "4h: CRLF line ends" "$(jq_write "$MEM/a.md" $'---\r\nwhy-memory: a pointer to elsewhere\r\n---\r\nbody\r\n')"

# --- 5-7. Existing files, MEMORY.md, subdirectories ---------------------------------
printf 'old\n' >"$MEM/existing.md"
pass_case "5: existing file (the update path)" "$(jq_write "$MEM/existing.md" "$PLAIN")"
pass_case "6: new MEMORY.md" "$(jq_write "$MEM/MEMORY.md" "$PLAIN")"
pass_case "7: new file in a subdirectory (roles/)" "$(jq_write "$MEM/roles/x.md" "$PLAIN")"

# --- 8. autoMemoryDirectory ---------------------------------------------------------
printf '{"autoMemoryDirectory": "~/mem"}\n' >"$CONF/settings.json"
block_case "8a: user settings autoMemoryDirectory ~/mem, new file without why" \
  "$(jq_write "$HOME_D/mem/x.md" "$PLAIN")"
pass_case "8b: same dir, why-memory present" "$(jq_write "$HOME_D/mem/x.md" "$FM_OK")"
block_case "8c: the per-project default still gates when a user setting is also set" \
  "$(jq_write "$MEM/b.md" "$PLAIN")"
mkdir -p "$CWD/.claude" "$TMP/projmem"
printf '{"autoMemoryDirectory": "%s/"}\n' "$TMP/projmem" >"$CWD/.claude/settings.json"
block_case "8d: project settings override (trailing slash) is honoured" \
  "$(jq_write "$TMP/projmem/y.md" "$PLAIN")"
pass_case "8e: the overridden user dir is no longer a memory dir" \
  "$(jq_write "$HOME_D/mem/z.md" "$PLAIN")"
rm -f "$CWD/.claude/settings.json"
printf '{"autoMemoryDirectory": "%s"}\n' "$TMP/localmem" >"$CWD/.claude/settings.local.json"
mkdir -p "$TMP/localmem"
block_case "8f: settings.local.json override is honoured" \
  "$(jq_write "$TMP/localmem/l.md" "$PLAIN")"
rm -f "$CWD/.claude/settings.local.json" "$CONF/settings.json"
# A symlinked memory dir matches through either name.
mkdir -p "$TMP/realmem" && ln -s "$TMP/realmem" "$TMP/linkmem"
printf '{"autoMemoryDirectory": "%s"}\n' "$TMP/linkmem" >"$CONF/settings.json"
block_case "8g: write through the real path of a symlinked memory dir" \
  "$(jq_write "$TMP/realmem/s.md" "$PLAIN")"
block_case "8h: write through the symlink itself" "$(jq_write "$TMP/linkmem/t.md" "$PLAIN")"
# A relative autoMemoryDirectory is ignored (only absolute and ~/ forms are honoured).
printf '{"autoMemoryDirectory": "relmem"}\n' >"$CONF/settings.json"
mkdir -p "$CWD/relmem"
pass_case "8i: relative autoMemoryDirectory is ignored" "$(jq_write "$CWD/relmem/r.md" "$PLAIN")"
rm -f "$CONF/settings.json"

# --- 9-11. Out-of-scope files and tools ---------------------------------------------
pass_case "9: non-.md file in the memory dir" "$(jq_write "$MEM/data.txt" "$PLAIN")"
pass_case "10: Edit tool on a new path" \
  "$(jq -cn --arg f "$MEM/e.md" --arg c "$CWD" '{tool_name:"Edit",cwd:$c,tool_input:{file_path:$f,old_string:"",new_string:"x"}}')"
pass_case "10b: MultiEdit tool on a new path" \
  "$(jq -cn --arg f "$MEM/e.md" --arg c "$CWD" '{tool_name:"MultiEdit",cwd:$c,tool_input:{file_path:$f,edits:[]}}')"
pass_case "11: path outside any memory dir" "$(jq_write "$TMP/elsewhere/n.md" "$PLAIN")"
pass_case "11b: projects/<seg>/notes is not the memory dir" \
  "$(jq_write "$CONF/projects/-invented-proj/notes/n.md" "$PLAIN")"
pass_case "11c: projects/<a>/<b>/memory is two segments deep" \
  "$(jq_write "$CONF/projects/a/b/memory/n.md" "$PLAIN")"

# --- 12. Relative path --------------------------------------------------------------
block_case "12: relative file_path resolved against cwd lands in the memory dir" \
  "$(jq -cn --arg c "$MEM" '{tool_name:"Write",cwd:$c,tool_input:{file_path:"rel.md",content:"body"}}')"
pass_case "12b: relative file_path landing outside" \
  "$(jq -cn --arg c "$TMP/elsewhere" '{tool_name:"Write",cwd:$c,tool_input:{file_path:"rel.md",content:"body"}}')"

# --- 13. Fail open ------------------------------------------------------------------
pass_case "13: malformed JSON" 'not json {'
pass_case "13b: Write without file_path" '{"tool_name":"Write","tool_input":{"content":"x"}}'
pass_case "13c: tool Bash" '{"tool_name":"Bash","tool_input":{"command":"echo hi"}}'

# --- 15. Large payload drains stdin on an early exit ---------------------------------
BIG=$(head -c 70000 /dev/zero | tr '\0' a)
BIGPAYLOAD='{"tool_name":"Bash","tool_input":{"command":"'"$BIG"'"}}'
big_ok=1
for _ in 1 2 3; do
  printf '%s' "$BIGPAYLOAD" | env -i PATH="$PATH" HOME="$HOME_D" bash "$HOOK" >/dev/null 2>&1
  pst=("${PIPESTATUS[@]}")
  if [ "${pst[0]}" = 141 ] || [ "${pst[1]}" != 0 ]; then big_ok=0; fi
done
if [ "$big_ok" = 1 ]; then ok; else bad "15: large payload" "writer=${pst[0]} hook=${pst[1]} (141 is SIGPIPE)"; fi

# --- 16. Bash writes (TASK-73) ------------------------------------------------------
jq_bash() { # CMD [CWD]
  jq -cn --arg cmd "$1" --arg c "${2:-$CWD}" \
    '{tool_name: "Bash", cwd: $c, tool_input: {command: $cmd}}'
}

printf '%s' "$PLAIN" >"$TMP/src_plain.md"
printf '%s' "$FM_OK" >"$TMP/src_ok.md"

block_case "16a: Bash printf > plain" \
  "$(jq_bash "printf '# Note\n\nbody\n' > '$MEM/b1a.md'")"
pass_case "16b: Bash printf > valid frontmatter" \
  "$(jq_bash "printf '%s' '---
why-memory: a pointer to an external dashboard
---
body
' > '$MEM/b1b.md'")"
block_case "16c: Bash printf >> new file" \
  "$(jq_bash "printf 'plain\n' >> '$MEM/b2a.md'")"
pass_case "16d: Bash printf >> existing file" \
  "$(jq_bash "printf 'more\n' >> '$MEM/existing.md'")"
block_case "16e: Bash echo >| clobber redirect" \
  "$(jq_bash "echo plain >| '$MEM/b3.md'")"
block_case "16f: Bash quoted heredoc plain" \
  "$(jq_bash "cat > '$MEM/b4a.md' <<'EOF'
# Note

body
EOF")"
pass_case "16g: Bash quoted heredoc valid frontmatter" \
  "$(jq_bash "cat > '$MEM/b4b.md' <<'EOF'
---
why-memory: a pointer to an external dashboard
---
body
EOF")"
pass_case "16h: Bash unquoted heredoc static FM + dynamic body" \
  "$(jq_bash "cat > '$MEM/b5a.md' <<EOF
---
why-memory: a pointer to an external dashboard
---
\$BODY
EOF")"
block_case "16i: Bash unquoted heredoc dynamic why-memory" \
  "$(jq_bash "cat > '$MEM/b5b.md' <<EOF
---
why-memory: \$WHY
---
body
EOF")"
block_case "16j: Bash printf | tee plain" \
  "$(jq_bash "printf 'plain\n' | tee '$MEM/b6a.md'")"
pass_case "16k: Bash printf | tee valid frontmatter" \
  "$(jq_bash "printf '---\nwhy-memory: a pointer to an external dashboard\n---\nbody\n' | tee '$MEM/b6b.md'")"
pass_case "16l: Bash tee -a existing file" \
  "$(jq_bash "printf 'more\n' | tee -a '$MEM/existing.md'")"
block_case "16m: Bash tee -a new file" \
  "$(jq_bash "printf 'plain\n' | tee -a '$MEM/b7b.md'")"
block_case "16n: Bash cp plain" \
  "$(jq_bash "cp '$TMP/src_plain.md' '$MEM/b8a.md'")"
pass_case "16o: Bash cp valid frontmatter" \
  "$(jq_bash "cp '$TMP/src_ok.md' '$MEM/b8b.md'")"
block_case "16p: Bash cp into dir trailing slash" \
  "$(jq_bash "cp '$TMP/src_plain.md' '$MEM/'")"
block_case "16q: Bash cp -t into memory dir" \
  "$(jq_bash "cp -t '$MEM' '$TMP/src_plain.md'")"
pass_case "16r: Bash cp over existing file" \
  "$(jq_bash "cp '$TMP/src_plain.md' '$MEM/existing.md'")"
block_case "16s: Bash mv plain" \
  "$(jq_bash "mv '$TMP/src_plain.md' '$MEM/b10.md'")"
block_case "16t: Bash install -m 644 plain" \
  "$(jq_bash "install -m 644 '$TMP/src_plain.md' '$MEM/b11.md'")"
block_case "16u: Bash cd into memory dir + relative redirect" \
  "$(jq_bash "cd '$MEM' && printf 'plain\n' > rel.md")"
block_case "16v: Bash variable expansion target" \
  "$(jq_bash "F='$MEM/b13.md'; printf 'plain\n' > \"\$F\"")"
printf '{"autoMemoryDirectory": "~/mem"}\n' >"$CONF/settings.json"
block_case "16w: Bash autoMemoryDirectory ~/mem + tilde redirect" \
  "$(jq_bash "printf 'plain\n' > ~/mem/b17.md")"
rm -f "$CONF/settings.json"
pass_case "16x: Bash MEMORY.md is never gated" \
  "$(jq_bash "printf 'plain\n' > '$MEM/MEMORY.md'")"
pass_case "16y: Bash subdirectory roles/sub.md is never gated" \
  "$(jq_bash "printf 'plain\n' > '$MEM/roles/sub.md'")"
pass_case "16z: Bash non-.md file in memory dir" \
  "$(jq_bash "printf 'plain\n' > '$MEM/data.txt'")"
pass_case "16aa: Bash write outside memory dir" \
  "$(jq_bash "printf 'plain\n' > '$TMP/elsewhere/out.md'")"
pass_case "16ab: Bash quoted redirect operator" \
  "$(jq_bash "echo \"a > $MEM/quoted.md\"")"
block_case "16ac: Bash two-step staged cp plain" \
  "$(jq_bash "printf 'plain\n' > '$TMP/stage.md' && cp '$TMP/stage.md' '$MEM/b20a.md'")"
pass_case "16ad: Bash two-step staged cp valid frontmatter" \
  "$(jq_bash "printf '---\nwhy-memory: a pointer to an external dashboard\n---\nbody\n' > '$TMP/stage.md' && cp '$TMP/stage.md' '$MEM/b20b.md'")"
pass_case "16ae: Bash printf static FM + dynamic %s body" \
  "$(jq_bash "printf '---\nwhy-memory: a pointer to an external dashboard\n---\n%s\n' \"\$BODY\" > '$MEM/b21a.md'")"
block_case "16af: Bash printf dynamic why-memory %s" \
  "$(jq_bash "printf '---\nwhy-memory: %s\n---\nbody\n' \"\$WHY\" > '$MEM/b21b.md'")"
block_case "16ag: Bash bash -c wrapper" \
  "$(jq_bash "bash -c \"printf 'plain\\n' > '$MEM/b22.md'\"")"
block_case "16ah: Bash empty file via : >" \
  "$(jq_bash ": > '$MEM/b23.md'")"
block_case "16ai: Bash unknown producer" \
  "$(jq_bash "curl -s https://example.invalid > '$MEM/b24.md'")"
block_case "16aj: Bash redirect with 2>&1" \
  "$(jq_bash "printf 'plain\n' > '$MEM/b25a.md' 2>&1")"
pass_case "16ak: Bash echo with 2>&1 only" \
  "$(jq_bash "echo hi 2>&1")"
pass_case "16al: Bash unresolved target fails open" \
  "$(jq_bash 'echo hi > "$OUT"')"
pass_case "16am: Bash install -d creates directory, not file" \
  "$(jq_bash "install -d '$MEM/newdir.md'")"
pass_case "16an: Bash valid create followed by append" \
  "$(jq_bash "printf '---\nwhy-memory: a pointer to an external dashboard\n---\nbody\n' > '$MEM/b28.md' && echo more >> '$MEM/b28.md'")"
block_case "16ao: Bash unquoted heredoc 3-word dynamic why-memory" \
  "$(jq_bash "cat > '$MEM/b29a.md' <<EOF
---
why-memory: dynamic reason \$WHY
---
body
EOF")"
block_case "16ap: Bash printf 3-word dynamic why-memory %s" \
  "$(jq_bash "printf '---\nwhy-memory: dynamic reason %s\n---\nbody\n' \"\$WHY\" > '$MEM/b29b.md'")"

# --- 17. Round-2 coverage and edge cases (TASK-73) ----------------------------------
printf '%s' "$FM_OK" >"$TMP/src_valid.md"
printf '# Legacy\n\nno frontmatter\n' >"$MEM/legacy_no_fm.md"
printf '# Memory index\n' >"$MEM/MEMORY.md"
ln -s "$TMP/no-such-target" "$MEM/dangling_bad.md"
ln -s "$TMP/no-such-target" "$MEM/dangling_ok.md"

# M2: pushd / popd
block_case "17a: Bash pushd into memory dir + plain write" \
  "$(jq_bash "pushd '$MEM' >/dev/null && printf 'plain\n' > pd_bad.md && popd >/dev/null")"
pass_case "17b: Bash pushd then popd returns outside memory dir" \
  "$(jq_bash "pushd '$MEM' >/dev/null && popd >/dev/null && printf 'plain\n' > pop_ok.md")"
pass_case "17c: Bash pushd into memory dir + valid frontmatter" \
  "$(jq_bash "pushd '$MEM' >/dev/null && printf '---\nwhy-memory: pushd target reason\n---\nbody\n' > pd_ok.md && popd >/dev/null")"

# M2: eval
block_case "17d: Bash eval plain write" \
  "$(jq_bash "eval \"printf 'plain\\n' > '$MEM/ev_bad.md'\"")"
pass_case "17e: Bash eval valid frontmatter" \
  "$(jq_bash "eval \"printf '---\\nwhy-memory: eval valid reason\\n---\\nbody\\n' > '$MEM/ev_ok.md'\"")"

# M2: flock
block_case "17f: Bash flock sh -c plain write" \
  "$(jq_bash "flock '$TMP/lock' sh -c \"printf 'plain\\n' > '$MEM/fl_bad.md'\"")"
pass_case "17g: Bash flock sh -c valid frontmatter" \
  "$(jq_bash "flock '$TMP/lock' sh -c \"printf '---\\nwhy-memory: flock valid reason\\n---\\nbody\\n' > '$MEM/fl_ok.md'\"")"
block_case "17f2: Bash flock -c plain write" \
  "$(jq_bash "flock '$TMP/lock' -c \"printf 'plain\\n' > '$MEM/flc_bad.md'\"")"
pass_case "17g2: Bash flock -c valid frontmatter" \
  "$(jq_bash "flock '$TMP/lock' -c \"printf '---\\nwhy-memory: flock dash c reason\\n---\\nbody\\n' > '$MEM/flc_ok.md'\"")"

# M2: sh -c
block_case "17h: Bash sh -c plain write" \
  "$(jq_bash "sh -c \"printf 'plain\\n' > '$MEM/sh_bad.md'\"")"
pass_case "17i: Bash sh -c valid frontmatter" \
  "$(jq_bash "sh -c \"printf '---\\nwhy-memory: sh valid reason\\n---\\nbody\\n' > '$MEM/sh_ok.md'\"")"

# M2: here-strings (<<<)
block_case "17j: Bash here-string plain write" \
  "$(jq_bash "cat <<< 'plain' > '$MEM/hs_bad.md'")"
pass_case "17k: Bash here-string valid frontmatter" \
  "$(jq_bash "cat <<< \"---
why-memory: here string reason
---
body\" > '$MEM/hs_ok.md'")"

# M2: command groups ({ ...; } > f), including has_out
block_case "17l: Bash command group plain write" \
  "$(jq_bash "{ echo 'plain'; } > '$MEM/grp_bad.md'")"
pass_case "17m: Bash command group valid frontmatter" \
  "$(jq_bash "{ printf '---\nwhy-memory: group valid reason\n---\n'; echo 'body'; } > '$MEM/grp_ok.md'")"
pass_case "17n: Bash command group inner stdout redirected away" \
  "$(jq_bash "{ echo 'plain' > '$TMP/elsewhere/inner.md'; printf '---\nwhy-memory: inner redirected away\n---\n'; } > '$MEM/grp_hasout_ok.md'")"
pass_case "17o: Bash command group inner unknown cmd redirected away" \
  "$(jq_bash "{ curl -s https://example.invalid > '$TMP/elsewhere/inner2.md'; printf '---\nwhy-memory: inner unknown redirected\n---\n'; } > '$MEM/grp_hasout2_ok.md'")"

# M2: command substitutions ($(...))
block_case "17p: Bash command substitution plain write" \
  "$(jq_bash "x=\$(printf 'plain\n' > '$MEM/cs_bad.md')")"
pass_case "17q: Bash command substitution valid frontmatter" \
  "$(jq_bash "x=\$(printf '---\nwhy-memory: cmdsub valid reason\n---\n' > '$MEM/cs_ok.md')")"

# M2: &>, &>>, 2>, 2>>, >&file
block_case "17r: Bash &> plain write" \
  "$(jq_bash "printf 'plain\n' &> '$MEM/amp_bad.md'")"
pass_case "17s: Bash &> valid frontmatter" \
  "$(jq_bash "printf '---\nwhy-memory: ampredir valid reason\n---\n' &> '$MEM/amp_ok.md'")"
block_case "17t: Bash &>> plain write" \
  "$(jq_bash "printf 'plain\n' &>> '$MEM/ampapp_bad.md'")"
pass_case "17u: Bash &>> valid frontmatter" \
  "$(jq_bash "printf '---\nwhy-memory: ampappend valid reason\n---\n' &>> '$MEM/ampapp_ok.md'")"
block_case "17v: Bash 2> new file" \
  "$(jq_bash "printf 'plain\n' 2> '$MEM/err_bad.md'")"
pass_case "17w: Bash 2> existing file" \
  "$(jq_bash "printf 'plain\n' 2> '$MEM/existing.md'")"
block_case "17x: Bash 2>> new file" \
  "$(jq_bash "printf 'plain\n' 2>> '$MEM/errapp_bad.md'")"
pass_case "17y: Bash 2>> existing file" \
  "$(jq_bash "printf 'plain\n' 2>> '$MEM/existing.md'")"
block_case "17z: Bash >&file plain write" \
  "$(jq_bash "printf 'plain\n' >&'$MEM/ampgt_bad.md'")"
pass_case "17aa: Bash >&file valid frontmatter" \
  "$(jq_bash "printf '---\nwhy-memory: ampgt valid reason\n---\n' >&'$MEM/ampgt_ok.md'")"

# M2: cp -T, --target-directory=, --target-directory DIR
block_case "17ab: Bash cp -T plain" \
  "$(jq_bash "cp -T '$TMP/src_plain.md' '$MEM/cpt_bad.md'")"
pass_case "17ac: Bash cp -T valid frontmatter" \
  "$(jq_bash "cp -T '$TMP/src_valid.md' '$MEM/cpt_ok.md'")"
block_case "17ad: Bash cp --target-directory= plain" \
  "$(jq_bash "cp --target-directory='$MEM' '$TMP/src_plain.md'")"
pass_case "17ae: Bash cp --target-directory= valid frontmatter" \
  "$(jq_bash "cp --target-directory='$MEM' '$TMP/src_valid.md'")"
block_case "17af: Bash cp --target-directory DIR plain" \
  "$(jq_bash "cp --target-directory '$MEM' '$TMP/src_plain.md'")"
pass_case "17ag: Bash cp --target-directory DIR valid frontmatter" \
  "$(jq_bash "cp --target-directory '$MEM' '$TMP/src_valid.md'")"

# M2: single-item for binding + multi-item for fail-open
block_case "17ah: Bash single-item for plain write" \
  "$(jq_bash "for f in '$MEM/for_bad.md'; do printf 'plain\n' > \"\$f\"; done")"
pass_case "17ai: Bash single-item for valid frontmatter" \
  "$(jq_bash "for f in '$MEM/for_ok.md'; do printf '---\nwhy-memory: single for reason\n---\n' > \"\$f\"; done")"
pass_case "17aj: Bash multi-item for fails open" \
  "$(jq_bash "for f in '$MEM/for_m1.md' '$MEM/for_m2.md'; do printf 'plain\n' > \"\$f\"; done")"

# M2: export and unset tracking
block_case "17ak: Bash export var plain write" \
  "$(jq_bash "export MF='$MEM/exp_bad.md'; printf 'plain\n' > \"\$MF\"")"
pass_case "17al: Bash export var valid frontmatter" \
  "$(jq_bash "export MF='$MEM/exp_ok.md'; printf '---\nwhy-memory: exported var reason\n---\n' > \"\$MF\"")"
pass_case "17am: Bash unset var fails open" \
  "$(jq_bash "export MF='$MEM/uns_ok.md'; unset MF; printf 'plain\n' > \"\$MF\"")"
block_case "17an: Bash unset unrelated var keeps tracked target" \
  "$(jq_bash "MF='$MEM/uns_other_bad.md'; unset OTHER; printf 'plain\n' > \"\$MF\"")"

# L2: builtin redirects
block_case "17ao: Bash cd redirect creates new memory file" \
  "$(jq_bash "cd . > '$MEM/cd_bad.md'")"
pass_case "17ap: Bash cd redirect to existing memory file" \
  "$(jq_bash "cd . > '$MEM/existing.md'")"
pass_case "17aq: Bash cd redirect evaluated with pre-cd cwd" \
  "$(jq_bash "cd '$MEM' > '$TMP/elsewhere/pre_cd.md'")"

# L3: touch
block_case "17ar: Bash touch new memory file" \
  "$(jq_bash "touch '$MEM/t_bad.md'")"
block_case "17as: Bash touch -t timestamp new memory file" \
  "$(jq_bash "touch -t 202601010000 '$MEM/t_opt_bad.md'")"
block_case "17at: Bash touch --date= new memory file" \
  "$(jq_bash "touch --date=\"2026-01-01\" '$MEM/t_date_bad.md'")"
pass_case "17au: Bash touch existing memory file" \
  "$(jq_bash "touch '$MEM/existing.md'")"
pass_case "17av: Bash touch -c no-create" \
  "$(jq_bash "touch -c '$MEM/t_nocreate.md'")"
pass_case "17aw: Bash touch --no-create" \
  "$(jq_bash "touch --no-create '$MEM/t_nocreate2.md'")"

# L4: mv rename exemption
pass_case "17ax: Bash mv rename existing memory file exempted" \
  "$(jq_bash "mv '$MEM/legacy_no_fm.md' '$MEM/renamed_legacy.md'")"
block_case "17ay: Bash mv from outside memory dir gated" \
  "$(jq_bash "mv '$TMP/src_plain.md' '$MEM/ext_mv_bad.md'")"
block_case "17az: Bash mv from MEMORY.md gated" \
  "$(jq_bash "mv '$MEM/MEMORY.md' '$MEM/from_index.md'")"

# L5: unquoted heredoc escaped chars
pass_case "17ba: Bash unquoted heredoc escaped dollar passes" \
  "$(jq_bash "cat > '$MEM/hd_esc_ok.md' <<EOF
---
why-memory: costs \\\$5 per month
---
body
EOF")"
block_case "17bb: Bash unquoted heredoc unescaped dynamic var blocks" \
  "$(jq_bash "cat > '$MEM/hd_dyn_bad.md' <<EOF
---
why-memory: costs \$PRICE per month
---
body
EOF")"

# L6: echo -e with dynamic args
pass_case "17bc: Bash echo -e static FM + dynamic body passes" \
  "$(jq_bash "echo -e '---\nwhy-memory: echo dyn reason\n---\n' \"\$BODY\" > '$MEM/ed_ok.md'")"
block_case "17bd: Bash echo -e dynamic why-memory blocks" \
  "$(jq_bash "echo -e '---\nwhy-memory:' \"\$REASON\" '\n---' > '$MEM/ed_bad.md'")"

# L7: fd != 1/2/& and <>
block_case "17be: Bash fd 3> does not inherit stdout frontmatter" \
  "$(jq_bash "printf -- '---\nwhy-memory: fd3 reason here\n---\n' 3> '$MEM/fd3_bad.md'")"
block_case "17bf: Bash : 1<> new memory file blocks" \
  "$(jq_bash ": 1<> '$MEM/rw_bad.md'")"
pass_case "17bg: Bash printf 1<> valid frontmatter passes" \
  "$(jq_bash "printf -- '---\nwhy-memory: rw reason here\n---\n' 1<> '$MEM/rw_ok.md'")"
pass_case "17bh: Bash : 1<> existing memory file passes" \
  "$(jq_bash ": 1<> '$MEM/existing.md'")"

# L8: Write dangling symlink
block_case "17bi: Write dangling symlink plain blocks" \
  "$(jq_write "$MEM/dangling_bad.md" "$PLAIN")"
pass_case "17bj: Write dangling symlink valid frontmatter passes" \
  "$(jq_write "$MEM/dangling_ok.md" "$FM_OK")"

# --- 14. Purpose canary: a hook that always allows must fail this probe ---------------
if [ -z "${MRG_PROBE_HOOK:-}" ]; then
  mkdir -p "$TMP/stub"
  printf '#!/bin/bash\ncat >/dev/null\nexit 0\n' >"$TMP/stub/memory-route-gate.sh"
  # Absolute self path, and the stub run must fail on an assertion (FAIL [), not on
  # a launch error such as an unresolvable relative $0.
  canary_out=$(MRG_PROBE_HOOK="$TMP/stub/memory-route-gate.sh" bash "$HERE/$(basename "$0")" 2>&1)
  canary_rc=$?
  if [ "$canary_rc" -ne 0 ] && grep -qF 'FAIL [' <<<"$canary_out"; then
    ok
  else
    bad "14: purpose canary" "always-allow stub: rc=$canary_rc, no 'FAIL [' assertion line"
  fi
fi

[ "$fail" -eq 0 ] || { echo "FAIL: memory-route-gate ($fail failed, $pass passed)"; exit 1; }
echo "PASS: memory-route-gate ($pass cases)"
