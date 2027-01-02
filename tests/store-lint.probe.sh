#!/usr/bin/env bash
# Probe for tests/store-lint.sh (the backlog-only direct path's store lint): clean store passes
# silently, a coupling token (spaced form too) in a committed task body fails with
# coupling-lint's output, a priority-less To Do task fails with backlog-lint's output, a vendored
# path licensed by the allowlist passes while an unlicensed hit of a second token fails,
# untracked non-ignored files are caught while gitignored files are skipped, and the live repo
# store passes.
# Usage: tests/store-lint.probe.sh   (from anywhere)
set -uo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export PYTHONDONTWRITEBYTECODE=1

fail=0
ok() { echo "ok:   $1"; }
bad() { echo "FAIL: $1"; fail=1; }

t=$(mktemp -d)
trap 'rm -rf "$t"' EXIT
# Hermetic config: no user or project seyag config file reaches the lint.
mkdir -p "$t/xdg" "$t/home" "$t/noproj"
export XDG_CONFIG_HOME="$t/xdg" HOME="$t/home" CLAUDE_PROJECT_DIR="$t/noproj"
unset SYG_CONFIG
unset SYG_BACKLOG_PRIORITY_STATUSES
unset SYG_BACKLOG_DEFERRED_STATUSES SYG_BACKLOG_DONE_OPEN_STATUSES SYG_BACKLOG_NOTES_CHECK SYG_BACKLOG_EXTRA_KEYS

fx="$t/repo"
mkdir -p "$fx/tests" "$fx/plugins/seyag/bin" "$fx/plugins/seyag/lib" "$fx/backlog/tasks"
cp "$REPO/tests/store-lint.sh" "$REPO/tests/coupling-lint.probe.sh" "$fx/tests/"
# One licensed hit (token built at runtime), so the clean case exercises the allowlist;
# case e covers the empty allowlist.
tok="Li""la"
echo "owner: $tok" >"$fx/notes.txt"
echo "$tok:notes.txt" >"$fx/tests/coupling-allowlist.txt"
cp "$REPO/plugins/seyag/bin/backlog-lint" "$fx/plugins/seyag/bin/"
cp "$REPO/plugins/seyag/lib/config_env.py" "$fx/plugins/seyag/lib/"
cp "$REPO/plugins/seyag/lib/backlog_notes.py" "$fx/plugins/seyag/lib/"
cat >"$fx/backlog/config.yml" <<'CFG'
project: fixture-app
task_prefix: "task"
default_status: "To Do"
statuses:
  - To Do
  - Done
CFG
cat >"$fx/backlog/tasks/task-1 - fine.md" <<'TASK'
---
id: task-1
title: fine
status: To Do
priority: medium
---

A plain body.
TASK
git -C "$fx" init -q
git -C "$fx" config user.name probe
git -C "$fx" config user.email probe@example.invalid
git -C "$fx" add -A
git -C "$fx" commit -q -m fixture

# a. clean store -> exit 0, no output.
out=$(bash "$fx/tests/store-lint.sh" 2>&1); rc=$?
[ "$rc" = 0 ] && [ -z "$out" ] \
  && ok "case a: clean store exits 0 with no output" \
  || bad "case a: clean store (rc=$rc out=$out)"

# b. a committed task body carrying a coupling token (built above) -> coupling-lint failure.
cat >"$fx/backlog/tasks/task-2 - coupled.md" <<TASK
---
id: task-2
title: coupled
status: To Do
priority: low
---

Ask $tok about this.
TASK
git -C "$fx" add -A
git -C "$fx" commit -q -m coupled
out=$(bash "$fx/tests/store-lint.sh" 2>&1); rc=$?
[ "$rc" = 1 ] && [[ $out == *"NEW COUPLING"* ]] && [[ $out == *"task-2 - coupled.md"* ]] \
  && [[ $out == *"store-lint: coupling-lint failed"* ]] \
  && ok "case b: coupling token fails with coupling-lint output and the task path" \
  || bad "case b: coupling token (rc=$rc out=$out)"
git -C "$fx" reset -q --hard HEAD~1

# c. a To Do task with no priority (no token) -> backlog-lint failure.
cat >"$fx/backlog/tasks/task-3 - unprioritized.md" <<'TASK'
---
id: task-3
title: unprioritized
status: To Do
---

No priority here.
TASK
git -C "$fx" add -A
git -C "$fx" commit -q -m unprioritized
out=$(bash "$fx/tests/store-lint.sh" 2>&1); rc=$?
[ "$rc" = 1 ] && [[ $out == *"has no priority"* ]] \
  && [[ $out == *"store-lint: backlog-lint failed"* ]] \
  && ok "case c: priority-less task fails with backlog-lint output" \
  || bad "case c: priority-less task (rc=$rc out=$out)"

git -C "$fx" reset -q --hard HEAD~1

# e. an empty allowlist with no hits passes silently (coupling-lint once died on `set -u` here).
git -C "$fx" rm -q notes.txt
: >"$fx/tests/coupling-allowlist.txt"
git -C "$fx" add -A
git -C "$fx" commit -q -m empty-allowlist
out=$(bash "$fx/tests/store-lint.sh" 2>&1); rc=$?
[ "$rc" = 0 ] && [ -z "$out" ] \
  && ok "case e: empty allowlist, no hits: exits 0 with no output" \
  || bad "case e: empty allowlist (rc=$rc out=$out)"

# f. a vendored path licensed by the allowlist passes; an unlicensed hit of a second token fails;
#    a spaced-form hit (any case) fails with NEW COUPLING, and a licensed spaced path passes.
f_base=$(git -C "$fx" rev-parse HEAD)
tok2="deck-""platform"
mkdir -p "$fx/.claude/hooks"
echo "# from $tok2" >"$fx/.claude/hooks/vendored.sh"
echo "$tok2:.claude/hooks/vendored.sh" >>"$fx/tests/coupling-allowlist.txt"
git -C "$fx" add -A
git -C "$fx" commit -q -m vendored
out=$(bash "$fx/tests/store-lint.sh" 2>&1); rc=$?
[ "$rc" = 0 ] && [ -z "$out" ] \
  && ok "case f: licensed vendored path exits 0 with no output" \
  || bad "case f: licensed vendored path (rc=$rc out=$out)"
echo "$tok2" >"$fx/notes2.txt"
git -C "$fx" add -A
git -C "$fx" commit -q -m unlicensed
out=$(bash "$fx/tests/store-lint.sh" 2>&1); rc=$?
[ "$rc" = 1 ] && grep -Fxq -- "FAIL: NEW COUPLING: $tok2 in notes2.txt (1 hits)" <<<"$out" \
  && ok "case f: unlicensed second-token hit fails with NEW COUPLING" \
  || bad "case f: unlicensed second-token hit (rc=$rc out=$out)"
git -C "$fx" reset -q --hard "$f_base"
tok3="deck ""platform"   # spaced form; split so this tracked file carries no hit
echo "Deck ""Platform B" >"$fx/notes3.txt"
git -C "$fx" add -A
git -C "$fx" commit -q -m spaced
out=$(bash "$fx/tests/store-lint.sh" 2>&1); rc=$?
[ "$rc" = 1 ] && grep -Fxq -- "FAIL: NEW COUPLING: $tok3 in notes3.txt (1 hits)" <<<"$out" \
  && ok "case f: spaced-form hit (any case) fails with NEW COUPLING" \
  || bad "case f: spaced-form hit (rc=$rc out=$out)"
printf '%s:%s\n' "$tok3" notes3.txt >>"$fx/tests/coupling-allowlist.txt"
git -C "$fx" add -A
git -C "$fx" commit -q -m spaced-licensed
out=$(bash "$fx/tests/store-lint.sh" 2>&1); rc=$?
[ "$rc" = 0 ] && [ -z "$out" ] \
  && ok "case f: licensed spaced-form path exits 0 with no output" \
  || bad "case f: licensed spaced-form path (rc=$rc out=$out)"
git -C "$fx" reset -q --hard "$f_base"

# g. untracked non-ignored files carrying coupling tokens fail with NEW COUPLING (including in
#    new subdirectories), while a gitignored file carrying a coupling token is skipped.
cat >"$fx/backlog/tasks/task-4 - untracked.md" <<TASK
---
id: task-4
title: untracked
status: To Do
priority: low
---

Ask $tok about this.
TASK
mkdir -p "$fx/newdir"
echo "Notes for $tok2." >"$fx/newdir/leak.md"
printf '%s\n' 'ignored-leak.md' >"$fx/.gitignore"
echo "Ask $tok about this." >"$fx/ignored-leak.md"

out=$(bash "$fx/tests/store-lint.sh" 2>&1); rc=$?
if [ "$rc" = 1 ] \
  && grep -Fxq -- "FAIL: NEW COUPLING: $tok in backlog/tasks/task-4 - untracked.md (1 hits)" <<<"$out" \
  && grep -Fxq -- "FAIL: NEW COUPLING: $tok2 in newdir/leak.md (1 hits)" <<<"$out" \
  && ! grep -qF "ignored-leak.md" <<<"$out" \
  && ! grep -qF "backlog-lint failed" <<<"$out"; then
  ok "case g: untracked non-ignored files fail with NEW COUPLING and gitignored file is skipped"
else
  bad "case g: untracked non-ignored files (rc=$rc out=$out)"
fi

rm -f "$fx/backlog/tasks/task-4 - untracked.md" "$fx/newdir/leak.md"
rmdir "$fx/newdir"
out=$(bash "$fx/tests/store-lint.sh" 2>&1); rc=$?
if [ "$rc" = 0 ] && [ -z "$out" ]; then
  ok "case g: gitignored file with coupling token exits 0 with no output"
else
  bad "case g: gitignored file (rc=$rc out=$out)"
fi
rm -f "$fx/.gitignore" "$fx/ignored-leak.md"

# d. the live repo store passes silently. It runs last, after g, because it reads the live repo,
#    not the fixture the lettered cases mutate.
out=$(bash "$REPO/tests/store-lint.sh" 2>&1); rc=$?
[ "$rc" = 0 ] && [ -z "$out" ] \
  && ok "case d: live repo store exits 0 with no output" \
  || bad "case d: live repo store (rc=$rc out=$out)"

exit "$fail"
