#!/bin/bash
# Fixture check for .github/workflows/claude-code-review.yml: what limits the reviewer in
# both lanes. The probe pins:
#  - both lanes pass the same `settings` (PreToolUse on every tool, onFailure block) and
#    the same claude_args (closed tool list) but for the model name;
#  - the settings check and the two install steps run before the reviewer, and each lane
#    reports its refused tool calls;
#  - the repository-settings check accepts plain settings, refuses incompatible ones and
#    lists the base branch's rules files;
#  - the review guard, run through the hook command, allows the review's own calls and
#    refuses others;
#  - post-review posts only text the guard checked.
# Scripts are cut from the workflow and run on fixtures with a stub gh.
# Usage: tests/review-workflow-reviewer-guard.probe.sh   (writes only in a temp dir)

set -uo pipefail
REPO="$(CDPATH="" cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)" || exit 1
WF="$REPO/.github/workflows/claude-code-review.yml"
# shellcheck source=tests/workflow-steps.sh
. "$REPO/tests/workflow-steps.sh"
fail=0
ok() { echo "ok:   $1"; }
bad() { echo "FAIL: $1"; fail=1; }
is() { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1 (want '$2', got '$3')"; fi; }

tmp=$(mktemp -d) || exit 1
tmp=$(cd "$tmp" && pwd -P) || exit 1
trap 'rm -rf -- "$tmp"' EXIT
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1

# settings_of N, args_of N: the `settings:` block or `claude_args:` line of the Nth lane.
settings_of() {
  awk -v want="$1" '
    /^          settings: \|$/ { n++; on = (n == want); next }
    on && /[^[:space:]]/ && !/^            / { exit }
    on { sub(/^            /, ""); print }' "$WF"
}
args_of() { grep -E '^          claude_args: ' "$WF" | sed -n "$1p"; }
line_of() { grep -nxF "      - name: $1" "$WF" | cut -d: -f1; }

# --- R1. wiring ---------------------------------------------------------------
settings_of 1 >"$tmp/settings.json"
settings_of 2 >"$tmp/settings-zai.json"
if [ -s "$tmp/settings.json" ] && cmp -s "$tmp/settings.json" "$tmp/settings-zai.json"; then
  ok "R1a: both lanes pass identical settings"
else
  bad "R1a: both lanes pass identical settings"
fi
is "R1b: settings hook every tool, block on failure, and set the memory variable" true "$(jq -r '
  .env.CLAUDE_CODE_DISABLE_CLAUDE_MDS == "1"
  and (.hooks.PreToolUse | length) == 1 and .hooks.PreToolUse[0].matcher == "*"
  and (.hooks.PreToolUse[0].hooks[0]
    | .type == "command" and .onFailure == "block"
      and (.command | contains("/usr/local/lib/claude-review/review-guard.py")))' "$tmp/settings.json" 2>&1)"
# Only the model name may differ: a full id on the Anthropic lane, an alias on z.ai's.
args1=$(args_of 1)
if [ -n "$(args_of 2)" ] && [ "$(args_of 2)" = "${args1/--model claude-opus-5-5 /--model opus }" ] && [ "$(args_of 2)" != "$args1" ] &&
  [ -z "$(args_of 3)" ] &&
  grep -qF -- '--tools "Bash,Read,Write,Grep,Glob" --allowed-tools "Bash(post-review),Edit(/.review-context/review.md)"' <<<"$args1"; then
  ok "R1c: both lanes pass the same closed tool list, and only the model name differs"
else
  bad "R1c: both lanes pass the same closed tool list, and only the model name differs ($args1 | $(args_of 2))"
fi
order="$(line_of "Check the repository's Claude settings") $(line_of "Install the review guard") $(line_of "Install the posting command") $(grep -n -m1 'uses: anthropics/claude-code-action@' "$WF" | cut -d: -f1)"
# shellcheck disable=SC2086 # four line numbers, split on purpose
if [ "$(echo $order | wc -w)" = 4 ] && [ "$order" = "$(printf '%s\n' $order | sort -n | paste -sd' ')" ]; then
  ok "R1d: settings check, guard and posting command are in place before the reviewer"
else
  bad "R1d: step order (lines: $order)"
fi
if [ -n "$(line_of "Report refused tool calls")" ] && [ -n "$(line_of "Report refused tool calls (z.ai)")" ]; then
  ok "R1e: each lane reports its refused tool calls"
else
  bad "R1e: each lane reports its refused tool calls"
fi

# --- R2. repository-settings check --------------------------------------------
step_run claude-review "Check the repository's Claude settings" >"$tmp/check.sh"
n=0
# check_case LABEL WANT_RC SETUP: SETUP builds .claude in a fresh origin repository.
check_case() {
  n=$((n + 1))
  local src="$tmp/src$n" work="$tmp/work$n" rc
  git init -q -b main "$src" || exit 1
  (cd "$src" && echo x >file && eval "$3" && git add -A -f &&
    git -c user.name=p -c user.email=p@example.invalid commit -qm fixture) || exit 1
  git clone -q "$src" "$work" || exit 1
  (cd "$work" && PATH="${CHECK_PATH:-$PATH}" BASE_REF=main DEFAULT_REF=main bash "$tmp/check.sh") >"$tmp/log" 2>&1
  rc=$?
  [ "$rc" = 0 ] || rc=1
  is "$1" "$2" "$rc"
}
put() { mkdir -p .claude && printf '%s\n' "$2" >".claude/$1"; }
check_case "R2a: no .claude folder passes" 0 ':'
check_case "R2b: plain settings pass" 0 'put settings.json "{\"env\":{\"A\":\"1\"}}"'
check_case "R2c: disableAllHooks is refused" 1 'put settings.json "{\"disableAllHooks\":false}"'
check_case "R2d: the memory variable is refused" 1 'put settings.json "{\"env\":{\"CLAUDE_CODE_DISABLE_CLAUDE_MDS\":\"0\"}}"'
check_case "R2e: the personal-config variable is refused" 1 'put settings.local.json "{\"env\":{\"CLAUDE_CODE_RESTRICT_PERSONAL_CONFIG\":\"1\"}}"'
check_case "R2f: a settings file that is not plain JSON is refused" 1 'put settings.json "// note"'
check_case "R2g: .claude as a link is refused" 1 'mkdir other && ln -s other .claude'
check_case "R2h: a settings link is refused even when its target text is plain JSON" 1 'mkdir .claude && ln -s "{}" .claude/settings.json'
check_case "R2i: rules files of the base branch are listed" 0 'mkdir -p .claude/rules/sub && echo r >.claude/rules/sub/a.md && echo n >.claude/rules/b.txt'
is "R2j: the list names the markdown files only" ".claude/rules/sub/a.md" "$(cat "$tmp/work$n/.review-context/rules.txt")"
is "R2l: no homes file is staged when the base has none" absent "$([ -e "$tmp/work$n/.review-context/homes.toml" ] && echo present || echo absent)"
check_case "R2m: the base branch's homes file is staged for the reviewer" 0 'mkdir .github && echo "# base copy" >.github/homes.toml'
is "R2n: the staged homes file is the base copy" "# base copy" "$(cat "$tmp/work$n/.review-context/homes.toml" 2>&1)"
# The PR's own tree must not leak in: change the working copy, run the step again.
echo "# the PR's copy" >"$tmp/work$n/.github/homes.toml"
(cd "$tmp/work$n" && BASE_REF=main DEFAULT_REF=main bash "$tmp/check.sh") >"$tmp/log" 2>&1
is "R2o: a changed working-tree homes file does not replace the base copy" "# base copy" "$(cat "$tmp/work$n/.review-context/homes.toml" 2>&1)"
check_case "R2p: a link at the homes path is not staged" 0 'mkdir .github && ln -s elsewhere .github/homes.toml'
is "R2q: no homes file is staged for a link" absent "$([ -e "$tmp/work$n/.review-context/homes.toml" ] && echo present || echo absent)"
real_git=$(command -v git)
mkdir -p "$tmp/nolist"
printf '#!/bin/sh\n[ "$1 $2" != "ls-tree -z" ] || exit 1\nexec "%s" "$@"\n' "$real_git" >"$tmp/nolist/git"
chmod +x "$tmp/nolist/git"
CHECK_PATH="$tmp/nolist:$PATH" check_case "R2k: a failing tree listing fails the step" 1 ':'

# --- R3. review guard through the hook command --------------------------------
ws="$tmp/ws" lib="$tmp/lib" marks="$tmp/marks"
mkdir -p "$ws/.git" "$ws/.review-context" "$ws/src" "$lib" "$marks" "$tmp/bin"
echo code >"$ws/src/app.txt"
echo cfg >"$ws/.git/config"
awk '/<<.PY.$/ { on = 1; next } on && /^ *PY$/ { exit } on { sub(/^          /, ""); print }' "$WF" >"$lib/review-guard.py"
printf '%s\n' "$ws" "$marks" 7 octo/widget >"$lib/paths"
jq -r '.hooks.PreToolUse[0].hooks[0].command' "$tmp/settings.json" |
  sed "s|/usr/local/lib/claude-review|$lib|g" >"$tmp/hook.sh"
# hook TOOL INPUT_JSON [VARIABLE_VALUE]: exit status of the hook command.
hook() {
  jq -cn --arg cwd "$ws" --arg tool "$1" --argjson input "$2" \
    '{hook_event_name: "PreToolUse", cwd: $cwd, tool_name: $tool, tool_input: $input}' |
    CLAUDE_CODE_DISABLE_CLAUDE_MDS="${3-1}" sh "$tmp/hook.sh" >"$tmp/log" 2>&1
  echo $?
}
is "R3a: Read of a checkout file is allowed" 0 "$(hook Read '{"file_path":"src/app.txt"}')"
is "R3b: Read inside .git is refused" 2 "$(hook Read '{"file_path":".git/config"}')"
is "R3c: Read outside the checkout is refused" 2 "$(hook Read '{"file_path":"/etc/hostname"}')"
is "R3d: Grep with an extension glob is allowed" 0 "$(hook Grep '{"pattern":"x","glob":"**/*.ts"}')"
is "R3e: Grep with a broader glob is refused" 2 "$(hook Grep '{"pattern":"x","glob":"**/*"}')"
is "R3f: Glob below the top is allowed" 0 "$(hook Glob '{"pattern":"src/*"}')"
is "R3g: Glob at the top is refused" 2 "$(hook Glob '{"pattern":"**/*"}')"
is "R3h: Bash other than post-review is refused" 2 "$(hook Bash '{"command":"ls"}')"
is "R3i: a tool outside the list is refused" 2 "$(hook WebFetch '{"url":"https://example.invalid"}')"
is "R3j: without the memory variable every call is refused" 2 "$(hook Read '{"file_path":"src/app.txt"}' 0)"
is "R3k: null optional arguments count as omitted" 0 "$(hook Grep '{"pattern":"x","path":null,"glob":null,"type":null}')"
is "R3l: a null required argument is refused" 2 "$(hook Read '{"file_path":null}')"
# Pins: a dispatched run keeps the PR's tree in pr-tree/, without its .git.
mkdir -p "$ws/pr-tree/src" "$tmp/elsewhere"
echo code >"$ws/pr-tree/src/x" && echo code >"$ws/pr-tree/src/x.sh" && echo secret >"$tmp/elsewhere/file"
ln -s "$tmp/elsewhere/file" "$ws/pr-tree/src/out"
is "R3m: Read of a file in pr-tree is allowed" 0 "$(hook Read '{"file_path":"pr-tree/src/x"}')"
is "R3n: Grep with path pr-tree is allowed" 0 "$(hook Grep '{"pattern":"x","path":"pr-tree"}')"
is "R3o: Glob below pr-tree is allowed" 0 "$(hook Glob '{"pattern":"pr-tree/**/*.sh"}')"
is "R3p: Read through a link in pr-tree that leaves the checkout is refused" 2 "$(hook Read '{"file_path":"pr-tree/src/out"}')"

# --- R4. post-review ----------------------------------------------------------
awk '/<<.SH.$/ { on = 1; next } on && /^ *SH$/ { exit } on { sub(/^          /, ""); print }' "$WF" |
  sed "s|/usr/local/lib/claude-review|$lib|g" >"$tmp/post-review"
cat >"$tmp/bin/gh" <<EOF
#!/bin/sh
echo "\$*" >>"$tmp/calls"
[ -n "\${STUB_GH_OUT:-}" ] && printf '%s\n' "\$STUB_GH_OUT"
exit "\${STUB_GH_RC:-0}"
EOF
chmod +x "$tmp/bin/gh"
# post: exit status of post-review.
post() {
  PATH="$tmp/bin:$PATH" GH_TOKEN='' GITHUB_TOKEN='' sh "$tmp/post-review" >"$tmp/log" 2>&1
  echo $?
}
: >"$tmp/calls"
echo "Looks good." >"$ws/.review-context/review.md"
is "R4a: text the guard has not checked is refused" 1 "$(post)"
is "R4b: the guard allows post-review" 0 "$(hook Bash '{"command":"post-review"}')"
is "R4c: checked text is posted" 0 "$(post)"
is "R4d: exactly one comment call, on this PR" "pr comment 7 --repo octo/widget" "$(cut -d' ' -f1-5 "$tmp/calls")"
echo "Changed." >>"$ws/.review-context/review.md"
is "R4e: text changed after the check is refused" 1 "$(post)"
is "R4f: a refused post makes no further call" 1 "$(grep -c . "$tmp/calls")"

# post_text TEXT: exit status of post-review for TEXT, checked by the guard first.
post_text() {
  printf '%s\n' "$1" >"$ws/.review-context/review.md"
  hook Bash '{"command":"post-review"}' >/dev/null
  post
}
filler=abcdefghijklmnopqrstuvwxyz
is "R4g: a file name holding a token-like run inside a word is posted" 0 "$(post_text "see highs_and_lows_summary_of_the_change.md")"
is "R4h: a bare token shape is refused" 1 "$(post_text "ghs_$filler")"
is "R4i: a token shape after punctuation is refused" 1 "$(post_text "x=ghp_$filler")"
is "R4j: a basic auth header is refused in any case" 1 "$(post_text "authorization: Basic $filler")"

# R4k-R4n: post-review records exact posted bytes and comment id only after gh succeeds.
rm -f "$marks/posted.md" "$marks/posted-id"
rc=$(STUB_GH_OUT="https://github.com/octo/widget/pull/7#issuecomment-98765" post_text "Posted one.")
is "R4k: post-review succeeds and records exact posted bytes" "0:Posted one." "$rc:$(cat "$marks/posted.md" 2>/dev/null)"
is "R4l: post-review extracts numeric comment id from URL" "98765" "$(cat "$marks/posted-id" 2>/dev/null)"
rc=$(STUB_GH_OUT="" post_text "Posted two.")
is "R4m: post-review without URL clears stale posted-id and updates posted.md" "0:Posted two.:absent" \
  "$rc:$(cat "$marks/posted.md" 2>/dev/null):$([ -e "$marks/posted-id" ] && echo present || echo absent)"
rm -f "$marks/posted.md" "$marks/posted-id"
rc=$(STUB_GH_RC=1 STUB_GH_OUT="https://github.com/octo/widget/pull/7#issuecomment-55555" post_text "Should fail.")
is "R4n: failing gh writes neither posted.md nor posted-id" "1:absent:absent" \
  "$rc:$([ -e "$marks/posted.md" ] && echo present || echo absent):$([ -e "$marks/posted-id" ] && echo present || echo absent)"

[ "$fail" = 0 ] && echo "review-workflow-reviewer-guard: all checks passed"
exit "$fail"
