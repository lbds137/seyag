#!/bin/bash
# Wiring parity: every hook has a probe and an events.json entry, every probe
# and events.json entry has a hook script, every executable bin tool has a
# tests/<tool>.probe.sh, hooks.json matches the consolidated/single-hook wiring
# contract against events.json, and run.sh --event runs exactly the hooks
# events.json wires, in order, and every backticked *-guard/*-check/*-gate name
# in plugins/seyag/rules/core.md resolves to a hook script or a bin tool. The
# checker takes a root dir so the probe can prove it fails on mutated copies of
# the tree.
# Usage: tests/hook-wiring.probe.sh   (from anywhere)

set -uo pipefail
unset SYG_EVENT_CMD # a machine that sets it would get fake events from this probe
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

# Exemptions: "<kind>:<name>  reason", one per entry. Kinds: hook-probe,
# hook-wired, bin-probe, probe-hook. An entry needs a reason.
EXEMPT=(
  "bin-probe:zai-spend  alias symlink to zai-usage, kept for PATH callers; tests/zai-usage.probe.sh pins both"
  "probe-hook:pr-body-ref-gate-written  the files-the-command-writes half of the pr-body-ref-gate probe: one hook, two probe files, balanced probe shards"
  "probe-hook:pr-merge-review-check-review  second half of the pr-merge-review-check probe split (perf13a): one hook, two probe files, balanced probe shards"
)

fail=0
ok() { echo "ok:   $1"; }
bad() { echo "FAIL: $1"; fail=1; }

exempt() {
  local e
  for e in "${EXEMPT[@]+"${EXEMPT[@]}"}"; do
    [ "${e%% *}" = "$1" ] && return 0
  done
  return 1
}

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
# run.sh's syntax-ok stamps go under the cache dir: every run.sh call here writes
# to the probe's own cache, never the real ~/.cache/seyag.
export XDG_CACHE_HOME="$TMP/xdg-cache"
export SYG_CONFIG=0

# The hook name in an events.json command: the word after `hooks/run.sh"`. run.sh
# --event parses it the same way; check_root's dispatch check pins the agreement.
parse_names() { sed -n 's/.*hooks\/run\.sh" *\([A-Za-z0-9._-][A-Za-z0-9._-]*\).*/\1/p'; }

# check_root ROOT [dispatch]: print one line per offender; exit 1 if any. With
# `dispatch`, also run ROOT's run.sh --event against stub hooks (slower).
check_root() {
  local root=$1 mode=${2:-} hooks manifest bad_n=0 f name wired
  hooks="$root/plugins/seyag/hooks"
  manifest="$hooks/events.json"
  report() { echo "$1"; bad_n=$((bad_n + 1)); }

  if ! wired=$(jq -r '.. | .command? // empty' "$manifest" 2>&1 | parse_names); then
    echo "events.json unreadable"; return 1
  fi
  [ -n "$wired" ] || report "events.json names no hooks (command strings not parsed)"

  # Dispatcher parity: every hook script becomes a stub that blocks with its own
  # name, and each event runs with a payload that has no tool_name (so every entry
  # is selected). The blockers' text, in order, must be the names parsed above.
  if [ "$mode" = dispatch ]; then
    local st ev got want
    st=$(mktemp -d "$TMP/dispatch.XXXXXX")
    mkdir -p "$st/hooks/lib" "$st/proj"
    cp "$hooks/run.sh" "$hooks/events.json" "$hooks/hooks.json" "$st/hooks/"
    cp "$hooks/lib/components.sh" "$st/hooks/lib/" 2>/dev/null
    cp "$hooks/components.tsv" "$st/hooks/" 2>/dev/null
    for f in "$hooks"/*.sh; do
      name=$(basename "$f" .sh)
      case "$name" in run | *.probe) continue ;; esac
      printf '#!/bin/bash\necho %s >&2\nexit 2\n' "$name" > "$st/hooks/$name.sh"
    done
    # Opt-in components start off under every profile, so name them all: the parity
    # below pins what events.json wires, not what a default install enables.
    local optin_on
    optin_on=$(awk -F"\t" '$1 == "@optin" { print $2 }' "$hooks/components.tsv" 2>/dev/null)
    while IFS= read -r ev; do
      want=$(jq -r --arg ev "$ev" '.hooks[$ev][].hooks[].command? // empty' "$manifest" | parse_names | sed '$!G')
      got=$(env -u SYG_PROFILE -u SYG_DISABLE -u SYG_FAIL_CLOSED_HOOKS -u CLAUDE_CODE_ENTRYPOINT -u SYG_ROLE_HEADLESS SYG_ENABLE="$optin_on" CLAUDE_PROJECT_DIR="$st/proj" \
        bash "$st/hooks/run.sh" --event "$ev" <<<'{}' 2>&1 >/dev/null)
      [ "$got" = "$want" ] \
        || report "run.sh --event $ev runs [$(tr '\n' ' ' <<<"$got")] but events.json wires [$(tr '\n' ' ' <<<"$want")]"
    done < <(jq -r '.hooks | keys[]' "$manifest")
  fi

  # Fail-closed parity: every onFailure field in events.json must be "block",
  # and the exact set of hooks carrying it must match the 13 ruled PreToolUse guards.
  # A guard wired under more than one matcher counts once and carries it in each.
  local bad_onfail fc_got fc_want fc_mixed
  bad_onfail=$(jq -r '.hooks[][]?.hooks[]? | select(has("onFailure") and .onFailure != "block") | "\(.command // ""):\(.onFailure)"' "$manifest")
  [ -z "$bad_onfail" ] || report "events.json has non-block onFailure value(s): $(tr '\n' ' ' <<<"$bad_onfail")"
  fc_got=$(jq -r '.hooks[][]?.hooks[]? | select(.onFailure == "block") | .command? // empty' "$manifest" | parse_names | LC_ALL=C sort -u)
  fc_mixed=$(jq -r '.hooks[][]?.hooks[]? | select(.onFailure != "block") | .command? // empty' "$manifest" | parse_names | LC_ALL=C sort -u \
    | LC_ALL=C comm -12 - <(printf '%s\n' "$fc_got"))
  [ -z "$fc_mixed" ] || report "events.json wires a fail-closed hook without onFailure:block under another matcher: $(tr '\n' ' ' <<<"$fc_mixed")"
  fc_want=$(printf '%s\n' \
    discard-guard \
    env-print-guard \
    force-push-guard \
    live-checkout-guard \
    pr-body-ref-gate \
    pr-merge-review-check \
    private-term-guard \
    publish-gate \
    push-bypass-guard \
    push-tree-guard \
    recursive-rm-guard \
    session-url-gate \
    upstream-submission-guard | LC_ALL=C sort)
  [ "$fc_got" = "$fc_want" ] \
    || report "events.json onFailure:block set [$(tr '\n' ' ' <<<"$fc_got")] differs from ruled set [$(tr '\n' ' ' <<<"$fc_want")]"

  # Claude Code wiring parity: hooks.json consolidates multi-hook events to
  # run.sh --event <Ev> and keeps single-hook/disjoint events identical to events.json.
  local hj="$hooks/hooks.json" ev_keys hj_keys hj_bad_onfail ev_name want_fc max_to
  if ! jq empty "$hj" >/dev/null 2>&1; then
    report "hooks.json unreadable or invalid JSON"
  else
    ev_keys=$(jq -r '.hooks | keys[]' "$manifest" | LC_ALL=C sort)
    hj_keys=$(jq -r '.hooks | keys[]' "$hj" | LC_ALL=C sort)
    [ "$hj_keys" = "$ev_keys" ] \
      || report "hooks.json event keys [$(tr '\n' ' ' <<<"$hj_keys")] differ from events.json [$(tr '\n' ' ' <<<"$ev_keys")]"
    hj_bad_onfail=$(jq -r '.hooks[][]?.hooks[]? | select(has("onFailure") and .onFailure != "block") | "\(.command // ""):\(.onFailure)"' "$hj")
    [ -z "$hj_bad_onfail" ] || report "hooks.json has non-block onFailure value(s): $(tr '\n' ' ' <<<"$hj_bad_onfail")"
    # SessionStart is two commands: the dispatcher without role-start, and role-start on its
    # own, so the 10000-character cap on one hook's output applies to the role text alone.
    max_to=$(jq -r '([.hooks.SessionStart[]?.hooks[]?.timeout? | select(type == "number")] | max) // 45' "$manifest")
    if ! jq -e --argjson max_to "$max_to" '
      (.hooks.SessionStart // null) as $g
      | ($g | type == "array" and length == 1)
      and (($g[0].matcher // "") == "")
      and (($g[0].hooks | type == "array" and length == 2))
      and ($g[0].hooks[0].type == "command")
      and ($g[0].hooks[0].command == "bash \"${CLAUDE_PLUGIN_ROOT}/hooks/run.sh\" --event SessionStart --exclude role-start")
      and ($g[0].hooks[0].timeout | type == "number")
      and ($g[0].hooks[0].timeout >= ($max_to + 10))
      and ($g[0].hooks[0] | has("onFailure") | not)
      and ($g[0].hooks[1] == {type: "command", command: "bash \"${CLAUDE_PLUGIN_ROOT}/hooks/run.sh\" role-start", timeout: 60})
    ' "$hj" >/dev/null 2>&1; then
      report "hooks.json consolidated event SessionStart drifts from expected --event wiring"
    fi
    for ev_name in UserPromptSubmit PreToolUse Stop; do
      want_fc=0
      [ "$ev_name" = PreToolUse ] && want_fc=1
      max_to=$(jq -r --arg ev "$ev_name" '([.hooks[$ev][]?.hooks[]?.timeout? | select(type == "number")] | max) // 45' "$manifest")
      if ! jq -e --arg ev "$ev_name" --argjson want_fc "$want_fc" --argjson max_to "$max_to" '
        (.hooks[$ev] // null) as $g
        | ($g | type == "array" and length == 1)
        and (($g[0].matcher // "") == "")
        and (($g[0].hooks | type == "array" and length == 1))
        and ($g[0].hooks[0].type == "command")
        and ($g[0].hooks[0].command == ("bash \"${CLAUDE_PLUGIN_ROOT}/hooks/run.sh\" --event " + $ev))
        and ($g[0].hooks[0].timeout | type == "number")
        and ($g[0].hooks[0].timeout >= ($max_to + 10))
        and (if $want_fc == 1 then $g[0].hooks[0].onFailure == "block" else ($g[0].hooks[0] | has("onFailure") | not) end)
      ' "$hj" >/dev/null 2>&1; then
        report "hooks.json consolidated event $ev_name drifts from expected --event wiring"
      fi
    done
    while IFS= read -r ev_name; do
      case "$ev_name" in
        '' | SessionStart | UserPromptSubmit | PreToolUse | Stop) continue ;;
      esac
      # The runner flag is events.json-only (hooks.json stays strictly
      # validatable for Claude Code), so it is stripped from the events side
      # here — the key's presence in events.json alone is not divergence.
      if ! jq -e --slurpfile mf "$manifest" --arg ev "$ev_name" \
        '.hooks[$ev] == ($mf[0].hooks[$ev] | walk(if type == "object" then del(.runner) else . end))' \
        "$hj" >/dev/null 2>&1; then
        report "hooks.json single-hook event $ev_name diverges from events.json"
      fi
    done <<<"$ev_keys"
  fi

  for f in "$hooks"/*.sh; do
    [ -e "$f" ] || continue
    name=$(basename "$f" .sh)
    case "$name" in *.probe) continue ;; esac
    [ -e "$hooks/$name.probe.sh" ] || exempt "hook-probe:$name" \
      || report "hook $name has no $name.probe.sh"
    [ "$name" = run ] && continue
    grep -qxF "$name" <<<"$wired" || exempt "hook-wired:$name" \
      || report "hook $name is not wired in events.json"
  done
  for f in "$hooks"/*.probe.sh; do
    [ -e "$f" ] || continue
    name=$(basename "$f" .probe.sh)
    [ -e "$hooks/$name.sh" ] || exempt "probe-hook:$name" \
      || report "probe $name.probe.sh has no $name.sh"
  done
  while IFS= read -r name; do
    [ -n "$name" ] || continue
    [ -e "$hooks/$name.sh" ] || report "events.json names $name but $name.sh is missing"
  done <<<"$wired"
  # Components: every wired hook has exactly one line in components.tsv, every
  # tsv hook line names an existing hook script that events.json wires, and every
  # hook line has a non-empty component that the `full` profile lists (else the
  # default would switch that hook off).
  local tsv="$hooks/components.tsv" tsv_hooks="" kind a rest n full=""
  if [ ! -r "$tsv" ]; then
    report "components.tsv is missing or unreadable"
  else
    while IFS=$'\t' read -r kind a rest || [ -n "$kind" ]; do
      case "$kind" in
        '' | '#'*) ;;
        @profile) [ "$a" = full ] && full=" $rest " ;;
        @*) ;;
        *) tsv_hooks+="$kind"$'\n' ;;
      esac
    done <"$tsv"
    while IFS= read -r name; do
      [ -n "$name" ] || continue
      n=$(grep -cxF "$name" <<<"$tsv_hooks")
      [ "$n" -eq 1 ] || report "hook $name appears $n times in components.tsv (want 1)"
    done <<<"$wired"
    while IFS= read -r name; do
      [ -n "$name" ] || continue
      [ -e "$hooks/$name.sh" ] || report "components.tsv names $name but $name.sh is missing"
      # Reverse parity: a registry line for a hook events.json never runs is dead.
      grep -qxF "$name" <<<"$wired" || report "components.tsv names $name but events.json does not wire it"
    done <<<"$tsv_hooks"
    while IFS=$'\t' read -r kind a rest || [ -n "$kind" ]; do
      case "$kind" in
        '' | '#'*) continue ;;
        @optin)
          local c
          for c in $a; do
            case "$full" in *" $c "*) ;; *) report "components.tsv: @optin names $c, which the full profile lacks" ;; esac
          done
          continue
          ;;
        @*) continue ;;
      esac
      # An empty component leaves the hook outside every profile and SYG_DISABLE.
      [ -n "$a" ] || { report "components.tsv: $kind has an empty component"; continue; }
      case "$full" in *" $a "*) ;; *) report "components.tsv: $kind uses component $a, which the full profile lacks" ;; esac
    done <"$tsv"
    # The resolver's headless fallback list must equal the registry's hooks of the
    # headless-off components, or a missing registry would change headless behavior.
    # The lib is sourced in a subshell, so the values are the ones the resolver uses.
    local lib="$hooks/lib/components.sh" off_comps off_hooks want_hooks
    # shellcheck source=/dev/null
    off_comps=$(source "$lib" >/dev/null 2>&1 && printf '%s' "${SYG_HEADLESS_OFF:-}")
    # shellcheck source=/dev/null
    off_hooks=$(source "$lib" >/dev/null 2>&1 && printf '%s' "${SYG_HEADLESS_OFF_HOOKS:-}")
    if [ -z "$off_comps" ] || [ -z "$off_hooks" ]; then
      report "lib/components.sh lacks SYG_HEADLESS_OFF or SYG_HEADLESS_OFF_HOOKS"
    else
      want_hooks=$(while IFS=$'\t' read -r kind a rest || [ -n "$kind" ]; do
        a=${a%$'\r'}
        case "$kind" in '' | '#'*) continue ;; @*) continue ;; esac
        case " $off_comps " in *" $a "*) printf '%s\n' "$kind" ;; esac
      done <"$tsv" | sort)
      [ "$(tr ' ' '\n' <<<"$off_hooks" | sort)" = "$want_hooks" ] \
        || report "SYG_HEADLESS_OFF_HOOKS differs from the components.tsv hooks of: $off_comps"
    fi
    # The resolver's opt-in fallback must equal the registry's @optin components, or a
    # broken registry would switch an opt-in feature on (or a fixed one off). session-start's
    # no-resolver stub names the same components.
    local optin_fb want_optin stub
    # shellcheck source=/dev/null
    optin_fb=$(source "$lib" >/dev/null 2>&1 && printf '%s' "${SYG_OPTIN_FALLBACK-unset}")
    want_optin=$(while IFS=$'\t' read -r kind a rest || [ -n "$kind" ]; do
      a=${a%$'\r'}
      [ "$kind" = @optin ] && tr ' ' '\n' <<<"$a"
    done <"$tsv" | sed '/^$/d' | sort -u)
    [ "$(tr ' ' '\n' <<<"$optin_fb" | sed '/^$/d' | sort -u)" = "$want_optin" ] \
      || report "SYG_OPTIN_FALLBACK ($optin_fb) differs from the components.tsv @optin components"
    stub=$(grep -E '^[[:space:]]*syg_enabled\(\) \{' "$hooks/session-start.sh" 2>/dev/null)
    while IFS= read -r c; do
      [ -n "$c" ] || continue
      grep -qF "!= $c ]" <<<"$stub" || report "session-start.sh no-resolver stub does not keep @optin component $c off"
    done <<<"$want_optin"
  fi
  for f in "$root"/plugins/seyag/bin/*; do
    [ -f "$f" ] && [ -x "$f" ] || continue
    name=$(basename "$f")
    [ -e "$root/tests/$name.probe.sh" ] || exempt "bin-probe:$name" \
      || report "bin tool $name has no tests/$name.probe.sh"
  done
  # core.md points at its enforcement hooks by name; a renamed or mistyped hook
  # leaves it pointing at nothing.
  local core="$root/plugins/seyag/rules/core.md" core_names
  if [ ! -r "$core" ]; then
    report "rules/core.md is missing or unreadable"
  else
    core_names=$(LC_ALL=C grep -o -E '`[a-z0-9-]+-(guard|check|gate)`' "$core" | tr -d '`' | LC_ALL=C sort -u)
    if [ -z "$core_names" ]; then
      report "rules/core.md names no *-guard/*-check/*-gate hooks (pattern broken?)"
    else
      while IFS= read -r name; do
        [ -e "$hooks/$name.sh" ] || { [ -f "$root/plugins/seyag/bin/$name" ] && [ -x "$root/plugins/seyag/bin/$name" ]; } \
          || report "rules/core.md names $name but neither hooks/$name.sh nor bin/$name exists"
      done <<<"$core_names"
    fi
  fi
  [ "$bad_n" -eq 0 ]
}

out=$(check_root "$REPO" dispatch)
if [ $? -eq 0 ]; then
  ok "every hook and bin tool is probed and wired; run.sh --event runs exactly the wired hooks"
else
  while IFS= read -r l; do bad "$l"; done <<<"$out"
fi

# Single-hook runner:python branch (TASK-438): run.sh's single-hook dispatch
# execs the check module through cli_runner when events.json tags the hook
# runner=python (and python3 and lib/checks/<name>.py exist), and runs the
# wrapper when it does not. Observed the way the dispatch check observes
# hooks: a stub tree whose wrapper marker names the path that ran.
sh=$(mktemp -d "$TMP/single-hook.XXXXXX")
mkdir -p "$sh/hooks/lib/checks" "$sh/proj"
cp "$REPO/plugins/seyag/hooks/run.sh" "$sh/hooks/"
cp "$REPO/plugins/seyag/hooks/lib/cli_runner.py" "$sh/hooks/lib/" 2>/dev/null
cp "$REPO/plugins/seyag/hooks/lib/components.sh" "$sh/hooks/lib/" 2>/dev/null
cp "$REPO/plugins/seyag/hooks/components.tsv" "$sh/hooks/" 2>/dev/null
printf '#!/bin/bash\necho wrapper:ask-pretext-reminder >&2\nexit 2\n' > "$sh/hooks/ask-pretext-reminder.sh"
printf 'def check(payload_text):\n    return (0, "module:ask-pretext-reminder", "")\n' \
  > "$sh/hooks/lib/checks/ask-pretext-reminder.py"
SH_ENV=(env -u SYG_PROFILE -u SYG_ENABLE -u SYG_DISABLE -u SYG_FAIL_CLOSED_HOOKS -u SYG_PY_RUNNER -u CLAUDE_CODE_ENTRYPOINT -u SYG_ROLE_HEADLESS CLAUDE_PROJECT_DIR="$sh/proj")
jq -n '{hooks: {"PostToolUse": [{matcher: "AskUserQuestion", hooks: [{type: "command", command: "bash \"hooks/run.sh\" ask-pretext-reminder", runner: "python"}]}]}}' \
  > "$sh/hooks/events.json"
got=$(printf '{}' | "${SH_ENV[@]}" bash "$sh/hooks/run.sh" ask-pretext-reminder 2>"$sh/err")
if [ "$got" = "module:ask-pretext-reminder" ]; then
  ok "single-hook runner:python flag execs the check module (cli_runner)"
else
  bad "single-hook runner:python flag did not exec the module (out: $got, err: $(cat "$sh/err"))"
fi
jq -n '{hooks: {"PostToolUse": [{matcher: "AskUserQuestion", hooks: [{type: "command", command: "bash \"hooks/run.sh\" ask-pretext-reminder"}]}]}}' \
  > "$sh/hooks/events.json"
rc=0
printf '{}' | "${SH_ENV[@]}" bash "$sh/hooks/run.sh" ask-pretext-reminder >"$sh/out" 2>"$sh/err" || rc=$?
if [ "$rc" != 0 ] && [ -z "$(cat "$sh/out")" ] && grep -q 'wrapper:ask-pretext-reminder' "$sh/err"; then
  ok "single-hook without the runner flag runs the wrapper"
else
  bad "single-hook without the flag did not run the wrapper (rc=$rc, out: $(cat "$sh/out"), err: $(cat "$sh/err"))"
fi
# SYG_PY_RUNNER=0 opts the whole branch out (spelled like SYG_EVENT_BUNDLE):
# flag, python3 and module all present, yet the wrapper runs.
jq -n '{hooks: {"PostToolUse": [{matcher: "AskUserQuestion", hooks: [{type: "command", command: "bash \"hooks/run.sh\" ask-pretext-reminder", runner: "python"}]}]}}' \
  > "$sh/hooks/events.json"
rc=0
printf '{}' | "${SH_ENV[@]}" SYG_PY_RUNNER=0 bash "$sh/hooks/run.sh" ask-pretext-reminder >"$sh/out" 2>"$sh/err" || rc=$?
if [ "$rc" != 0 ] && [ -z "$(cat "$sh/out")" ] && grep -q 'wrapper:ask-pretext-reminder' "$sh/err"; then
  ok "single-hook SYG_PY_RUNNER=0 runs the wrapper despite the flag"
else
  bad "single-hook SYG_PY_RUNNER=0 did not run the wrapper (rc=$rc, out: $(cat "$sh/out"), err: $(cat "$sh/err"))"
fi
# Pin the exec's rc passthrough (green at base by design — no red-first row):
# with SYG_FAIL_CLOSED_HOOKS unset, python's own startup rc reaches the caller
# where the wrappers capture-and-map a nonzero rc to 0. The spec's
# SYG_PY_CACHE_ARG=--bogus vector is unbuildable through run.sh —
# syg_py_cache_setup unconditionally rewrites that flag before the exec — so
# the genuine startup failure here is cli_runner.py made unreadable (python
# exits 2 on the open).
chmod 000 "$sh/hooks/lib/cli_runner.py"
rc=0
printf '{}' | "${SH_ENV[@]}" bash "$sh/hooks/run.sh" ask-pretext-reminder >"$sh/out" 2>"$sh/err" || rc=$?
if [ "$rc" = 2 ]; then
  ok "single-hook python startup rc 2 passes through exec"
else
  bad "single-hook python startup rc 2 passthrough broken (rc=$rc, out: $(cat "$sh/out"), err: $(cat "$sh/err"))"
fi
chmod 644 "$sh/hooks/lib/cli_runner.py"

# runner-key hygiene (TASK-438): the runner flag lives only in events.json
# (seyag-internal). hooks.json is the manifest Claude Code itself reads, so a
# nonstandard key in it risks the WHOLE manifest under a strictly-validating
# future release — it carries no runner key anywhere.
if jq -e '[.. | objects | select(has("runner"))] | length == 0' \
  "$REPO/plugins/seyag/hooks/hooks.json" >/dev/null 2>&1; then
  # The pass line is spelled verbatim (not through ok): it is pinned as an
  # exact ok row, one space after the colon.
  echo "ok: hooks.json carries no runner key"
else
  bad "hooks.json carries no runner key: a runner key is present"
  fail=1
fi

# Staleness check for probe-hook exemptions: an EXEMPT entry of kind probe-hook
# must still name a probe file that exists, backed by a hook whose name prefixes
# the probe's — else the exemption excuses a probe that is gone or renamed.
# Only probe-hook entries are validated here; the other kinds are consulted
# above but not validated.
check_exempts() { # check_exempts ROOT: print report lines; 1 when any is stale
  local root=$1 hooks e kind name base found stale=0 good="" bad_s=""
  hooks="$root/plugins/seyag/hooks"
  for e in "${EXEMPT[@]+"${EXEMPT[@]}"}"; do
    kind=${e%%:*}
    [ "$kind" = probe-hook ] || continue
    name=${e#probe-hook:}; name=${name%% *}
    if [ ! -e "$hooks/$name.probe.sh" ]; then
      bad_s+="probe-hook exemption $name: no hooks/$name.probe.sh (stale entry)"$'\n'
      stale=1
      continue
    fi
    found=0
    for base in "$hooks"/*.sh; do
      [ -e "$base" ] || continue
      base=$(basename "$base" .sh)
      case "$name" in "$base" | "$base"-*) found=1; break ;; esac
    done
    if [ "$found" -eq 1 ]; then
      good+="probe-hook exemption $name: probe file and prefix hook both present"$'\n'
    else
      bad_s+="probe-hook exemption $name: no hook file name prefixes it (stale entry)"$'\n'
      stale=1
    fi
  done
  if [ "$stale" -eq 1 ]; then printf '%s' "$bad_s"; return 1; fi
  printf '%s' "$good"
}
out=$(check_exempts "$REPO")
if [ $? -eq 0 ]; then
  while IFS= read -r l; do ok "$l"; done <<<"$out"
else
  while IFS= read -r l; do bad "$l"; done <<<"$out"
fi

# Positive controls: each mutation of a temp copy must be reported.
mutant() { # mutant NAME -> fresh copy at $TMP/NAME
  mkdir -p "$TMP/$1/plugins/seyag" "$TMP/$1/tests"
  cp -R "$REPO/plugins/seyag/hooks" "$REPO/plugins/seyag/bin" "$REPO/plugins/seyag/rules" "$TMP/$1/plugins/seyag/"
  cp "$REPO"/tests/*.probe.sh "$TMP/$1/tests/"
}
expect() { # expect NAME NEEDLE [dispatch]
  local o
  o=$(check_root "$TMP/$1" "${3:-}"); local rc=$?
  if [ "$rc" -ne 0 ] && grep -qF -- "$2" <<<"$o"; then
    ok "control $1: reported ($2)"
  else
    bad "control $1: not reported (rc=$rc, wanted '$2'): $o"
  fi
}

# A trailing flag after the hook name: both parses still take the name.
mutant trailing-flag
jq '(.. | select(type == "object" and ((.command? // "") | tostring | endswith("run.sh\" publish-gate"))) | .command) += " --flag"' \
  "$REPO/plugins/seyag/hooks/events.json" > "$TMP/trailing-flag/plugins/seyag/hooks/events.json"
if ! grep -qF 'publish-gate --flag' "$TMP/trailing-flag/plugins/seyag/hooks/events.json"; then
  bad "control trailing-flag: the mutation did not apply"
elif o=$(check_root "$TMP/trailing-flag" dispatch); then
  ok "control trailing-flag: a command with a trailing --flag still parses to its hook in both parses"
else
  bad "control trailing-flag: reported, but both parses should agree: $o"
fi
# The same tree with run.sh taking the last word instead: the parses disagree.
mutant dispatch-drift
cp "$TMP/trailing-flag/plugins/seyag/hooks/events.json" "$TMP/dispatch-drift/plugins/seyag/hooks/events.json"
sed '/capture("hooks\/run/c\   | (((.command // "") | tostring | split(" ") | last) // "") as $n' \
  "$REPO/plugins/seyag/hooks/run.sh" > "$TMP/dispatch-drift/plugins/seyag/hooks/run.sh"
if grep -qF 'split(" ") | last' "$TMP/dispatch-drift/plugins/seyag/hooks/run.sh"; then
  expect dispatch-drift "run.sh --event PreToolUse runs" dispatch
else
  bad "control dispatch-drift: the mutation did not apply"
fi

mutant no-hook-probe;  rm "$TMP/no-hook-probe/plugins/seyag/hooks/publish-gate.probe.sh"
expect no-hook-probe "hook publish-gate has no publish-gate.probe.sh"

mutant orphan-probe;   echo : > "$TMP/orphan-probe/plugins/seyag/hooks/ghost.probe.sh"
expect orphan-probe "probe ghost.probe.sh has no ghost.sh"

# A stale probe-hook exemption is reported: the probe file the entry excuses
# no longer exists (the exempt() helper above would have let this pass silently).
mutant stale-probe-hook; rm "$TMP/stale-probe-hook/plugins/seyag/hooks/pr-merge-review-check-review.probe.sh"
o=$(check_exempts "$TMP/stale-probe-hook"); rc=$?
if [ "$rc" -ne 0 ] && grep -qF 'probe-hook exemption pr-merge-review-check-review: no hooks/pr-merge-review-check-review.probe.sh (stale entry)' <<<"$o"; then
  ok "control stale-probe-hook: reported (stale probe-hook exemption)"
else
  bad "control stale-probe-hook: not reported (rc=$rc): $o"
fi

mutant unwired
jq 'del(.. | select(type == "object" and ((.command? // "") | tostring | endswith("run.sh\" publish-gate"))))' \
  "$REPO/plugins/seyag/hooks/events.json" > "$TMP/unwired/plugins/seyag/hooks/events.json"
expect unwired "hook publish-gate is not wired in events.json"

mutant no-bin-probe;   rm "$TMP/no-bin-probe/tests/safe-clean.probe.sh"
expect no-bin-probe "bin tool safe-clean has no tests/safe-clean.probe.sh"

mutant missing-script; rm "$TMP/missing-script/plugins/seyag/hooks/publish-gate.sh" "$TMP/missing-script/plugins/seyag/hooks/publish-gate.probe.sh"
expect missing-script "events.json names publish-gate but publish-gate.sh is missing"

mutant tsv-unlisted;   grep -v '^publish-gate	' "$REPO/plugins/seyag/hooks/components.tsv" > "$TMP/tsv-unlisted/plugins/seyag/hooks/components.tsv"
expect tsv-unlisted "hook publish-gate appears 0 times in components.tsv (want 1)"

mutant tsv-duplicate;  printf 'publish-gate\tguards-outbound\n' >> "$TMP/tsv-duplicate/plugins/seyag/hooks/components.tsv"
expect tsv-duplicate "hook publish-gate appears 2 times in components.tsv (want 1)"

mutant tsv-ghost;      printf 'ghost-guard\tguards-shell\n' >> "$TMP/tsv-ghost/plugins/seyag/hooks/components.tsv"
expect tsv-ghost "components.tsv names ghost-guard but ghost-guard.sh is missing"

mutant core-ghost;     printf '\nSee `ghost-guard`.\n' >> "$TMP/core-ghost/plugins/seyag/rules/core.md"
expect core-ghost "rules/core.md names ghost-guard but neither hooks/ghost-guard.sh nor bin/ghost-guard exists"

mutant core-missing;   rm "$TMP/core-missing/plugins/seyag/rules/core.md"
expect core-missing "rules/core.md is missing or unreadable"

# A core.md name that is a bin tool (no hook script) resolves.
mutant core-bin
printf '\nSee `safe-check`.\n' >> "$TMP/core-bin/plugins/seyag/rules/core.md"
printf '#!/bin/bash\nexit 0\n' > "$TMP/core-bin/plugins/seyag/bin/safe-check"
chmod +x "$TMP/core-bin/plugins/seyag/bin/safe-check"
: > "$TMP/core-bin/tests/safe-check.probe.sh"
if ! grep -qF 'safe-check' "$TMP/core-bin/plugins/seyag/rules/core.md" || [ ! -x "$TMP/core-bin/plugins/seyag/bin/safe-check" ] \
  || [ -e "$TMP/core-bin/plugins/seyag/hooks/safe-check.sh" ]; then
  bad "control core-bin: the mutation did not apply"
elif o=$(check_root "$TMP/core-bin"); then
  ok "control core-bin: a core.md name that is a bin tool resolves"
else
  bad "control core-bin: a core.md name that is a bin tool should resolve: $o"
fi

mutant tsv-missing;    rm "$TMP/tsv-missing/plugins/seyag/hooks/components.tsv"
expect tsv-missing "components.tsv is missing or unreadable"

mutant tsv-off-full;   sed 's/^publish-gate\t.*/publish-gate\tghost-component/' "$REPO/plugins/seyag/hooks/components.tsv" > "$TMP/tsv-off-full/plugins/seyag/hooks/components.tsv"
expect tsv-off-full "publish-gate uses component ghost-component, which the full profile lacks"

mutant tsv-optin-off-full; printf '@optin\tghost-optin\n' >> "$TMP/tsv-optin-off-full/plugins/seyag/hooks/components.tsv"
expect tsv-optin-off-full "components.tsv: @optin names ghost-optin, which the full profile lacks"

mutant tsv-empty-component; sed 's/^publish-gate\t.*/publish-gate\t/' "$REPO/plugins/seyag/hooks/components.tsv" > "$TMP/tsv-empty-component/plugins/seyag/hooks/components.tsv"
expect tsv-empty-component "components.tsv: publish-gate has an empty component"

mutant tsv-unwired
jq 'del(.. | select(type == "object" and ((.command? // "") | tostring | endswith("run.sh\" publish-gate"))))' \
  "$REPO/plugins/seyag/hooks/events.json" > "$TMP/tsv-unwired/plugins/seyag/hooks/events.json"
expect tsv-unwired "components.tsv names publish-gate but events.json does not wire it"

mutant headless-drift; sed '/^SYG_HEADLESS_OFF_HOOKS=/s/ context-size-reminder//' "$REPO/plugins/seyag/hooks/lib/components.sh" > "$TMP/headless-drift/plugins/seyag/hooks/lib/components.sh"
expect headless-drift "SYG_HEADLESS_OFF_HOOKS differs from the components.tsv hooks of: turn-shape context"

mutant optin-fb-drift; sed 's/^SYG_OPTIN_FALLBACK="[^"]*"$/SYG_OPTIN_FALLBACK=""/' "$REPO/plugins/seyag/hooks/lib/components.sh" > "$TMP/optin-fb-drift/plugins/seyag/hooks/lib/components.sh"
expect optin-fb-drift "SYG_OPTIN_FALLBACK () differs from the components.tsv @optin components"

mutant optin-stub-on; sed 's/^  syg_enabled() { .*/  syg_enabled() { return 0; }/' "$REPO/plugins/seyag/hooks/session-start.sh" > "$TMP/optin-stub-on/plugins/seyag/hooks/session-start.sh"
expect optin-stub-on "session-start.sh no-resolver stub does not keep @optin component security off"

mutant headless-moved; sed 's/^turn-end-shape-gate\tturn-shape/turn-end-shape-gate\tguards-shell/' "$REPO/plugins/seyag/hooks/components.tsv" > "$TMP/headless-moved/plugins/seyag/hooks/components.tsv"
expect headless-moved "SYG_HEADLESS_OFF_HOOKS differs from the components.tsv hooks of: turn-shape context"

mutant onfail-dropped
jq '(.. | select(type == "object" and ((.command? // "") | tostring | endswith("run.sh\" publish-gate")))) |= del(.onFailure)' \
  "$REPO/plugins/seyag/hooks/events.json" > "$TMP/onfail-dropped/plugins/seyag/hooks/events.json"
expect onfail-dropped "events.json onFailure:block set"

mutant onfail-invalid
jq '(.. | select(type == "object" and ((.command? // "") | tostring | endswith("run.sh\" publish-gate"))) | .onFailure) = "warn"' \
  "$REPO/plugins/seyag/hooks/events.json" > "$TMP/onfail-invalid/plugins/seyag/hooks/events.json"
expect onfail-invalid "events.json has non-block onFailure value(s)"

mutant hooks-pretool-onfail-dropped
jq '.hooks.PreToolUse[0].hooks[0] |= del(.onFailure)' \
  "$REPO/plugins/seyag/hooks/hooks.json" > "$TMP/hooks-pretool-onfail-dropped/plugins/seyag/hooks/hooks.json"
expect hooks-pretool-onfail-dropped "hooks.json consolidated event PreToolUse drifts from expected --event wiring"

mutant hooks-headroom-tight
jq '.hooks.PreToolUse[0].hooks[0].timeout = 600' \
  "$REPO/plugins/seyag/hooks/hooks.json" > "$TMP/hooks-headroom-tight/plugins/seyag/hooks/hooks.json"
expect hooks-headroom-tight "hooks.json consolidated event PreToolUse drifts from expected --event wiring"

mutant hooks-consolidated-drift
jq '.hooks.Stop[0].hooks[0].timeout = 40' \
  "$REPO/plugins/seyag/hooks/hooks.json" > "$TMP/hooks-consolidated-drift/plugins/seyag/hooks/hooks.json"
expect hooks-consolidated-drift "hooks.json consolidated event Stop drifts from expected --event wiring"

mutant hooks-role-start-dropped
jq 'del(.hooks.SessionStart[0].hooks[1])' \
  "$REPO/plugins/seyag/hooks/hooks.json" > "$TMP/hooks-role-start-dropped/plugins/seyag/hooks/hooks.json"
expect hooks-role-start-dropped "hooks.json consolidated event SessionStart drifts from expected --event wiring"

mutant hooks-role-exclude-dropped
jq '.hooks.SessionStart[0].hooks[0].command |= sub(" --exclude role-start$"; "")' \
  "$REPO/plugins/seyag/hooks/hooks.json" > "$TMP/hooks-role-exclude-dropped/plugins/seyag/hooks/hooks.json"
expect hooks-role-exclude-dropped "hooks.json consolidated event SessionStart drifts from expected --event wiring"

mutant hooks-single-drift
jq '.hooks.PostToolUse[0].hooks[0].timeout = 123' \
  "$REPO/plugins/seyag/hooks/hooks.json" > "$TMP/hooks-single-drift/plugins/seyag/hooks/hooks.json"
expect hooks-single-drift "hooks.json single-hook event PostToolUse diverges from events.json"

# Event-mode degradations. A stub tree in which the first PreToolUse hook asks
# with no reason and every other hook is silent.
hooks="$REPO/plugins/seyag/hooks"
em="$TMP/event-mode"
mkdir -p "$em/hooks/lib" "$em/proj"
cp "$hooks/run.sh" "$hooks/events.json" "$hooks/hooks.json" "$em/hooks/"
cp "$hooks/lib/components.sh" "$em/hooks/lib/" 2>/dev/null
cp "$hooks/components.tsv" "$em/hooks/" 2>/dev/null
asker=$(jq -r '.hooks.PreToolUse[].hooks[].command? // empty' "$hooks/events.json" | parse_names | head -n 1)
for f in "$hooks"/*.sh; do
  name=$(basename "$f" .sh)
  case "$name" in run | *.probe) continue ;; esac
  printf '#!/bin/bash\nexit 0\n' > "$em/hooks/$name.sh"
done
printf '#!/bin/bash\necho %s\nexit 0\n' \
  "'{\"hookSpecificOutput\":{\"hookEventName\":\"PreToolUse\",\"permissionDecision\":\"ask\"}}'" > "$em/hooks/$asker.sh"
em_run() { env -u SYG_PROFILE -u SYG_ENABLE -u SYG_DISABLE -u SYG_FAIL_CLOSED_HOOKS -u CLAUDE_CODE_ENTRYPOINT -u SYG_ROLE_HEADLESS CLAUDE_PROJECT_DIR="$em/proj" \
  bash "$em/hooks/run.sh" --event PreToolUse <<<'{}'; }

# A reason-less ask is merged with a filled reason, as a reason-less block is.
out=$(em_run 2>/dev/null)
[ "$(jq -r '.hookSpecificOutput.permissionDecision' <<<"$out" 2>/dev/null)" = ask ] \
  && jq -e '.hookSpecificOutput.permissionDecisionReason | strings | contains("asked without a reason")' <<<"$out" >/dev/null 2>&1 \
  && ok "event mode: an ask hook with no reason is merged with a filled reason" \
  || bad "event mode reason-less ask: $out"

# No timeout binary: one stderr note, and the event still runs unbounded.
nb="$TMP/no-timeout-bin"
mkdir -p "$nb"
for t in bash jq cat mktemp rm dirname kill sed grep tr sort head wc env; do
  p=$(command -v "$t") && ln -sf "$p" "$nb/$t"
done
if PATH="$nb" command -v timeout >/dev/null 2>&1; then
  bad "event mode no-timeout: the fixture PATH still has a timeout binary"
else
  err=$(PATH="$nb" em_run 2>&1 >"$TMP/no-timeout.out")
  [ "$(grep -cF 'no timeout binary on PATH' <<<"$err")" -eq 1 ] \
    && jq -e '.hookSpecificOutput.permissionDecision == "ask"' "$TMP/no-timeout.out" >/dev/null 2>&1 \
    && ok "event mode: no timeout binary -> one stderr note, the event still runs" \
    || bad "event mode no-timeout: stderr [$err] stdout [$(cat "$TMP/no-timeout.out")]"
fi

# --- Syntax-ok stamp: run.sh skips bash -n while a stamp under the cache dir is newer
# than the hook. Each row gets its own tree and cache. Stubs exit 0, except the hook
# named SY, which each row rewrites.
SY=recursive-rm-guard
sy_tree() { # sy_tree DIR: run.sh, its registry, and an exit-0 stub for every hook
  local t=$1 f n
  mkdir -p "$t/hooks/lib" "$t/proj"
  cp "$hooks/run.sh" "$hooks/hooks.json" "$t/hooks/"
  # The manifest is synthetic on purpose: these rows pin the syntax-ok stamp and
  # invocation mechanics, not manifest content — a real-manifest copy made the
  # consult's outcome drift when the upstream row gained runner/onFailure marks.
  # The matcher is the real recursive-rm-guard row's, copied verbatim, so event
  # mode selects the same row here as in the real wiring.
  jq -n '{hooks: {PreToolUse: [{matcher: "Bash", hooks: [
    {type: "command", command: ("bash \"${CLAUDE_PLUGIN_ROOT}/hooks/run.sh\" " + $n)}
  ]}]}}' --arg n "$SY" > "$t/hooks/events.json"
  cp "$hooks/lib/components.sh" "$t/hooks/lib/" 2>/dev/null
  cp "$hooks/components.tsv" "$t/hooks/" 2>/dev/null
  for f in "$hooks"/*.sh; do
    n=$(basename "$f" .sh)
    case "$n" in run | *.probe) continue ;; esac
    printf '#!/bin/bash\nexit 0\n' > "$t/hooks/$n.sh"
  done
}
sy_run() { # sy_run DIR CACHE [ARG...]: a single-hook run, payload {} on stdin
  local t=$1 c=$2
  shift 2
  env -u SYG_PROFILE -u SYG_ENABLE -u SYG_DISABLE -u SYG_FAIL_CLOSED_HOOKS -u CLAUDE_CODE_ENTRYPOINT -u SYG_ROLE_HEADLESS \
    XDG_CACHE_HOME="$c" CLAUDE_PROJECT_DIR="$t/proj" bash "$t/hooks/run.sh" "$@" <<<'{}'
}
sy_nocache() { # sy_nocache DIR: no HOME and no XDG_CACHE_HOME, so no cache dir
  env -u HOME -u XDG_CACHE_HOME -u SYG_PROFILE -u SYG_ENABLE -u SYG_DISABLE -u SYG_FAIL_CLOSED_HOOKS -u CLAUDE_CODE_ENTRYPOINT -u SYG_ROLE_HEADLESS \
    CLAUDE_PROJECT_DIR="$1/proj" bash "$1/hooks/run.sh" "$SY" <<<'{}'
}
sy_stamp() { echo "$2/seyag/syntax-ok$1/hooks/$SY.sh"; } # sy_stamp DIR CACHE
sy_pending() { # sy_pending DIR CACHE: 0 when a `<stamp>.<pid>` write is left behind
  local f
  for f in "$(dirname "$(sy_stamp "$1" "$2")")"/*.[0-9]*; do [ -e "$f" ] && return 0; done
  return 1
}

# a. a broken hook is skipped with the message and gets no stamp
t="$TMP/sy-a"; c="$TMP/cache-a"; sy_tree "$t"; printf 'if then\n' > "$t/hooks/$SY.sh"
err=$(sy_run "$t" "$c" "$SY" 2>&1 >/dev/null); rc=$?
[ "$rc" -eq 0 ] && [ "$err" = "run.sh: seyag hook '$SY' has a syntax error; skipped" ] \
  && [ ! -e "$(sy_stamp "$t" "$c")" ] && ! sy_pending "$t" "$c" \
  && ok "syntax-ok stamp: a broken hook is skipped with the message and gets no stamp" \
  || bad "syntax-ok stamp: broken hook rc=$rc err=[$err]"

# b. a valid hook runs, its stamp lands at the mirrored path, and no pending write is left
t="$TMP/sy-b"; c="$TMP/cache-b"; sy_tree "$t"; printf 'echo ran >&2\nexit 0\n' > "$t/hooks/$SY.sh"
err=$(sy_run "$t" "$c" "$SY" 2>&1 >/dev/null); rc=$?
[ "$rc" -eq 0 ] && [ "$err" = ran ] && [ -f "$(sy_stamp "$t" "$c")" ] && ! sy_pending "$t" "$c" \
  && ok "syntax-ok stamp: a valid hook runs, its stamp is written, no pending write is left" \
  || bad "syntax-ok stamp: valid hook rc=$rc err=[$err]"

# c. the stamp is honoured: a broken hook whose mtime is older than its stamp skips
# bash -n, so bash itself runs it and fails. This pins the documented limit: an mtime
# set backwards past the stamp (cp -p, tar, rsync -t, touch -d) skips the check.
t="$TMP/sy-c"; c="$TMP/cache-c"; sy_tree "$t"; printf 'echo ran >&2\nexit 0\n' > "$t/hooks/$SY.sh"
sy_run "$t" "$c" "$SY" >/dev/null 2>&1
printf 'if then\n' > "$t/hooks/$SY.sh"; touch -d '-1 hour' "$t/hooks/$SY.sh"
err=$(sy_run "$t" "$c" "$SY" 2>&1 >/dev/null); rc=$?
[ "$rc" -ne 0 ] && ! grep -qF 'has a syntax error; skipped' <<<"$err" \
  && ok "syntax-ok stamp: a stamp newer than the hook skips bash -n (mtime set backwards)" \
  || bad "syntax-ok stamp: stamp not honoured rc=$rc err=[$err]"

# d. a hook edited after its stamp (mtime newer) is checked again and skipped
t="$TMP/sy-d"; c="$TMP/cache-d"; sy_tree "$t"; printf 'echo ran >&2\nexit 0\n' > "$t/hooks/$SY.sh"
sy_run "$t" "$c" "$SY" >/dev/null 2>&1
printf 'if then\n' > "$t/hooks/$SY.sh"; touch -d '+1 minute' "$t/hooks/$SY.sh"
err=$(sy_run "$t" "$c" "$SY" 2>&1 >/dev/null); rc=$?
[ "$rc" -eq 0 ] && grep -qF "run.sh: seyag hook '$SY' has a syntax error; skipped" <<<"$err" \
  && ok "syntax-ok stamp: a hook newer than its stamp is re-checked and skipped" \
  || bad "syntax-ok stamp: newer broken hook rc=$rc err=[$err]"

# e. no cache dir: nothing to stamp, so bash -n runs on every call (broken skipped, valid runs)
t="$TMP/sy-e"; sy_tree "$t"; printf 'if then\n' > "$t/hooks/$SY.sh"
err=$(sy_nocache "$t" 2>&1 >/dev/null); rc=$?
printf 'echo ran >&2\nexit 0\n' > "$t/hooks/$SY.sh"
err2=$(sy_nocache "$t" 2>&1 >/dev/null); rc2=$?
[ "$rc" -eq 0 ] && grep -qF 'has a syntax error; skipped' <<<"$err" && [ "$rc2" -eq 0 ] && grep -qxF ran <<<"$err2" \
  && ok "syntax-ok stamp: no cache dir -> bash -n runs each call (broken skipped, valid runs)" \
  || bad "syntax-ok stamp: no cache dir rc=$rc err=[$err] rc2=$rc2 err2=[$err2]"

# f. a relative invocation (cd into hooks/) still runs a valid hook
t="$TMP/sy-f"; c="$TMP/cache-f"; sy_tree "$t"; printf 'echo ran >&2\nexit 0\n' > "$t/hooks/$SY.sh"
err=$(cd "$t/hooks" && env -u SYG_PROFILE -u SYG_ENABLE -u SYG_DISABLE -u SYG_FAIL_CLOSED_HOOKS -u CLAUDE_CODE_ENTRYPOINT -u SYG_ROLE_HEADLESS \
  XDG_CACHE_HOME="$c" CLAUDE_PROJECT_DIR="$t/proj" bash run.sh "$SY" <<<'{}' 2>&1 >/dev/null); rc=$?
# A relative invocation keys the stamp by `$PWD/./hooks/NAME.sh`. Without the
# `[[ $DIR == /* ]]` line it would key by the relative `./NAME.sh`, so this row goes red.
[ "$rc" -eq 0 ] && grep -qxF ran <<<"$err" \
  && [ -f "$c/seyag/syntax-ok$t/hooks/./$SY.sh" ] \
  && ok "relative invocation: a valid hook runs" \
  || bad "relative invocation: rc=$rc err=[$err]"

# g. event mode from a relative invocation still runs its hooks ($SY is a PreToolUse hook)
t="$TMP/sy-g"; c="$TMP/cache-g"; sy_tree "$t"; printf 'echo ran >&2\nexit 0\n' > "$t/hooks/$SY.sh"
err=$(cd "$t/hooks" && env -u SYG_PROFILE -u SYG_ENABLE -u SYG_DISABLE -u SYG_FAIL_CLOSED_HOOKS -u CLAUDE_CODE_ENTRYPOINT -u SYG_ROLE_HEADLESS \
  XDG_CACHE_HOME="$c" CLAUDE_PROJECT_DIR="$t/proj" bash run.sh --event PreToolUse <<<'{}' 2>&1 >/dev/null); rc=$?
[ "$rc" -eq 0 ] && grep -qxF ran <<<"$err" \
  && ok "event mode from a relative invocation runs its hooks" \
  || bad "event mode relative: rc=$rc err=[$err]"

# h. a cache dir that is a regular file: no stamp can be written, so the syntax check
# runs on every call and the messages stay exact.
t="$TMP/sy-h"; c="$TMP/cache-file-h"; sy_tree "$t"; : > "$c"; printf 'if then\n' > "$t/hooks/$SY.sh"
err=$(sy_run "$t" "$c" "$SY" 2>&1 >/dev/null); rc=$?
printf 'echo ran >&2\nexit 0\n' > "$t/hooks/$SY.sh"
err2=$(sy_run "$t" "$c" "$SY" 2>&1 >/dev/null); rc2=$?
[ "$rc" -eq 0 ] && [ "$err" = "run.sh: seyag hook '$SY' has a syntax error; skipped" ] \
  && [ "$rc2" -eq 0 ] && [ "$err2" = ran ] \
  && ok "syntax-ok stamp: a cache dir that is a file -> broken skipped, valid runs, exact messages" \
  || bad "syntax-ok stamp: file cache dir rc=$rc err=[$err] rc2=$rc2 err2=[$err2]"

# i. a hook path with a `..` component takes the plain bash -n branch: no stamp dir.
t="$TMP/sy-i"; c="$TMP/cache-i"; sy_tree "$t"; printf 'echo ran >&2\nexit 0\n' > "$t/hooks/$SY.sh"
err=$(env -u SYG_PROFILE -u SYG_ENABLE -u SYG_DISABLE -u SYG_FAIL_CLOSED_HOOKS -u CLAUDE_CODE_ENTRYPOINT -u SYG_ROLE_HEADLESS \
  XDG_CACHE_HOME="$c" CLAUDE_PROJECT_DIR="$t/proj" bash "$t/hooks/../hooks/run.sh" "$SY" <<<'{}' 2>&1 >/dev/null); rc=$?
[ "$rc" -eq 0 ] && [ "$err" = ran ] && [ ! -e "$c/seyag/syntax-ok" ] \
  && ok "syntax-ok stamp: a .. hook path runs and writes no stamp dir" \
  || bad "syntax-ok stamp: .. path rc=$rc err=[$err]"

[ "$fail" -eq 0 ]
