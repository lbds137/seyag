#!/bin/bash
# Fixture check for bin/agy-plugin-build: the generated native agy tree (manifest,
# hooks.json, always-on core rule, agent model tiers), the PreToolUse guard it
# wires (deny/allow through the generated command), and every refusal.
# Usage: tests/agy-plugin-build.probe.sh   (from anywhere)

set -uo pipefail
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BIN="$REPO/plugins/seyag/bin/agy-plugin-build"
SRC="$REPO/plugins/seyag"
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
fail=0
ok() { echo "ok:   $1"; }
bad() { echo "FAIL: $1"; fail=1; }

before=$(git -C "$REPO" status --porcelain -- plugins/seyag 2>/dev/null)

# a. a clean build succeeds and reports itself on the last stdout line.
out=$("$BIN" "$T/out" 2>"$T/err"); rc=$?
last=$(printf '%s\n' "$out" | tail -n 1)
case "$last" in
  "built $T/out (seyag "*) [ "$rc" = 0 ] && ok "build exits 0 and reports the output dir" || bad "build rc=$rc" ;;
  *) bad "build: rc=$rc last line: $last (stderr: $(cat "$T/err"))" ;;
esac

# b. plugin.json: exactly the four keys agy keeps, version from the Claude manifest.
src_version=$(jq -r '.version' "$SRC/.claude-plugin/plugin.json")
if [ "$(jq -c 'keys' "$T/out/plugin.json" 2>/dev/null)" = '["author","description","name","version"]' ] \
  && [ "$(jq -r '.version' "$T/out/plugin.json" 2>/dev/null)" = "$src_version" ] \
  && [ "$(jq -r '.author | type' "$T/out/plugin.json" 2>/dev/null)" = string ]; then
  ok "plugin.json has exactly author,description,name,version with the source version"
else
  bad "plugin.json keys/version: $(cat "$T/out/plugin.json" 2>&1 | head -c 300)"
fi

# c. hooks.json: five agy events, every command carries --harness agy.
if [ "$(jq -c '.seyag | keys' "$T/out/hooks.json" 2>/dev/null)" = '["PostToolUse","PreInvocation","PreToolUse","SessionStart","Stop"]' ] \
  && jq -e '[.. | .command? // empty] | length == 5 and all(contains("--harness agy") and startswith("bash ./hooks/run.sh"))' \
    "$T/out/hooks.json" >/dev/null 2>&1; then
  ok "hooks.json holds the five agy events, each command with --harness agy"
else
  bad "hooks.json events/commands: $(head -c 300 "$T/out/hooks.json" 2>&1)"
fi

# d. core.md: three frontmatter lines, then the source byte for byte.
core="$T/out/rules/core.md"
if [ "$(sed -n 1p "$core")" = '---' ] && [ "$(sed -n 2p "$core")" = 'trigger: always_on' ] \
  && [ "$(sed -n 3p "$core")" = '---' ] && tail -n +4 "$core" | cmp -s - "$SRC/rules/core.md"; then
  ok "core.md gains always_on frontmatter; the body is unchanged"
else
  bad "core.md head: $(head -n 4 "$core" 2>&1)"
fi

# e. implementer model mapped in the copy, untouched in the source.
if awk 'NR==1{next} /^---$/{exit} /^model: pro$/{f=1} END{exit !f}' "$T/out/agents/implementer.md" \
  && awk 'NR==1{next} /^---$/{exit} /^model: opus$/{f=1} END{exit !f}' "$SRC/agents/implementer.md"; then
  ok "implementer.md: model opus -> pro in the build, source keeps opus"
else
  bad "implementer.md model: $(grep -n '^model:' "$T/out/agents/implementer.md" 2>&1)"
fi

# f. no bytecode cache copied: build from a copy of the plugin seeded with one
# (a clean checkout has none, so building the real tree would pass vacuously).
cp -a "$SRC" "$T/src" && mkdir -p "$T/src/hooks/lib/__pycache__" && : >"$T/src/hooks/lib/__pycache__/x.pyc"
"$T/src/bin/agy-plugin-build" "$T/out-pyc" >/dev/null 2>&1
n=$(find "$T/out-pyc" -name __pycache__ 2>/dev/null | wc -l)
[ -f "$T/out-pyc/plugin.json" ] && [ "$n" = 0 ] && ok "no __pycache__ in the build" || bad "$n __pycache__ entries under the build (or the seeded build failed)"

# g/h. the generated PreToolUse command, run as agy runs it (cwd = plugin folder).
cmd=$(jq -r '.seyag.PreToolUse[0].hooks[0].command' "$T/out/hooks.json" 2>/dev/null)
mkdir -p "$T/proj" "$T/home"
hook() { # $1 CommandLine → sets HRC, HOUT
  local payload
  payload=$(jq -nc --arg cwd "$T/proj" --arg c "$1" \
    '{hookEventName: "PreToolUse", conversationId: "c1", cwd: $cwd, toolCall: {id: "i1", name: "run_command", args: {CommandLine: $c}}}')
  HOUT=$(cd "$T/out" && printf '%s' "$payload" \
    | env -u SYG_ALLOW_ENV_PRINT HOME="$T/home" SYG_STATE_DIR="$T/state" bash -c "$cmd" 2>/dev/null)
  HRC=$?
}
hook env
if [ "$HRC" = 0 ] && [ "$(jq -r '.decision' <<<"$HOUT" 2>/dev/null)" = deny ]; then
  ok "generated PreToolUse hook denies env"
else
  bad "generated PreToolUse hook denies env: rc=$HRC out=$HOUT"
fi
hook ls
if [ "$HRC" = 0 ] && [ "$(jq -r '.decision' <<<"$HOUT" 2>/dev/null)" = allow ]; then
  ok "generated PreToolUse hook allows ls"
else
  bad "generated PreToolUse hook allows ls: rc=$HRC out=$HOUT"
fi

# i. usage errors and the empty-dir case.
"$BIN" "$T/out" >/dev/null 2>&1; rc1=$?
"$BIN" >/dev/null 2>&1; rc2=$?
"$BIN" a b >/dev/null 2>&1; rc3=$?
mkdir "$T/empty"
"$BIN" "$T/empty" >/dev/null 2>&1; rc4=$?
if [ "$rc1" = 2 ] && [ "$rc2" = 2 ] && [ "$rc3" = 2 ] && [ "$rc4" = 0 ] && [ -f "$T/empty/plugin.json" ]; then
  ok "non-empty OUT, no args, two args exit 2; an empty dir succeeds"
else
  bad "usage rcs: non-empty=$rc1 no-args=$rc2 two-args=$rc3 empty-dir=$rc4"
fi
"$BIN" -h >/dev/null 2>&1; rch=$?
[ "$rch" = 0 ] && ok "-h exits 0" || bad "-h rc=$rch"

# j. build errors name the file: an unknown model, then core.md that already has frontmatter.
mkfx() { # $1 dir
  mkdir -p "$1/.claude-plugin" "$1/bin" "$1/rules" "$1/agents"
  printf '{"name":"fx","version":"0.0.1","description":"fixture","author":{"name":"nobody"}}\n' >"$1/.claude-plugin/plugin.json"
  cp "$BIN" "$1/bin/agy-plugin-build"
  printf '# Core\nfixture\n' >"$1/rules/core.md"
}
mkfx "$T/fx"
printf -- '---\nname: a\nmodel: gpt-9\n---\nbody\n' >"$T/fx/agents/a.md"
"$T/fx/bin/agy-plugin-build" "$T/out3" >/dev/null 2>"$T/err3"; rc=$?
if [ "$rc" = 1 ] && grep -q 'a\.md' "$T/err3" && grep -q 'gpt-9' "$T/err3"; then
  ok "unknown agent model exits 1 naming the file and value"
else
  bad "unknown model: rc=$rc stderr=$(cat "$T/err3")"
fi
mkfx "$T/fx2"
printf -- '---\ntrigger: manual\n---\n# Core\n' >"$T/fx2/rules/core.md"
"$T/fx2/bin/agy-plugin-build" "$T/out4" >/dev/null 2>"$T/err4"; rc=$?
if [ "$rc" = 1 ] && grep -q 'already has frontmatter' "$T/err4"; then
  ok "core.md with frontmatter exits 1"
else
  bad "core.md frontmatter: rc=$rc stderr=$(cat "$T/err4")"
fi
# A model value outside the frontmatter block is left alone.
mkfx "$T/fx3"
printf -- '---\nname: b\nmodel: sonnet\n---\nmodel: gpt-9\n' >"$T/fx3/agents/b.md"
"$T/fx3/bin/agy-plugin-build" "$T/out5" >/dev/null 2>&1; rc=$?
if [ "$rc" = 0 ] && grep -q '^model: flash$' "$T/out5/agents/b.md" && grep -q '^model: gpt-9$' "$T/out5/agents/b.md"; then
  ok "only the frontmatter model line is rewritten (sonnet -> flash)"
else
  bad "frontmatter-only rewrite: rc=$rc $(cat "$T/out5/agents/b.md" 2>&1)"
fi

# l. agy reads plugin hooks only from the root hooks.json, so the Claude Code
# hooks/hooks.json is dropped from the build; run.sh still reads hooks/events.json.
if [ ! -e "$T/out/hooks/hooks.json" ] && [ -f "$T/out/hooks/run.sh" ] && [ -f "$T/out/hooks/events.json" ] && [ -f "$SRC/hooks/hooks.json" ]; then
  ok "built tree has no hooks/hooks.json; hooks/run.sh and events.json remain; source keeps hooks.json"
else
  bad "hooks in the build: $(ls "$T/out/hooks" 2>&1 | tr '\n' ' ')"
fi

# m. reviewer's tools map to agy's names in first-appearance order, each name once.
rev="$T/out/agents/reviewer.md"
if [ "$(grep -Fxc 'tools: [read_file, run_command, manage_task, write_file, edit_file]' "$rev")" = 1 ]; then
  ok "reviewer.md tools map to agy's names"
else
  bad "reviewer.md tools: $(grep -n '^tools:' "$rev" 2>&1)"
fi

# n. an agent without a tools line gets agy's full list, and mainAgent and subagent
# inside the frontmatter; the body is unchanged.
imp="$T/out/agents/implementer.md"
fm() { awk 'NR == 1 { next } /^---$/ { exit } { print }' "$1"; }
body() { awk 'c >= 2 { print } /^---$/ { c++ }' "$1"; }
impfm=$(fm "$imp")
if grep -Fxq 'tools: [read_file, edit_file, write_file, run_command, manage_task, search_web]' <<<"$impfm" \
  && grep -Fxq 'mainAgent: false' <<<"$impfm" && grep -Fxq 'subagent: true' <<<"$impfm" \
  && body "$imp" | cmp -s - <(body "$SRC/agents/implementer.md"); then
  ok "implementer.md: agy's full tool list, mainAgent false and subagent true in the frontmatter; body unchanged"
else
  bad "implementer.md frontmatter: $impfm"
fi

# o. tools and subagent fixtures (invented names).
mkfx "$T/fx6"
cat >"$T/fx6/agents/f.md" <<'EOF'
---
name: f
tools: ["Read", 'Bash', Grep]
---
body
EOF
"$T/fx6/bin/agy-plugin-build" "$T/out6" >/dev/null 2>&1; rc=$?
if [ "$rc" = 0 ] && grep -Fxq 'tools: [read_file, run_command, manage_task]' "$T/out6/agents/f.md"; then
  ok "a flow list with quoted names maps to agy's names"
else
  bad "flow list: rc=$rc $(cat "$T/out6/agents/f.md" 2>&1)"
fi

mkfx "$T/fx7"
cat >"$T/fx7/agents/g.md" <<'EOF'
---
name: g
tools: Read, Fetch
---
body
EOF
"$T/fx7/bin/agy-plugin-build" "$T/out7" >/dev/null 2>"$T/err7"; rc=$?
if [ "$rc" = 1 ] && grep -q 'g\.md' "$T/err7" && grep -q 'Fetch' "$T/err7"; then
  ok "an unknown tool name exits 1 naming the file and the value"
else
  bad "unknown tool: rc=$rc stderr=$(cat "$T/err7")"
fi

mkfx "$T/fx8"
cat >"$T/fx8/agents/h.md" <<'EOF'
---
name: h
tools:
  - Read
  - Bash
---
body
EOF
"$T/fx8/bin/agy-plugin-build" "$T/out8" >/dev/null 2>"$T/err8"; rc=$?
if [ "$rc" = 1 ] && grep -q 'h\.md' "$T/err8" && grep -q 'one line' "$T/err8"; then
  ok "an empty tools value with a block list exits 1 asking for one line"
else
  bad "empty tools: rc=$rc stderr=$(cat "$T/err8")"
fi

mkfx "$T/fx9"
cat >"$T/fx9/agents/i.md" <<'EOF'
---
name: i
---
tools: Read
EOF
"$T/fx9/bin/agy-plugin-build" "$T/out9" >/dev/null 2>&1; rc=$?
fm9=$(fm "$T/out9/agents/i.md")
if [ "$rc" = 0 ] && grep -Fxq 'tools: Read' "$T/out9/agents/i.md" \
  && [ "$(grep -c '^tools: ' <<<"$fm9")" = 1 ] && grep -Fxq 'tools: [read_file, edit_file, write_file, run_command, manage_task, search_web]' <<<"$fm9"; then
  ok "a tools line in the body is left alone; the frontmatter gets the full list"
else
  bad "body tools line: rc=$rc $(cat "$T/out9/agents/i.md" 2>&1)"
fi

mkfx "$T/fx10"
cat >"$T/fx10/agents/j.md" <<'EOF'
---
name: j
subagent: true
---
body
EOF
"$T/fx10/bin/agy-plugin-build" "$T/out10" >/dev/null 2>&1; rc=$?
fm10=$(fm "$T/out10/agents/j.md")
if [ "$rc" = 0 ] && [ "$(grep -c '^subagent:' <<<"$fm10")" = 1 ] && grep -Fxq 'mainAgent: false' <<<"$fm10"; then
  ok "an existing subagent key is not written twice; mainAgent is still added"
else
  bad "subagent key: rc=$rc $(cat "$T/out10/agents/j.md" 2>&1)"
fi

# p. agy's own strict validator, when agy is on PATH.
if command -v agy >/dev/null 2>&1; then
  if agy plugin validate "$T/out" --strict >"$T/validate.out" 2>"$T/validate.err"; then
    ok "agy plugin validate --strict passes on the build"
  else
    bad "agy plugin validate --strict: $(cat "$T/validate.err" "$T/validate.out" 2>&1)"
  fi
else
  echo "skip: agy is not on PATH; agy plugin validate --strict not run"
fi

# k. the source tree is untouched by every run above.
after=$(git -C "$REPO" status --porcelain -- plugins/seyag 2>/dev/null)
[ "$before" = "$after" ] && ok "the source tree is untouched" || bad "git status of plugins/seyag changed during the runs"

exit $fail
