# shellcheck shell=bash
# shellcheck disable=SC2034  # a sourced fixture: the four driver-retire probes read these globals by name
# Shared fixture and helpers for plugins/seyag/bin/driver-retire's four hermetic probes, sourced at their
# top: tests/driver-retire.probe.sh, tests/driver-retire-resume.probe.sh, tests/driver-retire-review.probe.sh
# and tests/driver-retire-remote.probe.sh. It sets the hermetic env, the EXIT trap that removes $T and the
# cd into $T, writes the trash/claim/gh/extra stubs, builds the one fixture (bare origin, base clone, lane
# clone, backlog on origin) that mkcase copies per case, and defines the case helpers (late() included).
# Each probe prints its own summary line from pass/fail/start.
set -uo pipefail
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DR=${DRIVER_RETIRE_BIN:-$REPO/plugins/seyag/bin/driver-retire}   # the env override lets a mutated copy be probed
pass=0; fail=0
ok()  { pass=$((pass + 1)); echo "PASS  $1"; }
bad() { fail=$((fail + 1)); echo "FAIL  $1"; }
[ -x "$DR" ] || { echo "FAIL  $DR is not an executable file (chmod +x it)"; exit 1; }
start=$SECONDS

unset CLAUDE_PID CLAUDE_PROJECT_DIR SYG_PROJECT_NAMES_FILE SYG_TASK_CLAIM_CMD SYG_DRIVER_RETIRE_TRASH_CMD \
  SYG_DRIVER_RETIRE_STATE_DIR SYG_DRIVER_RETIRE_REGENERABLE SYG_DRIVER_RETIRE_ARCHIVE_EXTRA_CMD \
  SYG_DRIVER_RETIRE_GH XDG_DATA_HOME XDG_STATE_HOME GH_JSON GH_RC CLAIM_RC TRASH_RC TRASH_KEEP
export SYG_CONFIG=0

T=$(mktemp -d "${TMPDIR:-/tmp}/driver-retire-probe.XXXXXX"); trap 'rm -rf "$T"' EXIT
cd "$T" || exit 1
printf '[user]\n\tname = p\n\temail = p@example.invalid\n[init]\n\tdefaultBranch = main\n' > "$T/gitconfig"
export GIT_CONFIG_GLOBAL=$T/gitconfig GIT_CONFIG_NOSYSTEM=1

# ---- stubs ---------------------------------------------------------------------------------------
mkdir "$T/stubs"
cat > "$T/stubs/trash" <<'EOF'
#!/bin/bash
echo "$*" >> "$TRASH_LOG"
[ "${TRASH_RC:-0}" = 0 ] || exit "$TRASH_RC"
[ "${TRASH_KEEP:-0}" = 1 ] && exit 0
mkdir -p "$TRASH_BIN" && mv -- "$1" "$TRASH_BIN/"
EOF
cat > "$T/stubs/claim" <<'EOF'
#!/bin/bash
(IFS='|'; echo "$*") >> "$CLAIM_LOG"
exit "${CLAIM_RC:-0}"
EOF
cat > "$T/stubs/gh" <<'EOF'
#!/bin/bash
if [ -n "${GH_RC:-}" ]; then echo "gh: boom" >&2; echo "second line" >&2; exit "$GH_RC"; fi
echo "${GH_JSON:-[]}"
EOF
cat > "$T/stubs/extra" <<'EOF'
#!/bin/bash
echo "$*" >> "$EXTRA_LOG"
echo "extra-data" > "$3/note.txt"
[ "${EXTRA_STALE:-0}" != 1 ] || echo stale > "$3/stale.txt"
exit "${EXTRA_RC:-0}"
EOF
chmod +x "$T"/stubs/*
# wait_exec PID...: each pid has exec'd its own program (its cmdline differs from this shell's), at most 5 s each;
# a `( cd X && exec CMD ) &` child carries this shell's cmdline until the exec.
wait_exec() {
  local p i cur="" mine
  mine=$(tr '\0' '\n' < "/proc/$$/cmdline" 2>/dev/null)
  for p in "$@"; do
    cur=""
    for ((i = 0; i < 250; i++)); do
      cur=$(tr '\0' '\n' < "/proc/$p/cmdline" 2>/dev/null)
      if [ -n "$cur" ] && [ "$cur" != "$mine" ]; then break; fi
      [ -d "/proc/$p" ] || break
      sleep 0.02
    done
    if [ -z "$cur" ] || [ "$cur" = "$mine" ]; then bad "wait_exec: pid $p never started its program"; return 1; fi
  done
}

# ---- the one fixture -------------------------------------------------------------------------------
F=$T/fixture; mkdir -p "$F/projects" "$F/roles"
task() {  # task ID STATUS ASSIGNEE
  printf -- '---\nid: TASK-%s\ntitle: Task %s\nstatus: %s\nassignee:\n  - %s\n---\n\nbody\n' "$1" "$1" "$2" "$3"
}
git init -q --bare -b main "$F/origin.git"
git clone -q "$F/origin.git" "$F/seed" 2>/dev/null
(
  cd "$F/seed" || exit 1
  printf '.claude/dispatch/\n.claude/worktrees/\n__pycache__/\n/node_modules/\n' > .gitignore
  echo readme > README
  mkdir -p backlog/tasks
  task 7 "In Progress" "Widget B" > "backlog/tasks/task-7 - seven.md"
  task 8 "In Progress" "Widget C" > "backlog/tasks/task-8 - eight.md"
  task 9 "To Do" "Widget B" > "backlog/tasks/task-9 - nine.md"
  git add -A && git commit -q -m init && git push -q origin main
  git checkout -q -b develop
  task 7 "Done" "Widget B" > "backlog/tasks/task-7 - seven.md"
  task 12 "In Progress" "Widget B" > "backlog/tasks/task-12 - twelve.md"
  git add -A && git commit -q -m develop && git push -q origin develop
)
git clone -q "$F/origin.git" "$F/projects/widget" 2>/dev/null
git clone -q "$F/origin.git" "$F/projects/widget-b" 2>/dev/null
printf -- '---\nname: ""\nmetadata:\n  role: "Widget B"\n---\n\n## Charter\nlane\n' > "$F/roles/widget-b.md"

# mkcase NAME: a private copy of the fixture with its own origin, logs, state dir and archive path.
mkcase() {
  C=$T/case-$1
  cp -a "$F" "$C"
  git -C "$C/projects/widget" remote set-url origin "$C/origin.git"
  git -C "$C/projects/widget-b" remote set-url origin "$C/origin.git"
  P=$C/projects D=$C/projects/widget-b AR=$C/archive/widget-b J=$C/state/widget-b.journal
  export SYG_DRIVER_CLONE_PROJECTS=$P SYG_ROLE_DIR=$C/roles SYG_DRIVER_RETIRE_STATE_DIR=$C/state
  export SYG_DRIVER_RETIRE_TRASH_CMD=$T/stubs/trash SYG_TASK_CLAIM_CMD=$T/stubs/claim SYG_DRIVER_RETIRE_GH=$T/stubs/gh
  export TRASH_LOG=$C/trash.log TRASH_BIN=$C/trashbin CLAIM_LOG=$C/claim.log
  unset SYG_PROJECT_NAMES_FILE SYG_DRIVER_RETIRE_ARCHIVE_EXTRA_CMD GH_JSON GH_RC CLAIM_RC TRASH_RC TRASH_KEEP
  mkdir -p "$C/archive"
}
# run ARGS...: the tool's output and exit code land in OUT and RC (from the probe's own cwd)
run() { OUT=$("$DR" "$@" 2>&1); RC=$?; }
# shellcheck disable=SC2120  # the probes that source this file pass dry its extra args (late() here passes none)
dry()  { run widget b --archive "$AR" "$@"; }
plan_id() { sed -n 's/^plan id: //p' <<<"$OUT" | tail -1; }
yes_run() { run widget b --archive "$AR" --yes "$1"; }
jkinds() { local j=$J; [ -f "$j" ] || j=$(ls "$J".done-* 2>/dev/null | head -n 1); awk '{print $1}' "$j" | tr '\n' ' '; }   # the journal's step kinds (a finished run's journal is moved to .done-*)
nlines() { if [ -e "$1" ]; then wc -l < "$1"; else echo 0; fi; }
untouched() { [ ! -e "$J" ] && [ ! -e "$AR" ] && [ ! -e "$TRASH_LOG" ] && [ ! -e "$CLAIM_LOG" ]; }
refused() {  # refused WHY WANT: the last dry run exited 1 with this refuse: text
  [ "$RC" = 1 ] && grep -qF -- "refuse: $2" <<<"$OUT" && ok "refuses $1" || bad "$1 (rc $RC, want 'refuse: $2'): $OUT"
}
# late() is used by block t (driver-retire-resume.probe.sh) and block r (driver-retire-review.probe.sh)
late() {  # late NAME SETUP-COMMAND CLEANUP-COMMAND WANT (@D@ = the clone): after a claim stop, SETUP makes new work; the rerun stops; CLEANUP lets it finish
  mkcase "$1"
  mkdir -p "$D/.claude/dispatch"; echo s > "$D/.claude/dispatch/s.md"
  dry; local id; id=$(plan_id); CLAIM_RC=21 yes_run "$id"
  eval "$2"
  yes_run "$id"
  [ "$RC" = 1 ] && grep -qF "unsaved work appeared since the archive: ${4//@D@/$D}" <<<"$OUT" && grep -qF 'commit/push or move it, then rerun --yes (or re-archive)' <<<"$OUT" \
    && [ ! -e "$TRASH_LOG" ] && [ -d "$D" ] && ok "late work ($1): the trash step stops, resumable, nothing trashed" || bad "late work $1 (rc $RC): $OUT"
  eval "$3"
  yes_run "$id"; [ "$RC" = 0 ] && [ ! -e "$D" ] && [ "$(nlines "$CLAIM_LOG")" = 2 ] && ok "late work ($1): once it is gone the rerun finishes" || bad "late work $1 rerun (rc $RC): $OUT"
}
