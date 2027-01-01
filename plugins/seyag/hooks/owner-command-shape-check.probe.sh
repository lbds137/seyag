#!/bin/bash
# Fixture check for owner-command-shape-check.sh and lib/owner_command_shape.py.
# Usage: plugins/seyag/hooks/owner-command-shape-check.probe.sh   (from anywhere)

set -uo pipefail

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
HOOK="$SCRIPT_DIR/owner-command-shape-check.sh"
RUN="$SCRIPT_DIR/run.sh"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
export PYTHONDONTWRITEBYTECODE=1
export XDG_STATE_HOME="$TMP/state"
export XDG_CACHE_HOME="$TMP/cache"
export SYG_CONFIG=0

fail=0
TX="$TMP/tx.jsonl"
printf '%s\n' '{"type":"user","isMeta":null,"message":{"content":"go"}}' >"$TX"
mkdir -p "$TMP/proj"

report() { # $1=expected $2=got $3=label
  if [ "$2" != "$1" ]; then echo "FAIL [$2≠$1]: $3"; fail=1; else echo "ok:   [$2] $3"; fi
}

stop() { # $1=expected_exit $2=label $3=text $4=stop_hook_active
  jq -nc --arg t "$TX" --arg m "$3" --argjson a "${4:-false}" \
    '{hook_event_name:"Stop", stop_hook_active:$a, transcript_path:$t, last_assistant_message:$m}' |
    bash "$HOOK" >/dev/null 2>&1
  report "$1" "$?" "Stop: $2"
}

raw() { # $1=expected_exit $2=label $3=hook_input_json
  bash "$HOOK" <<<"$3" >/dev/null 2>&1
  report "$1" "$?" "$2"
}

# ── True catches (rc 2) ──────────────────────────────────────────────────────
# shellcheck source=tests/deep-line-row.sh
. "$SCRIPT_DIR/../../../tests/deep-line-row.sh" || { echo "FAIL: cannot source tests/deep-line-row.sh"; exit 1; }

stop 2 "multi-line ! paste in untagged fence" $'```\n! cd /tmp\n! ls -la\n```'

stop 2 "! heredoc in bash fence" $'```bash\n! cat <<\'EOF\' > /tmp/payload.txt\nhello\nEOF\n```'

stop 2 "Run this: + bash multi-line" $'Run this:\n```bash\necho one\necho two\n```'

stop 2 "Run this: + blank line + bash multi-line" $'Run this:\n\n```bash\necho one\necho two\n```'

stop 2 "Paste this in your terminal: + sh heredoc" $'Paste this in your terminal:\n```sh\ncat <<\'EOF\' > out.txt\nbody\nEOF\n```'

stop 2 "backslash-continued multi-line ! command" $'```\n! curl -X POST https://example.com \\\n  -d \'{"a":1}\'\n```'

stop 2 "multi-line python3 -c inside bash after Run this:" $'Run this:\n```bash\npython3 -c \'\nprint("hi")\n\'\n```'

stop 2 "tilde fence ~~~bash after Ready command:" $'Ready command:\n~~~bash\necho one\necho two\n~~~'

stop 2 "zsh language tag after Here's the command to run:" $'Here\'s the command to run:\n```zsh\necho one\necho two\n```'

stop 2 "shell language tag after Here's the command to run:" $'Here\'s the command to run:\n```shell\necho one\necho two\n```'

stop 2 "console language tag after Here's the command to run:" $'Here\'s the command to run:\n```console\necho one\necho two\n```'

stop 2 "bold **Run this:** intro" $'**Run this:**\n```bash\necho one\necho two\n```'

stop 2 "Run this to check the output: (not an output block)" $'Run this to check the output:\n```bash\necho one\necho two\n```'

# Transcript fallback (no last_assistant_message) + deep line row.
BAD_MSG=$'Run this:\n```bash\necho one\necho two\n```'
BADTX="$TMP/bad.jsonl"
{ cat "$TX"; jq -nc --arg m "$BAD_MSG" '{type:"assistant",message:{content:[{type:"text",text:$m}]}}'; } >"$BADTX"
raw 2 "Stop: bad command only in transcript blocks" \
  "$(jq -nc --arg t "$BADTX" '{hook_event_name:"Stop", transcript_path:$t}')"
deep_row "Stop: deep line between good lines still blocks" 2 "$BADTX" \
  '{"hook_event_name":"Stop","stop_hook_active":false,"transcript_path":"TX"}'

# Banner checks (title, reason, 160-char preview truncation, fix text, rule cite, retry line).
LONG_LINE="echo $(printf 'x%.0s' $(seq 1 220))"
LONG_MSG=$'Run this:\n```bash\n'"$LONG_LINE"$'\necho two\n```'
BANNER=$(jq -nc --arg t "$TX" --arg m "$LONG_MSG" \
  '{hook_event_name:"Stop", transcript_path:$t, last_assistant_message:$m}' | bash "$HOOK" 2>&1 >/dev/null)
if grep -qF 'OWNER COMMAND SHAPE' <<<"$BANNER" \
  && grep -qF '2 command lines:' <<<"$BANNER" \
  && grep -qF "${LONG_LINE:0:160}" <<<"$BANNER" \
  && ! grep -qF "${LONG_LINE:0:161}" <<<"$BANNER" \
  && grep -qF 'Write the script or payload to a file' <<<"$BANNER" \
  && grep -qF 'rules/core.md' <<<"$BANNER" \
  && grep -qF 'The next stop passes; this check fires once per turn.' <<<"$BANNER"; then
  echo "ok:   banner carries title, reason, 160-char preview, fix, rule citation and retry line"
else
  echo "FAIL: banner missing expected content"; echo "$BANNER"; fail=1
fi

# ── Pass rows (rc 0) ─────────────────────────────────────────────────────────
stop 0 "single-line ! command" $'```\n! git pull --ff-only\n```'

stop 0 "single-line bash command with &&" $'Run this:\n```bash\ncd /tmp && ls -la\n```'

stop 0 "single-line here-string <<<" $'Run this:\n```bash\njq . <<<\'{"a":1}\'\n```'

stop 0 "single-line quoted << and arithmetic shift" $'Run this:\n```bash\necho "a << b" && echo $((1 << 4))\n```'

stop 0 "comment line plus one command line" $'Run this:\n```bash\n# check status\ngit status\n```'

stop 0 "quoted log excerpt untagged" $'Log excerpt:\n```\n! first line\n! second line\n```'

stop 0 "quoted log excerpt in text fence" $'```text\n! first line\n! second line\n```'

stop 0 "quoted log excerpt in log fence" $'```log\nRun failed:\nline 2\n```'

stop 0 "multi-line bash with no run intro" $'Here is what the script contains:\n```bash\necho one\necho two\n```'

stop 0 "negative intro: For example:" $'For example:\n```bash\necho one\necho two\n```'

stop 0 "negative intro: Do not run this:" $'Do not run this:\n```bash\necho one\necho two\n```'

stop 0 "negative intro: Expected output when you run this:" $'Expected output when you run this:\n```bash\necho one\necho two\n```'

stop 0 "negative intro: Here is the output:" $'Here is the output:\n```bash\necho one\necho two\n```'

stop 0 "negative intro: Log excerpt:" $'Log excerpt:\n```bash\necho one\necho two\n```'

# a dotted e.g. never splits off, wherever it sits in the sentence.
stop 0 "negative intro: e.g. run this:" $'e.g. run this:\n```bash\necho one\necho two\n```'

stop 0 "negative intro: trailing e.g.: on a bang block" $'Commands, e.g.:\n```\n! cd /tmp\n! ls -la\n```'

stop 0 "negative intro: mid-sentence e.g. before run this:" $'Check it with a probe, e.g. run this:\n```bash\necho one\necho two\n```'

stop 0 "negative intro: e.g. ends its line, run intro next line" $'Run the checks, e.g.\nrun this:\n```bash\necho one\necho two\n```'

# stop_found LABEL TEXT PATTERN...: like stop 2, then each pattern must appear
# in the hook's stderr (the Found: list).
stop_found() { # $1=label $2=text $3...
  local label="$1" text="$2" pat out rc
  shift 2
  out=$(jq -nc --arg t "$TX" --arg m "$text" --argjson a false \
    '{hook_event_name:"Stop", stop_hook_active:$a, transcript_path:$t, last_assistant_message:$m}' |
    bash "$HOOK" 2>&1 >/dev/null)
  rc=$?
  report 2 "$rc" "Stop: $label"
  for pat in "$@"; do
    case $out in *"$pat"*) : ;; *)
      echo "FAIL [stderr misses '$pat']: $label"; fail=1 ;;
    esac
  done
}

# bounds pinned as found: console output lines count as commands
# (the low-2 fix will change this row), 4+-space indented fences are not
# parsed (low 4), two flagged blocks both reach Found:, and a `(`-led bang
# line still counts as a handoff: _BANG_START_RE bundles `(` into the token,
# so the bare `(` in _NEGATION_TOKENS only sees a spaced `! ( cmd`.
stop 2 "console fence with output lines counts them (rides #1014 low 2)" \
  $'Run this in your terminal:\n```console\n$ echo one\none\n$ echo two\ntwo\n```'

stop 0 "4+-space indented fence is not parsed (rides #1014 low 4)" \
  $'Run this:\n    ```bash\n    echo one\n    echo two\n    ```'

stop_found "two flagged blocks both reach Found:" \
  $'```\n! cat <<\'EOF\' > /tmp/payload.txt\nhello\nEOF\n```\nand\n```bash\n! cd /tmp\n! ls -la\n```' \
  'heredoc + 3 command lines' '2 command lines'

stop 2 "! (cd x && ls): _BANG_START_RE bundles ( into the token, so the bare ( in _NEGATION_TOKENS never sees it" \
  $'```\n! (cd x && ls)\n! echo done\n```'

stop 0 "non-shell fence: python" $'Run this:\n```python\nprint(1)\nprint(2)\n```'
stop 0 "non-shell fence: json" $'Run this:\n```json\n{"a": 1,\n"b": 2}\n```'
stop 0 "non-shell fence: diff" $'Run this:\n```diff\n-old\n+new\n```'
stop 0 "non-shell fence: yaml" $'Run this:\n```yaml\na: 1\nb: 2\n```'
stop 0 "non-shell fence: markdown" $'Run this:\n```markdown\n# h\nbody\n```'

stop 0 "untagged multi-line fence without ! even after Run this:" $'Run this:\n```\necho one\necho two\n```'

stop 0 "blockquote > Run this: before multi-line bash" $'> Run this:\n```bash\necho one\necho two\n```'

stop 0 "short quoted mention of run this" $'The hook checks "run this" blocks.\n```bash\necho one\necho two\n```'

stop 0 "inline backtick mention of run this" $'The hook checks `run this` blocks.\n```bash\necho one\necho two\n```'

stop 0 "stop_hook_active passes" "$BAD_MSG" true

stop 0 "shell negation ! [ -f foo ] without run intro" $'```bash\n! [ -f foo ]\necho ok\n```'

stop 0 "unclosed fence at EOF passes" $'Run this:\n```bash\necho one\necho two'

# Signed-empty thinking closing passes (no last_assistant_message).
EMPTYTX="$TMP/empty.jsonl"
{ cat "$TX"; jq -nc '{type:"assistant",message:{content:[{type:"thinking",thinking:""}]}}'; } >"$EMPTYTX"
raw 0 "Stop: signed-empty thinking closing passes" \
  "$(jq -nc --arg t "$EMPTYTX" '{hook_event_name:"Stop", transcript_path:$t}')"

# Missing/unreadable transcript with blank LAM passes.
raw 0 "Stop: missing transcript with blank LAM passes" \
  "$(jq -nc --arg t "$TMP/absent.jsonl" '{hook_event_name:"Stop", transcript_path:$t, last_assistant_message:""}')"

# Missing transcript with non-blank LAM still catches.
raw 2 "Stop: missing transcript with bad LAM still catches" \
  "$(jq -nc --arg t "$TMP/absent.jsonl" --arg m "$BAD_MSG" '{hook_event_name:"Stop", transcript_path:$t, last_assistant_message:$m}')"

# ── run.sh opt-in / headless wiring ──────────────────────────────────────────
PAYLOAD=$(jq -nc --arg t "$TX" --arg m "$BAD_MSG" \
  '{hook_event_name:"Stop", stop_hook_active:false, transcript_path:$t, last_assistant_message:$m}')

run_via_runsh() { # $1=expected_exit $2=label [VAR=VALUE...]
  local want=$1 label=$2 rc
  shift 2
  env -u SYG_PROFILE -u SYG_ENABLE -u SYG_DISABLE -u CLAUDE_CODE_ENTRYPOINT -u SYG_ROLE_HEADLESS -u SYG_PY_CACHE_ARG \
    SYG_CONFIG=0 CLAUDE_PROJECT_DIR="$TMP/proj" XDG_CACHE_HOME="$TMP/cache" XDG_STATE_HOME="$TMP/state" \
    "$@" bash "$RUN" owner-command-shape-check <<<"$PAYLOAD" >/dev/null 2>&1
  rc=$?
  report "$want" "$rc" "run.sh: $label"
}

run_via_runsh 0 "opt-in off by default"
run_via_runsh 2 "SYG_ENABLE=owner-command-shape enables it" SYG_ENABLE=owner-command-shape
run_via_runsh 2 "SYG_ENABLE=owner-command-shape-check enables it" SYG_ENABLE=owner-command-shape-check
run_via_runsh 0 "SYG_DISABLE wins over SYG_ENABLE" SYG_ENABLE=owner-command-shape SYG_DISABLE=owner-command-shape
run_via_runsh 0 "headless sdk-cli skips it even with SYG_ENABLE" CLAUDE_CODE_ENTRYPOINT=sdk-cli SYG_ENABLE=owner-command-shape
run_via_runsh 0 "headless SYG_ROLE_HEADLESS=1 skips it even with SYG_ENABLE" SYG_ROLE_HEADLESS=1 SYG_ENABLE=owner-command-shape

[ "$fail" = 0 ] && echo "ALL PASS" || { echo "FAILURES"; exit 1; }
