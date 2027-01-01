#!/bin/bash
# SessionStart hook (seyag plugin).
#
# The core rules (rules/core.md) are NOT injected here: Claude Code shows hook
# output over ~10 KB only as a 2 KB preview, and core.md is larger. They load as
# a user-level rule instead (~/.claude/rules/seyag-core.md -> rules/core.md;
# see the README). This hook only:
# - startup / clear: prints "seyag plugin <version>" (the session tool
#   greps it from session logs),
#   then warns in one line if that rules link is missing (component `rules`),
#   and when `security` is enabled (opt-in via `SYG_ENABLE=security`; legacy
#   `SYG_SECURITY_SWEEP=1` / bare `SYG_SECURITY_SWEEP_REPOS` deprecated with a warning)
#   appends `bin/security-sweep --session-line` (2 s cap, plus about 1 s for an
#   in-flight cache write, detaching a background cache-warming run on timeout
#   exit 124; component `security`). With SYG_STABLE_PROMPT=1 (byte-stable
#   output for prompt-cache lanes) it skips the sweep and prints one fixed line.
#   When a project `.claude/seyag.toml` (not the user scope or env) turned the
#   sweep off, one line names that file and the names it set (TASK-379).
# - compact: adds the post-compaction recovery checklist (the failure class
#   where re-suggested settings, dropped promises and lost work-stack pointers
#   keep recurring; component `rules`). Adapted from the source project's session-start.sh.
#   With `compact-notice` (inside `rules`) it first says the session just compacted,
#   from the trigger file compact-trigger wrote at PreCompact; auto adds a systemMessage.
#   Then `compact-streak` adds one line, once per session, to name /clear when the last
#   three compactions were each followed by fewer than 10 calls. (Ruled out on
#   agy, TASK-633: SessionStart fires only at startup, never on CHECKPOINT
#   compaction, so the `compact` branch never runs there.)
# - startup / clear / compact: appends the memory-gate (SYG_MEM_GATE_CMD),
#   long-job runner (SYG_LONG_JOB_CMD), cross-family reviewer route
#   (SYG_CROSS_REVIEW_CMD), model/usage posture (SYG_POSTURE_CMD),
#   new-task command (SYG_TASK_NEW_CMD), task-claim command (SYG_TASK_CLAIM_CMD),
#   carried-lows file
#   (SYG_CARRIED_LOWS_FILE), council MCP server (SYG_COUNCIL_MCP_SERVER) and
#   boundary-pick command (SYG_PICK_CMD) lines
#   when set (single-line values only; not gated by `rules`). The
#   `driver-lines` component gates the memory-gate, long-job, cross-family review
#   and pick lines (driver-only lines a headless worker cannot act on; a worker
#   launcher sets SYG_DISABLE=driver-lines).
# - startup / clear / compact: when `CONTEXT_AUDIT_BUDGET` is set and the folder's
#   always-loaded set exceeds it, one `seyag context budget: ` line carries weigh's
#   OVER BUDGET message verbatim (component `context-budget`; skipped under
#   `SYG_STABLE_PROMPT=1` or `SYG_DISABLE=context-budget`).
# - startup / clear / compact: when `SYG_BROAD_WALK_MOUNT_DIR` is non-empty and
#   `broad-walk-guard` is enabled, runs `lib/mount_knob.py` and appends one
#   warning line if the value watches no mount (relative after `~` expansion, or
#   normalizing to `/` or `//`), without echoing the configured value.
# - resume: outputs nothing.
# - every source: deletes prompt-hook state files older than 7 days (below),
#   and runs `seyag-git-hooks relink` (adds one line only when it rewrote
#   the git-hooks dispatcher dir after a plugin update).
#
# Output is built with jq (never hand-escaped). Fail-open: no jq, or nothing to
# say, means a silent exit 0. A project's own .claude/hooks/session-start.sh
# takes precedence via run.sh.

set -uo pipefail

# Age out the per-session state files the prompt hooks leave in the shared state
# dir (queued-message-receipt, context-size-reminder; the source project's copies use the same
# names; compact-trigger, which the compact start normally reads and removes first;
# compact-streak, the once-per-session marker of the compaction-streak advice):
# nothing removes them when a session ends. A live session rewrites its
# receipt state on every prompt; a context-reminder stamp older than the cutoff is
# far past its cooldown anyway. The context-block markers (armed/done/note) age
# out with them: one stale armed marker would keep context-block-gate's
# every-tool-call glob matching forever. Only this user's own, non-symlinked dir,
# only its top level, only regular files with these prefixes. Runs before the jq
# check, which it doesn't need.
STATE_DIR="${SYG_STATE_DIR:-/tmp/claude-$(id -u)}"
while [ "${STATE_DIR%/}" != "$STATE_DIR" ] && [ "$STATE_DIR" != / ]; do STATE_DIR=${STATE_DIR%/}; done
MAX_DAYS="${SYG_STATE_MAX_DAYS:-7}"
case "$MAX_DAYS" in '' | *[!0-9]*) MAX_DAYS=7 ;; esac
if [ -d "$STATE_DIR" ] && [ ! -L "$STATE_DIR" ] && [ -O "$STATE_DIR" ]; then
  find "$STATE_DIR" -maxdepth 1 -type f \
    \( -name 'queued-receipt-state-*' -o -name 'context-reminder-*' \
       -o -name 'context-block-*' -o -name 'compact-trigger-*' -o -name 'compact-streak-*' \) \
    -mmin +$((MAX_DAYS * 1440)) -delete 2>/dev/null
fi

command -v jq >/dev/null 2>&1 || exit 0

INPUT=$(cat)
SOURCE=$(jq -r '.source // empty' <<<"$INPUT" 2>/dev/null || echo "")
# Captured before any cd (this script's cds all sit in command substitutions):
# the session folder identity the context-budget weigh call audits.
_syg_pwd=$PWD

# Components: the rules-link warning and the compact checklist belong to the
# `rules` component (SYG_PROFILE / SYG_DISABLE); the version line and the
# machine-gate lines never do. A resolver that will not load leaves everything on
# except the opt-in `security`, `repo-declaration`, `role-start` and `owner-command-shape` components (lib/components.sh
# SYG_OPTIN_FALLBACK), which only a deprecated legacy trigger (--ignore-optin) can still reach.
HOOK_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=lib/components.sh
if [ -r "$HOOK_DIR/lib/components.sh" ] && source "$HOOK_DIR/lib/components.sh" 2>/dev/null \
  && declare -F syg_enabled >/dev/null; then
  :
else
  syg_enabled() { { [ "$1" != security ] && [ "$1" != repo-declaration ] && [ "$1" != role-start ] && [ "$1" != owner-command-shape ] && [ "$1" != limitation-disposition ]; } || [ "${2:-}" = --ignore-optin ]; }
fi

PLUGIN_ROOT="${CLAUDE_PLUGIN_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
RULES_DIR="${SYG_USER_RULES_DIR:-$HOME/.claude/rules}"

# Point the git-hooks dispatcher dir (bin/seyag-git-hooks relink) at this
# plugin version: a no-op unless installed, silent unless it changed
# something, never fatal (capped at 10 s when `timeout` exists; 2 s
# overflowed on a loaded machine and turned healthy relinks into failure
# lines; a failure adds one line naming `status`). Only when Claude Code runs this hook from
# its own plugin root, so a probe or a worktree copy never re-points a real
# install.
RELINKED=""
# The relink line stays under SYG_STABLE_PROMPT=1: it appears only when the plugin version changed, and the
# "seyag plugin <version>" first line changes in that same session, so the cached prefix is lost there anyway.
if [ -n "${CLAUDE_PLUGIN_ROOT:-}" ] && [ "$CLAUDE_PLUGIN_ROOT" -ef "$HOOK_DIR/.." ] \
  && [ -x "$PLUGIN_ROOT/bin/seyag-git-hooks" ]; then
  RELINK=("$PLUGIN_ROOT/bin/seyag-git-hooks" relink)
  command -v timeout >/dev/null 2>&1 && RELINK=(timeout 10 "${RELINK[@]}")
  RELINKED=$("${RELINK[@]}" 2>/dev/null) \
    || RELINKED="relink failed (run seyag-git-hooks status)"
fi

TEXT=""
# The top-level systemMessage (compact-notice, automatic compaction only); set in the compact branch.
_syg_ct_sys=""
case "$SOURCE" in
  startup | clear)
    # Printed on every startup/clear as the first line; the session tool
    # greps this exact "seyag plugin " prefix from session JSONLs.
    VERSION=$(jq -r '.version // empty' "$PLUGIN_ROOT/.claude-plugin/plugin.json" 2>/dev/null)
    TEXT="seyag plugin ${VERSION:-unknown}"

    # Compare contents, not paths: the plugin may run from a versioned cache copy
    # while the rules link points into the source repo.
    linked=""
    for f in "$RULES_DIR"/*.md; do
      [ -e "$f" ] && cmp -s "$f" "$PLUGIN_ROOT/rules/core.md" && linked=1 && break
    done
    # A root plugin.json exists only in the agy-plugin-build tree, where agy loads core.md through its own rule trigger (so no link to find).
    [ -e "$PLUGIN_ROOT/plugin.json" ] || [ -n "$linked" ] || ! syg_enabled rules || TEXT="${TEXT:+$TEXT
}The seyag plugin's core rules are not loaded (no file in $RULES_DIR matches its rules/core.md). Tell the owner; the fix is in the seyag README under Install, and it takes effect in the next session."

    _syg_sec_on=0
    _syg_sec_dep=0
    if syg_enabled security; then
      _syg_sec_on=1
    elif { [ "${SYG_SECURITY_SWEEP:-}" = 1 ] || [ -n "${SYG_SECURITY_SWEEP_REPOS:-}" ]; } \
      && syg_enabled security --ignore-optin; then
      _syg_sec_on=1
      _syg_sec_dep=1
    fi
    if [ "$_syg_sec_on" = 1 ] && [ -x "$PLUGIN_ROOT/bin/security-sweep" ]; then
      # The sweep line carries live alert counts, so it varies per read: under
      # SYG_STABLE_PROMPT=1 (byte-stable output) skip the sweep and its warm-cache
      # run and print a fixed pointer line instead. security-sweep never reads
      # SYG_SECURITY_SWEEP_REPOS itself, so the pointer carries the same --repo
      # flags the sweep would have run with.
      _syg_rargs=()
      if [ -n "${SYG_SECURITY_SWEEP_REPOS:-}" ]; then
        read -r -d '' -a _syg_repos <<<"$SYG_SECURITY_SWEEP_REPOS" || true
        for _syg_r in "${_syg_repos[@]+"${_syg_repos[@]}"}"; do
          _syg_rargs+=("--repo=$_syg_r")
        done
      fi
      if [ "${SYG_STABLE_PROMPT:-}" = 1 ]; then
        TEXT="${TEXT:+$TEXT
}Security alerts: not checked at session start (SYG_STABLE_PROMPT=1); run security-sweep --session-line${_syg_rargs[*]+ ${_syg_rargs[*]}} for the current count."
      else
        SWEEP=("$PLUGIN_ROOT/bin/security-sweep" --session-line "${_syg_rargs[@]+"${_syg_rargs[@]}"}")
        SEC_LINE=$("${SWEEP[@]}" --cap 2 2>/dev/null)
        SEC_RC=$?
        if [ "$SEC_RC" -eq 0 ]; then
          SEC_LINE=${SEC_LINE%%$'\n'*}
          [ -z "$SEC_LINE" ] || TEXT="${TEXT:+$TEXT
}$SEC_LINE"
        elif [ "$SEC_RC" -eq 124 ]; then
          WARM=("$PLUGIN_ROOT/bin/security-sweep" --warm-cache "${_syg_rargs[@]+"${_syg_rargs[@]}"}")
          if command -v setsid >/dev/null 2>&1; then
            setsid "${WARM[@]}" </dev/null >/dev/null 2>&1 &
          else
            nohup "${WARM[@]}" </dev/null >/dev/null 2>&1 &
          fi
        fi
      fi
      if [ "$_syg_sec_dep" = 1 ]; then
        TEXT="${TEXT:+$TEXT
}seyag: SYG_SECURITY_SWEEP and a SYG_SECURITY_SWEEP_REPOS without SYG_ENABLE=security are deprecated; add security to SYG_ENABLE (the old trigger stops working next release)."
      fi
    fi
    # A project file (not the user scope or the environment) turned the sweep off:
    # recompute with each project-set selection name restored to the user file's
    # value (lib/config-env.sh exports them); only when that would have run it
    # is the project file named. The name list narrows to the deltas — recorded
    # names whose project value differs from the user value they replaced
    # (absence included) — so a name the project set to what the user already
    # had (possible only in a stale inherited record) is never named. Naming
    # only the deltas that individually flip the verdict is not attempted: it
    # needs per-knob ablation and goes ambiguous when knobs flip jointly, and
    # the deltas are what the project changed, so they are what the notice
    # names. Names are checked against the five the loader records, so an
    # inherited stale value cannot reach `export`.
    if [ "$_syg_sec_on" = 0 ] && [ -n "${_SYG_CFG_PROJECT_SELECT:-}" ] && [ -n "${_SYG_CFG_PROJECT_SELECT_NAMES:-}" ]; then
      if _syg_sec_deltas=$(
        _syg_sec_deltas=""
        for _syg_n in $_SYG_CFG_PROJECT_SELECT_NAMES; do
          case $_syg_n in
            SYG_ENABLE | SYG_DISABLE | SYG_PROFILE | SYG_SECURITY_SWEEP | SYG_SECURITY_SWEEP_REPOS) ;;
            *) exit 1 ;;
          esac
          _syg_uv="_SYG_CFG_USER_$_syg_n"
          if [ "${!_syg_n+x}" != "${!_syg_uv+x}" ] || [ "${!_syg_n-x}" != "${!_syg_uv-x}" ]; then
            _syg_sec_deltas="$_syg_sec_deltas${_syg_sec_deltas:+ }$_syg_n"
          fi
          if [ -n "${!_syg_uv+x}" ]; then export "$_syg_n=${!_syg_uv}"; else unset "$_syg_n"; fi
        done
        printf '%s' "$_syg_sec_deltas"
        syg_enabled security && exit 0
        { [ "${SYG_SECURITY_SWEEP:-}" = 1 ] || [ -n "${SYG_SECURITY_SWEEP_REPOS:-}" ]; } \
          && syg_enabled security --ignore-optin
      ); then
        TEXT="${TEXT:+$TEXT
}Security alerts: not checked: $_SYG_CFG_PROJECT_SELECT turns the security sweep off for this repo (sets ${_syg_sec_deltas// /, })."
      fi
    fi
    ;;
  compact)
    if syg_enabled rules; then
      # compact-notice: what started this compaction, from the file compact-trigger
      # wrote at PreCompact. The file is removed whatever it held; the word is used
      # only when the file is fresh (15 min) and holds exactly auto or manual.
      _syg_ct_word=""
      _syg_ct_note=""
      if syg_enabled compact-notice; then
        _syg_ct_sid=$(jq -r '.session_id // empty' <<<"$INPUT" 2>/dev/null || echo "")
        _syg_ct_file="$STATE_DIR/compact-trigger-$_syg_ct_sid"
        case $_syg_ct_sid in
          '' | *[!A-Za-z0-9_-]*) ;;
          *)
            if [ -d "$STATE_DIR" ] && [ ! -L "$STATE_DIR" ] && [ -O "$STATE_DIR" ] \
              && [ -f "$_syg_ct_file" ] && [ ! -L "$_syg_ct_file" ]; then
              if [ -n "$(find "$_syg_ct_file" -maxdepth 0 -mmin -15 2>/dev/null)" ]; then
                _syg_ct_word=$(cat "$_syg_ct_file" 2>/dev/null)
              fi
              rm -f "$_syg_ct_file" 2>/dev/null
            fi
            ;;
        esac
        case $_syg_ct_word in
          auto | manual) ;;
          *) _syg_ct_word="" ;;
        esac
        _syg_ct_hm=$(date +%H:%M)
        _syg_ct_note="This session was compacted just now ($_syg_ct_hm${_syg_ct_word:+, $_syg_ct_word}). Any earlier suggestion, plan or pick to compact is done: don't repeat it."
        if [ "$_syg_ct_word" = auto ]; then
          _syg_ct_sys="This session compacted automatically at $_syg_ct_hm. No need to compact it again."
          # A headless run's reply is not read by anyone, and a launcher may parse it.
          if ! { declare -F _syg_is_headless >/dev/null && _syg_is_headless; }; then
            _syg_ct_note="$_syg_ct_note
It was automatic: in your first reply, tell the owner in one short sentence that the session compacted."
          fi
        elif [ "$_syg_ct_word" = manual ]; then
          _syg_ct_note="$_syg_ct_note
It was requested: don't announce it."
        fi
      fi
      TEXT=$(cat <<'EOF'
POST-COMPACTION RECOVERY (structural checklist — act before new work):
0. Undelivered reports FIRST: if the compaction summary names a user-facing
   report, answer, or completion message that was never delivered, deliver it
   in the FIRST reply — before any tool calls.
1. Session settings: recover effort level / permission mode from pre-compaction
   state; do NOT re-suggest settings that were already active. The env block's
   MODEL line may be stale after an in-session /model switch — verify the
   driver model via the session JSONL's per-message `.message.model` field
   before asserting it, and never flag a mismatch from the env block alone.
2. Open promises and asks: grep the session JSONL under
   ~/.claude/projects/<project-slug>/ for "I'll" and unanswered user questions
   before re-deriving or guessing at lost state.
3. Work-stack pointer: resume the interrupted task at its resume point; a
   side-quest does not clear the main line.
4. Re-read the project's rules and your role file / handoff notes.
   Auto-loaded content never counts as Read for editing — Edit/Write requires
   a fresh Read of any file first.
EOF
)
      [ -z "$_syg_ct_note" ] || TEXT="$_syg_ct_note
$TEXT"
    fi
    # compact-streak: when the last three compactions were each followed by fewer than 10 calls, one
    # line tells the session to name /clear at its next boundary. Once per session, because the advice
    # does not change: the marker is written only when the line is known to print.
    if syg_enabled compact-streak && command -v python3 >/dev/null 2>&1; then
      _syg_cs_sid=$(jq -r '.session_id // empty' <<<"$INPUT" 2>/dev/null || echo "")
      _syg_cs_log=$(jq -r '.transcript_path // empty' <<<"$INPUT" 2>/dev/null || echo "")
      case $_syg_cs_sid in
        '' | *[!A-Za-z0-9_-]*) ;;
        *)
          if [ -n "$_syg_cs_log" ] && [ -f "$_syg_cs_log" ] && [ -r "$_syg_cs_log" ]; then
            # shellcheck disable=SC2174 # only the leaf holds state; parents take the default mode
            mkdir -p -m 700 "$STATE_DIR" 2>/dev/null
            if [ -d "$STATE_DIR" ] && [ ! -L "$STATE_DIR" ] && [ -O "$STATE_DIR" ] \
              && [ ! -e "$STATE_DIR/compact-streak-$_syg_cs_sid" ]; then
              # The script stops itself after 5 s. noclobber makes the marker's check and write one step.
              _syg_cs_line=$(python3 -I -B "$HOOK_DIR/lib/compaction_streak.py" "$_syg_cs_log" 2>/dev/null) || _syg_cs_line=""
              _syg_cs_line=${_syg_cs_line%%$'\n'*}
              if [ -n "$_syg_cs_line" ] \
                && (set -C; : >"$STATE_DIR/compact-streak-$_syg_cs_sid") 2>/dev/null; then
                TEXT="${TEXT:+$TEXT
}$_syg_cs_line"
              fi
            fi
          fi
          ;;
      esac
    fi
    ;;
esac

_syg_c_match() { local LC_ALL=C; [[ $1 =~ $2 ]]; }

case "$SOURCE" in
  startup | clear | compact)
    # Driver-only lines (memory gate, long jobs, cross-family review, pick command)
    # belong to the `driver-lines` component: a headless worker cannot act on them,
    # so its launcher sets SYG_DISABLE=driver-lines.
    _syg_driver=1
    syg_enabled driver-lines || _syg_driver=""
    case "${SYG_MEM_GATE_CMD:-}" in
      '' | *$'\n'* | *$'\r'*) ;;
      *[![:space:]]*)
        [ -z "$_syg_driver" ] || TEXT="${TEXT:+$TEXT
}Memory gate: run \`$SYG_MEM_GATE_CMD\` before launching a worker, a test suite or a fan-out (exit 0 = go)."
        ;;
    esac
    case "${SYG_LONG_JOB_CMD:-}" in
      '' | *$'\n'* | *$'\r'*) ;;
      *[![:space:]]*)
        [ -z "$_syg_driver" ] || TEXT="${TEXT:+$TEXT
}Long jobs (over ~10 min): run them as \`$SYG_LONG_JOB_CMD NAME -- CMD\` so a low-memory reaper can't kill them."
        ;;
    esac
    case "${SYG_CROSS_REVIEW_CMD:-}" in
      '' | *$'\n'* | *$'\r'*) ;;
      *[![:space:]]*)
        [ -z "$_syg_driver" ] || TEXT="${TEXT:+$TEXT
}Cross-family review: run \`$SYG_CROSS_REVIEW_CMD\` for the reviewer route when a local review is due (an automated PR review satisfies the gate); same-family fresh context is a labelled fallback only when that route is closed."
        ;;
    esac
    case "${SYG_POSTURE_CMD:-}" in
      '' | *$'\n'* | *$'\r'*) ;;
      *[![:space:]]*)
        TEXT="${TEXT:+$TEXT
}Model posture: run \`$SYG_POSTURE_CMD\` for machine-local model roles, budgets and spend thresholds."
        ;;
    esac
    case "${SYG_TASK_NEW_CMD:-}" in
      '' | *$'\n'* | *$'\r'*) ;;
      *[![:space:]]*)
        TEXT="${TEXT:+$TEXT
}New tasks: file a backlog task by running \`$SYG_TASK_NEW_CMD \"<title>\" [create options]\` from the repository instead of \`backlog task create\`; it prints the new id and the file."
        ;;
    esac
    case "${SYG_TASK_CLAIM_CMD:-}" in
      '' | *$'\n'* | *$'\r'*) ;;
      *[![:space:]]*)
        TEXT="${TEXT:+$TEXT
}Task claims: claim a backlog task by running \`$SYG_TASK_CLAIM_CMD <task id>\` from the repository instead of a CLI edit; exit 0 is the claim, any other exit is no claim."
        ;;
    esac
    if [ -n "${SYG_CARRIED_LOWS_FILE:-}" ]; then
      _syg_lows="$SYG_CARRIED_LOWS_FILE"
      case "$_syg_lows" in
        /* | *[[:cntrl:]]* | *'`'* | [[:space:]]* | *[[:space:]])
          _syg_lows=""
          ;;
        *)
          case "/$_syg_lows/" in
            */../*) _syg_lows="" ;;
          esac
          ;;
      esac
      if [ -n "$_syg_lows" ]; then
        _syg_lows_dir=$(jq -r '.cwd // empty' <<<"$INPUT" 2>/dev/null || echo "")
        [ -n "$_syg_lows_dir" ] || _syg_lows_dir="${CLAUDE_PROJECT_DIR:-$PWD}"
        _syg_main_root=""
        _syg_wt_first=""
        _syg_wt_bare=0
        while IFS= read -r _syg_wt_line; do
          case "$_syg_wt_line" in
            '') break ;;
            'worktree '*) _syg_wt_first="${_syg_wt_line#worktree }" ;;
            bare) _syg_wt_bare=1 ;;
          esac
        done < <(git -C "$_syg_lows_dir" worktree list --porcelain 2>/dev/null)
        if [ "$_syg_wt_bare" -eq 0 ] && [ -n "$_syg_wt_first" ]; then
          case "$_syg_wt_first" in
            *[[:cntrl:]]* | *'`'*) ;;
            *) _syg_main_root="$_syg_wt_first" ;;
          esac
        fi
        if [ -n "$_syg_main_root" ]; then
          TEXT="${TEXT:+$TEXT
}Carried review lows: record and fold low/nit PR review findings in \`$_syg_main_root/$_syg_lows\` (main checkout)."
        else
          TEXT="${TEXT:+$TEXT
}Carried review lows: record and fold low/nit PR review findings in \`$_syg_lows\` (relative to the main checkout)."
        fi
      else
        TEXT="${TEXT:+$TEXT
}SYG_CARRIED_LOWS_FILE ignored (must be a single-line repo-relative path with no .. segments, control chars, leading/trailing spaces, or backticks); using default \`docs/local/next-pr-lows.md\` relative to the main checkout."
      fi
    fi
    if [ -n "${SYG_COUNCIL_MCP_SERVER:-}" ]; then
      _syg_council_re='^[A-Za-z0-9][A-Za-z0-9._-]*$'
      if [[ "$SYG_COUNCIL_MCP_SERVER" != *$'\n'* ]] && [[ "$SYG_COUNCIL_MCP_SERVER" != *__* ]] \
        && _syg_c_match "$SYG_COUNCIL_MCP_SERVER" "$_syg_council_re"; then
        TEXT="${TEXT:+$TEXT
}Council MCP server: use server key \`$SYG_COUNCIL_MCP_SERVER\` (tools \`mcp__${SYG_COUNCIL_MCP_SERVER}__*\`) with the council skill."
      else
        TEXT="${TEXT:+$TEXT
}SYG_COUNCIL_MCP_SERVER ignored (must start with an ASCII letter or digit and hold only letters, digits, '.', '_' and '-', with no '__'); using default \`etzah\` (\`mcp__etzah__*\`)."
      fi
    fi
    # Matches handoff-pick-check's ASCII whitespace set (strip(" \t\n\r\v\f")).
    case "${SYG_PICK_CMD:-}" in
      '' | *$'\n'* | *$'\r'*) ;;
      *[!' '$'\t'$'\v'$'\f']*)
        [ -z "$_syg_driver" ] || TEXT="${TEXT:+$TEXT
}Pick command: at a finished unit, once the handoff is on disk, run \`$SYG_PICK_CMD clear|compact|keep\` as the last Bash call and leave the pick out of the reply (mention it only if the command fails)."
        ;;
    esac
    ;;
esac

case "$SOURCE" in
  startup | clear | compact)
    # `context-budget` component: one warn line when the folder's always-loaded
    # set exceeds CONTEXT_AUDIT_BUDGET (parse_budget's shape: digits only, >= 1;
    # anything else skips silently). The appended text is weigh's own OVER BUDGET
    # line surfaced verbatim — the rule text lives there, one copy, no drift —
    # and it varies with the measured bytes, so byte-stable lanes
    # (SYG_STABLE_PROMPT=1) skip it. Only weigh's exit 1 speaks: rc 0, a
    # timeout, a missing bin or an empty capture appends nothing (fail-open;
    # the exit code never changes).
    if syg_enabled context-budget && [ "${SYG_STABLE_PROMPT:-}" != 1 ]; then
      case "${CONTEXT_AUDIT_BUDGET:-}" in
        '' | *[!0-9]*) ;;
        *)
          if [ $((10#$CONTEXT_AUDIT_BUDGET)) -ge 1 ]; then
            _syg_budget_out=$(timeout 10 "$PLUGIN_ROOT/bin/context-audit" weigh "$_syg_pwd" --budget "$CONTEXT_AUDIT_BUDGET" 2>/dev/null)
            _syg_budget_rc=$?
            if [ "$_syg_budget_rc" -eq 1 ]; then
              _syg_over=$(awk '/OVER BUDGET: TOTAL/ {sub(/^[ \t]+/, ""); print; exit}' <<<"$_syg_budget_out")
              [ -z "$_syg_over" ] || TEXT="${TEXT:+$TEXT
}seyag context budget: $_syg_over"
            fi
          fi
          ;;
      esac
    fi
    # Surface a set-but-inert SYG_BROAD_WALK_MOUNT_DIR (relative after ~
    # expansion, or normalizing to / or //) instead of letting broad-walk-guard
    # silently watch no mount. Empty or unset never starts python; stderr and
    # failures are silent; the configured value is never echoed.
    if [ -n "${SYG_BROAD_WALK_MOUNT_DIR:-}" ] && syg_enabled broad-walk-guard \
      && [ -r "$HOOK_DIR/lib/mount_knob.py" ] && command -v python3 >/dev/null 2>&1; then
      _syg_mnt_cmd=(python3 -I -B "$HOOK_DIR/lib/mount_knob.py")
      command -v timeout >/dev/null 2>&1 && _syg_mnt_cmd=(timeout 5 "${_syg_mnt_cmd[@]}")
      _syg_mnt_reason=$("${_syg_mnt_cmd[@]}" 2>/dev/null) || _syg_mnt_reason=""
      _syg_mnt_reason=${_syg_mnt_reason%%$'\n'*}
      [ -z "$_syg_mnt_reason" ] || TEXT="${TEXT:+$TEXT
}broad-walk-guard is watching no mount: SYG_BROAD_WALK_MOUNT_DIR $_syg_mnt_reason. Tell the owner; it is read from the environment only and needs an absolute directory below /."
    fi
    ;;
esac

[ -z "$RELINKED" ] || TEXT="${TEXT:+$TEXT
}seyag git hooks: $RELINKED"

[ -n "$TEXT" ] || exit 0

jq -n --arg ctx "$TEXT" --arg sys "$_syg_ct_sys" \
  '{hookSpecificOutput: {hookEventName: "SessionStart", additionalContext: $ctx}} + (if $sys == "" then {} else {systemMessage: $sys} end)'
