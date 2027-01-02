#!/usr/bin/env bash
# Probe for env-print-guard.sh.
# Exercises bulk env/printenv/set dumps, downstream names-only selector
# allowlist, value-preserving filter rejections, pure-transform intermediate
# segments, jq bulk vs specific/keys reads on .env and settings.json,
# SYG_ALLOW_ENV_PRINT=1 bypass, and fail-open behavior on shapes outside
# command_pipelines.

set -uo pipefail

HOOK="$(cd "$(dirname "$0")" && pwd)/env-print-guard.sh"

pass=0
fail=0

PROBE_TMP=$(mktemp -d)
trap 'rm -rf "$PROBE_TMP" "${TROW:-}"' EXIT

payload_for() {
  jq -nc --arg cmd "$1" '{tool_name:"Bash",cwd:"/tmp/proj",tool_input:{command:$cmd}}'
}

CASE_KIND=()
CASE_LABEL=()
CASE_INPUT=()
CASE_REASON=()
CURRENT_OVERLAY=""

_build_ndjson() {
  local in_bin="$1" ndjson="$2"
  python3 -I -B - "$in_bin" "$ndjson" <<'PY'
import json
import sys

raw = open(sys.argv[1], "rb").read().split(b"\0")
pairs = raw[:-1]
with open(sys.argv[2], "w", encoding="utf-8") as out:
    for i in range(0, len(pairs), 2):
        kind = pairs[i].decode("utf-8")
        val = pairs[i + 1].decode("utf-8")
        if kind == "deny_payload":
            out.write(val + "\n")
        else:
            out.write(
                json.dumps(
                    {
                        "tool_name": "Bash",
                        "cwd": "/tmp/proj",
                        "tool_input": {"command": val},
                    },
                    separators=(",", ":"),
                )
                + "\n"
            )
PY
}

_decode_records() {
  local rec_file="$1" dec_file="$2"
  python3 -I -B - "$rec_file" "$dec_file" <<'PY'
import base64
import sys

lines = open(sys.argv[1], "rb").read().splitlines()
with open(sys.argv[2], "wb") as out:
    for line in lines:
        parts = line.split(b"\t")
        if len(parts) != 2 or parts[0] not in (b"0", b"2"):
            out.write(b"M\0\0\0" + line.replace(b"\0", b"") + b"\0")
            continue
        rc_b, b64_b = parts
        if rc_b == b"0" and b64_b != b"":
            out.write(b"M\0" + rc_b + b"\0\0" + line.replace(b"\0", b"") + b"\0")
            continue
        try:
            dec = base64.b64decode(b64_b, validate=True) if b64_b else b""
            if dec.endswith(b"\n"):
                dec = dec[:-1]
            out.write(
                b"V\0"
                + rc_b
                + b"\0"
                + b64_b.replace(b"\0", b"")
                + b"\0"
                + dec.replace(b"\0", b"")
                + b"\0"
            )
        except Exception:
            out.write(b"M\0" + rc_b + b"\0\0" + line.replace(b"\0", b"") + b"\0")
PY
}

flush_cases() {
  local n="${#CASE_KIND[@]}"
  [ "$n" -eq 0 ] && return 0

  local in_bin="$PROBE_TMP/in.bin"
  local ndjson="$PROBE_TMP/ndjson"
  local rec_file="$PROBE_TMP/rec"
  local err_file="$PROBE_TMP/err"
  local dec_file="$PROBE_TMP/dec"
  local i

  for ((i = 0; i < n; i++)); do
    printf '%s\0%s\0' "${CASE_KIND[$i]}" "${CASE_INPUT[$i]}"
  done >"$in_bin"

  _build_ndjson "$in_bin" "$ndjson"

  env -i PATH="$PATH" HOME="$HOME" PYTHONDONTWRITEBYTECODE=1 SYG_EPG_BATCH=1 SYG_EPG_TRUSTED_VARS="$CURRENT_OVERLAY" bash "$HOOK" <"$ndjson" >"$rec_file" 2>"$err_file"
  local batch_rc=$?
  local batch_err
  batch_err=$(cat "$err_file")

  _decode_records "$rec_file" "$dec_file"

  local _recs=()
  mapfile -d '' _recs <"$dec_file"
  local rec_count=$(( ${#_recs[@]} / 4 ))
  local stream_ok=1
  if [ "$batch_rc" -ne 0 ] || [ -n "$batch_err" ] || [ "$rec_count" -ne "$n" ]; then
    stream_ok=0
  fi

  local kind label reason_sub st rc err
  for ((i = 0; i < n; i++)); do
    kind="${CASE_KIND[$i]}"
    label="${CASE_LABEL[$i]}"
    reason_sub="${CASE_REASON[$i]}"
    if [ "$stream_ok" -eq 1 ]; then
      st="${_recs[$((i * 4))]}"
      rc="${_recs[$((i * 4 + 1))]}"
      err="${_recs[$((i * 4 + 3))]}"
    else
      st="M"
      rc="batch_rc=$batch_rc"
      err="${batch_err:-record_count=$rec_count/$n}"
    fi

    if [ "$kind" = "allow" ]; then
      if [ "$st" = "V" ] && [ "$rc" = "0" ] && [ -z "$err" ]; then
        pass=$((pass + 1))
      else
        echo "FAIL [$label]: expected allow (rc=0, silent), got rc=$rc stdout= stderr=$err" >&2
        fail=$((fail + 1))
      fi
    else
      if [ "$st" = "V" ] && [ "$rc" = "2" ] && [[ "$err" == *"ENV-PRINT BLOCKED"* ]] && [[ "$err" == *"$reason_sub"* ]]; then
        pass=$((pass + 1))
      else
        echo "FAIL [$label]: expected deny (rc=2, ENV-PRINT BLOCKED + '$reason_sub' on stderr, no permissionDecision in stdout), got rc=$rc stdout= stderr=$err" >&2
        fail=$((fail + 1))
      fi
    fi
  done

  CASE_KIND=()
  CASE_LABEL=()
  CASE_INPUT=()
  CASE_REASON=()
}

_queue_case() {
  local kind="$1" label="$2" input="$3" reason="$4" ov="${SYG_EPG_TRUSTED_VARS:-}"
  if [ "${#CASE_KIND[@]}" -gt 0 ] && [ "$ov" != "$CURRENT_OVERLAY" ]; then
    flush_cases
  fi
  CURRENT_OVERLAY="$ov"
  CASE_KIND+=("$kind")
  CASE_LABEL+=("$label")
  CASE_INPUT+=("$input")
  CASE_REASON+=("$reason")
}

expect_allow() {
  _queue_case "allow" "$1" "$2" ""
}

expect_deny() {
  _queue_case "deny" "$1" "$2" "$3"
}

expect_deny_payload() {
  _queue_case "deny_payload" "$1" "$2" "$3"
}

# --- Denies: direct & non-names-only pipelines ---
expect_deny "bare env" "env" "bulk environment dump via"
expect_deny "/usr/bin/env" "/usr/bin/env" "bulk environment dump via"
expect_deny "bare printenv" "printenv" "bulk environment dump via"
expect_deny "printenv -0" "printenv -0" "bulk environment dump via"
expect_deny "printenv --null" "printenv --null" "bulk environment dump via"
expect_deny "bare set" "set" "bulk environment dump via"
expect_deny "env | sort" "env | sort" "bulk environment dump via"
expect_deny "env | head -20" "env | head -20" "bulk environment dump via"
expect_deny "env | grep SECRET" "env | grep SECRET" "bulk environment dump via"
expect_deny "env | grep -oE '^.{0,3}'" "env | grep -oE '^.{0,3}'" "bulk environment dump via"
expect_deny "env | grep -o '^[^#]*'" "env | grep -o '^[^#]*'" "bulk environment dump via"
expect_deny "env | grep -oE '^[^=]+='" "env | grep -oE '^[^=]+='" "bulk environment dump via"
expect_deny "env | grep -oE '^(CLAUDE|ANTHROPIC)[A-Za-z0-9_]*'" "env | grep -oE '^(CLAUDE|ANTHROPIC)[A-Za-z0-9_]*'" "bulk environment dump via"
expect_deny "env | grep -oE '^[A-Za-z0-9_]*'" "env | grep -oE '^[A-Za-z0-9_]*'" "bulk environment dump via"
expect_deny "env | grep -oE '^X|[A-Za-z0-9_]+$'" "env | grep -oE '^X|[A-Za-z0-9_]+$'" "bulk environment dump via"
expect_deny "printenv | tr" "printenv | tr '\n' ' '" "bulk environment dump via"
expect_deny "env FOO=1 no cmd" "env FOO=1" "bulk environment dump via"
expect_deny "env with redaction sed" "env | sed 's/TOKEN=.*/TOKEN=…/'" "bulk environment dump via"
expect_deny "env with jq del" "env | jq 'del(.SECRET)'" "bulk environment dump via"
expect_deny "VAR=x env" "VAR=x env" "bulk environment dump via"
# A redirect word does not count as an argument (set stays argless); stdout to a file passes (file sinks).
expect_deny "set 2> /tmp/env-dump-fixture" "set 2> /tmp/env-dump-fixture" "bulk environment dump via"
expect_allow "set > /tmp/env-dump-fixture" "set > /tmp/env-dump-fixture"
expect_deny "env -i printenv" "env -i printenv" "bulk environment dump via"
expect_deny "env -S printenv" "env -S 'printenv'" "bulk environment dump via"
expect_deny "bypass token in commit msg does not unlock chain" 'git commit -m "doc SYG_ALLOW_ENV_PRINT=1 SYG_X=1" && env' "bulk environment dump via"
expect_deny "env | cut -d= -f1 (missing -s)" "env | cut -d= -f1" "bulk environment dump via"
expect_deny "env | sed s/=.*//" "env | sed 's/=.*//'" "bulk environment dump via"
# shellcheck disable=SC2016
expect_deny "env | awk -F= print 1" 'env | awk -F= '\''{print $1}'\''' "bulk environment dump via"
expect_deny "env | tee /dev/stderr | wc -l" "env | tee /dev/stderr | wc -l" "bulk environment dump via"
expect_deny "env -0 | wc --files0-from=-" "env -0 | wc --files0-from=-" "bulk environment dump via"

# --- Denies: bulk jq on .env / .env.* / *.env / settings*.json ---
expect_deny "jq . settings.json" "jq . settings.json" "bulk jq filter"
expect_deny "jq empty filter settings.json" "jq '' settings.json" "bulk jq filter"
expect_deny "jq . ~/.claude/settings.json" "jq . ~/.claude/settings.json" "bulk jq filter"
expect_deny "jq .env ~/.claude/settings.json" "jq .env ~/.claude/settings.json" "bulk jq filter"
expect_deny "jq .env|.[] settings.json" "jq '.env|.[]' settings.json" "bulk jq filter"
expect_deny "jq .[\"env\"] settings.json" 'jq '\''.["env"]'\'' settings.json' "bulk jq filter"
expect_deny "jq .env|to_entries settings.json" "jq '.env|to_entries' settings.json" "bulk jq filter"
# The remedy names a non-env route that passes, with the hit's own file path in the example.
expect_deny "jq non-env field settings.json: remedy example uses the hit's path" \
  "jq -r '.hooks.PreToolUse[] | .matcher' settings.json" \
  "for a non-env field, select it with a plain dotted path and filter that output with a second jq on stdin (e.g. \`jq '.hooks' settings.json | jq '.PreToolUse[]'\`)"
expect_deny "jq . prod.env: a non-settings file gets the generic FIELD example" \
  "jq . prod.env" \
  "(e.g. \`jq '.FIELD' prod.env | jq '.SUBFIELD[]'\`)"
expect_deny "jq . path with a space: the example path is shell-quoted" \
  "jq . '/tmp/my dir/prod.env'" \
  "(e.g. \`jq '.FIELD' '/tmp/my dir/prod.env' | jq '.SUBFIELD[]'\`)"
expect_deny "jq .env|tostring settings.json" "jq '.env|tostring' settings.json" "bulk jq filter"
expect_deny "jq to_entries settings.json" "jq 'to_entries' settings.json" "bulk jq filter"
expect_deny "jq {env} settings.json" "jq '{env}' settings.json" "bulk jq filter"
expect_deny "jq .. settings.json" "jq '..' settings.json" "bulk jq filter"
expect_deny "jq del(.permissions) settings.json" "jq 'del(.permissions)' settings.json" "bulk jq filter"
expect_deny "jq .env, .model settings.json" "jq '.env, .model' settings.json" "bulk jq filter"
expect_deny "jq . .env" "jq . .env" "bulk jq filter"
expect_deny "jq .[] .env.local" "jq '.[]' .env.local" "bulk jq filter"
expect_deny "jq . prod.env" "jq . /etc/app/prod.env" "bulk jq filter"

# --- Allows: downstream names-only selectors ---
expect_allow "env | cut -s -d= -f1" "env | cut -s -d= -f1"
expect_allow "env | tee /tmp/f | cut -s -d= -f1" "env | tee /tmp/f | cut -s -d= -f1"
expect_allow "env | wc -l" "env | wc -l"
expect_allow "env | jq keys_unsorted" "env | jq keys_unsorted"
expect_allow "printenv | wc -l" "printenv | wc -l"
expect_allow "env | grep -c CLAUDE" "env | grep -c CLAUDE"
# Round 7 §13: a side-channel transform between the dump and the selector kills
# the allowance — sed's `w` writes to a file or /dev/stderr, perl/python run
# arbitrary code. Shape-based, not semantic: the plain s/x/y/ sed denies too,
# because guessing which sed programs are harmless is the leak this guards.
expect_deny "env | sed w /dev/stderr | cut" "env | sed -n 'w /dev/stderr' | cut -s -d= -f1" "bulk environment dump via"
expect_deny "env | sed s/x/y/ | cut (shape-based deny)" "env | sed -n 's/x/y/' | cut -s -d= -f1" "bulk environment dump via"
# Review round 1: awk is unconditionally a side channel — any program can
# redirect, pipe to a command, call system, or read with getline, so no program
# inspection (gawk/mawk/nawk and busybox awk included; shape only). The
# `print | "tee /dev/stderr"` row was allowed before this fix.
# shellcheck disable=SC2016
expect_deny "env | awk print | tee /dev/stderr | cut" 'env | awk '\''{print | "tee /dev/stderr"}'\'' | cut -s -d= -f1' "bulk environment dump via"
# shellcheck disable=SC2016
expect_deny "env | gawk system(logger) | cut" 'env | gawk '\''{system("logger " $0)}'\'' | cut -s -d= -f1' "bulk environment dump via"
# shellcheck disable=SC2016
expect_deny "env | awk system(touch) | cut" 'env | awk '\''{system("touch /tmp/x")}'\'' | cut -s -d= -f1' "bulk environment dump via"
expect_deny "env | perl -pe 1 | cut" "env | perl -pe 1 | cut -s -d= -f1" "bulk environment dump via"
expect_deny "env | python3 -c pass | cut" "env | python3 -c 'pass' | cut -s -d= -f1" "bulk environment dump via"
# shellcheck disable=SC2016
expect_deny "env | busybox awk | cut" 'env | busybox awk -F= '\''{print $1}'\'' | cut -s -d= -f1' "bulk environment dump via"
# Review round 2: the side-channel denylist extends to same-class movers —
# gsed and busybox sed (sed's sibling spellings), dd (of= writes through),
# xargs (runs its stdin as commands, also behind runners), the ruby/node/lua/
# pypy* interpreters, and sh/bash -c wrapper scripts. All shape-based, like
# sed itself.
expect_deny "env | gsed s/x/y/ | cut" "env | gsed -n 's/x/y/' | cut -s -d= -f1" "bulk environment dump via"
expect_deny "env | busybox sed | cut" "env | busybox sed -n 's/x/y/' | cut -s -d= -f1" "bulk environment dump via"
expect_deny "env | dd of=/dev/stderr | cut" "env | dd of=/dev/stderr | cut -s -d= -f1" "bulk environment dump via"
expect_deny "env | dd of=/tmp/x | cut" "env | dd of=/tmp/x | cut -s -d= -f1" "bulk environment dump via"
expect_deny "env | ruby -e 1 | cut" "env | ruby -e 1 | cut -s -d= -f1" "bulk environment dump via"
expect_deny "env | node -e 0 | cut" "env | node -e 0 | cut -s -d= -f1" "bulk environment dump via"
expect_deny "env | lua -e 1 | cut" "env | lua -e 1 | cut -s -d= -f1" "bulk environment dump via"
expect_deny "env | pypy -c pass | cut" "env | pypy -c pass | cut -s -d= -f1" "bulk environment dump via"
expect_deny "env | pypy3 -c pass | cut" "env | pypy3 -c pass | cut -s -d= -f1" "bulk environment dump via"
expect_deny "env | sh -c tr | cut" "env | sh -c 'tr a-z A-Z' | cut -s -d= -f1" "bulk environment dump via"
expect_deny "env | bash -c tr | cut" "env | bash -c 'tr a-z A-Z' | cut -s -d= -f1" "bulk environment dump via"
expect_deny "env | xargs printenv | cut" "env | xargs printenv | cut -s -d= -f1" "bulk environment dump via"
expect_deny "env | timeout 5 xargs printenv | cut" "env | timeout 5 xargs printenv | cut -s -d= -f1" "bulk environment dump via"
# Review round 3: shells are a side channel in ANY form — no `-c` word needed
# (bundled `-ec`/`-xc` flags; a plain `env | bash` runs the dump's lines as a
# script). parallel joins xargs on the stripped-runner list, and the
# interpreter set widens: `perl*` prefix (perl5.x), `node*` prefix (nodejs),
# php/deno/bun/tclsh/Rscript, and the busybox sh/dd applet pairs.
expect_deny "env | bash -ec cat>&2 | cut" "env | bash -ec 'cat >&2' | cut -s -d= -f1" "bulk environment dump via"
expect_deny "env | sh -xc cat>&2 | cut" "env | sh -xc 'cat >&2' | cut -s -d= -f1" "bulk environment dump via"
expect_deny "env | zsh -c cat>&2 | cut" "env | zsh -c 'cat >&2' | cut -s -d= -f1" "bulk environment dump via"
expect_deny "env | dash -c cat>&2 | cut" "env | dash -c 'cat >&2' | cut -s -d= -f1" "bulk environment dump via"
expect_deny "env | plain bash | cut" "env | bash | cut -s -d= -f1" "bulk environment dump via"
expect_deny "env | parallel echo >&2 | cut" "env | parallel echo '{}' '>&2' | cut -s -d= -f1" "bulk environment dump via"
expect_deny "env | perl5.36 -pe 1 | cut" "env | perl5.36 -pe 1 | cut -s -d= -f1" "bulk environment dump via"
expect_deny "env | nodejs -e 0 | cut" "env | nodejs -e 0 | cut -s -d= -f1" "bulk environment dump via"
expect_deny "env | php -r 1 | cut" "env | php -r 1 | cut -s -d= -f1" "bulk environment dump via"
expect_deny "env | deno eval 1 | cut" "env | deno eval 1 | cut -s -d= -f1" "bulk environment dump via"
expect_deny "env | bun -e 1 | cut" "env | bun -e 1 | cut -s -d= -f1" "bulk environment dump via"
expect_deny "env | tclsh | cut" "env | tclsh | cut -s -d= -f1" "bulk environment dump via"
expect_deny "env | Rscript -e 1 | cut" "env | Rscript -e 1 | cut -s -d= -f1" "bulk environment dump via"
expect_deny "env | busybox sh -c cat>&2 | cut" "env | busybox sh -c 'cat >&2' | cut -s -d= -f1" "bulk environment dump via"
expect_deny "env | busybox dd of=/dev/stderr | cut" "env | busybox dd of=/dev/stderr | cut -s -d= -f1" "bulk environment dump via"
# Review round 5 (round 4's findings, owner ruling: allowlist): the
# side-channel denylist is now `_is_pure_transform`'s pure-transform
# ALLOWLIST — every segment between the dump and the selector must be pure,
# and anything else kills the allowance. Round-4 finding 1 first: a middle
# jq stage leaks via its stderr builtins (both shapes were allowed on the
# denylist, driver runtime-confirmed on 1d2718d).
expect_deny "env | jq -R debug | cut" "env | jq -R debug | cut -s -d= -f1" "bulk environment dump via"
expect_deny "env | jq -R . | cut" "env | jq -R . | cut -s -d= -f1" "bulk environment dump via"
# Round-4 finding 2's same-class movers, each now denied by not being in the
# set: output-writing flags and operands, runner-shaped copies, unlisted
# shells, and busybox applets beyond the pure set (busybox tee escapes
# is_transcript_tee's first-word match).
expect_deny "env | sort -o /dev/stderr | cut" "env | sort -o /dev/stderr | cut -s -d= -f1" "bulk environment dump via"
expect_deny "env | sort --output=/dev/stderr | cut" "env | sort --output=/dev/stderr | cut -s -d= -f1" "bulk environment dump via"
expect_deny "env | uniq - /dev/stderr | cut" "env | uniq - /dev/stderr | cut -s -d= -f1" "bulk environment dump via"
expect_deny "env | cp /dev/stdin /dev/stderr | cut" "env | cp /dev/stdin /dev/stderr | cut -s -d= -f1" "bulk environment dump via"
expect_deny "env | split --filter='cat >&2' | cut" "env | split --filter='cat >&2' | cut -s -d= -f1" "bulk environment dump via"
expect_deny "env | ed | cut" "env | ed | cut -s -d= -f1" "bulk environment dump via"
expect_deny "env | ex | cut" "env | ex | cut -s -d= -f1" "bulk environment dump via"
expect_deny "env | ash -c cat>&2 | cut" "env | ash -c 'cat >&2' | cut -s -d= -f1" "bulk environment dump via"
expect_deny "env | fish | cut" "env | fish | cut -s -d= -f1" "bulk environment dump via"
expect_deny "env | csh | cut" "env | csh | cut -s -d= -f1" "bulk environment dump via"
expect_deny "env | tcsh | cut" "env | tcsh | cut -s -d= -f1" "bulk environment dump via"
expect_deny "env | busybox tee /dev/stderr | cut" "env | busybox tee /dev/stderr | cut -s -d= -f1" "bulk environment dump via"
# The set's option boundaries as allows: the plain transforms, and a runner
# prefix over a pure one.
expect_allow "env | sort | cut" "env | sort | cut -s -d= -f1"
expect_allow "env | sort -n | cut" "env | sort -n | cut -s -d= -f1"
expect_allow "env | uniq | cut" "env | uniq | cut -s -d= -f1"
expect_allow "env | uniq -f 1 | cut" "env | uniq -f 1 | cut -s -d= -f1"
expect_allow "env | cat | cut" "env | cat | cut -s -d= -f1"
expect_allow "env | cat /etc/hostname | cut" "env | cat /etc/hostname | cut -s -d= -f1"
expect_allow "env | tail -n 5 | cut" "env | tail -n 5 | cut -s -d= -f1"
expect_allow "env | sort --numeric-sort | cut" "env | sort --numeric-sort | cut -s -d= -f1"
expect_allow "env | sort --parallel 2 | cut" "env | sort --parallel 2 | cut -s -d= -f1"
# Review round 6, finding 1: delimiter-reshaping transforms leave the set.
# rev reverses lines (NAME=VAL becomes LAV=EMAN, so field 1 is the value),
# a tr set carrying `=` or a newline (tr "=\n" "\n=" swaps the cut delimiter
# in place) moves it, and head/tail -c cut mid-line — each makes the
# selector print value slices. The three r5 allow rows flip deny.
expect_deny "env | rev | cut" "env | rev | cut -s -d= -f1" "bulk environment dump via"
expect_deny "env | tr a-z A-Z | cut" "env | tr a-z A-Z | cut -s -d= -f1" "bulk environment dump via"
expect_deny "env | timeout 5 tr a-z A-Z | cut" "env | timeout 5 tr a-z A-Z | cut -s -d= -f1" "bulk environment dump via"
expect_deny "env | tr eq-nl swap | cut" 'env | tr "=\n" "\n=" | cut -s -d= -f1' "bulk environment dump via"
expect_deny "env | tr -d eq | cut" "env | tr -d '=' | cut -s -d= -f1" "bulk environment dump via"
expect_deny "env | tail -c +10 | cut" "env | tail -c +10 | cut -s -d= -f1" "bulk environment dump via"
expect_deny "env | head -c 5 | cut" "env | head -c 5 | cut -s -d= -f1" "bulk environment dump via"
# Review round 6, finding 2: sort long options are an exact allowlist —
# `--output`'s unambiguous abbreviations and `--compress-program` are not on
# it; a spaced value (--parallel 2, -S 1K) stays an inert operand word.
expect_deny "env | sort --out=/dev/stderr | cut" "env | sort --out=/dev/stderr | cut -s -d= -f1" "bulk environment dump via"
expect_deny "env | sort --o=x | cut" "env | sort --o=x | cut -s -d= -f1" "bulk environment dump via"
expect_deny "env | sort -S 1K --compress-program=cp | cut" "env | sort -S 1K --compress-program=cp | cut -s -d= -f1" "bulk environment dump via"
# Review round 7: the delimiter-reshaping sweep finishes. cut leaves the
# intermediate set entirely — `cut -d= -f2-` prints value text, `cut -c5-`
# cuts mid-line, and no arg shape proves the selector stays names-only (the
# final-segment cut selector is is_names_only_selector, not this set) — and
# intermediate grep denies -o/--only-matching in any form (bundled short or
# a GNU abbreviation): -o prints each pattern match, so
# `grep -oP '(?<==).*'` feeds the selector value text.
expect_deny "env | cut -d= -f2- | cut" "env | cut -d= -f2- | cut -s -d= -f1" "bulk environment dump via"
expect_deny "env | cut -c5- | cut" "env | cut -c5- | cut -s -d= -f1" "bulk environment dump via"
expect_deny "env | grep -o . | cut" "env | grep -o . | cut -s -d= -f1" "bulk environment dump via"
expect_deny "env | grep -oP '(?<==).*' | cut" "env | grep -oP '(?<==).*' | cut -s -d= -f1" "bulk environment dump via"
# The remaining in-set members as intermediates, pinned so a later tightening
# cannot break them unseen: the most common real shape (grep without -o), a
# file tee (documented design), a pure busybox applet.
expect_allow "env | grep CLAUDE | cut" "env | grep CLAUDE | cut -s -d= -f1"
expect_allow "env | tee /tmp/x | cut" "env | tee /tmp/x | cut -s -d= -f1"
expect_allow "env | busybox sort | cut" "env | busybox sort | cut -s -d= -f1"
# Review round 8: GNU tail's traditional `+N[bcl]` first operand (default
# _POSIX2_VERSION) is a non-dash word `_no_bytes_flag` never sees, so
# `tail +10c` starts at byte 10 like the denied `tail -c +10`; `+5`/`+5l`
# (lines) stay in the set.
expect_deny "env | tail +10c | cut" "env | tail +10c | cut -s -d= -f1" "bulk environment dump via"
expect_allow "env | tail +5 | cut" "env | tail +5 | cut -s -d= -f1"
# Names-only selector option allowlists (jq, wc), sort -c/-C
# check mode, and jq-dump downstream disallowing cut.
expect_deny "env | jq -R keys" "env | jq -R keys" "bulk environment dump via"
expect_deny "env | jq -Rs keys" "env | jq -Rs keys" "bulk environment dump via"
expect_deny "env | jq --raw-input 'keys[]'" "env | jq --raw-input 'keys[]'" "bulk environment dump via"
expect_deny "env | jq -n keys" "env | jq -n keys" "bulk environment dump via"
expect_deny "env | jq --slurp keys" "env | jq --slurp keys" "bulk environment dump via"
expect_deny "env | jq --null-input keys" "env | jq --null-input keys" "bulk environment dump via"
expect_deny "env | jq --arg x y keys" "env | jq --arg x y keys" "bulk environment dump via"
expect_deny "env | wc --files0=-" "env | wc --files0=-" "bulk environment dump via"
expect_deny "env | wc --files0 -" "env | wc --files0 -" "bulk environment dump via"
expect_deny "env | wc --f=-" "env | wc --f=-" "bulk environment dump via"
expect_deny "env | wc --total=never" "env | wc --total=never" "bulk environment dump via"
expect_deny "env | wc --" "env | wc --" "bulk environment dump via"
expect_deny "env | wc somefile" "env | wc somefile" "bulk environment dump via"
expect_deny "env | sort -c | cut -s -d= -f1" "env | sort -c | cut -s -d= -f1" "bulk environment dump via"
expect_deny "env | sort -C | cut -s -d= -f1" "env | sort -C | cut -s -d= -f1" "bulk environment dump via"
expect_deny "env | sort --check | cut -s -d= -f1" "env | sort --check | cut -s -d= -f1" "bulk environment dump via"
expect_deny "jq . settings.json | cut -s -d= -f1" "jq . settings.json | cut -s -d= -f1" "bulk jq filter"
expect_deny "jq . settings.json | jq keys" "jq . settings.json | jq keys" "bulk jq filter"
expect_deny "jq '.env[]' settings.json | jq keys" "jq '.env[]' settings.json | jq keys" "bulk jq filter"
expect_deny "jq . settings.json | jq -c keys" "jq . settings.json | jq -c keys" "bulk jq filter"
expect_deny "env | xargs wc -l" "env | xargs wc -l" "bulk environment dump via"
expect_deny "env | xargs -n1 grep -c x" "env | xargs -n1 grep -c x" "bulk environment dump via"
expect_deny "env | xargs cut -s -d= -f1" "env | xargs cut -s -d= -f1" "bulk environment dump via"
expect_deny "env | xargs jq keys" "env | xargs jq keys" "bulk environment dump via"
expect_deny "env | parallel wc -l" "env | parallel wc -l" "bulk environment dump via"
expect_deny "env | timeout 5 xargs wc -l" "env | timeout 5 xargs wc -l" "bulk environment dump via"
expect_deny "jq '.env[]' settings.json | xargs wc -l" "jq '.env[]' settings.json | xargs wc -l" "bulk jq filter"
expect_deny "env | grep -fc" "env | grep -fc" "bulk environment dump via"
expect_deny "env | grep -xfc" "env | grep -xfc" "bulk environment dump via"
expect_deny "env | grep --lab -c ." "env | grep --lab -c ." "bulk environment dump via"
expect_deny "env | grep --regex -c -" "env | grep --regex -c -" "bulk environment dump via"
expect_deny "env | grep --incl -c ." "env | grep --incl -c ." "bulk environment dump via"
expect_deny "env | grep --exclude-f -c ." "env | grep --exclude-f -c ." "bulk environment dump via"
expect_deny "env | grep --colo -c ." "env | grep --colo -c ." "bulk environment dump via"
expect_deny "env | grep --count=x ." "env | grep --count=x ." "bulk environment dump via"
expect_deny "env | grep -mc X" "env | grep -mc X" "bulk environment dump via"
expect_deny "env | grep -Ac X" "env | grep -Ac X" "bulk environment dump via"
expect_deny "env | grep -dc X" "env | grep -dc X" "bulk environment dump via"
expect_deny "env | grep --color --lab -c ." "env | grep --color --lab -c ." "bulk environment dump via"
expect_deny "env | grep --colour --lab -c ." "env | grep --colour --lab -c ." "bulk environment dump via"
expect_deny "env | grep --color -c X" "env | grep --color -c X" "bulk environment dump via"
expect_deny "env | grep -c --color=never X" "env | grep -c --color=never X" "bulk environment dump via"
expect_deny "env | grep -c --label=x X" "env | grep -c --label=x X" "bulk environment dump via"
expect_deny "env | grep -c --include=x X" "env | grep -c --include=x X" "bulk environment dump via"
expect_deny "env | grep -c --max-count=1 X" "env | grep -c --max-count=1 X" "bulk environment dump via"
expect_deny "env | grep --context 1 -c X" "env | grep --context 1 -c X" "bulk environment dump via"
expect_deny "env | wc -l -" "env | wc -l -" "bulk environment dump via"
expect_allow "env | wc -lw" "env | wc -lw"
expect_allow "env | wc --lines" "env | wc --lines"
expect_allow "env | grep -c X" "env | grep -c X"
expect_allow "env | grep -cf patterns" "env | grep -cf patterns"
expect_allow "env | grep -ic X" "env | grep -ic X"
expect_allow "env | grep --count X" "env | grep --count X"
expect_allow "env | grep -c --ignore-case X" "env | grep -c --ignore-case X"
expect_allow "env | grep -c --regexp=X" "env | grep -c --regexp=X"
expect_allow "env | grep -m 5 -c X" "env | grep -m 5 -c X"
expect_allow "env | grep -cm5 X" "env | grep -cm5 X"
expect_allow "env | grep -c -A 1 X" "env | grep -c -A 1 X"
expect_allow "env | grep -c --file=p" "env | grep -c --file=p"
expect_allow "env | grep --regexp X -c" "env | grep --regexp X -c"
expect_allow "env | jq keys" "env | jq keys"
expect_allow "env | jq -c keys" "env | jq -c keys"
expect_allow "env | jq -S keys" "env | jq -S keys"
expect_allow "env | jq -e keys" "env | jq -e keys"
expect_allow "env | jq -j keys" "env | jq -j keys"
expect_allow "env | jq --compact-output keys" "env | jq --compact-output keys"
expect_allow "env | jq -r 'keys[]'" "env | jq -r 'keys[]'"
expect_allow "jq . settings.json | wc -l" "jq . settings.json | wc -l"
expect_allow "jq . settings.json | grep -c x" "jq . settings.json | grep -c x"
expect_allow "jq '.env|keys' settings.json" "jq '.env|keys' settings.json"
expect_deny "bash -c 'env'" "bash -c 'env'" "bulk environment dump via"
expect_deny "sh -c printenv" "sh -c printenv" "bulk environment dump via"
expect_allow "cat > f <<EOF with env in body" $'cat > f <<EOF\nenv\nEOF'

# --- Allows: keyed reads, command execution, shell options, specific jq ---
expect_allow "printenv HOME" "printenv HOME"
expect_allow "env -i" "env -i"
expect_allow "env FOO=1 cmd" "env FOO=1 cmd"
expect_allow "env -i PATH=/usr/bin cmd" "env -i PATH=/usr/bin cmd"
expect_allow "env -S echo hi" "env -S 'echo hi'"
expect_allow "env --version | head -1" "env --version | head -1"
expect_allow "env --help" "env --help"
expect_allow "printenv --version" "printenv --version"
expect_allow "set -euo pipefail" "set -euo pipefail"
expect_allow "jq '.env | keys' ~/.claude/settings.json" "jq '.env | keys' ~/.claude/settings.json"
expect_allow "jq -r '.env.ANTHROPIC_MODEL' settings.json" "jq -r '.env.ANTHROPIC_MODEL' settings.json"
expect_allow "jq -r '.model' settings.json" "jq -r '.model' settings.json"
expect_allow "jq '.env?.x' settings.local.json" "jq '.env?.x' settings.local.json"
expect_allow "cat cfg.json | jq -r '.env.ANTHROPIC_MODEL'" "cat cfg.json | jq -r '.env.ANTHROPIC_MODEL'"
# invalid jq program, errors, nothing printed
expect_allow "jq settings.json" "jq settings.json"
expect_allow "echo '{}' | jq .env" "echo '{}' | jq .env"
# Round 7 §10: a stdout-only `> /dev/null` no longer covers a jq sink — error
# text from a deliberate runtime failure reaches the transcript on fd 2.
expect_deny "jq -e . settings.json >/dev/null (fd 2 on transcript)" "jq -e . ~/.claude/settings.json >/dev/null" "bulk jq filter"
expect_allow "env > /tmp/envsnap.txt" "env > /tmp/envsnap.txt"
expect_allow "env >/tmp/e 2>&1" "env >/tmp/e 2>&1"
# shellcheck disable=SC2016
expect_allow 'printenv > "$CLAUDE_JOB_DIR/tmp/e"' 'printenv > "$CLAUDE_JOB_DIR/tmp/e"'
expect_allow "env >/dev/null" "env >/dev/null"
expect_allow "env &>/tmp/e" "env &>/tmp/e"
expect_deny "jq . ~/.claude/settings.json > /tmp/x.json" "jq . ~/.claude/settings.json > /tmp/x.json" "bulk jq filter"
expect_allow "jq . ~/.claude/settings.json > /tmp/x.json 2>/dev/null" "jq . ~/.claude/settings.json > /tmp/x.json 2>/dev/null"
expect_allow "env 1>>/tmp/e" "env 1>>/tmp/e"
expect_allow "env >&-" "env >&-"
expect_deny "env >&2" "env >&2" "bulk environment dump via"
expect_deny "env 1>&2" "env 1>&2" "bulk environment dump via"
expect_deny "env >/tmp/f >&2" "env >/tmp/f >&2" "bulk environment dump via"
expect_deny "env > /dev/stderr" "env > /dev/stderr" "bulk environment dump via"
expect_deny "env >/dev/tty" "env >/dev/tty" "bulk environment dump via"
expect_deny "env 2>/tmp/e" "env 2>/tmp/e" "bulk environment dump via"
expect_deny "jq . settings.json >&2" "jq . settings.json >&2" "bulk jq filter"
expect_deny "jq . .env > /dev/stdout" "jq . .env > /dev/stdout" "bulk jq filter"
expect_deny "jq . .env '>x'" "jq . .env '>x'" "bulk jq filter"
expect_deny 'jq . .env "1>x"' 'jq . .env "1>x"' "bulk jq filter"
expect_deny 'jq . settings.json \>x' 'jq . settings.json \>x' "bulk jq filter"
expect_deny "printenv '>x'" "printenv '>x'" "bulk environment dump via"
expect_deny "env >/dev/./stderr" "env >/dev/./stderr" "bulk environment dump via"
expect_deny "env >/proc/self/fd/2" "env >/proc/self/fd/2" "bulk environment dump via"
expect_deny "env >/dev/pts/0" "env >/dev/pts/0" "bulk environment dump via"
expect_deny "env >/dev/fd/0" "env >/dev/fd/0" "bulk environment dump via"
# shellcheck disable=SC2016
expect_deny 'env > $(echo /dev/stderr)' 'env > $(echo /dev/stderr)' "bulk environment dump via"
expect_deny "env >& /dev/stderr" "env >& /dev/stderr" "bulk environment dump via"
expect_deny "env >&/dev/stderr" "env >&/dev/stderr" "bulk environment dump via"
expect_allow "env >& /tmp/e" "env >& /tmp/e"
expect_allow "env >/tmp/./e" "env >/tmp/./e"
expect_deny "env > >(cat)" "env > >(cat)" "bulk environment dump via"
expect_deny "env &> >(cat)" "env &> >(cat)" "bulk environment dump via"
expect_deny "jq . .env > >(cat)" "jq . .env > >(cat)" "bulk jq filter"
expect_deny "env >//dev/stderr" "env >//dev/stderr" "bulk environment dump via"
expect_deny "env > /proc/self/task/1/fd/2" "env > /proc/self/task/1/fd/2" "bulk environment dump via"
expect_deny "env > /proc/self/root/dev/stderr" "env > /proc/self/root/dev/stderr" "bulk environment dump via"
# shellcheck disable=SC2016
expect_deny 'env > ${X:-/dev/stderr}' 'env > ${X:-/dev/stderr}' "bulk environment dump via"
# shellcheck disable=SC2016
expect_deny 'env > $X/../dev/stderr' 'env > $X/../dev/stderr' "bulk environment dump via"
expect_deny "env > /dev/stder?" "env > /dev/stder?" "bulk environment dump via"
expect_deny "env | tee //dev/stderr | wc -l" "env | tee //dev/stderr | wc -l" "bulk environment dump via"
expect_deny "env | tee >(cat) | wc -l" "env | tee >(cat) | wc -l" "bulk environment dump via"
expect_allow "env > out.txt" "env > out.txt"
expect_allow "env > ./snap/env.txt" "env > ./snap/env.txt"
expect_allow "env > ~/snap.txt" "env > ~/snap.txt"
# shellcheck disable=SC2016
expect_deny 'env > ${OUT}' 'env > ${OUT}' "bulk environment dump via"
# shellcheck disable=SC2016
SYG_EPG_TRUSTED_VARS=OUT expect_allow 'env > ${OUT} (SYG_EPG_TRUSTED_VARS=OUT)' 'env > ${OUT}'
expect_allow "env > build/dev/out.txt" "env > build/dev/out.txt"
ANSI_C_PROCSUB_CMD=$(cat <<'PROBE_EOF'
echo $'a\' <(' ; env | cat ; echo ')'
PROBE_EOF
)
expect_deny "echo \$'a\\' <(' ; env | cat ; echo ')'" "$ANSI_C_PROCSUB_CMD" "bulk environment dump via"
expect_deny "cd / && env > dev/stderr" "cd / && env > dev/stderr" "bulk environment dump via"
expect_deny "cd /proc/self/fd && env > 1" "cd /proc/self/fd && env > 1" "bulk environment dump via"
expect_allow "diff <(sort a) <(sort b)" "diff <(sort a) <(sort b)"
HEREDOC_PROCSUB_CMD=$(cat <<'PROBE_EOF'
cat <<'EOT' > s.sh
diff <(env) <(b)
EOT
PROBE_EOF
)
expect_allow "cat <<'EOT' > s.sh with diff <(env) <(b) body" "$HEREDOC_PROCSUB_CMD"
# shellcheck disable=SC2016
expect_allow "rewritten delegation skill command" 'for v in $(env | cut -s -d= -f1 | grep '\''^ANTHROPIC_DEFAULT_.*_MODEL$'\''); do printf '\''%s=%s\n'\'' "$v" "$(printenv "$v")"; done'
expect_deny "env >/tmp/x >| /dev/stderr" "env >/tmp/x >| /dev/stderr" "bulk environment dump via"
expect_deny "env >/tmp/x 1<>/dev/stderr" "env >/tmp/x 1<>/dev/stderr" "bulk environment dump via"
expect_deny "env >/tmp/x 1<&2" "env >/tmp/x 1<&2" "bulk environment dump via"
expect_deny "env >/tmp/x 01>&2" "env >/tmp/x 01>&2" "bulk environment dump via"
expect_deny "env >/tmp/x 001>/dev/stderr" "env >/tmp/x 001>/dev/stderr" "bulk environment dump via"
# shellcheck disable=SC2016
expect_deny 'env >/tmp/x >&$X' 'env >/tmp/x >&$X' "bulk environment dump via"
expect_deny "jq debug .env > /tmp/x" "jq debug .env > /tmp/x" "bulk jq filter"
expect_deny "jq 'stderr' .env > /dev/null" "jq 'stderr' .env > /dev/null" "bulk jq filter"
# shellcheck disable=SC2016
expect_deny 'echo $(env > /tmp/x; cat /tmp/x)' 'echo $(env > /tmp/x; cat /tmp/x)' "bulk environment dump via"
expect_deny "env | tee /tmp/f >&2 | cut -s -d= -f1" "env | tee /tmp/f >&2 | cut -s -d= -f1" "bulk environment dump via"
expect_deny_payload "env > stderr (cwd /dev)" "$(jq -nc --arg cmd 'env > stderr' '{tool_name:"Bash",cwd:"/dev",tool_input:{command:$cmd}}')" "bulk environment dump via"
expect_deny_payload "env > out.txt (no cwd)" "$(jq -nc --arg cmd 'env > out.txt' '{tool_name:"Bash",tool_input:{command:$cmd}}')" "bulk environment dump via"
expect_allow "env > /tmp/x 2>&1" "env > /tmp/x 2>&1"
expect_allow "env 2>&1 >/tmp/x" "env 2>&1 >/tmp/x"
expect_allow "env &> /tmp/x" "env &> /tmp/x"
expect_allow "env >/tmp/x 2>/dev/stdout" "env >/tmp/x 2>/dev/stdout"
expect_deny '\cd /dev; env > stderr' '\cd /dev; env > stderr' "bulk environment dump via"
expect_deny "'cd' /dev; env > stderr" "'cd' /dev; env > stderr" "bulk environment dump via"
expect_deny '"cd" /dev; env > stderr' '"cd" /dev; env > stderr' "bulk environment dump via"
expect_deny 'c\d /dev; env > stderr' 'c\d /dev; env > stderr' "bulk environment dump via"
expect_deny 'eval "cd /dev"; env > stderr' 'eval "cd /dev"; env > stderr' "bulk environment dump via"
expect_deny "source ./x; env > out.txt" "source ./x; env > out.txt" "bulk environment dump via"
expect_deny "true; env > out.txt" "true; env > out.txt" "bulk environment dump via"
expect_deny "jq '.K|halt_error' .env >/tmp/x" "jq '.K|halt_error' .env >/tmp/x" "bulk jq filter"
expect_deny "jq 'halt_error(1)' .env >/tmp/x" "jq 'halt_error(1)' .env >/tmp/x" "bulk jq filter"
expect_deny "jq '.a|error' .env >/tmp/x" "jq '.a|error' .env >/tmp/x" "bulk jq filter"
expect_deny "jq '.[]|error(.)' .env >/tmp/x" "jq '.[]|error(.)' .env >/tmp/x" "bulk jq filter"
expect_allow "env > /tmp/x; true" "env > /tmp/x; true"
expect_allow "jq '.error' .env > /dev/null" "jq '.error' .env > /dev/null"
expect_allow "jq '.error' .env > /tmp/x" "jq '.error' .env > /tmp/x"
# shellcheck disable=SC2046
BIG=$(printf '9%.0s' $(seq 5000))
expect_deny "env >/tmp/x \${BIG}>&2; env" "env >/tmp/x ${BIG}>&2; env" "bulk environment dump via"
expect_deny "env \${BIG}>/tmp/x" "env ${BIG}>/tmp/x" "bulk environment dump via"
expect_deny "jq . .env > /tmp/x \${BIG}>&2" "jq . .env > /tmp/x ${BIG}>&2" "bulk jq filter"
expect_deny "jq '.K|tonumber' .env >/tmp/x" "jq '.K|tonumber' .env >/tmp/x" "bulk jq filter"
expect_deny "jq . .env > /tmp/x (stderr on transcript)" "jq . .env > /tmp/x" "bulk jq filter"
expect_deny "jq . .env 2>&1 > /tmp/x" "jq . .env 2>&1 > /tmp/x" "bulk jq filter"
# Round 7 §10: same closure with the legacy /dev/null target; non-jq keeps it.
# The deny pins the "sink both fds" clause in the jq message text (round 3:
# the clause is shown only for filters outside the stderr-builtin class).
expect_deny "jq . .env > /dev/null (fd 2 on transcript)" "jq . .env > /dev/null" 'or sink both fds (`>/dev/null 2>&1`)'
# Review round 3, finding 4: that clause is advice, and it is wrong advice for
# a stderr-builtin filter — those deny even with both fds sunk. Pin that the
# clause is absent there (expect_deny cannot assert absence itself).
tmp_err=$(mktemp)
out=$(payload_for "jq 'stderr' .env > /dev/null" | env -i PATH="$PATH" HOME="$HOME" PYTHONDONTWRITEBYTECODE=1 bash "$HOOK" 2>"$tmp_err")
rc=$?
err=$(cat "$tmp_err")
rm -f "$tmp_err"
if [ "$rc" -eq 2 ] && grep -q "ENV-PRINT BLOCKED" <<<"$err" && ! grep -qF 'sink both fds' <<<"$err"; then
  pass=$((pass + 1))
else
  echo "FAIL [jq stderr-builtin deny without the sink-both-fds clause]: expected rc=2 + ENV-PRINT BLOCKED + no 'sink both fds' on stderr, got rc=$rc stdout=$out stderr=$err" >&2
  fail=$((fail + 1))
fi
expect_allow "jq . .env > /dev/null 2>/dev/null" "jq . .env > /dev/null 2>/dev/null"
# Review round 2: the remedy the deny message advises (`>/dev/null 2>&1`),
# allowed on the main path — spaced, and compact in a && chain.
expect_allow "jq . .env > /dev/null 2>&1" "jq . .env > /dev/null 2>&1"
expect_allow "jq -e . .env >/dev/null 2>&1 && echo valid" "jq -e . .env >/dev/null 2>&1 && echo valid"
# A real non-jq dump through stdout_sent_off_transcript WITHOUT
# require_stderr_sink: the stdout-only /dev/null sink still allows it (same
# legacy exemption as the `env >/dev/null` row earlier in this file).
expect_allow "printenv > /dev/null (non-jq)" "printenv > /dev/null"
# Review round 3, finding 5: the same default pinned on the substitution path —
# a command substitution takes stdout_sent_off_transcript down the legacy
# `_stdout_discarded_to_devnull` walk, still without a stderr-sink requirement
# (measured allow before pinning).
expect_allow 'printenv > /dev/null; x=$(date) (non-jq)' 'printenv > /dev/null; x=$(date)'
expect_allow "jq . .env > /tmp/x 2>/dev/null" "jq . .env > /tmp/x 2>/dev/null"
expect_allow "jq . .env &> /tmp/x" "jq . .env &> /tmp/x"
expect_allow "jq . .env > /tmp/x 2>&1" "jq . .env > /tmp/x 2>&1"
expect_allow "jq . .env > /tmp/x 2>/tmp/err" "jq . .env > /tmp/x 2>/tmp/err"
# TASK-68: when stdout goes to a valid non-/dev/null file sink and only fd 2 is
# missing (non-stderr-builtin filter, single statement for relative targets),
# name the exact fd-2 remedy instead of the generic >/dev/null 2>&1 advice.
expect_deny "jq file sink missing fd 2 names 2>/dev/null or 2>file (abs path)" "jq . .env > /tmp/x" 'also sink stderr (`2>/dev/null` or `2>file`'
expect_deny "jq settings.json file sink missing fd 2 (relative single-stmt)" 'jq '\''.hooks.PreToolUse[0].matcher="X"'\'' settings.json > s2.json' 'also sink stderr (`2>/dev/null` or `2>file`'
expect_deny "jq file sink with 2>&1 before >file names fd-2 remedy" "jq . .env 2>&1 > /tmp/x" 'also sink stderr (`2>/dev/null` or `2>file`'
expect_allow "jq settings.json file sink + 2>/dev/null" 'jq '\''.hooks.PreToolUse[0].matcher="X"'\'' settings.json > s2.json 2>/dev/null'
expect_allow "jq settings.json file sink + 2>file" 'jq '\''.hooks.PreToolUse[0].matcher="X"'\'' settings.json > s2.json 2>err.log'
tmp_err=$(mktemp)
out=$(payload_for "jq 'stderr' .env > /tmp/x" | env -i PATH="$PATH" HOME="$HOME" PYTHONDONTWRITEBYTECODE=1 bash "$HOOK" 2>"$tmp_err")
rc=$?
err=$(cat "$tmp_err")
rm -f "$tmp_err"
if [ "$rc" -eq 2 ] && grep -q "ENV-PRINT BLOCKED" <<<"$err" && ! grep -qF 'sink both fds' <<<"$err" && ! grep -qF 'also sink stderr' <<<"$err"; then
  pass=$((pass + 1))
else
  echo "FAIL [jq stderr-builtin file sink without sink clauses]: expected rc=2 + ENV-PRINT BLOCKED + no 'sink both fds' or 'also sink stderr' on stderr, got rc=$rc stdout=$out stderr=$err" >&2
  fail=$((fail + 1))
fi
tmp_err=$(mktemp)
out=$(payload_for 'jq '\''.hooks.PreToolUse[0].matcher="X"'\'' settings.json > s2.json && mv s2.json settings.json' | env -i PATH="$PATH" HOME="$HOME" PYTHONDONTWRITEBYTECODE=1 bash "$HOOK" 2>"$tmp_err")
rc=$?
err=$(cat "$tmp_err")
rm -f "$tmp_err"
if [ "$rc" -eq 2 ] && grep -qF 'or sink both fds (`>/dev/null 2>&1`)' <<<"$err" && ! grep -qF 'also sink stderr' <<<"$err"; then
  pass=$((pass + 1))
else
  echo "FAIL [jq multi-stmt relative file sink keeps generic sink-both-fds clause]: expected rc=2 + generic sink-both-fds + no 'also sink stderr' on stderr, got rc=$rc stdout=$out stderr=$err" >&2
  fail=$((fail + 1))
fi

# --- Bypass: SYG_ALLOW_ENV_PRINT=1 ---
expect_allow "SYG_ALLOW_ENV_PRINT=1 env" "SYG_ALLOW_ENV_PRINT=1 env"
expect_allow "(SYG_ALLOW_ENV_PRINT=1 env)" "(SYG_ALLOW_ENV_PRINT=1 env)"
expect_allow "SYG_ALLOW_ENV_PRINT=1 jq . .env" "SYG_ALLOW_ENV_PRINT=1 jq . .env"

# --- Double-quoted command substitutions and backtick spans are surfaced by
# lib/shell_quotes.py command_pipelines; single-quoted and selector/sink forms pass. ---
# shellcheck disable=SC2016
expect_deny "double-quoted command substitution" 'echo "$(env)"' "bulk environment dump via"
expect_deny "env in a quoted substitution behind a \${x:-a #b}" 'echo ${x:-a #b}; echo "$(env)"' "bulk environment dump via"
expect_deny "env beside a \${x:-a #b} in one substitution" 'echo "$(echo ${x:-a #b}; env)"' "bulk environment dump via"
# shellcheck disable=SC2016
expect_deny 'x="$(env)"' 'x="$(env)"' "bulk environment dump via"
# shellcheck disable=SC2016
expect_deny 'echo `env`' 'echo `env`' "bulk environment dump via"
# shellcheck disable=SC2016
expect_deny 'x=`env`' 'x=`env`' "bulk environment dump via"
# shellcheck disable=SC2016
expect_deny '`env`' '`env`' "bulk environment dump via"
# shellcheck disable=SC2016
expect_deny '(`env`)' '(`env`)' "bulk environment dump via"
# shellcheck disable=SC2016
expect_deny '`true; env`' '`true; env`' "bulk environment dump via"
# shellcheck disable=SC2016
expect_deny 'echo "$(`env`)"' 'echo "$(`env`)"' "bulk environment dump via"
# shellcheck disable=SC2016
expect_deny 'X=1 `env`' 'X=1 `env`' "bulk environment dump via"
# shellcheck disable=SC2016
expect_allow 'echo hi # `env`' 'echo hi # `env`'
# shellcheck disable=SC2016
expect_deny 'echo `echo \`env\``' 'echo `echo \`env\``' "bulk environment dump via"
expect_deny "echo a\\ NEWLINE # \`env\`" $'echo a\\\n# `env`' "bulk environment dump via"
# shellcheck disable=SC2016
expect_deny "bash -c 'echo \`env\`'" $'bash -c \'echo `env`\'' "bulk environment dump via"
# shellcheck disable=SC2016
expect_deny "sh -c 'x=\`env\`'" $'sh -c \'x=`env`\'' "bulk environment dump via"
# shellcheck disable=SC2016
expect_deny "eval 'echo \`env\`'" $'eval \'echo `env`\'' "bulk environment dump via"
# shellcheck disable=SC2016
expect_allow '`env | cut -s -d= -f1`' '`env | cut -s -d= -f1`'
# shellcheck disable=SC2016
expect_allow 'x="$(env | cut -s -d= -f1)"' 'x="$(env | cut -s -d= -f1)"'
expect_allow '> f env' '> f env'
# shellcheck disable=SC2016
expect_allow "echo '\$(env)'" "echo '\$(env)'"

# Round 7 §10: under a substitution the legacy `/dev/null` walk still governs,
# but jq sinks now demand an explicit fd-2 sink there too — the plain
# stdout-only form denies; `2>&1` after the null still sinks fd 2.
expect_deny 'jq -e . s.json >/dev/null && for i in $(seq 3); do :; done' 'jq -e . ~/.claude/settings.json >/dev/null && for i in $(seq 3); do :; done' "bulk jq filter"
expect_allow 'jq . .env > /dev/null 2>&1; x=$(date)' 'jq . .env > /dev/null 2>&1; x=$(date)'
# Review round 2: one allow row per remaining seen_fd2 branch of the legacy
# /dev/null walk — `&>` compact and spaced, `2>` compact and spaced.
expect_allow 'jq . .env &>/dev/null; x=$(date)' 'jq . .env &>/dev/null; x=$(date)'
expect_allow 'jq . .env &> /dev/null; x=$(date)' 'jq . .env &> /dev/null; x=$(date)'
expect_allow 'jq . .env > /dev/null 2>/dev/null; x=$(date)' 'jq . .env > /dev/null 2>/dev/null; x=$(date)'
expect_allow 'jq . .env > /dev/null 2> /dev/null; x=$(date)' 'jq . .env > /dev/null 2> /dev/null; x=$(date)'
expect_deny 'jq . .env >/dev/null >&2; echo $(date)' 'jq . .env >/dev/null >&2; echo $(date)' "bulk jq filter"
expect_deny "jq . .env '>' /dev/null" "jq . .env '>' /dev/null" "bulk jq filter"
expect_deny 'jq . .env \> /dev/null' 'jq . .env \> /dev/null' "bulk jq filter"
expect_deny 'jq . .env ">/dev/null"' 'jq . .env ">/dev/null"' "bulk jq filter"
expect_allow "jq . .env > out.txt 2>/dev/null" "jq . .env > out.txt 2>/dev/null"
expect_deny ". ./x; env > out.txt" ". ./x; env > out.txt" "bulk environment dump via"
expect_deny "source ./x && env > out.txt" "source ./x && env > out.txt" "bulk environment dump via"
expect_deny "FOO=1 eval true; env > out.txt" "FOO=1 eval true; env > out.txt" "bulk environment dump via"
# shellcheck disable=SC2016
expect_deny 'X=/dev/stderr; env > $X' 'X=/dev/stderr; env > $X' "bulk environment dump via"
# shellcheck disable=SC2016
expect_deny 'X=/dev/stderr; env > ${X}/x' 'X=/dev/stderr; env > ${X}/x' "bulk environment dump via"
# shellcheck disable=SC2016
expect_deny 'export X=/dev/stderr && env > $X' 'export X=/dev/stderr && env > $X' "bulk environment dump via"
# shellcheck disable=SC2016
expect_deny 'read X < f; env > $X' 'read X < f; env > $X' "bulk environment dump via"
# shellcheck disable=SC2016
expect_deny 'for X in /dev/stderr; do env > $X; done' 'for X in /dev/stderr; do env > $X; done' "bulk environment dump via"
# shellcheck disable=SC2016
expect_deny 'X=/dev/stderr; jq . .env > /tmp/x 2>$X' 'X=/dev/stderr; jq . .env > /tmp/x 2>$X' "bulk jq filter"
# shellcheck disable=SC2016
expect_deny 'printf -v X /dev/stderr; env > $X' 'printf -v X /dev/stderr; env > $X' "bulk environment dump via"
# shellcheck disable=SC2016
expect_deny 'read -n 100 X <<< /dev/stderr; env > $X' 'read -n 100 X <<< /dev/stderr; env > $X' "bulk environment dump via"
# shellcheck disable=SC2016
expect_deny 'read <<< /dev/stderr; env > $REPLY' 'read <<< /dev/stderr; env > $REPLY' "bulk environment dump via"
# shellcheck disable=SC2016
expect_deny ': ${X:=/dev/stderr}; env > $X' ': ${X:=/dev/stderr}; env > $X' "bulk environment dump via"
# shellcheck disable=SC2016
expect_deny 'eval "X=/dev/stderr"; env > $X' 'eval "X=/dev/stderr"; env > $X' "bulk environment dump via"
# shellcheck disable=SC2016
expect_deny 'set -- /dev/stderr; for X; do env > $X; done' 'set -- /dev/stderr; for X; do env > $X; done' "bulk environment dump via"
# shellcheck disable=SC2016
expect_deny 'printf -vX /dev/stderr; env > $X' 'printf -vX /dev/stderr; env > $X' "bulk environment dump via"
# shellcheck disable=SC2016
expect_deny 'true /dev/stderr; env > $_' 'true /dev/stderr; env > $_' "bulk environment dump via"
# shellcheck disable=SC2016
expect_deny 'cd /dev; env > $PWD/stderr' 'cd /dev; env > $PWD/stderr' "bulk environment dump via"
# shellcheck disable=SC2016
expect_deny 'env > $OPTARG' 'env > $OPTARG' "bulk environment dump via"
# shellcheck disable=SC2016
expect_deny 'env > $X' 'env > $X' "bulk environment dump via"
# shellcheck disable=SC2016
expect_deny ': ${HOME:=/dev}; env > $HOME/stderr' ': ${HOME:=/dev}; env > $HOME/stderr' "bulk environment dump via"
# shellcheck disable=SC2016
expect_deny 'eval true; env > $HOME/x' 'eval true; env > $HOME/x' "bulk environment dump via"
# shellcheck disable=SC2016
expect_deny 'HOME=/dev; env > $HOME/stderr' 'HOME=/dev; env > $HOME/stderr' "bulk environment dump via"
# shellcheck disable=SC2016
expect_deny 'export "HOME=/dev"; env > $HOME/stderr' 'export "HOME=/dev"; env > $HOME/stderr' "bulk environment dump via"
# shellcheck disable=SC2016
expect_deny 'declare -n R=HOME; R=/dev; env > $HOME/stderr' 'declare -n R=HOME; R=/dev; env > $HOME/stderr' "bulk environment dump via"
# shellcheck disable=SC2016
expect_deny 'export H"OME"=/dev; env > $HOME/stderr' 'export H"OME"=/dev; env > $HOME/stderr' "bulk environment dump via"
# shellcheck disable=SC2016
expect_deny 'declare H\OME=/dev; env > $HOME/stderr' 'declare H\OME=/dev; env > $HOME/stderr' "bulk environment dump via"
# shellcheck disable=SC2016
expect_deny 'printf -v "HOME" %s /dev; env > $HOME/stderr' 'printf -v "HOME" %s /dev; env > $HOME/stderr' "bulk environment dump via"
# shellcheck disable=SC2016
expect_deny 'read H\OME <<< /dev; env > $HOME/stderr' 'read H\OME <<< /dev; env > $HOME/stderr' "bulk environment dump via"
# shellcheck disable=SC2016
expect_deny 'mapfile -t "HOME" <<< /dev; env > $HOME/stderr' 'mapfile -t "HOME" <<< /dev; env > $HOME/stderr' "bulk environment dump via"
# shellcheck disable=SC2016
expect_deny 'unset HOME; : ${HOME[0]:=/dev}; env > $HOME/stderr' 'unset HOME; : ${HOME[0]:=/dev}; env > $HOME/stderr' "bulk environment dump via"
# shellcheck disable=SC2016
expect_deny 'env ${HOME[0]:=/dev} > $HOME/stderr' 'env ${HOME[0]:=/dev} > $HOME/stderr' "bulk environment dump via"
# shellcheck disable=SC2016
expect_deny 'HOME=/dev env > $HOME/x' 'HOME=/dev env > $HOME/x' "bulk environment dump via"
# Non-prefix assignment forms (read, for/select, printf -v, mapfile/readarray,
# getopts) across separate statements are denied by the single-statement rule.
# shellcheck disable=SC2016
expect_deny 'read HOME <<< /dev; env > $HOME/x' 'read HOME <<< /dev; env > $HOME/x' "bulk environment dump via"
# shellcheck disable=SC2016
expect_deny 'read HOME <<< /dev NEWLINE env > $HOME/x' $'read HOME <<< /dev\nenv > $HOME/x' "bulk environment dump via"
# shellcheck disable=SC2016
expect_deny 'for HOME in /dev; do env > $HOME/x; done' 'for HOME in /dev; do env > $HOME/x; done' "bulk environment dump via"
# shellcheck disable=SC2016
expect_deny 'for HOME in /dev NEWLINE do NEWLINE env > $HOME/x NEWLINE done' $'for HOME in /dev\ndo\nenv > $HOME/x\ndone' "bulk environment dump via"
# shellcheck disable=SC2016
expect_deny 'select HOME in /dev; do env > $HOME/x; done' 'select HOME in /dev; do env > $HOME/x; done' "bulk environment dump via"
# shellcheck disable=SC2016
expect_deny 'printf -v HOME /dev; env > $HOME/x' 'printf -v HOME /dev; env > $HOME/x' "bulk environment dump via"
# shellcheck disable=SC2016
expect_deny 'mapfile HOME < f; env > $HOME/x' 'mapfile HOME < f; env > $HOME/x' "bulk environment dump via"
# shellcheck disable=SC2016
expect_deny 'readarray -t HOME < f; env > $HOME/x' 'readarray -t HOME < f; env > $HOME/x' "bulk environment dump via"
# shellcheck disable=SC2016
expect_deny 'getopts a HOME; env > $HOME/x' 'getopts a HOME; env > $HOME/x' "bulk environment dump via"
# shellcheck disable=SC2016
expect_deny 'getopts a HOME NEWLINE env > $HOME/x' $'getopts a HOME\nenv > $HOME/x' "bulk environment dump via"
# shellcheck disable=SC2016
expect_deny 'while read HOME; do env > $HOME/x; done < f' 'while read HOME; do env > $HOME/x; done < f' "bulk environment dump via"
# shellcheck disable=SC2016
expect_deny 'while read HOME NEWLINE do NEWLINE env > $HOME/x NEWLINE done < f' $'while read HOME\ndo\nenv > $HOME/x\ndone < f' "bulk environment dump via"
# shellcheck disable=SC2016
expect_deny 'read HOME <<< /dev && env > $HOME/x' 'read HOME <<< /dev && env > $HOME/x' "bulk environment dump via"
# A pipeline segment runs in a subshell, but the raw-text assignment scan reads
# the whole command and over-denies both prefix assignments and `read` there.
# shellcheck disable=SC2016
expect_deny 'export HOME=/dev | env > $HOME/x' 'export HOME=/dev | env > $HOME/x' "bulk environment dump via"
# shellcheck disable=SC2016
expect_deny 'read HOME <<< /dev | env > $HOME/x' 'read HOME <<< /dev | env > $HOME/x' "bulk environment dump via"
# A single pipeline per case, so only the raw-text assignment scan can deny them.
# shellcheck disable=SC2016
expect_deny 'for HOME in /dev | env > $HOME/x' 'for HOME in /dev | env > $HOME/x' "bulk environment dump via"
# shellcheck disable=SC2016
expect_deny 'printf -v HOME /dev | env > $HOME/x' 'printf -v HOME /dev | env > $HOME/x' "bulk environment dump via"
# shellcheck disable=SC2016
expect_deny 'mapfile HOME < f | env > $HOME/x' 'mapfile HOME < f | env > $HOME/x' "bulk environment dump via"
# shellcheck disable=SC2016
expect_deny 'getopts a HOME | env > $HOME/x' 'getopts a HOME | env > $HOME/x' "bulk environment dump via"
# shellcheck disable=SC2016
expect_deny '\read HOME <<< /dev | env > $HOME/x' '\read HOME <<< /dev | env > $HOME/x' "bulk environment dump via"
# shellcheck disable=SC2016
expect_deny '\printf -v HOME /dev | env > $HOME/x' '\printf -v HOME /dev | env > $HOME/x' "bulk environment dump via"
# shellcheck disable=SC2016
expect_deny "''read HOME <<< /dev | env > \$HOME/x" "''read HOME <<< /dev | env > \$HOME/x" "bulk environment dump via"
# shellcheck disable=SC2016
expect_deny '${e}read HOME <<< /dev | env > $HOME/x' '${e}read HOME <<< /dev | env > $HOME/x' "bulk environment dump via"
# shellcheck disable=SC2016
expect_deny '$@read HOME <<< /dev | env > $HOME/x' '$@read HOME <<< /dev | env > $HOME/x' "bulk environment dump via"
# shellcheck disable=SC2016
expect_deny '$1read HOME <<< /dev | env > $HOME/x' '$1read HOME <<< /dev | env > $HOME/x' "bulk environment dump via"
# shellcheck disable=SC2016
expect_deny 'select HOME in /dev | env > $HOME/x' 'select HOME in /dev | env > $HOME/x' "bulk environment dump via"
# shellcheck disable=SC2016
expect_deny 'readarray HOME < f | env > $HOME/x' 'readarray HOME < f | env > $HOME/x' "bulk environment dump via"
# Accepted over-deny of the unanchored scan.
# shellcheck disable=SC2016
expect_deny 'xread HOME <<< /dev | env > $HOME/x' 'xread HOME <<< /dev | env > $HOME/x' "bulk environment dump via"
# shellcheck disable=SC2016
expect_deny '# <<true NEWLINE read HOME <<< /dev/stdout NEWLINE true NEWLINE env > $HOME' $'# <<true\nread HOME <<< /dev/stdout\ntrue\nenv > $HOME' "bulk environment dump via"
# shellcheck disable=SC2016
expect_deny '# <<true NEWLINE printf -v HOME /dev/stdout NEWLINE true NEWLINE env > $HOME' $'# <<true\nprintf -v HOME /dev/stdout\ntrue\nenv > $HOME' "bulk environment dump via"
# shellcheck disable=SC2016
expect_deny '# <<true NEWLINE eval x NEWLINE true NEWLINE env > $HOME' $'# <<true\neval x\ntrue\nenv > $HOME' "bulk environment dump via"
# shellcheck disable=SC2016
expect_deny 'echo "<<true" NEWLINE read HOME <<< /dev/stdout NEWLINE true NEWLINE env > $HOME' $'echo "<<true"\nread HOME <<< /dev/stdout\ntrue\nenv > $HOME' "bulk environment dump via"
# A bare `$VAR` target with no path after it.
# shellcheck disable=SC2016
expect_allow 'env > $HOME' 'env > $HOME'
# accepted over-deny: the unanchored scan reads `read HOME` inside `.thread HOME`
# shellcheck disable=SC2016
expect_deny "jq '.[] | .thread HOME' .env > \$HOME/out 2>/dev/null" "jq '.[] | .thread HOME' .env > \$HOME/out 2>/dev/null" "bulk jq filter"
# shellcheck disable=SC2016
expect_allow 'env > $HOME/x # note' 'env > $HOME/x # note'
# A here-string (`<<<`) is not a heredoc opener and keeps trust; a heredoc ends relative-target trust.
# shellcheck disable=SC2016
expect_allow 'env > $HOME/x <<< foo' 'env > $HOME/x <<< foo'
expect_deny "env > out.txt <<'E' NEWLINE x NEWLINE E" $'env > out.txt <<\'E\'\nx\nE' "bulk environment dump via"
expect_deny "env > out.txt <<-E NEWLINE x NEWLINE E" $'env > out.txt <<-E\nx\nE' "bulk environment dump via"
expect_deny "env > out.txt <<E NEWLINE x NEWLINE E" $'env > out.txt <<E\nx\nE' "bulk environment dump via"
# shellcheck disable=SC2016
expect_deny "env > \$TMPDIR/x <<'E' NEWLINE x NEWLINE E" $'env > $TMPDIR/x <<\'E\'\nx\nE' "bulk environment dump via"
# shellcheck disable=SC2016
expect_deny "env > \$TMPDIR/x <<-E NEWLINE x NEWLINE E" $'env > $TMPDIR/x <<-E\nx\nE' "bulk environment dump via"
# shellcheck disable=SC2016
expect_deny "env > \$TMPDIR/x <<E NEWLINE x NEWLINE E" $'env > $TMPDIR/x <<E\nx\nE' "bulk environment dump via"
# shellcheck disable=SC2016
expect_deny 'echo $((1<<4)) | env > $TMPDIR/x (accepted over-deny)' 'echo $((1<<4)) | env > $TMPDIR/x' "bulk environment dump via"
# shellcheck disable=SC2016
expect_deny "read -rp 'x' HOME <<< /dev | env > \$HOME/x" "read -rp 'x' HOME <<< /dev | env > \$HOME/x" "bulk environment dump via"
expect_deny '# <<x NEWLINE env NEWLINE x' $'# <<x\nenv\nx' "bulk environment dump via"
expect_deny 'echo "<<x" NEWLINE env NEWLINE x' $'echo "<<x"\nenv\nx' "bulk environment dump via"
# shellcheck disable=SC2016
expect_deny 'echo $(true)#; env' 'echo $(true)#; env' "bulk environment dump via"
# shellcheck disable=SC2016
expect_deny 'echo ${a:- #}; env' 'echo ${a:- #}; env' "bulk environment dump via"
# shellcheck disable=SC2016
expect_deny 'echo `echo hi #`; env' 'echo `echo hi #`; env' "bulk environment dump via"
expect_allow '(true)#; env' '(true)#; env'
expect_deny 'H1: stray quote inside "$(cat <<EOF …)" body before env; echo "x"' $'git commit -m "$(cat <<\'EOF\'\nSupport 27" monitors\nEOF\n)"\nenv; echo "x"' "bulk environment dump via"
expect_deny "H2a: ((1))# it's NEWLINE env" $'((1))# it\'s\nenv' "bulk environment dump via"
expect_deny "H2b: case x in *)# it's NEWLINE env;; esac" $'case x in *)# it\'s\nenv;; esac' "bulk environment dump via"
# shellcheck disable=SC2016
expect_deny 'H3: echo `#\``#; env' 'echo `#\``#; env' "bulk environment dump via"
expect_deny "M1: echo \${x:-\$(cat <<A ...)} NEWLINE env; echo 'x'" $'echo ${x:-$(cat <<A\nit\'s\nA\n)}\nenv; echo \'x\'' "bulk environment dump via"
expect_deny 'M2: cat <<A `: <<B` NEWLINE a NEWLINE A NEWLINE env NEWLINE B' $'cat <<A `: <<B`\na\nA\nenv\nB' "bulk environment dump via"
# These pin regressions the shared splitter introduced that the pre-rewrite hook did not have.
expect_deny "BT1: x=\`cat <<EOF NEWLINE it's NEWLINE EOF NEWLINE \` NEWLINE env; echo 'done'" $'x=`cat <<EOF\nit\'s\nEOF\n`\nenv; echo \'done\'' "bulk environment dump via"
expect_deny "BT3: x=\`case a in a) cat <<'EOF' NEWLINE it's NEWLINE EOF NEWLINE ;; esac\` NEWLINE env; echo 'done'" $'x=`case a in a) cat <<\'EOF\'\nit\'s\nEOF\n;; esac`\nenv; echo \'done\'' "bulk environment dump via"
expect_deny "AR1: ((echo a) ; echo b # it's NEWLINE env # don't NEWLINE )" $'((echo a) ; echo b # it\'s\nenv # don\'t\n)' "bulk environment dump via"
expect_deny "CS1: x=\"\$(case a in a) cat <<'EOF' NEWLINE it's 27\" wide NEWLINE EOF NEWLINE ;; esac)\" NEWLINE env; echo \"done\"" $'x="$(case a in a) cat <<\'EOF\'\nit\'s 27" wide\nEOF\n;; esac)"\nenv; echo "done"' "bulk environment dump via"
# shellcheck disable=SC2016
expect_allow 'env > $TMPDIR/x' 'env > $TMPDIR/x'
# shellcheck disable=SC2016
expect_deny 'Y=1; env > $TMPDIR/x' 'Y=1; env > $TMPDIR/x' "bulk environment dump via"
# shellcheck disable=SC2016
expect_allow 'env > $HOME/x' 'env > $HOME/x'
# shellcheck disable=SC2016
expect_allow 'env > ${TMPDIR}/x' 'env > ${TMPDIR}/x'
# shellcheck disable=SC2016
expect_allow 'env > $CLAUDE_JOB_DIR/tmp/e' 'env > $CLAUDE_JOB_DIR/tmp/e'
# shellcheck disable=SC2016
SYG_EPG_TRUSTED_VARS=MYDIR expect_allow 'env > $MYDIR/x (SYG_EPG_TRUSTED_VARS=MYDIR)' 'env > $MYDIR/x'
# shellcheck disable=SC2016
SYG_EPG_TRUSTED_VARS='A-B OUT' expect_allow "env > \${OUT} (SYG_EPG_TRUSTED_VARS='A-B OUT')" 'env > ${OUT}'
# shellcheck disable=SC2016
SYG_EPG_TRUSTED_VARS='A-B OUT' expect_deny "env > \$AB/x (SYG_EPG_TRUSTED_VARS='A-B OUT')" 'env > $AB/x' "bulk environment dump via"

# --- Substitution-span boundaries ---------------------------------------------
# Each shape let bash run env while the lib read the text as inert. The S2
# row's shape is bash-verified ground truth: bash prints its own unexpected-EOF
# syntax error AND still runs the env at top level.
expect_deny 'S1: env inside $() past a heredoc opener line' $'cat <<A; echo $(\nenv\n)\nm2\nA' "bulk environment dump via"
expect_allow 'S1 control: plain $(x) on the opener line' $'cat <<A; echo $(x)\nm2\nA'
expect_deny 'S2: backtick-in-dq desync runs env at top level' 'echo "`echo "`" ; env ; echo "x"' "bulk environment dump via"
expect_allow 'S2 control: nested backtick dq, no env' 'echo "`echo hi`"'
expect_deny 'S4a: eval of a span whose heredoc body is env' $'eval `cat <<EOF\nenv\nEOF\n`' "bulk environment dump via"
expect_deny 'S4b: bare span at command position' $'`cat <<EOF\nenv\nEOF\n`' "bulk environment dump via"
expect_deny 'S4c: bash -c with the span as its script' $'bash -c "`cat <<EOF\nenv\nEOF\n`"' "bulk environment dump via"
expect_allow 'S4 control: an assignment value stays data' $'x=$(cat <<EOF\ndata\nEOF\n)'
expect_allow 'S4 control: an echo argument stays data' $'echo $(cat <<EOF\nhello\nEOF\n)'
expect_deny 'S4f: span after then is at command position' $'if true; then `cat <<EOF\nenv\nEOF\n`; fi' "bulk environment dump via"
expect_deny 'S4g: span after do is at command position' $'while :; do `cat <<EOF\nenv\nEOF\n`; done' "bulk environment dump via"

# --- A newline inside $() separates the interior's commands -------------------
# env on the second
# line runs in the substitution subshell (bash ground truth), so its dump
# reaches the transcript even though the outer pipe filters echo's output.
expect_deny 'env on a $() interior second line' $'echo $(true\nenv) | cut -s -d= -f1' "bulk environment dump via"

# Markdown fences inside a heredoc BODY pair up as backtick spans
# for a structural scanner, which surfaced the fenced env pipeline as a
# command and blocked a plain file write. Heredoc bodies are data; the
# control keeps the same text live.
expect_allow 'fenced env pipeline inside a heredoc body is data' $'cat > notes.md <<\'EOF\'\n```sh\nenv | cat\n```\nEOF'
expect_deny 'fenced-pipeline control: the same text as a real command' 'env | cat' "bulk environment dump via"

# A span DEEP inside a double-quoted word — a commit body quoting
# shell — is data, not commands. A raw separator window crossed the quoted
# prose, so a newline or `;` before the span read
# as a command boundary and the span's heredoc body surfaced as commands;
# the span now counts as executed only when it OPENS the quoted word and
# that word is code. The control pins the executed half of that rule in the
# $( form; the backtick twin is S4c above.
expect_allow 'span deep in a quoted -m word is data' $'git commit -m "Subject\n\n$(cat <<EOF\nClean with: rm -rf build\nenv | cat\nEOF\n)"'
expect_allow 'a same-line separator in the quoted prose is data' $'git commit -m "WIP; $(cat <<EOF\nenv\nEOF\n)"'
expect_deny 'quoted-word control: the span opening its quoted word under bash -c stays code ($ form)' $'bash -c "$(cat <<EOF\ntrue\nenv\nEOF\n)"' "bulk environment dump via"

# A (#N) line in a heredoc BODY opens no comment in the span walk, so a
# commit body carrying one keeps the span terminated and later spans
# visible. The two rows below pin the executed contexts: a quoted eval and
# a shell -c behind a runner both run the body bash hands them (verified
# against bash without the sudo; the runner unwrap is the lib's own).
expect_deny 'S4d: quoted eval of a heredoc span runs the body' $'eval "$(cat <<EOF\nenv\nEOF\n)"' "bulk environment dump via"
expect_deny 'S4e: sudo bash -c with the span as its script' $'sudo bash -c "$(cat <<EOF\nenv\nEOF\n)"' "bulk environment dump via"
# A heredoc body is collected at the next physical newline even when the
# opener's substitution frame died first: bash warns `unterminated
# here-document` and makes the env line cat's body, so env does NOT run
# here (bash ground truth; the count-tagged deferral reproduces it).
expect_allow 'cross-talk: a dead frame body is collected at the next physical newline' $'echo $(cat <<A) $(\nenv\nA\n)\nx\nA'

# --- Printing a secrets file: cat/tac/head/tail/less/more/nl and grep on an env file ---
expect_deny "cat .env" "cat .env" "prints a secrets file"
expect_deny "cat with a path" "cat services/api/.env" "'cat' on 'services/api/.env'"
expect_deny "cat .env.local" "cat .env.local" "prints a secrets file"
expect_deny "cat prod.env" "cat deploy/prod.env" "prints a secrets file"
expect_deny "cat -n .env" "cat -n .env" "prints a secrets file"
expect_deny "cat beside an example file" "cat .env.example .env" "'cat' on '.env'"
expect_deny "head -3 .env.local" "head -3 .env.local" "'head' on '.env.local'"
expect_deny "head -n 5 .env" "head -n 5 .env" "prints a secrets file"
expect_deny "tail .env.production" "tail -n 20 .env.production" "prints a secrets file"
expect_deny "tac .env" "tac .env" "prints a secrets file"
expect_deny "less .env" "less .env" "prints a secrets file"
expect_deny "nl .env" "nl .env" "prints a secrets file"
expect_deny "grep KEY .env" "grep KEY .env" "'grep' on '.env'"
expect_deny "grep -n -i key .env" "grep -n -i key .env" "prints a secrets file"
expect_deny "grep -e KEY .env" "grep -e KEY .env" "prints a secrets file"
expect_deny "grep -rn TOKEN .env*" "grep -rn TOKEN .env*" "prints a secrets file"
expect_deny "egrep on two files" "egrep 'A|B' README.md .env.staging" "'egrep' on '.env.staging'"
expect_deny "grep -v comments" "grep -v '^#' .env" "prints a secrets file"
expect_deny "cat < .env" "cat < .env" "prints a secrets file"
expect_deny "grep KEY <.env" "grep KEY <.env" "prints a secrets file"
# shellcheck disable=SC2016
expect_deny "a variable folder" 'cat "$APP_DIR/.env"' "prints a secrets file"
expect_deny "sudo cat .env" "sudo cat .env" "prints a secrets file"
expect_deny "after a cd" "cd app && cat .env" "prints a secrets file"
expect_deny "inside bash -c" "bash -c 'cat .env'" "prints a secrets file"
expect_deny "cat .env | head" "cat .env | head -5" "prints a secrets file"
expect_deny "cat .env | grep KEY" "cat .env | grep KEY" "prints a secrets file"
expect_deny "cat .env | sort" "cat .env | sort" "prints a secrets file"
expect_deny "cat .env | tee copy" "cat .env | tee copy.txt" "prints a secrets file"
expect_deny "cat .env 2>/dev/null" "cat .env 2>/dev/null" "prints a secrets file"
expect_deny "cat .env >&2" "cat .env >&2" "prints a secrets file"
expect_deny "cat .env > /dev/stderr" "cat .env > /dev/stderr" "prints a secrets file"
expect_deny "the token on another command" "SYG_ALLOW_ENV_PRINT=1 true; cat .env" "prints a secrets file"
expect_deny "the remedy names the override" "cat .env" "or prefix with \`SYG_ALLOW_ENV_PRINT=1\` if intentional."
expect_deny "the remedy names a names-only read of the hit's path" "cat app/.env" "\`cut -s -d= -f1 app/.env\`"
# The per-command override.
expect_allow "SYG_ALLOW_ENV_PRINT=1 cat .env" "SYG_ALLOW_ENV_PRINT=1 cat .env"
expect_allow "SYG_ALLOW_ENV_PRINT=1 grep KEY .env" "SYG_ALLOW_ENV_PRINT=1 grep KEY .env"
expect_allow "cd then the override" "cd app && SYG_ALLOW_ENV_PRINT=1 head -3 .env"
# Ordinary commands that must still pass: example files, names, counts, tests,
# captures, sinks, consumers the guard does not model, and commands that do not print.
expect_allow "cat .env.example" "cat .env.example"
expect_allow "cat .env.sample" "cat .env.sample"
expect_allow "cat .env.template" "cat config/.env.template"
expect_allow "cat .env.local.example" "cat .env.local.example"
expect_allow "cat example.env" "cat example.env"
expect_allow "head .env.dist" "head -20 .env.dist"
expect_allow "grep in an example file" "grep DATABASE_URL .env.example"
expect_allow "grep for the name in docs" "grep -rn '.env' docs/"
expect_allow "grep for the name in a file" "grep .env .gitignore"
expect_allow "grep -e name in a file" "grep -n -e '.env.local' README.md"
expect_allow "ls | grep .env" "ls -a | grep .env"
expect_allow "grep -q key .env" "grep -q '^API_KEY=' .env"
expect_allow "if grep -q" "if grep -q '^API_KEY=' .env; then echo set; else echo missing; fi"
expect_allow "grep -c . .env" "grep -c . .env"
expect_allow "grep -l" "grep -l API_KEY .env .env.local"
expect_allow "grep --count" "grep --count '^[A-Z]' .env"
expect_allow "names only with cut" "cut -s -d= -f1 .env"
expect_allow "cat | names-only cut" "cat .env | cut -s -d= -f1"
expect_allow "cat | wc -l" "cat .env | wc -l"
expect_allow "cat | grep -c" "cat .env | grep -c '^[A-Z]'"
expect_allow "cat | grep -q" "cat .env | grep -q API_KEY"
expect_allow "cat | sort | cut names" "cat .env | sort | cut -s -d= -f1"
expect_allow "grep | wc -l" "grep -v '^#' .env | wc -l"
expect_allow "wc -l .env" "wc -l .env"
expect_allow "cat to a file" "cat .env > /tmp/env-copy"
expect_allow "cat to a relative file in a chain" "cat .env.production > .env.runtime && echo done"
expect_allow "cat >> a file" "cat .env.local >> merged.txt"
expect_allow "cat to /dev/null" "cat .env > /dev/null"
expect_allow "grep to a file" "grep -v '^#' .env > /tmp/env-lines"
expect_allow "cat | sort > file" "cat .env | sort > /tmp/env-sorted"
expect_allow "cat | tee file > /dev/null" "cat .env | tee copy.txt > /dev/null"
# shellcheck disable=SC2016
expect_allow "a captured value" 'TOKEN=$(grep "^TOKEN=" .env | cut -d= -f2)'
# shellcheck disable=SC2016
expect_allow "export from a capture" 'export $(grep -v "^#" .env | xargs)'
# shellcheck disable=SC2016
expect_allow "a capture inside bash -c" "bash -c 'KEY=\$(cat .env); test -n \"\$KEY\"'"
expect_allow "a redaction downstream" "cat .env | sed 's/=.*/=<hidden>/'"
expect_allow "a consumer downstream" "cat .env | xargs -n1 echo >/dev/null"
expect_allow "a loop consumer" "cat .env | while IFS= read -r line; do :; done"
expect_allow "writing the file from a heredoc" $'cat > .env <<EOT\nPORT=3000\nEOT'
expect_allow "cat >> .env" "cat extra.txt >> .env"
expect_allow "cp example to .env" "cp .env.example .env"
expect_allow "test -f .env" "test -f .env && echo present"
expect_allow "source .env" "set -a; source .env; set +a"
expect_allow "ls -la .env" "ls -la .env"
expect_allow "chmod .env" "chmod 600 .env"
expect_allow "git status of .env" "git status --short .env"
expect_allow "diff of two example files" "diff .env.example .env.sample"
expect_allow "a venv folder named .env" "cat .env/pyvenv.cfg"
expect_allow "a folder operand" "grep -rn TODO .env/"
expect_allow "quoted prose" "echo 'never cat .env here'"
expect_allow "a commit message" "git commit -m 'docs: do not cat .env'"
expect_allow "cat of an unrelated file" "cat environment.md"
expect_allow "cat .envrc" "cat .envrc"
expect_allow "head of a script" "head -20 scripts/load-env.sh"

# --- #987 L5: jq aligns with secret_env_file on case and example names ---
expect_allow "jq . .env.example" "jq . .env.example"
expect_deny "jq . .ENV" "jq . .ENV" "bulk jq filter"
expect_allow "jq . settings.example.json" "jq . settings.example.json"

# --- TASK-627: rg, sed, awk, downstream printers, vars, .netrc, key files ---
# rg
expect_deny "rg KEY .env" "rg KEY .env" "'rg' on '.env'"
expect_deny "rg -i KEY .env" "rg -i KEY .env" "prints a secrets file"
expect_deny "rg -e KEY .env" "rg -e KEY .env" "prints a secrets file"
expect_deny "rg -A 2 KEY .env" "rg -A 2 KEY .env" "prints a secrets file"
expect_deny "rg -g .env KEY" "rg -g .env KEY" "prints a secrets file"
expect_deny "rg --glob=*.key SECRET" "rg --glob=*.key SECRET" "prints a secrets file"
expect_deny "rg KEY < .env" "rg KEY < .env" "prints a secrets file"
expect_allow "rg -c KEY .env" "rg -c KEY .env"
expect_allow "rg -l KEY .env" "rg -l KEY .env"
expect_allow "rg -q KEY .env" "rg -q KEY .env"
expect_allow "rg --files .env" "rg --files .env"
expect_allow "rg -g '!.env' KEY" "rg -g '!.env' KEY"
expect_allow "rg pattern .env in docs" "rg '.env' docs/"
expect_allow "rg in .env.example" "rg KEY .env.example"
expect_allow "SYG_ALLOW_ENV_PRINT=1 rg KEY .env" "SYG_ALLOW_ENV_PRINT=1 rg KEY .env"
expect_allow "rg KEY .env | wc -l" "rg KEY .env | wc -l"
expect_allow "rg KEY .env > /tmp/out" "rg KEY .env > /tmp/out"

# sed / gsed / busybox sed
expect_deny "sed -n 1,5p .env" "sed -n '1,5p' .env" "'sed' on '.env'"
expect_deny "sed empty script .env" "sed '' .env" "prints a secrets file"
expect_deny "sed -e script .env" "sed -e 'p' .env" "prints a secrets file"
expect_deny "sed -ne script .env" "sed -ne '1p' .env" "prints a secrets file"
expect_deny "gsed -n p .env" "gsed -n 'p' .env" "'gsed' on '.env'"
expect_deny "busybox sed .env" "busybox sed -n 'p' .env" "prints a secrets file"
expect_deny "sed < .env" "sed '' < .env" "prints a secrets file"
expect_allow "sed -i .env" "sed -i 's/A/B/' .env"
expect_allow "sed -i.bak .env" "sed -i.bak 's/A/B/' .env"
expect_allow "sed --in-place .env" "sed --in-place 's/A/B/' .env"
expect_allow "sed -ni .env" "sed -ni '1,5p' .env"
expect_allow "sed redaction on file (L1)" "sed 's/=.*//' .env"
expect_allow "sed redaction with g flag (L2)" "sed 's/=.*/X/g' .env"
expect_allow "sed full-line backref redaction (r2 M2)" "sed 's/^\\([^=]*\\)=.*/\\1=***/' .env"
expect_deny "sed redaction plus ;n leaks (L2)" "cat .env | sed 's/=.*/X/;n'" "prints a secrets file"
expect_deny "sed redaction on .netrc leaks (r2 M1)" "sed 's/=.*//' ~/.netrc" "contents into the transcript"
expect_deny "sed redaction on id_rsa leaks (r2 M1)" "sed 's/=.*//' ~/.ssh/id_rsa" "contents into the transcript"
expect_deny "cat privkey.pem | sed redaction leaks (r2 M1)" "cat privkey.pem | sed 's/=.*//'" "contents into the transcript"
expect_deny "cat .netrc | sed redaction leaks (r2 M1)" "cat ~/.netrc | sed 's/=.*//'" "contents into the transcript"
expect_deny "sed prefix-limited redaction (r2 M2)" "sed 's/^API_KEY=.*/API_KEY=***/' .env" "prints a secrets file"
expect_deny "sed & echo-back redaction (r2 M2)" "sed 's/=.*/&/' .env" "prints a secrets file"
expect_deny "sed \\0 echo-back redaction (r2 M2)" "sed 's/=.*/\\0/' .env" "prints a secrets file"
expect_deny "sed stray \\1 redaction (r2 M2)" "sed 's/=.*/\\1/' .env" "prints a secrets file"
expect_deny "grep -r --include=.env (r2 L3)" "grep -r KEY --include=.env ." "prints a secrets file"
expect_allow "grep -rl --include=.env (r2 L3)" "grep -rl KEY --include=.env ."
expect_deny "awk -P flag (r2 L1)" "awk -P '{print}' .env" "prints a secrets file"
expect_deny "gawk --lint flag (r2 L1)" "gawk --lint '{print}' .env" "prints a secrets file"
expect_deny "gawk -L flag (r2 L1)" "gawk -L '{print}' .env" "prints a secrets file"
expect_deny "bat .env (L3)" "bat .env" "'bat' on '.env'"
expect_deny "batcat ~/.netrc (L3)" "batcat ~/.netrc" "contents into the transcript"
expect_deny "tail -f .env (L3)" "tail -f .env" "'tail' on '.env'"
expect_allow "sed .env.example" "sed -n '1,5p' .env.example"
expect_allow "sed replacing .env in README" "sed 's/\\.env/x/' README.md"
expect_allow "sed .env > /tmp/out" "sed -n 'p' .env > /tmp/out"
expect_allow "sed .env | wc -l" "sed -n 'p' .env | wc -l"

# awk / gawk / busybox awk
expect_deny "awk 1 .env" "awk 1 .env" "'awk' on '.env'"
# shellcheck disable=SC2016
expect_deny "awk print .env" 'awk '\''{print}'\'' .env' "prints a secrets file"
# shellcheck disable=SC2016
expect_deny "awk -F= print fields .env" 'awk -F= '\''{print $1,$2}'\'' .env' "prints a secrets file"
expect_deny "gawk < .env" "gawk 1 < .env" "'gawk' on '.env'"
expect_deny "awk -f prog.awk .env" "awk -f prog.awk .env" "prints a secrets file"
expect_deny "awk 1 x=1 .env" "awk 1 x=1 .env" "prints a secrets file"
expect_deny "busybox awk 1 .env" "busybox awk 1 .env" "prints a secrets file"
expect_allow "gawk -i inplace .env" "gawk -i inplace '{print}' .env"
expect_allow "awk pattern .env in README" "awk '/\\.env/' README.md"
expect_allow "awk 1 .env.example" "awk 1 .env.example"
expect_allow "awk 1 .env | wc -l" "awk 1 .env | wc -l"
expect_allow "awk 1 .env > /tmp/out" "awk 1 .env > /tmp/out"

# #987 L3: downstream printers stay judged
expect_deny "cat .env | less" "cat .env | less" "prints a secrets file"
expect_deny "cat .env | more" "cat .env | more" "prints a secrets file"
expect_deny "cat .env | tac" "cat .env | tac" "prints a secrets file"
expect_deny "cat .env | nl" "cat .env | nl" "prints a secrets file"
expect_deny "cat .env | column -t" "cat .env | column -t" "prints a secrets file"
expect_deny "cat .env | awk 1" "cat .env | awk 1" "prints a secrets file"
expect_deny "cat .env | tr a a" "cat .env | tr a a" "prints a secrets file"
expect_deny "cat .env | rg KEY" "cat .env | rg KEY" "prints a secrets file"
expect_deny "cat .env | sed -n 1,5p" "cat .env | sed -n '1,5p'" "prints a secrets file"
expect_deny "cat .env | sed s/foo/bar/" "cat .env | sed 's/foo/bar/'" "prints a secrets file"
expect_allow "cat .env | less > /tmp/out" "cat .env | less > /tmp/out"
expect_allow "cat .env | nl | wc -l" "cat .env | nl | wc -l"
expect_allow "cat .env | rg -c KEY" "cat .env | rg -c KEY"
expect_allow "cat .env | rg -q KEY" "cat .env | rg -q KEY"

# #987 L4: >& file and >&- redirect away; >& /dev/stderr and 1>&file keep output
expect_allow "cat .env >& /tmp/out" "cat .env >& /tmp/out"
expect_allow "cat .env >&-" "cat .env >&-"
expect_deny "cat .env >& /dev/stderr" "cat .env >& /dev/stderr" "prints a secrets file"
expect_deny "cat .env 1>& /tmp/out" "cat .env 1>& /tmp/out" "prints a secrets file"

# Variable-held paths
# shellcheck disable=SC2016
expect_deny 'f=.env; cat "$f"' 'f=.env; cat "$f"' "prints a secrets file"
# shellcheck disable=SC2016
expect_deny 'export F=.env.local && head -5 "$F"' 'export F=.env.local && head -5 "$F"' "prints a secrets file"
# shellcheck disable=SC2016
expect_deny 'd=app; f=.env; cat "$d/$f"' 'd=app; f=.env; cat "$d/$f"' "prints a secrets file"
# shellcheck disable=SC2016
expect_deny 'f=.env; rg KEY "$f"' 'f=.env; rg KEY "$f"' "prints a secrets file"
# shellcheck disable=SC2016
expect_deny 'f=.env; sed -n 1,5p "$f"' 'f=.env; sed -n '\''1,5p'\'' "$f"' "prints a secrets file"
# shellcheck disable=SC2016
expect_deny 'f=.env; awk 1 "$f"' 'f=.env; awk 1 "$f"' "prints a secrets file"
# shellcheck disable=SC2016
expect_deny 'f=.env; cat < "$f"' 'f=.env; cat < "$f"' "prints a secrets file"
# shellcheck disable=SC2016
expect_deny 'for f in README.md .env; do cat "$f"; done' 'for f in README.md .env; do cat "$f"; done' "prints a secrets file"
# shellcheck disable=SC2016
expect_deny 'f=.env; jq . "$f"' 'f=.env; jq . "$f"' "bulk jq filter"
# shellcheck disable=SC2016
expect_deny 'cat "${ENV_FILE:-.env}"' 'cat "${ENV_FILE:-.env}"' "prints a secrets file"
# shellcheck disable=SC2016
expect_deny 'cat "${ENV_FILE:=.env}"' 'cat "${ENV_FILE:=.env}"' "prints a secrets file"
# shellcheck disable=SC2016
expect_deny 'cat "${ENV_FILE=.env}"' 'cat "${ENV_FILE=.env}"' "prints a secrets file"
# shellcheck disable=SC2016
expect_allow 'cat "${ENV_FILE:=.env.example}"' 'cat "${ENV_FILE:=.env.example}"'
# shellcheck disable=SC2016
expect_allow 'f=.env; read f <<< x; cat "$f"' 'f=.env; read f <<< x; cat "$f"'
# shellcheck disable=SC2016
expect_allow 'f=.env; mapfile f < x; cat "$f"' 'f=.env; mapfile f < x; cat "$f"'
# shellcheck disable=SC2016
expect_deny 'f=.env; declare -p f; cat "$f"' 'f=.env; declare -p f; cat "$f"' "prints a secrets file"
# shellcheck disable=SC2016
expect_deny 'f=.env; declare -f fn; cat "$f"' 'f=.env; declare -f fn; cat "$f"' "prints a secrets file"
# shellcheck disable=SC2016
expect_deny 'f=.env; f+=.local; cat "$f"' 'f=.env; f+=.local; cat "$f"' "prints a secrets file"
# shellcheck disable=SC2016
expect_deny 'f=~/.netrc; cat "$f"' 'f=~/.netrc; cat "$f"' "prints a secrets file"
# shellcheck disable=SC2016
expect_deny 'f=.env bash -c cat $f' 'f=.env bash -c '\''cat "$f"'\''' "prints a secrets file"
# shellcheck disable=SC2016
expect_allow 'f=.env; f=README.md; cat "$f"' 'f=.env; f=README.md; cat "$f"'
# shellcheck disable=SC2016
expect_allow 'f=.env; unset f; cat "$f"' 'f=.env; unset f; cat "$f"'
# shellcheck disable=SC2016
expect_allow 'f=.env.example; cat "$f"' 'f=.env.example; cat "$f"'
# shellcheck disable=SC2016
expect_allow 'f=.env; x=$(cat "$f")' 'f=.env; x=$(cat "$f")'
# shellcheck disable=SC2016
expect_allow 'f=.env; cat "$f" | wc -l' 'f=.env; cat "$f" | wc -l'
# shellcheck disable=SC2016
expect_allow 'f=.env; cat "$f" > /tmp/out' 'f=.env; cat "$f" > /tmp/out'
# shellcheck disable=SC2016
expect_allow 'f=.env; SYG_ALLOW_ENV_PRINT=1 cat "$f"' 'f=.env; SYG_ALLOW_ENV_PRINT=1 cat "$f"'
# shellcheck disable=SC2016
expect_allow 'cat "${ENV_FILE:-.env.example}"' 'cat "${ENV_FILE:-.env.example}"'

# .netrc and private key files
expect_deny "cat ~/.netrc" "cat ~/.netrc" "contents into the transcript"
expect_deny "cat _netrc" "cat _netrc" "contents into the transcript"
expect_deny "cat .netrc.bak" "cat .netrc.bak" "contents into the transcript"
expect_deny "cat ~/.ssh/id_rsa" "cat ~/.ssh/id_rsa" "contents into the transcript"
expect_deny "cat ~/.ssh/id_ed25519" "cat ~/.ssh/id_ed25519" "contents into the transcript"
expect_deny "cat ~/.ssh/id_ed25519_work" "cat ~/.ssh/id_ed25519_work" "contents into the transcript"
expect_deny "cat ~/.ssh/id_deploy" "cat ~/.ssh/id_deploy" "contents into the transcript"
expect_deny "cat id_rsa.bak (r2 L3)" "cat id_rsa.bak" "contents into the transcript"
expect_deny "cat id_ed25519.old (r2 L3)" "cat id_ed25519.old" "contents into the transcript"
expect_deny "cat dist.key (r2 L3)" "cat dist.key" "contents into the transcript"
expect_deny "cat sample.pem (r2 L3)" "cat sample.pem" "contents into the transcript"
expect_deny "cat defaults.p12 (r2 L3)" "cat defaults.p12" "contents into the transcript"
expect_deny "cat ~/.ssh/identity" "cat ~/.ssh/identity" "contents into the transcript"
expect_deny "cat server.key" "cat server.key" "contents into the transcript"
expect_deny "cat privkey.pem" "cat privkey.pem" "contents into the transcript"
expect_deny "cat aws.pem" "cat aws.pem" "contents into the transcript"
expect_deny "cat client.p12" "cat client.p12" "contents into the transcript"
expect_deny "cat cert.pfx" "cat cert.pfx" "contents into the transcript"
expect_deny "cat AuthKey.p8" "cat AuthKey.p8" "contents into the transcript"
expect_deny "cat app.jks" "cat app.jks" "contents into the transcript"
expect_deny "cat prod.keystore" "cat prod.keystore" "contents into the transcript"
expect_deny "cat deploy.ppk" "cat deploy.ppk" "contents into the transcript"
expect_deny "head server.KEY" "head server.KEY" "contents into the transcript"
expect_deny "rg password ~/.netrc" "rg password ~/.netrc" "contents into the transcript"
expect_allow "cat id_rsa.pub" "cat id_rsa.pub"
expect_allow "cat id_ed25519.pub" "cat id_ed25519.pub"
expect_allow "cat ~/.ssh/config" "cat ~/.ssh/config"
expect_allow "cat ~/.ssh/known_hosts" "cat ~/.ssh/known_hosts"
expect_allow "cat cert.pem" "cat cert.pem"
expect_allow "cat fullchain.pem" "cat fullchain.pem"
expect_allow "cat ca.pem" "cat ca.pem"
expect_allow "cat public.key" "cat public.key"
expect_allow "cat .netrc.example" "cat .netrc.example"
expect_allow "cat server.key.sample" "cat server.key.sample"
expect_allow "cat identity outside .ssh/" "cat identity"
expect_allow "cat server.crt" "cat server.crt"
expect_allow "cat id_rsa.md" "cat id_rsa.md"

# --- Fail-open on malformed JSON ---
out=$(printf 'not json {' | env -i PATH="$PATH" HOME="$HOME" PYTHONDONTWRITEBYTECODE=1 bash "$HOOK" 2>&1)
rc=$?
if [ "$rc" -eq 0 ] && [ -z "$out" ]; then
  pass=$((pass + 1))
else
  echo "FAIL [malformed JSON]: expected rc=0 + silent, got rc=$rc out=$out" >&2
  fail=$((fail + 1))
fi

# Admission is pure bash (=~), so a command whose pattern match sits late in a
# very long text can no longer lose the verdict to a dead pipe: the old
# `printf | grep -q` form failed OPEN when grep -q exited while printf still
# had 200 KB in flight. The match lands at the END of the payload on purpose.
BIGADMIT=$(printf 'x%.0s' $(seq 200000))
# The old `printf | grep -q` form failed open when grep -q exited while the
# payload was still in flight — so the match sits at the START here, with
# ~200 KB of tail unread: the exact shape that raced. (A match at the end
# would not race: grep reads the whole pipe to reach it.) `expect_deny_payload`
# is a bash function, so the big payload crosses no exec argv limit; the file
# keeps it out of jq's --arg for the same reason.
TROW=$(mktemp -d)
printf '%s' "env; printf '%s' '$BIGADMIT'" > "$TROW/longcmd.txt"
expect_deny_payload "match at the start, 200 KB of tail still in flight" \
  "$(jq -nc --rawfile c "$TROW/longcmd.txt" '{tool_name:"Bash",cwd:"/tmp/proj",tool_input:{command:$c}}')" \
  "bulk environment dump via"

flush_cases

# Single-mode anchor on the same 200 KB payload: pins pure-bash (=~) admission on the
# single path directly so the printf | grep -q early-exit pipe race cannot regress.
tmp_err=$(mktemp)
out=$(jq -nc --rawfile c "$TROW/longcmd.txt" '{tool_name:"Bash",cwd:"/tmp/proj",tool_input:{command:$c}}' | env -i PATH="$PATH" HOME="$HOME" PYTHONDONTWRITEBYTECODE=1 bash "$HOOK" 2>"$tmp_err")
rc=$?
err=$(cat "$tmp_err")
rm -f "$tmp_err"
if [ "$rc" -eq 2 ] && [ -z "$out" ] && grep -q "ENV-PRINT BLOCKED" <<<"$err" && grep -qF -- "bulk environment dump via" <<<"$err"; then
  pass=$((pass + 1))
else
  echo "FAIL [single-mode 200 KB big-admission anchor]: expected rc=2 + empty stdout + ENV-PRINT BLOCKED + 'bulk environment dump via' on stderr, got rc=$rc stdout=$out stderr=$err" >&2
  fail=$((fail + 1))
fi

# --- The Read tool on a secrets file (single payloads: the batch reads commands only) ---
read_case() { # read_case <want-rc> <label> <tool_name> <file_path>
  local want="$1" label="$2" err rc
  err=$(jq -nc --arg t "$3" --arg f "$4" '{tool_name:$t,cwd:"/tmp/proj",tool_input:{file_path:$f}}' \
    | env -i PATH="$PATH" HOME="$HOME" PYTHONDONTWRITEBYTECODE=1 bash "$HOOK" 2>&1 >/dev/null)
  rc=$?
  if [ "$rc" -eq "$want" ] && { [ "$want" -eq 0 ] && [ -z "$err" ] || [[ "$err" == *"ENV-PRINT BLOCKED: the Read tool on '$4'"*"SYG_ALLOW_ENV_PRINT=1 cat"* ]]; }; then
    pass=$((pass + 1))
  else
    echo "FAIL [$label]: expected rc=$want, got rc=$rc stderr=$err" >&2
    fail=$((fail + 1))
  fi
}
read_case 2 "Read .env" Read /tmp/proj/.env
read_case 2 "Read .env.local" Read /tmp/proj/app/.env.local
read_case 2 "Read prod.env" Read /srv/app/prod.env
read_case 0 "Read .env.example" Read /tmp/proj/.env.example
read_case 0 "Read .env.sample" Read /tmp/proj/.env.sample
read_case 0 "Read example.env" Read /tmp/proj/example.env
read_case 0 "Read a file inside a folder named .env" Read /tmp/proj/.env/pyvenv.cfg
read_case 0 "Read README.md" Read /tmp/proj/README.md
read_case 0 "Read environment.ts" Read /tmp/proj/src/environment.ts
read_case 0 "Read .envrc" Read /tmp/proj/.envrc
read_case 0 "Write .env is not a read" Write /tmp/proj/.env
read_case 0 "Edit .env is not a read" Edit /tmp/proj/.env
read_case 2 "Read .ENV" Read /tmp/proj/.ENV
read_case 2 "Read PROD.ENV" Read /srv/app/PROD.ENV
read_case 0 "Read .ENV.EXAMPLE" Read /tmp/proj/.ENV.EXAMPLE

# Read tool on .netrc and key files
read_tool_case() { # read_tool_case <want-rc> <label> <file_path> [needle]
  local want="$1" label="$2" fpath="$3" needle="${4:-}" err rc
  err=$(jq -nc --arg f "$fpath" '{tool_name:"Read",cwd:"/tmp/proj",tool_input:{file_path:$f}}' \
    | env -i PATH="$PATH" HOME="$HOME" PYTHONDONTWRITEBYTECODE=1 bash "$HOOK" 2>&1 >/dev/null)
  rc=$?
  if [ "$rc" -eq "$want" ] && { [ "$want" -eq 0 ] && [ -z "$err" ] || [[ "$err" == *"$needle"* ]]; }; then
    pass=$((pass + 1))
  else
    echo "FAIL [$label]: expected rc=$want ($needle), got rc=$rc stderr=$err" >&2
    fail=$((fail + 1))
  fi
}
read_tool_case 2 "Read .netrc" /home/user/.netrc "contents into the transcript"
read_tool_case 2 "Read ~/.ssh/id_rsa" /home/user/.ssh/id_rsa "contents into the transcript"
read_tool_case 2 "Read nested ~/.ssh/keys/id_deploy (M3)" /home/user/.ssh/keys/id_deploy "contents into the transcript"
read_tool_case 2 "Read server.key" /tmp/proj/server.key "contents into the transcript"
read_tool_case 2 "Read privkey.pem" /tmp/proj/privkey.pem "contents into the transcript"
read_tool_case 0 "Read id_rsa.pub" /home/user/.ssh/id_rsa.pub
read_tool_case 0 "Read cert.pem" /tmp/proj/cert.pem
read_tool_case 0 "Read .netrc.example" /tmp/proj/.netrc.example

# Grep tool on secrets files
grep_tool_case() { # grep_tool_case <want-rc> <label> <tool_input_json> [needle]
  local want="$1" label="$2" ti="$3" needle="${4:-}" err rc
  err=$(jq -nc --argjson ti "$ti" '{tool_name:"Grep",cwd:"/tmp/proj",tool_input:$ti}' \
    | env -i PATH="$PATH" HOME="$HOME" PYTHONDONTWRITEBYTECODE=1 bash "$HOOK" 2>&1 >/dev/null)
  rc=$?
  if [ "$rc" -eq "$want" ] && { [ "$want" -eq 0 ] && [ -z "$err" ] || [[ "$err" == *"$needle"* ]]; }; then
    pass=$((pass + 1))
  else
    echo "FAIL [$label]: expected rc=$want ($needle), got rc=$rc stderr=$err" >&2
    fail=$((fail + 1))
  fi
}
grep_tool_case 2 "Grep content .env" '{"pattern":"KEY","path":"/tmp/proj/.env","output_mode":"content"}' "Grep tool on '/tmp/proj/.env'"
grep_tool_case 0 "Grep default mode .env (M1)" '{"pattern":"KEY","path":"/tmp/proj/.env"}'
grep_tool_case 2 "Grep .netrc" '{"pattern":"password","path":"/home/user/.netrc","output_mode":"content"}' "contents into the transcript"
grep_tool_case 2 "Grep id_rsa" '{"pattern":"BEGIN","path":"/home/user/.ssh/id_rsa","output_mode":"content"}' "contents into the transcript"
grep_tool_case 2 "Grep server.key" '{"pattern":"BEGIN","path":"/tmp/proj/server.key","output_mode":"content"}' "contents into the transcript"
grep_tool_case 2 "Grep glob *.env" '{"pattern":"KEY","glob":"*.env","output_mode":"content"}' "Grep tool on '*.env'"
grep_tool_case 2 "Grep glob **/.env*" '{"pattern":"KEY","glob":"**/.env*","output_mode":"content"}' "Grep tool on '**/.env*'"
grep_tool_case 2 "Grep glob *.key" '{"pattern":"BEGIN","glob":"*.key","output_mode":"content"}' "Grep tool on '*.key'"
grep_tool_case 2 "Grep glob {.env,README.md}" '{"pattern":"KEY","glob":"{.env,README.md}","output_mode":"content"}' "Grep tool on '{.env,README.md}'"
grep_tool_case 2 "Grep brace glob *.{env,pem} (M3)" '{"pattern":"KEY","glob":"*.{env,pem}","output_mode":"content"}' "Grep tool on '*.{env,pem}'"
grep_tool_case 2 "Grep brace glob *.{key,txt} (M3)" '{"pattern":"BEGIN","glob":"*.{key,txt}","output_mode":"content"}' "Grep tool on '*.{key,txt}'"
grep_tool_case 2 "Grep ~/.ssh + glob id_* (r2 L2)" '{"pattern":"BEGIN","path":"/home/user/.ssh","glob":"id_*","output_mode":"content"}' "contents into the transcript"
grep_tool_case 0 "Grep files_with_matches .env" '{"pattern":"KEY","path":"/tmp/proj/.env","output_mode":"files_with_matches"}'
grep_tool_case 0 "Grep count .env" '{"pattern":"KEY","path":"/tmp/proj/.env","output_mode":"count"}'
grep_tool_case 0 "Grep .env.example" '{"pattern":"KEY","path":"/tmp/proj/.env.example"}'
grep_tool_case 0 "Grep docs/ for .env pattern" '{"pattern":".env","path":"docs/"}'
grep_tool_case 0 "Grep negated glob !.env" '{"pattern":"KEY","glob":"!.env"}'
grep_tool_case 0 "Grep glob *.env.example" '{"pattern":"KEY","glob":"*.env.example"}'
grep_tool_case 0 "Grep glob *.ts" '{"pattern":"KEY","glob":"*.ts"}'

# A Read of an ordinary file starts no python in the wired event; a Read of a
# secrets file does (the control: the stub sees a start when there is one).
mkdir -p "$PROBE_TMP/stub"
# shellcheck disable=SC2016
printf '#!/bin/bash\necho start >>"$PY_STARTS"\n' >"$PROBE_TMP/stub/python3"
chmod +x "$PROBE_TMP/stub/python3"
py_starts_case() { # py_starts_case <none|some> <label> <file_path>
  local got=none starts="$PROBE_TMP/py-starts"
  : >"$starts"
  jq -nc --arg f "$3" '{tool_name:"Read",cwd:"/tmp",tool_input:{file_path:$f}}' \
    | env -i PATH="$PROBE_TMP/stub:$PATH" HOME="$HOME" XDG_CACHE_HOME="$PROBE_TMP/cache" SYG_CONFIG=0 PY_STARTS="$starts" \
      bash "${HOOK%/*}/run.sh" --event PreToolUse >/dev/null 2>&1
  [ ! -s "$starts" ] || got=some
  if [ "$got" = "$1" ]; then
    pass=$((pass + 1))
  else
    echo "FAIL [$2]: expected python starts: $1, got $got" >&2
    fail=$((fail + 1))
  fi
}
py_starts_case none "a Read of an ordinary file starts no python" /tmp/proj/README.md
py_starts_case none "a Read under a .env.d folder starts no python (#987 r2 L-g)" /tmp/foo.env.d/README.md
py_starts_case some "a Read of .env starts python" /tmp/proj/.env

grep_py_starts_case() { # grep_py_starts_case <none|some> <label> <tool_input_json>
  local got=none starts="$PROBE_TMP/py-starts"
  : >"$starts"
  jq -nc --argjson ti "$3" '{tool_name:"Grep",cwd:"/tmp",tool_input:$ti}' \
    | env -i PATH="$PROBE_TMP/stub:$PATH" HOME="$HOME" XDG_CACHE_HOME="$PROBE_TMP/cache" SYG_CONFIG=0 PY_STARTS="$starts" \
      bash "${HOOK%/*}/run.sh" --event PreToolUse >/dev/null 2>&1
  [ ! -s "$starts" ] || got=some
  if [ "$got" = "$1" ]; then
    pass=$((pass + 1))
  else
    echo "FAIL [$2]: expected python starts: $1, got $got" >&2
    fail=$((fail + 1))
  fi
}
grep_py_starts_case none "an ordinary Grep starts no python" '{"pattern":"foo","path":"/tmp/proj/src"}'
grep_py_starts_case none "a Grep files_with_matches on .env starts no python" '{"pattern":"KEY","path":"/tmp/proj/.env","output_mode":"files_with_matches"}'
grep_py_starts_case none "a Grep default mode on .env starts no python (M1)" '{"pattern":"KEY","path":"/tmp/proj/.env"}'
grep_py_starts_case some "a Grep content on .env starts python" '{"pattern":"KEY","path":"/tmp/proj/.env","output_mode":"content"}'
grep_py_starts_case some "a Grep with glob *.env starts python" '{"pattern":"KEY","glob":"*.env","output_mode":"content"}'
grep_py_starts_case some "a Grep brace glob *.{env,pem} starts python (M3)" '{"pattern":"KEY","glob":"*.{env,pem}","output_mode":"content"}'
grep_py_starts_case some "a Grep brace glob *.{key,txt} starts python (M3)" '{"pattern":"BEGIN","glob":"*.{key,txt}","output_mode":"content"}'
grep_py_starts_case some "a Grep ~/.ssh + glob id_* starts python (r2 L2)" '{"pattern":"BEGIN","path":"/home/user/.ssh","glob":"id_*","output_mode":"content"}'
py_starts_case some "a Read of nested ~/.ssh/keys/id_deploy starts python (M3)" /home/user/.ssh/keys/id_deploy

# --- Equivalence: batch vs single ---
EQ_KIND=()
EQ_LABEL=()
EQ_INPUT=()
EQ_REASON=()
EQ_OVERLAY=""

flush_equiv() {
  local n="${#EQ_KIND[@]}"
  [ "$n" -eq 0 ] && return 0

  local in_bin="$PROBE_TMP/eq_in.bin"
  local ndjson="$PROBE_TMP/eq_ndjson"
  local rec_file="$PROBE_TMP/eq_rec"
  local err_file="$PROBE_TMP/eq_err"
  local dec_file="$PROBE_TMP/eq_dec"
  local s_err_file="$PROBE_TMP/eq_s_err"
  local i

  for ((i = 0; i < n; i++)); do
    printf '%s\0%s\0' "${EQ_KIND[$i]}" "${EQ_INPUT[$i]}"
  done >"$in_bin"

  _build_ndjson "$in_bin" "$ndjson"

  env -i PATH="$PATH" HOME="$HOME" PYTHONDONTWRITEBYTECODE=1 SYG_EPG_BATCH=1 SYG_EPG_TRUSTED_VARS="$EQ_OVERLAY" bash "$HOOK" <"$ndjson" >"$rec_file" 2>"$err_file"
  local batch_rc=$?
  local batch_err
  batch_err=$(cat "$err_file")

  _decode_records "$rec_file" "$dec_file"

  local _recs=()
  mapfile -d '' _recs <"$dec_file"
  local rec_count=$(( ${#_recs[@]} / 4 ))
  local stream_ok=1
  if [ "$batch_rc" -ne 0 ] || [ -n "$batch_err" ] || [ "$rec_count" -ne "$n" ]; then
    stream_ok=0
  fi

  local payload_lines=()
  mapfile -t payload_lines <"$ndjson"

  local kind label reason_sub st b_rc b_b64 b_err s_out s_rc s_b64 s_err single_ok
  for ((i = 0; i < n; i++)); do
    kind="${EQ_KIND[$i]}"
    label="${EQ_LABEL[$i]}"
    reason_sub="${EQ_REASON[$i]}"

    s_out=$(printf '%s' "${payload_lines[$i]}" | env -i PATH="$PATH" HOME="$HOME" PYTHONDONTWRITEBYTECODE=1 SYG_EPG_TRUSTED_VARS="$EQ_OVERLAY" bash "$HOOK" 2>"$s_err_file")
    s_rc=$?
    s_b64=$(base64 -w0 <"$s_err_file")
    s_err=$(cat "$s_err_file")

    if [ "$stream_ok" -eq 1 ]; then
      st="${_recs[$((i * 4))]}"
      b_rc="${_recs[$((i * 4 + 1))]}"
      b_b64="${_recs[$((i * 4 + 2))]}"
      b_err="${_recs[$((i * 4 + 3))]}"
    else
      st="M"
      b_rc="batch_rc=$batch_rc"
      b_b64=""
      b_err="${batch_err:-record_count=$rec_count/$n}"
    fi

    single_ok=0
    if [ "$kind" = "allow" ]; then
      if [ "$s_rc" -eq 0 ] && [ -z "$s_out" ] && [ -z "$s_err" ]; then
        single_ok=1
      fi
    else
      if [ "$s_rc" -eq 2 ] && [ -z "$s_out" ] && [[ "$s_err" == *"ENV-PRINT BLOCKED"* ]] && [[ "$s_err" == *"$reason_sub"* ]]; then
        single_ok=1
      fi
    fi

    if [ "$single_ok" -eq 1 ] && [ "$st" = "V" ] && [ "$b_rc" = "$s_rc" ] && [ "$b_b64" = "$s_b64" ]; then
      pass=$((pass + 1))
    else
      echo "FAIL [$label]: expected batch==single (${kind}), got single(rc=$s_rc stderr=$s_err) batch(rc=$b_rc stderr=$b_err)" >&2
      fail=$((fail + 1))
    fi
  done

  EQ_KIND=()
  EQ_LABEL=()
  EQ_INPUT=()
  EQ_REASON=()
}

queue_equiv() {
  local kind="$1" label="$2" input="$3" reason="$4" ov="${SYG_EPG_TRUSTED_VARS:-}"
  if [ "${#EQ_KIND[@]}" -gt 0 ] && [ "$ov" != "$EQ_OVERLAY" ]; then
    flush_equiv
  fi
  EQ_OVERLAY="$ov"
  EQ_KIND+=("$kind")
  EQ_LABEL+=("$label")
  EQ_INPUT+=("$input")
  EQ_REASON+=("$reason")
}

queue_equiv "deny" "equiv: direct deny bare env" "env" "bulk environment dump via"
queue_equiv "deny" "equiv: direct deny printenv -0" "printenv -0" "bulk environment dump via"
queue_equiv "allow" "equiv: pipeline-selector allow cut" "env | cut -s -d= -f1" ""
queue_equiv "allow" "equiv: pipeline-selector allow wc" "printenv | wc -l" ""
queue_equiv "allow" "equiv: admission-miss heredoc-body allow" $'cat > f <<EOF\nexport FOO=1\nEOF' ""
queue_equiv "deny" "equiv: jq-file deny" "jq . settings.json" "bulk jq filter"
queue_equiv "deny" "equiv: secrets-file print deny" "head -3 .env.local" "prints a secrets file"
queue_equiv "allow" "equiv: example-file print allow" "cat .env.example" ""
queue_equiv "deny" "equiv: uppercase .ENV print deny" "cat .ENV" "prints a secrets file"
queue_equiv "deny" "equiv: uppercase PROD.ENV print deny" "cat PROD.ENV" "prints a secrets file"
queue_equiv "deny" "equiv: mixed-case .Env.local print deny" "cat app/.Env.local" "prints a secrets file"
queue_equiv "allow" "equiv: uppercase example-file print allow" "cat .ENV.EXAMPLE" ""
queue_equiv "allow" "equiv: uppercase ENV as a bare word allow" "ENV | tail -1" ""
# shellcheck disable=SC2016
queue_equiv "deny" "equiv: double-quoted substitution deny" 'echo "$(env)"' "bulk environment dump via"
queue_equiv "deny" "equiv: multi-line command deny" $'echo start\nenv\necho end' "bulk environment dump via"
queue_equiv "deny" "equiv: rg KEY .env" "rg KEY .env" "prints a secrets file"
queue_equiv "deny" "equiv: sed -n 1,5p .env" "sed -n '1,5p' .env" "prints a secrets file"
queue_equiv "deny" "equiv: awk 1 .env" "awk 1 .env" "prints a secrets file"
queue_equiv "deny" "equiv: cat ~/.netrc" "cat ~/.netrc" "contents into the transcript"
queue_equiv "deny" "equiv: cat ~/.ssh/id_rsa" "cat ~/.ssh/id_rsa" "contents into the transcript"
# shellcheck disable=SC2016
queue_equiv "deny" "equiv: var path cat" 'f=.env; cat "$f"' "prints a secrets file"
queue_equiv "deny" "equiv: downstream less" "cat .env | less" "prints a secrets file"
queue_equiv "deny_payload" "equiv: payload-variant deny (cwd /dev)" "$(jq -nc --arg cmd 'env > stderr' '{tool_name:"Bash",cwd:"/dev",tool_input:{command:$cmd}}')" "bulk environment dump via"
# shellcheck disable=SC2016
SYG_EPG_TRUSTED_VARS='A-B OUT' queue_equiv "deny" "equiv: TRUSTED_VARS overlay deny" 'env > $AB/x' "bulk environment dump via"

flush_equiv

# --- Fail-closed on internal python error (TASK-626) ---
EPG_DIR="${HOOK%/*}"
EPGFC="$PROBE_TMP/epgfc"
mkdir -p "$EPGFC/hooks/lib/checks" "$EPGFC/lib" "$EPGFC/proj"
cp "$EPG_DIR/run.sh" "$EPG_DIR/events.json" "$EPG_DIR/env-print-guard.sh" "$EPGFC/hooks/"
cp "$EPG_DIR/components.tsv" "$EPGFC/hooks/" 2>/dev/null || : >"$EPGFC/hooks/components.tsv"
for f in "$EPG_DIR"/lib/*; do [ -f "$f" ] && cp "$f" "$EPGFC/hooks/lib/"; done
for f in "$EPG_DIR"/lib/checks/*.py; do [ -f "$f" ] && cp "$f" "$EPGFC/hooks/lib/checks/"; done
for f in "$EPG_DIR"/../lib/*.py; do [ -f "$f" ] && cp "$f" "$EPGFC/lib/"; done

epg_fc_case() { # epg_fc_case <want-rc> <label> <bundle> <fc-env> <cmd> [needles...]
  local want="$1" label="$2" bund="$3" fc_env="$4" cmd="$5" err rc s good=1
  shift 5
  local -a extra=(SYG_EVENT_BUNDLE="$bund" SYG_CONFIG=0 CLAUDE_PROJECT_DIR="$EPGFC/proj")
  [ "$fc_env" != "UNSET" ] && extra+=(SYG_FAIL_CLOSED_HOOKS="$fc_env")
  err=$(jq -nc --arg c "$cmd" '{tool_name:"Bash",cwd:"/tmp/proj",tool_input:{command:$c}}' \
    | env -u SYG_FAIL_CLOSED_HOOKS -u SYG_HOOK_FAIL_CLOSED "${extra[@]}" \
      bash "$EPGFC/hooks/run.sh" --event PreToolUse --only env-print-guard 2>&1 >/dev/null)
  rc=$?
  [ "$rc" -eq "$want" ] || good=0
  for s in "$@"; do
    [[ "$err" == *"$s"* ]] || good=0
  done
  if [ "$good" -eq 1 ]; then
    pass=$((pass + 1))
  else
    echo "FAIL [$label]: expected rc=$want ($*), got rc=$rc stderr=$err" >&2
    fail=$((fail + 1))
  fi
}

# Case A: command_pipelines raises on `env`.
cp "$EPG_DIR/lib/shell_quotes.py" "$EPGFC/hooks/lib/shell_quotes.py"
cat >>"$EPGFC/hooks/lib/shell_quotes.py" <<'PYEOF'

def command_pipelines(*_a, **_kw):
    raise RuntimeError("injected")
PYEOF
EPG_HDR="run.sh: fail-closed hook 'env-print-guard' failed (exit 1); blocked"
epg_fc_case 2 "fail-closed: command_pipelines error blocks (bundle)" 1 UNSET "env" "$EPG_HDR" "RuntimeError: injected"
epg_fc_case 2 "fail-closed: command_pipelines error blocks (fork)" 0 UNSET "env" "$EPG_HDR" "RuntimeError: injected"
epg_fc_case 0 "fail-closed: SYG_FAIL_CLOSED_HOOKS=none allows command_pipelines error" 1 none "env"

# Case B: unwrap_runners raises inside detect_secret_file_print on `cat .env`.
cp "$EPG_DIR/lib/shell_quotes.py" "$EPGFC/hooks/lib/shell_quotes.py"
cat >>"$EPGFC/hooks/lib/shell_quotes.py" <<'PYEOF'

_orig_unwrap_runners = unwrap_runners
def unwrap_runners(*args, **kwargs):
    import sys as _sys
    if _sys._getframe(1).f_code.co_name == "detect_secret_file_print":
        raise RuntimeError("injected")
    return _orig_unwrap_runners(*args, **kwargs)
PYEOF
epg_fc_case 2 "fail-closed: detect_secret_file_print error blocks (bundle)" 1 UNSET "cat .env" "$EPG_HDR" "RuntimeError: injected"
epg_fc_case 2 "fail-closed: detect_secret_file_print error blocks (fork)" 0 UNSET "cat .env" "$EPG_HDR" "RuntimeError: injected"

[ "$fail" -eq 0 ] || exit 1
echo "PASS: env-print-guard ($pass cases)"
