#!/bin/bash
# Hermetic probe for plugins/seyag/bin/claude-role (sections 13-22): cap auto-archive, unknown arg,
# due-time Next items, config knobs, age-based auto-archive, over-cap stderr warnings, fence lows,
# review regressions, the SYG_ROLE_SOFT_TARGET soft trim, and stamped-note shapes. Read/write verb,
# --lint, migrate and write-time clock cases live in tests/claude-role.probe.sh (sections 1-17); the
# shared setup is in tests/claude-role-fixture.sh.
# Every run points SYG_ROLE_DIR at a temp dir, with SYG_CONFIG=0 so no user config leaks in.
# Usage: tests/claude-role-archive.probe.sh   (from anywhere)

set -uo pipefail
REPO_TESTS="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CR_TMP_NAME=claude-role-archive-probe
# shellcheck source=tests/claude-role-fixture.sh
. "$REPO_TESTS/claude-role-fixture.sh" || { echo "FAIL: cannot source tests/claude-role-fixture.sh"; exit 1; }

# 13. Auto-archive at the cap: moves oldest stamped notes (with continuation lines) to archive, keeps
# curated bullet, remaining notes, and newly added note.
today=$(date +%F)
d3=$(date -d '-3 days' +%m-%d)
d2=$(date -d '-2 days' +%m-%d)
d1=$(date -d '-1 day' +%m-%d)
python3 - "$roles/arch.md" "$d3" "$d2" "$d1" <<'PY'
import sys
path, d3, d2, d1 = sys.argv[1:5]
n1 = f"- **{d3} 09:00:** oldest note one " + ("a" * 200) + "\n  indented continuation for note one"
n2 = f"- **{d2} 10:00:** middle note two " + ("b" * 200)
n3 = f"- **{d1} 11:00:** newest note three " + ("c" * 200)
open(path, "w").write(
    '---\nrole: "Arch role"\nsyg_role: true\nstatus: "busy"\n---\n\n'
    f'## Charter\n{"x" * 6500}\n\n'
    '## Handoff\n'
    '- Curated non-stamped bullet stays\n'
    f'{n1}\n{n2}\n{n3}\n\n'
    '## Next\n- keep going\n'
)
PY
# Adjust Charter padding using --size so the fixture sits 10 chars below the 10000 cap before the write:
# the new note (~294 chars) then overshoots by more than note one (~272 with its continuation), so
# exactly two notes must move. The base Charter starts well under 9990 (the rendered head, e.g. the
# context line, grows over time); a fixture already past it would skew the count below.
sz_line=$("$CR" --size --file "$roles/arch.md")
cur_n=${sz_line#arch.md: }; cur_n=${cur_n%/10000*}
pad=$((9990 - cur_n))
[ "$pad" -ge 0 ] || bad "auto-archive fixture starts at $cur_n, past 9990: shrink its base Charter"
if [ "$pad" -gt 0 ]; then
    python3 - "$roles/arch.md" "$pad" <<'PY'
import sys
p, k = sys.argv[1], int(sys.argv[2])
s = open(p).read().replace("## Charter\n", "## Charter\n" + ("x" * k), 1)
open(p, "w").write(s)
PY
fi
arch_file="$roles/archive/arch-handoff-archive-$today.md"
out=$("$CR" --note "fresh note added at cap $(printf '%0250d' 0)" --file "$roles/arch.md"); rc=$?
[ $rc = 0 ] && ok "auto-archive write at cap exits 0" || bad "auto-archive rc=$rc out=$out"
grep -q '^- Curated non-stamped bullet stays$' "$roles/arch.md" \
  && grep -q 'fresh note added at cap' "$roles/arch.md" \
  && grep -q 'newest note three' "$roles/arch.md" \
  && ! grep -q 'oldest note one' "$roles/arch.md" \
  && ! grep -q 'middle note two' "$roles/arch.md" \
  && ok "auto-archive keeps curated bullet, un-moved note, and new note" || bad "auto-archive role body: $(grep '^- ' "$roles/arch.md")"
! grep -q 'indented continuation for note one' "$roles/arch.md" \
  && grep -q '^  indented continuation for note one$' "$arch_file" \
  && ok "auto-archive moves continuation line with its note" || bad "auto-archive continuation: $(cat "$arch_file")"
grep -q '^# arch Handoff archive$' "$arch_file" \
  && grep -Eq '^## Moved by claude-role [0-9]{4}-[0-9]{2}-[0-9]{2} [0-9]{2}:[0-9]{2} \(oldest Handoff notes, verbatim, to fit the 10000 cap\)$' "$arch_file" \
  && grep -q "^- \\*\\*${d3} 09:00:\\*\\* oldest note one " "$arch_file" \
  && grep -q "^- \\*\\*${d2} 10:00:\\*\\* middle note two " "$arch_file" \
  && ! grep -q 'newest note three' "$arch_file" \
  && ! grep -q 'Curated non-stamped' "$arch_file" \
  && ok "archive file holds moved notes verbatim under the Moved heading" || bad "archive content: $(cat "$arch_file")"
nl=$'\n'
[[ "$out" =~ ^archived\ 2\ oldest\ Handoff\ notes\ to\ archive/arch-handoff-archive-${today}\.md${nl}arch\.md:\ ([0-9]+)/10000\ chars\ at\ session\ start\ \(rendered,\ not\ wc\ bytes\)$ ]] \
  && [ "${BASH_REMATCH[1]}" -le 10000 ] \
  && ok "auto-archive prints 'archived K ...' before size line with final size <= 10000" || bad "auto-archive stdout: $out"

# --handoff FILE over the cap is still refused, even when the file has stamped notes.
before_arch=$(cat "$roles/arch.md")
before_arch_file=$(cat "$arch_file")
printf '## Handoff\n- replacement %s\n' "$(printf '%01200d' 0)" > "$home/big-h.md"
err=$("$CR" --set --handoff "$home/big-h.md" --file "$roles/arch.md" 2>&1); rc=$?
[ $rc = 1 ] && grep -q 'refused, nothing written' <<< "$err" \
  && [ "$(cat "$roles/arch.md")" = "$before_arch" ] && [ "$(cat "$arch_file")" = "$before_arch_file" ] \
  && ok "--handoff FILE over the cap is refused even when stamped notes exist" || bad "--handoff over cap: rc=$rc $err"
rm "$roles/arch.md" "$arch_file" "$home/big-h.md"

# Second fixture with no stamped notes and a too-long --note is refused, with role file and nonexistent archive untouched.
python3 - "$roles/nonotes.md" <<'PY'
import sys
open(sys.argv[1], "w").write(
    '---\nrole: "NoNotes role"\nsyg_role: true\nstatus: "busy"\n---\n\n'
    f'## Charter\n{"c" * 4800}\n\n'
    f'## Handoff\n- Curated bullet without timestamp {"h" * 3800}\n\n'
    '## Next\n- step\n'
)
PY
before_nn=$(cat "$roles/nonotes.md")
nn_arch="$roles/archive/nonotes-handoff-archive-$today.md"   # case 13 already made $roles/archive, so the file check is the signal
err=$("$CR" --note "$(printf '%0400d' 0)" --file "$roles/nonotes.md" 2>&1); rc=$?
[ $rc = 1 ] && grep -q 'refused, nothing written' <<< "$err" \
  && [ "$(cat "$roles/nonotes.md")" = "$before_nn" ] && [ ! -e "$nn_arch" ] \
  && ok "no-stamped-notes fixture over cap is refused with file and archive untouched" || bad "no-stamped-notes: rc=$rc $err"
rm "$roles/nonotes.md"

# Mixed-stamp Handoffs: the archiver must see all four stamp forms (bold/plain, with or without the
# MM-DD date) and roll the oldest note in document order, not just the bold dated ones.
# Pad a fixture's Charter so it sits just under the 10000 cap before the write: the rendered head
# grows over time, so the fixture is measured, never hard-coded.
pad_under_cap() {
    local f=$1 target=${2:-9990} sz cur pad
    sz=$("$CR" --size --file "$f"); cur=${sz#*: }; cur=${cur%/10000*}
    pad=$((target - cur))
    if [ "$pad" -lt 0 ]; then bad "fixture $(basename "$f") renders at $cur, already past $target"; return 1; fi
    if [ "$pad" -gt 0 ]; then
        python3 - "$f" "$pad" <<'PY'
import sys
p, k = sys.argv[1], int(sys.argv[2])
s = open(p).read().replace("## Charter\n", "## Charter\n" + ("x" * k), 1)
open(p, "w").write(s)
PY
    fi
}

# A soft trim never moves the newest note on disk; this gives a fixture a short one to keep, so the notes above it can move.
add_kept_note() { sed -i 's/^## Next$/- 23:59: short note that stays\n\n&/' "$1"; }
# The regression itself: an OLD PLAIN dated note followed by a NEWER BOLD dated note used to roll
# only the bold one. The first note in document order — here the plain one — must move.
mmdd_stamp=$(date '+%m-%d %H:%M')
python3 - "$roles/mixed.md" "$mmdd_stamp" "$d2" <<'PY'
import sys
path, stamp, d2 = sys.argv[1:4]
open(path, "w").write(
    '---\nrole: "Mixed role"\nsyg_role: true\nstatus: "busy"\n---\n\n'
    f'## Charter\n{"x" * 6500}\n\n'
    '## Handoff\n'
    f'- {d2} 08:00: old plain note {"a" * 400}\n'
    '  indented continuation, archived verbatim\n'
    f'- **{stamp}:** newer bold note {"b" * 400}\n\n'
    '## Next\n- keep going\n'
)
PY
if pad_under_cap "$roles/mixed.md"; then
mixed_arch="$roles/archive/mixed-handoff-archive-$today.md"
out=$("$CR" --note "pushes mixed over the cap $(printf '%0250d' 0)" --file "$roles/mixed.md"); rc=$?
[ $rc = 0 ] && grep -q '^archived 1 oldest Handoff notes' <<< "$out" \
  && ! grep -q 'old plain note' "$roles/mixed.md" \
  && grep -q 'newer bold note' "$roles/mixed.md" \
  && grep -q "^- ${d2} 08:00: old plain note " "$mixed_arch" \
  && grep -q '^  indented continuation, archived verbatim$' "$mixed_arch" \
  && ! grep -q 'newer bold note' "$mixed_arch" \
  && ok "mixed stamps: the oldest (plain) note is archived, the newer bold note stays" \
  || bad "mixed stamps: rc=$rc out=$out arch=$(cat "$mixed_arch" 2>/dev/null)"
[[ "$out" =~ ^archived\ 1\ oldest\ Handoff\ notes\ to\ archive/mixed-handoff-archive-${today}\.md${nl}mixed\.md:\ [0-9]+/10000\ chars\ at\ session\ start\ \(rendered,\ not\ wc\ bytes\)$ ]] \
  && ok "mixed-stamp archive stdout matches the updated size-line shape" || bad "mixed stdout: $out"
fi
rm -f "$roles/mixed.md" "$mixed_arch"
# A file whose notes are ALL plain dated still rolls its oldest, with no cap refusal.
python3 - "$roles/plain.md" "$d3" "$d2" <<'PY'
import sys
path, d3, d2 = sys.argv[1:4]
open(path, "w").write(
    '---\nrole: "Plain role"\nsyg_role: true\nstatus: "busy"\n---\n\n'
    f'## Charter\n{"p" * 6500}\n\n'
    '## Handoff\n'
    f'- {d3} 07:30: plain oldest {"c" * 400}\n'
    f'- {d2} 09:45: plain newer {"d" * 400}\n\n'
    '## Next\n- step\n'
)
PY
if pad_under_cap "$roles/plain.md"; then
plain_arch="$roles/archive/plain-handoff-archive-$today.md"
out=$("$CR" --note "pushes plain over the cap $(printf '%0250d' 0)" --file "$roles/plain.md"); rc=$?
[ $rc = 0 ] && grep -q '^archived 1 oldest Handoff notes' <<< "$out" \
  && grep -q "^- ${d3} 07:30: plain oldest " "$plain_arch" \
  && ! grep -q 'plain oldest' "$roles/plain.md" \
  && grep -q 'plain newer' "$roles/plain.md" \
  && ok "plain-only notes roll the oldest without a cap refusal" || bad "plain-only: rc=$rc out=$out"
fi
rm -f "$roles/plain.md" "$plain_arch"
# Bare-time notes (no MM-DD date), plain and bold, are candidates too: the first one moves.
python3 - "$roles/bare.md" <<'PY'
import sys
open(sys.argv[1], "w").write(
    '---\nrole: "Bare role"\nsyg_role: true\nstatus: "busy"\n---\n\n'
    f'## Charter\n{"q" * 6500}\n\n'
    '## Handoff\n'
    f'- 09:15: bare plain note {"e" * 400}\n'
    f'- **10:30:** bare bold note {"f" * 400}\n\n'
    '## Next\n- step\n'
)
PY
if pad_under_cap "$roles/bare.md"; then
bare_arch="$roles/archive/bare-handoff-archive-$today.md"
out=$("$CR" --note "pushes bare over the cap $(printf '%0250d' 0)" --file "$roles/bare.md"); rc=$?
[ $rc = 0 ] && grep -q '^archived 1 oldest Handoff notes' <<< "$out" \
  && grep -q '^- 09:15: bare plain note ' "$bare_arch" \
  && ! grep -q 'bare plain note' "$roles/bare.md" \
  && grep -q '^- \*\*10:30:\*\* bare bold note' "$roles/bare.md" \
  && ok "bare-time notes (plain and bold) are archive candidates" || bad "bare-time: rc=$rc out=$out"
fi
rm -f "$roles/bare.md" "$bare_arch"
# Non-stamp bullets in the Handoff — a bold word, a "Fix: ..." line — are never rolled.
python3 - "$roles/curated.md" "$d1" <<'PY'
import sys
path, d1 = sys.argv[1:3]
open(path, "w").write(
    '---\nrole: "Curated role"\nsyg_role: true\nstatus: "busy"\n---\n\n'
    f'## Charter\n{"r" * 6500}\n\n'
    '## Handoff\n'
    '- **State**\n'
    '- Fix: parse things later\n'
    f'- {d1} 12:00: the only stamped note {"g" * 400}\n\n'
    '## Next\n- step\n'
)
PY
if pad_under_cap "$roles/curated.md"; then
curated_arch="$roles/archive/curated-handoff-archive-$today.md"
out=$("$CR" --note "pushes curated over the cap $(printf '%0250d' 0)" --file "$roles/curated.md"); rc=$?
[ $rc = 0 ] && grep -q '^archived 1 oldest Handoff notes' <<< "$out" \
  && grep -q '^- \*\*State\*\*$' "$roles/curated.md" \
  && grep -q '^- Fix: parse things later$' "$roles/curated.md" \
  && ! grep -q 'State' "$curated_arch" && ! grep -q 'parse things' "$curated_arch" \
  && grep -q 'the only stamped note' "$curated_arch" \
  && ok "non-stamp bullets stay in the role file; only the stamped note moves" \
  || bad "non-stamp: rc=$rc out=$out arch=$(cat "$curated_arch" 2>/dev/null)"
fi
rm -f "$roles/curated.md" "$curated_arch"

# A --next that pushes the file over the cap archives too; a note lookalike inside a code fence
# in the Handoff is never moved; `## Next steps` is not the Next section.
python3 - "$roles/fence.md" "$d3" <<'PY'
import sys
path, d3 = sys.argv[1:3]
open(path, "w").write(
    '---\nrole: "Fence role"\nsyg_role: true\nstatus: "busy"\n---\n\n'
    f'## Charter\n{"x" * 7000}\n\n'
    '## Handoff\n```\n- **10-30 08:00:** fenced lookalike stays\n- 10-15 12:00: fenced plain lookalike stays\n```\n'
    f'- **{d3} 09:00:** real old note {"r" * 300}\n\n'
    '## Next steps\n- not the Next section\n'
)
PY
sz_line=$("$CR" --size --file "$roles/fence.md")
cur_n=${sz_line#fence.md: }; cur_n=${cur_n%/10000*}
python3 - "$roles/fence.md" "$((9950 - cur_n))" <<'PY'
import sys
p, k = sys.argv[1], int(sys.argv[2])
s = open(p).read().replace("## Charter\n", "## Charter\n" + ("x" * k), 1)
open(p, "w").write(s)
PY
fence_arch="$roles/archive/fence-handoff-archive-$today.md"
out=$("$CR" --next "pushes over the cap $(printf '%0150d' 0)" --file "$roles/fence.md"); rc=$?
[ $rc = 0 ] && grep -q '^archived 1 oldest Handoff notes' <<< "$out" \
  && grep -q 'fenced lookalike stays' "$roles/fence.md" && ! grep -q 'fenced lookalike' "$fence_arch" \
  && grep -q '^- 10-15 12:00: fenced plain lookalike stays$' "$roles/fence.md" \
  && ! grep -q 'fenced plain lookalike' "$fence_arch" \
  && grep -q 'real old note' "$fence_arch" && ! grep -q 'real old note' "$roles/fence.md" \
  && ok "--next over the cap archives the oldest real note and never a fenced lookalike (bold or plain)" || bad "--next archive/fence: rc=$rc $out"
steps_body=$(awk '/^## Next steps$/{s=1;next} /^## /{s=0} s' "$roles/fence.md")
grep -q 'pushes over the cap' <<< "$steps_body" \
  && bad "--next appended into '## Next steps'" || ok "--next ignores '## Next steps' and makes its own ## Next"
grep -qx '## Next' "$roles/fence.md" && ok "--next created an exact ## Next section" || bad "no exact ## Next: $(grep '^## ' "$roles/fence.md")"
rm -f "$roles/fence.md" "$fence_arch"

# A dated -archive- byte copy of a marked role file (`cp`, marker and all) is not a second role: the name skip counts
# it out, since the marker alone cannot tell a copy from the role. --list, --board, --json and --in-person each skip it. A role whose own name merely
# contains -archive- (data-archive-owner.md, role Keeper) still lists. Positive control: the same file
# without -archive- in its name is read as a second role, so the fixture is read at all.
rd=$(mktemp -d "$home/retired.XXXXXX")
printf -- '---\nrole: Real\nsyg_role: true\nstatus: "idle"\n---\n\n## Next\n- step\n\n## In Person\n- Real bullet — unblocks nothing (added 2026-10-01)\n' > "$rd/real.md"
cp "$rd/real.md" "$rd/real-retired-archive-2026-01-01.md"   # a byte copy: marker included
printf -- '---\nrole: Keeper\nsyg_role: true\nstatus: "idle"\n---\n\n## Next\n- step\n' > "$rd/data-archive-owner.md"
out=$(SYG_ROLE_DIR="$rd" "$CR" --list)
[ "$(wc -l <<< "$out")" = 2 ] && grep -qxF $'real\tReal\t\t\t' <<< "$out" && grep -qxF $'data-archive-owner\tKeeper\t\t\t' <<< "$out" \
  && ok "--list: a dated -archive- copy is not a second role; a -archive- role name still lists" || bad "--list archive copy: $out"
board=$(SYG_ROLE_DIR="$rd" "$CR" --board)
grep -q '(real.md,' <<< "$board" && grep -q '(data-archive-owner.md,' <<< "$board" && ! grep -q 'real-retired-archive' <<< "$board" \
  && ok "--board: shows real.md and data-archive-owner.md, not the dated -archive- copy" || bad "--board archive copy: $board"
[ "$(SYG_ROLE_DIR="$rd" "$CR" --json | jq '.roles | length')" = 2 ] \
  && ok "--json: a dated -archive- copy is not a second role" || bad "--json archive copy: $(SYG_ROLE_DIR="$rd" "$CR" --json)"
out=$(SYG_ROLE_DIR="$rd" "$CR" --in-person); rc=$?
[ $rc = 0 ] && grep -q '^Real  (real.md)$' <<< "$out" && [ "$(grep -c 'Real bullet' <<< "$out")" = 1 ] && ! grep -q 'real-retired-archive' <<< "$out" \
  && ok "--in-person: a dated -archive- byte copy is not a second role" || bad "--in-person archive copy: rc=$rc $out"
cp "$rd/real.md" "$rd/real-copy.md"
[ "$(SYG_ROLE_DIR="$rd" "$CR" --list | awk -F'\t' '$2 == "Real"' | wc -l)" = 2 ] \
  && ok "positive control: a copy without -archive- is a second Real row" || bad "positive control: $(SYG_ROLE_DIR="$rd" "$CR" --list)"

# 14. Unknown argument: exit 2, and stderr holds both the error line and a usage line (e.g. claude-role --size).
err_top=$("$CR" --unknown-top 2>&1); rc_top=$?
[ $rc_top = 2 ] && grep -q "claude-role: unknown argument '--unknown-top'" <<< "$err_top" \
  && grep -q "claude-role --size" <<< "$err_top" \
  && ok "unknown top-level argument exits 2 with error and usage on stderr" || bad "unknown top: rc=$rc_top $err_top"
err_set=$("$CR" --set --unknown-sub 2>&1); rc_set=$?
[ $rc_set = 2 ] && grep -q "claude-role --set: unknown argument '--unknown-sub'" <<< "$err_set" \
  && grep -q "claude-role --size" <<< "$err_set" \
  && ok "unknown --set argument exits 2 with error and usage on stderr" || bad "unknown set: rc=$rc_set $err_set"

# 15. Due-time Next items (w1108-30): --next --due with both forms, bad date/time refusals,
# (due already in TEXT refused, --due with both verbs refused, later-today due accepted,
# SessionStart "Due now" lines with SYG_ROLE_NOW_EPOCH before and after, fenced (due …) and
# ## Next steps ignored, --size counting Due now lines, and preamble/usage text.
printf -- '---\nrole: "Due role"\nsyg_role: true\nstatus: "ready"\n---\n\n## Charter\nc\n\n## Next\n- existing step\n' > "$roles/due.md"
"$CR" --next "dispatch round 3" --due "2026-11-08 17:04" --file "$roles/due.md" >/dev/null; rc=$?
[ $rc = 0 ] && grep -qxF -- '- dispatch round 3 (due 2026-11-08 17:04)' "$roles/due.md" \
  && ok "--next --due 'YYYY-MM-DD HH:MM' appends bullet with due date and time" || bad "--next --due datetime: rc=$rc $(cat "$roles/due.md")"
"$CR" --next "date-only step" --due 2026-11-09 --file "$roles/due.md" >/dev/null; rc=$?
[ $rc = 0 ] && grep -qxF -- '- date-only step (due 2026-11-09)' "$roles/due.md" \
  && ok "--next --due YYYY-MM-DD appends bullet with date-only due" || bad "--next --due date: rc=$rc $(cat "$roles/due.md")"

before_due=$(cat "$roles/due.md")
check_due_exit2() {
    local label=$1; shift
    "$CR" "$@" --file "$roles/due.md" 2>/dev/null; local rc=$?
    [ $rc = 2 ] && [ "$(cat "$roles/due.md")" = "$before_due" ] \
      && ok "exit 2 + unchanged: $label" || bad "$label: expected rc=2 and unchanged file, got rc=$rc"
}
check_due_exit2 "--next --due non-leap Feb 29" --next "x" --due "2026-02-29 10:00"
check_due_exit2 "--next --due month 13" --next "x" --due "2026-13-01 10:00"
check_due_exit2 "--next --due hour 24" --next "x" --due "2026-11-08 24:00"
check_due_exit2 "--next --due minute 60" --next "x" --due "2026-11-08 12:60"
check_due_exit2 "--next --due 1-digit hour" --next "x" --due "2026-11-08 9:00"
check_due_exit2 "--need --due with HH:MM" --need "ask" --due "2026-11-08 17:04"
check_due_exit2 "--next TEXT already carrying (due with --due" --next "task (due 2026-11-08)" --due 2026-11-09
check_due_exit2 "--next TEXT already carrying (due without --due" --next "task (due 2026-11-08)"
check_due_exit2 "--due with both --need and --next" --need "ask" --next "step" --due 2026-11-08

today=$(date +%F); fut=$(date -d '+30 min' +%H:%M)
if [ "$(date -d '+30 min' +%F)" = "$today" ]; then
    "$CR" --next "later today step" --due "$today $fut" --file "$roles/due.md" >/dev/null; rc=$?
    [ $rc = 0 ] && grep -qxF -- "- later today step (due $today $fut)" "$roles/due.md" \
      && ok "--next --due accepts a later-today time without tripping future_today" \
      || bad "--next --due later-today: rc=$rc $(cat "$roles/due.md")"
else
    ok "--next --due later-today check skipped within 30 min of midnight"
fi

cat > "$roles/duehook.md" <<'EOF'
---
role: "DueHook role"
status: "idle"
---

## Charter
charter body

## Next
- first due item (due 2026-11-08 17:04) then (due 2026-11-08 23:59)
  1. numbered date-only (due 2026-11-08)
```
- fenced item (due 2020-01-01 00:00)
```
- future item (due 2026-11-09 09:00)

## Next steps
- wrong section item (due 2020-01-01 00:00)
EOF
ep_before=$(date -d '2026-11-07 23:00:00' +%s)
ep_mid=$(date -d '2026-11-08 12:00:00' +%s)
ep_after=$(date -d '2026-11-08 18:00:00' +%s)

out_before=$(echo '{"source":"startup","cwd":"'"$home"'/Projects/duehook"}' | SYG_ROLE_NOW_EPOCH="$ep_before" "$CR")
! grep -q '^Due now (' <<< "$out_before" && ! grep -q '^Do the due item first;' <<< "$out_before" \
  && ok "hook before due time prints no Due now lines" || bad "hook before due: $out_before"

out_mid=$(echo '{"source":"startup","cwd":"'"$home"'/Projects/duehook"}' | SYG_ROLE_NOW_EPOCH="$ep_mid" "$CR")
grep -qxF 'Due now (## Next, due 2026-11-08 00:00): numbered date-only (due 2026-11-08)' <<< "$out_mid" \
  && grep -qxF 'Do the due item first; when done, delete its bullet or drop its (due …) marker.' <<< "$out_mid" \
  && ! grep -q 'Due now (.*first due item' <<< "$out_mid" \
  && ! grep -q 'Due now (.*fenced item' <<< "$out_mid" \
  && ! grep -q 'Due now (.*wrong section' <<< "$out_mid" \
  && ok "hook at midday prints date-only Due now, ignores future, fenced, and ## Next steps" \
  || bad "hook midday: $out_mid"

out_after=$(echo '{"source":"startup","cwd":"'"$home"'/Projects/duehook"}' | SYG_ROLE_NOW_EPOCH="$ep_after" "$CR")
grep -qxF 'Due now (## Next, due 2026-11-08 17:04): first due item (due 2026-11-08 17:04) then (due 2026-11-08 23:59)' <<< "$out_after" \
  && grep -qxF 'Due now (## Next, due 2026-11-08 00:00): numbered date-only (due 2026-11-08)' <<< "$out_after" \
  && grep -qxF 'Do the due item first; when done, delete its bullet or drop its (due …) marker.' <<< "$out_after" \
  && ! grep -q 'Due now (.*fenced item' <<< "$out_after" \
  && ! grep -q 'Due now (.*wrong section' <<< "$out_after" \
  && ! grep -q 'Due now (.*future item' <<< "$out_after" \
  && ok "hook after due time prints both due bullets (first marker wins) and instruction line" \
  || bad "hook after: $out_after"

# Order check: Due now appears after preamble and before the role file's leading ---.
ln_pre=$(awk '/^\[Role\] You are the "DueHook role" session\./{print NR; exit}' <<< "$out_after")
ln_due=$(awk '/^Due now \(/{print NR; exit}' <<< "$out_after")
ln_do=$(awk '/^Do the due item first;/{print NR; exit}' <<< "$out_after")
ln_fm=$(awk '/^---$/{print NR; exit}' <<< "$out_after")
[ -n "$ln_pre" ] && [ -n "$ln_due" ] && [ -n "$ln_do" ] && [ -n "$ln_fm" ] \
  && [ "$ln_pre" -lt "$ln_due" ] && [ "$ln_due" -lt "$ln_do" ] && [ "$ln_do" -lt "$ln_fm" ] \
  && ok "hook places Due now block after preamble and before the role file" \
  || bad "hook Due now order: pre=$ln_pre due=$ln_due do=$ln_do fm=$ln_fm"

# --size counts the Due now lines too.
sz_before=$(SYG_ROLE_NOW_EPOCH="$ep_before" "$CR" --size --file "$roles/duehook.md")
sz_after=$(SYG_ROLE_NOW_EPOCH="$ep_after" "$CR" --size --file "$roles/duehook.md")
u16_before=$(printf '%s\n' "$out_before" | python3 -c 'import sys; print(len(sys.stdin.buffer.read().decode("utf-8").encode("utf-16-le")) // 2)')
u16_after=$(printf '%s\n' "$out_after" | python3 -c 'import sys; print(len(sys.stdin.buffer.read().decode("utf-8").encode("utf-16-le")) // 2)')
[ "$sz_before" = "duehook.md: $u16_before/10000 chars at session start (headroom $((10000 - u16_before)))" ] \
  && [ "$sz_after" = "duehook.md: $u16_after/10000 chars at session start (headroom $((10000 - u16_after)))" ] \
  && [ "$u16_after" -gt "$u16_before" ] \
  && ok "--size counts the Due now lines and matches hook output before and after due time" \
  || bad "--size Due now: before='$sz_before' ($u16_before) after='$sz_after' ($u16_after)"

grep -qF -- '--due "YYYY-MM-DD HH:MM"' <<< "$out_before" \
  && ok "preamble documents --next --due" || bad "preamble --due text missing"
help_due=$("$CR" --help)
grep -qF -- '--due DATE[ HH:MM]' <<< "$help_due" \
  && ok "--help documents --next TEXT [--due DATE[ HH:MM]]" || bad "--help --next --due missing: $help_due"
rm -f "$roles/due.md" "$roles/duehook.md"

# ---- Knobs: defaults, then each configured -----------------------------------------------------
hook() { echo '{"source":"startup","cwd":"'"$home"'/Projects/'"$1"'"}' | "$CR"; }   # hook REPO-FOLDER
u16() { python3 -c 'import sys; print(len(sys.stdin.buffer.read().decode("utf-8").encode("utf-16-le")) // 2)'; }

# Defaults: no context line (and no blank first line), the built-in block, "Needs Owner" / "In Person".
printf -- '---\nrole: "Dflt role"\nsyg_role: true\nstatus: "idle"\n---\n\n## Charter\nc\n' > "$roles/dflt.md"
hook dflt > "$home/dflt.out"
[ "$(sed -n 1p "$home/dflt.out")" = '[Role] You are the "Dflt role" session. Your role file is '"$roles"'/dflt.md; its contents follow.' ] \
  && ok "defaults: hook output starts with the [Role] line (no context line, no blank first line)" || bad "defaults head: $(head -c 120 "$home/dflt.out")"
grep -qF 'writes "## Needs Owner"; add `--in-person`' "$home/dflt.out" && grep -qF 'which writes "## In Person"' "$home/dflt.out" \
  && ok "defaults: the built-in block names Needs Owner and In Person" || bad "defaults block: $(grep -F -- '--need ' "$home/dflt.out")"
"$CR" --need "Default ask" --file "$roles/dflt.md" >/dev/null
"$CR" --need "In-person ask" --in-person --file "$roles/dflt.md" >/dev/null
"$CR" --need "Alias-flag ask" --deck --file "$roles/dflt.md" >/dev/null
[ "$(grep '^## ' "$roles/dflt.md" | paste -sd, -)" = "## Charter,## Needs Owner,## In Person" ] \
  && [ "$(sed -n '/^## In Person/,$p' "$roles/dflt.md" | grep -c '^- ')" = 2 ] \
  && ok "defaults: --need writes ## Needs Owner; --in-person and --deck both write ## In Person" || bad "defaults sections: $(cat "$roles/dflt.md")"
err=$("$CR" --need "x" --in-person --deck --file "$roles/dflt.md" 2>&1); rc=$?
[ $rc = 2 ] && grep -q 'given more than once' <<< "$err" && ok "--in-person and --deck together count as given more than once" || bad "double flag: rc=$rc $err"
err=$("$CR" --set status=ok --in-person --file "$roles/dflt.md" 2>&1); rc=$?
[ $rc = 2 ] && grep -q -- '--in-person requires --need' <<< "$err" && ok "--in-person without --need exits 2" || bad "--in-person alone: rc=$rc $err"
rm "$roles/dflt.md"

# Configured: SYG_ROLE_CONTEXT_LINE + a template file, byte-exact against an expected file. The role
# name carries & and \1 (bash 5.2 expands & in ${t//pat/$v}; sed-style \1 must stay literal), the
# template ends in a blank line, and {unknown} / {{role}} show the single literal pass.
role_name='Amp & \1 role'
printf -- '---\nrole: "%s"\nsyg_role: true\nstatus: "idle"\n---\n\n## Charter\nc\n' "$role_name" > "$roles/cfg.md"
printf 'TPL {role}|{path}|{needs}|{in_person}|{role}\nline & \\1 {unknown} {{role}}\n\n' > "$home/tpl"
{ printf '[Ctx] configured line\n'
  printf 'TPL %s|%s|Asks|Onsite|%s\n' "$role_name" "$roles/cfg.md" "$role_name"
  printf 'line & \\1 {unknown} {%s}\n\n' "$role_name"
  cat "$roles/cfg.md"; } > "$home/cfg.expect"
export_cfg() { SYG_ROLE_CONTEXT_LINE='[Ctx] configured line' SYG_ROLE_PREAMBLE_FILE="$home/tpl" SYG_NEEDS_OWNER_SECTION=Asks SYG_IN_PERSON_SECTION=Onsite "$@"; }
export_cfg bash -c "echo '{\"source\":\"startup\",\"cwd\":\"$home/Projects/cfg\"}' | '$CR'" > "$home/cfg.out"
cmp -s "$home/cfg.out" "$home/cfg.expect" && ok "configured: hook output is byte-exact (context line, substituted template with its trailing blank line, role file)" \
  || bad "configured hook differs: $(diff "$home/cfg.expect" "$home/cfg.out" | head -c 600)"
grep -qF 'TPL Amp & \1 role|' "$home/cfg.out" && ok "configured: a role name with & and \\1 comes through literally" || bad "literal role name: $(sed -n 2p "$home/cfg.out")"
n_hook=$(u16 < "$home/cfg.out")
n_size=$(export_cfg "$CR" --size --file "$roles/cfg.md" | sed 's/^cfg.md: \([0-9]*\)\/.*/\1/')
[ "$n_hook" = "$n_size" ] && ok "configured: --size equals the UTF-16 length of the hook output ($n_size)" || bad "configured size: --size $n_size vs hook $n_hook"
printf 'no trailing newline: {role}' > "$home/tpl2"
{ printf 'no trailing newline: %s' "$role_name"; cat "$roles/cfg.md"; } > "$home/cfg2.expect"
SYG_ROLE_PREAMBLE_FILE="$home/tpl2" bash -c "echo '{\"source\":\"startup\",\"cwd\":\"$home/Projects/cfg\"}' | '$CR'" > "$home/cfg2.out"
cmp -s "$home/cfg2.out" "$home/cfg2.expect" && ok "configured: a template without a final newline is emitted as written" || bad "no-newline template: $(od -c "$home/cfg2.out" | head -3)"
err=$(SYG_ROLE_PREAMBLE_FILE="$home/absent.tpl" bash -c "echo '{\"source\":\"startup\",\"cwd\":\"$home/Projects/cfg\"}' | '$CR'" 2>&1 >"$home/cfg3.out")
grep -qF "claude-role: SYG_ROLE_PREAMBLE_FILE $home/absent.tpl is unreadable; using the built-in text" <<< "$err" \
  && grep -q '^\[Role\] You are the "Amp & \\1 role" session' "$home/cfg3.out" \
  && ok "an unreadable template warns on stderr and falls back to the built-in text" || bad "unreadable template: err=$err out=$(head -c 120 "$home/cfg3.out")"
n_warn=$(grep -cF 'is unreadable; using the built-in text' <<< "$err")
[ "$n_warn" = 1 ] && ok "hook mode warns once about an unreadable template" || bad "unreadable template warned $n_warn times"
rm "$roles/cfg.md"
# A template holding a raw Latin-1 byte (not UTF-8): --size and --set must not crash, and --size
# counts exactly as the hook does (it decodes with errors="replace": one unit per bad byte).
printf 'caf\351 {role}\n\n' > "$home/tpl-latin"
printf -- '---\nrole: "Latin role"\nsyg_role: true\nstatus: "idle"\n---\n' > "$roles/latin.md"
latin_hook=$(echo '{"source":"startup","cwd":"'"$home"'/Projects/latin"}' | SYG_ROLE_PREAMBLE_FILE="$home/tpl-latin" "$CR" | python3 -c 'import sys; print(len(sys.stdin.buffer.read().decode("utf-8", "replace").encode("utf-16-le")) // 2)')
latin_size=$(SYG_ROLE_PREAMBLE_FILE="$home/tpl-latin" "$CR" --size --file "$roles/latin.md" 2>/dev/null); rc=$?
[ $rc = 0 ] && [ "$latin_size" = "latin.md: $latin_hook/10000 chars at session start (headroom $((10000 - latin_hook)))" ] \
  && ok "non-UTF-8 template: --size exits 0 and equals the hook's own measure ($latin_hook)" || bad "latin --size: rc=$rc '$latin_size' vs hook $latin_hook"
latin_set=$(SYG_ROLE_PREAMBLE_FILE="$home/tpl-latin" "$CR" --set status=x --file "$roles/latin.md" 2>&1); rc=$?
latin_after=$(echo '{"source":"startup","cwd":"'"$home"'/Projects/latin"}' | SYG_ROLE_PREAMBLE_FILE="$home/tpl-latin" "$CR" | python3 -c 'import sys; print(len(sys.stdin.buffer.read().decode("utf-8", "replace").encode("utf-16-le")) // 2)')
[ $rc = 0 ] && [ "$latin_set" = "latin.md: $latin_after/10000 chars at session start (rendered, not wc bytes)" ] && grep -q 'status: "x"' "$roles/latin.md" \
  && ok "non-UTF-8 template: --set succeeds and prints the hook's count for the rewritten file" || bad "latin --set: rc=$rc $latin_set"
rm "$roles/latin.md"

# Section knobs drive --need, --need-done, --json (.needs/.deck) and the --in-person list.
cat > "$roles/sec.md" <<'EOF'
---
role: "Sec role"
syg_role: true
---

## Asks
- Read it — unblocks x (added 2026-10-01)

## Onsite
- Plug it in — unblocks y (added 2026-10-02)

## Needs Owner
- default-named ghost

## In Person
- default-named ghost two
EOF
export SYG_NEEDS_OWNER_SECTION=Asks SYG_IN_PERSON_SECTION=Onsite
got=$("$CR" --json | jq -c '.roles[] | select(.file == "sec.md") | [.needs[0].what, .deck[0].what, (.needs | length), (.deck | length)]')
[ "$got" = '["Read it","Plug it in",1,1]' ] && ok "knobs: --json .needs/.deck read the configured sections only" || bad "knob json: $got"
out=$("$CR" --in-person | awk '/^Sec role/{f=1} f')
grep -q 'Plug it in' <<< "$out" && ! grep -q 'ghost' <<< "$out" && ok "knobs: --in-person lists the configured section" || bad "knob --in-person: $out"
"$CR" --need "New ask" --file "$roles/sec.md" >/dev/null; "$CR" --need "New visit" --in-person --file "$roles/sec.md" >/dev/null
[ "$(sed -n '/^## Asks/,/^## Onsite/p' "$roles/sec.md" | grep -c 'New ask')" = 1 ] && [ "$(sed -n '/^## Onsite/,/^## Needs Owner/p' "$roles/sec.md" | grep -c 'New visit')" = 1 ] \
  && ok "knobs: --need and --need --in-person append under the configured headings" || bad "knob --need: $(cat "$roles/sec.md")"
out=$("$CR" --need-done "plug it in" --file "$roles/sec.md"); rc=$?
[ $rc = 0 ] && grep -q '^removed: - Plug it in' <<< "$out" && ok "knobs: --need-done finds a bullet in the configured in-person section" || bad "knob --need-done: rc=$rc $out"
out=$("$CR" --need-done "default-named" --file "$roles/sec.md" 2>&1); rc=$?
[ $rc = 1 ] && grep -q 'no bullet matches' <<< "$out" && ok "knobs: --need-done does not scan the default-named sections" || bad "knob ghost --need-done: rc=$rc $out"
unset SYG_NEEDS_OWNER_SECTION SYG_IN_PERSON_SECTION
rm "$roles/sec.md"

# SYG_ROLE_CONTEXT_CMD: unset -> no context lines and no unavailable line; a stub printing JSON -> a
# context: line per role; a failing stub -> the unavailable line naming the knob.
printf -- '---\nmetadata:\n  role: "Alpha role"\n  syg_role: true\n  status: "busy"\n---\n' > "$roles/alpha.md"   # nested frontmatter
printf -- '---\nrole: "Ctx role"\nsyg_role: true\n---\n' > "$roles/ctx.md"
out=$("$CR" --board)
! grep -q 'context' <<< "$out" && grep -q '^Ctx role  (ctx.md' <<< "$out" && ok "context cmd unset: no context lines, no unavailable line" || bad "context unset: $out"
printf '[{"folder":"ctx","tokens":123456,"flagged":true,"flag_at":100000},{"folder":"ctx","tokens":5000,"flagged":false,"flag_at":100000}]\n' > "$home/ctx.json"
out=$(SYG_ROLE_CONTEXT_CMD="cat '$home/ctx.json'" "$CR" --board | awk '/^Ctx role/{f=1} f')
grep -qxF '    context: 123k COMPACT (over 100k), 5k' <<< "$out" && ! grep -q 'unavailable' <<< "$out" \
  && ok "context cmd: a JSON-printing stub gives the context: line" || bad "context stub: $out"
out=$(SYG_ROLE_CONTEXT_CMD="cat '$home/ctx.json'" "$CR" --board | awk '/^Alpha role/{f=1} f' | sed -n 4p)
[ "$out" = '    context: -' ] && ok "context cmd: a role with no running session shows '-'" || bad "context dash: '$out'"
out=$(SYG_ROLE_CONTEXT_CMD="exit 3" "$CR" --board)
grep -qxF '(context sizes unavailable: SYG_ROLE_CONTEXT_CMD failed)' <<< "$out" && ! grep -q '    context:' <<< "$out" \
  && ok "context cmd: a failing stub prints the unavailable line naming the knob" || bad "context failing: $out"
rm "$roles/ctx.md" "$roles/alpha.md"

# Route validation knobs: SYG_ROUTE_SHOW_CMD (a failing check refuses with its message) and
# SYG_ROLE_HEADLESS_ROUTES (whitespace- or comma-separated names a role session can't take).
printf -- '---\nrole: "Route role"\nsyg_role: true\nstatus: "idle"\n---\n' > "$roles/route.md"
"$CR" --set route=any-well-shaped-name --file "$roles/route.md" && grep -q 'route: "any-well-shaped-name"' "$roles/route.md" \
  && ok "route: SYG_ROUTE_SHOW_CMD unset accepts a well-shaped name" || bad "route unset: $(cat "$roles/route.md")"
printf '#!/usr/bin/env bash\necho "x: nope $1" >&2\nexit 1\n' > "$home/show-fail"; chmod +x "$home/show-fail"
err=$(SYG_ROUTE_SHOW_CMD="$home/show-fail" "$CR" --set route=preset-q --file "$roles/route.md" 2>&1); rc=$?
[ $rc = 2 ] && grep -qF "route 'preset-q' refused: nope preset-q" <<< "$err" && grep -q 'route: "any-well-shaped-name"' "$roles/route.md" \
  && ok "route: a failing SYG_ROUTE_SHOW_CMD refuses with its message (leading 'x: ' dropped), file untouched" || bad "route show fail: rc=$rc $err"
# Under tr_TR the range [a-z] leaves out i: the class check must still accept the prefix "cli" and drop it.
# shellcheck source=tests/tr-locale.sh
. "$REPO_TESTS/tr-locale.sh"
if syg_tr_locale "$home/trloc"; then
  printf '#!/usr/bin/env bash\necho "cli: nope $1" >&2\nexit 1\n' > "$home/show-cli"; chmod +x "$home/show-cli"
  err=$(env "${SYG_TR_ENV[@]}" SYG_ROUTE_SHOW_CMD="$home/show-cli" "$CR" --set route=preset-q --file "$roles/route.md" 2>&1); rc=$?
  if [ $rc = 2 ] && grep -qF "route 'preset-q' refused: nope preset-q" <<< "$err"; then
    ok "tr_TR: route: a leading 'cli: ' is still dropped from the refusal"
  else
    bad "tr_TR: route cli prefix: rc=$rc $err"
  fi
elif syg_tr_required; then
  bad "tr_TR: no tr_TR locale on this host, and SYG_PROBE_REQUIRE_SANDBOX=1 requires the Turkish-locale rows"
else
  echo "skip: tr_TR: no tr_TR locale on this host"
fi
printf '#!/usr/bin/env bash\nexit 0\n' > "$home/show-ok"; chmod +x "$home/show-ok"
SYG_ROUTE_SHOW_CMD="$home/show-ok" "$CR" --set route=preset-q --file "$roles/route.md" >/dev/null && grep -q 'route: "preset-q"' "$roles/route.md" \
  && ok "route: a succeeding SYG_ROUTE_SHOW_CMD accepts" || bad "route show ok: $(cat "$roles/route.md")"
for r in a-api b; do
    err=$(SYG_ROLE_HEADLESS_ROUTES="a-api, b" "$CR" --set route=$r --file "$roles/route.md" 2>&1); rc=$?
    [ $rc = 2 ] && grep -qF "route $r is headless only; a role session can't take it" <<< "$err" && ok "route: SYG_ROLE_HEADLESS_ROUTES refuses $r" || bad "headless $r: rc=$rc $err"
done
err=$(SYG_ROLE_HEADLESS_ROUTES="a-api,b" "$CR" --set route=c --file "$roles/route.md" 2>&1) && ok "route: a name outside SYG_ROLE_HEADLESS_ROUTES passes" || bad "headless other: $err"
grep -q 'route: "c"' "$roles/route.md" || bad "route c not written"
rm "$roles/route.md"

# A role dir that doesn't exist: the read verbs exit 1 with a message; hook mode stays silent.
missing="$home/no-such-dir"
for v in --list --board --json --in-person --deck; do
    err=$(SYG_ROLE_DIR="$missing" "$CR" $v 2>&1 >/dev/null); rc=$?
    [ $rc = 1 ] && [ "$err" = "claude-role: no role dir at $missing (set SYG_ROLE_DIR)" ] && ok "missing role dir: $v exits 1 with the message" || bad "missing dir $v: rc=$rc $err"
done
out=$(echo '{"source":"startup","cwd":"'"$home"'/Projects/dflt"}' | SYG_ROLE_DIR="$missing" "$CR" 2>&1); rc=$?
[ $rc = 0 ] && [ -z "$out" ] && ok "missing role dir: hook mode exits 0 and prints nothing" || bad "missing dir hook: rc=$rc out=$out"
out=$(echo '{"source":"startup","cwd":"'"$home"'/Projects/dflt"}' | SYG_ROLE_DIR="$missing" SYG_ROLE_CONTEXT_LINE='[Ctx] only' "$CR" 2>&1); rc=$?
[ $rc = 0 ] && [ "$out" = '[Ctx] only' ] && ok "missing role dir: hook mode prints only the context line when one is set" || bad "missing dir hook ctx: rc=$rc out=$out"
mkdir "$home/empty-dir"
err=$(SYG_ROLE_DIR="$home/empty-dir" "$CR" --list 2>&1); rc=$?
[ $rc = 0 ] && [ -z "$err" ] && ok "an empty role dir lists nothing, quietly" || bad "empty role dir: rc=$rc $err"

# Python isolation: a json.py / re.py / datetime.py in the caller's cwd must not shadow the stdlib in
# --set, --size or the hook (each python runs with -I), and next_due.py still imports.
shadow="$home/shadow"; mkdir -p "$shadow"
for m in json re datetime; do printf 'open("%s/marker-%s", "a").close()\n' "$shadow" "$m" > "$shadow/$m.py"; done
printf -- '---\nrole: "Iso role"\nsyg_role: true\nstatus: "idle"\n---\n\n## Next\n- overdue (due 2020-01-01)\n' > "$roles/iso.md"
iso_set=$(cd "$shadow" && "$CR" --set status=x --file "$roles/iso.md" 2>&1); rc=$?
[ $rc = 0 ] && [[ "$iso_set" =~ ^iso\.md:\ [0-9]+/10000\ chars\ at\ session\ start\ \(rendered,\ not\ wc\ bytes\)$ ]] && grep -q 'status: "x"' "$roles/iso.md" \
  && ok "isolation: --set from a cwd with json.py/re.py/datetime.py works" || bad "isolation --set: rc=$rc $iso_set"
iso_size=$(cd "$shadow" && "$CR" --size --file "$roles/iso.md" 2>/dev/null); rc=$?
[ $rc = 0 ] && [[ "$iso_size" =~ ^iso\.md:\ [0-9]+/10000\ chars ]] && ok "isolation: --size from the shadowed cwd works" || bad "isolation --size: rc=$rc $iso_size"
iso_hook=$(cd "$shadow" && echo '{"source":"startup","cwd":"'"$home"'/Projects/iso"}' | "$CR" 2>&1); rc=$?
[ $rc = 0 ] && grep -qF 'Due now (## Next' <<< "$iso_hook" && grep -qF 'You are the "Iso role" session' <<< "$iso_hook" \
  && ok "isolation: the hook from the shadowed cwd works and still reads next_due.py" || bad "isolation hook: rc=$rc $(head -c 300 <<< "$iso_hook")"
markers=("$shadow"/marker-*)
[ -e "${markers[0]}" ] && bad "isolation: a shadow module ran (${markers[*]##*/})" || ok "isolation: no shadow module ran"
rm -f "$roles/iso.md"

# A non-UTF-8 role FILE: --size counts as the hook does; --set refuses in one line, file untouched.
printf -- '---\nrole: "Bytes role"\nsyg_role: true\nstatus: "idle"\n---\n\ncaf\351\n' > "$roles/bytes.md"
bytes_hook=$(echo '{"source":"startup","cwd":"'"$home"'/Projects/bytes"}' | "$CR" | python3 -c 'import sys; print(len(sys.stdin.buffer.read().decode("utf-8", "replace").encode("utf-16-le")) // 2)')
bytes_size=$("$CR" --size --file "$roles/bytes.md" 2>/dev/null); rc=$?
[ $rc = 0 ] && [ "$bytes_size" = "bytes.md: $bytes_hook/10000 chars at session start (headroom $((10000 - bytes_hook)))" ] \
  && ok "non-UTF-8 role file: --size exits 0 and equals the hook's measure ($bytes_hook)" || bad "bytes --size: rc=$rc '$bytes_size' vs $bytes_hook"
before_bytes=$(cksum < "$roles/bytes.md")
bytes_set=$("$CR" --set status=x --file "$roles/bytes.md" 2>&1); rc=$?
[ $rc = 1 ] && [ "$bytes_set" = "claude-role --set: $roles/bytes.md is not UTF-8; fix its encoding first" ] && [ "$(cksum < "$roles/bytes.md")" = "$before_bytes" ] \
  && ok "non-UTF-8 role file: --set exits 1 with a one-line message, file unchanged" || bad "bytes --set: rc=$rc '$bytes_set'"
rm -f "$roles/bytes.md"

# lib/next_due.py directly: the json form for one due and one not-due bullet.
printf -- '---\nrole: "Due json"\nsyg_role: true\n---\n\n## Next\n- due one (due 2026-11-08 17:04)\n- later one (due 2026-11-09 09:00)\n' > "$home/duejson.md"
ep=$(date -d '2026-11-08 18:00:00' +%s)
got=$(python3 -I "$REPO/plugins/seyag/lib/next_due.py" json "$home/duejson.md" "$ep")
want='[{"stamp": "2026-11-08 17:04", "age": "56m ago", "text": "due one (due 2026-11-08 17:04)"}]'
[ "$got" = "$want" ] && ok "next_due.py json: one due bullet as {stamp, age, text}, the not-due one omitted" || bad "next_due json: $got"

# ---- 16. Age-based auto-archive of dated Handoff notes (TASK-318 piece 2) -----------------------
today=$(date +%F)
age_now=$(date -d '2026-12-01 10:00:00' +%s)

# 16.1 Default 7-day threshold: bold MM-DD, plain MM-DD (7d 1m old), and YYYY-MM-DD (with
# continuation lines) move; exact 7d 0m boundary, younger, bare-time, curated, and fenced stay.
cat > "$roles/age.md" <<'EOF'
---
role: "Age role"
syg_role: true
status: "busy"
---

## Charter
c

## Handoff
- Curated summary stays
- **11-20 09:00:** old bold note
  bold continuation line
- 11-24 09:59: plain just over 7d
- **2026-11-10 08:00:** full year old note
  year continuation line
- **11-24 10:00:** exact 7d boundary stays
- **11-28 15:00:** recent note stays
- 09:15: bare time stays
```
- **10-01 08:00:** fenced old stays
```

## Next
- step
EOF
age_arch="$roles/archive/age-handoff-archive-$today.md"
SYG_ROLE_NOW_EPOCH="$age_now" "$CR" --set status="checked" --file "$roles/age.md" >"$home/age.out" 2>"$home/age.err"; rc=$?
out=$(cat "$home/age.out"); err=$(cat "$home/age.err")
[ $rc = 0 ] && [ -z "$err" ] \
  && grep -qxF "archived 3 Handoff notes older than 7d to archive/age-handoff-archive-$today.md" <<< "$out" \
  && grep -qE '^age\.md: [0-9]+/10000 chars at session start \(rendered, not wc bytes\)$' <<< "$out" \
  && ok "age-archive default 7d: exits 0, empty stderr, prints archived 3 notes before size line" \
  || bad "age-archive default 7d stdout/stderr: rc=$rc out='$out' err='$err'"
grep -q '^# age Handoff archive$' "$age_arch" \
  && grep -Eq '^## Moved by claude-role [0-9]{4}-[0-9]{2}-[0-9]{2} [0-9]{2}:[0-9]{2} \(Handoff notes older than 7d, verbatim\)$' "$age_arch" \
  && grep -qxF -- '- **11-20 09:00:** old bold note' "$age_arch" \
  && grep -qxF -- '  bold continuation line' "$age_arch" \
  && grep -qxF -- '- 11-24 09:59: plain just over 7d' "$age_arch" \
  && grep -qxF -- '- **2026-11-10 08:00:** full year old note' "$age_arch" \
  && grep -qxF -- '  year continuation line' "$age_arch" \
  && ok "age-archive default 7d: archive file holds old bold/plain/YYYY-MM-DD notes and continuations verbatim" \
  || bad "age-archive default 7d archive: $(cat "$age_arch" 2>/dev/null)"
! grep -q 'old bold note' "$roles/age.md" && ! grep -q 'bold continuation line' "$roles/age.md" \
  && ! grep -q 'plain just over 7d' "$roles/age.md" && ! grep -q 'full year old note' "$roles/age.md" \
  && ! grep -q 'year continuation line' "$roles/age.md" \
  && grep -qxF -- '- **11-24 10:00:** exact 7d boundary stays' "$roles/age.md" \
  && grep -qxF -- '- **11-28 15:00:** recent note stays' "$roles/age.md" \
  && grep -qxF -- '- 09:15: bare time stays' "$roles/age.md" \
  && grep -qxF -- '- Curated summary stays' "$roles/age.md" \
  && grep -qxF -- '- **10-01 08:00:** fenced old stays' "$roles/age.md" \
  && ok "age-archive default 7d: exact 7d 0m boundary, recent, bare-time, curated, and fenced stay" \
  || bad "age-archive default 7d role file: $(cat "$roles/age.md")"
rm -f "$roles/age.md" "$age_arch"

# 16.2 Custom SYG_ROLE_NOTE_MAX_AGE_DAYS=3 (singular "note"), disabled (0 and ""), and invalid values.
cat > "$roles/age3.md" <<'EOF'
---
role: "Age3 role"
syg_role: true
status: "busy"
---

## Handoff
- **11-27 09:00:** four days old moves
- **11-29 10:00:** two days old stays
EOF
age3_arch="$roles/archive/age3-handoff-archive-$today.md"
out=$(SYG_ROLE_NOW_EPOCH="$age_now" SYG_ROLE_NOTE_MAX_AGE_DAYS=3 "$CR" --set status="ok" --file "$roles/age3.md" 2>&1); rc=$?
[ $rc = 0 ] && grep -qxF "archived 1 Handoff note older than 3d to archive/age3-handoff-archive-$today.md" <<< "$out" \
  && ! grep -q 'four days old moves' "$roles/age3.md" && grep -q 'two days old stays' "$roles/age3.md" \
  && grep -q 'four days old moves' "$age3_arch" \
  && ok "SYG_ROLE_NOTE_MAX_AGE_DAYS=3: 4d moves (singular 'note'), 2d stays" \
  || bad "max_age=3: rc=$rc out='$out' role=$(cat "$roles/age3.md")"
rm -f "$roles/age3.md" "$age3_arch"

for dis_val in "0" ""; do
    cat > "$roles/agedis.md" <<'EOF'
---
role: "AgeDis role"
syg_role: true
status: "busy"
---

## Handoff
- **11-01 09:00:** thirty days old stays when disabled
EOF
    dis_arch="$roles/archive/agedis-handoff-archive-$today.md"
    SYG_ROLE_NOW_EPOCH="$age_now" SYG_ROLE_NOTE_MAX_AGE_DAYS="$dis_val" "$CR" --set status="ok" --file "$roles/agedis.md" >"$home/dis.out" 2>"$home/dis.err"; rc=$?
    [ $rc = 0 ] && [ ! -s "$home/dis.err" ] && [ ! -e "$dis_arch" ] \
      && grep -q 'thirty days old stays when disabled' "$roles/agedis.md" \
      && ok "SYG_ROLE_NOTE_MAX_AGE_DAYS='$dis_val': disables age-based archive" \
      || bad "max_age='$dis_val': rc=$rc err=$(cat "$home/dis.err") role=$(cat "$roles/agedis.md")"
    rm -f "$roles/agedis.md" "$dis_arch"
done

for bad_val in "abc" "-1"; do
    cat > "$roles/agebad.md" <<'EOF'
---
role: "AgeBad role"
syg_role: true
status: "busy"
---

## Handoff
- **11-20 09:00:** old note falls back to 7d
- **11-28 10:00:** recent note stays on fallback
EOF
    bad_arch="$roles/archive/agebad-handoff-archive-$today.md"
    SYG_ROLE_NOW_EPOCH="$age_now" SYG_ROLE_NOTE_MAX_AGE_DAYS="$bad_val" "$CR" --set status="ok" --file "$roles/agebad.md" >"$home/bad.out" 2>"$home/bad.err"; rc=$?
    [ $rc = 0 ] && grep -qF "claude-role: invalid SYG_ROLE_NOTE_MAX_AGE_DAYS '$bad_val'; using default 7" "$home/bad.err" \
      && ! grep -q 'old note falls back to 7d' "$roles/agebad.md" \
      && grep -q 'recent note stays on fallback' "$roles/agebad.md" \
      && grep -q 'old note falls back to 7d' "$bad_arch" \
      && ok "SYG_ROLE_NOTE_MAX_AGE_DAYS='$bad_val': warns on stderr and falls back to default 7d" \
      || bad "max_age='$bad_val': rc=$rc err=$(cat "$home/bad.err") out=$(cat "$home/bad.out")"
    rm -f "$roles/agebad.md" "$bad_arch"
done

# 16.3 Year rollover and invalid calendar date.
roll_now=$(date -d '2027-01-03 10:00:00' +%s)
cat > "$roles/roll.md" <<'EOF'
---
role: "Roll role"
syg_role: true
status: "busy"
---

## Handoff
- **12-20 09:00:** fourteen days old across year boundary
- **12-30 10:00:** four days old across year boundary
- **02-30 10:00:** invalid calendar date stays
EOF
roll_arch="$roles/archive/roll-handoff-archive-$today.md"
SYG_ROLE_NOW_EPOCH="$roll_now" "$CR" --set status="ok" --file "$roles/roll.md" >"$home/roll.out" 2>"$home/roll.err"; rc=$?
[ $rc = 0 ] && [ ! -s "$home/roll.err" ] \
  && ! grep -q 'fourteen days old across year boundary' "$roles/roll.md" \
  && grep -q 'fourteen days old across year boundary' "$roll_arch" \
  && grep -q 'four days old across year boundary' "$roles/roll.md" \
  && grep -q 'invalid calendar date stays' "$roles/roll.md" \
  && ok "year rollover: 12-20 archives, 12-30 stays, invalid 02-30 stays without crashing" \
  || bad "year rollover: rc=$rc err=$(cat "$home/roll.err") role=$(cat "$roles/roll.md")"
rm -f "$roles/roll.md" "$roll_arch"

# 16.4 Combined age + cap archive in one write: both messages print before size line, both headings in archive.
now_stamp=$(date '+%F %H:%M')
python3 - "$roles/agecap.md" "$now_stamp" <<'PY'
import sys
path, stamp = sys.argv[1:3]
open(path, "w").write(
    f'---\nrole: "AgeCap role"\nsyg_role: true\nstatus: "busy"\nupdated: {stamp}\n---\n\n'
    f'## Charter\n{"x" * 6500}\n\n'
    '## Handoff\n'
    f'- **11-20 09:00:** expired aged note {"a" * 80}\n'
    f'- **11-29 09:00:** fresh cap note one {"b" * 350}\n'
    f'- **11-30 10:00:** fresh cap note two {"c" * 350}\n\n'
    '## Next\n- step\n'
)
PY
if pad_under_cap "$roles/agecap.md"; then
    agecap_arch="$roles/archive/agecap-handoff-archive-$today.md"
    SYG_ROLE_NOW_EPOCH="$age_now" "$CR" --note "large new note $(printf '%0300d' 0)" --file "$roles/agecap.md" >"$home/ac.out" 2>"$home/ac.err"; rc=$?
    ac_out=$(cat "$home/ac.out")
    l1=$(sed -n 1p "$home/ac.out"); l2=$(sed -n 2p "$home/ac.out"); l3=$(sed -n 3p "$home/ac.out")
    h_age=$(awk '/\(Handoff notes older than 7d, verbatim\)/{print NR; exit}' "$agecap_arch" 2>/dev/null)
    h_cap=$(awk '/\(oldest Handoff notes, verbatim, to fit the 10000 cap\)/{print NR; exit}' "$agecap_arch" 2>/dev/null)
    [ $rc = 0 ] && [ ! -s "$home/ac.err" ] \
      && [ "$l1" = "archived 1 Handoff note older than 7d to archive/agecap-handoff-archive-$today.md" ] \
      && [ "$l2" = "archived 1 oldest Handoff notes to archive/agecap-handoff-archive-$today.md" ] \
      && [[ "$l3" =~ ^agecap\.md:\ [0-9]+/10000\ chars\ at\ session\ start\ \(rendered,\ not\ wc\ bytes\)$ ]] \
      && [ -n "$h_age" ] && [ -n "$h_cap" ] && [ "$h_age" -lt "$h_cap" ] \
      && grep -q 'expired aged note' "$agecap_arch" && grep -q 'fresh cap note one' "$agecap_arch" \
      && ! grep -q 'expired aged note' "$roles/agecap.md" && ! grep -q 'fresh cap note one' "$roles/agecap.md" \
      && grep -q 'fresh cap note two' "$roles/agecap.md" && grep -q 'large new note' "$roles/agecap.md" \
      && ok "combined age + cap archive: both messages print before size line and archive holds both headings" \
      || bad "combined age+cap: rc=$rc out='$ac_out' err=$(cat "$home/ac.err") arch=$(cat "$agecap_arch" 2>/dev/null)"
fi
rm -f "$roles/agecap.md" "$agecap_arch"

# 16.5 Atomicity on cap refusal: expired note + huge write that still exceeds cap leaves role AND archive untouched.
python3 - "$roles/ageatom.md" "$now_stamp" <<'PY'
import sys
path, stamp = sys.argv[1:3]
open(path, "w").write(
    f'---\nrole: "AgeAtom role"\nsyg_role: true\nstatus: "busy"\nupdated: {stamp}\n---\n\n'
    f'## Charter\n{"x" * 6500}\n\n'
    '## Handoff\n'
    '- **11-20 09:00:** expired atomic note\n\n'
    '## Next\n- step\n'
)
PY
if pad_under_cap "$roles/ageatom.md" 9950; then
    ageatom_arch="$roles/archive/ageatom-handoff-archive-$today.md"
    rm -f "$ageatom_arch"
    before_atom=$(cat "$roles/ageatom.md")
    err=$(SYG_ROLE_NOW_EPOCH="$age_now" "$CR" --note "huge refusal $(printf '%0500d' 0)" --file "$roles/ageatom.md" 2>&1); rc=$?
    [ $rc = 1 ] && grep -q 'refused, nothing written' <<< "$err" \
      && [ "$(cat "$roles/ageatom.md")" = "$before_atom" ] && [ ! -e "$ageatom_arch" ] \
      && ok "atomicity on cap refusal: expired note + over-cap write leaves role file and archive untouched" \
      || bad "atomicity refusal: rc=$rc err='$err' arch_exists=$([ -e "$ageatom_arch" ] && echo yes || echo no)"
fi
rm -f "$roles/ageatom.md" "$ageatom_arch"

# 16.6 Mode contract: --handoff FILE and config-only writes do NOT age-archive; --note never archives
# its own newly added note even when SYG_ROLE_NOW_EPOCH is in the future; --need-done DOES age-archive.
cat > "$roles/modec.md" <<'EOF'
---
role: "ModeC role"
syg_role: true
status: "busy"
---

## Handoff
- **11-01 09:00:** old note stays on config writes

## Needs Owner
- Clear the queue (added 2026-10-01)
EOF
modec_arch="$roles/archive/modec-handoff-archive-$today.md"
for kv in "route=cfg-lane" 'parked=on hold' "week-exempt=true"; do
    SYG_ROLE_NOW_EPOCH="$age_now" "$CR" --set "$kv" --file "$roles/modec.md" >/dev/null 2>&1; rc=$?
    [ $rc = 0 ] && [ ! -e "$modec_arch" ] && grep -q 'old note stays on config writes' "$roles/modec.md" \
      && ok "mode contract: config-only --set $kv does not age-archive" \
      || bad "mode contract config-only $kv: rc=$rc"
done

printf '## Handoff\n- **11-01 09:00:** explicit handoff old note stays\n' > "$home/modec-h.md"
SYG_ROLE_NOW_EPOCH="$age_now" "$CR" --set --handoff "$home/modec-h.md" --file "$roles/modec.md" >/dev/null 2>&1; rc=$?
[ $rc = 0 ] && [ ! -e "$modec_arch" ] && grep -q 'explicit handoff old note stays' "$roles/modec.md" \
  && ok "mode contract: --handoff FILE does not age-archive notes in the supplied file" \
  || bad "mode contract --handoff: rc=$rc role=$(cat "$roles/modec.md")"

# --need-done DOES age-archive old notes while removing the matched need.
SYG_ROLE_NOW_EPOCH="$age_now" "$CR" --need-done "Clear the queue" --file "$roles/modec.md" >"$home/nd.out" 2>"$home/nd.err"; rc=$?
[ $rc = 0 ] && [ ! -s "$home/nd.err" ] && [ -f "$modec_arch" ] \
  && ! grep -q 'explicit handoff old note stays' "$roles/modec.md" \
  && grep -q 'explicit handoff old note stays' "$modec_arch" \
  && ! grep -q 'Clear the queue' "$roles/modec.md" \
  && ok "mode contract: --need-done age-archives old notes while removing the matched need" \
  || bad "mode contract --need-done: rc=$rc out=$(cat "$home/nd.out") err=$(cat "$home/nd.err")"
rm -f "$roles/modec.md" "$modec_arch" "$home/modec-h.md"

# --note with future SYG_ROLE_NOW_EPOCH: archives older existing note, never the newly added note.
fut_now=$(date -d '+30 days' +%s)
cat > "$roles/futnote.md" <<'EOF'
---
role: "FutNote role"
syg_role: true
status: "busy"
---

## Handoff
- **11-01 09:00:** existing old note archives
EOF
futnote_arch="$roles/archive/futnote-handoff-archive-$today.md"
SYG_ROLE_NOW_EPOCH="$fut_now" "$CR" --note "fresh note under future clock" --file "$roles/futnote.md" >/dev/null 2>"$home/fn.err"; rc=$?
[ $rc = 0 ] && [ ! -s "$home/fn.err" ] \
  && ! grep -q 'existing old note archives' "$roles/futnote.md" \
  && grep -q 'existing old note archives' "$futnote_arch" \
  && grep -q 'fresh note under future clock' "$roles/futnote.md" \
  && ! grep -q 'fresh note under future clock' "$futnote_arch" \
  && ok "mode contract: --note never archives the newly added note even when SYG_ROLE_NOW_EPOCH is in the future" \
  || bad "mode contract future --note: rc=$rc err=$(cat "$home/fn.err") role=$(cat "$roles/futnote.md")"
rm -f "$roles/futnote.md" "$futnote_arch"

# ---- 17. Over-cap stderr warning on EVERY write path --------------------------------------------
now_stamp=$(date '+%F %H:%M')
python3 - "$roles/overwarn.md" "$now_stamp" <<'PY'
import sys
path, stamp = sys.argv[1:3]
open(path, "w").write(
    f'---\nrole: "OverWarn role"\nsyg_role: true\nstatus: "working"\nupdated: {stamp}\nstatus_at: {stamp}\n---\n\n'
    f'## Charter\n{"c" * 500}\n\n'
    f'## Handoff\n{"h" * 6400}\n\n'
    f'## Next\n{"n" * 2200}\n\n'
    '## Needs Owner\n- Remove this over-cap need (added 2026-10-01)\n'
)
PY
python3 - "$home/shrink-h.md" <<'PY'
import sys
open(sys.argv[1], "w").write(f'## Handoff\n{"h" * 6300}\n')
PY
check_overcap_warn() {
    local label=$1; shift
    "$CR" "$@" --file "$roles/overwarn.md" >"$home/ow.out" 2>"$home/ow.err"; local rc=$?
    local out err
    out=$(cat "$home/ow.out"); err=$(cat "$home/ow.err")
    [ $rc = 0 ] \
      && grep -qE '^overwarn\.md: [0-9]+/10000 chars at session start \(rendered, not wc bytes\)$' <<< "$out" \
      && ! grep -q 'claude-role: warning:' <<< "$out" \
      && [[ "$err" =~ ^claude-role:\ warning:\ overwarn\.md\ renders\ [0-9]+/10000\ chars\ at\ session\ start\ \(over\ by\ [0-9]+\)\.\ Fixed\ text\ before\ the\ file:\ [0-9]+\.\ Largest\ sections:\ .+\.\ Trim\ it\ before\ next\ session\ start\.$ ]] \
      && ok "over-cap stderr warning: $label" \
      || bad "over-cap warning ($label): rc=$rc out='$out' err='$err'"
}
check_overcap_warn "--set route=" --set route=warn-lane
check_overcap_warn "--set parked=" --set parked="paused"
check_overcap_warn "--set week-exempt=true" --set week-exempt=true
check_overcap_warn "--set status= (shrinking)" --set status="ok"
check_overcap_warn "--set status= (same-size)" --set status="go"
check_overcap_warn "--need-done" --need-done "Remove this over-cap need"
check_overcap_warn "shrinking --handoff FILE still >10000" --set --handoff "$home/shrink-h.md"
rm -f "$roles/overwarn.md" "$home/shrink-h.md"

printf -- '---\nrole: "UnderWarn role"\nsyg_role: true\nstatus: "idle"\n---\n\n## Charter\nsmall\n' > "$roles/underwarn.md"
"$CR" --set status="ok" --file "$roles/underwarn.md" >"$home/uw.out" 2>"$home/uw.err"; rc=$?
[ $rc = 0 ] && [ ! -s "$home/uw.err" ] \
  && grep -qE '^underwarn\.md: [0-9]+/10000 chars at session start \(rendered, not wc bytes\)$' "$home/uw.out" \
  && ok "under-cap write produces no stderr warning" \
  || bad "under-cap write: rc=$rc out=$(cat "$home/uw.out") err=$(cat "$home/uw.err")"
rm -f "$roles/underwarn.md"

# ---- 18. #516 fence low: closing fence trailing \f, \v, or NBSP does NOT close the fence --------
ep_516=$(date -d '2026-12-01 12:00:00' +%s)
for kind in ff vt nbsp; do
    f516_dir=$(mktemp -d "$home/f516-$kind.XXXXXX")
    python3 - "$f516_dir/f516.md" "$kind" <<'PY'
import sys
path, kind = sys.argv[1:3]
ch = {"ff": "\f", "vt": "\v", "nbsp": "\u00a0"}[kind]
open(path, "w", encoding="utf-8").write(
    '---\nrole: "Fence516"\nsyg_role: true\nstatus: "idle"\n---\n\n'
    '## Needs Owner\n'
    '```\n'
    'inside fence\n'
    f'```{ch}\n'
    '- fake need after non-CommonMark close (added 2026-10-01)\n\n'
    '## Next\n'
    '- fake due after non-CommonMark close (due 2020-01-01 00:00)\n'
)
PY
    err=$("$CR" --note "check" --file "$f516_dir/f516.md" 2>&1); rc=$?
    [ $rc = 1 ] && grep -q 'unclosed code fence' <<< "$err" \
      && ok "#516 fence ($kind): claude-role write fence_scan() does not close fence" \
      || bad "#516 fence ($kind) write fence_scan(): rc=$rc err='$err'"
    needs_len=$(SYG_ROLE_DIR="$f516_dir" "$CR" --json | jq '.roles[0].needs | length')
    [ "$needs_len" = "0" ] \
      && ok "#516 fence ($kind): claude-role --json awk FENCE_AWK_LIB does not close fence" \
      || bad "#516 fence ($kind) --json: needs_len=$needs_len"
    due_out=$(python3 -I "$REPO/plugins/seyag/lib/next_due.py" lines "$f516_dir/f516.md" "$ep_516")
    [ -z "$due_out" ] \
      && ok "#516 fence ($kind): next_due.py does not close fence" \
      || bad "#516 fence ($kind) next_due.py: due_out='$due_out'"
done
# Positive control: closing fence followed only by ASCII space and tab DOES close the fence.
f516_ok=$(mktemp -d "$home/f516-ok.XXXXXX")
printf -- '---\nrole: "Fence516Ok"\nsyg_role: true\nstatus: "idle"\n---\n\n## Needs Owner\n```\ninside\n``` \t\n- real need after ASCII close (added 2026-10-01)\n\n## Next\n- real due after ASCII close (due 2020-01-01 00:00)\n' > "$f516_ok/ok.md"
"$CR" --note "works" --file "$f516_ok/ok.md" >/dev/null 2>&1; rc=$?
needs_ok=$(SYG_ROLE_DIR="$f516_ok" "$CR" --json | jq '.roles[0].needs | length')
due_ok=$(python3 -I "$REPO/plugins/seyag/lib/next_due.py" lines "$f516_ok/ok.md" "$ep_516")
[ $rc = 0 ] && [ "$needs_ok" = "1" ] && grep -q 'real due after ASCII close' <<< "$due_ok" \
  && ok "#516 fence positive control: closing fence with ASCII space/tab closes fence in fence_scan(), awk, and next_due.py" \
  || bad "#516 fence positive control: rc=$rc needs=$needs_ok due='$due_ok'"

# ---- 19. Review round 1 regressions (indented fence, 5000-digit knob, leap/Dec31, UTF-16 boundary,
# pre-existing archive, unclosed-fence over-cap write) ---------------------------------------------

# 19.1 Indented fenced block with blank line + indented paragraph after blank line moves whole;
# 0-space top-level fence after a note is not swallowed; follow-up --note sees balanced fences.
cat > "$roles/agefence.md" <<'EOF'
---
role: "AgeFence role"
syg_role: true
status: "busy"
---

## Handoff
- **11-20 09:00:** note with indented fence
  ```sh
  echo first_fence_line

  echo second_fence_line
  ```

  indented paragraph after blank line
- **11-29 10:00:** recent note stays
```
- **10-01 08:00:** top-level fenced block stays
```

## Next
- step
EOF
agefence_arch="$roles/archive/agefence-handoff-archive-$today.md"
SYG_ROLE_NOW_EPOCH="$age_now" "$CR" --set status="checked" --file "$roles/agefence.md" >"$home/af.out" 2>"$home/af.err"; rc=$?
[ $rc = 0 ] && [ ! -s "$home/af.err" ] \
  && grep -qxF -- '- **11-20 09:00:** note with indented fence' "$agefence_arch" \
  && grep -qxF -- '  echo first_fence_line' "$agefence_arch" \
  && grep -qxF -- '  echo second_fence_line' "$agefence_arch" \
  && grep -qxF -- '  ```' "$agefence_arch" \
  && grep -qxF -- '  indented paragraph after blank line' "$agefence_arch" \
  && ! grep -q 'first_fence_line' "$roles/agefence.md" \
  && ! grep -q 'second_fence_line' "$roles/agefence.md" \
  && ! grep -q 'indented paragraph after blank line' "$roles/agefence.md" \
  && grep -qxF -- '- **11-29 10:00:** recent note stays' "$roles/agefence.md" \
  && grep -qxF -- '- **10-01 08:00:** top-level fenced block stays' "$roles/agefence.md" \
  && ! grep -q 'top-level fenced block stays' "$agefence_arch" \
  && ok "indented fenced block with blank line and continuation paragraph moves whole; top-level fence stays" \
  || bad "indented fence archive: rc=$rc err=$(cat "$home/af.err") role=$(cat "$roles/agefence.md") arch=$(cat "$agefence_arch" 2>/dev/null)"
fu_err=$("$CR" --note "follow-up after fenced archive" --file "$roles/agefence.md" 2>&1 >/dev/null); fu_rc=$?
[ $fu_rc = 0 ] && ! grep -q 'unclosed code fence' <<< "$fu_err" \
  && grep -q 'follow-up after fenced archive' "$roles/agefence.md" \
  && ok "follow-up --note after archiving indented fenced note exits 0 with balanced fences" \
  || bad "follow-up --note after fenced archive: rc=$fu_rc err='$fu_err'"
rm -f "$roles/agefence.md" "$agefence_arch"

# 19.2 Oversized 5000-digit SYG_ROLE_NOTE_MAX_AGE_DAYS warns and falls back to default 7d without crashing.
big_age=$(printf '%05000d' 1)
cat > "$roles/agebig.md" <<'EOF'
---
role: "AgeBig role"
syg_role: true
status: "busy"
---

## Handoff
- **11-20 09:00:** old note archives on 5000-digit fallback
- **11-29 10:00:** recent note stays on 5000-digit fallback
EOF
agebig_arch="$roles/archive/agebig-handoff-archive-$today.md"
SYG_ROLE_NOW_EPOCH="$age_now" SYG_ROLE_NOTE_MAX_AGE_DAYS="$big_age" "$CR" --set status="ok" --file "$roles/agebig.md" >"$home/ab.out" 2>"$home/ab.err"; rc=$?
[ $rc = 0 ] && grep -q 'claude-role: invalid SYG_ROLE_NOTE_MAX_AGE_DAYS' "$home/ab.err" \
  && grep -q 'using default 7' "$home/ab.err" \
  && [ "$(wc -c < "$home/ab.err")" -lt 200 ] \
  && ! grep -q 'old note archives on 5000-digit fallback' "$roles/agebig.md" \
  && grep -q 'old note archives on 5000-digit fallback' "$agebig_arch" \
  && grep -q 'recent note stays on 5000-digit fallback' "$roles/agebig.md" \
  && ok "5000-digit SYG_ROLE_NOTE_MAX_AGE_DAYS exits 0, emits bounded stderr warning, and falls back to default 7d" \
  || bad "5000-digit knob: rc=$rc bytes=$(wc -c < "$home/ab.err") err=$(head -c 200 "$home/ab.err") role=$(cat "$roles/agebig.md")"
rm -f "$roles/agebig.md" "$agebig_arch"

# 19.3 Yearless 02-29 in non-leap year (2026-06-01) archives cleanly, and Dec 31 rollover keeps
# 01-01 11:00 (+23h clock skew) while archiving 01-05 11:00 (nearly 1 year old).
leap_now=$(date -d '2026-06-01 12:00:00' +%s)
cat > "$roles/leap.md" <<'EOF'
---
role: "Leap role"
syg_role: true
status: "busy"
---

## Handoff
- **02-29 10:00:** leap day note from prior leap year archives
- **05-30 10:00:** recent may note stays
EOF
leap_arch="$roles/archive/leap-handoff-archive-$today.md"
SYG_ROLE_NOW_EPOCH="$leap_now" "$CR" --set status="ok" --file "$roles/leap.md" >"$home/lp.out" 2>"$home/lp.err"; rc=$?
[ $rc = 0 ] && [ ! -s "$home/lp.err" ] \
  && ! grep -q 'leap day note from prior leap year archives' "$roles/leap.md" \
  && grep -q 'leap day note from prior leap year archives' "$leap_arch" \
  && grep -q 'recent may note stays' "$roles/leap.md" \
  && ok "yearless 02-29 in non-leap year (2026-06-01) resolves to 2024-02-29 and archives" \
  || bad "yearless leap day: rc=$rc err=$(cat "$home/lp.err") role=$(cat "$roles/leap.md")"
rm -f "$roles/leap.md" "$leap_arch"

dec31_now=$(date -d '2026-12-31 12:00:00' +%s)
cat > "$roles/dec31.md" <<'EOF'
---
role: "Dec31 role"
syg_role: true
status: "busy"
---

## Handoff
- **01-01 11:00:** next day clock skew stays
- **01-05 11:00:** nearly one year old archives
EOF
dec31_arch="$roles/archive/dec31-handoff-archive-$today.md"
SYG_ROLE_NOW_EPOCH="$dec31_now" "$CR" --set status="ok" --file "$roles/dec31.md" >"$home/d31.out" 2>"$home/d31.err"; rc=$?
[ $rc = 0 ] && [ ! -s "$home/d31.err" ] \
  && grep -q 'next day clock skew stays' "$roles/dec31.md" \
  && ! grep -q 'next day clock skew stays' "$dec31_arch" \
  && ! grep -q 'nearly one year old archives' "$roles/dec31.md" \
  && grep -q 'nearly one year old archives' "$dec31_arch" \
  && ok "Dec 31 rollover: 01-01 11:00 (+23h skew) stays while 01-05 11:00 (nearly 1y old) archives" \
  || bad "Dec 31 rollover: rc=$rc err=$(cat "$home/d31.err") role=$(cat "$roles/dec31.md")"
rm -f "$roles/dec31.md" "$dec31_arch"

# 19.4 Exact 10000 vs 10001 UTF-16 boundary with an emoji (🙂 = 2 UTF-16 units).
now_stamp=$(date '+%F %H:%M')
python3 - "$roles/boundary.md" "$now_stamp" <<'PY'
import sys
path, stamp = sys.argv[1:3]
open(path, "w", encoding="utf-8").write(
    f'---\nrole: "Boundary role"\nstatus: "ok 🙂"\nparked: ""\nupdated: {stamp}\nstatus_at: {stamp}\nsyg_role: true\n---\n\n'
    f'## Charter\n{"x" * 7500}\n'
)
PY
if pad_under_cap "$roles/boundary.md" 10000; then
    "$CR" --set status="ok 🙂" --file "$roles/boundary.md" >"$home/b0.out" 2>"$home/b0.err"; rc=$?
    [ $rc = 0 ] && [ ! -s "$home/b0.err" ] \
      && [ "$(cat "$home/b0.out")" = "boundary.md: 10000/10000 chars at session start (rendered, not wc bytes)" ] \
      && ok "UTF-16 boundary: exact 10000 units (with emoji) prints no stderr warning" \
      || bad "UTF-16 10000 boundary: rc=$rc out=$(cat "$home/b0.out") err=$(cat "$home/b0.err")"
    "$CR" --set status="k 🙂" --file "$roles/boundary.md" >/dev/null 2>"$home/b9999.err"
    "$CR" --set parked="🙂" --file "$roles/boundary.md" >"$home/b1.out" 2>"$home/b1.err"; rc=$?
    [ $rc = 0 ] && [ ! -s "$home/b9999.err" ] \
      && [ "$(cat "$home/b1.out")" = "boundary.md: 10001/10000 chars at session start (rendered, not wc bytes)" ] \
      && grep -qF 'claude-role: warning: boundary.md renders 10001/10000 chars at session start (over by 1).' "$home/b1.err" \
      && ok "UTF-16 boundary: emoji (2 units) crossing 9999 -> 10001 emits stderr warning (over by 1)" \
      || bad "UTF-16 10001 boundary: rc=$rc out=$(cat "$home/b1.out") err=$(cat "$home/b1.err")"
fi
rm -f "$roles/boundary.md"

# 19.5 Pre-existing archive preservation: prior content stays verbatim before appended block.
mkdir -p "$roles/archive"
pre_arch="$roles/archive/prearch-handoff-archive-$today.md"
cat > "$pre_arch" <<'EOF'
# prearch Handoff archive

## Existing prior block
- prior archived note verbatim
EOF
cat > "$roles/prearch.md" <<'EOF'
---
role: "PreArch role"
syg_role: true
status: "busy"
---

## Handoff
- **11-20 09:00:** newly aged note appended
EOF
SYG_ROLE_NOW_EPOCH="$age_now" "$CR" --set status="ok" --file "$roles/prearch.md" >"$home/pa.out" 2>"$home/pa.err"; rc=$?
ln_prior=$(awk '/^## Existing prior block$/{print NR; exit}' "$pre_arch")
ln_moved=$(awk '/^## Moved by claude-role /{print NR; exit}' "$pre_arch")
[ $rc = 0 ] && [ ! -s "$home/pa.err" ] \
  && [ -n "$ln_prior" ] && [ -n "$ln_moved" ] && [ "$ln_prior" -lt "$ln_moved" ] \
  && grep -qxF -- '- prior archived note verbatim' "$pre_arch" \
  && grep -qxF -- '- **11-20 09:00:** newly aged note appended' "$pre_arch" \
  && ! grep -q 'newly aged note appended' "$roles/prearch.md" \
  && ok "pre-existing archive preservation: prior block stays verbatim before appended Moved block" \
  || bad "pre-existing archive: rc=$rc err=$(cat "$home/pa.err") arch=$(cat "$pre_arch")"
rm -f "$roles/prearch.md" "$pre_arch"

# 19.6 Unclosed-fence over-cap write: --set status="ok" succeeds and warns without crashing.
now_stamp=$(date '+%F %H:%M')
python3 - "$roles/unclosedover.md" "$now_stamp" <<'PY'
import sys
path, stamp = sys.argv[1:3]
open(path, "w").write(
    f'---\nrole: "UnclosedOver role"\nsyg_role: true\nstatus: "working"\nupdated: {stamp}\nstatus_at: {stamp}\n---\n\n'
    f'## Charter\n{"c" * 500}\n\n'
    f'## Handoff\n```sh\n{"h" * 8600}\n'
)
PY
"$CR" --set status="ok" --file "$roles/unclosedover.md" >"$home/uo.out" 2>"$home/uo.err"; rc=$?
[ $rc = 0 ] && grep -qx 'status: "ok"' "$roles/unclosedover.md" \
  && grep -qE '^unclosedover\.md: [0-9]+/10000 chars at session start \(rendered, not wc bytes\)$' "$home/uo.out" \
  && grep -qE '^claude-role: warning: unclosedover\.md renders [0-9]+/10000 chars at session start \(over by [0-9]+\)\.' "$home/uo.err" \
  && ok "unclosed-fence over-cap write: --set status=ok succeeds and emits stderr warning" \
  || bad "unclosed-fence over-cap: rc=$rc out=$(cat "$home/uo.out") err=$(cat "$home/uo.err")"
rm -f "$roles/unclosedover.md"

# 19.7 Adjacent fences: two adjacent indented fences in an aging note move together while an
# immediately adjacent 0-space top-level fence (no blank line between) stays untouched.
cat > "$roles/adjfence.md" <<'EOF'
---
role: "AdjFence role"
syg_role: true
status: "busy"
---

## Handoff
- **11-20 09:00:** note with two adjacent indented fences
  ```sh
  echo indented_one
  ```
  ```sh
  echo indented_two
  ```
```
top_level_immediately_adjacent
```

## Next
- step
EOF
adjfence_arch="$roles/archive/adjfence-handoff-archive-$today.md"
SYG_ROLE_NOW_EPOCH="$age_now" "$CR" --set status="checked" --file "$roles/adjfence.md" >"$home/adj.out" 2>"$home/adj.err"; rc=$?
[ $rc = 0 ] && [ ! -s "$home/adj.err" ] \
  && grep -qxF -- '  echo indented_one' "$adjfence_arch" \
  && grep -qxF -- '  echo indented_two' "$adjfence_arch" \
  && ! grep -q 'indented_one' "$roles/adjfence.md" \
  && ! grep -q 'indented_two' "$roles/adjfence.md" \
  && grep -qxF -- 'top_level_immediately_adjacent' "$roles/adjfence.md" \
  && ! grep -q 'top_level_immediately_adjacent' "$adjfence_arch" \
  && ok "adjacent fences: two indented fences archive while immediately adjacent top-level fence stays" \
  || bad "adjacent fences: rc=$rc err=$(cat "$home/adj.err") role=$(cat "$roles/adjfence.md") arch=$(cat "$adjfence_arch" 2>/dev/null)"
adj_fu_err=$("$CR" --note "follow-up after adjacent fences" --file "$roles/adjfence.md" 2>&1 >/dev/null); adj_fu_rc=$?
[ $adj_fu_rc = 0 ] && ! grep -q 'unclosed code fence' <<< "$adj_fu_err" \
  && grep -q 'follow-up after adjacent fences' "$roles/adjfence.md" \
  && ok "adjacent fences: follow-up --note exits 0 with balanced fences" \
  || bad "adjacent fences follow-up: rc=$adj_fu_rc err='$adj_fu_err'"
rm -f "$roles/adjfence.md" "$adjfence_arch"

# 19.8 Largest accepted SYG_ROLE_NOTE_MAX_AGE_DAYS=999999999: exits 0, empty stderr, keeps old notes.
cat > "$roles/max999.md" <<'EOF'
---
role: "Max999 role"
syg_role: true
status: "busy"
---

## Handoff
- **2020-01-01 09:00:** ancient note stays under 999999999d
EOF
max999_arch="$roles/archive/max999-handoff-archive-$today.md"
SYG_ROLE_NOW_EPOCH="$age_now" SYG_ROLE_NOTE_MAX_AGE_DAYS=999999999 "$CR" --set status="ok" --file "$roles/max999.md" >"$home/m999.out" 2>"$home/m999.err"; rc=$?
[ $rc = 0 ] && [ ! -s "$home/m999.err" ] && [ ! -e "$max999_arch" ] \
  && grep -q 'ancient note stays under 999999999d' "$roles/max999.md" \
  && ok "SYG_ROLE_NOTE_MAX_AGE_DAYS=999999999: exits 0 with empty stderr and keeps old notes" \
  || bad "max 999999999: rc=$rc err=$(cat "$home/m999.err") role=$(cat "$roles/max999.md")"
rm -f "$roles/max999.md" "$max999_arch"

# 20. SYG_ROLE_SOFT_TARGET (TASK-347): opt-in soft render target. Unset (or empty/0) keeps today's
# behavior byte-for-byte; 1-9999 activates a best-effort oldest-notes trim toward the target on a
# growth-guarded write; a digits-only value at or above the 10000 cap, or a non-numeric one, warns
# once on stderr and disables for the invocation. The hard-cap paths stay byte-identical.
soft_note() {   # soft_note FILE BODY-PAD D2 D1: Charter + two stamped Handoff notes fixture
    python3 - "$1" "$2" "$3" "$4" <<'PY'
import sys
path, pad, d2, d1 = sys.argv[1], int(sys.argv[2]), sys.argv[3], sys.argv[4]
open(path, "w").write(
    '---\nrole: "Soft role"\nsyg_role: true\nstatus: "busy"\n---\n\n'
    f'## Charter\n{"x" * 400}\n\n'
    '## Handoff\n'
    f'- **{d2} 09:00:** soft note one {"a" * pad}\n'
    f'- **{d1} 10:00:** soft note two {"b" * pad}\n\n'
    '## Next\n- step\n'
)
PY
}

# 20.1 Opt-in default (r1): knob unset, a write landing past a would-be 7000 target (the fixture
# is padded over it; the trigger is the post-write size) neither trims nor warns; a write crossing
# 10000 still trims at the cap with the hard header (old behavior, pinned twice: here and section
# 13's arch.md case).
soft_note "$roles/softoff.md" 300 "$d2" "$d1"
pad_under_cap "$roles/softoff.md" 7500
out=$("$CR" --note "crosses a would-be soft target $(printf '%0150d' 0)" --file "$roles/softoff.md" 2>"$home/softoff.err"); rc=$?
[ $rc = 0 ] && [ ! -s "$home/softoff.err" ] && [ ! -e "$roles/archive/softoff-handoff-archive-$today.md" ] \
  && grep -q 'soft note one' "$roles/softoff.md" && grep -q 'soft note two' "$roles/softoff.md" \
  && ! grep -q '^archived' <<< "$out" \
  && ok "soft target unset: a write crossing a would-be target trims nothing, warns nothing" \
  || bad "soft unset: rc=$rc out=$out err=$(cat "$home/softoff.err")"
rm -f "$roles/softoff.md"
soft_note "$roles/softhard.md" 300 "$d2" "$d1"
pad_under_cap "$roles/softhard.md" 9990
softhard_arch="$roles/archive/softhard-handoff-archive-$today.md"
out=$("$CR" --note "crosses the hard cap $(printf '%0150d' 0)" --file "$roles/softhard.md"); rc=$?
[ $rc = 0 ] && grep -q '^archived 1 oldest Handoff notes' <<< "$out" \
  && grep -Eq '^## Moved by claude-role [0-9]{4}-[0-9]{2}-[0-9]{2} [0-9]{2}:[0-9]{2} \(oldest Handoff notes, verbatim, to fit the 10000 cap\)$' "$softhard_arch" \
  && ! grep -q 'soft target' "$softhard_arch" && ! grep -q 'soft note one' "$roles/softhard.md" \
  && grep -q 'soft note two' "$roles/softhard.md" \
  && ok "soft target unset: a write crossing 10000 still trims at the cap (hard header, no soft header)" \
  || bad "soft unset hard trim: rc=$rc out=$out arch=$(cat "$softhard_arch" 2>/dev/null)"
rm -f "$roles/softhard.md" "$softhard_arch"

# 20.2 Trim to the target (r2): knob=7000, fixture padded over it, a growing --note archives the
# oldest stamped notes until the render is <= 7000, with the soft header and the existing out-msg.
soft_note "$roles/softtrim.md" 300 "$d2" "$d1"
add_kept_note "$roles/softtrim.md"
pad_under_cap "$roles/softtrim.md" 7400
softtrim_arch="$roles/archive/softtrim-handoff-archive-$today.md"
out=$(SYG_ROLE_SOFT_TARGET=7000 "$CR" --note "crosses the soft target $(printf '%0150d' 0)" --file "$roles/softtrim.md" 2>"$home/softtrim.err"); rc=$?
softtrim_n=$(sed -n 's/^softtrim\.md: \([0-9]*\)\/10000 chars at session start.*/\1/p' <<< "$out")
[ $rc = 0 ] && [ ! -s "$home/softtrim.err" ] \
  && grep -qF "archived 2 oldest Handoff notes to archive/softtrim-handoff-archive-$today.md" <<< "$out" \
  && [ -n "$softtrim_n" ] && [ "$softtrim_n" -le 7000 ] \
  && grep -Eq '^## Moved by claude-role [0-9]{4}-[0-9]{2}-[0-9]{2} [0-9]{2}:[0-9]{2} \(oldest Handoff notes, verbatim, toward the soft target 7000\)$' "$softtrim_arch" \
  && grep -q 'soft note one' "$softtrim_arch" && grep -q 'soft note two' "$softtrim_arch" \
  && ! grep -q 'soft note one' "$roles/softtrim.md" && ! grep -q 'soft note two' "$roles/softtrim.md" \
  && grep -q 'crosses the soft target' "$roles/softtrim.md" \
  && ok "SYG_ROLE_SOFT_TARGET=7000: crossing write archives 2 oldest notes to <= 7000, soft header, no warning" \
  || bad "soft trim: rc=$rc n=$softtrim_n out=$out err=$(cat "$home/softtrim.err") arch=$(cat "$softtrim_arch" 2>/dev/null)"
rm -f "$roles/softtrim.md" "$softtrim_arch"

# 20.3 Under the target untouched (r3): a write landing <= 7000 archives nothing and says nothing.
soft_note "$roles/softunder.md" 300 "$d2" "$d1"
pad_under_cap "$roles/softunder.md" 6500
out=$(SYG_ROLE_SOFT_TARGET=7000 "$CR" --note "lands under the soft target $(printf '%0150d' 0)" --file "$roles/softunder.md" 2>"$home/softunder.err"); rc=$?
[ $rc = 0 ] && [ ! -s "$home/softunder.err" ] && [ ! -e "$roles/archive/softunder-handoff-archive-$today.md" ] \
  && ! grep -q '^archived' <<< "$out" \
  && grep -q 'soft note one' "$roles/softunder.md" && grep -q 'lands under the soft target' "$roles/softunder.md" \
  && ok "SYG_ROLE_SOFT_TARGET=7000: a write landing under the target is untouched" \
  || bad "soft under: rc=$rc out=$out err=$(cat "$home/softunder.err")"
rm -f "$roles/softunder.md"

# 20.4 No stamped notes left (r4): above the target with nothing to archive, the write lands with
# ONE warning; above 10000 with the knob set, the hard refusal still fires.
python3 - "$roles/softwarn.md" <<'PY'
import sys
open(sys.argv[1], "w").write(
    '---\nrole: "Softwarn role"\nsyg_role: true\nstatus: "busy"\n---\n\n'
    f'## Charter\n{"x" * 400}\n\n'
    '## Handoff\n- Curated bullet without a stamp stays\n\n'
    '## Next\n- step\n'
)
PY
pad_under_cap "$roles/softwarn.md" 7500
out=$(SYG_ROLE_SOFT_TARGET=7000 "$CR" --note "pushes past the target with no stamps $(printf '%0150d' 0)" --file "$roles/softwarn.md" 2>"$home/softwarn.err"); rc=$?
[ $rc = 0 ] \
  && grep -Eq '^claude-role: warning: softwarn\.md still renders [0-9]+/10000, above soft target 7000 \(no archivable stamped Handoff notes\)$' "$home/softwarn.err" \
  && [ "$(grep -c 'above soft target' "$home/softwarn.err")" = 1 ] \
  && [ ! -e "$roles/archive/softwarn-handoff-archive-$today.md" ] \
  && grep -q 'Curated bullet without a stamp stays' "$roles/softwarn.md" \
  && grep -q 'pushes past the target with no stamps' "$roles/softwarn.md" \
  && ok "no stamped notes: write lands above the target with exactly one soft warning" \
  || bad "soft warn: rc=$rc out=$out err=$(cat "$home/softwarn.err")"
rm -f "$roles/softwarn.md"
# 20.4b Partial trim (driver row): archiving every note but the newest still leaves the render
# above the target — the soft path commits what it archived (unlike the hard path's
# all-or-nothing), the write lands, and the still-above-target warning fires once.
soft_note "$roles/softpart.md" 475 "$d2" "$d1"
add_kept_note "$roles/softpart.md"
pad_under_cap "$roles/softpart.md" 8900
softpart_arch="$roles/archive/softpart-handoff-archive-$today.md"
out=$(SYG_ROLE_SOFT_TARGET=7000 "$CR" --note "crosses the target, notes cannot reach it $(printf '%0150d' 0)" --file "$roles/softpart.md" 2>"$home/softpart.err"); rc=$?
[ $rc = 0 ] \
  && grep -Eq '^claude-role: warning: softpart\.md still renders [0-9]+/10000, above soft target 7000 \(only the newest stamped Handoff note is left, and it stays\)$' "$home/softpart.err" \
  && [ "$(grep -c 'above soft target' "$home/softpart.err")" = 1 ] \
  && grep -qF "archived 2 oldest Handoff notes to archive/softpart-handoff-archive-$today.md" <<< "$out" \
  && grep -q 'soft note one' "$softpart_arch" && grep -q 'soft note two' "$softpart_arch" \
  && ! grep -q 'soft note one' "$roles/softpart.md" && ! grep -q 'soft note two' "$roles/softpart.md" \
  && grep -q 'crosses the target, notes cannot reach it' "$roles/softpart.md" \
  && ok "partial trim: every note but the newest archived, write lands above target with one warning" \
  || bad "soft partial: rc=$rc out=$out err=$(cat "$home/softpart.err")"
rm -f "$roles/softpart.md" "$softpart_arch"
python3 - "$roles/softref.md" <<'PY'
import sys
open(sys.argv[1], "w").write(
    '---\nrole: "Softref role"\nsyg_role: true\nstatus: "busy"\n---\n\n'
    f'## Charter\n{"x" * 400}\n\n'
    '## Handoff\n- Curated bullet without a stamp stays\n\n'
    '## Next\n- step\n'
)
PY
pad_under_cap "$roles/softref.md" 9990
err=$(SYG_ROLE_SOFT_TARGET=7000 "$CR" --note "$(printf '%0150d' 0)" --file "$roles/softref.md" 2>&1); rc=$?
[ $rc = 1 ] && grep -q 'refused, nothing written' <<< "$err" && [ ! -e "$roles/archive/softref-handoff-archive-$today.md" ] \
  && ok "knob set: a write pushing above 10000 with no notes still refuses (hard path intact)" \
  || bad "soft hard-refusal: rc=$rc err=$err"
rm -f "$roles/softref.md"

# 20.5 Knob validation (r5): non-numeric and at-cap values warn once and disable; 0 disables
# silently; 7000 is active (a crossing write archives).
for bad_soft in abc 20000; do
    soft_note "$roles/softbad-$bad_soft.md" 300 "$d2" "$d1"
    pad_under_cap "$roles/softbad-$bad_soft.md" 7500
    out=$(SYG_ROLE_SOFT_TARGET="$bad_soft" "$CR" --note "grows past a would-be target $(printf '%0150d' 0)" --file "$roles/softbad-$bad_soft.md" 2>"$home/softbad-$bad_soft.err"); rc=$?
    [ $rc = 0 ] && [ "$(grep -c 'claude-role: invalid SYG_ROLE_SOFT_TARGET' "$home/softbad-$bad_soft.err")" = 1 ] \
      && ! grep -q 'above soft target' "$home/softbad-$bad_soft.err" \
      && [ ! -e "$roles/archive/softbad-$bad_soft-handoff-archive-$today.md" ] \
      && grep -q 'soft note one' "$roles/softbad-$bad_soft.md" \
      && ok "SYG_ROLE_SOFT_TARGET=$bad_soft: warns once, disabled, no trim, no soft warning" \
      || bad "soft bad '$bad_soft': rc=$rc err=$(cat "$home/softbad-$bad_soft.err")"
done
grep -qF "claude-role: invalid SYG_ROLE_SOFT_TARGET 'abc'; disabled" "$home/softbad-abc.err" \
  && ok "non-numeric soft value warning names the value (disabled)" || bad "soft abc warning: $(cat "$home/softbad-abc.err")"
grep -qF 'claude-role: invalid SYG_ROLE_SOFT_TARGET 20000; at or above the 10000-char hard cap, disabled' "$home/softbad-20000.err" \
  && ok "at-cap soft value warning names the value and the 10000 cap" || bad "soft 20000 warning: $(cat "$home/softbad-20000.err")"
rm -f "$roles"/softbad-*.md
soft_note "$roles/softzero.md" 300 "$d2" "$d1"
pad_under_cap "$roles/softzero.md" 7500
out=$(SYG_ROLE_SOFT_TARGET=0 "$CR" --note "grows past a would-be target $(printf '%0150d' 0)" --file "$roles/softzero.md" 2>"$home/softzero.err"); rc=$?
[ $rc = 0 ] && [ ! -s "$home/softzero.err" ] && [ ! -e "$roles/archive/softzero-handoff-archive-$today.md" ] \
  && grep -q 'soft note one' "$roles/softzero.md" \
  && ok "SYG_ROLE_SOFT_TARGET=0: disabled silently (no warning, no trim)" \
  || bad "soft zero: rc=$rc err=$(cat "$home/softzero.err")"
rm -f "$roles/softzero.md"
python3 - "$roles/softlive.md" "$d2" <<'PY'
import sys
path, d2 = sys.argv[1:3]
open(path, "w").write(
    '---\nrole: "Softlive role"\nsyg_role: true\nstatus: "busy"\n---\n\n'
    f'## Charter\n{"x" * 400}\n\n'
    '## Handoff\n'
    f'- **{d2} 09:00:** soft live note {"a" * 500}\n\n'
    '## Next\n- step\n'
)
PY
add_kept_note "$roles/softlive.md"
pad_under_cap "$roles/softlive.md" 7200
softlive_arch="$roles/archive/softlive-handoff-archive-$today.md"
out=$(SYG_ROLE_SOFT_TARGET=7000 "$CR" --note "proves the knob is live $(printf '%0150d' 0)" --file "$roles/softlive.md" 2>"$home/softlive.err"); rc=$?
[ $rc = 0 ] && [ ! -s "$home/softlive.err" ] && grep -q '^archived 1 oldest Handoff notes' <<< "$out" \
  && [ -e "$softlive_arch" ] \
  && ok "SYG_ROLE_SOFT_TARGET=7000: the knob is active (a crossing write archives)" \
  || bad "soft live: rc=$rc out=$out err=$(cat "$home/softlive.err")"
rm -f "$roles/softlive.md" "$softlive_arch"

# 20.6 Growth guard (r6): re-setting an identical status above the target does not grow the render,
# so nothing trims and no warning prints.
soft_now=$(date '+%F %H:%M')
python3 - "$roles/softstill.md" "$soft_now" "$d2" "$d1" <<'PY'
import sys
path, now, d2, d1 = sys.argv[1:5]
open(path, "w").write(
    f'---\nrole: "Softstill role"\nsyg_role: true\nstatus: "steady"\nupdated: {now}\nstatus_at: {now}\n---\n\n'
    f'## Charter\n{"x" * 400}\n\n'
    '## Handoff\n'
    f'- **{d2} 09:00:** soft still note one {"a" * 300}\n'
    f'- **{d1} 10:00:** soft still note two {"b" * 300}\n\n'
    '## Next\n- step\n'
)
PY
pad_under_cap "$roles/softstill.md" 7500
out=$(SYG_ROLE_SOFT_TARGET=7000 "$CR" --set status="steady" --file "$roles/softstill.md" 2>"$home/softstill.err"); rc=$?
[ $rc = 0 ] && [ ! -s "$home/softstill.err" ] && [ ! -e "$roles/archive/softstill-handoff-archive-$today.md" ] \
  && ! grep -q '^archived' <<< "$out" \
  && grep -q 'soft still note one' "$roles/softstill.md" && grep -q 'soft still note two' "$roles/softstill.md" \
  && ok "growth guard: an identical status above the target trims nothing, warns nothing" \
  || bad "soft growth guard: rc=$rc out=$out err=$(cat "$home/softstill.err")"
rm -f "$roles/softstill.md"

# 20.7 Refusal preserved under the knob (H1 regression): with the knob set, an already-over-cap
# file whose single stamped note cannot reach the cap used to land silently above the cap — the
# soft trim shrank new_size, and the hard-cap predicate recomputed its growth half from the
# shrunk size, so the refusal skipped. The growth half is now captured before the soft trim
# (hard_growth), so the write is refused, nothing lands, nothing archives, byte-identical file.
python3 - "$roles/softcap.md" "$d2" <<'PY'
import sys
path, d2 = sys.argv[1:3]
open(path, "w").write(
    '---\nrole: "Softcap role"\nsyg_role: true\nstatus: "busy"\n---\n\n'
    '## Charter\n' + 'x' * 9000 + '\n\n'
    '## Handoff\n'
    f'- **{d2} 09:00:** soft cap note ' + 'a' * 300 + '\n\n'
    '## Next\n- step\n'
)
PY
cp "$roles/softcap.md" "$home/softcap-before.md"
out=$(SYG_ROLE_SOFT_TARGET=7000 "$CR" --note "grows an already-over-cap file $(printf '%0150d' 0)" --file "$roles/softcap.md" 2>"$home/softcap.err"); rc=$?
[ $rc = 1 ] \
  && grep -q 'refused, nothing written' "$home/softcap.err" \
  && cmp -s "$home/softcap-before.md" "$roles/softcap.md" \
  && [ ! -e "$roles/archive/softcap-handoff-archive-$today.md" ] \
  && [ -z "$out" ] \
  && ok "over-cap file + knob: soft trim cannot turn the refusal into a silent above-cap write" \
  || bad "soft refusal preserve: rc=$rc out=$out err=$(cat "$home/softcap.err")"
rm -f "$roles/softcap.md" "$home/softcap-before.md"

# 20.8 Non-note body writes (--next and --need) crossing SYG_ROLE_SOFT_TARGET archive oldest
# stamped Handoff notes toward the target.
soft_note "$roles/softnext.md" 500 "$d2" "$d1"
pad_under_cap "$roles/softnext.md" 7300
softnext_arch="$roles/archive/softnext-handoff-archive-$today.md"
out=$(SYG_ROLE_SOFT_TARGET=7000 "$CR" --next "crosses soft target via next $(printf '%0150d' 0)" --file "$roles/softnext.md" 2>"$home/softnext.err"); rc=$?
softnext_n=$(sed -n 's/^softnext\.md: \([0-9]*\)\/10000 chars at session start.*/\1/p' <<< "$out")
[ $rc = 0 ] && [ ! -s "$home/softnext.err" ] \
  && grep -qF "archived 1 oldest Handoff notes to archive/softnext-handoff-archive-$today.md" <<< "$out" \
  && [ -n "$softnext_n" ] && [ "$softnext_n" -le 7000 ] \
  && grep -q 'soft note one' "$softnext_arch" && ! grep -q 'soft note two' "$softnext_arch" \
  && ! grep -q 'soft note one' "$roles/softnext.md" && grep -q 'soft note two' "$roles/softnext.md" \
  && grep -q 'crosses soft target via next' "$roles/softnext.md" \
  && ok "SYG_ROLE_SOFT_TARGET=7000: --next crossing target archives oldest stamped Handoff notes" \
  || bad "soft --next: rc=$rc n=$softnext_n out=$out err=$(cat "$home/softnext.err")"
rm -f "$roles/softnext.md" "$softnext_arch"

soft_note "$roles/softneed.md" 500 "$d2" "$d1"
pad_under_cap "$roles/softneed.md" 7200
softneed_arch="$roles/archive/softneed-handoff-archive-$today.md"
out=$(SYG_ROLE_SOFT_TARGET=7000 "$CR" --need "crosses soft target via need $(printf '%0150d' 0)" --file "$roles/softneed.md" 2>"$home/softneed.err"); rc=$?
softneed_n=$(sed -n 's/^softneed\.md: \([0-9]*\)\/10000 chars at session start.*/\1/p' <<< "$out")
[ $rc = 0 ] && [ ! -s "$home/softneed.err" ] \
  && grep -qF "archived 1 oldest Handoff notes to archive/softneed-handoff-archive-$today.md" <<< "$out" \
  && [ -n "$softneed_n" ] && [ "$softneed_n" -le 7000 ] \
  && grep -q 'soft note one' "$softneed_arch" && ! grep -q 'soft note two' "$softneed_arch" \
  && ! grep -q 'soft note one' "$roles/softneed.md" && grep -q 'soft note two' "$roles/softneed.md" \
  && grep -q 'crosses soft target via need' "$roles/softneed.md" \
  && ok "SYG_ROLE_SOFT_TARGET=7000: --need crossing target archives oldest stamped Handoff notes" \
  || bad "soft --need: rc=$rc n=$softneed_n out=$out err=$(cat "$home/softneed.err")"
rm -f "$roles/softneed.md" "$softneed_arch"

# 20.9 --set --handoff FILE with SYG_ROLE_SOFT_TARGET set and render above target (<= cap)
# does NOT soft-trim and emits NO soft warning.
soft_note "$roles/softhandoff.md" 100 "$d2" "$d1"
pad_under_cap "$roles/softhandoff.md" 6600
python3 - "$home/softhandoff-in.md" "$d2" "$d1" <<'PY'
import sys
path, d2, d1 = sys.argv[1:4]
open(path, "w").write(
    '## Handoff\n'
    f'- **{d2} 09:00:** rewritten note one {"a" * 500}\n'
    f'- **{d1} 10:00:** rewritten note two {"b" * 500}\n'
)
PY
out=$(SYG_ROLE_SOFT_TARGET=7000 "$CR" --set --handoff "$home/softhandoff-in.md" --file "$roles/softhandoff.md" 2>"$home/softhandoff.err"); rc=$?
softhandoff_n=$(sed -n 's/^softhandoff\.md: \([0-9]*\)\/10000 chars at session start.*/\1/p' <<< "$out")
[ $rc = 0 ] && [ ! -s "$home/softhandoff.err" ] \
  && [ ! -e "$roles/archive/softhandoff-handoff-archive-$today.md" ] \
  && ! grep -q '^archived' <<< "$out" \
  && [ -n "$softhandoff_n" ] && [ "$softhandoff_n" -gt 7000 ] && [ "$softhandoff_n" -le 10000 ] \
  && grep -q 'rewritten note one' "$roles/softhandoff.md" && grep -q 'rewritten note two' "$roles/softhandoff.md" \
  && ok "SYG_ROLE_SOFT_TARGET=7000: --set --handoff FILE above target does not soft-trim or warn" \
  || bad "soft --handoff: rc=$rc n=$softhandoff_n out=$out err=$(cat "$home/softhandoff.err")"
rm -f "$roles/softhandoff.md" "$home/softhandoff-in.md"

# 20.10 Age archive + soft trim firing on ONE write: archive contains age block first, then
# soft-target block; stdout prints both archived lines before the size line.
python3 - "$roles/softage.md" <<'PY'
import sys
open(sys.argv[1], "w").write(
    '---\nrole: "SoftAge role"\nstatus: "busy"\nsyg_role: true\n---\n\n'
    f'## Charter\n{"x" * 400}\n\n'
    '## Handoff\n'
    '- **11-20 09:00:** aged note moves first\n'
    f'- **11-29 10:00:** recent note moves for soft target {"r" * 450}\n\n'
    '## Next\n- step\n'
)
PY
add_kept_note "$roles/softage.md"
pad_under_cap "$roles/softage.md" 7100
softage_arch="$roles/archive/softage-handoff-archive-$today.md"
out=$(SYG_ROLE_NOW_EPOCH="$age_now" SYG_ROLE_SOFT_TARGET=7000 "$CR" --note "grows past target despite age trim $(printf '%0300d' 0)" --file "$roles/softage.md" 2>"$home/softage.err"); rc=$?
ln_age=$(awk '/\(Handoff notes older than 7d, verbatim\)$/{print NR; exit}' "$softage_arch" 2>/dev/null)
ln_soft=$(awk '/\(oldest Handoff notes, verbatim, toward the soft target 7000\)$/{print NR; exit}' "$softage_arch" 2>/dev/null)
[ $rc = 0 ] && [ ! -s "$home/softage.err" ] \
  && [ "$(grep -c '^## Moved by claude-role ' "$softage_arch")" = 2 ] \
  && [ -n "$ln_age" ] && [ -n "$ln_soft" ] && [ "$ln_age" -lt "$ln_soft" ] \
  && grep -q 'aged note moves first' "$softage_arch" && grep -q 'recent note moves for soft target' "$softage_arch" \
  && ! grep -q 'aged note moves first' "$roles/softage.md" && ! grep -q 'recent note moves for soft target' "$roles/softage.md" \
  && [ "$(wc -l <<< "$out")" = 3 ] \
  && [ "$(sed -n '1p' <<< "$out")" = "archived 1 Handoff note older than 7d to archive/softage-handoff-archive-$today.md" ] \
  && [ "$(sed -n '2p' <<< "$out")" = "archived 1 oldest Handoff notes to archive/softage-handoff-archive-$today.md" ] \
  && grep -Eq '^softage\.md: [0-9]+/10000 chars at session start \(rendered, not wc bytes\)$' <<< "$(sed -n '3p' <<< "$out")" \
  && ok "age archive + soft trim on one write: age block before soft block, both stdout lines before size line" \
  || bad "soft+age: rc=$rc ln_age=$ln_age ln_soft=$ln_soft out=[$out] err=$(cat "$home/softage.err") arch=$(cat "$softage_arch" 2>/dev/null)"
rm -f "$roles/softage.md" "$softage_arch"

# 21. Stamped-note shapes and the newest note (TASK-474). A stamp with no colon after its time, or
# with a ~ before the time, is a stamped note; a date with no time is not. A soft trim
# never moves the newest stamped note already in the file, --note writes included.
for shape in bold tilde; do
    case "$shape" in
        bold) older_line="- **$d2 09:00** (no colon) older shape $(printf '%0700d' 0 | tr 0 a)" ;;
        tilde) older_line="- $d2 ~09:00 tilde older shape $(printf '%0700d' 0 | tr 0 a)" ;;
    esac
    python3 - "$roles/softshape-$shape.md" "$d1" "$older_line" <<'PY'
import sys
path, d1, older = sys.argv[1:4]
open(path, "w").write(
    '---\nrole: "Softshape role"\nsyg_role: true\nstatus: "busy"\n---\n\n'
    f'## Charter\n{"x" * 400}\n\n'
    '## Handoff\n'
    '- 10-15 minute runs stay unstamped\n'
    f'{older}\n'
    f'- **{d1} 10:00:** newer colon note {"b" * 300}\n\n'
    '## Next\n- step\n'
)
PY
    pad_under_cap "$roles/softshape-$shape.md" 7400
    shape_arch="$roles/archive/softshape-$shape-handoff-archive-$today.md"
    out=$(SYG_ROLE_SOFT_TARGET=7000 "$CR" --next "crosses the target via next $(printf '%0150d' 0)" --file "$roles/softshape-$shape.md" 2>"$home/softshape.err"); rc=$?
    [ $rc = 0 ] && [ ! -s "$home/softshape.err" ] \
      && grep -qF "archived 1 oldest Handoff notes to archive/softshape-$shape-handoff-archive-$today.md" <<< "$out" \
      && grep -q 'older shape' "$shape_arch" \
      && ! grep -q 'older shape' "$roles/softshape-$shape.md" \
      && grep -q 'newer colon note' "$roles/softshape-$shape.md" \
      && grep -q '^- 10-15 minute runs stay unstamped' "$roles/softshape-$shape.md" \
      && ok "archive: an older note stamped without the colon ($shape shape) goes before a newer one" \
      || bad "older no-colon note ($shape): rc=$rc out=$out err=$(cat "$home/softshape.err") arch=$(cat "$shape_arch" 2>/dev/null)"
    rm -f "$roles/softshape-$shape.md" "$shape_arch"
done

# 21.2 Newest protected (soft path, write adds no note): two stamped notes that must both move to
# reach the target. Only the older one moves; the newest stays and the still-above-target warning fires.
python3 - "$roles/softnew.md" "$d2" "$d1" <<'PY'
import sys
path, d2, d1 = sys.argv[1:4]
open(path, "w").write(
    '---\nrole: "Softnew role"\nsyg_role: true\nstatus: "busy"\n---\n\n'
    f'## Charter\n{"x" * 400}\n\n'
    '## Handoff\n'
    f'- **{d2} 09:00:** softnew older {"a" * 500}\n'
    f'- **{d1} 10:00:** softnew newest {"b" * 500}\n\n'
    '## Next\n- step\n'
)
PY
pad_under_cap "$roles/softnew.md" 7800
softnew_arch="$roles/archive/softnew-handoff-archive-$today.md"
out=$(SYG_ROLE_SOFT_TARGET=7000 "$CR" --next "crosses the target, newest stays $(printf '%0150d' 0)" --file "$roles/softnew.md" 2>"$home/softnew.err"); rc=$?
[ $rc = 0 ] \
  && grep -qF "archived 1 oldest Handoff notes to archive/softnew-handoff-archive-$today.md" <<< "$out" \
  && grep -q 'softnew older' "$softnew_arch" && ! grep -q 'softnew newest' "$softnew_arch" \
  && grep -q 'softnew newest' "$roles/softnew.md" && ! grep -q 'softnew older' "$roles/softnew.md" \
  && grep -Eq "^claude-role: warning: softnew\.md still renders [0-9]+/10000, above soft target 7000 \(only the newest stamped Handoff note is left, and it stays\)\$" "$home/softnew.err" \
  && ok "soft trim without a --note: the newest stamped note stays; the older one moves, one warning" \
  || bad "newest protected: rc=$rc out=$out err=$(cat "$home/softnew.err") arch=$(cat "$softnew_arch" 2>/dev/null)"
rm -f "$roles/softnew.md" "$softnew_arch"

# 21.2b The same under a --note write, with a bare-time newest note: document order says which is newest,
# not the parsed date (a bare time has none).
python3 - "$roles/softbare.md" "$d1" <<'PY'
import sys
path, d1 = sys.argv[1:3]
open(path, "w").write(
    '---\nrole: "Softbare role"\nsyg_role: true\nstatus: "busy"\n---\n\n'
    f'## Charter\n{"x" * 400}\n\n'
    '## Handoff\n'
    f'- **{d1} 10:00:** softbare dated {"a" * 500}\n'
    f'- **19:50:** softbare hold {"b" * 500}\n\n'
    '## Next\n- step\n'
)
PY
pad_under_cap "$roles/softbare.md" 7800
softbare_arch="$roles/archive/softbare-handoff-archive-$today.md"
out=$(SYG_ROLE_SOFT_TARGET=7000 "$CR" --note "softbare added $(printf '%0150d' 0)" --file "$roles/softbare.md" 2>"$home/softbare.err"); rc=$?
[ $rc = 0 ] \
  && grep -qF "archived 1 oldest Handoff notes to archive/softbare-handoff-archive-$today.md" <<< "$out" \
  && grep -q 'softbare dated' "$softbare_arch" && ! grep -q 'softbare hold' "$softbare_arch" \
  && grep -q 'softbare hold' "$roles/softbare.md" && grep -q 'softbare added' "$roles/softbare.md" \
  && ! grep -q 'softbare dated' "$roles/softbare.md" \
  && ok "soft trim under a --note: the newest note already in the file stays, a bare-time one too" \
  || bad "newest protected under --note: rc=$rc out=$out err=$(cat "$home/softbare.err") arch=$(cat "$softbare_arch" 2>/dev/null)"
rm -f "$roles/softbare.md" "$softbare_arch"

# 21.3 Unstamped dated bullet stays: a date with no time (and a range such as 10-15) is never archived.
python3 - "$roles/softdate.md" "$d2" "$d1" <<'PY'
import sys
path, d2, d1 = sys.argv[1:4]
open(path, "w").write(
    '---\nrole: "Softdate role"\nsyg_role: true\nstatus: "busy"\n---\n\n'
    f'## Charter\n{"x" * 400}\n\n'
    '## Handoff\n'
    '- 10-15 minute runs, range 10-15 to 10-17\n'
    f'- **{d2} 09:00:** softdate stamped {"a" * 700}\n'
    f'- **{d1} 10:00:** softdate newer {"b" * 200}\n\n'
    '## Next\n- step\n'
)
PY
pad_under_cap "$roles/softdate.md" 7400
out=$(SYG_ROLE_SOFT_TARGET=7000 "$CR" --next "crosses the target, dates stay $(printf '%0150d' 0)" --file "$roles/softdate.md" 2>"$home/softdate.err"); rc=$?
[ $rc = 0 ] && [ ! -s "$home/softdate.err" ] \
  && grep -qF "archived 1 oldest Handoff notes to archive/softdate-handoff-archive-$today.md" <<< "$out" \
  && grep -q '^- 10-15 minute runs, range 10-15 to 10-17$' "$roles/softdate.md" \
  && ! grep -q '10-15 minute runs' "$roles/archive/softdate-handoff-archive-$today.md" \
  && ok "a date with no time and a range such as 10-15 stay unstamped (never archived)" \
  || bad "unstamped dates: rc=$rc out=$out err=$(cat "$home/softdate.err")"
rm -f "$roles/softdate.md" "$roles/archive/softdate-handoff-archive-$today.md"

# 22. A run of blank lines left where archived notes stood becomes one; blank runs elsewhere, fenced
# ones included, stay.
printf -- '---\nrole: "Gap role"\nsyg_role: true\nstatus: "busy"\n---\n\n## Charter\nc\n\n\ncharter after two blanks\n\n## Handoff\n- Curated summary stays\n\n- **11-20 09:00:** gap aged one\n\n- **11-20 10:00:** gap aged two\n\n- **11-28 15:00:** gap recent stays\n\n```\nfenced\n\n\nfenced after two blanks\n```\n\n## Next\n- step\n' > "$roles/gapage.md"
SYG_ROLE_NOW_EPOCH="$age_now" "$CR" --set status="checked" --file "$roles/gapage.md" >/dev/null 2>"$home/gapage.err"; rc=$?
got=$(sed -n '/^## Charter$/,$p' "$roles/gapage.md")
want=$(printf '## Charter\nc\n\n\ncharter after two blanks\n\n## Handoff\n- Curated summary stays\n\n- **11-28 15:00:** gap recent stays\n\n```\nfenced\n\n\nfenced after two blanks\n```\n\n## Next\n- step\n')
[ $rc = 0 ] && [ "$got" = "$want" ] \
  && ok "age-archive: the blank run left by moved notes is one blank line; other blank runs stay" \
  || bad "age-archive blank run: rc=$rc err=$(cat "$home/gapage.err") got=$got"
rm -f "$roles/gapage.md" "$roles/archive/gapage-handoff-archive-$today.md"
python3 - "$roles/gaptrim.md" "$d2" "$d1" <<'PY'
import sys
path, d2, d1 = sys.argv[1:4]
open(path, "w").write(
    '---\nrole: "Gap role"\nsyg_role: true\nstatus: "busy"\n---\n\n'
    '## Charter\nc\n\n\ncharter after two blanks\n\n'
    '## Handoff\n\n'
    f'- **{d2} 09:00:** gap trim one {"a" * 300}\n\n'
    f'- **{d2} 10:00:** gap trim two {"b" * 300}\n\n'
    f'- **{d1} 10:00:** gap trim newest\n\n'
    '## Next\n- step\n'
)
PY
pad_under_cap "$roles/gaptrim.md" 7400
out=$(SYG_ROLE_SOFT_TARGET=7000 "$CR" --next "crosses the target $(printf '%0150d' 0)" --file "$roles/gaptrim.md" 2>"$home/gaptrim.err"); rc=$?
got=$(sed -n '/^## Charter$/,/^## Next$/p' "$roles/gaptrim.md" | sed 's/^x*c$/c/')
want=$(printf '## Charter\nc\n\n\ncharter after two blanks\n\n## Handoff\n\n- **%s 10:00:** gap trim newest\n\n## Next\n' "$d1")
[ $rc = 0 ] && grep -q '^archived 2 oldest Handoff notes' <<< "$out" && [ "$got" = "$want" ] \
  && ok "soft trim: the blank run left by moved notes is one blank line; other blank runs stay" \
  || bad "soft trim blank run: rc=$rc out=$out err=$(cat "$home/gaptrim.err") got=$got"
rm -f "$roles/gaptrim.md" "$roles/archive/gaptrim-handoff-archive-$today.md"

# 22.2 The soft trim keeps the newest note, and the cap then forces the hard trim to move it.
python3 - "$roles/softthen.md" "$d2" "$d1" <<'PY'
import sys
path, d2, d1 = sys.argv[1:4]
open(path, "w").write(
    '---\nrole: "Softthen role"\nsyg_role: true\nstatus: "busy"\n---\n\n'
    f'## Charter\n{"x" * 400}\n\n'
    '## Handoff\n'
    f'- **{d2} 09:00:** softthen older {"a" * 100}\n'
    f'- **{d1} 10:00:** softthen newest {"b" * 1500}\n\n'
    '## Next\n- step\n'
)
PY
pad_under_cap "$roles/softthen.md" 9990
softthen_arch="$roles/archive/softthen-handoff-archive-$today.md"
out=$(SYG_ROLE_SOFT_TARGET=7000 "$CR" --next "forces the cap $(printf '%0400d' 0)" --file "$roles/softthen.md" 2>"$home/softthen.err"); rc=$?
ln_soft=$(grep -n 'toward the soft target 7000)$' "$softthen_arch" 2>/dev/null | cut -d: -f1)
ln_older=$(grep -n 'softthen older' "$softthen_arch" 2>/dev/null | cut -d: -f1)
ln_hard=$(grep -n 'to fit the 10000 cap)$' "$softthen_arch" 2>/dev/null | cut -d: -f1)
ln_newest=$(grep -n 'softthen newest' "$softthen_arch" 2>/dev/null | cut -d: -f1)
[ $rc = 0 ] && [ -n "$ln_soft" ] && [ -n "$ln_older" ] && [ -n "$ln_hard" ] && [ -n "$ln_newest" ] \
  && [ "$ln_soft" -lt "$ln_older" ] && [ "$ln_older" -lt "$ln_hard" ] && [ "$ln_hard" -lt "$ln_newest" ] \
  && ! grep -q 'softthen older\|softthen newest' "$roles/softthen.md" \
  && grep -Eq '^claude-role: warning: softthen\.md still renders [0-9]+/10000, above soft target 7000 \(no archivable stamped Handoff notes\)$' "$home/softthen.err" \
  && ok "soft trim keeps the newest note, then the cap moves it in the same write" \
  || bad "soft then hard: rc=$rc out=$out err=$(cat "$home/softthen.err") lines=$ln_soft/$ln_older/$ln_hard/$ln_newest"
rm -f "$roles/softthen.md" "$softthen_arch"

echo "claude-role-archive probe: $pass passed, $fail failed"
[ "$fail" = 0 ]
