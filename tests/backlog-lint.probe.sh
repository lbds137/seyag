#!/usr/bin/env bash
# Probe for plugins/seyag/bin/backlog-lint: CLI flags and exit codes, store discovery and walk-up,
# clean store pass, missing/empty/quoted/whitespace/body-only priority findings, quoted/casefolded
# and default_status status forms, frontmatter-less file skip, SYG_BACKLOG_PRIORITY_STATUSES knob,
# summary count, parity with plugins/seyag/hooks/backlog-priority-guard.sh, live repo store,
# --store=VAL with a leading -, store-root project config, custom default_status, missing tasks
# dir, and duplicate task ids (any status, case-insensitive, quoted ids, frontmatter-less skip),
# deferred-status tasks carrying priority high or urgent (SYG_BACKLOG_DEFERRED_STATUSES knob), and
# done-but-open tasks with all acceptance criteria checked (SYG_BACKLOG_DONE_OPEN_STATUSES knob).
# Usage: tests/backlog-lint.probe.sh   (from anywhere)
set -uo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
LINT="$REPO/plugins/seyag/bin/backlog-lint"
GUARD="$REPO/plugins/seyag/hooks/backlog-priority-guard.sh"
export PYTHONDONTWRITEBYTECODE=1

fail=0
ok() { echo "ok:   $1"; }
bad() { echo "FAIL: $1"; fail=1; }

if [ ! -f "$LINT" ]; then
  bad "backlog-lint missing: $LINT"
  exit 1
fi

t=$(mktemp -d)
trap 'rm -rf "$t"' EXIT
# Hermetic config: no user or project seyag config file and no inherited knob reach the lint.
mkdir -p "$t/xdg" "$t/home" "$t/noproj"
export XDG_CONFIG_HOME="$t/xdg" HOME="$t/home" CLAUDE_PROJECT_DIR="$t/noproj"
unset SYG_CONFIG
unset SYG_BACKLOG_PRIORITY_STATUSES
unset SYG_BACKLOG_DEFERRED_STATUSES
unset SYG_BACKLOG_DONE_OPEN_STATUSES
unset SYG_BACKLOG_NOTES_CHECK
unset SYG_BACKLOG_URGENT_MAX
unset SYG_BACKLOG_EXTRA_KEYS

make_store() {
  local dir=$1
  mkdir -p "$dir/backlog/tasks"
  cat >"$dir/backlog/config.yml" <<'EOF'
project: fixture-app
task_prefix: "task"
default_status: "To Do"
statuses:
  - To Do
  - In Progress
  - Done
  - Deferred
EOF
}

# 1. -h exits 0; unknown option exits 2; --store with no value exits 2.
out=$("$LINT" -h 2>&1); rc=$?
[ "$rc" = 0 ] && [[ $out == *Usage:* ]] \
  && ok "case 1a: -h exits 0 and prints usage" \
  || bad "case 1a: -h (rc=$rc out=$out)"

out=$("$LINT" --unknown-flag 2>&1 >/dev/null); rc=$?
[ "$rc" = 2 ] && [[ $out == *Usage:* ]] \
  && ok "case 1b: unknown option exits 2 with usage on stderr" \
  || bad "case 1b: unknown option (rc=$rc err=$out)"

out=$("$LINT" --store 2>&1 >/dev/null); rc=$?
[ "$rc" = 2 ] && [[ $out == *Usage:* ]] \
  && ok "case 1c: --store with no value exits 2 with usage on stderr" \
  || bad "case 1c: --store with no value (rc=$rc err=$out)"

out=$("$LINT" --store -h 2>&1 >/dev/null); rc=$?
[ "$rc" = 2 ] && [[ $out == *Usage:* ]] \
  && ok "case 1d: --store -h is a missing --store value (exit 2), not help" \
  || bad "case 1d: --store -h (rc=$rc err=$out)"

# 1e. --store=-foo refuses a value starting with - the way --store -foo does: a valid store
#     named -foo is linted at base (rc 0), refused with usage (exit 2) once fixed.
mkdir -p "$t/-foo" && make_store "$t/-foo"
out=$(cd "$t" && "$LINT" --store=-foo 2>&1 >/dev/null); rc=$?
[ "$rc" = 2 ] && [[ $out == *Usage:* ]] \
  && ok "case 1e: --store=-foo exits 2 with usage (a - value is refused like --store -foo)" \
  || bad "case 1e: --store=-foo (rc=$rc err=$out)"

# 2. No store (empty dir) -> exit 2, stderr names the dir.
mkdir -p "$t/empty"
out=$(cd "$t/empty" && "$LINT" 2>&1 >/dev/null); rc=$?
[ "$rc" = 2 ] && [[ $out == *"no backlog/config.yml at or above $t/empty"* ]] \
  && ok "case 2a: no store from empty cwd exits 2 and names the dir" \
  || bad "case 2a: no store cwd (rc=$rc err=$out)"

out=$("$LINT" --store "$t/empty" 2>&1 >/dev/null); rc=$?
[ "$rc" = 2 ] && [[ $out == *"no backlog/config.yml in --store $t/empty"* ]] \
  && ok "case 2b: --store on empty dir exits 2 and names the dir" \
  || bad "case 2b: --store empty dir (rc=$rc err=$out)"

# 3. Clean store (To Do + high, In Progress + low, Done without priority, Deferred without priority)
#    -> exit 0, empty stdout.
s3="$t/store-clean"
make_store "$s3"
cat >"$s3/backlog/tasks/task-1 - todo-high.md" <<'EOF'
---
id: TASK-1
title: To Do with high priority
status: To Do
priority: high
---
EOF
cat >"$s3/backlog/tasks/task-2 - inprog-low.md" <<'EOF'
---
id: TASK-2
title: In Progress with low priority
status: In Progress
priority: low
---
EOF
cat >"$s3/backlog/tasks/task-3 - done-noprio.md" <<'EOF'
---
id: TASK-3
title: Done without priority
status: Done
---
EOF
cat >"$s3/backlog/tasks/task-4 - deferred-noprio.md" <<'EOF'
---
id: TASK-4
title: Deferred without priority
status: Deferred
---
EOF

out=$("$LINT" --store "$s3" 2>&1); rc=$?
[ "$rc" = 0 ] && [ -z "$out" ] \
  && ok "case 3: clean store exits 0 with empty stdout" \
  || bad "case 3: clean store (rc=$rc out=$out)"

# 4. Each of these To Do files is a finding (exit 1, its name on stdout):
#    no priority key, priority: empty, priority: '', priority: "", priority:    (spaces only),
#    and a priority: high line that sits only in the body after the closing ---.
s4="$t/store-findings"
make_store "$s4"
cat >"$s4/backlog/tasks/task-1 - no-key.md" <<'EOF'
---
id: TASK-1
title: No priority key
status: To Do
---
EOF
cat >"$s4/backlog/tasks/task-2 - empty-val.md" <<'EOF'
---
id: TASK-2
title: Empty priority value
status: To Do
priority:
---
EOF
cat >"$s4/backlog/tasks/task-3 - single-quotes.md" <<'EOF'
---
id: TASK-3
title: Single-quoted empty priority
status: To Do
priority: ''
---
EOF
cat >"$s4/backlog/tasks/task-4 - double-quotes.md" <<'EOF'
---
id: TASK-4
title: Double-quoted empty priority
status: To Do
priority: ""
---
EOF
printf -- '---\nid: TASK-5\ntitle: Spaces only priority\nstatus: To Do\npriority:    \n---\n' \
  >"$s4/backlog/tasks/task-5 - spaces-only.md"
cat >"$s4/backlog/tasks/task-6 - body-only.md" <<'EOF'
---
id: TASK-6
title: Priority only in body
status: To Do
---
priority: high
EOF

out4=$("$LINT" --store "$s4"); rc4=$?
if [ "$rc4" = 1 ]; then
  ok "case 4: priority-less To Do store exits 1"
else
  bad "case 4: expected exit 1, got $rc4 ($out4)"
fi
for f in \
  "task-1 - no-key.md" \
  "task-2 - empty-val.md" \
  "task-3 - single-quotes.md" \
  "task-4 - double-quotes.md" \
  "task-5 - spaces-only.md" \
  "task-6 - body-only.md"; do
  if grep -qF "backlog-lint: backlog/tasks/$f: status \"To Do\" has no priority" <<<"$out4"; then
    ok "case 4: finding reported for $f"
  else
    bad "case 4: missing finding for $f in output: $out4"
  fi
done

# 4b. Nested indented priority key (e.g. under field_updated_at:) must not satisfy top-level
#     has_priority in either backlog-lint or backlog-priority-guard.sh.
s4b="$t/store-nested-priority"
make_store "$s4b"
cat >"$s4b/backlog/tasks/task-1 - nested-prio.md" <<'EOF'
---
id: TASK-1
title: Nested priority only
status: To Do
field_updated_at:
  priority: high
---
EOF
out4b=$(SYG_BACKLOG_EXTRA_KEYS=field_updated_at "$LINT" --store "$s4b" 2>&1); rc4b=$?
g4b_rc=0
if command -v jq >/dev/null 2>&1; then
  jq -nc --arg c 'backlog task edit 1 -s "To Do"' --arg w "$s4b" \
    '{tool_input: {command: $c}, cwd: $w}' \
    | env -u SYG_BACKLOG_PRIORITY_STATUSES SYG_TRACKING_SURFACE=backlog-md bash "$GUARD" >/dev/null 2>&1
  g4b_rc=$?
  [ "$rc4b" = 1 ] \
    && grep -qF 'backlog-lint: backlog/tasks/task-1 - nested-prio.md: status "To Do" has no priority' <<<"$out4b" \
    && ! grep -qF 'foreign frontmatter' <<<"$out4b" \
    && [ "$g4b_rc" = 2 ] \
    && ok "case 4b: nested indented priority key is flagged by both backlog-lint and backlog-priority-guard" \
    || bad "case 4b: nested indented priority key (lint_rc=$rc4b guard_rc=$g4b_rc out=$out4b)"
else
  bad "case 4b: jq missing, cannot check backlog-priority-guard parity"
fi

# 5. Status forms judged: status: 'In Progress', status: "to do" (case-insensitive),
#    and a file with no status: line (falls to default_status To Do) — each a finding without priority.
s5="$t/store-statuses"
make_store "$s5"
cat >"$s5/backlog/tasks/task-1 - single-inprog.md" <<'EOF'
---
id: TASK-1
title: Single-quoted In Progress
status: 'In Progress'
---
EOF
cat >"$s5/backlog/tasks/task-2 - double-todo-lower.md" <<'EOF'
---
id: TASK-2
title: Double-quoted lowercase to do
status: "to do"
---
EOF
cat >"$s5/backlog/tasks/task-3 - missing-status.md" <<'EOF'
---
id: TASK-3
title: Missing status falls back to default_status
---
EOF

out5=$("$LINT" --store "$s5"); rc5=$?
[ "$rc5" = 1 ] \
  && grep -qF 'backlog-lint: backlog/tasks/task-1 - single-inprog.md: status "In Progress" has no priority' <<<"$out5" \
  && grep -qF 'backlog-lint: backlog/tasks/task-2 - double-todo-lower.md: status "to do" has no priority' <<<"$out5" \
  && grep -qF 'backlog-lint: backlog/tasks/task-3 - missing-status.md: status "To Do" has no priority' <<<"$out5" \
  && ok "case 5: quoted, case-insensitive, and default_status forms are findings without priority" \
  || bad "case 5: status forms failed (rc=$rc5 out=$out5)"

# 6. A file with no frontmatter at all -> not a finding.
s6="$t/store-nofm"
make_store "$s6"
cat >"$s6/backlog/tasks/notes.md" <<'EOF'
# Just a markdown file with no YAML frontmatter
status: To Do
EOF
out6=$("$LINT" --store "$s6" 2>&1); rc6=$?
[ "$rc6" = 0 ] && [ -z "$out6" ] \
  && ok "case 6: file with no frontmatter is not a finding" \
  || bad "case 6: no frontmatter (rc=$rc6 out=$out6)"

# 7. SYG_BACKLOG_PRIORITY_STATUSES=Deferred: a Deferred file without priority is a finding and a
#    To Do file without priority is not.
s7="$t/store-env"
make_store "$s7"
cat >"$s7/backlog/tasks/task-1 - deferred-noprio.md" <<'EOF'
---
id: TASK-1
title: Deferred without priority
status: Deferred
---
EOF
cat >"$s7/backlog/tasks/task-2 - todo-noprio.md" <<'EOF'
---
id: TASK-2
title: To Do without priority
status: To Do
---
EOF
out7=$(SYG_BACKLOG_PRIORITY_STATUSES=Deferred "$LINT" --store "$s7"); rc7=$?
[ "$rc7" = 1 ] \
  && grep -qF 'backlog-lint: backlog/tasks/task-1 - deferred-noprio.md: status "Deferred" has no priority' <<<"$out7" \
  && ! grep -qF 'task-2 - todo-noprio.md' <<<"$out7" \
  && ok "case 7: SYG_BACKLOG_PRIORITY_STATUSES=Deferred flags Deferred and skips To Do" \
  || bad "case 7: custom required statuses (rc=$rc7 out=$out7)"

# 7b. The same knob from a project config file (.claude/seyag.toml under CLAUDE_PROJECT_DIR), as
#     hooks/run.sh hands it to the guard; and the environment wins over the file.
mkdir -p "$t/proj7/.claude"
printf 'syg_backlog_priority_statuses = "Deferred"\n' >"$t/proj7/.claude/seyag.toml"
out7b=$(CLAUDE_PROJECT_DIR="$t/proj7" "$LINT" --store "$s7"); rc7b=$?
[ "$rc7b" = 1 ] \
  && grep -qF 'task-1 - deferred-noprio.md' <<<"$out7b" \
  && ! grep -qF 'task-2 - todo-noprio.md' <<<"$out7b" \
  && ok "case 7b: knob from project .claude/seyag.toml flags Deferred and skips To Do" \
  || bad "case 7b: config-file knob (rc=$rc7b out=$out7b)"
out7c=$(CLAUDE_PROJECT_DIR="$t/proj7" SYG_BACKLOG_PRIORITY_STATUSES="To Do" "$LINT" --store "$s7"); rc7c=$?
[ "$rc7c" = 1 ] \
  && grep -qF 'task-2 - todo-noprio.md' <<<"$out7c" \
  && ! grep -qF 'task-1 - deferred-noprio.md' <<<"$out7c" \
  && ok "case 7c: environment knob wins over the config file" \
  || bad "case 7c: env over config (rc=$rc7c out=$out7c)"

# 7d. Project config read from the store when CLAUDE_PROJECT_DIR is unset: the store's own
#     .claude/seyag.toml sets the knob, linted from a cwd with no project config (red at base:
#     the cwd is consulted, so the default To Do set applies).
s7d="$t/store-env-root"
make_store "$s7d"
cp "$s7/backlog/tasks/task-1 - deferred-noprio.md" "$s7/backlog/tasks/task-2 - todo-noprio.md" "$s7d/backlog/tasks/"
mkdir -p "$s7d/.claude"
printf 'syg_backlog_priority_statuses = "Deferred"\n' >"$s7d/.claude/seyag.toml"
out7d=$(cd "$t/empty" && env -u CLAUDE_PROJECT_DIR "$LINT" --store "$s7d"); rc7d=$?
[ "$rc7d" = 1 ] \
  && grep -qF 'task-1 - deferred-noprio.md' <<<"$out7d" \
  && ! grep -qF 'task-2 - todo-noprio.md' <<<"$out7d" \
  && ok "case 7d: project config is read from the store root when CLAUDE_PROJECT_DIR is unset" \
  || bad "case 7d: store-root config (rc=$rc7d out=$out7d)"

# 8. Walk-up: run from <store>/backlog/tasks with no --store -> finds the store.
out8=$(cd "$s3/backlog/tasks" && "$LINT" 2>&1); rc8=$?
[ "$rc8" = 0 ] && [ -z "$out8" ] \
  && ok "case 8a: walk-up from clean <store>/backlog/tasks exits 0" \
  || bad "case 8a: walk-up clean (rc=$rc8 out=$out8)"

out8b=$(cd "$s5/backlog/tasks" && "$LINT"); rc8b=$?
[ "$rc8b" = 1 ] && grep -qF 'backlog-lint: 3 task file(s) need a priority:' <<<"$out8b" \
  && ok "case 8b: walk-up from dirty <store>/backlog/tasks finds the store and reports findings" \
  || bad "case 8b: walk-up dirty (rc=$rc8b out=$out8b)"

# 9. Final summary line count N matches the number of finding lines.
finding_lines4=$(grep -c '^backlog-lint: backlog/tasks/' <<<"$out4")
finding_lines5=$(grep -c '^backlog-lint: backlog/tasks/' <<<"$out5")
[ "$finding_lines4" = 6 ] \
  && grep -qF "backlog-lint: 6 task file(s) need a priority: backlog task edit <ID> --priority high|medium|low (or another priority backlog/config.yml lists)" <<<"$out4" \
  && [ "$finding_lines5" = 3 ] \
  && grep -qF "backlog-lint: 3 task file(s) need a priority: backlog task edit <ID> --priority high|medium|low (or another priority backlog/config.yml lists)" <<<"$out5" \
  && ok "case 9: final summary line count N matches the number of finding lines (6 and 3)" \
  || bad "case 9: summary count mismatch (c4=$finding_lines4 c5=$finding_lines5)"

# 10. Parity with the guard: for every fixture file from cases 3-5 (in one store with distinct N,
#     ids renumbered to TASK-N so the store has no duplicate ids, with status: To Do where needed
#     so every file is in a required status), run
#     plugins/seyag/hooks/backlog-priority-guard.sh with SYG_TRACKING_SURFACE=backlog-md and
#     stdin {"tool_input":{"command":"backlog task edit <N> -s \"To Do\""},"cwd":"<store>"}
#     and assert: guard exit 2 <=> lint lists that file.
if ! command -v jq >/dev/null 2>&1 || ! command -v python3 >/dev/null 2>&1; then
  ok "skipped: case 10 parity with guard (jq or python3 missing)"
else
  sp="$t/store-parity"
  make_store "$sp"
  idx=0
  for src in \
    "$s3/backlog/tasks/task-1 - todo-high.md" \
    "$s3/backlog/tasks/task-2 - inprog-low.md" \
    "$s3/backlog/tasks/task-3 - done-noprio.md" \
    "$s3/backlog/tasks/task-4 - deferred-noprio.md" \
    "$s4/backlog/tasks/task-1 - no-key.md" \
    "$s4/backlog/tasks/task-2 - empty-val.md" \
    "$s4/backlog/tasks/task-3 - single-quotes.md" \
    "$s4/backlog/tasks/task-4 - double-quotes.md" \
    "$s4/backlog/tasks/task-5 - spaces-only.md" \
    "$s4/backlog/tasks/task-6 - body-only.md" \
    "$s5/backlog/tasks/task-1 - single-inprog.md" \
    "$s5/backlog/tasks/task-2 - double-todo-lower.md" \
    "$s5/backlog/tasks/task-3 - missing-status.md"; do
    idx=$((idx + 1))
    dst="$sp/backlog/tasks/task-$idx - x.md"
    sed -e "s/^id: .*/id: TASK-$idx/" -e 's/^status: Done$/status: To Do/; s/^status: Deferred$/status: To Do/' "$src" >"$dst"
  done
  lint_out=$("$LINT" --store "$sp")
  parity_bad=0
  for n in $(seq 1 "$idx"); do
    fname="task-$n - x.md"
    if grep -qF "backlog-lint: backlog/tasks/$fname:" <<<"$lint_out"; then
      in_lint=1
    else
      in_lint=0
    fi
    jq -nc --arg c "backlog task edit $n -s \"To Do\"" --arg w "$sp" \
      '{tool_input: {command: $c}, cwd: $w}' \
      | env -u SYG_BACKLOG_PRIORITY_STATUSES SYG_TRACKING_SURFACE=backlog-md bash "$GUARD" >/dev/null 2>&1
    g_rc=${PIPESTATUS[1]}
    if [ "$g_rc" = 2 ]; then
      in_guard=1
    elif [ "$g_rc" = 0 ]; then
      in_guard=0
    else
      bad "case 10: unexpected guard rc=$g_rc on task-$n"
      parity_bad=1
      continue
    fi
    if [ "$in_lint" != "$in_guard" ]; then
      bad "case 10: parity mismatch on $fname (lint=$in_lint guard_rc=$g_rc)"
      parity_bad=1
    fi
  done
  [ "$parity_bad" = 0 ] \
    && ok "case 10: guard exit 2 <=> lint lists file across all $idx fixture files from cases 3-5"
fi

# 11. This repo's own store passes: backlog-lint --store "$REPO" exits 0.
out11=$("$LINT" --store "$REPO" 2>&1); rc11=$?
[ "$rc11" = 0 ] && [ -z "$out11" ] \
  && ok "case 11: repo store passes backlog-lint --store \"\$REPO\" (exit 0)" \
  || bad "case 11: repo store failed (rc=$rc11 out=$out11)"

# 12. An unreadable task file (a directory named *.md) is a finding with its own summary line,
#     not counted as needing a priority.
s12="$t/store-unreadable"
make_store "$s12"
mkdir "$s12/backlog/tasks/task-1 - dir.md"
out12=$("$LINT" --store "$s12"); rc12=$?
[ "$rc12" = 1 ] \
  && grep -qF 'backlog-lint: backlog/tasks/task-1 - dir.md: cannot read' <<<"$out12" \
  && grep -qxF 'backlog-lint: 1 task file(s) could not be read' <<<"$out12" \
  && ! grep -qF 'need a priority' <<<"$out12" \
  && ok "case 12: unreadable file reported with its own summary, no priority advice" \
  || bad "case 12: unreadable file (rc=$rc12 out=$out12)"

# 13. backlog/config.yml present but no backlog/tasks directory -> exit 2, stderr says cannot read.
s13="$t/store-notasks"
mkdir -p "$s13/backlog" && printf 'default_status: "To Do"\n' >"$s13/backlog/config.yml"
err13=$("$LINT" --store "$s13" 2>&1 >/dev/null); rc13=$?
[ "$rc13" = 2 ] && [[ $err13 == *"cannot read"* ]] \
  && ok "case 13: missing backlog/tasks exits 2 with cannot read on stderr" \
  || bad "case 13: missing tasks dir (rc=$rc13 err=$err13)"

# 14. Custom default_status: Backlog (in statuses): a status-less file without priority is not a
#     finding (Backlog is not a required status); a status: To Do file without priority is (control).
s14="$t/store-custom-default"
mkdir -p "$s14/backlog/tasks"
cat >"$s14/backlog/config.yml" <<'EOF'
project: fixture-app
default_status: "Backlog"
statuses:
  - Backlog
  - To Do
EOF
cat >"$s14/backlog/tasks/task-1 - statusless.md" <<'EOF'
---
id: TASK-1
title: No status line, falls back to Backlog
---
EOF
cat >"$s14/backlog/tasks/task-2 - todo-control.md" <<'EOF'
---
id: TASK-2
title: To Do control without priority
status: To Do
---
EOF
out14=$("$LINT" --store "$s14"); rc14=$?
[ "$rc14" = 1 ] \
  && grep -qF 'task-2 - todo-control.md' <<<"$out14" \
  && ! grep -qF 'task-1 - statusless.md' <<<"$out14" \
  && ok "case 14: custom default_status Backlog is not required; To Do control is a finding" \
  || bad "case 14: custom default_status (rc=$rc14 out=$out14)"

# 15a. Two task files share id TASK-7 (all Done, so no priority finding): exit 1, the duplicate line
#      names both files in sorted order, TASK-8 (distinct) is not named, no priority advice.
s15a="$t/store-dup-done"
make_store "$s15a"
for f in "task-7 - a.md:TASK-7:A" "task-7 - b.md:TASK-7:B" "task-8 - c.md:TASK-8:C"; do
  name=${f%%:*}; rest=${f#*:}; id=${rest%%:*}; title=${rest#*:}
  printf -- '---\nid: %s\ntitle: %s\nstatus: Done\n---\n' "$id" "$title" >"$s15a/backlog/tasks/$name"
done
out15a=$("$LINT" --store "$s15a"); rc15a=$?
[ "$rc15a" = 1 ] \
  && grep -qxF 'backlog-lint: duplicate id TASK-7: backlog/tasks/task-7 - a.md, backlog/tasks/task-7 - b.md' <<<"$out15a" \
  && grep -q '^backlog-lint: 1 id(s) carried by more than one task file: ' <<<"$out15a" \
  && ! grep -qF 'TASK-8' <<<"$out15a" \
  && ! grep -qF 'need a priority' <<<"$out15a" \
  && ok "case 15a: duplicate id on Done files is refused, both files named, no priority advice" \
  || bad "case 15a: duplicate id on Done files (rc=$rc15a out=$out15a)"

# 15b. Positive control (two lanes filing the same next id): two To Do files with priorities share
#      TASK-282, one with a quoted id: exit 1, both file names on the duplicate line.
s15b="$t/store-dup-todo"
make_store "$s15b"
cat >"$s15b/backlog/tasks/task-282 - security-sweep-x.md" <<'EOF'
---
id: TASK-282
title: Security sweep
status: To Do
priority: high
---
EOF
cat >"$s15b/backlog/tasks/task-282 - claude-usage-y.md" <<'EOF'
---
id: 'TASK-282'
title: Claude usage
status: To Do
priority: medium
---
EOF
out15b=$("$LINT" --store "$s15b"); rc15b=$?
[ "$rc15b" = 1 ] \
  && grep -qF 'backlog-lint: duplicate id TASK-282: backlog/tasks/task-282 - claude-usage-y.md, backlog/tasks/task-282 - security-sweep-x.md' <<<"$out15b" \
  && ok "case 15b: two To Do files with priorities sharing TASK-282 (one quoted) are refused" \
  || bad "case 15b: To Do duplicate (rc=$rc15b out=$out15b)"

# 15c. Ids compare case-insensitively (task-9 vs TASK-9); a frontmatter-less file whose body says
#      id: TASK-9 is not a carrier and is not named.
s15c="$t/store-dup-case"
make_store "$s15c"
printf -- '---\nid: task-9\ntitle: Lower\nstatus: Done\n---\n' >"$s15c/backlog/tasks/task-9 - lower.md"
printf -- '---\nid: TASK-9\ntitle: Upper\nstatus: Done\n---\n' >"$s15c/backlog/tasks/task-9 - upper.md"
printf -- 'Notes, not a task.\nid: TASK-9\n' >"$s15c/backlog/tasks/task-9 - notes.md"
out15c=$("$LINT" --store "$s15c"); rc15c=$?
[ "$rc15c" = 1 ] \
  && grep -qF 'backlog-lint: duplicate id task-9: backlog/tasks/task-9 - lower.md, backlog/tasks/task-9 - upper.md' <<<"$out15c" \
  && ! grep -qF 'task-9 - notes.md' <<<"$out15c" \
  && ok "case 15c: ids compare case-insensitively; frontmatter-less file is not a carrier" \
  || bad "case 15c: case-insensitive duplicate (rc=$rc15c out=$out15c)"

# 15d. Distinct ids pass: TASK-1, TASK-2, TASK-10 (Done) -> exit 0, empty stdout.
s15d="$t/store-dup-none"
make_store "$s15d"
for n in 1 2 10; do
  printf -- '---\nid: TASK-%s\ntitle: Distinct %s\nstatus: Done\n---\n' "$n" "$n" >"$s15d/backlog/tasks/task-$n - d.md"
done
out15d=$("$LINT" --store "$s15d" 2>&1); rc15d=$?
[ "$rc15d" = 0 ] && [ -z "$out15d" ] \
  && ok "case 15d: distinct ids pass (exit 0, empty stdout)" \
  || bad "case 15d: distinct ids (rc=$rc15d out=$out15d)"

# 16a. Deferred + high is a finding: exit 1, the finding line names the file with its actual
#      status spelling, and the summary line counts 1.
s16="$t/store-deferred-high"
make_store "$s16"
cat >"$s16/backlog/tasks/task-1 - deferred-high.md" <<'EOF'
---
id: TASK-1
title: Deferred with high priority
status: Deferred
priority: high
---
EOF
out16=$("$LINT" --store "$s16"); rc16=$?
[ "$rc16" = 1 ] \
  && grep -qF 'backlog-lint: backlog/tasks/task-1 - deferred-high.md: status "Deferred" must not carry priority "high"' <<<"$out16" \
  && grep -qF 'backlog-lint: 1 task file(s) deferred with priority high' <<<"$out16" \
  && ok "case 16a: Deferred + high exits 1 with its own finding and summary count" \
  || bad "case 16a: deferred-high (rc=$rc16 out=$out16)"

# 16b. Deferred + medium and Deferred + low are clean.
s16b="$t/store-deferred-lowprio"
make_store "$s16b"
cat >"$s16b/backlog/tasks/task-1 - deferred-medium.md" <<'EOF'
---
id: TASK-1
title: Deferred with medium priority
status: Deferred
priority: medium
---
EOF
cat >"$s16b/backlog/tasks/task-2 - deferred-low.md" <<'EOF'
---
id: TASK-2
title: Deferred with low priority
status: Deferred
priority: low
---
EOF
out16b=$("$LINT" --store "$s16b" 2>&1); rc16b=$?
[ "$rc16b" = 0 ] && [ -z "$out16b" ] \
  && ok "case 16b: Deferred + medium and Deferred + low exit 0 with empty stdout" \
  || bad "case 16b: deferred medium/low (rc=$rc16b out=$out16b)"

# 16b2. The wait fields the backlog-md skill documents are clean: trigger: on a Deferred task,
#       blocked_on: on an open one. blocked_on: entry shapes are validated (see case 22);
#       trigger: stays unchecked.
s16w="$t/store-wait-fields"
make_store "$s16w"
cat >"$s16w/backlog/tasks/task-1 - deferred-wait.md" <<'EOF'
---
id: TASK-1
title: Deferred until the owner answers
status: Deferred
priority: medium
trigger: 'owner:pick the export format'
---
EOF
n=2
for w in 'event:the vendor ships the fix' 'after:2026-03-15' 'task:example-app:TASK-12 done'; do
  n=$((n + 1))
  printf -- "---\nid: TASK-%s\ntitle: Deferred wait %s\nstatus: Deferred\npriority: low\ntrigger: '%s'\n---\n" "$n" "$n" "$w" \
    >"$s16w/backlog/tasks/task-$n - deferred-wait-$n.md"
done
cat >"$s16w/backlog/tasks/task-2 - open-wait.md" <<'EOF'
---
id: TASK-2
title: Open and waiting
status: To Do
priority: medium
blocked_on:
  - owner:"pick the export format"
  - event:"the vendor ships the fix"
  - example-app:TASK-12
---
EOF
out16w=$("$LINT" --store "$s16w" 2>&1); rc16w=$?
[ "$rc16w" = 0 ] && [ -z "$out16w" ] \
  && ok "case 16b2: trigger: and blocked_on: wait entries exit 0 with empty stdout" \
  || bad "case 16b2: wait fields (rc=$rc16w out=$out16w)"

# 16c. SYG_BACKLOG_DEFERRED_STATUSES="someday" replaces the default set: a status: Someday +
#      high file fires (named with its actual spelling) while a status: Deferred + high file
#      in the same store is clean.
s16c="$t/store-deferred-knob"
make_store "$s16c"
cat >"$s16c/backlog/tasks/task-1 - someday-high.md" <<'EOF'
---
id: TASK-1
title: Someday with high priority
status: Someday
priority: high
---
EOF
cat >"$s16c/backlog/tasks/task-2 - deferred-high.md" <<'EOF'
---
id: TASK-2
title: Deferred with high priority
status: Deferred
priority: high
---
EOF
out16c=$(SYG_BACKLOG_DEFERRED_STATUSES="someday" "$LINT" --store "$s16c"); rc16c=$?
[ "$rc16c" = 1 ] \
  && grep -qF 'backlog-lint: backlog/tasks/task-1 - someday-high.md: status "Someday" must not carry priority "high"' <<<"$out16c" \
  && ! grep -qF 'task-2 - deferred-high.md' <<<"$out16c" \
  && ok "case 16c: the knob replaces the default set (Someday fires, Deferred is clean)" \
  || bad "case 16c: custom deferred statuses (rc=$rc16c out=$out16c)"

# 16c2. The same knob with urgent: a Someday + urgent task fires the deferred finding; the open-urgent
#       cap (case 19) does not count it, since Someday is not in the scheduled set.
s16c2="$t/store-deferred-urgent-knob"
make_store "$s16c2"
cat >"$s16c2/backlog/tasks/task-1 - someday-urgent.md" <<'EOF'
---
id: TASK-1
title: Someday with urgent priority
status: Someday
priority: urgent
---
EOF
out16c2=$(SYG_BACKLOG_DEFERRED_STATUSES="someday" "$LINT" --store "$s16c2" 2>&1); rc16c2=$?
[ "$rc16c2" = 1 ] \
  && grep -qF 'backlog-lint: backlog/tasks/task-1 - someday-urgent.md: status "Someday" must not carry priority "urgent"' <<<"$out16c2" \
  && ! grep -qF 'urgent and open' <<<"$out16c2" \
  && ok "case 16c2: a Someday task with priority urgent under the deferred knob gives the deferred finding" \
  || bad "case 16c2: deferred urgent under the knob (rc=$rc16c2 out=$out16c2)"

# 16d. A lowercase deferred status spelling fires (case-insensitive), named with its own spelling.
s16d="$t/store-deferred-lower"
make_store "$s16d"
cat >"$s16d/backlog/tasks/task-1 - lower-deferred-high.md" <<'EOF'
---
id: TASK-1
title: Lowercase deferred with high priority
status: deferred
priority: high
---
EOF
out16d=$("$LINT" --store "$s16d"); rc16d=$?
[ "$rc16d" = 1 ] \
  && grep -qF 'backlog-lint: backlog/tasks/task-1 - lower-deferred-high.md: status "deferred" must not carry priority "high"' <<<"$out16d" \
  && ok "case 16d: lowercase deferred status spelling is a finding" \
  || bad "case 16d: lowercase deferred (rc=$rc16d out=$out16d)"

# 16e. A quoted priority value "high" fires (quotes stripped).
s16e="$t/store-deferred-quoted"
make_store "$s16e"
cat >"$s16e/backlog/tasks/task-1 - quoted-high.md" <<'EOF'
---
id: TASK-1
title: Quoted high priority
status: Deferred
priority: "high"
---
EOF
out16e=$("$LINT" --store "$s16e"); rc16e=$?
[ "$rc16e" = 1 ] \
  && grep -qF 'backlog-lint: backlog/tasks/task-1 - quoted-high.md: status "Deferred" must not carry priority "high"' <<<"$out16e" \
  && ok "case 16e: quoted priority \"high\" on a Deferred task is a finding" \
  || bad "case 16e: quoted priority (rc=$rc16e out=$out16e)"

# 16f. Deferred + urgent is a finding, unquoted and quoted (case-insensitive): exit 1, one
#      finding per file naming the value in lower case, and the summary counts 2.
s16f="$t/store-deferred-urgent"
make_store "$s16f"
cat >"$s16f/backlog/tasks/task-1 - deferred-urgent.md" <<'EOF'
---
id: TASK-1
title: Deferred with urgent priority
status: Deferred
priority: urgent
---
EOF
cat >"$s16f/backlog/tasks/task-2 - deferred-quoted-urgent.md" <<'EOF'
---
id: TASK-2
title: Deferred with quoted Urgent priority
status: Deferred
priority: "Urgent"
---
EOF
out16f=$("$LINT" --store "$s16f"); rc16f=$?
[ "$rc16f" = 1 ] \
  && grep -qF 'backlog-lint: backlog/tasks/task-1 - deferred-urgent.md: status "Deferred" must not carry priority "urgent"' <<<"$out16f" \
  && grep -qF 'backlog-lint: backlog/tasks/task-2 - deferred-quoted-urgent.md: status "Deferred" must not carry priority "urgent"' <<<"$out16f" \
  && grep -qF 'backlog-lint: 2 task file(s) deferred with priority high or urgent' <<<"$out16f" \
  && ok "case 16f: Deferred + urgent (unquoted and quoted) exits 1 with one finding per file and summary count 2" \
  || bad "case 16f: deferred urgent (rc=$rc16f out=$out16f)"

# 16g. To Do + urgent is clean: urgent is a valid priority on a task that is not deferred.
s16g="$t/store-todo-urgent"
make_store "$s16g"
cat >"$s16g/backlog/tasks/task-1 - todo-urgent.md" <<'EOF'
---
id: TASK-1
title: To Do with urgent priority
status: To Do
priority: urgent
---
EOF
out16g=$("$LINT" --store "$s16g"); rc16g=$?
[ "$rc16g" = 0 ] && [ -z "$out16g" ] \
  && ok "case 16g: To Do + urgent exits 0 with empty stdout" \
  || bad "case 16g: todo urgent (rc=$rc16g out=$out16g)"

# 16h. A capitalised `priority: High`, and a status-less file in a store whose
#      default_status is Deferred: both are findings, and the value prints in lower case.
s16h="$t/store-deferred-default"
make_store "$s16h"
printf 'default_status: "Deferred"\n' >"$s16h/backlog/config.yml"
cat >"$s16h/backlog/tasks/task-1 - cased-high.md" <<'EOF'
---
id: TASK-1
title: Deferred with capitalised High
status: Deferred
priority: High
---
EOF
cat >"$s16h/backlog/tasks/task-2 - no-status.md" <<'EOF'
---
id: TASK-2
title: No status line, so the default status applies
priority: high
---
EOF
out16h=$("$LINT" --store "$s16h"); rc16h=$?
[ "$rc16h" = 1 ] \
  && grep -qF 'task-1 - cased-high.md: status "Deferred" must not carry priority "high"' <<<"$out16h" \
  && grep -qF 'task-2 - no-status.md: status "Deferred" must not carry priority "high"' <<<"$out16h" \
  && ok "case 16h: priority High and a default_status of Deferred are findings" \
  || bad "case 16h: cased value and default status (rc=$rc16h out=$out16h)"

# 17a. In Progress task with 2 checked ACs -> exit 1, exact finding and summary.
s17a="$t/store-done-open"
make_store "$s17a"
cat >"$s17a/backlog/tasks/task-1 - done-open.md" <<'EOF'
---
id: TASK-1
title: Done but still In Progress
status: In Progress
priority: medium
---

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] First criterion
- [x] Second criterion
<!-- AC:END -->
EOF
out17a=$("$LINT" --store "$s17a"); rc17a=$?
[ "$rc17a" = 1 ] \
  && grep -qxF 'backlog-lint: backlog/tasks/task-1 - done-open.md: TASK-1: every acceptance criterion is checked but status is In Progress: set it Done or add the open criterion.' <<<"$out17a" \
  && grep -qxF 'backlog-lint: 1 task file(s) have every acceptance criterion checked while still open: backlog task edit <ID> -s Done (or add the open criterion)' <<<"$out17a" \
  && ok "case 17a: In Progress with all ACs checked exits 1 with exact done-but-open message and summary" \
  || bad "case 17a: done-open (rc=$rc17a out=$out17a)"

# 17b. In Progress task with 1 checked + 1 open AC, plus In Progress task with no ACs -> exit 0, empty stdout.
s17b="$t/store-done-open-clean"
make_store "$s17b"
cat >"$s17b/backlog/tasks/task-1 - open-ac.md" <<'EOF'
---
id: TASK-1
title: Still has open AC
status: In Progress
priority: medium
---

<!-- AC:BEGIN -->
- [x] Done item
- [ ] Open item
<!-- AC:END -->
EOF
cat >"$s17b/backlog/tasks/task-2 - no-ac.md" <<'EOF'
---
id: TASK-2
title: No ACs at all
status: In Progress
priority: medium
---

Body without acceptance criteria.
EOF
out17b=$("$LINT" --store "$s17b" 2>&1); rc17b=$?
[ "$rc17b" = 0 ] && [ -z "$out17b" ] \
  && ok "case 17b: In Progress with open AC or no AC exits 0 with empty stdout" \
  || bad "case 17b: open/no AC (rc=$rc17b out=$out17b)"

# 17c. Done task with all ACs checked and To Do task with all ACs checked -> exit 0 under defaults.
s17c="$t/store-done-open-defaults"
make_store "$s17c"
cat >"$s17c/backlog/tasks/task-1 - done-checked.md" <<'EOF'
---
id: TASK-1
title: Done with checked ACs
status: Done
---

<!-- AC:BEGIN -->
- [x] Finished
<!-- AC:END -->
EOF
cat >"$s17c/backlog/tasks/task-2 - todo-checked.md" <<'EOF'
---
id: TASK-2
title: To Do with checked ACs
status: To Do
priority: medium
---

<!-- AC:BEGIN -->
- [x] Pre-checked
<!-- AC:END -->
EOF
out17c=$("$LINT" --store "$s17c" 2>&1); rc17c=$?
[ "$rc17c" = 0 ] && [ -z "$out17c" ] \
  && ok "case 17c: Done and To Do with all ACs checked pass under default statuses" \
  || bad "case 17c: default statuses (rc=$rc17c out=$out17c)"

# 17d. SYG_BACKLOG_DONE_OPEN_STATUSES="To Do,In Progress" -> To Do fires, Done stays clean.
out17d=$(SYG_BACKLOG_DONE_OPEN_STATUSES="To Do,In Progress" "$LINT" --store "$s17c"); rc17d=$?
[ "$rc17d" = 1 ] \
  && grep -qF 'backlog-lint: backlog/tasks/task-2 - todo-checked.md: TASK-2: every acceptance criterion is checked but status is To Do:' <<<"$out17d" \
  && ! grep -qF 'task-1 - done-checked.md' <<<"$out17d" \
  && ok "case 17d: SYG_BACKLOG_DONE_OPEN_STATUSES widens check to To Do while Done stays clean" \
  || bad "case 17d: widened statuses (rc=$rc17d out=$out17d)"

# 17e. SYG_BACKLOG_DONE_OPEN_STATUSES=off disables the done-but-open check (even for a literal status: Off task).
s17e="$t/store-done-open-off"
make_store "$s17e"
cp "$s17a/backlog/tasks/task-1 - done-open.md" "$s17e/backlog/tasks/"
printf -- '---\nid: TASK-2\ntitle: Literal Off status\nstatus: Off\npriority: medium\n---\n\n<!-- AC:BEGIN -->\n- [x] Done\n<!-- AC:END -->\n' >"$s17e/backlog/tasks/task-2 - literal-off.md"
out17e=$(SYG_BACKLOG_DONE_OPEN_STATUSES=off "$LINT" --store "$s17e" 2>&1); rc17e=$?
[ "$rc17e" = 0 ] && [ -z "$out17e" ] \
  && ok "case 17e: SYG_BACKLOG_DONE_OPEN_STATUSES=off disables the done-but-open check" \
  || bad "case 17e: opt-out off (rc=$rc17e out=$out17e)"

# 17f. Uppercase [X] inside AC:BEGIN/AC:END fires; checkboxes outside or in unclosed AC:BEGIN are ignored.
s17f_hit="$t/store-ac-upper"
make_store "$s17f_hit"
cat >"$s17f_hit/backlog/tasks/task-1 - upper-x.md" <<'EOF'
---
id: TASK-1
title: Uppercase X
status: In Progress
priority: medium
---

<!-- AC:BEGIN -->
- [X] Checked with uppercase X
<!-- AC:END -->
EOF
out17f_hit=$("$LINT" --store "$s17f_hit"); rc17f_hit=$?

s17f_ign="$t/store-ac-ignored"
make_store "$s17f_ign"
cat >"$s17f_ign/backlog/tasks/task-1 - outside-block.md" <<'EOF'
---
id: TASK-1
title: Checkbox outside AC block
status: In Progress
priority: medium
---

- [x] Stray body checkbox
EOF
cat >"$s17f_ign/backlog/tasks/task-2 - unclosed-block.md" <<'EOF'
---
id: TASK-2
title: Unclosed AC block
status: In Progress
priority: medium
---

<!-- AC:BEGIN -->
- [x] Never closed
EOF
out17f_ign=$("$LINT" --store "$s17f_ign" 2>&1); rc17f_ign=$?
[ "$rc17f_hit" = 1 ] \
  && grep -qF 'task-1 - upper-x.md: TASK-1: every acceptance criterion is checked' <<<"$out17f_hit" \
  && [ "$rc17f_ign" = 0 ] && [ -z "$out17f_ign" ] \
  && ok "case 17f: uppercase [X] fires; checkboxes outside AC block or in unclosed AC:BEGIN are ignored" \
  || bad "case 17f: AC block boundaries (hit=$rc17f_hit/$out17f_hit ign=$rc17f_ign/$out17f_ign)"

# 17g. Project config syg_backlog_done_open_statuses = "Review" flags Review and skips In Progress; env overrides it.
s17g="$t/store-done-open-cfg"
make_store "$s17g"
cat >"$s17g/backlog/tasks/task-1 - review.md" <<'EOF'
---
id: TASK-1
title: In Review with checked ACs
status: Review
priority: medium
---

<!-- AC:BEGIN -->
- [x] Reviewed
<!-- AC:END -->
EOF
cat >"$s17g/backlog/tasks/task-2 - inprog.md" <<'EOF'
---
id: TASK-2
title: In Progress with checked ACs
status: In Progress
priority: medium
---

<!-- AC:BEGIN -->
- [x] Implemented
<!-- AC:END -->
EOF
mkdir -p "$t/proj17g/.claude"
printf 'syg_backlog_done_open_statuses = "Review"\n' >"$t/proj17g/.claude/seyag.toml"
out17g_cfg=$(CLAUDE_PROJECT_DIR="$t/proj17g" "$LINT" --store "$s17g"); rc17g_cfg=$?
out17g_env=$(CLAUDE_PROJECT_DIR="$t/proj17g" SYG_BACKLOG_DONE_OPEN_STATUSES="In Progress" "$LINT" --store "$s17g"); rc17g_env=$?
[ "$rc17g_cfg" = 1 ] \
  && grep -qF 'task-1 - review.md' <<<"$out17g_cfg" \
  && ! grep -qF 'task-2 - inprog.md' <<<"$out17g_cfg" \
  && [ "$rc17g_env" = 1 ] \
  && grep -qF 'task-2 - inprog.md' <<<"$out17g_env" \
  && ! grep -qF 'task-1 - review.md' <<<"$out17g_env" \
  && ok "case 17g: project config syg_backlog_done_open_statuses propagates and env overrides it" \
  || bad "case 17g: config propagation (cfg=$rc17g_cfg/$out17g_cfg env=$rc17g_env/$out17g_env)"

# 17h. Paired quotes strip cleanly ("In Progress" fires); unpaired leading quote ("In Progress) does not match.
s17h_paired="$t/store-paired-quote"
make_store "$s17h_paired"
cat >"$s17h_paired/backlog/tasks/task-1 - paired.md" <<'EOF'
---
id: TASK-1
title: Paired quotes status
status: "In Progress"
priority: medium
---

<!-- AC:BEGIN -->
- [x] Done
<!-- AC:END -->
EOF
out17h_paired=$("$LINT" --store "$s17h_paired"); rc17h_paired=$?

s17h_unpaired="$t/store-unpaired-quote"
make_store "$s17h_unpaired"
printf -- '---\nid: TASK-1\ntitle: Unpaired leading quote status\nstatus: \042In Progress\npriority: medium\n---\n\n<!-- AC:BEGIN -->\n- [x] Done\n<!-- AC:END -->\n' >"$s17h_unpaired/backlog/tasks/task-1 - unpaired.md"
out17h_unpaired=$("$LINT" --store "$s17h_unpaired" 2>&1); rc17h_unpaired=$?
[ "$rc17h_paired" = 1 ] \
  && grep -qF 'task-1 - paired.md: TASK-1: every acceptance criterion is checked' <<<"$out17h_paired" \
  && [ "$rc17h_unpaired" = 0 ] && [ -z "$out17h_unpaired" ] \
  && ok "case 17h: paired quotes strip cleanly while unpaired leading quote is not stripped" \
  || bad "case 17h: quote stripping (paired=$rc17h_paired/$out17h_paired unpaired=$rc17h_unpaired/$out17h_unpaired)"

# 18. A task folded into another: status Merged plus merged_into:, checked when the store's
#     statuses list declares Merged.
merged_store() { # merged_store <dir> block|inline|without|nolist
  local dir=$1 form=$2
  mkdir -p "$dir/backlog/tasks"
  printf 'project: fixture-app\ndefault_status: "To Do"\n' >"$dir/backlog/config.yml"
  case $form in
    block) printf 'statuses:\n  - To Do\n  - Done\n  - "Merged" # folded into another\nlabels: []\n' ;;
    inline) printf "statuses: [\"To Do\", Done, 'Merged'] # folded into another\n" ;;
    without) printf 'statuses:\n  - To Do\n  - Done\nlabels:\n  - Merged\n' ;;
    nolist) : ;;
  esac >>"$dir/backlog/config.yml"
}
card() { # card <store> <tasks|completed|archive/tasks> <n> <status> [text after merged_into:]
  mkdir -p "$1/backlog/$2"
  {
    printf '%s\n' '---' "id: TASK-$3" "title: Card $3" "status: $4" 'priority: medium'
    [ "$#" -ge 5 ] && printf 'merged_into:%s\n' "$5"
    printf '%s\n' '---'
  } >"$1/backlog/$2/task-$3 - c.md"
}
lint_m() { out=$("$LINT" --store "$1" 2>&1); rc=$?; }
silent() { [ "$rc" = 0 ] && [ -z "$out" ]; }
has() { grep -qxF -- "$1" <<<"$out"; }
P='backlog-lint: backlog/tasks'
count_line() { echo "backlog-lint: $1 Merged task file(s) without a usable parent: set merged_into: <ID> to a task in this store (tasks, completed or archive)"; }
only() { # only <n>: exit 1, n per-file findings and the matching summary count
  [ "$rc" = 1 ] && [ "$(grep -c "^$P/" <<<"$out")" = "$1" ] && has "$(count_line "$1")"
}

pass18=1
for form in block inline; do
  s="$t/m-a-$form"; merged_store "$s" "$form"
  card "$s" tasks 1 "To Do"
  card "$s" tasks 2 Merged " TASK-1"
  lint_m "$s"; silent || { pass18=0; detail="$form rc=$rc out=$out"; }
done
[ "$pass18" = 1 ] \
  && ok "case 18a: a Merged card whose parent is open passes, in block and inline lists" \
  || bad "case 18a: open parent ($detail)"

s="$t/m-b"; merged_store "$s" block
card "$s" completed 1 Done
card "$s" tasks 2 Merged " TASK-1"
lint_m "$s"
silent && ok "case 18b: a parent in completed/ passes" || bad "case 18b: completed parent (rc=$rc out=$out)"

s="$t/m-c"; merged_store "$s" block
card "$s" archive/tasks 1 "To Do"
card "$s" tasks 2 Merged " TASK-1"
lint_m "$s"
silent && ok "case 18c: a parent in archive/tasks/ passes" || bad "case 18c: archived parent (rc=$rc out=$out)"

s="$t/m-d"; merged_store "$s" block
card "$s" tasks 7 Merged
card "$s" tasks 8 Merged "   # none yet"
lint_m "$s"
only 2 && has "$P/task-7 - c.md: TASK-7 is Merged with no merged_into: field" \
  && has "$P/task-8 - c.md: TASK-8 is Merged with no merged_into: field" \
  && ok "case 18d: no merged_into: field and an empty one are findings" \
  || bad "case 18d: missing field (rc=$rc out=$out)"

s="$t/m-e"; merged_store "$s" block
card "$s" tasks 9 Merged " TASK-99"
lint_m "$s"
only 1 && has "$P/task-9 - c.md: TASK-9 is merged into TASK-99, which is not in this backlog" \
  && ok "case 18e: an unknown parent is a finding" || bad "case 18e: unknown parent (rc=$rc out=$out)"

s="$t/m-f"; merged_store "$s" block
card "$s" tasks 6 Merged " TASK-6"
lint_m "$s"
only 1 && has "$P/task-6 - c.md: TASK-6 is merged into TASK-6, which leads back to itself" \
  && ok "case 18f: a self link is a finding" || bad "case 18f: self link (rc=$rc out=$out)"

s="$t/m-g"; merged_store "$s" block
card "$s" tasks 1 Merged " TASK-2"
card "$s" tasks 2 Merged " TASK-1"
card "$s" tasks 3 Merged " TASK-1"
lint_m "$s"
only 2 && has "$P/task-1 - c.md: TASK-1 is merged into TASK-2, which leads back to itself" \
  && has "$P/task-2 - c.md: TASK-2 is merged into TASK-1, which leads back to itself" \
  && ok "case 18g: a two-card loop reports both cards, not a third card pointing into it" \
  || bad "case 18g: loop (rc=$rc out=$out)"

s="$t/m-h"; merged_store "$s" block
card "$s" tasks 1 Merged " TASK-2"
card "$s" tasks 2 Merged
lint_m "$s"
only 1 && has "$P/task-2 - c.md: TASK-2 is Merged with no merged_into: field" \
  && ok "case 18h: a chain ending on a broken live card reports only that card" \
  || bad "case 18h: broken live parent (rc=$rc out=$out)"

s="$t/m-i"; merged_store "$s" block
card "$s" tasks 1 Merged " TASK-2"
card "$s" archive/tasks 2 Merged " TASK-3"
card "$s" tasks 3 "To Do"
lint_m "$s"
silent && ok "case 18i: an archived Merged parent whose link goes on to a live card passes" \
  || bad "case 18i: chain through archive (rc=$rc out=$out)"

# 18j. A broken link on a finished card is reported once, on the first live card reaching it;
#      a loop among finished cards is reported on the live card leading into it.
s="$t/m-j"; merged_store "$s" block
card "$s" tasks 1 Merged " TASK-2"
card "$s" archive/tasks 2 Merged " TASK-99"
card "$s" tasks 3 Merged " TASK-2"
lint_m "$s"
only 1 && has "$P/task-1 - c.md: TASK-2 is merged into TASK-99, which is not in this backlog" \
  && ok "case 18j: a broken link on an archived card is reported once on a live card, naming the archived one" \
  || bad "case 18j: broken archived parent (rc=$rc out=$out)"

s="$t/m-j2"; merged_store "$s" block
card "$s" tasks 1 Merged " TASK-2"
card "$s" completed 2 Merged " TASK-3"
card "$s" completed 3 Merged " TASK-2"
lint_m "$s"
only 1 && has "$P/task-1 - c.md: TASK-2 is merged into TASK-3, which leads back to itself" \
  && ok "case 18j2: a loop among finished cards is reported on the live card leading into it" \
  || bad "case 18j2: finished loop (rc=$rc out=$out)"

# 18k. A live card wins over a finished copy with the same id, whatever the live card's status.
pass18=1
s="$t/m-k"; merged_store "$s" block
card "$s" tasks 1 Merged " TASK-2"
card "$s" tasks 2 "To Do"
card "$s" completed 2 Merged " TASK-99"
lint_m "$s"; silent || { pass18=0; detail="open live card: rc=$rc out=$out"; }
s="$t/m-k2"; merged_store "$s" block
card "$s" tasks 1 Merged " TASK-2"
card "$s" tasks 2 Merged " TASK-3"
card "$s" tasks 3 "To Do"
card "$s" completed 2 Merged " TASK-99"
lint_m "$s"; silent || { pass18=0; detail="merged live card: rc=$rc out=$out"; }
[ "$pass18" = 1 ] \
  && ok "case 18k: a live card wins over a finished copy with the same id" \
  || bad "case 18k: live over finished ($detail)"

pass18=1
s="$t/m-l"; merged_store "$s" block
card "$s" completed 2 Done
printf -- '---\nid: task-1\ntitle: Lower\nstatus: merged\nmerged_into: "task-2" # folded\n---\n' >"$s/backlog/tasks/task-1 - c.md"
lint_m "$s"; silent || { pass18=0; detail="good link: rc=$rc out=$out"; }
printf -- '---\nid: task-4\ntitle: Lower broken\nstatus: MERGED\nmerged_into: task-99\n---\n' >"$s/backlog/tasks/task-4 - c.md"
lint_m "$s"
only 1 && has "$P/task-4 - c.md: TASK-4 is merged into TASK-99, which is not in this backlog" \
  || { pass18=0; detail="broken link: rc=$rc out=$out"; }
[ "$pass18" = 1 ] \
  && ok "case 18l: ids and the Merged status match without case, with a quoted, commented parent" \
  || bad "case 18l: case-insensitive ($detail)"

pass18=1
for form in without nolist; do
  s="$t/m-m-$form"; merged_store "$s" "$form"
  card "$s" tasks 1 Merged " TASK-99"
  lint_m "$s"; silent || { pass18=0; detail="$form rc=$rc out=$out"; }
done
[ "$pass18" = 1 ] \
  && ok "case 18m: a statuses list without Merged, and no list, are silent on a broken Merged card" \
  || bad "case 18m: undeclared status ($detail)"

s="$t/m-n"; merged_store "$s" block
card "$s" tasks 1 "To Do" " TASK-99"
card "$s" tasks 2 Merged " TASK-1"
card "$s" completed 3 Done " TASK-99"
card "$s" tasks 4 Merged " TASK-3"
mkdir -p "$s/backlog/completed/task-5 - dir.md"
printf 'not a directory\n' >"$t/m-n/backlog/archive"
lint_m "$s"
silent && ok "case 18n: merged_into: on a card with another status is ignored; unreadable and missing finished entries are skipped" \
  || bad "case 18n: ignored field (rc=$rc out=$out)"

s="$t/m-o"; merged_store "$s" inline
card "$s" tasks 1 Merged
card "$s" tasks 2 Merged " TASK-98"
card "$s" tasks 3 Merged " TASK-3"
lint_m "$s"
only 3 && ok "case 18o: the summary line counts the Merged findings" || bad "case 18o: summary count (rc=$rc out=$out)"

# 18q. A card with no id: field is a finding (counted in the summary), even when status is Merged;
#      without Merged in the statuses list it still fails. Two live files sharing one id, one of
#      them Merged, give the duplicate line.
s="$t/m-q"; merged_store "$s" block
card "$s" tasks 1 "To Do"
printf -- '---\ntitle: No id\nstatus: Merged\nmerged_into: TASK-1\n---\n' >"$s/backlog/tasks/task-9 - noid.md"
lint_m "$s"
[ "$rc" = 1 ] && [ "$(grep -c "^$P/" <<<"$out")" = 1 ] && has "$P/task-9 - noid.md: frontmatter has no id: field" \
  && has "backlog-lint: 1 task file(s) have no id: field: add its id: line (the id in the file name)" \
  && ! grep -q 'without a usable parent' <<<"$out" \
  && ok "case 18q: a Merged card with no id: field is a finding, with its own summary" \
  || bad "case 18q: Merged with no id (rc=$rc out=$out)"

# 18r. One Merged card with no id: field and one Merged card whose merged_into names no task: each
#      summary counts its own kind, 1 each.
s="$t/m-r"; merged_store "$s" block
card "$s" tasks 1 "To Do"
printf -- '---\ntitle: No id\nstatus: Merged\nmerged_into: TASK-1\n---\n' >"$s/backlog/tasks/task-9 - noid.md"
card "$s" tasks 2 Merged " TASK-99"
lint_m "$s"
[ "$rc" = 1 ] && has "$P/task-9 - noid.md: frontmatter has no id: field" \
  && has "$P/task-2 - c.md: TASK-2 is merged into TASK-99, which is not in this backlog" \
  && has "backlog-lint: 1 task file(s) have no id: field: add its id: line (the id in the file name)" \
  && has "$(count_line 1)" \
  && ok "case 18r: a no-id card and a broken parent each have their own summary, counting 1" \
  || bad "case 18r: no-id and broken parent (rc=$rc out=$out)"

s="$t/m-q2"; merged_store "$s" without
printf -- '---\ntitle: No id\nstatus: Merged\n---\n' >"$s/backlog/tasks/task-9 - noid.md"
lint_m "$s"
[ "$rc" = 1 ] && has "$P/task-9 - noid.md: frontmatter has no id: field" \
  && ! grep -q 'without a usable parent' <<<"$out" \
  && ok "case 18q2: without Merged in the statuses list, a Merged card with no id still fails" \
  || bad "case 18q2: undeclared Merged without id (rc=$rc out=$out)"

s="$t/m-q3"; merged_store "$s" block
printf -- '---\nid: TASK-5\ntitle: Open\nstatus: To Do\npriority: medium\n---\n' >"$s/backlog/tasks/task-5 - open.md"
printf -- '---\nid: TASK-5\ntitle: Folded\nstatus: Merged\nmerged_into: TASK-1\npriority: medium\n---\n' >"$s/backlog/tasks/task-5 - folded.md"
card "$s" tasks 1 "To Do"
lint_m "$s"
[ "$rc" = 1 ] && has "backlog-lint: duplicate id TASK-5: backlog/tasks/task-5 - folded.md, backlog/tasks/task-5 - open.md" \
  && has "backlog-lint: 1 id(s) carried by more than one task file: keep one, give each other file a new id (its id: line and file name)" \
  && ok "case 18q3: two live files with one id, one of them Merged, give the duplicate-id finding" \
  || bad "case 18q3: duplicate with a Merged card (rc=$rc out=$out)"

out=$(python3 -I -B -c '
import importlib.machinery, importlib.util, sys
loader = importlib.machinery.SourceFileLoader("backlog_lint", sys.argv[1])
mod = importlib.util.module_from_spec(importlib.util.spec_from_loader("backlog_lint", loader))
loader.exec_module(mod)
f = mod.follow_merged
known = {"task-1", "task-2", "task-3"}
chain = {"task-1": "task-2", "task-2": "task-3"}
print(f("TASK-1", chain, known) == ("task-3", ""), f("task-3", chain, known) == ("task-3", ""))
missing = f("task-1", {"task-1": "task-9"}, known)
loop = f("task-1", {"task-1": "task-2", "task-2": "task-1"}, known)
print(missing[0] == "task-1" and bool(missing[1]), loop[0] == "task-1" and bool(loop[1]))
' "$LINT" 2>&1); rc=$?
[ "$rc" = 0 ] && [ "$out" = $'True True\nTrue True' ] \
  && ok "case 18p: follow_merged returns the end of a chain, and a why for a missing parent and a loop" \
  || bad "case 18p: follow_merged (rc=$rc out=$out)"

# 19. The open-urgent cap: a store whose priorities: list holds urgent refuses more than
#     SYG_BACKLOG_URGENT_MAX (default 5) open urgent tasks, one line each, and names the cap.
urgent_store() { # urgent_store <dir> inline|block|lacks|none: the config's priorities: list
  local dir=$1 form=$2
  mkdir -p "$dir/backlog/tasks"
  printf 'project: fixture-app\ndefault_status: "To Do"\n' >"$dir/backlog/config.yml"
  case $form in
    inline) printf 'priorities: ["Urgent", "High", "Medium", "Low"]\n' ;;
    block) printf 'priorities:\n  - Urgent\n  - High\n  - Medium\n  - Low\n' ;;
    lacks) printf 'priorities: ["High", "Low"]\n' ;;
    none) : ;;
  esac >>"$dir/backlog/config.yml"
}
ucard() { # ucard <store> <n> <status> <priority> [title]: task-<n> - u.md
  mkdir -p "$1/backlog/tasks"
  printf -- '---\nid: TASK-%s\ntitle: %s\nstatus: %s\npriority: %s\n---\n\nBody.\n' \
    "$2" "${5:-Card $2}" "$3" "$4" >"$1/backlog/tasks/task-$2 - u.md"
}
urgent_lines() { grep -c 'urgent and open: ' <<<"$out"; }

# 19a. Five open urgent tasks (To Do and In Progress) are silent; a sixth is refused, with each open
#      urgent task listed by id and title, and the summary counts 6 against the cap of 5.
s="$t/u-a"; urgent_store "$s" inline
for n in 1 2 3; do ucard "$s" $n "To Do" urgent; done
for n in 4 5; do ucard "$s" $n "In Progress" urgent; done
lint_m "$s"
silent && ok "case 19a: five open urgent tasks are at the cap and pass" \
  || bad "case 19a: five open urgent (rc=$rc out=$out)"
ucard "$s" 6 "In Progress" urgent "Sixth card"
lint_m "$s"
[ "$rc" = 1 ] && [ "$(urgent_lines)" = 6 ] \
  && has "backlog-lint: backlog/tasks/task-1 - u.md: TASK-1: urgent and open: Card 1" \
  && has "backlog-lint: backlog/tasks/task-6 - u.md: TASK-6: urgent and open: Sixth card" \
  && has "backlog-lint: 6 open urgent task(s), over the cap of 5 (SYG_BACKLOG_URGENT_MAX): the owner picks which moves down: backlog task edit <ID> --priority high" \
  && ok "case 19a: six open urgent tasks are refused, each listed by id and title, with the summary" \
  || bad "case 19a: six open urgent (rc=$rc out=$out)"

# 19b. Five open urgent tasks (at the cap) beside a Done and a Deferred one, so counting either is over
#      it: the Done one is not open; the Deferred one gives only its existing deferred finding.
s="$t/u-b"; urgent_store "$s" block
for n in 1 2 3 7; do ucard "$s" $n "To Do" urgent; done
ucard "$s" 4 "In Progress" urgent
ucard "$s" 5 Done urgent
ucard "$s" 6 Deferred urgent
lint_m "$s"
[ "$rc" = 1 ] && [ "$(urgent_lines)" = 0 ] \
  && has 'backlog-lint: backlog/tasks/task-6 - u.md: status "Deferred" must not carry priority "urgent" — drop to medium (or lower), or schedule the task' \
  && ok "case 19b: a Done and a Deferred urgent task are not counted as open" \
  || bad "case 19b: Done and Deferred urgent (rc=$rc out=$out)"

# 19c. Six open urgent tasks are silent when the config has no priorities: list, and when its
#      priorities: list has no urgent.
s="$t/u-c1"; urgent_store "$s" none
for n in 1 2 3 4 5 6; do ucard "$s" $n "To Do" urgent; done
lint_m "$s"; c1="rc=$rc out=$out"; c1_ok=0; silent && c1_ok=1
s="$t/u-c2"; urgent_store "$s" lacks
for n in 1 2 3 4 5 6; do ucard "$s" $n "To Do" urgent; done
lint_m "$s"; c2="rc=$rc out=$out"; c2_ok=0; silent && c2_ok=1
[ "$c1_ok" = 1 ] && [ "$c2_ok" = 1 ] \
  && ok "case 19c: no priorities list, or one without urgent, is silent" \
  || bad "case 19c: no urgent in the list (no list: $c1; lacks urgent: $c2)"

# 19d. SYG_BACKLOG_URGENT_MAX: a number is the cap; off (any case) disables it; 0 allows none; a bad
#      value reads as 5 with one stderr line.
s="$t/u-d"; urgent_store "$s" inline
for n in 1 2 3; do ucard "$s" $n "To Do" urgent; done
lint_env() { out=$(SYG_BACKLOG_URGENT_MAX="$1" "$LINT" --store "$2" 2>&1); rc=$?; }
lint_env 2 "$s"
[ "$rc" = 1 ] && [ "$(urgent_lines)" = 3 ] \
  && has "backlog-lint: 3 open urgent task(s), over the cap of 2 (SYG_BACKLOG_URGENT_MAX): the owner picks which moves down: backlog task edit <ID> --priority high" \
  && ok "case 19d: SYG_BACKLOG_URGENT_MAX=2 refuses three open urgent tasks" \
  || bad "case 19d: cap 2 (rc=$rc out=$out)"

s="$t/u-d2"; urgent_store "$s" inline
for n in 1 2 3 4 5 6; do ucard "$s" $n "To Do" urgent; done
lint_env OFF "$s"
silent && ok "case 19d: SYG_BACKLOG_URGENT_MAX=OFF with six open urgent tasks is silent" \
  || bad "case 19d: off with six (rc=$rc out=$out)"

s="$t/u-d3"; urgent_store "$s" inline
ucard "$s" 1 "To Do" urgent
lint_env 0 "$s"
[ "$rc" = 1 ] && [ "$(urgent_lines)" = 1 ] \
  && has "backlog-lint: 1 open urgent task(s), over the cap of 0 (SYG_BACKLOG_URGENT_MAX): the owner picks which moves down: backlog task edit <ID> --priority high" \
  && ok "case 19d: SYG_BACKLOG_URGENT_MAX=0 refuses one open urgent task" \
  || bad "case 19d: cap 0 (rc=$rc out=$out)"

s="$t/u-d4"; urgent_store "$s" inline
for n in 1 2 3 4 5; do ucard "$s" $n "To Do" urgent; done
SYG_BACKLOG_URGENT_MAX=abc "$LINT" --store "$s" >"$t/u-d4.out" 2>"$t/u-d4.err"; rc=$?
[ "$rc" = 0 ] && [ ! -s "$t/u-d4.out" ] \
  && [ "$(cat "$t/u-d4.err")" = 'backlog-lint: SYG_BACKLOG_URGENT_MAX="abc" is not a number or off; using 5' ] \
  && ok "case 19d: a bad SYG_BACKLOG_URGENT_MAX reads as 5: silent on stdout, one stderr line" \
  || bad "case 19d: bad value (rc=$rc out=$(cat "$t/u-d4.out") err=$(cat "$t/u-d4.err"))"

# 19e. Urgent is counted from a block list and in any case or quotes: 'URGENT' and "Urgent".
s="$t/u-e"; urgent_store "$s" block
for n in 1 2 3; do ucard "$s" $n "To Do" "'URGENT'"; done
for n in 4 5 6; do ucard "$s" $n "In Progress" "\"Urgent\""; done
lint_m "$s"
[ "$rc" = 1 ] && [ "$(urgent_lines)" = 6 ] \
  && has "backlog-lint: 6 open urgent task(s), over the cap of 5 (SYG_BACKLOG_URGENT_MAX): the owner picks which moves down: backlog task edit <ID> --priority high" \
  && ok "case 19e: urgent counted from a block list, in any case and quoted" \
  || bad "case 19e: block list and quoted urgent (rc=$rc out=$out)"

# 19f. A bad SYG_BACKLOG_URGENT_MAX is read only when urgent is listed: on a store whose priorities:
#      list lacks urgent, and on one with no list, the lint is silent on stdout and stderr.
s="$t/u-f1"; urgent_store "$s" lacks; ucard "$s" 1 "To Do" medium
SYG_BACKLOG_URGENT_MAX=abc "$LINT" --store "$s" >"$t/u-f1.out" 2>"$t/u-f1.err"; rc=$?
f1="rc=$rc out=$(cat "$t/u-f1.out") err=$(cat "$t/u-f1.err")"
s="$t/u-f2"; urgent_store "$s" none; ucard "$s" 1 "To Do" medium
SYG_BACKLOG_URGENT_MAX=abc "$LINT" --store "$s" >"$t/u-f2.out" 2>"$t/u-f2.err"; rc=$?
f2="rc=$rc out=$(cat "$t/u-f2.out") err=$(cat "$t/u-f2.err")"
[ "$f1" = "rc=0 out= err=" ] && [ "$f2" = "rc=0 out= err=" ] \
  && ok "case 19f: a bad urgent cap is not read when urgent is not listed: silent" \
  || bad "case 19f: bad cap without urgent listed ($f1; $f2)"

# 19g. Cap 0 and an open urgent task with no id: and no title: line: the id falls back to the file name,
#      and the title to (no title).
s="$t/u-g"; urgent_store "$s" inline
printf -- '---\nstatus: To Do\npriority: urgent\n---\n\nBody.\n' >"$s/backlog/tasks/task-1 - notitle.md"
out=$(SYG_BACKLOG_URGENT_MAX=0 "$LINT" --store "$s" 2>&1); rc=$?
[ "$rc" = 1 ] \
  && has "backlog-lint: backlog/tasks/task-1 - notitle.md: task-1 - notitle.md: urgent and open: (no title)" \
  && ok "case 19g: an urgent task with no id and no title is labelled by its file name, with (no title)" \
  || bad "case 19g: no id and no title (rc=$rc out=$out)"

# 19h. SYG_BACKLOG_PRIORITY_STATUSES="Review" with cap 0: only the open urgent Review task is counted,
#      not the urgent To Do one (To Do is not a priority-required status).
s="$t/u-h"; urgent_store "$s" inline
ucard "$s" 1 Review urgent "Review card"
ucard "$s" 2 "To Do" urgent "To Do card"
out=$(SYG_BACKLOG_PRIORITY_STATUSES=Review SYG_BACKLOG_URGENT_MAX=0 "$LINT" --store "$s" 2>&1); rc=$?
[ "$rc" = 1 ] && [ "$(urgent_lines)" = 1 ] \
  && has "backlog-lint: backlog/tasks/task-1 - u.md: TASK-1: urgent and open: Review card" \
  && ! grep -q 'TASK-2: urgent and open' <<<"$out" \
  && ok "case 19h: only the open urgent task in a priority-required status is counted" \
  || bad "case 19h: priority statuses knob with urgent (rc=$rc out=$out)"

# 19i. syg_backlog_urgent_max = "1" in the project's .claude/seyag.toml (style of case 7b): two open
#      urgent tasks are refused over the cap of 1, directly and through the pre-push lint, which runs
#      backlog-lint on the pushed commit's backlog/ tree in a scratch repo.
s="$t/u-i"; urgent_store "$s" inline
ucard "$s" 1 "To Do" urgent; ucard "$s" 2 "To Do" urgent
mkdir -p "$t/proj19i/.claude"; printf 'syg_backlog_urgent_max = "1"\n' >"$t/proj19i/.claude/seyag.toml"
out19i=$(CLAUDE_PROJECT_DIR="$t/proj19i" "$LINT" --store "$s" 2>&1); rc19i=$?
R="$t/repo19i"; mkdir -p "$R/backlog"; cp -R "$s/backlog/." "$R/backlog/"
git -C "$R" init -q && git -C "$R" add backlog \
  && git -C "$R" -c user.name=probe -c user.email=probe@example.invalid commit -q -m store
sha19i=$(git -C "$R" rev-parse HEAD)
out19p=$(printf 'refs/heads/main %s\n' "$sha19i" \
  | (cd "$R" && python3 -I -B "$REPO/plugins/seyag/hooks/lib/prepush_backlog.py" --lint "$LINT" "$t/proj19i" 2>&1)); rc19p=$?
[ "$rc19i" = 1 ] && grep -q 'over the cap of 1' <<<"$out19i" \
  && [ "$rc19p" = 1 ] && grep -q 'over the cap of 1' <<<"$out19p" \
  && ok "case 19i: the cap from the project seyag.toml refuses two open urgent tasks, directly and at pre-push" \
  || bad "case 19i: project cap of 1 (direct rc=$rc19i out=$out19i; pre-push rc=$rc19p out=$out19p)"

# 20. Notes-section line-loss check against HEAD (TASK-634, SYG_BACKLOG_NOTES_CHECK).
notes_store() {
  local dir=$1
  make_store "$dir"
  cat >"$dir/backlog/tasks/task-1 - notes.md" <<'EOF'
---
id: TASK-1
title: Notes card
status: To Do
priority: medium
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Initial description.
<!-- SECTION:DESCRIPTION:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
First note line.
Second note line.
<!-- SECTION:NOTES:END -->
EOF
  git -C "$dir" init -q
  git -C "$dir" config user.name probe
  git -C "$dir" config user.email probe@example.invalid
  git -C "$dir" add backlog
  git -C "$dir" commit -q -m init
}

# 20a. Replacing 2 note lines inside SECTION:NOTES markers with 1 new line -> exit 1 naming card, count, --append-notes, SYG_BACKLOG_NOTES_CHECK=0, summary.
s="$t/n-a"; notes_store "$s"
cat >"$s/backlog/tasks/task-1 - notes.md" <<'EOF'
---
id: TASK-1
title: Notes card
status: To Do
priority: medium
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Initial description.
<!-- SECTION:DESCRIPTION:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
Replacement line only.
<!-- SECTION:NOTES:END -->
EOF
out=$("$LINT" --store "$s" 2>&1); rc=$?
[ "$rc" = 1 ] \
  && grep -qF "backlog/tasks/task-1 - notes.md" <<<"$out" \
  && grep -qF "TASK-1" <<<"$out" \
  && grep -qF "lost 2 notes-section line(s) compared with HEAD" <<<"$out" \
  && grep -qF -- "--append-notes" <<<"$out" \
  && grep -qF "SYG_BACKLOG_NOTES_CHECK=0" <<<"$out" \
  && grep -qF "1 task file(s) lost notes-section lines compared with HEAD" <<<"$out" \
  && ok "case 20a: replacing 2 note lines with 1 fails with card, count, --append-notes, SYG_BACKLOG_NOTES_CHECK=0, and summary" \
  || bad "case 20a: lines lost (rc=$rc out=$out)"

# 20b. Replacing 2 old lines with 3 different lines still loses 2 lines compared with HEAD.
s="$t/n-b"; notes_store "$s"
cat >"$s/backlog/tasks/task-1 - notes.md" <<'EOF'
---
id: TASK-1
title: Notes card
status: To Do
priority: medium
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Initial description.
<!-- SECTION:DESCRIPTION:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
New line one.
New line two.
New line three.
<!-- SECTION:NOTES:END -->
EOF
out=$("$LINT" --store "$s" 2>&1); rc=$?
[ "$rc" = 1 ] \
  && grep -qF "lost 2 notes-section line(s) compared with HEAD" <<<"$out" \
  && ok "case 20b: replacing 2 old lines with 3 new lines still reports 2 lost lines" \
  || bad "case 20b: replacement with more lines (rc=$rc out=$out)"

# 20c. Appending new note lines (with extra blank separator lines) passes silently.
s="$t/n-c"; notes_store "$s"
cat >"$s/backlog/tasks/task-1 - notes.md" <<'EOF'
---
id: TASK-1
title: Notes card
status: To Do
priority: medium
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Initial description.
<!-- SECTION:DESCRIPTION:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
First note line.

Second note line.

Third note line.
<!-- SECTION:NOTES:END -->
EOF
out=$("$LINT" --store "$s" 2>&1); rc=$?
[ "$rc" = 0 ] && [ -z "$out" ] \
  && ok "case 20c: adding note lines with blank separators passes silently" \
  || bad "case 20c: lines only added (rc=$rc out=$out)"

# 20d. SYG_BACKLOG_NOTES_CHECK=0 (env and .claude/seyag.toml) lets a rewrite through while keeping priority checks active.
s="$t/n-d"; notes_store "$s"
cat >"$s/backlog/tasks/task-1 - notes.md" <<'EOF'
---
id: TASK-1
title: Notes card
status: To Do
priority: medium
---

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
Rewritten intentionally.
<!-- SECTION:NOTES:END -->
EOF
out_env=$(SYG_BACKLOG_NOTES_CHECK=0 "$LINT" --store "$s" 2>&1); rc_env=$?
mkdir -p "$t/proj20d/.claude"
printf 'syg_backlog_notes_check = "0"\n' >"$t/proj20d/.claude/seyag.toml"
out_cfg=$(CLAUDE_PROJECT_DIR="$t/proj20d" "$LINT" --store "$s" 2>&1); rc_cfg=$?
cat >"$s/backlog/tasks/task-2 - noprio.md" <<'EOF'
---
id: TASK-2
title: Missing priority
status: To Do
---
EOF
out_prio=$(SYG_BACKLOG_NOTES_CHECK=0 "$LINT" --store "$s" 2>&1); rc_prio=$?
[ "$rc_env" = 0 ] && [ -z "$out_env" ] \
  && [ "$rc_cfg" = 0 ] && [ -z "$out_cfg" ] \
  && [ "$rc_prio" = 1 ] && grep -qF "has no priority" <<<"$out_prio" \
  && ok "case 20d: SYG_BACKLOG_NOTES_CHECK=0 (env and config) bypasses notes check while keeping priority checks" \
  || bad "case 20d: opt-out (env rc=$rc_env out=$out_env; cfg rc=$rc_cfg out=$out_cfg; prio rc=$rc_prio out=$out_prio)"

# 20e. New cards (untracked and staged) pass silently.
s="$t/n-e"; notes_store "$s"
cat >"$s/backlog/tasks/task-2 - untracked.md" <<'EOF'
---
id: TASK-2
title: Untracked card
status: To Do
priority: low
---

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
Brand new note.
<!-- SECTION:NOTES:END -->
EOF
out_u=$("$LINT" --store "$s" 2>&1); rc_u=$?
git -C "$s" add "backlog/tasks/task-2 - untracked.md"
out_s=$("$LINT" --store "$s" 2>&1); rc_s=$?
[ "$rc_u" = 0 ] && [ -z "$out_u" ] && [ "$rc_s" = 0 ] && [ -z "$out_s" ] \
  && ok "case 20e: new cards (untracked and staged) pass silently" \
  || bad "case 20e: new card (untracked rc=$rc_u out=$out_u; staged rc=$rc_s out=$out_s)"

# 20f. Plain ## Implementation Notes heading: losing a line fails; upgrading to markers while keeping lines passes.
s="$t/n-f"; make_store "$s"
cat >"$s/backlog/tasks/task-1 - plain.md" <<'EOF'
---
id: TASK-1
title: Plain notes
status: To Do
priority: medium
---

## Implementation Notes
Plain line one.
Plain line two.
EOF
git -C "$s" init -q
git -C "$s" config user.name probe
git -C "$s" config user.email probe@example.invalid
git -C "$s" add backlog
git -C "$s" commit -q -m init
cat >"$s/backlog/tasks/task-1 - plain.md" <<'EOF'
---
id: TASK-1
title: Plain notes
status: To Do
priority: medium
---

## Implementation Notes
Plain line one.
EOF
out_drop=$("$LINT" --store "$s" 2>&1); rc_drop=$?
cat >"$s/backlog/tasks/task-1 - plain.md" <<'EOF'
---
id: TASK-1
title: Plain notes
status: To Do
priority: medium
---

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
Plain line one.
Plain line two.
Added line three.
<!-- SECTION:NOTES:END -->
EOF
out_upg=$("$LINT" --store "$s" 2>&1); rc_upg=$?
[ "$rc_drop" = 1 ] && grep -qF "lost 1 notes-section line(s) compared with HEAD" <<<"$out_drop" \
  && [ "$rc_upg" = 0 ] && [ -z "$out_upg" ] \
  && ok "case 20f: plain ## Implementation Notes catches drops and allows upgrading to markers" \
  || bad "case 20f: plain notes (drop rc=$rc_drop out=$out_drop; upg rc=$rc_upg out=$out_upg)"

# 20g. Removing the whole notes section fails with all lines lost; editing non-notes passes.
s="$t/n-g"; notes_store "$s"
cat >"$s/backlog/tasks/task-1 - notes.md" <<'EOF'
---
id: TASK-1
title: Notes card updated
status: To Do
priority: high
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Updated description only.
<!-- SECTION:DESCRIPTION:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
First note line.
Second note line.
<!-- SECTION:NOTES:END -->
EOF
out_ok=$("$LINT" --store "$s" 2>&1); rc_ok=$?
cat >"$s/backlog/tasks/task-1 - notes.md" <<'EOF'
---
id: TASK-1
title: Notes card updated
status: To Do
priority: high
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Updated description only.
<!-- SECTION:DESCRIPTION:END -->
EOF
out_del=$("$LINT" --store "$s" 2>&1); rc_del=$?
[ "$rc_ok" = 0 ] && [ -z "$out_ok" ] \
  && [ "$rc_del" = 1 ] && grep -qF "lost 2 notes-section line(s) compared with HEAD" <<<"$out_del" \
  && ok "case 20g: non-notes edit passes while removing the whole notes section reports all lines lost" \
  || bad "case 20g: whole section vs non-notes (ok rc=$rc_ok out=$out_ok; del rc=$rc_del out=$out_del)"

# 20h. Staged rename (git mv) and unstaged retitle (rm + new file, same id) losing a note line both fail.
s="$t/n-h1"; notes_store "$s"
git -C "$s" mv "backlog/tasks/task-1 - notes.md" "backlog/tasks/task-1 - renamed.md"
cat >"$s/backlog/tasks/task-1 - renamed.md" <<'EOF'
---
id: TASK-1
title: Renamed notes card
status: To Do
priority: medium
---

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
First note line.
<!-- SECTION:NOTES:END -->
EOF
out_mv=$("$LINT" --store "$s" 2>&1); rc_mv=$?
s="$t/n-h2"; notes_store "$s"
rm "$s/backlog/tasks/task-1 - notes.md"
cat >"$s/backlog/tasks/task-1 - retitled.md" <<'EOF'
---
id: TASK-1
title: Retitled notes card
status: To Do
priority: medium
---

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
First note line.
<!-- SECTION:NOTES:END -->
EOF
out_rt=$("$LINT" --store "$s" 2>&1); rc_rt=$?
[ "$rc_mv" = 1 ] && grep -qF "lost 1 notes-section line(s) compared with HEAD" <<<"$out_mv" \
  && [ "$rc_rt" = 1 ] && grep -qF "lost 1 notes-section line(s) compared with HEAD" <<<"$out_rt" \
  && ok "case 20h: staged rename and unstaged retitle losing a note line both fail" \
  || bad "case 20h: rename/retitle (mv rc=$rc_mv out=$out_mv; rt rc=$rc_rt out=$out_rt)"

# 20i. Adding notes to a card that had none in HEAD passes; unborn HEAD (0 commits) passes.
s="$t/n-i1"; make_store "$s"
cat >"$s/backlog/tasks/task-1 - empty.md" <<'EOF'
---
id: TASK-1
title: Initially no notes
status: To Do
priority: medium
---
EOF
git -C "$s" init -q
git -C "$s" config user.name probe
git -C "$s" config user.email probe@example.invalid
git -C "$s" add backlog
git -C "$s" commit -q -m init
cat >"$s/backlog/tasks/task-1 - empty.md" <<'EOF'
---
id: TASK-1
title: Initially no notes
status: To Do
priority: medium
---

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
First added note.
<!-- SECTION:NOTES:END -->
EOF
out_add=$("$LINT" --store "$s" 2>&1); rc_add=$?
s="$t/n-i2"; make_store "$s"
cat >"$s/backlog/tasks/task-1 - unborn.md" <<'EOF'
---
id: TASK-1
title: Unborn repo
status: To Do
priority: medium
---

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
Note in unborn repo.
<!-- SECTION:NOTES:END -->
EOF
git -C "$s" init -q
out_ub=$("$LINT" --store "$s" 2>&1); rc_ub=$?
[ "$rc_add" = 0 ] && [ -z "$out_add" ] && [ "$rc_ub" = 0 ] && [ -z "$out_ub" ] \
  && ok "case 20i: adding notes where HEAD had none and unborn HEAD both pass silently" \
  || bad "case 20i: empty/unborn (add rc=$rc_add out=$out_add; ub rc=$rc_ub out=$out_ub)"

# 20j. Store in a subdirectory of the git repo (including diff.relative=true) still catches lost lines.
r20j="$t/n-j"; s="$r20j/sub"; make_store "$s"
cat >"$s/backlog/tasks/task-1 - sub.md" <<'EOF'
---
id: TASK-1
title: Subdir notes card
status: To Do
priority: medium
---

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
Sub note one.
Sub note two.
<!-- SECTION:NOTES:END -->
EOF
git -C "$r20j" init -q
git -C "$r20j" config user.name probe
git -C "$r20j" config user.email probe@example.invalid
git -C "$r20j" config diff.relative true
git -C "$r20j" add sub/backlog
git -C "$r20j" commit -q -m init
cat >"$s/backlog/tasks/task-1 - sub.md" <<'EOF'
---
id: TASK-1
title: Subdir notes card
status: To Do
priority: medium
---

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
Sub note one.
<!-- SECTION:NOTES:END -->
EOF
out_sub=$("$LINT" --store "$s" 2>&1); rc_sub=$?
[ "$rc_sub" = 1 ] \
  && grep -qF "backlog/tasks/task-1 - sub.md" <<<"$out_sub" \
  && grep -qF "lost 1 notes-section line(s) compared with HEAD" <<<"$out_sub" \
  && ok "case 20j: subdirectory store (with diff.relative=true) catches lost notes lines" \
  || bad "case 20j: subdir store (rc=$rc_sub out=$out_sub)"

# 20k. Multiplicity: HEAD has the same note line twice, working tree keeps it once -> lost 1.
s="$t/n-k"; make_store "$s"
cat >"$s/backlog/tasks/task-1 - dup.md" <<'EOF'
---
id: TASK-1
title: Repeated note line
status: To Do
priority: medium
---

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
Repeated line.
Repeated line.
<!-- SECTION:NOTES:END -->
EOF
git -C "$s" init -q
git -C "$s" config user.name probe
git -C "$s" config user.email probe@example.invalid
git -C "$s" add backlog
git -C "$s" commit -q -m init
cat >"$s/backlog/tasks/task-1 - dup.md" <<'EOF'
---
id: TASK-1
title: Repeated note line
status: To Do
priority: medium
---

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
Repeated line.
<!-- SECTION:NOTES:END -->
EOF
out_dup=$("$LINT" --store "$s" 2>&1); rc_dup=$?
[ "$rc_dup" = 1 ] && grep -qF "lost 1 notes-section line(s) compared with HEAD" <<<"$out_dup" \
  && ok "case 20k: dropping one copy of a repeated note line reports lost 1" \
  || bad "case 20k: multiplicity (rc=$rc_dup out=$out_dup)"

# 20l. Ambiguous retitle: two live untracked cards carrying the deleted card's id must not match.
s="$t/n-l"; notes_store "$s"
rm "$s/backlog/tasks/task-1 - notes.md"
for suffix in a b; do
  cat >"$s/backlog/tasks/task-1 - copy-$suffix.md" <<'EOF'
---
id: TASK-1
title: Ambiguous copy
status: To Do
priority: medium
---

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
Only one line.
<!-- SECTION:NOTES:END -->
EOF
done
out_amb=$("$LINT" --store "$s" 2>&1); rc_amb=$?
[ "$rc_amb" = 1 ] \
  && grep -qF "duplicate id TASK-1" <<<"$out_amb" \
  && ! grep -qF "lost " <<<"$out_amb" \
  && ok "case 20l: ambiguous retitle (two live cards sharing deleted card id) is not matched" \
  || bad "case 20l: ambiguous retitle (rc=$rc_amb out=$out_amb)"

# 20m. Inherited absolute GIT_DIR (and related git env vars) must not leak into a non-git store.
r20m="$t/n-m-repo"; notes_store "$r20m"
s20m="$t/n-m-nongit"; make_store "$s20m"
cat >"$s20m/backlog/tasks/task-1 - notes.md" <<'EOF'
---
id: TASK-1
title: Notes card
status: To Do
priority: medium
---

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
First note line.
<!-- SECTION:NOTES:END -->
EOF
m_git_dir=$(git -C "$r20m" rev-parse --absolute-git-dir)
out_m1=$(GIT_DIR="$m_git_dir" "$LINT" --store "$s20m" 2>&1); rc_m1=$?
out_m2=$(GIT_DIR="$m_git_dir" GIT_WORK_TREE="$r20m" GIT_COMMON_DIR="$m_git_dir" GIT_INDEX_FILE="$m_git_dir/index" GIT_PREFIX="sub/" GIT_OBJECT_DIRECTORY="$m_git_dir/objects" GIT_CEILING_DIRECTORIES="$t" "$LINT" --store "$s20m" 2>&1); rc_m2=$?
[ "$rc_m1" = 0 ] && [ -z "$out_m1" ] && [ "$rc_m2" = 0 ] && [ -z "$out_m2" ] \
  && ok "case 20m: inherited absolute GIT_DIR/GIT_WORK_TREE does not leak into non-git store" \
  || bad "case 20m: inherited git env leak (m1=$rc_m1/$out_m1 m2=$rc_m2/$out_m2)"

# 21. Missing/empty id: field (any status) and foreign frontmatter keys (TASK-678, SYG_BACKLOG_EXTRA_KEYS).

# 21a. Missing id: on To Do, Done, Deferred cards + empty id:, id: "", id: '', id:   # comment ->
#      exit 1, all 7 flagged, summary counts 7; frontmatter-less notes.md is not flagged.
s21a="$t/fk-a"; make_store "$s21a"
cat >"$s21a/backlog/tasks/task-1 - todo-noid.md" <<'EOF'
---
title: To Do no id
status: To Do
priority: medium
---
EOF
cat >"$s21a/backlog/tasks/task-2 - done-noid.md" <<'EOF'
---
title: Done no id
status: Done
---
EOF
cat >"$s21a/backlog/tasks/task-3 - deferred-noid.md" <<'EOF'
---
title: Deferred no id
status: Deferred
priority: medium
---
EOF
cat >"$s21a/backlog/tasks/task-4 - empty-id.md" <<'EOF'
---
id:
title: Empty id
status: Done
---
EOF
cat >"$s21a/backlog/tasks/task-5 - dquote-empty-id.md" <<'EOF'
---
id: ""
title: Double-quoted empty id
status: Done
---
EOF
cat >"$s21a/backlog/tasks/task-6 - squote-empty-id.md" <<'EOF'
---
id: ''
title: Single-quoted empty id
status: Done
---
EOF
cat >"$s21a/backlog/tasks/task-7 - comment-id.md" <<'EOF'
---
id:   # comment only
title: Comment-only id
status: Done
---
EOF
cat >"$s21a/backlog/tasks/notes.md" <<'EOF'
# Plain notes without frontmatter
title: Not a task
EOF
out=$("$LINT" --store "$s21a" 2>&1); rc=$?
ok21a=1
[ "$rc" = 1 ] || ok21a=0
for f21 in \
  "task-1 - todo-noid.md" \
  "task-2 - done-noid.md" \
  "task-3 - deferred-noid.md" \
  "task-4 - empty-id.md" \
  "task-5 - dquote-empty-id.md" \
  "task-6 - squote-empty-id.md" \
  "task-7 - comment-id.md"; do
  has "$P/$f21: frontmatter has no id: field" || ok21a=0
done
has "backlog-lint: 7 task file(s) have no id: field: add its id: line (the id in the file name)" || ok21a=0
! grep -qF "notes.md" <<<"$out" || ok21a=0
[ "$ok21a" = 1 ] \
  && ok "case 21a: missing and empty id lines (any status) are refused; frontmatter-less file passes" \
  || bad "case 21a: missing/empty id (rc=$rc out=$out)"

# 21b. Broken foreign-schema card without id reports both missing id and foreign keys, directly and at pre-push.
s21b="$t/fk-b"; make_store "$s21b"
cat >"$s21b/backlog/tasks/task-1 - broken.md" <<'EOF'
---
title: Broken foreign schema card
state: "To Do"
priority: "low"
assigned: ""
tags: ["a", "b"]
created_date: "2026-01-01"
updated_date: "2026-01-02"
---
EOF
out21b=$("$LINT" --store "$s21b" 2>&1); rc21b=$?
R21b="$t/repo21b"; mkdir -p "$R21b/backlog"; cp -R "$s21b/backlog/." "$R21b/backlog/"
git -C "$R21b" init -q && git -C "$R21b" add backlog \
  && git -C "$R21b" -c user.name=probe -c user.email=probe@example.invalid commit -q -m store
sha21b=$(git -C "$R21b" rev-parse HEAD)
out21bp=$(printf 'refs/heads/main %s\n' "$sha21b" \
  | (cd "$R21b" && python3 -I -B "$REPO/plugins/seyag/hooks/lib/prepush_backlog.py" --lint "$LINT" "$t/noproj" 2>&1)); rc21bp=$?
out="$out21b"; rc="$rc21b"
ok21b=1
[ "$rc21b" = 1 ] \
  && has "$P/task-1 - broken.md: frontmatter has no id: field" \
  && has "$P/task-1 - broken.md: foreign frontmatter key(s): state, assigned, tags" \
  && grep -qF "backlog-lint: 1 task file(s) have no id: field:" <<<"$out21b" \
  && grep -qF "backlog-lint: 1 task file(s) carry foreign frontmatter keys:" <<<"$out21b" \
  || ok21b=0
out="$out21bp"
[ "$rc21bp" = 1 ] \
  && has "$P/task-1 - broken.md: frontmatter has no id: field" \
  && has "$P/task-1 - broken.md: foreign frontmatter key(s): state, assigned, tags" \
  && grep -qF "backlog-lint: 1 task file(s) have no id: field:" <<<"$out21bp" \
  && grep -qF "backlog-lint: 1 task file(s) carry foreign frontmatter keys:" <<<"$out21bp" \
  || ok21b=0
[ "$ok21b" = 1 ] \
  && ok "case 21b: broken foreign-schema card without id reports both missing id and foreign keys, directly and at pre-push" \
  || bad "case 21b: broken foreign-schema card (direct rc=$rc21b out=$out21b; pre-push rc=$rc21bp out=$out21bp)"

# 21c. Foreign keys are case-sensitive, deduplicated, and unquoted; nested indented keys and body lines pass.
s21c="$t/fk-c"; make_store "$s21c"
cat >"$s21c/backlog/tasks/task-1 - foreign.md" <<'EOF'
---
id: TASK-1
title: Foreign keys card
status: To Do
priority: medium
Status: Done
state: open
state: closed
"owner": alice
blocked_on:
  nested_key: value
---

foo: bar
EOF
out=$("$LINT" --store "$s21c" 2>&1); rc=$?
[ "$rc" = 1 ] \
  && has "$P/task-1 - foreign.md: foreign frontmatter key(s): Status, state, owner" \
  && ! grep -qF "has no id: field" <<<"$out" \
  && ! grep -qF "nested_key" <<<"$out" \
  && ! grep -qF "foo" <<<"$out" \
  && ok "case 21c: foreign keys (case-sensitive, deduplicated, quoted) are refused; nested and body lines pass" \
  || bad "case 21c: foreign keys (rc=$rc out=$out)"

# 21d. Card carrying all 23 built-in KNOWN_FRONTMATTER_KEYS passes exit 0 with empty stdout.
s21d="$t/fk-d"; make_store "$s21d"
cat >"$s21d/backlog/tasks/task-1 - all-known.md" <<'EOF'
---
id: TASK-1
title: All known keys
status: To Do
assignee: [alice]
reporter: bob
created_date: '2026-01-01'
updated_date: '2026-01-02'
due_date: '2026-02-01'
labels: [x]
milestone: m1
dependencies: []
references: []
documentation: []
modified_files: []
parent_task_id: TASK-0
priority: medium
type: feature
project: fixture-app
ordinal: 10
merged_into: TASK-0
trigger: 'owner:test'
trigger_note: 'note'
blocked_on: []
---
EOF
out=$("$LINT" --store "$s21d" 2>&1); rc=$?
silent && ok "case 21d: card carrying all 23 built-in KNOWN_FRONTMATTER_KEYS passes exit 0" \
  || bad "case 21d: all known keys (rc=$rc out=$out)"

# 21e. SYG_BACKLOG_EXTRA_KEYS (env and .claude/seyag.toml) allows listed keys and nested sub-keys while refusing others; env overrides config.
s21e="$t/fk-e"; make_store "$s21e"
cat >"$s21e/backlog/tasks/task-1 - extra-ok.md" <<'EOF'
---
id: TASK-1
title: Extra allowed keys
status: To Do
priority: medium
component: core
field_updated_at:
  priority: "2026-01-01"
---
EOF
out_ok=$(SYG_BACKLOG_EXTRA_KEYS="component,field_updated_at" "$LINT" --store "$s21e" 2>&1); rc_ok=$?
cat >"$s21e/backlog/tasks/task-2 - extra-bad.md" <<'EOF'
---
id: TASK-2
title: Extra plus unlisted foreign key
status: To Do
priority: medium
component: core
state: open
---
EOF
out_env=$(SYG_BACKLOG_EXTRA_KEYS="component,field_updated_at" "$LINT" --store "$s21e" 2>&1); rc_env=$?
mkdir -p "$t/proj21e/.claude"
printf 'syg_backlog_extra_keys = "component,field_updated_at"\n' >"$t/proj21e/.claude/seyag.toml"
out_cfg=$(CLAUDE_PROJECT_DIR="$t/proj21e" "$LINT" --store "$s21e" 2>&1); rc_cfg=$?
s21e2="$t/fk-e2"; make_store "$s21e2"
cat >"$s21e2/backlog/tasks/task-1 - override.md" <<'EOF'
---
id: TASK-1
title: Env override test
status: To Do
priority: medium
component: core
other: yes
---
EOF
out_ovr=$(CLAUDE_PROJECT_DIR="$t/proj21e" SYG_BACKLOG_EXTRA_KEYS="other" "$LINT" --store "$s21e2" 2>&1); rc_ovr=$?
ok21e=1
[ "$rc_ok" = 0 ] && [ -z "$out_ok" ] || ok21e=0
out="$out_env"
[ "$rc_env" = 1 ] \
  && has "$P/task-2 - extra-bad.md: foreign frontmatter key(s): state" \
  && ! grep -qF "task-1 - extra-ok.md" <<<"$out_env" \
  || ok21e=0
out="$out_cfg"
[ "$rc_cfg" = 1 ] \
  && has "$P/task-2 - extra-bad.md: foreign frontmatter key(s): state" \
  && ! grep -qF "task-1 - extra-ok.md" <<<"$out_cfg" \
  || ok21e=0
out="$out_ovr"
[ "$rc_ovr" = 1 ] \
  && has "$P/task-1 - override.md: foreign frontmatter key(s): component" \
  && ! grep -qF "other" <<<"$out_ovr" \
  || ok21e=0
[ "$ok21e" = 1 ] \
  && ok "case 21e: SYG_BACKLOG_EXTRA_KEYS (env and config) allows listed keys and nested sub-keys while refusing others" \
  || bad "case 21e: SYG_BACKLOG_EXTRA_KEYS (ok=$rc_ok/$out_ok env=$rc_env/$out_env cfg=$rc_cfg/$out_cfg ovr=$rc_ovr/$out_ovr)"

# 22. blocked_on: entry shape validation (<repo>:TASK-N | owner:"TEXT" | event:"TEXT").
# 22a. Valid blocked_on forms, empty forms, owner on In Progress/Done, and prose blockers exit 0.
s22a="$t/store-blocked-valid"
make_store "$s22a"
cat >"$s22a/backlog/tasks/task-1 - foreign-tasks.md" <<'EOF'
---
id: TASK-1
title: Foreign repo tasks
status: To Do
priority: medium
blocked_on:
  - other-repo:TASK-42
  - my.repo_1:BUG-7.2
---
EOF
cat >"$s22a/backlog/tasks/task-2 - quoted-owner-event.md" <<'EOF'
---
id: TASK-2
title: Quoted owner and event
status: To Do
priority: medium
blocked_on:
  - owner:"pick the export format"
  - event:"upstream 2.1 tagged"
---
EOF
cat >"$s22a/backlog/tasks/task-3 - unquoted-single-word.md" <<'EOF'
---
id: TASK-3
title: Single-word unquoted owner and event
status: To Do
priority: low
blocked_on:
  - owner:approve
  - event:release
---
EOF
printf -- '---\nid: TASK-4\ntitle: Tab after dash\nstatus: To Do\npriority: low\nblocked_on:\n  -\tother-repo:TASK-42\n---\n' >"$s22a/backlog/tasks/task-4 - tab-after-dash.md"
cat >"$s22a/backlog/tasks/task-5 - flow-list.md" <<'EOF'
---
id: TASK-5
title: Inline flow list
status: To Do
priority: low
blocked_on: [other-repo:TASK-1, owner:"choose one"]
---
EOF
cat >"$s22a/backlog/tasks/task-6 - empty-flow.md" <<'EOF'
---
id: TASK-6
title: Empty flow list
status: To Do
priority: low
blocked_on: []
---
EOF
cat >"$s22a/backlog/tasks/task-7 - bare-key.md" <<'EOF'
---
id: TASK-7
title: Bare blocked_on followed by another key
status: To Do
priority: low
blocked_on:
labels:
  - sample
---
EOF
cat >"$s22a/backlog/tasks/task-8 - null-val.md" <<'EOF'
---
id: TASK-8
title: Null blocked_on
status: To Do
priority: low
blocked_on: null
---
EOF
cat >"$s22a/backlog/tasks/task-9 - tilde-val.md" <<'EOF'
---
id: TASK-9
title: Tilde blocked_on
status: To Do
priority: low
blocked_on: ~
---
EOF
cat >"$s22a/backlog/tasks/task-10 - comment-header.md" <<'EOF'
---
id: TASK-10
title: Comment on blocked_on header
status: To Do
priority: low
blocked_on: # wait list
  - other-repo:TASK-9
---
EOF
cat >"$s22a/backlog/tasks/task-11 - owner-in-progress.md" <<'EOF'
---
id: TASK-11
title: Owner blocker while In Progress
status: In Progress
priority: medium
blocked_on:
  - owner:"confirm naming"
---
EOF
cat >"$s22a/backlog/tasks/task-12 - owner-done.md" <<'EOF'
---
id: TASK-12
title: Owner blocker on Done card
status: Done
blocked_on:
  - owner:"retro signoff"
---
EOF
cat >"$s22a/backlog/tasks/task-13 - prose-blocker.md" <<'EOF'
---
id: TASK-13
title: Prose mentions a blocker only
status: In Progress
priority: low
---

Waiting on owner: pick a name and blocked_on:
- plain text here
EOF
cat >"$s22a/backlog/tasks/task-14 - scalar-valid.md" <<'EOF'
---
id: TASK-14
title: Single-entry scalar blocked_on
status: To Do
priority: low
blocked_on: other-repo:TASK-42
---
EOF
cat >"$s22a/backlog/tasks/task-15 - null-cap.md" <<'EOF'
---
id: TASK-15
title: Capitalized Null blocked_on
status: To Do
priority: low
blocked_on: Null
---
EOF
cat >"$s22a/backlog/tasks/task-16 - null-upper.md" <<'EOF'
---
id: TASK-16
title: Uppercase NULL blocked_on
status: To Do
priority: low
blocked_on: NULL
---
EOF
out22a=$("$LINT" --store "$s22a" 2>&1); rc22a=$?
[ "$rc22a" = 0 ] && [ -z "$out22a" ] \
  && ok "case 22a: valid blocked_on forms, empty forms, owner on open/done, and prose blockers exit 0 with empty stdout" \
  || bad "case 22a: valid blocked_on store (rc=$rc22a out=$out22a)"

# 22b. Malformed blocked_on entries are each rejected with the expected reason substring.
s22b="$t/store-blocked-bad"
make_store "$s22b"
cat >"$s22b/backlog/tasks/task-1 - empty-block.md" <<'EOF'
---
id: TASK-1
title: Empty block entry
status: To Do
priority: low
blocked_on:
  -
---
EOF
cat >"$s22b/backlog/tasks/task-2 - comment-block.md" <<'EOF'
---
id: TASK-2
title: Comment-only block entry
status: To Do
priority: low
blocked_on:
  -   # note
---
EOF
cat >"$s22b/backlog/tasks/task-3 - empty-flow-item.md" <<'EOF'
---
id: TASK-3
title: Empty flow-list entry
status: To Do
priority: low
blocked_on: [other-repo:TASK-1, ]
---
EOF
cat >"$s22b/backlog/tasks/task-4 - bare-task.md" <<'EOF'
---
id: TASK-4
title: Bare task id
status: To Do
priority: low
blocked_on:
  - TASK-42
---
EOF
cat >"$s22b/backlog/tasks/task-5 - space-colon.md" <<'EOF'
---
id: TASK-5
title: Space after colon
status: To Do
priority: low
blocked_on:
  - other-repo: TASK-42
---
EOF
cat >"$s22b/backlog/tasks/task-6 - owner-spaces.md" <<'EOF'
---
id: TASK-6
title: Unquoted owner spaces
status: To Do
priority: low
blocked_on:
  - owner: pick a name
---
EOF
cat >"$s22b/backlog/tasks/task-7 - event-spaces.md" <<'EOF'
---
id: TASK-7
title: Unquoted event spaces
status: To Do
priority: low
blocked_on:
  - event:vendor ships fix
---
EOF
cat >"$s22b/backlog/tasks/task-8 - empty-owner.md" <<'EOF'
---
id: TASK-8
title: Empty owner text
status: To Do
priority: low
blocked_on:
  - owner:""
---
EOF
cat >"$s22b/backlog/tasks/task-9 - empty-event.md" <<'EOF'
---
id: TASK-9
title: Empty event text
status: To Do
priority: low
blocked_on:
  - event:
---
EOF
cat >"$s22b/backlog/tasks/task-10 - unknown-prefix.md" <<'EOF'
---
id: TASK-10
title: Unknown prefix
status: To Do
priority: low
blocked_on:
  - foo:bar
---
EOF
cat >"$s22b/backlog/tasks/task-11 - plain-spaces.md" <<'EOF'
---
id: TASK-11
title: Plain unquoted text with spaces
status: To Do
priority: low
blocked_on:
  - plain text here
---
EOF
cat >"$s22b/backlog/tasks/task-12 - trailing-comment-block.md" <<'EOF'
---
id: TASK-12
title: Trailing comments in block list
status: To Do
priority: low
blocked_on:
  - other-repo:TASK-1 # note
  - owner:"pick one" # note
---
EOF
cat >"$s22b/backlog/tasks/task-13 - trailing-comment-flow.md" <<'EOF'
---
id: TASK-13
title: Trailing comment on flow list
status: To Do
priority: low
blocked_on: [other-repo:TASK-1] # note
---
EOF
cat >"$s22b/backlog/tasks/task-14 - trailing-comment-scalar.md" <<'EOF'
---
id: TASK-14
title: Trailing comment on scalar entry
status: To Do
priority: low
blocked_on: other-repo:TASK-1 # note
---
EOF
cat >"$s22b/backlog/tasks/task-15 - scalar-bad.md" <<'EOF'
---
id: TASK-15
title: Malformed scalar entry
status: To Do
priority: low
blocked_on: TASK-42
---
EOF
cat >"$s22b/backlog/tasks/task-16 - mixed-case-owner.md" <<'EOF'
---
id: TASK-16
title: Mixed-case owner prefix
status: To Do
priority: low
blocked_on:
  - Owner:"x"
---
EOF
cat >"$s22b/backlog/tasks/task-17 - mixed-case-event.md" <<'EOF'
---
id: TASK-17
title: Uppercase event prefix
status: To Do
priority: low
blocked_on:
  - EVENT:"x"
---
EOF
cat >"$s22b/backlog/tasks/task-18 - unclosed-quote-owner.md" <<'EOF'
---
id: TASK-18
title: Unclosed quote in owner text
status: To Do
priority: low
blocked_on:
  - owner:"word
---
EOF
cat >"$s22b/backlog/tasks/task-19 - unclosed-quote-event.md" <<'EOF'
---
id: TASK-19
title: Unclosed quote in event text
status: To Do
priority: low
blocked_on:
  - event:'word
---
EOF
cat >"$s22b/backlog/tasks/task-20 - duplicate-key.md" <<'EOF'
---
id: TASK-20
title: Duplicate blocked_on keys
status: To Do
priority: low
blocked_on: [other-repo:TASK-1]
blocked_on: [TASK-99]
---
EOF
cat >"$s22b/backlog/tasks/task-21 - plain-hash-block.md" <<'EOF'
---
id: TASK-21
title: Plain scalar with hash in block list
status: To Do
priority: low
blocked_on:
  - owner:"pick #1"
---
EOF
cat >"$s22b/backlog/tasks/task-22 - plain-hash-scalar.md" <<'EOF'
---
id: TASK-22
title: Plain scalar with hash as single value
status: To Do
priority: low
blocked_on: owner:"pick #1"
---
EOF
cat >"$s22b/backlog/tasks/task-23 - plain-comma-flow.md" <<'EOF'
---
id: TASK-23
title: Plain scalar with comma in flow list
status: To Do
priority: low
blocked_on: [other-repo:TASK-1, owner:"choose, one"]
---
EOF
cat >"$s22b/backlog/tasks/task-24 - plain-colon-space.md" <<'EOF'
---
id: TASK-24
title: Plain scalar with colon space
status: To Do
priority: low
blocked_on:
  - owner:"a: b"
---
EOF
cat >"$s22b/backlog/tasks/task-25 - none-val.md" <<'EOF'
---
id: TASK-25
title: Unquoted none value
status: To Do
priority: low
blocked_on: none
---
EOF
cat >"$s22b/backlog/tasks/task-26 - quoted-empty-list.md" <<'EOF'
---
id: TASK-26
title: Quoted empty list string
status: To Do
priority: low
blocked_on: "[]"
---
EOF
cat >"$s22b/backlog/tasks/task-27 - dash-no-space.md" <<'EOF'
---
id: TASK-27
title: Block item missing space after dash
status: To Do
priority: low
blocked_on:
  -other-repo:TASK-1
---
EOF
cat >"$s22b/backlog/tasks/task-28 - duplicate-valid-keys.md" <<'EOF'
---
id: TASK-28
title: Duplicate blocked_on keys with valid entries
status: To Do
priority: low
blocked_on: [other-repo:TASK-1]
blocked_on: [other-repo:TASK-2]
---
EOF
cat >"$s22b/backlog/tasks/task-29 - whole-quoted-block.md" <<'EOF'
---
id: TASK-29
title: Whole-entry quoted forms in block list
status: To Do
priority: low
blocked_on:
  - "owner:pick a name"
  - 'event:it''s ready'
  - "owner:pick #1"
  - "owner:a: b"
---
EOF
cat >"$s22b/backlog/tasks/task-30 - whole-quoted-scalar.md" <<'EOF'
---
id: TASK-30
title: Whole-entry quoted scalar with hash
status: To Do
priority: low
blocked_on: "owner:pick #1"
---
EOF
cat >"$s22b/backlog/tasks/task-31 - whole-quoted-flow.md" <<'EOF'
---
id: TASK-31
title: Whole-entry quoted item in flow list
status: To Do
priority: low
blocked_on: [other-repo:TASK-1, "owner:pick a name"]
---
EOF
cat >"$s22b/backlog/tasks/task-32 - mixed-case-null.md" <<'EOF'
---
id: TASK-32
title: Mixed-case nUlL value
status: To Do
priority: low
blocked_on: nUlL
---
EOF
out22b=$("$LINT" --store "$s22b" 2>&1); rc22b=$?
b22_bad=0
if [ "$rc22b" != 1 ]; then
  b22_bad=1
fi
for spec in \
  "task-1 - empty-block.md|empty entry" \
  "task-2 - comment-block.md|trailing comment" \
  "task-3 - empty-flow-item.md|empty entry" \
  "task-4 - bare-task.md|task id with no repo prefix" \
  "task-5 - space-colon.md|space after the colon" \
  "task-6 - owner-spaces.md|unquoted text with spaces" \
  "task-7 - event-spaces.md|unquoted text with spaces" \
  "task-8 - empty-owner.md|with no text" \
  "task-9 - empty-event.md|with no text" \
  "task-10 - unknown-prefix.md|unknown form" \
  "task-11 - plain-spaces.md|unquoted entry with spaces" \
  "task-12 - trailing-comment-block.md|trailing comment" \
  "task-13 - trailing-comment-flow.md|trailing comment" \
  "task-14 - trailing-comment-scalar.md|trailing comment" \
  "task-15 - scalar-bad.md|task id with no repo prefix" \
  "task-16 - mixed-case-owner.md|unknown form" \
  "task-17 - mixed-case-event.md|unknown form" \
  "task-18 - unclosed-quote-owner.md|unclosed quote" \
  "task-19 - unclosed-quote-event.md|unclosed quote" \
  "task-20 - duplicate-key.md|duplicate blocked_on: key" \
  "task-20 - duplicate-key.md|task id with no repo prefix" \
  "task-21 - plain-hash-block.md|trailing comment" \
  "task-22 - plain-hash-scalar.md|trailing comment" \
  "task-23 - plain-comma-flow.md|unclosed quote" \
  "task-23 - plain-comma-flow.md|unknown form" \
  "task-24 - plain-colon-space.md|\": \"" \
  "task-25 - none-val.md|unknown form" \
  "task-26 - quoted-empty-list.md|quote only the text" \
  "task-27 - dash-no-space.md|missing space after '-'" \
  "task-28 - duplicate-valid-keys.md|duplicate blocked_on: key" \
  "task-30 - whole-quoted-scalar.md|quote only the text" \
  "task-31 - whole-quoted-flow.md|quote only the text" \
  "task-32 - mixed-case-null.md|unknown form"; do
  file="${spec%%|*}"
  reason="${spec#*|}"
  if [ "$reason" = "duplicate blocked_on: key" ]; then
    if ! grep -qF "backlog-lint: backlog/tasks/$file: $reason" <<<"$out22b"; then
      b22_bad=1
      bad "case 22b: missing '$reason' finding for $file"
    fi
  elif ! grep -qF "backlog-lint: backlog/tasks/$file: malformed blocked_on entry" <<<"$out22b" \
    || ! grep -qF "$reason" <<<"$(grep -F "backlog/tasks/$file:" <<<"$out22b")"; then
    b22_bad=1
    bad "case 22b: missing '$reason' finding for $file"
  fi
done
n22b_t12=$(grep -c '^backlog-lint: backlog/tasks/task-12 - trailing-comment-block.md: malformed blocked_on entry.*trailing comment' <<<"$out22b")
if [ "$n22b_t12" != 2 ]; then
  b22_bad=1
  bad "case 22b: expected 2 trailing comment findings for task-12, got $n22b_t12"
fi
n22b_t29=$(grep -c '^backlog-lint: backlog/tasks/task-29 - whole-quoted-block.md: malformed blocked_on entry.*quote only the text' <<<"$out22b")
if [ "$n22b_t29" != 4 ]; then
  b22_bad=1
  bad "case 22b: expected 4 quote only the text findings for task-29, got $n22b_t29"
fi
[ "$b22_bad" = 0 ] \
  && ok "case 22b: malformed blocked_on entries are rejected with expected reasons" \
  || bad "case 22b: malformed blocked_on output (rc=$rc22b out=$out22b)"

# 22c. Mixed valid and invalid store reports only invalid cards and counts distinct files.
s22c="$t/store-blocked-mixed"
make_store "$s22c"
cat >"$s22c/backlog/tasks/task-1 - valid-a.md" <<'EOF'
---
id: TASK-1
title: Valid blocked_on A
status: To Do
priority: medium
blocked_on:
  - other-repo:TASK-10
---
EOF
cat >"$s22c/backlog/tasks/task-2 - valid-b.md" <<'EOF'
---
id: TASK-2
title: Valid blocked_on B
status: To Do
priority: medium
blocked_on:
  - owner:"pick one"
---
EOF
cat >"$s22c/backlog/tasks/task-3 - invalid-two.md" <<'EOF'
---
id: TASK-3
title: Two malformed entries in one file
status: To Do
priority: medium
blocked_on:
  - TASK-99
  - foo:bar
---
EOF
out22c=$("$LINT" --store "$s22c" 2>&1); rc22c=$?
n22c=$(grep -c '^backlog-lint: backlog/tasks/task-3 - invalid-two.md: malformed blocked_on entry' <<<"$out22c")
[ "$rc22c" = 1 ] \
  && [ "$n22c" = 2 ] \
  && ! grep -qF 'task-1 - valid-a.md' <<<"$out22c" \
  && ! grep -qF 'task-2 - valid-b.md' <<<"$out22c" \
  && grep -qxF 'backlog-lint: 1 task file(s) have malformed blocked_on entries: expected <repo>:TASK-N | owner:"TEXT" | event:"TEXT"' <<<"$out22c" \
  && ok "case 22c: mixed valid and invalid store reports only invalid cards and counts distinct files" \
  || bad "case 22c: mixed store (rc=$rc22c n=$n22c out=$out22c)"

# 22d. Card missing priority with malformed blocked_on reports both findings and summaries.
s22d="$t/store-blocked-and-priority"
make_store "$s22d"
cat >"$s22d/backlog/tasks/task-1 - both.md" <<'EOF'
---
id: TASK-1
title: Missing priority and malformed blocked_on
status: To Do
blocked_on: [TASK-99]
---
EOF
out22d=$("$LINT" --store "$s22d" 2>&1); rc22d=$?
[ "$rc22d" = 1 ] \
  && grep -qF 'backlog-lint: backlog/tasks/task-1 - both.md: status "To Do" has no priority' <<<"$out22d" \
  && grep -qF 'backlog-lint: backlog/tasks/task-1 - both.md: malformed blocked_on entry' <<<"$out22d" \
  && grep -qF 'task file(s) need a priority' <<<"$out22d" \
  && grep -qF 'task file(s) have malformed blocked_on entries' <<<"$out22d" \
  && ok "case 22d: card missing priority with malformed blocked_on reports both findings and summaries" \
  || bad "case 22d: missing priority with malformed blocked_on (rc=$rc22d out=$out22d)"

exit "$fail"
