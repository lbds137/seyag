#!/bin/bash
# Hermetic probe for plugins/seyag/bin/claude-role (sections 1-18): read/write verbs (--in-person,
# --json, --list, --set, --stamp, --need, --need-done, --note, --size, --next, --lint), hook mode, cap
# refusal, migrate and the write-time clock check. Archive, config-knob, due-time, age-archive,
# soft-target and unknown-argument cases live in tests/claude-role-archive.probe.sh; the shared setup
# (pass/fail, the unset list, the temp home) is in tests/claude-role-fixture.sh.
# Every run points SYG_ROLE_DIR at a temp dir, with SYG_CONFIG=0 so no user config leaks in.
# Usage: tests/claude-role.probe.sh   (from anywhere)

set -uo pipefail
REPO_TESTS="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CR_TMP_NAME=claude-role-probe
# shellcheck source=tests/claude-role-fixture.sh
. "$REPO_TESTS/claude-role-fixture.sh" || { echo "FAIL: cannot source tests/claude-role-fixture.sh"; exit 1; }

# Nested frontmatter (the memory system's layout), an In Person section between two others.
cat > "$roles/alpha.md" <<'EOF'
---
metadata:
  role: "Alpha role"
  syg_role: true
  status: "busy"
---

## Next
- not a person item

## In Person
- Paste the script — unblocks renames (added 2026-09-27)
- Reboot once — confirms the fix (added 2026-09-26)
  continuation line, not a bullet

## Handoff
- also not a person item
EOF
# A role with no In Person section, and a README that isn't a role.
printf -- '---\nrole: Beta role\nsyg_role: true\n---\n\n## Next\n- nothing\n' > "$roles/beta.md"
printf -- '# Roles\n\n## In Person\n- format example, not a role\n' > "$roles/README.md"
# A heading that only starts with the section name doesn't count.
printf -- '---\nrole: Gamma role\nsyg_role: true\n---\n\n## In Person, historically\n- old note\n' > "$roles/gamma.md"

# An emptied section with a placeholder bullet has no items.
printf -- '---\nrole: Delta role\nsyg_role: true\n---\n\n## In Person\n- (none)\n' > "$roles/delta.md"
# CRLF line endings (a file saved on Windows) must still parse, without a stray \r in the values.
printf -- '---\r\nrole: "Epsilon role"\r\nsyg_role: true\r\nstatus: "idle"\r\n---\r\n\r\n## In Person\r\n- Sign in — unblocks sync (added 2026-09-27)\r\n' > "$roles/epsilon.md"

out=$("$CR" --in-person); rc=$?
[ $rc = 0 ] && ok "--in-person exits 0" || bad "--in-person exits 0 (rc $rc)"
grep -q "^Alpha role  (alpha.md)$" <<< "$out" && ok "role header printed" || bad "role header missing"
[ "$(grep -c '^  - ' <<< "$out")" = 3 ] && ok "exactly the 3 In Person bullets (alpha 2, epsilon 1)" || bad "bullet count: $out"
grep -q "Delta role" <<< "$out" && bad "placeholder bullet counted as an item" || ok "placeholder-only section omitted"
grep -q "^Epsilon role  (epsilon.md)$" <<< "$out" && ok "CRLF role listed" || bad "CRLF role missing"
grep -q $'\r' <<< "$out" && bad "stray CR in --in-person output" || ok "no CR in --in-person output"
grep -q "not a person item" <<< "$out" && bad "leaked a bullet from another section" || ok "other sections excluded"
grep -q "Beta role" <<< "$out" && bad "role with no In Person items printed" || ok "empty role omitted"
grep -q "format example" <<< "$out" && bad "README treated as a role" || ok "README skipped"
grep -q "old note" <<< "$out" && bad "look-alike heading matched" || ok "look-alike heading ignored"

json=$("$CR" --json); rc=$?
[ $rc = 0 ] && ok "--json exits 0" || bad "--json exits 0 (rc $rc)"
[ "$(jq '.roles | length' <<< "$json")" = 5 ] && ok "--json lists the 5 roles, not README" || bad "--json role count: $json"
got=$(jq -c '.roles[] | select(.file == "epsilon.md") | [.status, .deck[0].what]' <<< "$json")
[ "$got" = '["idle","Sign in"]' ] && ok "--json reads a CRLF role cleanly" || bad "--json CRLF role: $got"
got=$(jq -c '.roles[] | select(.file == "alpha.md") | [.status, .deck[0]]' <<< "$json")
[ "$got" = '["busy",{"what":"Paste the script","unblocks":"unblocks renames","added":"2026-09-27"}]' ] \
    && ok "--json splits a bullet into what/unblocks/added" || bad "--json bullet split: $got"
got=$(jq -r '.roles[] | select(.file == "alpha.md") | .next' <<< "$json")
[ "$got" = "- not a person item" ] && ok "--json carries the Next section" || bad "--json next: '$got'"

# --list: folder, role, the `parked:`, `privacy:` and `route:` fields (each empty when absent), README excluded.
printf -- '---\nmetadata:\n  role: "Zeta role"\n  syg_role: true\n  parked: "her call 2026-10-04"\n---\n' > "$roles/zeta.md"
printf -- '---\nmetadata:\n  role: "Eta role"\n  syg_role: true\n  privacy: "personal"\n---\n' > "$roles/eta.md"
printf -- '---\nmetadata:\n  role: "Theta role"\n  syg_role: true\n  route: lane-two\n---\n' > "$roles/theta.md"
out=$("$CR" --list); rc=$?
[ $rc = 0 ] && ok "--list exits 0" || bad "--list exits 0 (rc $rc)"
grep -qxF $'zeta\tZeta role\ther call 2026-10-04\t\t' <<< "$out" && ok "--list carries the parked field" || bad "--list parked: $out"
grep -qxF $'eta\tEta role\t\tpersonal\t' <<< "$out" && ok "--list carries the privacy field" || bad "--list privacy: $out"
grep -qxF $'theta\tTheta role\t\t\tlane-two' <<< "$out" && ok "--list carries the route field" || bad "--list route: $out"
grep -qxF $'beta\tBeta role\t\t\t' <<< "$out" && ok "--list: plain role has empty third to fifth columns" || bad "--list plain: $out"
[ "$(wc -l <<< "$out")" = 8 ] && ok "--list: 8 roles, no README" || bad "--list count: $out"
rm "$roles/zeta.md" "$roles/eta.md" "$roles/theta.md"

# --list parses escaped and hand-written values exactly as field() does, and only frontmatter counts:
# a role: line in the body (after the closing ---) is not a role. A CRLF file lists cleanly, and a
# dated -archive- copy is not listed even with a role.
printf -- '---\nrole: "A\\tB"\nsyg_role: true\nroute: %s\n---\n' "'it''s'" > "$roles/esc.md"
printf -- '---\nrole: "X\\n"\nsyg_role: true\n---\n' > "$roles/escnl.md"
printf -- '---\nnot-a-key: x\n---\n\n## Charter\nrole: body line\n' > "$roles/bodyrole.md"
printf -- '---\r\nrole: "Old role"\r\n---\r\n' > "$roles/retired-archive-2026-01-01.md"
out=$("$CR" --list); rc=$?
[ $rc = 0 ] && ok "--list edge cases exit 0" || bad "--list edge cases rc: $rc"
grep -qxF $'esc\tA B\t\t\tit\'s' <<< "$out" && ok "--list: an escaped tab flattens to a space and single-quoted '' unquotes" || bad "--list escapes: $out"
grep -qxF $'escnl\tX\t\t\t' <<< "$out" && ok "--list: an escaped trailing newline flattens away" || bad "--list escnl: $out"
! grep -q '^bodyrole' <<< "$out" && ok "--list: a role: line in the body is not a role" || bad "--list bodyrole: $out"
grep -qxF $'epsilon\tEpsilon role\t\t\t' <<< "$out" && ok "--list: a CRLF file lists cleanly" || bad "--list CRLF: $out"
! grep -q 'Old role' <<< "$out" && ok "--list: an unmarked dated -archive- copy with a role is not listed" || bad "--list archive: $out"
rm "$roles/esc.md" "$roles/escnl.md" "$roles/bodyrole.md" "$roles/retired-archive-2026-01-01.md"

# The read verbs list only files whose frontmatter carries the bare boolean `syg_role: true` (TASK-348):
# a reference file with role-shaped frontmatter but no marker, `syg_role: false` and a quoted "true"
# are not roles; a nested (`metadata:`) marked role is.
printf -- '---\nrole: "Refdoc role"\nstatus: "filed"\nupdated: 2026-10-01\n---\n\n## In Person\n- Refdoc bullet — unblocks nothing (added 2026-10-01)\n' > "$roles/refdoc.md"
printf -- '---\nrole: "Falsey role"\nsyg_role: false\n---\n\n## In Person\n- Falsey bullet — unblocks nothing (added 2026-10-01)\n' > "$roles/falsey.md"
printf -- '---\nrole: "Quoted role"\nsyg_role: "true"\n---\n\n## In Person\n- Quoted bullet — unblocks nothing (added 2026-10-01)\n' > "$roles/quoted.md"
printf -- '---\nmetadata:\n  role: "Nested role"\n  status: "nested-ok"\n  syg_role: true\n---\n' > "$roles/nested.md"
# A marked file with an empty role is no role and no skip: it must not change the TASK-388 counts below.
printf -- '---\nrole: ""\nsyg_role: true\n---\n' > "$roles/emptyrole.md"
out=$("$CR" --list)
! grep -q 'Refdoc role' <<< "$out" && ok "--list: a role-shaped reference file without syg_role is not listed" || bad "--list unmarked reference: $out"
! grep -q 'Falsey role' <<< "$out" && ok "--list: syg_role: false is not listed" || bad "--list syg_role false: $out"
! grep -q 'Quoted role' <<< "$out" && ok "--list: a quoted \"true\" syg_role is not listed" || bad "--list syg_role quoted: $out"
grep -qxF $'nested\tNested role\t\t\t' <<< "$out" && ok "--list: a marked nested (metadata:) role is listed" || bad "--list nested: $out"
out=$("$CR" --board)
! grep -q 'Refdoc role' <<< "$out" && ok "--board: a role-shaped reference file without syg_role is absent" || bad "--board unmarked reference: $out"
grep -q '^Nested role  (nested.md, ' <<< "$out" && ok "--board: a marked nested (metadata:) role is shown" || bad "--board nested: $out"
! grep -qE 'Falsey role|Quoted role' <<< "$out" && ok "--board: syg_role false and quoted \"true\" are absent" || bad "--board false/quoted: $out"
out=$("$CR" --json)
[ "$(jq -r '[.roles[] | select(.file == "refdoc.md" or .file == "falsey.md" or .file == "quoted.md")] | length' <<< "$out")" = 0 ] \
    && ok "--json: unmarked, false and quoted-true files are absent" || bad "--json unmarked: $out"
out=$("$CR" --in-person)
! grep -q 'Refdoc' <<< "$out" && ok "--in-person: a role-shaped reference file without syg_role is absent (its bullet is not listed)" || bad "--in-person unmarked reference: $out"
! grep -qE 'Falsey bullet|Quoted bullet' <<< "$out" && ok "--in-person: syg_role false and quoted \"true\" files' bullets are absent" || bad "--in-person false/quoted: $out"
# TASK-388: each read verb prints exactly ONE stderr hint when it skipped files for the missing
# syg_role marker. This fixture dir skips 4, not 3: README.md (created at the start of the probe
# and never removed) is a non-archive .md without the marker, and every is_role failure counts
# under the one marker-skip class. The marked file with role "" (emptyrole.md) is neither a skip nor a role.
hint='claude-role: 4 files skipped: no syg_role marker (claude-role --migrate --dry-run)'
err=$("$CR" --board 2>&1 >/dev/null); rc=$?
[ $rc = 0 ] && [ "$(grep -cxF "$hint" <<< "$err")" = 1 ] \
  && ok "TASK-388 --board: exactly one stderr hint line for the 4 marker skips (refdoc, falsey, quoted + persistent README)" \
  || bad "TASK-388 --board hint: rc=$rc err=[$err]"
err=$("$CR" --list 2>&1 >/dev/null); rc=$?
[ $rc = 0 ] && [ "$(grep -cxF "$hint" <<< "$err")" = 1 ] \
  && ok "TASK-388 --list: exactly one hint line (not one per file) for the 4 marker skips" \
  || bad "TASK-388 --list hint: rc=$rc err=[$err]"
for verb in --json --in-person; do
    # shellcheck disable=SC2086  # intentional single-word verb
    err=$("$CR" $verb 2>&1 >/dev/null); rc=$?
    [ $rc = 0 ] && [ "$(grep -cxF "$hint" <<< "$err")" = 1 ] \
      && ok "TASK-388 $verb: exactly one stderr hint line for the 4 marker skips" \
      || bad "TASK-388 $verb hint: rc=$rc err=[$err]"
done
out=$("$CR" --board 2>/dev/null)
! grep -qF 'files skipped' <<< "$out" && ok "TASK-388: the hint stays on stderr; stdout unchanged" \
  || bad "TASK-388 hint leaked to stdout: $out"
rm "$roles/refdoc.md" "$roles/falsey.md" "$roles/quoted.md" "$roles/nested.md" "$roles/emptyrole.md"

# TASK-388: a fully marked role dir prints no hint at all (the hint fires only when N > 0).
marked_roles="$home/marked-roles"; mkdir -p "$marked_roles"
printf -- '---\nrole: "Marked one"\nsyg_role: true\n---\n' > "$marked_roles/one.md"
hintfree=1
for verb in --board --in-person --json --list; do
    # shellcheck disable=SC2086  # intentional single-word verb
    err=$(SYG_ROLE_DIR="$marked_roles" "$CR" $verb 2>&1 >/dev/null)
    grep -q 'files skipped' <<< "$err" && hintfree=0
done
[ $hintfree = 1 ] && ok "TASK-388: no hint when every file carries syg_role: true" \
  || bad "TASK-388 zero-skip: hint fired on a fully marked dir"
rm -f "$marked_roles/one.md"; rmdir "$marked_roles"

# TASK-388: a dated archive copy skips by NAME before the marker check, so it is never counted:
# one unmarked regular file reports 1 skipped, not 2.
arch_roles="$home/arch-roles"; mkdir -p "$arch_roles"
printf -- '---\nrole: "Live unmarked"\n---\n' > "$arch_roles/live.md"
printf -- '---\r\nrole: "Old role"\r\n---\r\n' > "$arch_roles/retired-archive-2026-01-01.md"
one_hint='claude-role: 1 files skipped: no syg_role marker (claude-role --migrate --dry-run)'
for verb in --board --list; do
    # shellcheck disable=SC2086  # intentional single-word verb
    err=$(SYG_ROLE_DIR="$arch_roles" "$CR" $verb 2>&1 >/dev/null)
    [ "$(grep -cxF "$one_hint" <<< "$err")" = 1 ] \
      && ok "TASK-388 $verb: a dated archive copy is not counted (1 marker skip, not 2)" \
      || bad "TASK-388 $verb archive count: err=[$err]"
done
rm -f "$arch_roles"/*.md; rmdir "$arch_roles"

# --list is one awk process for the whole run and no cat or basename, however many roles (TASK-178):
# wrapper shims first on PATH log every exec of the three tools the old loop forked per file, so the
# counts must hold while the role files grow.
shim="$home/shim-bin"; mkdir -p "$shim"
execlog="$home/exec-count.log"
for tool in awk cat basename; do
    real=$(command -v "$tool")   # resolved before the shim dir is ever prepended
    cat > "$shim/$tool" <<EOF
#!/usr/bin/env bash
printf '%s\n' $tool >> "$execlog"
exec "$real" "\$@"
EOF
    chmod +x "$shim/$tool"
done
: > "$execlog"
rows1=$(PATH="$shim:$PATH" "$CR" --list | wc -l)
awk1=$(grep -c '^awk$' "$execlog"); cat1=$(grep -c '^cat$' "$execlog"); base1=$(grep -c '^basename$' "$execlog")
printf -- '---\nrole: "Extra one"\nsyg_role: true\n---\n' > "$roles/extra1.md"
printf -- '---\nrole: "Extra two"\nsyg_role: true\n---\n' > "$roles/extra2.md"
printf -- '---\nrole: "Extra three"\nsyg_role: true\n---\n' > "$roles/extra3.md"
: > "$execlog"
rows2=$(PATH="$shim:$PATH" "$CR" --list | wc -l)
awk2=$(grep -c '^awk$' "$execlog"); cat2=$(grep -c '^cat$' "$execlog"); base2=$(grep -c '^basename$' "$execlog")
[ "$awk1" = 1 ] && [ "$awk1" = "$awk2" ] && [ "$cat1" = 0 ] && [ "$cat2" = 0 ] && [ "$base1" = 0 ] && [ "$base2" = 0 ] \
  && [ "$rows1" -gt 0 ] && [ "$rows2" = "$((rows1 + 3))" ] \
  && ok "--list: one awk process ($awk1) in both runs, no cat ($cat1/$cat2), no basename ($base1/$base2)" \
  || bad "--list processes: awk $awk1->$awk2 cat $cat1->$cat2 basename $base1->$base2 rows $rows1->$rows2"
rm "$roles/extra1.md" "$roles/extra2.md" "$roles/extra3.md"

# An empty role dir: --list exits 0 with no output and never reads stdin (awk with no file arguments
# would sit waiting on it); callers run it with stdin from long-lived pipes (TASK-178). Stdin is a
# process substitution whose sleep holds it open for 10 s; unlike a pipeline, nothing waits on it,
# so a hang shows as timeout's 124.
empty="$home/empty-roles"; mkdir -p "$empty"
out=$(SYG_ROLE_DIR="$empty" timeout 5 "$CR" --list < <(sleep 10 2>/dev/null) 2>&1); rc=$?
[ $rc = 0 ] && [ -z "$out" ] && ok "--list: an empty role dir exits 0 with no output, not hanging on stdin" \
  || bad "--list empty dir stdin: rc=$rc out=$out"
rmdir "$empty"

# An unreadable or dangling role file mid-list: gawk would die on it and drop every later row (and the
# one before it, flushed late) with exit 0. --list skips it with a note and still lists the rest.
bdir="$home/bad-roles"; mkdir -p "$bdir"
for n in a c e h; do printf -- '---\nrole: "R %s"\nsyg_role: true\n---\n' "$n" > "$bdir/$n.md"; done
printf -- '---\nrole: "Unread"\nsyg_role: true\n---\n' > "$bdir/d-unread.md"; chmod 000 "$bdir/d-unread.md"
ln -s "$bdir/missing-target.md" "$bdir/f-dangling.md"
err=$(SYG_ROLE_DIR="$bdir" "$CR" --list 2>&1 >"$home/bad.out"); rc=$?
want=$(printf 'a\tR a\t\t\t\nc\tR c\t\t\t\ne\tR e\t\t\t\nh\tR h\t\t\t')
if [ "$(id -u)" = 0 ]; then
    grep -q 'f-dangling.md: not a readable file' <<<"$err" && grep -q '^h	R h' "$home/bad.out" \
      && ok "--list: a dangling role file is skipped with a note (unreadable case skipped as root)" \
      || bad "--list bad files (root): rc=$rc err=[$err] out=[$(cat "$home/bad.out")]"
else
    [ $rc = 0 ] && [ "$(cat "$home/bad.out")" = "$want" ] \
      && grep -q 'd-unread.md: not a readable file' <<<"$err" && grep -q 'f-dangling.md: not a readable file' <<<"$err" \
      && ok "--list: unreadable and dangling role files are skipped with a note; the other four rows stay" \
      || bad "--list bad files: rc=$rc err=[$err] out=[$(cat "$home/bad.out")]"
fi
chmod 600 "$bdir/d-unread.md"; rm -f "$bdir"/*.md "$home/bad.out"; rmdir "$bdir"

# --list with a relative SYG_ROLE_DIR containing '=' (TASK-198): awk treats bare identifier=value
# arguments as variable assignments and would return empty output with exit 0.
eqdir="$home/lane=b"; mkdir -p "$eqdir"
printf -- '---\nrole: "Lane B"\nsyg_role: true\nprivacy: personal\n---\n' > "$eqdir/alpha.md"
out=$(cd "$home" && SYG_ROLE_DIR="lane=b" "$CR" --list </dev/null); rc=$?
[ $rc = 0 ] && [ "$out" = $'alpha\tLane B\t\tpersonal\t' ] \
  && ok "--list: relative SYG_ROLE_DIR with '=' lists its roles instead of assigning in awk" \
  || bad "--list relative x=y dir: rc=$rc out=[$out]"
rm -f "$eqdir/alpha.md"; rmdir "$eqdir"

# --list check-to-open vanish race (TASK-198): a file removed between the shell -f/-r check and
# awk opening it must be skipped with a note on stderr without dropping later rows.
rdir="$home/race-roles"; mkdir -p "$rdir"
printf -- '---\nrole: "Race A"\nsyg_role: true\n---\n' > "$rdir/a.md"
printf -- '---\nrole: "Race M"\nsyg_role: true\n---\n' > "$rdir/m-vanish.md"
printf -- '---\nrole: "Race Z"\nsyg_role: true\n---\n' > "$rdir/z.md"
race_shim="$home/race-shim"; mkdir -p "$race_shim"
race_log="$home/race-shim.log"; : > "$race_log"
real_awk=$(command -v awk)
cat > "$race_shim/awk" <<EOF
#!/usr/bin/env bash
printf 'awk\n' >> "$race_log"
rm -f "$rdir/m-vanish.md"
exec "$real_awk" "\$@"
EOF
chmod +x "$race_shim/awk"
err=$(PATH="$race_shim:$PATH" SYG_ROLE_DIR="$rdir" "$CR" --list 2>&1 >"$home/race.out"); rc=$?
want_race=$(printf 'a\tRace A\t\t\t\nz\tRace Z\t\t\t')
[ $rc = 0 ] && [ "$(cat "$home/race.out")" = "$want_race" ] \
  && [ "$(grep -c '^awk$' "$race_log")" = 1 ] \
  && grep -q 'm-vanish.md: not a readable file' <<< "$err" \
  && ok "--list: a role file vanishing before awk opens it is skipped with a note; later rows stay" \
  || bad "--list vanish race: rc=$rc calls=$(wc -l <"$race_log") err=[$err] out=[$(cat "$home/race.out")]"
rm -f "$rdir"/*.md "$race_shim/awk" "$home/race.out" "$race_log"; rmdir "$rdir" "$race_shim"

# "## Needs Owner": what waits on the owner anywhere (read, rule, answer). --json carries it as .needs,
# with an optional (due DATE); --in-person stays in-person only.
cat > "$roles/iota.md" <<'EOF'
---
role: Iota role
syg_role: true
---

## Needs Owner
- Read the report — on a phone, before therapy (due 2026-10-13) (added 2026-10-11)
- Rule on the label
- (none)
- Reversed (added 2026-10-11) (due 2026-10-14)
- Sloppy date (due 2026-1-3)

## In Person
- Reboot — applies the kernel (added 2026-10-10)
EOF
json=$("$CR" --json)
got=$(jq -c '.roles[] | select(.file == "iota.md") | .needs' <<< "$json")
[ "$got" = '[{"what":"Read the report","unblocks":"on a phone, before therapy","added":"2026-10-11","due":"2026-10-13"},{"what":"Rule on the label","unblocks":"","added":"","due":""},{"what":"Reversed","unblocks":"","added":"2026-10-11","due":"2026-10-14"},{"what":"Sloppy date (due 2026-1-3)","unblocks":"","added":"","due":""}]' ] \
    && ok "--json .needs splits what/unblocks/due/added, skips placeholders" || bad "--json needs: $got"
got=$(jq -c '.roles[] | select(.file == "iota.md") | [.deck[].what]' <<< "$json")
[ "$got" = '["Reboot"]' ] && ok "--json .deck keeps only the In Person bullets" || bad "--json deck with needs: $got"
got=$(jq -c '.roles[] | select(.file == "alpha.md") | .needs' <<< "$json")
[ "$got" = '[]' ] && ok "--json .needs is [] without the section" || bad "--json needs absent: $got"
out=$("$CR" --in-person)
grep -q "Read the report" <<< "$out" && bad "--in-person leaked a Needs Owner bullet" || ok "--in-person stays in-person only"
rm "$roles/iota.md"

# --json's shell readers must not see headings or bullets inside code fences (the python writer and
# lib/next_due.py already don't): a Handoff holding a fenced `## Next` / `## Needs Owner` and a
# tilde-fenced `## In Person` leaks nothing into .next/.needs/.deck.
cat > "$roles/fencejson.md" <<'EOF'
---
role: "Fence role"
syg_role: true
---

## Handoff
```
## Next
- fenced next

## Needs Owner
- fenced need
```

~~~~
## In Person
- fenced deck
~~~~

## Next
- real next

## Needs Owner
- real need

## In Person
- real deck
EOF
json=$(SYG_NEEDS_OWNER_SECTION="Needs Owner" SYG_IN_PERSON_SECTION="In Person" "$CR" --json)
got=$(jq -r '.roles[] | select(.file == "fencejson.md") | .next' <<< "$json")
[ "$got" = "- real next" ] && ok "--json .next ignores headings inside code fences" || bad "--json fenced next: '$got'"
got=$(jq -c '.roles[] | select(.file == "fencejson.md") | .needs' <<< "$json")
[ "$got" = '[{"what":"real need","unblocks":"","added":"","due":""}]' ] \
  && ok "--json .needs ignores bullets inside code fences" || bad "--json fenced needs: $got"
got=$(jq -c '.roles[] | select(.file == "fencejson.md") | [.deck[].what]' <<< "$json")
[ "$got" = '["real deck"]' ] && ok "--json .deck ignores tilde-fenced bullets" || bad "--json fenced deck: $got"
rm "$roles/fencejson.md"
# An inline code span at line start (```x``` text) opens no fence, so the ## Next under it is still read.
printf -- '---\nrole: "Span role"\nsyg_role: true\n---\n\n## Charter\n- charter bit\n```x``` text\n## Next\n- span real next\n\n## Needs Owner\n- keep too\n' > "$roles/span.md"
json=$(SYG_NEEDS_OWNER_SECTION="Needs Owner" SYG_IN_PERSON_SECTION="In Person" "$CR" --json)
got=$(jq -r '.roles[] | select(.file == "span.md") | .next' <<< "$json")
[ "$got" = "- span real next" ] && ok "--json .next: an inline span at line start opens no fence" || bad "--json inline span: '$got'"
rm "$roles/span.md"
# Fence state gates headings and items, not a section's own content: a fenced block INSIDE ## Next
# stays in .next (fake heading and all), and a fenced bullet is no item of the next section.
cat > "$roles/fencein.md" <<'EOF'
---
role: "Fencein role"
syg_role: true
---

## Next
- do x
```
cmd --flag
## Not a heading
```
- do y

## Needs Owner
- n1
EOF
json=$(SYG_NEEDS_OWNER_SECTION="Needs Owner" SYG_IN_PERSON_SECTION="In Person" "$CR" --json)
got=$(jq -r '.roles[] | select(.file == "fencein.md") | .next' <<< "$json")
want=$(printf -- '- do x\n```\ncmd --flag\n## Not a heading\n```\n- do y')
[ "$got" = "$want" ] && ok "--json .next keeps a fenced block inside the Next section" || bad "--json fenced-inside next: '$got'"
got=$(jq -c '.roles[] | select(.file == "fencein.md") | [.needs[].what]' <<< "$json")
[ "$got" = '["n1"]' ] && ok "--json .needs after a fenced Next block holds only its own bullet" || bad "--json fenced-inside needs: $got"
rm "$roles/fencein.md"
# Frontmatter is skipped before fence tracking: an unclosed fence inside a block scalar hides nothing.
cat > "$roles/fmfence.md" <<'EOF'
---
role: "Fm role"
syg_role: true
description: |
  ```
---

## Next
- fm next
EOF
json=$(SYG_NEEDS_OWNER_SECTION="Needs Owner" SYG_IN_PERSON_SECTION="In Person" "$CR" --json)
got=$(jq -r '.roles[] | select(.file == "fmfence.md") | .next' <<< "$json")
[ "$got" = "- fm next" ] && ok "--json .next: an unclosed fence in frontmatter hides no section" || bad "--json frontmatter fence: '$got'"
rm "$roles/fmfence.md"

# --set refuses a status led by today's date and a guessed clock time in the future.
today=$(date +%F); fut=$(date -d '+30 min' +%H:%M); past=$(date -d '-30 min' +%H:%M)
if [ "$(date -d '+30 min' +%F)" = "$today" ] && [ "$(date -d '-30 min' +%F)" = "$today" ]; then
    "$CR" --set status="$today ~$fut: guessed" --file "$roles/epsilon.md" 2>/dev/null \
        && bad "--set accepted a future leading time" || ok "--set refuses a future leading time"
    grep -q "guessed" "$roles/epsilon.md" && bad "refused status was written anyway" || ok "refused status not written"
    "$CR" --set status="$today $past: real" --file "$roles/epsilon.md" \
        && ok "--set accepts a past leading time" || bad "--set refused a past leading time"
    "$CR" --set status="paused until the 23:59 reset" --file "$roles/epsilon.md" \
        && ok "--set accepts a future time inside the text" || bad "--set refused a mid-text future time"
    md=$(date +%m-%d)
    "$CR" --set status="$md $fut guessed short" --file "$roles/epsilon.md" 2>/dev/null \
        && bad "--set accepted a future MM-DD leading time" || ok "--set refuses a future MM-DD leading time"
    "$CR" --set status="$md $past real short" --file "$roles/epsilon.md" >/dev/null \
        && ok "--set accepts a past MM-DD leading time" || bad "--set refused a past MM-DD leading time"
    # --handoff FILE: a line-leading stamp (bullet `- **MM-DD HH:MM` or the heading's parenthetical)
    # dated today and later than now is a guessed time; a dated schedule mid-line is not.
    printf '## Handoff (trimmed %s %s)\n- ok\n' "$md" "$fut" > "$home/fut-h1.md"
    printf '## Handoff\n- **%s %s:** guessed note\n' "$md" "$fut" > "$home/fut-h2.md"
    printf '## Handoff (trimmed 5 notes; %s %s)\n- ok\n' "$md" "$fut" > "$home/fut-h4.md"
    printf '## Handoff\n```\n- **%s %s:** fenced example\n```\n' "$md" "$fut" > "$home/fut-h5.md"
    "$CR" --set --handoff "$home/fut-h5.md" --file "$roles/epsilon.md" >/dev/null \
        && ok "--handoff ignores a future stamp inside a code fence" || bad "--handoff refused a fenced stamp"
    printf '## Handoff (trimmed %s %s)\n- **%s %s:** real\n- the burn opens %s %s\n' "$md" "$past" "$md" "$past" "$md" "$fut" > "$home/fut-h3.md"
    for h in fut-h1 fut-h2 fut-h4; do
        before=$(cat "$roles/epsilon.md")
        err=$("$CR" --set --handoff "$home/$h.md" --file "$roles/epsilon.md" 2>&1) \
            && bad "--handoff accepted a future stamp ($h)" \
            || { grep -q "run \`date\`" <<< "$err" && [ "$(cat "$roles/epsilon.md")" = "$before" ] \
                 && ok "--handoff refuses a future stamp, file untouched ($h)" || bad "--handoff future ($h): $err"; }
    done
    "$CR" --set --handoff "$home/fut-h3.md" --file "$roles/epsilon.md" >/dev/null \
        && ok "--handoff accepts past stamps and a dated future schedule mid-line" || bad "--handoff refused fut-h3"
else
    ok "future-time checks skipped within 30 min of midnight"
fi

# --set route= / parked=: config fields, validated, and not a check-in (updated isn't stamped).
cat > "$roles/kappa.md" <<'EOF'
---
metadata:
  role: "Kappa role"
  syg_role: true
  status: "idle"
  updated: 2026-01-01 00:00
---
EOF
"$CR" --set route=lane-one --file "$roles/kappa.md" \
    && ok "--set accepts a known route" || bad "--set refused lane-one"
grep -qx '  route: "lane-one"' "$roles/kappa.md" && ok "route written at the role fields' indent" || bad "route line: $(grep route "$roles/kappa.md")"
grep -qx '  updated: 2026-01-01 00:00' "$roles/kappa.md" && ok "route= leaves updated alone" || bad "route= stamped updated"
"$CR" --set parked="Owner: parked for the test" --file "$roles/kappa.md" \
    && ok "--set accepts parked=" || bad "--set refused parked="
got=$("$CR" --list | awk -F'\t' '$1 == "kappa" { print $3 "|" $5 }')
[ "$got" = "Owner: parked for the test|lane-one" ] && ok "--list reads back parked and route" || bad "--list kappa: $got"
for r in -h --help "lane-two extra" "ZAI" 'a_b'; do
    err=$("$CR" --set route="$r" --file "$roles/kappa.md" 2>&1) && bad "--set accepted route $r" || ok "--set refuses route $r"
    [ -n "$err" ] && ok "route $r refusal says why" || bad "route $r refused silently"
done
grep -qx '  route: "lane-one"' "$roles/kappa.md" && ok "refused routes leave the file alone" || bad "a refused route was written"
"$CR" --set route= parked= --file "$roles/kappa.md" && ok "--set clears route and parked" || bad "--set route= parked= failed"
got=$("$CR" --list | awk -F'\t' '$1 == "kappa" { print $3 "|" $5 }')
[ "$got" = "|" ] && ok "cleared fields read back empty" || bad "cleared kappa: $got"
"$CR" --set status="checked" route=lane-two --file "$roles/kappa.md" >/dev/null
grep -q '  updated: 2026-01-01 00:00' "$roles/kappa.md" && bad "status= with route= didn't stamp updated" || ok "status= still stamps updated alongside route="

# --set week-exempt=: bare boolean config field; true writes bare `week-exempt: true`, false/empty
# removes the line, any other value is refused with exit 2 and the file untouched.
cat > "$roles/wkex.md" <<'EOF'
---
metadata:
  role: "Wkex role"
  syg_role: true
  status: "idle"
  updated: 2026-01-01 00:00
---
EOF
"$CR" --set week-exempt=true --file "$roles/wkex.md" >/dev/null \
    && ok "--set accepts week-exempt=true" || bad "--set refused week-exempt=true"
grep -qx '  week-exempt: true' "$roles/wkex.md" \
    && ok "week-exempt=true writes bare boolean at the role fields' indent" \
    || bad "week-exempt line: $(grep week-exempt "$roles/wkex.md")"
grep -qx '  updated: 2026-01-01 00:00' "$roles/wkex.md" \
    && ok "week-exempt=true leaves updated alone" || bad "week-exempt=true stamped updated"
"$CR" --set week-exempt=true --file "$roles/wkex.md" >/dev/null
[ "$(grep -c 'week-exempt:' "$roles/wkex.md")" = 1 ] && grep -qx '  week-exempt: true' "$roles/wkex.md" \
    && ok "re-setting week-exempt=true keeps a single line" \
    || bad "re-setting week-exempt=true count: $(grep -c 'week-exempt:' "$roles/wkex.md")"
"$CR" --set status="active" --file "$roles/wkex.md" >/dev/null
grep -qx '  week-exempt: true' "$roles/wkex.md" && ! grep -qx '  updated: 2026-01-01 00:00' "$roles/wkex.md" \
    && ok "status= preserves bare week-exempt: true and stamps updated" \
    || bad "after status=: $(cat "$roles/wkex.md")"
wkex_upd=$(grep '^  updated: ' "$roles/wkex.md")
"$CR" --set week-exempt=false --file "$roles/wkex.md" >/dev/null; rc=$?
[ $rc = 0 ] && [ "$(grep -c 'week-exempt:' "$roles/wkex.md")" = 0 ] \
    && grep -qx '  role: "Wkex role"' "$roles/wkex.md" \
    && grep -qx '  status: "active"' "$roles/wkex.md" \
    && [ "$(grep '^  updated: ' "$roles/wkex.md")" = "$wkex_upd" ] \
    && ok "week-exempt=false removes the line and leaves neighboring fields unchanged" \
    || bad "week-exempt=false: rc=$rc $(cat "$roles/wkex.md")"
"$CR" --set week-exempt=true --file "$roles/wkex.md" >/dev/null
"$CR" --set week-exempt= --file "$roles/wkex.md" >/dev/null; rc=$?
[ $rc = 0 ] && [ "$(grep -c 'week-exempt:' "$roles/wkex.md")" = 0 ] \
    && grep -qx '  role: "Wkex role"' "$roles/wkex.md" \
    && grep -qx '  status: "active"' "$roles/wkex.md" \
    && [ "$(grep '^  updated: ' "$roles/wkex.md")" = "$wkex_upd" ] \
    && ok "week-exempt= (empty) removes the line and leaves neighboring fields unchanged" \
    || bad "week-exempt= empty: rc=$rc $(cat "$roles/wkex.md")"
"$CR" --set week-exempt=true --file "$roles/wkex.md" >/dev/null
cp "$roles/wkex.md" "$home/wkex.before"
for v in maybe 1 0 TRUE True yes; do
    err=$("$CR" --set week-exempt="$v" --file "$roles/wkex.md" 2>&1 >/dev/null); rc=$?
    [ $rc = 2 ] && [ -n "$err" ] \
        && grep -q 'week-exempt' <<< "$err" && grep -q 'true or false' <<< "$err" \
        && ! grep -q 'unknown argument' <<< "$err" \
        && cmp -s "$roles/wkex.md" "$home/wkex.before" \
        && ok "--set refuses week-exempt=$v (rc 2, names week-exempt and true/false, file untouched)" \
        || bad "week-exempt=$v: rc=$rc err=[$err]"
done
printf -- '---\nrole: "Wkex top"\nsyg_role: true\nstatus: "idle"\nupdated: 2026-01-01 00:00\n---\n' > "$roles/wkex-top.md"
"$CR" --set week-exempt=true --file "$roles/wkex-top.md" >/dev/null; rc=$?
[ $rc = 0 ] && grep -qx 'week-exempt: true' "$roles/wkex-top.md" \
    && ok "top-level week-exempt=true writes bare week-exempt: true with no indent" \
    || bad "top-level week-exempt=true: rc=$rc $(cat "$roles/wkex-top.md")"
"$CR" --set week-exempt=false --file "$roles/wkex-top.md" >/dev/null; rc=$?
[ $rc = 0 ] && [ "$(grep -c 'week-exempt:' "$roles/wkex-top.md")" = 0 ] \
    && ok "top-level week-exempt=false removes week-exempt:" \
    || bad "top-level week-exempt=false: rc=$rc $(cat "$roles/wkex-top.md")"
# MED follow-up: a stray top-level week-exempt line above `metadata:` (no hit at the role
# fields' indent) is dropped whole, and the set takes the normal insert path inside the block.
cat > "$roles/wkex-stray.md" <<'EOF'
---
week-exempt: false
metadata:
  role: "Wkex stray"
  syg_role: true
  status: "busy"
---

## Handoff
- nothing pending
EOF
"$CR" --set week-exempt=true --file "$roles/wkex-stray.md" >/dev/null; rc=$?
[ $rc = 0 ] && [ "$(sed -n '2p' "$roles/wkex-stray.md")" = "metadata:" ] \
    && [ "$(grep -c 'week-exempt' "$roles/wkex-stray.md")" = 1 ] \
    && ok "stray top-level week-exempt line is dropped (no week-exempt above metadata:)" \
    || bad "stray week-exempt drop: rc=$rc $(cat "$roles/wkex-stray.md")"
grep -qx '  week-exempt: true' "$roles/wkex-stray.md" \
    && ok "week-exempt=true on the stray fixture writes the bare boolean at the role fields' indent" \
    || bad "stray fixture insert: $(grep -n week-exempt "$roles/wkex-stray.md")"
# Removal normalization: duplicates at other indents don't confuse --set =false; body lines stay.
cat > "$roles/wkex-mixed.md" <<'EOF'
---
week-exempt: true
metadata:
  role: "Wkex mixed"
  syg_role: true
  status: "idle"
  week-exempt: true
---

## Handoff
- week-exempt: true
EOF
"$CR" --set week-exempt=false --file "$roles/wkex-mixed.md" >/dev/null; rc=$?
[ $rc = 0 ] && [ "$(grep -c 'week-exempt:' "$roles/wkex-mixed.md")" = 1 ] \
    && grep -qx -- '- week-exempt: true' "$roles/wkex-mixed.md" \
    && ok "week-exempt=false removes every frontmatter duplicate, body bullet untouched" \
    || bad "week-exempt=false mixed: rc=$rc $(cat "$roles/wkex-mixed.md")"
# Absent-key no-op: week-exempt=false with no week-exempt line writes nothing at all.
printf -- '---\nmetadata:\n  role: "Wkex absent"\n  status: "idle"\n  syg_role: true\n---\n\n## Handoff\n- note\n' > "$roles/wkex-absent.md"
cp "$roles/wkex-absent.md" "$home/wkex-absent.before"
"$CR" --set week-exempt=false --file "$roles/wkex-absent.md" >/dev/null; rc=$?
[ $rc = 0 ] && cmp -s "$roles/wkex-absent.md" "$home/wkex-absent.before" \
    && ok "week-exempt=false with no week-exempt line leaves the file byte-identical" \
    || bad "week-exempt=false absent-key: rc=$rc $(cat "$roles/wkex-absent.md")"
# --json shape: week-exempt is config, not part of the board document.
printf -- '---\nmetadata:\n  role: "Wkex json"\n  syg_role: true\n  status: "idle"\n  week-exempt: true\n---\n' > "$roles/wkex-json.md"
wkex_has=$("$CR" --json | jq -r '.roles[] | select(.file == "wkex-json.md") | has("week-exempt")')
[ "$wkex_has" = "false" ] \
    && ok "--json role object carries no week-exempt field" \
    || bad "--json week-exempt field: has=$wkex_has"
wkex_row=$("$CR" --list | awk -F'\t' '$1 == "wkex" { print NF ":" $0 }')
[ "$wkex_row" = $'5:wkex\tWkex role\t\t\t' ] \
    && ok "--list row for role with week-exempt set keeps the 5-column TSV shape" \
    || bad "--list wkex row: '$wkex_row'"
rm "$roles/wkex.md" "$roles/wkex-top.md" "$roles/wkex-stray.md" "$roles/wkex-mixed.md" \
    "$roles/wkex-absent.md" "$roles/wkex-json.md" "$home/wkex.before" "$home/wkex-absent.before"
# status_at: its own age stamp, bumped by every status= write (same text included), by no other verb.
cat > "$roles/lam.md" <<'EOF'
---
metadata:
  role: "Lam role"
  syg_role: true
  status: "steady"
  updated: 2026-01-01 00:00
  status_at: 2026-01-01 00:00
---

## Handoff

## Next
EOF
"$CR" --set holds="x" --file "$roles/lam.md" >/dev/null
grep -qx '  status_at: 2026-01-01 00:00' "$roles/lam.md" && ok "holds= leaves status_at alone" || bad "holds= touched status_at"
"$CR" --note "n" --file "$roles/lam.md" >/dev/null
grep -qx '  status_at: 2026-01-01 00:00' "$roles/lam.md" && ok "--note leaves status_at alone" || bad "--note touched status_at"
"$CR" --next "m" --file "$roles/lam.md" >/dev/null
grep -qx '  status_at: 2026-01-01 00:00' "$roles/lam.md" && ok "--next leaves status_at alone" || bad "--next touched status_at"
"$CR" --set status="steady" --file "$roles/lam.md" >/dev/null
[ "$(grep -c '^  status_at: ' "$roles/lam.md")" = 1 ] && ! grep -qx '  status_at: 2026-01-01 00:00' "$roles/lam.md" \
    && grep -qE '^  status_at: [0-9]{4}-[0-9]{2}-[0-9]{2} [0-9]{2}:[0-9]{2}$' "$roles/lam.md" \
    && ok "same-text status= restamps status_at" || bad "same-text status= status_at: $(grep status_at "$roles/lam.md")"
lam_at=$(sed -n 's/^  status_at: //p' "$roles/lam.md")
json_at=$("$CR" --json | jq -r '.roles[] | select(.file == "lam.md") | .status_at')
[ -n "$lam_at" ] && [ "$json_at" = "$lam_at" ] && ok "--json carries status_at" || bad "--json status_at '$json_at' vs file '$lam_at'"
printf -- '---\nrole: "Mu"\nsyg_role: true\n---\n\n## Next\n- none\n' > "$roles/mu.md"
mu_at=$("$CR" --json | jq -r '.roles[] | select(.file == "mu.md") | .status_at')
[ "$mu_at" = "" ] && ok "--json status_at is empty for a role without it" || bad "--json status_at for mu: '$mu_at'"
printf -- '---\nrole: "Nu role"\nsyg_role: true\nstatus: "a"\nupdated: 2026-01-01 00:00\n---\n' > "$roles/nu.md"
"$CR" --set status="b" --file "$roles/nu.md" >/dev/null
grep -qE '^status_at: [0-9]{4}-[0-9]{2}-[0-9]{2} [0-9]{2}:[0-9]{2}$' "$roles/nu.md" && ok "top-level status= writes a bare status_at" || bad "top-level status_at: $(cat "$roles/nu.md")"
cp "$roles/lam.md" "$home/lam.before"
"$CR" --set status_at="x" --file "$roles/lam.md" >/dev/null 2>&1 && bad "--set accepted status_at=" || ok "--set refuses status_at="
cmp -s "$roles/lam.md" "$home/lam.before" && ok "refused status_at leaves the file unchanged" || bad "refused status_at changed the file"
# Through a symlink (as from ~/.local/bin), the tool still finds its sibling lib/next_due.py and
# hooks/lib/config-env.sh: --size counts the "Due now" line of a due bullet.
ln -s "$CR" "$home/claude-role-link"
printf -- '---\nrole: "Link role"\n---\n\n## Next\n- overdue step (due 2020-01-01)\n' > "$roles/link.md"
via_link=$("$home/claude-role-link" --size --file "$roles/link.md" 2>/dev/null)
direct=$("$CR" --size --file "$roles/link.md" 2>/dev/null)
grep -q '^link.md: [0-9]*/10000 chars at session start' <<< "$via_link" && [ "$via_link" = "$direct" ] \
    && ok "a symlinked claude-role finds lib/next_due.py" || bad "symlinked --size: '$via_link' vs '$direct'"
rm "$roles/link.md"

# --handoff FILE replaces the Handoff section (heading to the next ## heading) and nothing else;
# every write prints the file's size against the session-start limit.
printf '\n## Charter\nkeep me\n\n## Handoff (old)\n- old line\n\n## Next\n1. keep me too\n' >> "$roles/kappa.md"
printf '## Handoff (new)\n- new line\n' > "$home/h.md"
out=$("$CR" --set --handoff "$home/h.md" --file "$roles/kappa.md")
grep -q 'old line' "$roles/kappa.md" && bad "--handoff kept the old section" || ok "--handoff drops the old section"
[ "$(sed -n '/^## Charter/,$p' "$roles/kappa.md")" = "$(printf '## Charter\nkeep me\n\n## Handoff (new)\n- new line\n\n## Next\n1. keep me too')" ] \
    && ok "--handoff replaces only its section" || bad "--handoff body: $(sed -n '/^## Charter/,$p' "$roles/kappa.md")"
[[ "$out" =~ ^kappa\.md:\ [0-9]+/10000\ chars\ at\ session\ start\ \(rendered,\ not\ wc\ bytes\)$ ]] && ok "--set prints chars/10000 at session start" || bad "--set size line: $out"
hook_u16=$(echo '{"source":"startup","cwd":"'"$home"'/Projects/kappa"}' | "$CR" \
    | python3 -c 'import sys; print(len(sys.stdin.buffer.read().decode("utf-8").encode("utf-16-le")) // 2)')
[ "$out" = "kappa.md: $hook_u16/10000 chars at session start (rendered, not wc bytes)" ] \
    && ok "size line N equals UTF-16 length of actual hook stdout" || bad "size $out vs hook $hook_u16"
printf -- '- headless line\n' > "$home/nohead.md"
"$CR" --set --handoff "$home/nohead.md" --file "$roles/kappa.md" >/dev/null 2>&1; rc=$?
sect=$(sed -n '/^## Handoff$/,/^## Next/p' "$roles/kappa.md")
[ "$rc" = 0 ] && grep -qx -- '- headless line' <<< "$sect" \
    && ok "--handoff adds a missing heading" || bad "--handoff without a heading (rc $rc): $(sed -n '/^## Charter/,$p' "$roles/kappa.md")"
printf '## Status\n- not a handoff\n' > "$home/wronghead.md"
cp "$roles/kappa.md" "$home/kappa.before"
out=$("$CR" --set --handoff "$home/wronghead.md" --file "$roles/kappa.md" 2>&1); rc=$?
[ "$rc" != 0 ] && [[ "$out" == *'must start with a `## Handoff` heading'* ]] && cmp -s "$roles/kappa.md" "$home/kappa.before" \
    && ok "--handoff refuses a first line that is another ## heading" || bad "--handoff wrong heading (rc $rc): $out"
printf '# Handoff\n- near miss\n' > "$home/h1head.md"
cp "$roles/kappa.md" "$home/kappa.before"
out=$("$CR" --set --handoff "$home/h1head.md" --file "$roles/kappa.md" 2>&1); rc=$?
[ "$rc" != 0 ] && [[ "$out" == *'must start with a `## Handoff` heading'* ]] && cmp -s "$roles/kappa.md" "$home/kappa.before" \
    && ok "--handoff refuses a first line of # Handoff" || bad "--handoff # Handoff (rc $rc): $out"
printf '##Handoff\n- near miss\n' > "$home/nospace.md"
cp "$roles/kappa.md" "$home/kappa.before"
out=$("$CR" --set --handoff "$home/nospace.md" --file "$roles/kappa.md" 2>&1); rc=$?
[ "$rc" != 0 ] && [[ "$out" == *'must start with a `## Handoff` heading'* ]] && cmp -s "$roles/kappa.md" "$home/kappa.before" \
    && ok "--handoff refuses a first line of ##Handoff" || bad "--handoff ##Handoff (rc $rc): $out"
printf '#649 merged\n- issue-led line\n' > "$home/issuelead.md"
"$CR" --set --handoff "$home/issuelead.md" --file "$roles/kappa.md" >/dev/null 2>&1; rc=$?
sect=$(sed -n '/^## Handoff$/,/^## Next/p' "$roles/kappa.md")
[ "$rc" = 0 ] && grep -qx -- '#649 merged' <<< "$sect" \
    && ok "--handoff adds a heading above a first line that names an issue (#649), not a heading" || bad "issue-led handoff (rc $rc)"
printf '#handoff notes below\n- hashtag-led line\n' > "$home/hashtag.md"
"$CR" --set --handoff "$home/hashtag.md" --file "$roles/kappa.md" >/dev/null 2>&1; rc=$?
sect=$(sed -n '/^## Handoff$/,/^## Next/p' "$roles/kappa.md")
[ "$rc" = 0 ] && grep -qx -- '#handoff notes below' <<< "$sect" \
    && ok "--handoff adds a heading above a hashtag-style first line (#handoff), not a heading" || bad "hashtag-led handoff (rc $rc)"
printf '  ## Status\n- indented heading\n' > "$home/indented.md"
cp "$roles/kappa.md" "$home/kappa.before"
out=$("$CR" --set --handoff "$home/indented.md" --file "$roles/kappa.md" 2>&1); rc=$?
[ "$rc" != 0 ] && [[ "$out" == *'must start with a `## Handoff` heading'* ]] && cmp -s "$roles/kappa.md" "$home/kappa.before" \
    && ok "--handoff refuses an indented heading as its first line" || bad "--handoff indented heading (rc $rc): $out"
printf ' ##Handoff\n- indented near miss\n' > "$home/indentnear.md"
cp "$roles/kappa.md" "$home/kappa.before"
out=$("$CR" --set --handoff "$home/indentnear.md" --file "$roles/kappa.md" 2>&1); rc=$?
[ "$rc" != 0 ] && [[ "$out" == *'must start with a `## Handoff` heading'* ]] && cmp -s "$roles/kappa.md" "$home/kappa.before" \
    && ok "--handoff refuses an indented ##Handoff near-miss" || bad "--handoff indented ##Handoff (rc $rc): $out"
printf '   ## Status\n- three-space heading\n' > "$home/indent3.md"
cp "$roles/kappa.md" "$home/kappa.before"
out=$("$CR" --set --handoff "$home/indent3.md" --file "$roles/kappa.md" 2>&1); rc=$?
[ "$rc" != 0 ] && [[ "$out" == *'must start with a `## Handoff` heading'* ]] && cmp -s "$roles/kappa.md" "$home/kappa.before" \
    && ok "--handoff refuses a three-space-indented heading" || bad "--handoff three-space heading (rc $rc): $out"
printf '    ## Status\n- four-space code line\n' > "$home/indent4.md"
"$CR" --set --handoff "$home/indent4.md" --file "$roles/kappa.md" >/dev/null 2>&1; rc=$?
sect=$(sed -n '/^## Handoff$/,/^## Next/p' "$roles/kappa.md")
[ "$rc" = 0 ] && grep -qxF -- '    ## Status' <<< "$sect" \
    && ok "--handoff adds a heading above a four-space line (code block, not a heading)" || bad "four-space handoff (rc $rc)"
out=$("$CR" --set --handoff "$home/nohead.md" "$home/h.md" --file "$roles/kappa.md" 2>&1); rc=$?
[ "$rc" = 2 ] && [[ "$out" == *"unknown argument"* ]] && [[ "$out" != *"is a file"* ]] \
    && ok "a second file after --handoff is an unknown argument, not a file hint" || bad "--handoff A B (rc $rc): $out"
printf '## Handoff\n- x\n\n## Next\n- smuggled\n' > "$home/bad.md"
"$CR" --set --handoff "$home/bad.md" --file "$roles/kappa.md" 2>/dev/null && bad "--handoff took a second section" || ok "--handoff refuses a second section"
grep -q 'smuggled' "$roles/kappa.md" && bad "a refused handoff was written" || ok "refused handoffs leave the file alone"
out=$("$CR" --set "$home/nohead.md" --file "$roles/kappa.md" 2>&1); rc=$?
[ "$rc" = 2 ] && [[ "$out" == *"claude-role --set --handoff '$home/nohead.md'"* ]] && [[ "$out" != *"Give each Claude session its role"* ]] \
    && ok "--set FILE prints the --handoff fix" || bad "--set FILE (rc $rc): $out"
out=$("$CR" --stamp "$home/nohead.md" --file "$roles/kappa.md" 2>&1); rc=$?
[ "$rc" = 2 ] && [[ "$out" == *"claude-role --stamp --handoff '$home/nohead.md'"* ]] \
    && ok "--stamp FILE names --stamp in the fix" || bad "--stamp FILE (rc $rc): $out"
cp "$home/nohead.md" "$home/it's.md"
out=$("$CR" --set "$home/it's.md" --file "$roles/kappa.md" 2>&1); rc=$?
sugg=${out#*"a handoff file goes after --handoff: claude-role --set --handoff "}; sugg=${sugg%%$'\n'*}; p=""; eval "p=$sugg"
[ "$rc" = 2 ] && [ "$p" = "$home/it's.md" ] \
    && ok "the --handoff fix line quotes a path holding a single quote" || bad "quoted fix line (rc $rc): $out"
printf '\n\n## Handoff (blank-led)\n- blank-led line\n' > "$home/blanklead.md"
out=$("$CR" --set --handoff "$home/blanklead.md" --file "$roles/kappa.md" 2>&1); rc=$?
sect=$(sed -n '/^## Handoff (blank-led)$/,/^## Next/p' "$roles/kappa.md")
[ "$rc" = 0 ] && grep -qx -- '- blank-led line' <<< "$sect" \
    && ok "--handoff skips leading blank lines before its heading" || bad "blank-led handoff (rc $rc): $out"
out=$("$CR" --set --bogus --file "$roles/kappa.md" 2>&1); rc=$?
[ "$rc" = 2 ] && [[ "$out" == *"unknown argument '--bogus'"* ]] \
    && ok "unknown --set argument keeps its message" || bad "--set --bogus (rc $rc): $out"
# A line that merely opens with an inline code span is no fence: the sections after it survive.
printf -- '---\nrole: "Xi"\nsyg_role: true\n---\n\n## Handoff (old)\n- wrapped\n````span` then text\n\n## Next\n1. keep\n\n## Needs Owner\n- keep too\n' > "$roles/xi.md"
"$CR" --set --handoff "$home/h.md" --file "$roles/xi.md" >/dev/null
[ "$(sed -n '/^## Handoff/,$p' "$roles/xi.md")" = "$(printf '## Handoff (new)\n- new line\n\n## Next\n1. keep\n\n## Needs Owner\n- keep too')" ] \
    && ok "--handoff: an inline span at line start keeps later sections" || bad "--handoff ate sections: $(sed -n '/^## Handoff/,$p' "$roles/xi.md")"
# A real fence still hides a heading inside it, including a shorter fence inside a longer one.
printf -- '---\nrole: "Omi"\nsyg_role: true\n---\n\n## Handoff (old)\n````sh\n```\n## not a section\n```\n````\n\n## Next\n1. keep\n' > "$roles/omi.md"
"$CR" --set --handoff "$home/h.md" --file "$roles/omi.md" >/dev/null
[ "$(sed -n '/^## Handoff/,$p' "$roles/omi.md")" = "$(printf '## Handoff (new)\n- new line\n\n## Next\n1. keep')" ] \
    && ok "--handoff: a heading inside a fence doesn't count" || bad "--handoff fence: $(sed -n '/^## Handoff/,$p' "$roles/omi.md")"
# An unclosed fence would hide every later section, so the write is refused and the file left alone.
printf -- '---\nrole: "Pi"\nsyg_role: true\n---\n\n## Handoff (old)\n```\nnever closed\n\n## Next\n1. keep\n' > "$roles/pi.md"
before=$(cat "$roles/pi.md")
out=$("$CR" --set --handoff "$home/h.md" --file "$roles/pi.md" 2>&1) && bad "--handoff wrote past an unclosed fence" || ok "--handoff exits nonzero on an unclosed fence"
grep -q 'pi.md has an unclosed code fence' <<< "$out" && ok "--handoff names the unclosed fence" || bad "unclosed fence message: $out"
[ "$(cat "$roles/pi.md")" = "$before" ] && ok "a refused unclosed fence leaves the file alone" || bad "unclosed fence changed the file"
# A new handoff with an unclosed fence would hide the sections after it, so it's refused too.
printf '## Handoff (new)\n```\nnever closed\n' > "$home/open.md"
printf -- '---\nrole: "Rho"\nsyg_role: true\n---\n\n## Handoff (old)\n- old\n\n## Next\n1. keep\n' > "$roles/rho.md"
before=$(cat "$roles/rho.md")
out=$("$CR" --set --handoff "$home/open.md" --file "$roles/rho.md" 2>&1) && bad "--handoff took an unclosed fence in the new text" || ok "--handoff exits nonzero on an unclosed new fence"
grep -q 'open.md has an unclosed code fence' <<< "$out" && ok "--handoff names the new file's fence" || bad "new fence message: $out"
[ "$(cat "$roles/rho.md")" = "$before" ] && ok "a refused new fence leaves the file alone" || bad "new fence changed the file"
# Tilde fences hide headings; an info-string line doesn't close a fence; a closer may have trailing
# spaces; four-space-indented backticks are no fence, so they can't leave one open.
printf -- '---\nrole: "Sigma"\nsyg_role: true\n---\n\n## Handoff (old)\n~~~\n## tilde\n~~~\n```sh\n```sh\n## info\n```  \n    ```\n\n## Next\n1. keep\n' > "$roles/sigma.md"
"$CR" --set --handoff "$home/h.md" --file "$roles/sigma.md" >/dev/null
[ "$(sed -n '/^## Handoff/,$p' "$roles/sigma.md")" = "$(printf '## Handoff (new)\n- new line\n\n## Next\n1. keep')" ] \
    && ok "--handoff: tilde, info-string, trailing-space and indented cases" || bad "--handoff fence forms: $(sed -n '/^## Handoff/,$p' "$roles/sigma.md")"
# no Handoff section yet: it goes in before ## Next
printf -- '---\nrole: "Lambda"\nsyg_role: true\n---\n\n## Charter\nc\n\n## Next\n1. n\n' > "$roles/lambda.md"
"$CR" --set --handoff "$home/h.md" --file "$roles/lambda.md" >/dev/null
[ "$(sed -n '/^## Charter/,$p' "$roles/lambda.md")" = "$(printf '## Charter\nc\n\n## Handoff (new)\n- new line\n\n## Next\n1. n')" ] \
    && ok "--handoff inserts before ## Next" || bad "--handoff insert: $(sed -n '/^## Charter/,$p' "$roles/lambda.md")"
# Handoff as the last section: the file's final newline survives (and a missing one stays missing)
printf -- '---\nrole: "Mu"\nsyg_role: true\n---\n\n## Next\n1. n\n\n## Handoff (old)\n- old\n' > "$roles/mu.md"
"$CR" --set --handoff "$home/h.md" --file "$roles/mu.md" >/dev/null
[ "$(tail -c 11 "$roles/mu.md")" = "- new line" ] && [ -z "$(tail -c 1 "$roles/mu.md")" ] && [ "$(tail -c 2 "$roles/mu.md" | wc -l)" = 1 ] \
    && ok "--handoff keeps the final newline when Handoff is last" || bad "--handoff last-section tail: $(tail -c 20 "$roles/mu.md" | od -An -c)"
printf -- '---\nrole: "Mu"\nsyg_role: true\n---\n\n## Handoff (old)\n- old' > "$roles/mu.md"
"$CR" --set --handoff "$home/h.md" --file "$roles/mu.md" >/dev/null
[ "$(tail -c 1 "$roles/mu.md")" = "e" ] && ok "--handoff adds no newline the file didn't have" || bad "--handoff no-newline tail: $(tail -c 5 "$roles/mu.md" | od -An -c)"
# no Handoff and no Next: appended last, after a blank line
printf -- '---\nrole: "Mu"\nsyg_role: true\n---\n\n## Charter\nc\n' > "$roles/mu.md"
"$CR" --set --handoff "$home/h.md" --file "$roles/mu.md" >/dev/null
[ "$(sed -n '/^## Charter/,$p' "$roles/mu.md")" = "$(printf '## Charter\nc\n\n## Handoff (new)\n- new line')" ] && [ -z "$(tail -c 1 "$roles/mu.md")" ] \
    && ok "--handoff appends after a blank line, newline kept" || bad "--handoff append: $(sed -n '/^## Charter/,$p' "$roles/mu.md" | od -c | tail -3)"
# a `## Handoff` inside a code fence is not the section; `## Handoffs` is not a Handoff heading
printf -- '---\nrole: "Mu"\nsyg_role: true\n---\n\n## Charter\n```\n## Handoff\nexample\n```\n\n## Handoffs log\n- keep\n\n## Handoff (old)\n- old\n' > "$roles/mu.md"
"$CR" --set --handoff "$home/h.md" --file "$roles/mu.md" >/dev/null
grep -q '^example$' "$roles/mu.md" && grep -q '^- keep$' "$roles/mu.md" && ! grep -q '^- old$' "$roles/mu.md" \
    && ok "--handoff skips fenced and look-alike headings" || bad "--handoff fence/look-alike: $(sed -n '/^## Charter/,$p' "$roles/mu.md")"
# two Handoff sections: refused, file untouched
printf -- '---\nrole: "Mu"\nsyg_role: true\n---\n\n## Handoff (a)\n- a\n\n## Handoff (b)\n- b\n' > "$roles/mu.md"
before=$(cat "$roles/mu.md")
"$CR" --set --handoff "$home/h.md" --file "$roles/mu.md" 2>/dev/null && bad "--handoff took a file with two Handoff sections" || ok "--handoff refuses two Handoff sections"
[ "$(cat "$roles/mu.md")" = "$before" ] && ok "two-Handoff refusal leaves the file alone" || bad "two-Handoff file changed"
"$CR" --set --handoff "$home/absent.md" --file "$roles/mu.md" 2>/dev/null && bad "--handoff took a missing file" || ok "--handoff refuses a missing file"
"$CR" --set --file "$roles/mu.md" --handoff 2>/dev/null && bad "--handoff with no FILE was accepted" || ok "--handoff needs a FILE"
# `## Next steps` is not `## Next`: with no Handoff section the handoff goes in before the exact
# heading, and when the line above it is not blank a blank line goes in too, so `## Handoff` never
# fuses with the previous section's last line.
printf -- '---\nrole: "Nextsteps"\nsyg_role: true\n---\n\n## Charter\nc\n\n## Next steps\n- step one\n## Next\n- real next\n' > "$roles/nextsteps.md"
"$CR" --set --handoff "$home/h.md" --file "$roles/nextsteps.md" >/dev/null
[ "$(sed -n '/^## Next steps/,$p' "$roles/nextsteps.md")" = "$(printf '## Next steps\n- step one\n\n## Handoff (new)\n- new line\n\n## Next\n- real next')" ] \
    && ok "--handoff inserts before the exact ## Next, one blank line on each side" || bad "--handoff ## Next steps: $(sed -n '/^## Next steps/,$p' "$roles/nextsteps.md")"
rm "$roles/nextsteps.md"
rm "$roles/kappa.md" "$roles/lambda.md" "$roles/mu.md"

# Hook mode prints its guidance literally: a `command` in the text must not run inside the heredoc.
out=$(echo '{"source":"clear","cwd":"'"$home"'/Projects/alpha"}' | "$CR")
grep -qF 'comes from `date`, never a guess' <<< "$out" && ok "hook text keeps \`date\` literal" || bad "hook text: $(grep -F 'comes from' <<< "$out")"
grep -qF '"## Needs Owner"' <<< "$out" && ok "hook text names the Needs Owner section" || bad "hook text lacks Needs Owner"
# Carried low #526(3): the built-in preamble no longer spells the note-age default inline (session-start
# chars); the knob name stays in the text, and usage/knobs docs keep documenting the default.
grep -qF 'older than `$SYG_ROLE_NOTE_MAX_AGE_DAYS` days, or the oldest stamped notes past the limit' <<< "$out" \
  && ! grep -qF '(default 7)' <<< "$out" \
  && ok "preamble names the note-age knob without the (default 7) parenthetical" || bad "preamble default 7: $(grep -F 'NOTE_MAX_AGE' <<< "$out")"
grep -qF 'days (default 7; 0 or empty disables)' <<< "$("$CR" --help)" \
  && ok "--help keeps documenting the note-age default 7" || bad "--help default 7 missing"
# A headless run (a launcher sets SYG_ROLE_HEADLESS=1) in a role's folder gets no role identity:
# a worker in a repo worktree was told it was that repo's session and trimmed its role file.
out=$(echo '{"source":"startup","cwd":"'"$home"'/Projects/alpha"}' | SYG_ROLE_CONTEXT_LINE='[Ctx] machine line' SYG_ROLE_HEADLESS=1 "$CR")
[ "$(sed -n 1p <<< "$out")" = '[Ctx] machine line' ] && ! grep -qF 'You are the' <<< "$out" \
  && grep -qF 'not a role session' <<< "$out" && ! grep -qF 'Alpha role' <<< "$out" \
  && ok "hook: a headless run gets the context line, no role identity, never the role file" || bad "hook headless: $out"
# A named task session (a launcher sets SYG_ROLE_TASK) runs in a role's folder but is not that role:
# it hears its task name and no role identity.
out=$(echo '{"source":"startup","cwd":"'"$home"'/Projects/alpha"}' | SYG_ROLE_CONTEXT_LINE='[Ctx] machine line' SYG_ROLE_TASK="Weekly mining" "$CR")
[ "$(sed -n 1p <<< "$out")" = '[Ctx] machine line' ] \
  && ! grep -qF 'You are the' <<< "$out" && grep -qF '"Weekly mining" task session' <<< "$out" \
  && grep -qF 'not a role session' <<< "$out" && ! grep -qF 'Alpha role' <<< "$out" \
  && ok "hook: a task session hears its task name and the context line, never the role file" || bad "hook task: $out"
# A worker in a linked worktree on an agent branch is not the role; main checkouts and other branches are.
wt="$home/wtfix"; mkdir -p "$wt"
git init -q -b main "$wt/alpha" && git -C "$wt/alpha" -c user.name=t -c user.email=t@example.invalid commit -q --allow-empty -m i
git -C "$wt/alpha" config user.name t; git -C "$wt/alpha" config user.email t@example.invalid
git -C "$wt/alpha" worktree add -q -b worktree-agent-x "$wt/w-agent" && git -C "$wt/alpha" worktree add -q -b feature-y "$wt/w-feat" \
  && git -C "$wt/alpha" worktree add -q -b lane-3 "$wt/w-lane" && git -C "$wt/alpha" worktree add -q --detach "$wt/w-det"
hk() { echo '{"source":"startup","cwd":"'"$1"'"}' | env "${@:2}" SYG_ROLE_CONTEXT_LINE='[Ctx] machine line' "$CR"; }
wl='Worker worktree (branch worktree-agent-x): not a role session'
# A tag sharing the branch's name makes `symbolic-ref --short` print heads/worktree-agent-x; the skip must still match.
git -C "$wt/alpha" tag worktree-agent-x
out=$(hk "$wt/w-agent")
[ "$(wc -l <<< "$out")" -eq 2 ] && [ "$(sed -n 1p <<< "$out")" = '[Ctx] machine line' ] && grep -qF "$wl" <<< "$out" && ! grep -qF 'Alpha role' <<< "$out" \
  && ok "hook: linked worktree on worktree-agent-* gets the context line and the worker line only" || bad "hook worker skip: $out"
out=$(hk "$wt/w-feat"); grep -qF 'Alpha role' <<< "$out" && ! grep -qF 'Worker worktree' <<< "$out" \
  && ok "hook: linked worktree on another branch gets the role" || bad "hook feature worktree: $out"
git -C "$wt/alpha" checkout -q -b worktree-agent-main
out=$(hk "$wt/alpha"); grep -qF 'Alpha role' <<< "$out" && ! grep -qF 'Worker worktree' <<< "$out" \
  && ok "hook: main checkout on an agent branch gets the role" || bad "hook main checkout: $out"
git -C "$wt/alpha" checkout -q main
out=$(hk "$wt/w-lane" SYG_ROLE_WORKER_BRANCHES='lane-*, other-*')
grep -qF 'Worker worktree (branch lane-3)' <<< "$out" && ! grep -qF 'Alpha role' <<< "$out" \
  && ok "hook: SYG_ROLE_WORKER_BRANCHES globs (comma and space separated) skip a matching branch" || bad "hook custom glob skip: $out"
out=$(hk "$wt/w-agent" SYG_ROLE_WORKER_BRANCHES='lane-*, other-*'); grep -qF 'Alpha role' <<< "$out" \
  && ok "hook: a custom SYG_ROLE_WORKER_BRANCHES replaces the default glob" || bad "hook custom glob replaces default: $out"
out=$(hk "$wt/w-agent" SYG_ROLE_WORKER_BRANCHES=''); grep -qF 'Alpha role' <<< "$out" && ! grep -qF 'Worker worktree' <<< "$out" \
  && ok "hook: an empty SYG_ROLE_WORKER_BRANCHES never skips" || bad "hook empty knob: $out"
out=$(hk "$wt/w-det"); grep -qF 'Alpha role' <<< "$out" && ! grep -qF 'Worker worktree' <<< "$out" \
  && ok "hook: a detached-HEAD linked worktree gets the role" || bad "hook detached: $out"
# The pre-0.3.176 names are not read any more.
out=$(echo '{"source":"startup","cwd":"'"$home"'/Projects/alpha"}' | CLAUDE_ROLE_HEADLESS=1 "$CR")
grep -qF 'You are the "Alpha role" session' <<< "$out" && ! grep -qF 'Headless run' <<< "$out" \
  && ok "hook: CLAUDE_ROLE_HEADLESS is ignored" || bad "hook old headless name honoured: $out"
out=$(echo '{"source":"startup","cwd":"'"$home"'/Projects/alpha"}' | CLAUDE_ROLE_TASK="Old task" "$CR")
grep -qF 'You are the "Alpha role" session' <<< "$out" && ! grep -qF 'task session' <<< "$out" \
  && ok "hook: CLAUDE_ROLE_TASK is ignored" || bad "hook old task name honoured: $out"

# --set writes the calling session's role (its process cwd via CLAUDE_PID), not the shell's cwd: a
# session that cd's into another repo must not overwrite that repo's role.
mkdir -p "$home/Projects/mine" "$home/Projects/theirs"
for r in mine theirs; do printf -- '---\nmetadata:\n  role: "%s"\n  syg_role: true\n  status: "old"\n---\n' "$r" > "$roles/$r.md"; done
(cd "$home/Projects/mine" && exec sleep 30) & sess=$!
sleep 0.2
(cd "$home/Projects/theirs" && CLAUDE_PID=$sess "$CR" --set status="from mine" >/dev/null)
kill "$sess" 2>/dev/null; wait "$sess" 2>/dev/null
grep -q 'status: "from mine"' "$roles/mine.md" && grep -q 'status: "old"' "$roles/theirs.md" \
  && ok "--set follows the session's own folder, not the cwd it was run from" \
  || bad "--set wrote the cwd's role (mine: $(grep status "$roles/mine.md"); theirs: $(grep status "$roles/theirs.md"))"
(cd "$home/Projects/theirs" && CLAUDE_PID='' "$CR" --set status="no session" >/dev/null)
grep -q 'status: "no session"' "$roles/theirs.md" && ok "--set without CLAUDE_PID still uses the cwd" \
  || bad "--set without CLAUDE_PID: $(grep status "$roles/theirs.md")"

# A write with no --file and no session, resolving to $HOME itself, is refused: $HOME's basename is
# the user name, which can also be a role's name.
uhome="$home/users/sam"
mkdir -p "$uhome/sub"
printf -- '---\nmetadata:\n  role: "Sam"\n  syg_role: true\n  status: "old"\n---\n\n## Handoff\n- h\n\n## Next\n- step\n\n## Needs Owner\n- x (added 2026-10-01)\n' > "$roles/sam.md"
cp "$roles/sam.md" "$home/sam.orig"
printf 'new handoff\n' > "$home/handoff.txt"
from_home() { (cd "$uhome" && HOME=$uhome CLAUDE_PID='' "$CR" "$@" 2>&1); }
home_refused() {
  local label=$1 out rc; shift
  out=$(from_home "$@"); rc=$?
  if cmp -s "$roles/sam.md" "$home/sam.orig"; then ok "$label from \$HOME changes no role file"
  else bad "$label from \$HOME wrote sam.md"; cp "$home/sam.orig" "$roles/sam.md"; fi
  [ "$rc" = 1 ] && grep -qF "$roles/sam.md" <<< "$out" && grep -qF -- '--file' <<< "$out" \
    && ok "$label from \$HOME exits 1, naming the file and --file" || bad "$label from \$HOME: rc=$rc $out"
}
home_refused "--set" --set status="x"
home_refused "--stamp" --stamp
home_refused "--handoff" --set --handoff "$home/handoff.txt"
home_refused "--next" --next "x"
home_refused "--note" --note "x"
home_refused "--need" --need "another"
home_refused "--need-done" --need-done "x"
# A repo at $HOME (dotfiles) makes every plain folder under it resolve to $HOME too.
git -C "$uhome" init -q
out=$(cd "$uhome/sub" && HOME=$uhome CLAUDE_PID='' "$CR" --note "x" 2>&1); rc=$?
if [ "$rc" = 1 ] && cmp -s "$roles/sam.md" "$home/sam.orig"; then ok "a subfolder of a repo at \$HOME is refused too"
else bad "repo-at-HOME subfolder: rc=$rc $out"; cp "$home/sam.orig" "$roles/sam.md"; fi
rm -rf "$uhome/.git"
home_refused "--due" --next "x" --due 2026-11-20
home_refused "--deck" --deck --need "another"
from_home --note "by file" --file "$roles/sam.md" >/dev/null
grep -q 'by file' "$roles/sam.md" && ok "--file from \$HOME still writes" || bad "--file from \$HOME did not write"
(cd "$uhome" && exec sleep 30) & sess=$!
sleep 0.2
(cd "$uhome" && HOME=$uhome CLAUDE_PID=$sess "$CR" --note "by session" >/dev/null 2>&1)
kill "$sess" 2>/dev/null; wait "$sess" 2>/dev/null
grep -q 'by session' "$roles/sam.md" && ok "a session started in \$HOME still writes" || bad "session in \$HOME did not write"
rm "$roles/sam.md" "$home/sam.orig" "$home/handoff.txt"

# 10. CLAUDE_PID resolution works for --need as for --set.
(cd "$home/Projects/mine" && exec sleep 30) & sess=$!
sleep 0.2
(cd "$home/Projects/theirs" && CLAUDE_PID=$sess "$CR" --need "Review PR — unblocks merge" >/dev/null)
kill "$sess" 2>/dev/null; wait "$sess" 2>/dev/null
grep -q '^- Review PR — unblocks merge (added ' "$roles/mine.md" && ! grep -q 'Review PR' "$roles/theirs.md" \
  && ok "--need follows CLAUDE_PID to the session's folder" \
  || bad "--need CLAUDE_PID: mine=$(cat "$roles/mine.md") theirs=$(cat "$roles/theirs.md")"
rm "$roles/mine.md" "$roles/theirs.md"

# 1. A role file under 8000 bytes whose render exceeds 10000 gets the warning from hook mode, not the file.
python3 - "$roles/under8k.md" <<'PY'
import sys
body = "x" * 6700
# The long role name counts twice (the preamble names it too), which is what carries the render past
# the cap: a short name no longer gets there under 8000 bytes.
name = "Under8k role " + "n" * 1100
open(sys.argv[1], "w").write(f'---\nrole: "{name}"\nsyg_role: true\n---\n\n## Charter\n{body}\nUNDER8K_BODY_MARKER\n')
PY
[ "$(wc -c < "$roles/under8k.md")" -lt 8000 ] && ok "under8k fixture is under 8000 bytes" || bad "under8k bytes: $(wc -c < "$roles/under8k.md")"
out=$(echo '{"source":"startup","cwd":"'"$home"'/Projects/under8k"}' | "$CR")
grep -qF 'renders to ' <<< "$out" && grep -qF '/10000 characters at session start, and Claude Code replaces hook output past 10000 characters with a 2 KB preview.' <<< "$out" \
  && ! grep -qF 'UNDER8K_BODY_MARKER' <<< "$out" \
  && ok "hook warns on <8000-byte file whose render exceeds 10000 chars" || bad "under8k hook: $out"
rm "$roles/under8k.md"

# 2 & 3. Multibyte fixture (em-dashes) over 8000 bytes whose render is <= 10000 units is shown whole;
# emoji fixture counts 2 UTF-16 units per emoji; size line N matches hook stdout UTF-16 length.
python3 - "$roles/emdash.md" <<'PY'
import sys
dashes = ("—" * 70 + "\n") * 40   # 2800 em-dashes = 8400 bytes, ~2840 UTF-16 units
open(sys.argv[1], "w").write(f'---\nrole: "Emdash role"\nsyg_role: true\nstatus: "ok"\n---\n\n## Charter\n{dashes}EMDASH_MARKER\n')
PY
[ "$(wc -c < "$roles/emdash.md")" -gt 8000 ] && ok "emdash fixture is over 8000 bytes" || bad "emdash bytes: $(wc -c < "$roles/emdash.md")"
out=$(echo '{"source":"startup","cwd":"'"$home"'/Projects/emdash"}' | "$CR")
grep -qF 'EMDASH_MARKER' <<< "$out" && ! grep -qF 'replaces hook output' <<< "$out" \
  && ok "hook shows >8000-byte multibyte file whole when render <= 10000 units" || bad "emdash hook: $out"
sz_line=$("$CR" --set status="ok" --file "$roles/emdash.md")
hook_u16=$(echo '{"source":"startup","cwd":"'"$home"'/Projects/emdash"}' | "$CR" \
    | python3 -c 'import sys; print(len(sys.stdin.buffer.read().decode("utf-8").encode("utf-16-le")) // 2)')
[ "$sz_line" = "emdash.md: $hook_u16/10000 chars at session start (rendered, not wc bytes)" ] \
  && ok "emdash size line matches hook stdout UTF-16 units" || bad "emdash size '$sz_line' vs $hook_u16"

printf -- '---\nrole: "Emoji role"\nsyg_role: true\nstatus: "base"\n---\n\n## Charter\nhi\n' > "$roles/emoji.md"
s1=$("$CR" --set status="base" --file "$roles/emoji.md")
s2=$("$CR" --set status="base 🙂🙂🙂🙂🙂" --file "$roles/emoji.md")
n1=${s1#emoji.md: }; n1=${n1%/10000*}
n2=${s2#emoji.md: }; n2=${n2%/10000*}
[ $((n2 - n1)) -eq 11 ] && grep -q 'status: "base 🙂🙂🙂🙂🙂"' "$roles/emoji.md" \
  && ok "emoji fixture counts 2 UTF-16 units per emoji (1 space + 5 emojis = 11)" || bad "emoji delta: $n1 -> $n2"
rm "$roles/emdash.md" "$roles/emoji.md"

# 4. Refusal: growth past the cap exits 1, leaves the file byte-identical, names over-by and largest
# sections (fence-aware). Same-size or shrinking write on an over-cap file passes. route=/parked=
# pass on an over-cap file. Status growth on an over-cap file refuses.
today_stamp=$(date '+%F %H:%M')
python3 - "$roles/cap.md" "$today_stamp" <<'PY'
import sys
path, stamp = sys.argv[1], sys.argv[2]
charter = "c" * 400
handoff = "```sh\n## Ignored fenced heading\n" + ("h" * 6000) + "\n```\n"
nxt = "n" * 2100
open(path, "w").write(
    f'---\nrole: "Cap role"\nsyg_role: true\nstatus: "busy"\nupdated: {stamp}\n---\n\n'
    f'## Charter\n{charter}\n\n## Handoff\n{handoff}\n\n## Next\n{nxt}\n'
)
PY
before=$(cat "$roles/cap.md")
err=$("$CR" --note "$(printf '%0200d' 0)" --file "$roles/cap.md" 2>&1); rc=$?
[ $rc = 1 ] && ok "growth past 10000 exits 1" || bad "growth past 10000 rc=$rc ($err)"
[ "$(cat "$roles/cap.md")" = "$before" ] && ok "refused write leaves file byte-identical" || bad "refused write modified cap.md"
[[ "$err" =~ ^claude-role:\ refused,\ nothing\ written:\ cap\.md\ would\ render\ [0-9]+/10000\ chars\ at\ session\ start\ \(over\ by\ [0-9]+\)\.\ Fixed\ text\ before\ the\ file:\ [0-9]+\.\ Largest\ sections:\ Handoff\ [0-9]+,\ Next\ [0-9]+,\ Charter\ [0-9]+\.\ Trim\ one\ \(rewrite\ Handoff,\ don\'t\ append\),\ then\ rerun\.$ ]] \
  && ok "refusal names over-by and top 3 fence-aware sections in order" || bad "refusal message: $err"

# Over-cap file: already > 10000 units.
python3 - "$roles/over.md" "$today_stamp" <<'PY'
import sys
path, stamp = sys.argv[1], sys.argv[2]
open(path, "w").write(
    f'---\nrole: "Over role"\nsyg_role: true\nstatus: "busy"\nupdated: {stamp}\n---\n\n'
    f'## Charter\n{"c" * 500}\n\n## Handoff\n{"h" * 6300}\n\n## Next\n{"n" * 2200}\n'
)
PY
out=$("$CR" --set route=lane-two parked="parked while over cap" --file "$roles/over.md" 2>&1); rc=$?
[ $rc = 0 ] && grep -q '^route: "lane-two"$' "$roles/over.md" && grep -q '^parked: "parked while over cap"$' "$roles/over.md" \
  && ok "route=/parked= pass on an over-cap file" || bad "route/parked on over-cap: rc=$rc $out"
# Refresh updated to current minute so status change has zero timestamp delta.
sed -i "s/^updated: .*/updated: $(date '+%F %H:%M')/" "$roles/over.md"
# The stamp allowance is exact: one character of status growth on the write that inserts status_at refuses.
cp "$roles/over.md" "$roles/over1.md"
"$CR" --set status="busyx" --file "$roles/over1.md" >/dev/null 2>&1; rc=$?
[ $rc = 1 ] && cmp -s "$roles/over.md" "$roles/over1.md" \
  && ok "first status= write that grows the text by one char still refuses on an over-cap file" || bad "stamp allowance let growth through: rc=$rc"
rm "$roles/over1.md"
out=$("$CR" --set status="idle" --file "$roles/over.md" 2>&1); rc=$?
[ $rc = 0 ] && grep -q '^status: "idle"$' "$roles/over.md" \
  && ok "same-size write on an over-cap file passes" || bad "same-size on over-cap: rc=$rc $out"
grep -qE '^status_at: [0-9]{4}-[0-9]{2}-[0-9]{2} [0-9]{2}:[0-9]{2}$' "$roles/over.md" \
  && ok "an over-cap file's first status= write adds status_at" || bad "over-cap first status= wrote no status_at: $(grep status_at "$roles/over.md")"
out=$("$CR" --set status="ok" --file "$roles/over.md" 2>&1); rc=$?
[ $rc = 0 ] && grep -q '^status: "ok"$' "$roles/over.md" \
  && ok "shrinking write on an over-cap file passes" || bad "shrinking on over-cap: rc=$rc $out"
before_over=$(cat "$roles/over.md")
err=$("$CR" --set status="growing status on an already over-cap file" --file "$roles/over.md" 2>&1); rc=$?
[ $rc = 1 ] && [ "$(cat "$roles/over.md")" = "$before_over" ] \
  && ok "status growth on an over-cap file refuses and leaves file unchanged" || bad "status growth on over-cap: rc=$rc $err"

# Over-cap file with no updated: line; a holds= write that changes nothing else passes and adds updated: (a stamp, not growth).
python3 - "$roles/over-noupd.md" <<'PY'
import sys
path = sys.argv[1]
open(path, "w").write(
    f'---\nrole: "Over role"\nstatus: "busy"\nholds: "h"\n---\n\n'
    f'## Charter\n{"c" * 500}\n\n## Handoff\n{"h" * 6300}\n\n## Next\n{"n" * 2200}\n'
)
PY
cp "$roles/over-noupd.md" "$roles/over-noupd.before"
# The cap guard: one char of holds growth on this fixture refuses (so the fixture really is over cap).
cp "$roles/over-noupd.md" "$roles/over-noupd1.md"
out=$("$CR" --create --set holds="hh" --file "$roles/over-noupd1.md" 2>&1); rc=$?
[ $rc = 1 ] && cmp -s "$roles/over-noupd.md" "$roles/over-noupd1.md" \
  && ok "over-noupd fixture is over the cap: one char of holds growth refuses" || bad "over-noupd fixture not over cap: rc=$rc $out"
rm "$roles/over-noupd1.md"
out=$("$CR" --create --set holds="h" --file "$roles/over-noupd.md" 2>&1); rc=$?
# Byte-exact: the file minus the inserted updated: and syg_role: lines equals the pre-write file.
[ $rc = 0 ] && grep -q '^updated: ' "$roles/over-noupd.md" \
  && grep -qx 'syg_role: true' "$roles/over-noupd.md" \
  && grep -vE '^(updated|syg_role): ' "$roles/over-noupd.md" | cmp -s - "$roles/over-noupd.before" \
  && ok "over-cap file without updated: a holds= write that changes nothing else passes and adds updated: and syg_role: true" \
  || bad "over-cap file without updated: rc=$rc $out (file minus updated:/syg_role: lines changed, or missing stamps)"
rm "$roles/over-noupd.md" "$roles/over-noupd.before"
rm "$roles/cap.md" "$roles/over.md"

# 5. --need: Needs and --deck targets, tag order with --due, date stamp equals date +%F,
# placeholder - (none), Nothing open. and _(nothing pending)_ replaced, section created in the
# right place, duplicate not re-added, kept (added) date, --json reads back what/unblocks/added/due.
today=$(date +%F)
printf -- '---\nrole: "Need role"\nsyg_role: true\nstatus: "working"\n---\n\n## Charter\nc\n\n## In Person\n- (none)\n' > "$roles/need.md"
# Missing ## Needs Owner is created before ## In Person.
out=$("$CR" --need "Approve schema — unblocks migration" --due 2026-11-20 --file "$roles/need.md")
grep -q "^- Approve schema — unblocks migration (due 2026-11-20) (added $today)$" "$roles/need.md" \
  && ok "--need writes bullet with (due D) (added TODAY)" || bad "--need bullet: $(cat "$roles/need.md")"
[ "$(grep -n '^## ' "$roles/need.md" | awk -F: '{print $2}' | paste -sd, -)" = "## Charter,## Needs Owner,## In Person" ] \
  && ok "--need creates ## Needs Owner before ## In Person" || bad "section order: $(grep '^## ' "$roles/need.md")"
# --deck replaces - (none) in ## In Person.
out=$("$CR" --need "- Plug in YubiKey — unblocks signing" --deck --file "$roles/need.md")
grep -q "^- Plug in YubiKey — unblocks signing (added $today)$" "$roles/need.md" && ! grep -q '(none)' "$roles/need.md" \
  && ok "--need --deck strips leading '- ' and replaces - (none)" || bad "--need --deck: $(cat "$roles/need.md")"
# Duplicate (ignoring tags) is not re-added, prints already there, exits 0.
out=$("$CR" --need "Approve schema — unblocks migration" --file "$roles/need.md"); rc=$?
[ $rc = 0 ] && grep -q '^already there: - Approve schema — unblocks migration' <<< "$out" \
  && [ "$(grep -c 'Approve schema' "$roles/need.md")" = 1 ] \
  && ok "--need does not re-add a duplicate bullet" || bad "--need duplicate: rc=$rc out=$out"
# Kept (added YYYY-MM-DD) date gets no second tag.
"$CR" --need "Old ask — unblocks archive (added 2026-08-15)" --file "$roles/need.md" >/dev/null
grep -q '^- Old ask — unblocks archive (added 2026-08-15)$' "$roles/need.md" \
  && ok "--need keeps existing (added YYYY-MM-DD) without a second tag" || bad "kept added: $(cat "$roles/need.md")"
# --json reads back the new bullet with what/unblocks/added/due.
got=$("$CR" --json | jq -c '.roles[] | select(.file == "need.md") | [.needs[0], .deck[0]]')
[ "$got" = '[{"what":"Approve schema","unblocks":"unblocks migration","added":"'"$today"'","due":"2026-11-20"},{"what":"Plug in YubiKey","unblocks":"unblocks signing","added":"'"$today"'"}]' ] \
  && ok "--json reads back --need bullets with what/unblocks/added/due" || bad "--json need.md: $got"

# Filler shapes `Nothing open.` and `_(nothing pending)_`, and section creation at end without final newline.
printf -- '---\nrole: "Filler1"\nsyg_role: true\n---\n\n## Needs Owner\nNothing open.\n\n## In Person\n_(nothing pending)_' > "$roles/filler.md"
"$CR" --need "First need" --file "$roles/filler.md" >/dev/null
"$CR" --need "First visit" --deck --file "$roles/filler.md" >/dev/null
! grep -qi 'nothing' "$roles/filler.md" && grep -q "^- First need (added $today)$" "$roles/filler.md" \
  && grep -q "^- First visit (added $today)$" "$roles/filler.md" && [ -n "$(tail -c 1 "$roles/filler.md")" ] \
  && ok "--need replaces Nothing open. and _(nothing pending)_ and preserves no-final-newline" \
  || bad "filler replacement: $(cat "$roles/filler.md")"
# Missing sections created at end when neither exists.
printf -- '---\nrole: "NoSec"\nsyg_role: true\n---\n\n## Charter\nc\n' > "$roles/filler.md"
"$CR" --need "End need" --file "$roles/filler.md" >/dev/null
"$CR" --need "End deck" --deck --file "$roles/filler.md" >/dev/null
[ "$(grep '^## ' "$roles/filler.md" | paste -sd, -)" = "## Charter,## Needs Owner,## In Person" ] \
  && ok "--need creates missing Needs Owner and In Person at the end" || bad "end creation: $(cat "$roles/filler.md")"
rm "$roles/need.md" "$roles/filler.md"

# 6. --need-done: one match with continuation lines removed and heading kept; zero and several
# refuse with the file unchanged; a bullet inside a code fence is not matched.
cat > "$roles/done.md" <<'EOF'
---
role: "Done role"
syg_role: true
status: "working"
---

## Needs Owner
- Pick the color — unblocks theme (added 2026-10-01)
  indented detail line 1
  indented detail line 2
- Shared word alpha (added 2026-10-02)
```
- Fenced ghost bullet (added 2026-10-03)
```

## In Person
- Shared word beta (added 2026-10-04)
EOF
before_done=$(cat "$roles/done.md")
# Zero matches (including trying to match the fenced bullet): exits 1, lists all bullets, file unchanged.
err=$("$CR" --need-done "fenced ghost" --file "$roles/done.md" 2>&1); rc=$?
[ $rc = 1 ] && [ "$(cat "$roles/done.md")" = "$before_done" ] \
  && grep -q "Pick the color" <<< "$err" && ! grep -q "Fenced ghost" <<< "$err" \
  && ok "--need-done ignores fenced bullets and lists all candidates on zero match" || bad "need-done zero: rc=$rc $err"
# Several matches: exits 1, lists matches, file unchanged.
err=$("$CR" --need-done "SHARED WORD" --file "$roles/done.md" 2>&1); rc=$?
[ $rc = 1 ] && [ "$(cat "$roles/done.md")" = "$before_done" ] \
  && grep -q "Shared word alpha" <<< "$err" && grep -q "Shared word beta" <<< "$err" && ! grep -q "Pick the color" <<< "$err" \
  && ok "--need-done refuses multiple matches and lists only the matching bullets" || bad "need-done several: rc=$rc $err"
# Single match: deletes bullet and continuation lines, keeps heading, prints removed:.
out=$("$CR" --need-done "pick the color" --file "$roles/done.md"); rc=$?
[ $rc = 0 ] && grep -q '^removed: - Pick the color — unblocks theme (added 2026-10-01)$' <<< "$out" \
  && ! grep -q 'Pick the color' "$roles/done.md" && ! grep -q 'indented detail' "$roles/done.md" \
  && grep -q '^## Needs Owner$' "$roles/done.md" && grep -q 'Shared word alpha' "$roles/done.md" \
  && ok "--need-done removes matched bullet and its continuation lines, keeping heading" \
  || bad "need-done single: rc=$rc out=$out file=$(cat "$roles/done.md")"
rm "$roles/done.md"

# 7. --note: appended inside Handoff not after Next, section created before Next, stamp format,
# a two-Handoff file refused.
printf -- '---\nrole: "Note role"\nsyg_role: true\n---\n\n## Charter\nc\n\n## Next\n1. step\n' > "$roles/note.md"
"$CR" --note "created handoff note" --file "$roles/note.md" >/dev/null
[ "$(grep '^## ' "$roles/note.md" | paste -sd, -)" = "## Charter,## Handoff,## Next" ] \
  && grep -Eq '^- \*\*[0-9]{2}-[0-9]{2} [0-9]{2}:[0-9]{2}:\*\* created handoff note$' "$roles/note.md" \
  && ok "--note creates ## Handoff before ## Next with stamped bullet" || bad "--note create: $(cat "$roles/note.md")"
"$CR" --note "second handoff note" --file "$roles/note.md" >/dev/null
# Verify second note is inside Handoff (before ## Next), not after ## Next.
[ "$(sed -n '/^## Next/,$p' "$roles/note.md")" = "$(printf '## Next\n1. step')" ] \
  && [ "$(grep -c 'handoff note' "$roles/note.md")" = 2 ] \
  && ok "--note appends inside Handoff before ## Next" || bad "--note append position: $(cat "$roles/note.md")"
printf -- '---\nrole: "TwoH"\nsyg_role: true\n---\n\n## Handoff (1)\n- a\n\n## Handoff (2)\n- b\n' > "$roles/note.md"
before_note=$(cat "$roles/note.md")
"$CR" --note "nope" --file "$roles/note.md" 2>/dev/null; rc=$?
[ $rc = 1 ] && [ "$(cat "$roles/note.md")" = "$before_note" ] \
  && ok "--note refuses a file with two Handoff sections" || bad "--note two Handoff: rc=$rc"
rm "$roles/note.md"
# --note with no Handoff section creates `## Handoff` before the exact `## Next` too: `## Next steps`
# doesn't take it (and the blank-line rule above applies here as it does for --handoff).
printf -- '---\nrole: "Note steps"\nsyg_role: true\n---\n\n## Charter\nc\n\n## Next steps\n- step one\n\n## Next\n- real next\n' > "$roles/notesteps.md"
"$CR" --note "steps note" --file "$roles/notesteps.md" >/dev/null
note_line=$(grep -oE '^- \*\*[0-9]{2}-[0-9]{2} [0-9]{2}:[0-9]{2}:\*\* steps note$' "$roles/notesteps.md")
[ "$(sed -n '/^## Next steps/,$p' "$roles/notesteps.md")" = "$(printf '## Next steps\n- step one\n\n## Handoff\n%s\n\n## Next\n- real next' "$note_line")" ] \
    && ok "--note creates ## Handoff before the exact ## Next" || bad "--note ## Next steps: $(sed -n '/^## Next steps/,$p' "$roles/notesteps.md")"
rm "$roles/notesteps.md"

# 8. Combination: --set status= with --need and --note is one write; a refusal of any part writes nothing.
printf -- '---\nrole: "Combo role"\nsyg_role: true\nstatus: "old"\n---\n\n## Handoff\n- start\n\n## Next\n1. go\n' > "$roles/combo.md"
out=$("$CR" --set status="new status" --need "Combo ask — unblocks ship" --note "combo checkpoint" --file "$roles/combo.md"); rc=$?
[ $rc = 0 ] && [ "$(wc -l <<< "$out")" = 1 ] \
  && grep -q '^status: "new status"$' "$roles/combo.md" \
  && grep -q "^- Combo ask — unblocks ship (added $today)$" "$roles/combo.md" \
  && grep -Eq '^- \*\*[0-9]{2}-[0-9]{2} [0-9]{2}:[0-9]{2}:\*\* combo checkpoint$' "$roles/combo.md" \
  && ok "combined --set, --need, and --note writes all three in one pass" || bad "combo write: rc=$rc out=$out file=$(cat "$roles/combo.md")"
# Refusal of one part (e.g. --need-done with no match, or two Handoffs) writes nothing at all.
before_combo=$(cat "$roles/combo.md")
"$CR" --set status="should not land" --need "should not land" --need-done "nonexistent bullet" --file "$roles/combo.md" 2>/dev/null; rc=$?
[ $rc = 1 ] && [ "$(cat "$roles/combo.md")" = "$before_combo" ] \
  && ok "combined write is atomic: refusal of one part writes nothing" || bad "combo partial write: rc=$rc $(cat "$roles/combo.md")"
# The cap refuses the whole combined write too: the status and the note don't land without the need.
{ printf -- '---\nrole: "Combo role"\nsyg_role: true\nstatus: "old"\n---\n\n## Handoff\n- start\n'; head -c 8400 /dev/zero | tr '\0' 'x'; printf '\n'; } > "$roles/combo.md"
before_combo=$(cat "$roles/combo.md")
out=$("$CR" --set status="should not land" --note "$(head -c 400 /dev/zero | tr '\0' 'y')" --need "should not land" --file "$roles/combo.md" 2>&1); rc=$?
[ $rc = 1 ] && grep -q 'refused, nothing written' <<< "$out" && [ "$(cat "$roles/combo.md")" = "$before_combo" ] \
  && ok "combined write past the cap writes nothing" || bad "combo cap: rc=$rc out=$out"
rm "$roles/combo.md"

# An unclosed fence stops the writes that find a section; a checkpoint or a park still gets through.
printf -- '---\nrole: "Open fence"\nsyg_role: true\nstatus: "old"\n---\n\n## Charter\n```\nnever closed\n\n## Needs Owner\n- real ask\n' > "$roles/openf.md"
before_fence=$(cat "$roles/openf.md")
for args in '--need|x' '--need-done|real' '--note|x'; do
    out=$("$CR" "${args%|*}" "${args#*|}" --file "$roles/openf.md" 2>&1); rc=$?
    [ $rc = 1 ] && grep -q 'unclosed code fence' <<< "$out" && [ "$(cat "$roles/openf.md")" = "$before_fence" ] \
      && ok "${args%|*} refuses an unclosed fence, file unchanged" || bad "${args%|*} open fence: rc=$rc $out"
done
"$CR" --set status="still checkpoints" --file "$roles/openf.md" >/dev/null \
  && grep -q '^status: "still checkpoints"$' "$roles/openf.md" \
  && ok "--set status= still writes past an unclosed fence" || bad "--set blocked by an open fence"
"$CR" --set parked="her call" --file "$roles/openf.md" >/dev/null \
  && grep -q '^parked: "her call"$' "$roles/openf.md" \
  && ok "--set parked= still writes past an unclosed fence" || bad "parked= blocked by an open fence"
rm "$roles/openf.md"

# Filler set off by blank lines leaves one blank before the next section, not two; filler that is
# the file's last line doesn't trip the removal.
printf -- '---\nrole: "Filler"\nsyg_role: true\n---\n\n## Needs Owner\n\nNothing open.\n\n## Handoff\n- h\n' > "$roles/fill.md"
"$CR" --need "Ask" --file "$roles/fill.md" >/dev/null; rc=$?
[ $rc = 0 ] && [ "$(sed -n '/^## Needs Owner/,$p' "$roles/fill.md")" = "$(printf '## Needs Owner\n- Ask (added %s)\n\n## Handoff\n- h' "$today")" ] \
  && ok "--need: filler between blanks leaves a single blank" || bad "filler blanks: rc=$rc $(sed -n '/^## Needs Owner/,$p' "$roles/fill.md")"
printf -- '---\nrole: "Filler"\nsyg_role: true\n---\n\n## Needs Owner\n\n- (none)' > "$roles/fill.md"
"$CR" --need "Ask" --file "$roles/fill.md" >/dev/null; rc=$?
[ $rc = 0 ] && [ "$(sed -n '/^## Needs Owner/,$p' "$roles/fill.md")" = "$(printf '## Needs Owner\n- Ask (added %s)' "$today")" ] \
  && ok "--need: filler as the file's last line" || bad "filler at EOF: rc=$rc $(sed -n '/^## Needs Owner/,$p' "$roles/fill.md")"
rm "$roles/fill.md"
[ -n "$("$CR" --help | sed -n '$p')" ] && ok "--help ends on text" || bad "--help ends on a blank line"

# 9. A repeated verb, --due without --need, multi-line text, a bad date, and an unknown flag each
# exit 2 with the file unchanged; --help exits 0.
printf -- '---\nrole: "Err role"\nsyg_role: true\nstatus: "clean"\n---\n\n## Needs Owner\n- existing (added 2026-10-01)\n' > "$roles/err.md"
before_err=$(cat "$roles/err.md")
check_exit2() {
    local label=$1; shift
    "$CR" "$@" --file "$roles/err.md" 2>/dev/null; local rc=$?
    [ $rc = 2 ] && [ "$(cat "$roles/err.md")" = "$before_err" ] \
      && ok "exit 2 + unchanged: $label" || bad "$label: expected rc=2 and unchanged file, got rc=$rc"
}
check_exit2 "repeated --need" --need "one" --need "two"
check_exit2 "repeated --note" --note "one" --note "two"
check_exit2 "repeated --need-done" --need-done "one" --need-done "two"
check_exit2 "repeated --set" --set status="a" --set status="b"
check_exit2 "--due without --need" --set status="a" --due 2026-11-20
check_exit2 "--deck without --need" --set status="a" --deck
check_exit2 "--due with existing (added)" --need "item (added 2026-10-01)" --due 2026-11-20
check_exit2 "multi-line --need" --need $'line 1\nline 2'
check_exit2 "multi-line --note" --note $'line 1\nline 2'
check_exit2 "empty --need" --need ""
check_exit2 "empty --note" --note ""
check_exit2 "empty --need-done" --need-done ""
check_exit2 "bad --due (non-leap Feb 29)" --need "x" --due 2026-02-29
check_exit2 "bad --due (month 13)" --need "x" --due 2026-13-01
check_exit2 "bad --due (format)" --need "x" --due 2026-1-3
check_exit2 "unknown top-level flag" --bogus-flag
check_exit2 "unknown --set flag" --set --bogus-flag
rm "$roles/err.md"

help_out=$("$CR" --help); rc=$?
[ $rc = 0 ] && grep -q -- '--need' <<< "$help_out" && grep -q -- '--note' <<< "$help_out" \
  && grep -q -- '--size' <<< "$help_out" && grep -q -- '--next' <<< "$help_out" && grep -q -- '10000' <<< "$help_out" \
  && ok "--help exits 0 and documents new verbs and 10000 measure" || bad "--help: rc=$rc $help_out"

# 11. --size: line format, N equals a no-op-equivalent --set, file is byte-identical (no write).
now_stamp=$(date '+%F %H:%M')
printf -- '---\nrole: "Size role"\nstatus: "steady"\nupdated: %s\nstatus_at: %s\nsyg_role: true\n---\n\n## Charter\nsize check\n' "$now_stamp" "$now_stamp" > "$roles/size.md"
before_sz=$(cat "$roles/size.md")
sz_out=$("$CR" --size --file "$roles/size.md"); rc=$?
[ $rc = 0 ] && [[ "$sz_out" =~ ^size\.md:\ ([0-9]+)/10000\ chars\ at\ session\ start\ \(headroom\ (-?[0-9]+)\)$ ]] \
  && ok "--size prints '<basename>: N/10000 chars at session start (headroom H)'" || bad "--size format: rc=$rc out=$sz_out"
sz_n=${BASH_REMATCH[1]:-0}; sz_h=${BASH_REMATCH[2]:-0}
[ "$(cat "$roles/size.md")" = "$before_sz" ] && ok "--size does not modify the role file" || bad "--size modified size.md"
set_out=$("$CR" --set status="steady" --file "$roles/size.md")
[ "$set_out" = "size.md: $sz_n/10000 chars at session start (rendered, not wc bytes)" ] && [ "$sz_h" = "$((10000 - sz_n))" ] \
  && ok "--size N and headroom match no-op --set size line" || bad "--size N=$sz_n H=$sz_h vs --set '$set_out'"
"$CR" --size --file "$roles/nonexistent.md" 2>/dev/null; rc=$?
[ $rc = 1 ] && ok "--size exits 1 when there is no role file" || bad "--size missing file rc=$rc"
# Relative --file paths must measure identically to the absolute path (TASK-105).
sz_rel1=$(cd "$roles" && "$CR" --size --file size.md); rc1=$?
sz_rel2=$(cd "$home" && "$CR" --size --file "./roles/../roles/size.md"); rc2=$?
[ $rc1 = 0 ] && [ "$sz_rel1" = "$sz_out" ] \
  && ok "--size --file with bare relative path matches absolute path" \
  || bad "--size relative bare: rc=$rc1 got='$sz_rel1' want='$sz_out'"
[ $rc2 = 0 ] && [ "$sz_rel2" = "$sz_out" ] \
  && ok "--size --file with unnormalized relative path matches absolute path" \
  || bad "--size relative dotdot: rc=$rc2 got='$sz_rel2' want='$sz_out'"
set_rel=$(cd "$roles" && "$CR" --set status="steady" --file size.md); rc3=$?
[ $rc3 = 0 ] && [ "$set_rel" = "size.md: $sz_n/10000 chars at session start (rendered, not wc bytes)" ] \
  && ok "--set --file with relative path reports the same N/10000 as absolute --size" \
  || bad "--set relative: rc=$rc3 got='$set_rel' want='$sz_n/10000'"
ln -s "$roles" "$home/roles-link-extra"
sz_sym_abs=$("$CR" --size --file "$home/roles-link-extra/size.md"); rc4a=$?
sz_sym_rel=$(cd -L "$home/roles-link-extra" && "$CR" --size --file size.md); rc4b=$?
# The != compares printed paths: it relies on the link's name (roles-link-extra) differing in length from roles.
[ $rc4a = 0 ] && [ $rc4b = 0 ] && [ "$sz_sym_rel" = "$sz_sym_abs" ] && [ "$sz_sym_rel" != "$sz_out" ] \
  && ok "--size --file from a symlinked PWD preserves logical PWD to match symlinked absolute path" \
  || bad "--size symlinked PWD: rca=$rc4a rcb=$rc4b rel='$sz_sym_rel' abs='$sz_sym_abs' phys='$sz_out'"
rm -f "$home/roles-link-extra"
rm "$roles/size.md"

# 12. --next: appends into existing Next, creates Next before Needs Owner when absent, refuses multi-line
# with exit 2, combines with --note in one call.
printf -- '---\nrole: "Next role"\nsyg_role: true\n---\n\n## Charter\nc\n\n## Next\n- first step\n\n## Needs Owner\n- ask\n' > "$roles/next.md"
"$CR" --next "- second step" --file "$roles/next.md" >/dev/null; rc=$?
[ $rc = 0 ] && [ "$(sed -n '/^## Next/,/^## Needs Owner/p' "$roles/next.md")" = "$(printf '## Next\n- first step\n- second step\n\n## Needs Owner')" ] \
  && ok "--next strips leading '- ' and appends into existing ## Next" || bad "--next append: $(cat "$roles/next.md")"
printf -- '---\nrole: "Next role"\nsyg_role: true\n---\n\n## Charter\nc\n\n## Needs Owner\n- ask\n' > "$roles/next.md"
"$CR" --next "created step" --file "$roles/next.md" >/dev/null; rc=$?
[ $rc = 0 ] && [ "$(grep '^## ' "$roles/next.md" | paste -sd, -)" = "## Charter,## Next,## Needs Owner" ] \
  && grep -q '^- created step$' "$roles/next.md" \
  && ok "--next creates ## Next before ## Needs Owner when absent" || bad "--next create: $(cat "$roles/next.md")"
before_next=$(cat "$roles/next.md")
"$CR" --next $'line 1\nline 2' --file "$roles/next.md" 2>/dev/null; rc=$?
[ $rc = 2 ] && [ "$(cat "$roles/next.md")" = "$before_next" ] \
  && ok "--next refuses multi-line TEXT with exit 2" || bad "--next multi-line: rc=$rc"
"$CR" --note "paired handoff note" --next "paired next bullet" --file "$roles/next.md" >/dev/null; rc=$?
[ $rc = 0 ] && grep -Eq '^- \*\*[0-9]{2}-[0-9]{2} [0-9]{2}:[0-9]{2}:\*\* paired handoff note$' "$roles/next.md" \
  && grep -q '^- paired next bullet$' "$roles/next.md" \
  && ok "--next combines with --note in one call" || bad "--next + --note: $(cat "$roles/next.md")"
rm "$roles/next.md"
# (due diligence) prose is accepted with one stderr note; an inline (due YYYY-MM-DD) tag is still refused.
next_note="$home/next-note.md"
printf -- '---\nrole: "Next note role"\nsyg_role: true\n---\n\n## Charter\nc\n\n## Next\n- first step\n\n## Needs Owner\n- ask\n' > "$next_note"
cp "$next_note" "$home/next-note.before"
"$CR" --next "Finish vendor review (due diligence)" --file "$next_note" >/dev/null 2>"$home/next-note.err"; rc=$?
[ $rc = 0 ] && grep -qxF -- '- Finish vendor review (due diligence)' "$next_note" \
  && [ "$(cat "$home/next-note.err")" = "claude-role --next: note: '(due diligence)' is read as text, not a due date (use --due YYYY-MM-DD)" ] \
  && ok "--next accepts (due diligence) prose with a note (exit 0)" || bad "--next (due diligence): rc=$rc stderr=[$(cat "$home/next-note.err")]"
cp "$next_note" "$home/next-note.before"
"$CR" --next "Ship it (due 2026-12-20)" --file "$next_note" >/dev/null 2>&1; rc=$?
[ $rc = 2 ] && cmp -s "$next_note" "$home/next-note.before" \
  && ok "--next refuses an inline (due YYYY-MM-DD) tag (exit 2, file untouched)" || bad "--next inline due tag: rc=$rc"

# 13. --stamp: status derived from the first ## Next bullet (verbatim, both stamps bumped, derived
# text echoed); placeholder bullets skipped; 120-char whitespace-boundary truncation; refusals (no Next
# bullet, status= on the same call) leave the file unchanged; --holds combines in one write.
printf -- '---\nmetadata:\n  role: "Stamp role"\n  syg_role: true\n  status: "old"\n  updated: 2026-01-01 00:00\n  status_at: 2026-01-01 00:00\n---\n\n## Charter\n- charter bit\n\n## Handoff\n- note\n\n## Next\n- **WIP:** finishing the parser (due 2026-12-05)\n- second, not first\n' > "$roles/stamp.md"
out=$("$CR" --stamp --file "$roles/stamp.md"); rc=$?
[ $rc = 0 ] && ok "--stamp exits 0" || bad "--stamp rc: $rc ($out)"
grep -qxF '  status: "**WIP:** finishing the parser (due 2026-12-05)"' "$roles/stamp.md" \
  && ok "--stamp writes the first Next bullet verbatim (bold and (due …) stay, second bullet ignored)" \
  || bad "--stamp status: $(grep '^  status:' "$roles/stamp.md")"
[ "$(grep -c 'second, not first' "$roles/stamp.md")" = 1 ] \
  && ok "--stamp leaves the Next bullets in place, deriving only the first" || bad "--stamp changed the Next section"
stamp_upd=$(sed -n 's/^  updated: //p' "$roles/stamp.md"); stamp_at=$(sed -n 's/^  status_at: //p' "$roles/stamp.md")
[ "$stamp_upd" != "2026-01-01 00:00" ] && [ "$stamp_at" = "$stamp_upd" ] \
  && grep -qE '^[0-9]{4}-[0-9]{2}-[0-9]{2} [0-9]{2}:[0-9]{2}$' <<< "$stamp_at" \
  && ok "--stamp bumps updated and status_at to the same stamp" || bad "--stamp stamps: updated=$stamp_upd status_at=$stamp_at"
grep -q 'status set from Next: \*\*WIP:\*\* finishing the parser (due 2026-12-05)' <<< "$out" \
  && ok "--stamp echoes the derived text on the size line" || bad "--stamp output line: $out"
# A placeholder first bullet is skipped, not derived ("(none)" is not a status).
printf -- '---\nrole: "Stamp ph"\nsyg_role: true\nstatus: "old"\n---\n\n## Next\n- (none)\n- the live task\n' > "$roles/stamp-ph.md"
"$CR" --stamp --file "$roles/stamp-ph.md" >/dev/null
grep -qx 'status: "the live task"' "$roles/stamp-ph.md" \
  && ok "--stamp skips a placeholder first bullet" || bad "--stamp placeholder: $(grep '^status:' "$roles/stamp-ph.md")"
rm "$roles/stamp-ph.md"
# Numbered ("1. ", "2) ") and star ("* ") items count as Next items too (TASK-485), so a Next written
# that way still derives its status. Each row uses its own small file.
printf -- '---\nrole: "Stamp num"\nsyg_role: true\n---\n\n## Next\n1. first numbered task\n2. second\n' > "$roles/stamp-num.md"
"$CR" --stamp --file "$roles/stamp-num.md" >/dev/null
grep -qx 'status: "first numbered task"' "$roles/stamp-num.md" \
  && ok "--stamp reads a numbered-only Next" || bad "--stamp numbered: $(grep '^status:' "$roles/stamp-num.md")"
rm "$roles/stamp-num.md"
printf -- '---\nrole: "Stamp mix"\nsyg_role: true\n---\n\n## Next\n1. numbered first\n- dash second\n' > "$roles/stamp-mix.md"
"$CR" --stamp --file "$roles/stamp-mix.md" >/dev/null
grep -qx 'status: "numbered first"' "$roles/stamp-mix.md" \
  && ok "--stamp takes a numbered item before a later dash bullet" || bad "--stamp mixed: $(grep '^status:' "$roles/stamp-mix.md")"
rm "$roles/stamp-mix.md"
printf -- '---\nrole: "Stamp star"\nsyg_role: true\n---\n\n## Next\n* star task (added 2026-01-02)\n' > "$roles/stamp-star.md"
"$CR" --stamp --file "$roles/stamp-star.md" >/dev/null
grep -qx 'status: "star task"' "$roles/stamp-star.md" \
  && ok "--stamp reads a star bullet and drops its (added …) tag" || bad "--stamp star: $(grep '^status:' "$roles/stamp-star.md")"
rm "$roles/stamp-star.md"
printf -- '---\nrole: "Stamp numph"\nsyg_role: true\n---\n\n## Next\n1. (none)\n2. the real one\n' > "$roles/stamp-numph.md"
"$CR" --stamp --file "$roles/stamp-numph.md" >/dev/null
grep -qx 'status: "the real one"' "$roles/stamp-numph.md" \
  && ok "--stamp skips a numbered placeholder" || bad "--stamp numbered placeholder: $(grep '^status:' "$roles/stamp-numph.md")"
rm "$roles/stamp-numph.md"
# Truncation: >120 chars cut on a whitespace boundary with `…` ("word " * 30 = 150 chars; 24 whole words fit).
printf -- '---\nrole: "Stamp trunc"\nsyg_role: true\n---\n\n## Next\n- %s\n' "$(printf 'word %.0s' $(seq 30))tail" > "$roles/stamp-trunc.md"
out=$("$CR" --stamp --file "$roles/stamp-trunc.md")
want_trunc="$(printf 'word %.0s' $(seq 24))"; want_trunc="${want_trunc% }…"
grep -qx "status: \"$want_trunc\"" "$roles/stamp-trunc.md" \
  && ok "--stamp truncates past 120 chars on a whitespace boundary with …" || bad "--stamp truncation: $(grep '^status:' "$roles/stamp-trunc.md")"
rm "$roles/stamp-trunc.md"
# A padded 130-char first word: leading padding is stripped at derivation, so the cut keeps the
# word and the ellipsis — never a bare "…" (the whitespace-boundary back-off finds only padding spaces).
printf -- '---\nrole: "Stamp pad"\nsyg_role: true\n---\n\n## Next\n-   %s\n' "$(printf 'x%.0s' $(seq 130))" > "$roles/stamp-pad.md"
"$CR" --stamp --file "$roles/stamp-pad.md" >/dev/null
want_pad="$(printf 'x%.0s' $(seq 120))…"
grep -qx "status: \"$want_pad\"" "$roles/stamp-pad.md" \
  && ok "--stamp strips leading padding before the whitespace-boundary cut (no bare-… status)" || bad "--stamp padding: $(grep '^status:' "$roles/stamp-pad.md")"
rm "$roles/stamp-pad.md"
# Trailing padding is stripped with the leading: the derived status is the trimmed text.
printf -- '---\nrole: "Stamp trail"\nsyg_role: true\n---\n\n## Next\n- the live task   \n' > "$roles/stamp-t.md"
"$CR" --stamp --file "$roles/stamp-t.md" >/dev/null
grep -qx 'status: "the live task"' "$roles/stamp-t.md" \
  && ok "--stamp strips trailing padding from the derived status" || bad "--stamp trailing: $(grep '^status:' "$roles/stamp-t.md")"
rm "$roles/stamp-t.md"
# A tab counts as a boundary like a space: the 120-char cut keeps whole words on both sides of it
# ("first " + 114 x's = 120 chars, tab at the cut, "more" is not partially kept).
bullet_tab="first $(printf 'x%.0s' $(seq 114))"$'\t'"more"
printf -- '---\nrole: "Stamp tab"\nsyg_role: true\n---\n\n## Next\n- %s\n' "$bullet_tab" > "$roles/stamp-tab.md"
"$CR" --stamp --file "$roles/stamp-tab.md" >/dev/null
want_tab="first $(printf 'x%.0s' $(seq 114))"
grep -qx "status: \"$want_tab…\"" "$roles/stamp-tab.md" \
  && ok "--stamp treats a tab as a truncation boundary (whole words both sides)" || bad "--stamp tab: $(grep '^status:' "$roles/stamp-tab.md")"
rm "$roles/stamp-tab.md"
# Refusals: no ## Next section, an empty Next, and a placeholder-only Next each exit 1 unchanged.
printf -- '---\nrole: "Stamp none"\nsyg_role: true\nstatus: "keep"\n---\n\n## Charter\nc\n' > "$roles/stamp-none.md"
before_stamp=$(cat "$roles/stamp-none.md")
err=$("$CR" --stamp --file "$roles/stamp-none.md" 2>&1); rc=$?
[ $rc = 1 ] && grep -q 'no Next bullet to derive status from' <<< "$err" && grep -q 'use claude-role --set status=' <<< "$err" \
  && [ "$(cat "$roles/stamp-none.md")" = "$before_stamp" ] \
  && ok "--stamp refuses a file with no ## Next section (exit 1, names --set status=, file unchanged)" \
  || bad "--stamp no-Next: rc=$rc err=[$err] file=$(cat "$roles/stamp-none.md")"
printf -- '---\nrole: "Stamp empty"\nsyg_role: true\n---\n\n## Next\n' > "$roles/stamp-empty.md"
err=$("$CR" --stamp --file "$roles/stamp-empty.md" 2>&1); rc=$?
[ $rc = 1 ] && grep -q 'no Next bullet' <<< "$err" \
  && ok "--stamp refuses an empty ## Next" || bad "--stamp empty Next: rc=$rc err=[$err]"
# An empty first ## Next refuses and leaves the file unchanged; `## Next steps` is not taken as ## Next.
printf -- '---\nrole: "Stamp empty2"\nsyg_role: true\n---\n\n## Next\n' > "$roles/stamp-empty2.md"
before_empty2=$(cat "$roles/stamp-empty2.md")
err=$("$CR" --stamp --file "$roles/stamp-empty2.md" 2>&1); rc=$?
[ $rc = 1 ] && [ "$(cat "$roles/stamp-empty2.md")" = "$before_empty2" ] \
  && ok "--stamp refuses an empty ## Next and leaves the file unchanged" || bad "--stamp empty Next unchanged: rc=$rc err=[$err]"
rm "$roles/stamp-empty2.md"
printf -- '---\nrole: "Stamp steps"\nsyg_role: true\n---\n\n## Next steps\n- step one\n' > "$roles/stamp-steps.md"
before_steps=$(cat "$roles/stamp-steps.md")
err=$("$CR" --stamp --file "$roles/stamp-steps.md" 2>&1); rc=$?
[ $rc = 1 ] && grep -q 'no Next bullet' <<< "$err" && [ "$(cat "$roles/stamp-steps.md")" = "$before_steps" ] \
  && ok "--stamp does not take ## Next steps as ## Next (refuses, file unchanged)" || bad "--stamp Next steps: rc=$rc err=[$err]"
rm "$roles/stamp-steps.md"
printf -- '---\nrole: "Stamp fill"\nsyg_role: true\n---\n\n## Next\n- (none)\n' > "$roles/stamp-fill.md"
err=$("$CR" --stamp --file "$roles/stamp-fill.md" 2>&1); rc=$?
[ $rc = 1 ] && grep -q 'no Next bullet' <<< "$err" \
  && ok "--stamp refuses a placeholder-only ## Next" || bad "--stamp placeholder-only: rc=$rc err=[$err]"
rm "$roles/stamp-none.md" "$roles/stamp-empty.md" "$roles/stamp-fill.md"
# Mutual exclusion with an explicit status=: refused before anything is written.
before_stamp=$(cat "$roles/stamp.md")
err=$("$CR" --stamp status="x" --file "$roles/stamp.md" 2>&1); rc=$?
[ $rc = 1 ] && grep -q 'claude-role --set status=' <<< "$err" && [ "$(cat "$roles/stamp.md")" = "$before_stamp" ] \
  && ok "--stamp + status= refuses (exit 1, file unchanged)" || bad "--stamp status=: rc=$rc err=[$err]"
rm "$roles/stamp.md"
# Mutual exclusion is order-independent, and the conflict is refused before the file is resolved
# (a missing file still names the conflict, not file-not-found).
printf -- '---\nrole: "Stamp rev"\nsyg_role: true\n---\n\n## Next\n- the live task\n' > "$roles/stamp-r.md"
err=$("$CR" --set status="x" --stamp --file "$roles/stamp-r.md" 2>&1); rc=$?
[ $rc = 1 ] && grep -q 'drop status=, or drop --stamp' <<< "$err" \
  && ok "--stamp + status= refuses in either argument order" || bad "--stamp reverse order: rc=$rc err=[$err]"
rm "$roles/stamp-r.md"
err=$("$CR" --stamp status="x" --file "$roles/absent-stamp.md" 2>&1); rc=$?
[ $rc = 1 ] && grep -q 'drop status=, or drop --stamp' <<< "$err" \
  && ok "--stamp + status= is refused before the file is resolved" || bad "--stamp conflict ordering: rc=$rc err=[$err]"
# --holds combines atomically with --stamp in one write.
printf -- '---\nrole: "Stamp holds"\nsyg_role: true\nstatus: "old"\n---\n\n## Next\n- the live task\n' > "$roles/stamp-h.md"
out=$("$CR" --stamp --holds "held thing" --file "$roles/stamp-h.md"); rc=$?
[ $rc = 0 ] && grep -qx 'status: "the live task"' "$roles/stamp-h.md" && grep -qx 'holds: "held thing"' "$roles/stamp-h.md" \
  && ok "--stamp --holds writes status and holds in one pass" || bad "--stamp --holds: rc=$rc out=$out $(cat "$roles/stamp-h.md")"
rm "$roles/stamp-h.md"
# --stamp --next: derivation reads the on-disk Next (the bullet as it stands on disk), and the
# --next edit still applies in the same write.
printf -- '---\nrole: "Stamp nx"\nsyg_role: true\n---\n\n## Next\n- the live task\n' > "$roles/stamp-nx.md"
out=$("$CR" --stamp --next "newer task" --file "$roles/stamp-nx.md"); rc=$?
grep -qx 'status: "the live task"' "$roles/stamp-nx.md" && grep -q -- '- newer task' "$roles/stamp-nx.md" \
  && ok "--stamp --next stamps the on-disk bullet and still appends the new one" \
  || bad "--stamp --next: rc=$rc out=$out $(cat "$roles/stamp-nx.md")"
rm "$roles/stamp-nx.md"
# A truncating stamp still reports the true rendered size: the size line's N equals --size's N
# (the truncation block must not clobber the module-global preamble `head` the accounting reads;
# no due markers on the bullet, so the two measures agree exactly).
printf -- '---\nrole: "Stamp size"\nsyg_role: true\n---\n\n## Next\n- %s\n' "$(printf 'word %.0s' $(seq 30))tail" > "$roles/stamp-size.md"
n_stamp=$(out=$("$CR" --stamp --file "$roles/stamp-size.md"); sed -E 's/^[^:]*: ([0-9]+)\/10000.*/\1/' <<< "$out")
n_size=$("$CR" --size --file "$roles/stamp-size.md" | sed -E 's/^[^:]*: ([0-9]+)\/10000.*/\1/')
[ -n "$n_stamp" ] && [ "$n_stamp" = "$n_size" ] \
  && ok "--stamp with a >120-char bullet reports the same size as --size (no head clobber)" \
  || bad "--stamp size accounting: stamp=[$n_stamp] size=[$n_size]"
rm "$roles/stamp-size.md"
# An unclosed fence above ## Next is refused by name, not as a missing bullet.
printf -- '---\nrole: "Stamp fence"\nsyg_role: true\n---\n\n## Charter\n```\nunclosed\n\n## Next\n- the live task\n' > "$roles/stamp-fence.md"
err=$("$CR" --stamp --file "$roles/stamp-fence.md" 2>&1); rc=$?
[ $rc = 1 ] && grep -q 'unclosed code fence' <<< "$err" \
  && ok "--stamp names an unclosed fence instead of a missing bullet" || bad "--stamp fence: rc=$rc err=[$err]"
rm "$roles/stamp-fence.md"
# The --set usage line documents --holds TEXT as the flag shorthand for holds=.
out=$("$CR" --help) && grep -qF '[holds="…"|--holds TEXT]' <<< "$out" \
  && ok "--set usage documents --holds TEXT alongside holds=" || bad "--set usage --holds missing"
# The --stamp usage documents the (added …) strip and the first-line-only derivation.
grep -qF 'a trailing "(added' <<< "$out" && grep -qF 'wrapped continuation lines are not' <<< "$out" \
  && grep -qF 'filler bullets such as `- none` are' <<< "$out" \
  && ok "--stamp usage documents the added-tag strip, first-line-only derivation and skipped bullets" \
  || bad "--stamp usage notes missing"
# The rendered preamble (hook output) leads the checkpoint bullet with --stamp and keeps --set
# status= as the named fallback, and it stays generic: the owner's periodic-backup wiring lives in
# SYG_ROLE_PREAMBLE_FILE, never as a claim in the default every adopter gets.
out=$(echo '{"source":"startup","cwd":"'"$home"'/Projects/alpha"}' | "$CR")
grep -qF 'claude-role --stamp (status is derived from your first `## Next` bullet' <<< "$out" \
  && ok "hook preamble leads the checkpoint bullet with claude-role --stamp" || bad "preamble --stamp: $(grep -F 'At each checkpoint' <<< "$out")"
grep -qF 'claude-role --set status="…" holds="…" is for a status that is not a Next item' <<< "$out" \
  && ok "hook preamble keeps --set status= as the non-Next fallback" || bad "preamble --set fallback missing"
grep -qF 'Never commit role-file stamps yourself' <<< "$out" \
  && bad "default preamble claims machine backup wiring (adopters have no such backup)" \
  || ok "default preamble stays generic (no backup-commit sentence)"
grep -qF 'only what a fresh session needs to resume' <<< "$out" \
  && ok "preamble carries the handoff discipline bullet" || bad "preamble handoff-discipline bullet missing"
# A fenced line that looks like a bullet is not a Next bullet; the real bullet after the fence is.
printf -- '---\nrole: "Stamp fence2"\nsyg_role: true\n---\n\n## Next\n```sh\n- fenced example\n```\n\n- the real live task\n' > "$roles/stamp-f2.md"
"$CR" --stamp --file "$roles/stamp-f2.md" >/dev/null
grep -qx 'status: "the real live task"' "$roles/stamp-f2.md" \
  && ok "--stamp skips a fenced bullet-lookalike and takes the bullet after the fence" \
  || bad "--stamp fenced: $(grep '^status:' "$roles/stamp-f2.md")"
rm "$roles/stamp-f2.md"
# A trailing (added YYYY-MM-DD) tag is bookkeeping, dropped from the derived status; (due …) stays.
printf -- '---\nrole: "Stamp added"\nsyg_role: true\n---\n\n## Next\n- write the spec (added 2026-12-01)\n' > "$roles/stamp-add.md"
"$CR" --stamp --file "$roles/stamp-add.md" >/dev/null
grep -qx 'status: "write the spec"' "$roles/stamp-add.md" \
  && ok "--stamp drops a trailing (added …) tag from the derived status" \
  || bad "--stamp added-tag: $(grep '^status:' "$roles/stamp-add.md")"
rm "$roles/stamp-add.md"
printf -- '---\nrole: "Stamp adddue"\nsyg_role: true\n---\n\n## Next\n- review the draft (due 2026-12-05) (added 2026-12-01)\n' > "$roles/stamp-ad.md"
"$CR" --stamp --file "$roles/stamp-ad.md" >/dev/null
grep -qx 'status: "review the draft (due 2026-12-05)"' "$roles/stamp-ad.md" \
  && ok "--stamp keeps (due …) while dropping the (added …) tag" \
  || bad "--stamp add+due: $(grep '^status:' "$roles/stamp-ad.md")"
rm "$roles/stamp-ad.md"
# Duplicate write flags refuse with the file untouched (--stamp twice, --holds twice).
printf -- '---\nrole: "Stamp dup"\nsyg_role: true\n---\n\n## Next\n- the live task\n' > "$roles/stamp-dup.md"
before_dup=$(cat "$roles/stamp-dup.md")
err=$("$CR" --stamp --stamp --file "$roles/stamp-dup.md" 2>&1); rc=$?
[ $rc = 2 ] && grep -q -- '--stamp given more than once' <<< "$err" && [ "$(cat "$roles/stamp-dup.md")" = "$before_dup" ] \
  && ok "--stamp given twice refuses (exit 2, file unchanged)" || bad "--stamp dup: rc=$rc err=[$err]"
err=$("$CR" --stamp --holds a --holds b --file "$roles/stamp-dup.md" 2>&1); rc=$?
[ $rc = 2 ] && grep -q -- '--holds given more than once' <<< "$err" && [ "$(cat "$roles/stamp-dup.md")" = "$before_dup" ] \
  && ok "--holds given twice refuses (exit 2, file unchanged)" || bad "--holds dup: rc=$rc err=[$err]"
err=$("$CR" --stamp --holds 2>&1); rc=$?
[ $rc = 2 ] && grep -q -- '--holds needs TEXT' <<< "$err" \
  && ok "--holds without TEXT refuses (exit 2)" || bad "--holds no-operand: rc=$rc err=[$err]"
rm "$roles/stamp-dup.md"
# --holds TEXT and holds= on one call set the same field: contradiction, refused (exit 1), file untouched.
printf -- '---\nrole: "Stamp clash"\nsyg_role: true\nholds: "old"\n---\n\n## Next\n- the live task\n' > "$roles/stamp-clash.md"
before_clash=$(cat "$roles/stamp-clash.md")
err=$("$CR" --stamp holds="x" --holds "y" --file "$roles/stamp-clash.md" 2>&1); rc=$?
[ $rc = 1 ] && grep -q 'set the same field' <<< "$err" && [ "$(cat "$roles/stamp-clash.md")" = "$before_clash" ] \
  && ok "--holds TEXT + holds= refuse as one field twice (exit 1, file unchanged)" \
  || bad "--holds clash: rc=$rc err=[$err] file=$(cat "$roles/stamp-clash.md")"
rm "$roles/stamp-clash.md"
# --set --holds TEXT without --stamp is the documented combination: holds set, exit 0.
printf -- '---\nrole: "Stamp seth"\nsyg_role: true\n---\n\n## Charter\nbit\n' > "$roles/stamp-seth.md"
out=$("$CR" --set --holds "the holds text" --file "$roles/stamp-seth.md"); rc=$?
[ $rc = 0 ] && grep -qx 'holds: "the holds text"' "$roles/stamp-seth.md" \
  && ok "--set --holds TEXT (no --stamp) writes holds alone" || bad "--set --holds: rc=$rc out=$out $(cat "$roles/stamp-seth.md")"
rm "$roles/stamp-seth.md"

# 14. Positive frontmatter marker (`syg_role: true`) on write paths and `--migrate`:
# --create stamping (top-level and nested, stray/wrong-value normalization, over-cap malformed
# normalization, non-role untouched, --set refusal, already-marked no-op), --migrate dry-run/real/
# idempotency/CRLF/no-trailing-nl/over-cap/skips/errors/single-file/flags, read-verb shape, --help.
mtime_ns() {
    python3 -c 'import os, sys; print(os.stat(sys.argv[1]).st_mtime_ns)' "$1"
}

# 14.1 Every write verb, given --create, stamps top-level bare `syg_role: true` on an unmarked role file.
for verb in set stamp handoff need need-done note next; do
    f="$roles/mark-$verb.md"
    printf -- '---\nrole: "Mark %s"\nstatus: "old"\n---\n\n## Handoff\n- start\n\n## Next\n- live task\n\n## Needs Owner\n- open item (added 2026-10-01)\n' "$verb" > "$f"
    case "$verb" in
        set)       "$CR" --create --set status="new" --file "$f" >/dev/null ;;
        stamp)     "$CR" --create --stamp --file "$f" >/dev/null ;;
        handoff)   printf '## Handoff\n- swapped\n' > "$home/mark-h.md"; "$CR" --create --set --handoff "$home/mark-h.md" --file "$f" >/dev/null ;;
        need)      "$CR" --create --need "fresh ask" --file "$f" >/dev/null ;;
        need-done) "$CR" --create --need-done "open item" --file "$f" >/dev/null ;;
        note)      "$CR" --create --note "quick note" --file "$f" >/dev/null ;;
        next)      "$CR" --create --next "follow-up" --file "$f" >/dev/null ;;
    esac
    rc=$?
    [ $rc = 0 ] && grep -qx 'syg_role: true' "$f" && [ "$(grep -c '^syg_role:' "$f")" = 1 ] \
      && ok "write path --create --$verb stamps bare top-level syg_role: true" \
      || bad "write path --$verb marker: rc=$rc $(sed -n '1,12p' "$f")"
    rm -f "$f"
done
rm -f "$home/mark-h.md"

# 14.2 Nested metadata: indent, stray duplicate drop, and wrong-value normalization.
printf -- '---\nmetadata:\n  role: "Nested Mark"\n  status: "idle"\n---\n\n## Charter\nc\n' > "$roles/mark-nest.md"
"$CR" --create --set status="active" --file "$roles/mark-nest.md" >/dev/null; rc=$?
[ $rc = 0 ] && grep -qx '  syg_role: true' "$roles/mark-nest.md" && ! grep -q '^syg_role:' "$roles/mark-nest.md" \
  && ok "write path stamps syg_role: true at nested role: indent" \
  || bad "nested marker: rc=$rc $(cat "$roles/mark-nest.md")"
rm -f "$roles/mark-nest.md"

printf -- '---\nmetadata:\n  role: "Sibling Set"\n  status: "idle"\ntags:\n  - a\n---\n\n## Charter\nc\n' > "$roles/mark-sib.md"
"$CR" --create --set status="active" --file "$roles/mark-sib.md" >/dev/null; rc=$?
sib_ln_role=$(awk '/^  role: "Sibling Set"$/{print NR; exit}' "$roles/mark-sib.md")
sib_ln_mark=$(awk '/^  syg_role: true$/{print NR; exit}' "$roles/mark-sib.md")
sib_ln_tags=$(awk '/^tags:$/{print NR; exit}' "$roles/mark-sib.md")
[ $rc = 0 ] && [ -n "$sib_ln_role" ] && [ -n "$sib_ln_mark" ] && [ -n "$sib_ln_tags" ] \
  && [ "$sib_ln_mark" -eq $((sib_ln_role + 1)) ] && [ "$sib_ln_mark" -lt "$sib_ln_tags" ] \
  && ok "write path inserts nested syg_role: true immediately after role: and before sibling tags:" \
  || bad "nested sibling --set: rc=$rc role=$sib_ln_role mark=$sib_ln_mark tags=$sib_ln_tags $(cat "$roles/mark-sib.md")"
rm -f "$roles/mark-sib.md"

printf -- '---\nsyg_role: false\nmetadata:\n  role: "Stray Mark"\n  status: "idle"\n  syg_role: "true"\n---\n\n## Charter\nc\n' > "$roles/mark-stray.md"
"$CR" --create --set status="clean" --file "$roles/mark-stray.md" >/dev/null; rc=$?
[ $rc = 0 ] && [ "$(grep -c 'syg_role:' "$roles/mark-stray.md")" = 1 ] \
  && grep -qx '  syg_role: true' "$roles/mark-stray.md" \
  && ok "write path drops stray syg_role: duplicate and normalizes wrong value to bare true" \
  || bad "stray/wrong marker: rc=$rc $(cat "$roles/mark-stray.md")"
rm -f "$roles/mark-stray.md"

# Over-cap file with malformed short `syg_role: 1`: non-growing write normalizes to `syg_role: true` without cap refusal.
now_m=$(date '+%F %H:%M')
python3 - "$roles/mark-over.md" "$now_m" <<'PY'
import sys
path, st = sys.argv[1:3]
open(path, "w").write(
    f'---\nrole: "Over Mark"\nstatus: "busy"\nholds: "h"\nupdated: {st}\nsyg_role: 1\n---\n\n'
    f'## Charter\n{"c" * 500}\n\n## Handoff\n{"h" * 6300}\n\n## Next\n{"n" * 2200}\n'
)
PY
out=$("$CR" --create --set holds="h" --file "$roles/mark-over.md" 2>&1); rc=$?
[ $rc = 0 ] && grep -qx 'syg_role: true' "$roles/mark-over.md" && ! grep -qx 'syg_role: 1' "$roles/mark-over.md" \
  && ok "over-cap file with malformed syg_role: 1 normalizes to syg_role: true without cap refusal" \
  || bad "over-cap malformed syg_role: rc=$rc out=$out"
rm -f "$roles/mark-over.md"

# 14.3 A write to a file not marked `syg_role: true` is refused, bytes unchanged; --create marks a file
# that has a role: value and is refused for one that has none.
mk_unmarked() {   # mk_unmarked KIND FILE
    case "$1" in
        absent)  printf -- '---\nrole: "Notes"\nstatus: "draft"\n---\n\n## Handoff\n- seed\n' > "$2" ;;
        false)   printf -- '---\nrole: "Notes"\nsyg_role: false\n---\n\n## Handoff\n- seed\n' > "$2" ;;
        quoted)  printf -- '---\nrole: "Notes"\nsyg_role: "true"\n---\n\n## Handoff\n- seed\n' > "$2" ;;
        norole)  printf -- '---\ntitle: "Just notes"\nstatus: "draft"\n---\n\n## Handoff\n- seed\n' > "$2" ;;
        emptyr)  printf -- '---\nrole: ""\nstatus: "draft"\n---\n\n## Handoff\n- seed\n' > "$2" ;;
    esac
}
uf="$roles/unmarked.md"
for kind in absent false quoted norole emptyr; do
    for verb in set note; do
        mk_unmarked "$kind" "$uf"; cp "$uf" "$home/unmarked.before"
        if [ "$verb" = set ]; then args=(--set status=x); else args=(--note hi); fi
        err=$("$CR" "${args[@]}" --file "$uf" 2>&1 >/dev/null); rc=$?
        [ $rc = 1 ] && cmp -s "$uf" "$home/unmarked.before" \
          && grep -qF "claude-role: refused, nothing written: $uf is not marked as a role file" <<< "$err" \
          && grep -qF -- '--create' <<< "$err" && grep -qF -- '--migrate --file' <<< "$err" \
          && ok "unmarked ($kind) --$verb is refused, bytes unchanged, both fixes named" \
          || bad "unmarked $kind --$verb: rc=$rc err=[$err] $(cat "$uf")"
    done
done
for kind in absent false quoted; do
    mk_unmarked "$kind" "$uf"
    "$CR" --set status=x --create --file "$uf" >/dev/null; rc=$?
    [ $rc = 0 ] && [ "$(grep -c 'syg_role:' "$uf")" = 1 ] && grep -qx 'syg_role: true' "$uf" && grep -qx 'status: "x"' "$uf" \
      && ok "--create marks a file ($kind) and writes it" \
      || bad "--create $kind: rc=$rc $(cat "$uf")"
done
for kind in norole emptyr; do
    mk_unmarked "$kind" "$uf"; cp "$uf" "$home/unmarked.before"
    err=$("$CR" --create --set status=x --file "$uf" 2>&1 >/dev/null); rc=$?
    [ $rc = 1 ] && cmp -s "$uf" "$home/unmarked.before" && grep -qF 'its frontmatter has no role: value' <<< "$err" \
      && ok "--create without a role: value ($kind) is refused, bytes unchanged" \
      || bad "--create $kind: rc=$rc err=[$err] $(cat "$uf")"
done
mk_unmarked absent "$uf"
"$CR" --file "$uf" --create --note hi >/dev/null; rc=$?
[ $rc = 0 ] && grep -qx 'syg_role: true' "$uf" && ok "--file before --create is accepted" || bad "--file-first --create: rc=$rc $(cat "$uf")"
rm -f "$uf" "$home/unmarked.before"

# 14.4 --set refuses syg_role=... with exit 2 and leaves the file untouched.
printf -- '---\nrole: "Guard Mark"\nstatus: "ok"\nsyg_role: true\n---\n' > "$roles/mark-guard.md"
before_mg=$(cat "$roles/mark-guard.md")
for bad_kv in syg_role=false syg_role=true; do
    err=$("$CR" --set "$bad_kv" --file "$roles/mark-guard.md" 2>&1); rc=$?
    [ $rc = 2 ] && [ "$(cat "$roles/mark-guard.md")" = "$before_mg" ] \
      && ok "--set refuses $bad_kv with exit 2, file untouched" \
      || bad "--set $bad_kv: rc=$rc err=$err"
done
# Already-marked file receiving a no-op write preserves bytes AND mtime.
touch -d '2026-01-02 03:04:05' "$roles/mark-guard.md"
mt_before=$(mtime_ns "$roles/mark-guard.md")
"$CR" --set week-exempt=false --file "$roles/mark-guard.md" >/dev/null; rc=$?
mt_after=$(mtime_ns "$roles/mark-guard.md")
[ $rc = 0 ] && [ "$(cat "$roles/mark-guard.md")" = "$before_mg" ] && [ "$mt_before" = "$mt_after" ] \
  && ok "already-marked role file on no-op write stays byte-identical and preserves mtime" \
  || bad "no-op marked write: rc=$rc mt=$mt_before->$mt_after"
rm -f "$roles/mark-guard.md"

# 14.5 --migrate: dry-run, real run, CRLF, no-trailing-nl, timestamps/body untouched, over-cap,
# skips dated archives and non-role .md, normalizes wrong/stray syg_role, idempotency + mtime.
mdir="$home/migrate-dir"
mkdir -p "$mdir"
printf -- '---\nrole: "Top Role"\nstatus: "ok"\nupdated: 2026-01-01 00:00\nstatus_at: 2026-01-01 00:00\n---\n\n## Charter\nkeep top\n' > "$mdir/a-top.md"
printf -- '---\nname: ""\nmetadata:\n  role: "Nest Role"\n  status: "ok"\n  updated: 2026-01-02 00:00\n---\n\n## Charter\nkeep nest\n' > "$mdir/b-nest.md"
printf -- '---\r\nrole: "Crlf Role"\r\nstatus: "ok"\r\n---\r\n\r\n## Charter\r\nkeep crlf\r\n' > "$mdir/c-crlf.md"
printf -- '---\nrole: "NoNl Role"\nstatus: "ok"\n---\n\n## Charter\nno trailing newline' > "$mdir/d-nonl.md"
printf -- '---\nsyg_role: false\nmetadata:\n  role: "Wrong Role"\n  syg_role: "true"\n---\n\n## Charter\nkeep wrong\n' > "$mdir/e-wrong.md"
printf -- '---\nrole: "Done Role"\nstatus: "ok"\nsyg_role: true\n---\n\n## Charter\nalready marked\n' > "$mdir/f-already.md"
python3 - "$mdir/g-overcap.md" <<'PY'
import sys
open(sys.argv[1], "w").write(
    '---\nrole: "Overcap Role"\nstatus: "busy"\nupdated: 2026-01-03 00:00\n---\n\n'
    f'## Handoff\n- **2020-01-01 09:00:** ancient note stays verbatim {"z" * 10500}\n'
)
PY
printf -- '---\nrole: "Archive Copy"\nstatus: "old"\n---\n' > "$mdir/old-handoff-archive-2026-05-01.md"
printf '# Directory README\nnot a role file\n' > "$mdir/README.md"
printf -- '---\nrole: "Unclosed FM"\n' > "$mdir/unclosed.md"
printf -- '---\ntitle: "Companion doc"\n---\n' > "$mdir/companion.md"
printf -- '---\nrole: ""\n---\n' > "$mdir/empty-role.md"
printf -- '---\nrole: ""   \n---\n' > "$mdir/empty-role-trail.md"
printf -- '---\nrole: "NoSpace Role"\nsyg_role:true\n---\n' > "$mdir/h-nospace.md"
printf -- '---\nmetadata:\n  role: "Sibling Role"\n  status: "ok"\ntags:\n  - a\n---\n\n## Charter\nkeep sib\n' > "$mdir/i-sibling.md"

for mf in "$mdir"/*.md; do touch -d '2026-02-03 04:05:06' "$mf"; done
dry_snap=$(python3 - "$mdir" <<'PY'
import hashlib, os, sys
d = sys.argv[1]
for n in sorted(os.listdir(d)):
    p = os.path.join(d, n)
    print(n, os.stat(p).st_mtime_ns, hashlib.sha256(open(p, "rb").read()).hexdigest())
PY
)

dry_out=$(SYG_ROLE_DIR="$mdir" "$CR" --migrate --dry-run 2>"$home/mig-dry.err"); rc=$?
dry_snap2=$(python3 - "$mdir" <<'PY'
import hashlib, os, sys
d = sys.argv[1]
for n in sorted(os.listdir(d)):
    p = os.path.join(d, n)
    print(n, os.stat(p).st_mtime_ns, hashlib.sha256(open(p, "rb").read()).hexdigest())
PY
)
[ $rc = 0 ] && [ ! -s "$home/mig-dry.err" ] && [ "$dry_snap" = "$dry_snap2" ] \
  && grep -qx 'would stamp: a-top.md' <<< "$dry_out" \
  && grep -qx 'would stamp: g-overcap.md' <<< "$dry_out" \
  && grep -qx 'would stamp: h-nospace.md' <<< "$dry_out" \
  && grep -qx 'would stamp: i-sibling.md' <<< "$dry_out" \
  && ! grep -q 'f-already.md' <<< "$dry_out" \
  && ! grep -q 'old-handoff-archive-2026-05-01.md' <<< "$dry_out" \
  && ! grep -q 'empty-role-trail.md' <<< "$dry_out" \
  && grep -qx 'claude-role --migrate (dry-run): would stamp 8, already marked 1, skipped 6' <<< "$dry_out" \
  && ok "--migrate --dry-run prints plan/summary and writes nothing (bytes and mtimes unchanged)" \
  || bad "--migrate --dry-run: rc=$rc err=$(cat "$home/mig-dry.err") out=[$dry_out]"

mt_already_before=$(mtime_ns "$mdir/f-already.md")
mig_out=$(SYG_ROLE_DIR="$mdir" "$CR" --migrate 2>"$home/mig-real.err"); rc=$?
mt_already_after=$(mtime_ns "$mdir/f-already.md")
[ $rc = 0 ] && [ ! -s "$home/mig-real.err" ] \
  && grep -qx 'stamped: a-top.md' <<< "$mig_out" \
  && grep -qx 'stamped: b-nest.md' <<< "$mig_out" \
  && grep -qx 'stamped: c-crlf.md' <<< "$mig_out" \
  && grep -qx 'stamped: d-nonl.md' <<< "$mig_out" \
  && grep -qx 'stamped: e-wrong.md' <<< "$mig_out" \
  && grep -qx 'stamped: g-overcap.md' <<< "$mig_out" \
  && grep -qx 'stamped: h-nospace.md' <<< "$mig_out" \
  && grep -qx 'stamped: i-sibling.md' <<< "$mig_out" \
  && grep -qx 'claude-role --migrate: stamped 8, already marked 1, skipped 6' <<< "$mig_out" \
  && [ "$mt_already_before" = "$mt_already_after" ] \
  && ok "--migrate stamps 8, keeps 1 already-marked untouched (mtime preserved), skips 6" \
  || bad "--migrate real: rc=$rc err=$(cat "$home/mig-real.err") out=[$mig_out]"

mig_sib_role=$(awk '/^  role: "Sibling Role"$/{print NR; exit}' "$mdir/i-sibling.md")
mig_sib_mark=$(awk '/^  syg_role: true$/{print NR; exit}' "$mdir/i-sibling.md")
mig_sib_tags=$(awk '/^tags:$/{print NR; exit}' "$mdir/i-sibling.md")
grep -qx 'syg_role: true' "$mdir/a-top.md" \
  && grep -qx 'updated: 2026-01-01 00:00' "$mdir/a-top.md" \
  && grep -qx 'status_at: 2026-01-01 00:00' "$mdir/a-top.md" \
  && grep -qx 'keep top' "$mdir/a-top.md" \
  && grep -qx '  syg_role: true' "$mdir/b-nest.md" \
  && grep -qx '  updated: 2026-01-02 00:00' "$mdir/b-nest.md" \
  && [ "$(grep -c 'syg_role:' "$mdir/e-wrong.md")" = 1 ] \
  && grep -qx '  syg_role: true' "$mdir/e-wrong.md" \
  && grep -qx 'syg_role: true' "$mdir/h-nospace.md" \
  && ! grep -qx 'syg_role:true' "$mdir/h-nospace.md" \
  && [ -n "$mig_sib_role" ] && [ -n "$mig_sib_mark" ] && [ -n "$mig_sib_tags" ] \
  && [ "$mig_sib_mark" -eq $((mig_sib_role + 1)) ] && [ "$mig_sib_mark" -lt "$mig_sib_tags" ] \
  && ok "--migrate writes exact indent after role: (before sibling tags:), normalizes strays/spacing, preserves timestamps/body" \
  || bad "--migrate file checks failed"

python3 - "$mdir/c-crlf.md" "$mdir/d-nonl.md" <<'PY'
import sys
crlf = open(sys.argv[1], "rb").read()
assert crlf == b'---\r\nrole: "Crlf Role"\r\nsyg_role: true\r\nstatus: "ok"\r\n---\r\n\r\n## Charter\r\nkeep crlf\r\n', repr(crlf)
nonl = open(sys.argv[2], "rb").read()
assert nonl == b'---\nrole: "NoNl Role"\nsyg_role: true\nstatus: "ok"\n---\n\n## Charter\nno trailing newline', repr(nonl)
PY
[ $? = 0 ] && ok "--migrate preserves CRLF endings and missing trailing newline verbatim" \
  || bad "--migrate CRLF / no-trailing-newline check failed"

grep -qx 'syg_role: true' "$mdir/g-overcap.md" \
  && grep -qx 'updated: 2026-01-03 00:00' "$mdir/g-overcap.md" \
  && grep -q 'ancient note stays verbatim' "$mdir/g-overcap.md" \
  && [ ! -d "$mdir/archive" ] \
  && ok "--migrate stamps over-cap role file without cap refusal or auto-archiving" \
  || bad "--migrate over-cap failed"

! grep -q 'syg_role' "$mdir/old-handoff-archive-2026-05-01.md" \
  && ! grep -q 'syg_role' "$mdir/README.md" \
  && ! grep -q 'syg_role' "$mdir/unclosed.md" \
  && ! grep -q 'syg_role' "$mdir/companion.md" \
  && ! grep -q 'syg_role' "$mdir/empty-role.md" \
  && ! grep -q 'syg_role' "$mdir/empty-role-trail.md" \
  && ok "--migrate leaves dated archives and non-role .md files (including quoted-empty with trailing spaces) untouched" \
  || bad "--migrate touched skipped file"

# Second run is idempotent: zero stamped, bytes and mtimes unchanged for every file.
for mf in "$mdir"/*.md; do touch -d '2026-03-04 05:06:07' "$mf"; done
idem_before=$(python3 - "$mdir" <<'PY'
import hashlib, os, sys
d = sys.argv[1]
for n in sorted(os.listdir(d)):
    p = os.path.join(d, n)
    print(n, os.stat(p).st_mtime_ns, hashlib.sha256(open(p, "rb").read()).hexdigest())
PY
)
idem_out=$(SYG_ROLE_DIR="$mdir" "$CR" --migrate 2>"$home/mig-idem.err"); rc=$?
idem_after=$(python3 - "$mdir" <<'PY'
import hashlib, os, sys
d = sys.argv[1]
for n in sorted(os.listdir(d)):
    p = os.path.join(d, n)
    print(n, os.stat(p).st_mtime_ns, hashlib.sha256(open(p, "rb").read()).hexdigest())
PY
)
[ $rc = 0 ] && [ ! -s "$home/mig-idem.err" ] \
  && [ "$idem_out" = "claude-role --migrate: stamped 0, already marked 9, skipped 6" ] \
  && [ "$idem_before" = "$idem_after" ] \
  && ok "--migrate second run is idempotent (0 stamped, all bytes and mtimes unchanged)" \
  || bad "--migrate idempotent: rc=$rc err=$(cat "$home/mig-idem.err") out=[$idem_out]"

# 14.6 Directory mode errors: symlink, non-UTF-8, and subdir.md warn on stderr + exit 1 while migrating valid peers.
edir="$home/migrate-err-dir"
mkdir -p "$edir" "$edir/subdir.md"
printf -- '---\nrole: "Peer Role"\n---\n' > "$edir/peer.md"
printf -- '---\nrole: "Target Role"\n---\n' > "$home/sym-target.md"
ln -s "$home/sym-target.md" "$edir/link.md"
printf -- '---\nrole: "Bad Bytes"\n---\n\ncaf\351\n' > "$edir/badbytes.md"
e_out=$(SYG_ROLE_DIR="$edir" "$CR" --migrate 2>"$home/mig-e.err"); rc=$?
[ $rc = 1 ] \
  && grep -q "claude-role --migrate: skipping $edir/link.md: symlink" "$home/mig-e.err" \
  && grep -q "claude-role --migrate: skipping $edir/subdir.md: not a regular file" "$home/mig-e.err" \
  && grep -q "claude-role --migrate: skipping $edir/badbytes.md:" "$home/mig-e.err" \
  && grep -qx 'stamped: peer.md' <<< "$e_out" \
  && grep -qx 'syg_role: true' "$edir/peer.md" \
  && ! grep -q 'syg_role' "$home/sym-target.md" \
  && ok "--migrate dir errors: warns + exits 1 on symlink/subdir/non-UTF-8 while stamping valid peers" \
  || bad "--migrate dir errors: rc=$rc out=[$e_out] err=[$(cat "$home/mig-e.err")]"

# Missing $SYG_ROLE_DIR in directory mode exits 1 with standard message.
no_dir="$home/does-not-exist-roles"
nd_err=$(SYG_ROLE_DIR="$no_dir" "$CR" --migrate 2>&1 >/dev/null); rc=$?
[ $rc = 1 ] && [ "$nd_err" = "claude-role: no role dir at $no_dir (set SYG_ROLE_DIR)" ] \
  && ok "--migrate exits 1 with missing-dir message when SYG_ROLE_DIR is absent" \
  || bad "--migrate missing dir: rc=$rc err=[$nd_err]"

# 14.7 --migrate --file F standalone mode (does NOT require SYG_ROLE_DIR to exist) and refusals.
solo="$home/solo-role.md"
printf -- '---\nrole: "Solo Role"\nstatus: "idle"\n---\n' > "$solo"
chmod 0600 "$solo"
s_dry=$(SYG_ROLE_DIR="$no_dir" "$CR" --migrate --dry-run --file "$solo" 2>"$home/mig-sd.err"); rc=$?
[ $rc = 0 ] && [ ! -s "$home/mig-sd.err" ] && ! grep -q 'syg_role' "$solo" \
  && grep -qx 'would stamp: solo-role.md' <<< "$s_dry" \
  && grep -qx 'claude-role --migrate (dry-run): would stamp 1, already marked 0, skipped 0' <<< "$s_dry" \
  && ok "--migrate --dry-run --file works without SYG_ROLE_DIR and writes nothing" \
  || bad "--migrate --dry-run --file: rc=$rc err=$(cat "$home/mig-sd.err") out=[$s_dry]"

s_out=$(SYG_ROLE_DIR="$no_dir" "$CR" --migrate --file "$solo" 2>"$home/mig-s.err"); rc=$?
solo_mode=$(stat -c '%a' "$solo")
[ $rc = 0 ] && [ ! -s "$home/mig-s.err" ] && grep -qx 'syg_role: true' "$solo" \
  && [ "$solo_mode" = "600" ] \
  && grep -qx 'stamped: solo-role.md' <<< "$s_out" \
  && grep -qx 'claude-role --migrate: stamped 1, already marked 0, skipped 0' <<< "$s_out" \
  && ok "--migrate --file stamps standalone role file without SYG_ROLE_DIR and preserves mode 0600" \
  || bad "--migrate --file: rc=$rc mode=$solo_mode err=$(cat "$home/mig-s.err") out=[$s_out]"

touch -d '2026-04-05 06:07:08' "$solo"
mt_solo_b=$(mtime_ns "$solo")
s2_out=$(SYG_ROLE_DIR="$no_dir" "$CR" --migrate --file "$solo" 2>"$home/mig-s2.err"); rc=$?
mt_solo_a=$(mtime_ns "$solo")
[ $rc = 0 ] && [ ! -s "$home/mig-s2.err" ] && [ "$mt_solo_b" = "$mt_solo_a" ] \
  && [ "$s2_out" = "claude-role --migrate: stamped 0, already marked 1, skipped 0" ] \
  && ok "--migrate --file second run is idempotent and preserves mtime" \
  || bad "--migrate --file idempotent: rc=$rc out=[$s2_out]"

# --migrate --file refusals (exit 1).
ref_sym=$(SYG_ROLE_DIR="$no_dir" "$CR" --migrate --file "$edir/link.md" 2>&1); rc=$?
[ $rc = 1 ] && grep -qF "is a symlink; pass the target file instead" <<< "$ref_sym" \
  && ok "--migrate --file refuses symlink with exit 1" || bad "--migrate --file symlink: rc=$rc $ref_sym"

ref_miss=$(SYG_ROLE_DIR="$no_dir" "$CR" --migrate --file "$home/no-such-role.md" 2>&1); rc=$?
[ $rc = 1 ] && grep -qF "no role file at $home/no-such-role.md" <<< "$ref_miss" \
  && ok "--migrate --file refuses missing file with exit 1" || bad "--migrate --file missing: rc=$rc $ref_miss"

ref_arch=$(SYG_ROLE_DIR="$no_dir" "$CR" --migrate --file "$mdir/old-handoff-archive-2026-05-01.md" 2>&1); rc=$?
[ $rc = 1 ] && grep -qF "is a dated archive copy, not a role file" <<< "$ref_arch" \
  && ok "--migrate --file refuses dated archive filename with exit 1" || bad "--migrate --file archive: rc=$rc $ref_arch"

ref_utf=$(SYG_ROLE_DIR="$no_dir" "$CR" --migrate --file "$edir/badbytes.md" 2>&1); rc=$?
[ $rc = 1 ] && grep -qi 'UTF-8' <<< "$ref_utf" \
  && ok "--migrate --file refuses non-UTF-8 file with exit 1" || bad "--migrate --file non-UTF-8: rc=$rc $ref_utf"

for nr_f in "$mdir/README.md" "$mdir/unclosed.md" "$mdir/companion.md" "$mdir/empty-role.md" "$mdir/empty-role-trail.md"; do
    ref_nr=$(SYG_ROLE_DIR="$no_dir" "$CR" --migrate --file "$nr_f" 2>&1); rc=$?
    [ $rc = 1 ] && grep -qF "is not a role file (missing closed frontmatter or role: field)" <<< "$ref_nr" \
      && ok "--migrate --file refuses non-role $(basename "$nr_f") with exit 1" \
      || bad "--migrate --file non-role $(basename "$nr_f"): rc=$rc $ref_nr"
done

# 14.8 Bad/duplicate --migrate flags exit 2.
for bad_case in \
    "dup dry-run|--migrate --dry-run --dry-run" \
    "dup file|--migrate --file $solo --file $solo" \
    "missing file arg|--migrate --file" \
    "unknown flag|--migrate --bogus"; do
    lbl=${bad_case%%|*}; args_str=${bad_case#*|}
    # shellcheck disable=SC2086  # intentional word splitting of fixed probe arg tuples
    "$CR" $args_str >/dev/null 2>&1; rc=$?
    [ $rc = 2 ] && ok "--migrate exits 2 on $lbl" || bad "--migrate $lbl: expected rc=2, got rc=$rc"
done
"$CR" --migrate --file "" >/dev/null 2>&1; rc=$?
[ $rc = 2 ] && ok "--migrate exits 2 on empty --file operand" || bad "--migrate empty --file: rc=$rc"

# 14.9 Read-verb shape unchanged (--json has no syg_role key; --list keeps 5-column TSV) and the
# marker gate (TASK-348): an unmarked file with a role is not listed, nor is a dated archive.
printf -- '---\nrole: "Unmarked Read"\nstatus: "ok"\n---\n' > "$mdir/z-unmarked.md"
j_has=$(SYG_ROLE_DIR="$mdir" "$CR" --json | jq -r '.roles[] | select(.file == "a-top.md") | has("syg_role")')
[ "$j_has" = "false" ] && ok "--json role object carries no syg_role key" || bad "--json syg_role: $j_has"
l_row=$(SYG_ROLE_DIR="$mdir" "$CR" --list | awk -F'\t' '$1 == "a-top" { print NF ":" $0 }')
[ "$l_row" = "$(printf '5:a-top\tTop Role\t\t\t')" ] \
  && ok "--list row for marked role keeps 5-column TSV shape" || bad "--list marked row: '$l_row'"
l_all=$(SYG_ROLE_DIR="$mdir" "$CR" --list)
! grep -q '^z-unmarked	' <<< "$l_all" && ! grep -q 'old-handoff-archive' <<< "$l_all" \
  && ok "--list omits an unmarked role file and a dated archive" \
  || bad "--list unmarked/archive check: $l_all"

# 14.10 --help documents --migrate.
help_m=$("$CR" --help)
grep -qF 'claude-role --migrate [--dry-run] [--file F]' <<< "$help_m" \
  && ok "--help documents --migrate [--dry-run] [--file F]" || bad "--help missing --migrate"

# 15. TASK-413: --need write-time validation, --lint format check, and bullet parser (ITEM_JQ_DEF) hardening.
t413="$home/task413"
mkdir -p "$t413"
cat > "$t413/valid.md" <<'EOF'
---
role: "Lint Valid"
syg_role: true
status: "ok"
---

## Needs Owner
- Approve rollout — unblocks release (due 2026-12-20) (added 2026-12-10)
- Confirm budget (added 2026-12-11)

```markdown
Not a bullet and no date inside a fenced example
- Undated fenced bullet
```

## In Person
- (none)
EOF

# 15.1 --need write-time validation: reject malformed/duplicate tags, empty descriptions, and line breaks without mutating file.
v_before=$(cat "$t413/valid.md")
check_need_refuse() {
    local label=$1; shift
    local err rc
    err=$("$CR" "$@" --file "$t413/valid.md" 2>&1 >/dev/null); rc=$?
    if [ "$rc" = 2 ] && [ -n "$err" ] && [ "$(cat "$t413/valid.md")" = "$v_before" ]; then
        ok "--need rejects $label (exit 2, file untouched)"
    else
        bad "--need $label: expected rc=2 & unchanged file, got rc=$rc err=$err"
    fi
}
check_need_refuse "duplicate (added ...) tags" --need "Ask (added 2026-10-01) (added 2026-10-02)"
check_need_refuse "duplicate (due ...) tags" --need "Ask (due 2026-11-01) (due 2026-11-02)"
check_need_refuse "inline (due ...) combined with --due" --need "Ask (due 2026-11-01)" --due 2026-11-05
check_need_refuse "short MM-DD (added 12-05) tag" --need "Ask (added 12-05)"
check_need_refuse "short (due 12-05) tag" --need "Ask (due 12-05)"
check_need_refuse "non-calendar (added 2026-02-29) tag" --need "Ask (added 2026-02-29)"
check_need_refuse "malformed (due 2026-1-3) tag" --need "Ask (due 2026-1-3)"
check_need_refuse "trailing text after (added YYYY-MM-DD)" --need "Ask (added 2026-10-01) extra note"
check_need_refuse "tag-only empty description" --need "(added 2026-10-01)"
check_need_refuse "placeholder text (none)" --need "(none)"
check_need_refuse "missing description before em-dash" --need "— unblocks deploy"
check_need_refuse "trailing em-dash with empty unblocks" --need "Do task —"
check_need_refuse "embedded Unicode line separator" --need "$(printf 'line1\342\200\250line2')"
# Non-date (due|added) text is accepted and named on stderr (one line per token); a real tag is silent.
# A parenthetical is a tag only when whitespace then a digit follows the word (TASK-415), so prose such
# as "(due diligence)" is accepted as description text with the note below.
check_need_note() {
    local label=$1 want=$2; shift 2
    [ "$1" = -- ] && shift
    local a prev="" rc got bullet=""
    for a in "$@"; do
        [ "$prev" = --need ] && bullet=$a
        prev=$a
    done
    cp "$t413/valid.md" "$t413/note.md"
    "$CR" "$@" --file "$t413/note.md" >/dev/null 2>"$t413/note.err"; rc=$?
    got=$(cat "$t413/note.err")
    if [ "$rc" = 0 ] && [ "$got" = "$want" ] && grep -qF -- "$bullet" "$t413/note.md" && ! cmp -s "$t413/valid.md" "$t413/note.md"; then
        ok "$label"
    else
        bad "$label: rc=$rc stderr=[$got]"
    fi
}
check_need_note "--need notes (due Friday) is read as text (exit 0)" \
    "claude-role --need: note: '(due Friday)' is read as text, not a due date (use --due YYYY-MM-DD)" \
    -- --need "Ask boss (due Friday)"
check_need_note "--need notes (due diligence) is read as text (exit 0)" \
    "claude-role --need: note: '(due diligence)' is read as text, not a due date (use --due YYYY-MM-DD)" \
    -- --need "Finish vendor review (due diligence) — unblocks contract"
check_need_note "--need notes (added context) is read as text (exit 0)" \
    "claude-role --need: note: '(added context)' is read as text, not an (added ...) tag (the tag is added automatically)" \
    -- --need "Read the brief (added context) — unblocks review"
check_need_note "--need prints no note for a real (due ...) tag" "" \
    -- --need "Ship it (due 2026-12-20)"
check_need_refuse "tab inside (due<TAB>2026-12-05) tag" --need "$(printf 'Ask (due\t2026-12-05)')"
check_need_refuse "double space in (due  2026-12-05) tag" --need "Ask (due  2026-12-05)"

# 15.2 --lint [--file F]: clean file passes; violating file reports each violation class with file:line and exits 1.
lint_ok=$("$CR" --lint --file "$t413/valid.md" 2>&1); rc=$?
[ "$rc" = 0 ] && grep -qF 'claude-role --lint: ok' <<< "$lint_ok" \
  && ok "--lint --file passes clean role file (with fenced example and filler)" \
  || bad "--lint clean: rc=$rc $lint_ok"

cat > "$t413/broken.md" <<'EOF'
---
role: "Lint Broken"
syg_role: true
status: "ok"
---

## Needs Owner
- Undated item — unblocks ship
- Short added item (added 12-05)
- Short due item (due 11-20) (added 2026-12-01)
Stray non-bullet prose line.
  - Indented sub-bullet
  Wrapped continuation line
- Trailing text item (added 2026-12-01) extra words
- Duplicate tag item (added 2026-12-01) (added 2026-12-02)
- Non-calendar item (added 2026-02-29)

## In Person
- Missing date in person
EOF

lint_bad=$("$CR" --lint --file "$t413/broken.md" 2>&1); rc=$?
[ "$rc" = 1 ] \
  && grep -qF "$t413/broken.md:8:" <<< "$lint_bad" \
  && grep -qF "$t413/broken.md:9:" <<< "$lint_bad" \
  && grep -qF "$t413/broken.md:10:" <<< "$lint_bad" \
  && grep -qF "$t413/broken.md:11:" <<< "$lint_bad" \
  && grep -qF "$t413/broken.md:12:" <<< "$lint_bad" \
  && grep -qF "$t413/broken.md:13:" <<< "$lint_bad" \
  && grep -qF "$t413/broken.md:14:" <<< "$lint_bad" \
  && grep -qF "$t413/broken.md:15:" <<< "$lint_bad" \
  && grep -qF "$t413/broken.md:16:" <<< "$lint_bad" \
  && grep -qF "$t413/broken.md:19:" <<< "$lint_bad" \
  && ok "--lint --file flags all violation classes with exact file:line context (exit 1)" \
  || bad "--lint broken: rc=$rc out=$lint_bad"
# Each class names its reason: one exact line per violation of broken.md.
reason_miss=0
for want in \
    "8: Needs Owner: undated bullet (missing trailing (added YYYY-MM-DD))" \
    "9: Needs Owner: short MM-DD date '(added 12-05)' (use YYYY-MM-DD)" \
    "10: Needs Owner: short MM-DD date '(due 11-20)' (use YYYY-MM-DD)" \
    "11: Needs Owner: stray non-bullet prose" \
    "12: Needs Owner: wrapped/indented line (items must be single-line top-level '- ' bullets)" \
    "13: Needs Owner: wrapped/indented line (items must be single-line top-level '- ' bullets)" \
    "14: Needs Owner: trailing text after (added 2026-12-01): 'extra words'" \
    "15: Needs Owner: duplicate (added ...) tag" \
    "16: Needs Owner: invalid calendar date in '(added 2026-02-29)'" \
    "19: In Person: undated bullet (missing trailing (added YYYY-MM-DD))"; do
    grep -qxF "$t413/broken.md:$want" <<< "$lint_bad" || { reason_miss=$((reason_miss + 1)); echo "  missing: $want"; }
done
[ "$reason_miss" = 0 ] && ok "--lint --file names the reason for each class (undated, short date, stray prose, wrapped, trailing text, duplicate, calendar date)" \
  || bad "--lint reason text: $reason_miss line(s) differ"

# Directory mode: checks marked roles, skips unmarked + archives, exits 1 when any file violates, 0 when all clean.
cat > "$t413/notes.md" <<'EOF'
# Unmarked doc
## Needs Owner
Stray prose in non-role file.
EOF
cp "$t413/broken.md" "$t413/old-handoff-archive-2026-12-01.md"
lint_dir_bad=$(SYG_ROLE_DIR="$t413" "$CR" --lint 2>"$t413/lint.err"); rc=$?
[ "$rc" = 1 ] && grep -qF "$t413/broken.md:8:" <<< "$lint_dir_bad" \
  && ! grep -qF "notes.md" <<< "$lint_dir_bad" \
  && ! grep -qF "old-handoff-archive" <<< "$lint_dir_bad" \
  && grep -qF '1 files skipped: no syg_role marker' "$t413/lint.err" \
  && ok "--lint dir mode checks marked roles, skips unmarked/archive, prints skip hint (exit 1)" \
  || bad "--lint dir bad: rc=$rc out=$lint_dir_bad err=$(cat "$t413/lint.err")"

rm "$t413/broken.md"
lint_dir_ok=$(SYG_ROLE_DIR="$t413" "$CR" --lint 2>"$t413/lint-ok.err"); rc=$?
[ "$rc" = 0 ] && grep -qF 'claude-role --lint: ok' <<< "$lint_dir_ok" \
  && ok "--lint dir mode exits 0 when all marked role files are clean" \
  || bad "--lint dir ok: rc=$rc out=$lint_dir_ok"

# Custom configured section names.
cat > "$t413/custom.md" <<'EOF'
---
role: "Custom Sec"
syg_role: true
---

## Needs Review
- Undated custom need

## At Desk
- Valid custom deck (added 2026-12-10)
EOF
lint_cust=$(SYG_NEEDS_OWNER_SECTION="Needs Review" SYG_IN_PERSON_SECTION="At Desk" "$CR" --lint --file "$t413/custom.md" 2>&1); rc=$?
[ "$rc" = 1 ] && grep -qF "$t413/custom.md:7:" <<< "$lint_cust" \
  && ok "--lint respects SYG_NEEDS_OWNER_SECTION and SYG_IN_PERSON_SECTION" \
  || bad "--lint custom sections: rc=$rc $lint_cust"
# TASK-415: --lint reads the same tag finders as --need, so prose parentheticals in a dated bullet pass.
cat > "$t413/prose.md" <<'EOF'
---
role: "Lint Prose"
syg_role: true
status: "ok"
---

## Needs Owner
- Finish vendor review (due diligence) — unblocks contract (added 2026-12-10)
EOF
lint_prose=$("$CR" --lint --file "$t413/prose.md" 2>&1); rc=$?
[ "$rc" = 0 ] && grep -qF 'claude-role --lint: ok' <<< "$lint_prose" \
  && ok "--lint accepts (due diligence) prose in a dated bullet" \
  || bad "--lint prose: rc=$rc out=$lint_prose"

# --lint bad args exit 2; missing --file exits 1; --help documents --lint.
for bad_l in "--lint --bogus" "--lint --file" "--lint --file $t413/valid.md --file $t413/valid.md"; do
    # shellcheck disable=SC2086
    "$CR" $bad_l >/dev/null 2>&1; rc=$?
    [ "$rc" = 2 ] && ok "--lint exits 2 on '$bad_l'" || bad "--lint '$bad_l': expected rc=2, got $rc"
done
"$CR" --lint --file "$t413/does-not-exist.md" >/dev/null 2>&1; rc=$?
[ "$rc" = 1 ] && ok "--lint --file exits 1 on missing file" || bad "--lint missing file: rc=$rc"
grep -qF 'claude-role --lint [--file F]' <<< "$help_m" \
  && ok "--help documents --lint [--file F]" || bad "--help missing --lint"

# 15.3 bullet parser hardening via --json: malformed bullets, missing separators, repeated unblocks prefixes.
j413="$t413/json-dir"
mkdir -p "$j413"
cat > "$j413/quirky.md" <<'EOF'
---
role: "Quirky JSON"
syg_role: true
---

## Needs Owner
- Standalone action item (added 2026-12-01)
- Trailing dash — (added 2026-12-01)
- — unblocks deploy (added 2026-12-01)
- Rotate key — unblocks unblocks deploy (added 2026-12-01)
- Check logs — Unblocks: unblocks unblocks triage (added 2026-12-01)
- Multi tags — unblocks ci (added 2026-12-01) (added 2026-12-02)
- Sloppy tail (added 2026-12-01) (due 2026-1-3)
- Spaced task   —   unblocks release (added 2026-12-01)
- (added 2026-12-01)
EOF
got_q=$(SYG_ROLE_DIR="$j413" "$CR" --json | jq -c '.roles[] | select(.file == "quirky.md") | .needs')
want_q='[{"what":"Standalone action item","unblocks":"","added":"2026-12-01","due":""},{"what":"Trailing dash","unblocks":"","added":"2026-12-01","due":""},{"what":"","unblocks":"unblocks deploy","added":"2026-12-01","due":""},{"what":"Rotate key","unblocks":"unblocks deploy","added":"2026-12-01","due":""},{"what":"Check logs","unblocks":"unblocks triage","added":"2026-12-01","due":""},{"what":"Multi tags","unblocks":"unblocks ci","added":"2026-12-02","due":""},{"what":"Sloppy tail (added 2026-12-01) (due 2026-1-3)","unblocks":"","added":"","due":""},{"what":"Spaced task","unblocks":"unblocks release","added":"2026-12-01","due":""},{"what":"","unblocks":"","added":"2026-12-01","due":""}]'
[ "$got_q" = "$want_q" ] \
  && ok "--json handles malformed bullets, missing/edge separators, repeated unblocks, and duplicate tags cleanly" \
  || bad "--json bullet edge cases:\n  got:  $got_q\n  want: $want_q"

# 16. TASK-45: claude-role judges its own writes with clock-stamp-guard's checker. A future or
# x-placeholder stamp that a write adds is refused (exit 2, role file byte-identical); with no paths
# file, a non-matching glob, or the same stamp already on disk, the write lands as before.
t45_paths="$home/clock-paths"
printf '%s\n' "$roles/*.md" > "$t45_paths"
t45_now=$(date '+%F %H:%M')
t45_future=$(date -d '+2 hours' '+%F %H:%M')
t45_xstamp="$(date '+%F') 23:3x"
t45_role() { printf -- '---\nrole: "Clock %s"\nsyg_role: true\n---\n\n## Charter\nc\n\n## Next\n- step\n' "$1" > "$roles/$1.md"; }
# 16.1 --note adding a future stamp is refused with the checker's banner; the file is unchanged.
t45_role t45-r1; cp "$roles/t45-r1.md" "$home/t45-r1.before"
err1=$(SYG_CLOCK_STAMP_PATHS_FILE="$t45_paths" "$CR" --note "$t45_future did X" --file "$roles/t45-r1.md" 2>&1 >/dev/null); rc1=$?
[ "$rc1" = 2 ] && grep -qF 'clock-stamp-guard: BLOCKED' <<< "$err1" && grep -qF 'refused, nothing written' <<< "$err1" \
  && cmp -s "$roles/t45-r1.md" "$home/t45-r1.before" \
  && ok "--note refuses a future clock stamp (exit 2, banner, file unchanged)" \
  || bad "--note future stamp: rc=$rc1 err=$err1"
# 16.2 --set --handoff FILE with a line-leading future stamp is refused and leaves the file unchanged.
t45_role t45-r2; cp "$roles/t45-r2.md" "$home/t45-r2.before"
printf '%s did Y\n' "$t45_future" > "$home/t45-r2.handoff"
err2=$(SYG_CLOCK_STAMP_PATHS_FILE="$t45_paths" "$CR" --set --handoff "$home/t45-r2.handoff" --file "$roles/t45-r2.md" 2>&1 >/dev/null); rc2=$?
[ "$rc2" = 2 ] && grep -qF 'refused, nothing written' <<< "$err2" && cmp -s "$roles/t45-r2.md" "$home/t45-r2.before" \
  && ok "--set --handoff refuses a line-leading future stamp (exit 2, file unchanged)" \
  || bad "--set --handoff future stamp: rc=$rc2 err=$err2"
# 16.3 --next with an x-placeholder stamp is refused (placeholder rule).
t45_role t45-r3; cp "$roles/t45-r3.md" "$home/t45-r3.before"
err3=$(SYG_CLOCK_STAMP_PATHS_FILE="$t45_paths" "$CR" --next "$t45_xstamp placeholder item" --file "$roles/t45-r3.md" 2>&1 >/dev/null); rc3=$?
[ "$rc3" = 2 ] && grep -qF 'placeholder' <<< "$err3" && cmp -s "$roles/t45-r3.md" "$home/t45-r3.before" \
  && ok "--next refuses an x-placeholder clock stamp (exit 2, file unchanged)" \
  || bad "--next placeholder stamp: rc=$rc3 err=$err3"
# 16.4 The same write with the current time is not a future stamp: it lands.
t45_role t45-r4
SYG_CLOCK_STAMP_PATHS_FILE="$t45_paths" "$CR" --note "$t45_now did X" --file "$roles/t45-r4.md" >/dev/null 2>&1; rc4=$?
[ "$rc4" = 0 ] && grep -qF "$t45_now did X" "$roles/t45-r4.md" \
  && ok "--note with the current stamp still writes under the paths file" \
  || bad "--note current stamp: rc=$rc4"
# 16.5 No paths file (missing path) makes the checker inert: the future stamp lands.
t45_role t45-r5
SYG_CLOCK_STAMP_PATHS_FILE="$home/no-such-paths" "$CR" --note "$t45_future did X" --file "$roles/t45-r5.md" >/dev/null 2>&1; rc5=$?
[ "$rc5" = 0 ] && grep -qF "$t45_future did X" "$roles/t45-r5.md" \
  && ok "--note with a missing clock paths file writes the future stamp (inert)" \
  || bad "--note missing paths file: rc=$rc5"
# 16.6 A paths file whose glob does not match the role file is inert too.
printf '%s\n' "$home/elsewhere/*.md" > "$home/t45-other-paths"
t45_role t45-r6
SYG_CLOCK_STAMP_PATHS_FILE="$home/t45-other-paths" "$CR" --note "$t45_future did X" --file "$roles/t45-r6.md" >/dev/null 2>&1; rc6=$?
[ "$rc6" = 0 ] && grep -qF "$t45_future did X" "$roles/t45-r6.md" \
  && ok "--note with a non-matching clock glob writes the future stamp (inert)" \
  || bad "--note non-matching glob: rc=$rc6"
# 16.7 A future stamp already on disk is not added by this write, so an unrelated --note lands.
printf -- '---\nrole: "Clock t45-r7"\nsyg_role: true\n---\n\n## Charter\nc\n\n## Handoff\n- %s pre-existing\n\n## Next\n- step\n' "$t45_future" > "$roles/t45-r7.md"
SYG_CLOCK_STAMP_PATHS_FILE="$t45_paths" "$CR" --note "$t45_now y" --file "$roles/t45-r7.md" >/dev/null 2>&1; rc7=$?
[ "$rc7" = 0 ] && grep -qF "$t45_now y" "$roles/t45-r7.md" \
  && ok "--note leaves an already-on-disk future stamp alone (only added stamps are judged)" \
  || bad "--note with pre-existing future stamp: rc=$rc7"

# 16.8 The checker judges the added note's line, the LAST one equal to it: an identical older line
# in a section the paths file does not list stays as it is. A date shim holds the note's own stamp.
t45_shim="$home/date-shim"; mkdir -p "$t45_shim"
printf '#!/bin/sh\n[ "$1" = "+%%F %%H:%%M" ] && { echo "2031-03-05 10:00"; exit 0; }\nexec %s "$@"\n' "$(command -v date)" > "$t45_shim/date"
chmod +x "$t45_shim/date"
printf '%s\n' "$roles/*.md" 'section:Handoff' > "$home/t45-section-paths"
printf -- '---\nrole: "Clock t45-r8"\nsyg_role: true\n---\n\n## Charter\n- **03-05 10:00:** 2031-03-05 12:00 did X\n\n## Handoff\n- curated\n\n## Next\n- step\n' > "$roles/t45-r8.md"
cp "$roles/t45-r8.md" "$home/t45-r8.before"
err8=$(PATH="$t45_shim:$PATH" SYG_CLOCK_STAMP_PATHS_FILE="$home/t45-section-paths" SYG_CLOCK_STAMP_NOW="$(date -d '2031-03-05 10:01' +%s)" \
  "$CR" --note "2031-03-05 12:00 did X" --file "$roles/t45-r8.md" 2>&1 >/dev/null); rc8=$?
[ "$rc8" = 2 ] && grep -qF 'clock-stamp-guard: BLOCKED' <<< "$err8" && cmp -s "$roles/t45-r8.md" "$home/t45-r8.before" \
  && ok "--note with an identical older line elsewhere: the checker judges the added line and refuses" \
  || bad "--note identical older line: rc=$rc8 err=$err8"
# 16.9 --need goes through the same check.
t45_role t45-r9; cp "$roles/t45-r9.md" "$home/t45-r9.before"
err9=$(SYG_CLOCK_STAMP_PATHS_FILE="$t45_paths" "$CR" --need "$t45_future did X" --file "$roles/t45-r9.md" 2>&1 >/dev/null); rc9=$?
[ "$rc9" = 2 ] && grep -qF 'refused, nothing written' <<< "$err9" && cmp -s "$roles/t45-r9.md" "$home/t45-r9.before" \
  && ok "--need refuses a future clock stamp (exit 2, file unchanged)" \
  || bad "--need future stamp: rc=$rc9 err=$err9"
# 16.10 Without the checker file (a copy of bin/ and lib/ alone) the write lands: the check fails open.
mkdir -p "$home/nochecker/bin"
cp "$CR" "$home/nochecker/bin/claude-role"; cp -R "$(dirname "$CR")/../lib" "$home/nochecker/lib"
t45_role t45-r10
SYG_CLOCK_STAMP_PATHS_FILE="$t45_paths" "$home/nochecker/bin/claude-role" --note "$t45_future did X" --file "$roles/t45-r10.md" >/dev/null 2>&1; rc10=$?
[ "$rc10" = 0 ] && grep -qF "$t45_future did X" "$roles/t45-r10.md" \
  && ok "--note without the checker file writes the future stamp (fails open)" \
  || bad "--note without the checker: rc=$rc10"

# 17. Guessed flag shapes, the fixed-text share, and carried leftovers (TASK-483, 351; L027.1, L092.1).
printf -- '---\nrole: "Space role"\nstatus: "old"\nsyg_role: true\n---\n\n## Charter\nspace form\n' > "$roles/space.md"
# 17.1 The space form of a key takes the next argument as its value.
"$CR" --set status "x" --file "$roles/space.md" >/dev/null 2>&1; rc=$?
[ "$rc" = 0 ] && grep -qx 'status: "x"' "$roles/space.md" \
  && ok "--set status \"x\" (space form) writes the status" || bad "space form: rc=$rc $(grep status: "$roles/space.md")"
# 17.2 A space-form key with no value (end of arguments, a -- flag, or another key=) names the fix, exit 2.
want17='claude-role --set: status needs a value: claude-role --set status="…"'
sp_before=$(cat "$roles/space.md")
err=$("$CR" --set --file "$roles/space.md" status 2>&1); rc=$?
[ "$rc" = 2 ] && [ "$err" = "$want17" ] \
  && ok "--set status with no value names the fix, exit 2" || bad "status no value: rc=$rc err=$err"
err=$("$CR" --set status --file "$roles/space.md" 2>&1); rc=$?
[ "$rc" = 2 ] && [ "$err" = "claude-role --set: status needs a value, and '--file' looks like a flag: claude-role --set status=\"…\"" ] \
  && ok "--set status followed by a flag says it looks like one, exit 2" || bad "status then flag: rc=$rc err=$err"
err=$("$CR" --set status holds="h" --file "$roles/space.md" 2>&1); rc=$?
[ "$rc" = 2 ] && [ "$err" = "$want17" ] \
  && ok "--set status followed by a key= form names the fix, exit 2" || bad "status then key=: rc=$rc err=$err"
err=$("$CR" --set holds --file "$roles/space.md" 2>&1); rc=$?
[ "$rc" = 2 ] && [ "$err" = "claude-role --set: holds needs a value, and '--file' looks like a flag: claude-role --set holds=\"…\"" ] \
  && ok "--set holds followed by a flag says it looks like one, exit 2" || bad "holds then flag: rc=$rc err=$err"
[ "$(cat "$roles/space.md")" = "$sp_before" ] && ok "refused space-form writes leave the file unchanged" || bad "space refusal changed the file"
# 17.2b An empty string is a value.
"$CR" --set status "" --file "$roles/space.md" >/dev/null 2>&1; rc=$?
[ "$rc" = 0 ] && grep -qx 'status: ""' "$roles/space.md" \
  && ok "--set status \"\" (space form) takes the empty string as its value" || bad "empty space value: rc=$rc"
printf -- '---\nrole: "Space role"\nstatus: "old"\nsyg_role: true\n---\n\n## Charter\nspace form\n' > "$roles/space.md"
# 17.2c The space form feeds the same checks as the = form: holds with --holds, and status with --stamp.
err=$("$CR" --set holds "x" --holds "y" --file "$roles/space.md" 2>&1); rc=$?
[ "$rc" = 1 ] && grep -q 'set the same field' <<< "$err" \
  && ok "--set holds \"x\" with --holds \"y\" is refused as the same field" || bad "space holds clash: rc=$rc err=$err"
err=$("$CR" --stamp status "x" --file "$roles/space.md" 2>&1); rc=$?
[ "$rc" = 1 ] && grep -q -- '--stamp derives the status' <<< "$err" \
  && ok "--stamp with a space-form status is refused as the = form is" || bad "space status with stamp: rc=$rc err=$err"
# 17.3 --file before the verb: --size, and a write verb, move the pair to the end.
out=$("$CR" --file "$roles/space.md" --size 2>/dev/null); rc=$?
[[ "$out" =~ ^space\.md:\ [0-9]+/10000\ chars ]] && [ "$rc" = 0 ] \
  && ok "--file before --size works" || bad "--file --size: rc=$rc out=$out"
"$CR" --file "$roles/space.md" --set status="moved" >/dev/null 2>&1; rc=$?
[ "$rc" = 0 ] && grep -qx 'status: "moved"' "$roles/space.md" \
  && ok "--file before --set works" || bad "--file --set: rc=$rc"
err=$("$CR" --file "$roles/space.md" --set status="z" --file "$roles/space.md" 2>&1); rc=$?
[ "$rc" = 2 ] && grep -q 'given more than once' <<< "$err" \
  && ok "--file before the verb and a later --file: given more than once" || bad "double --file: rc=$rc err=$err"
err=$("$CR" --file "$roles/space.md" --bogus 2>&1); rc=$?
[ "$rc" = 2 ] && grep -qF "unknown argument '--file'" <<< "$err" \
  && ok "--file before an unrecognised third argument keeps the unknown-argument error" || bad "--file --bogus: rc=$rc err=$err"
# 17.4 A positional role name (or role file) with a write verb names the --file form, exit 2.
err=$("$CR" --set status="x" alpha 2>&1); rc=$?
[ "$rc" = 2 ] && [ "$err" = "claude-role --set: 'alpha' is a role; name its file with --file: claude-role --set --file '$roles/alpha.md' …" ] \
  && ok "a positional role name prints the --file command" || bad "positional role name: rc=$rc err=$err"
err=$("$CR" --stamp alpha 2>&1); rc=$?
[ "$rc" = 2 ] && grep -qF "claude-role --stamp: 'alpha' is a role; name its file with --file: claude-role --stamp --file" <<< "$err" \
  && ok "a positional role name with --stamp names --stamp in the hint" || bad "stamp positional: rc=$rc err=$err"
err=$("$CR" --set status="x" "$roles/alpha.md" 2>&1); rc=$?
[ "$rc" = 2 ] && grep -qF "claude-role --set: '$roles/alpha.md' is a role; name its file with --file: claude-role --set --file '$roles/alpha.md'" <<< "$err" \
  && ok "a positional role file path names the --file command" || bad "positional role path: rc=$rc err=$err"
# 17.4b The fix lines name the verb found anywhere in the arguments, with the text or file it takes.
printf 'h\n' > "$home/hint.handoff"
err=$("$CR" --set alpha --stamp 2>&1); rc=$?
[ "$rc" = 2 ] && [ "$err" = "claude-role --stamp: 'alpha' is a role; name its file with --file: claude-role --stamp --file '$roles/alpha.md' …" ] \
  && ok "--stamp after the stray word is the verb the hint names" || bad "late --stamp: rc=$rc err=$err"
err=$("$CR" --note "t" alpha 2>&1); rc=$?
[ "$rc" = 2 ] && [ "$err" = "claude-role --note: 'alpha' is a role; name its file with --file: claude-role --note \"…\" --file '$roles/alpha.md' …" ] \
  && ok "--note: the role hint carries the note text" || bad "--note role hint: rc=$rc err=$err"
err=$("$CR" --need "t" alpha 2>&1); rc=$?
[ "$rc" = 2 ] && [ "$err" = "claude-role --need: 'alpha' is a role; name its file with --file: claude-role --need \"…\" --file '$roles/alpha.md' …" ] \
  && ok "--need: the role hint carries the need text" || bad "--need role hint: rc=$rc err=$err"
err=$("$CR" --next "t" "$home/hint.handoff" 2>&1); rc=$?
[ "$rc" = 2 ] && [ "$err" = "claude-role --next: '$home/hint.handoff' is a file; a handoff file goes after --handoff: claude-role --next \"…\" --handoff '$home/hint.handoff'" ] \
  && ok "--next: the file hint carries the item text" || bad "--next file hint: rc=$rc err=$err"
err=$("$CR" --handoff "$home/hint.handoff" alpha 2>&1); rc=$?
[ "$rc" = 2 ] && [ "$err" = "claude-role --handoff: 'alpha' is a role; name its file with --file: claude-role --handoff FILE --file '$roles/alpha.md' …" ] \
  && ok "--handoff: the role hint names the handoff file" || bad "--handoff role hint: rc=$rc err=$err"
err=$("$CR" --note "t" --bogus 2>&1); rc=$?
[ "$rc" = 2 ] && grep -qxF "claude-role --note: unknown argument '--bogus'" <<< "$err" \
  && ok "the unknown-argument line names the verb" || bad "unknown argument verb: rc=$rc err=$err"
# 17.5 --size: stdout keeps its line; stderr adds the split, which adds up to N.
printf -- '---\nrole: "Size17 role"\nstatus: "steady"\nsyg_role: true\n---\n\n## Charter\nsize split\n\n## Next\n- due split (due 2000-01-01)\n' > "$roles/size17.md"
"$CR" --size --file "$roles/size17.md" >"$home/s5.out" 2>"$home/s5.err"; rc=$?
sn=$(sed -n 's/^size17\.md: \([0-9]*\)\/10000 .*/\1/p' "$home/s5.out")
se=$(cat "$home/s5.err")
sum=x
if [[ "$se" =~ ^claude-role:\ size17\.md:\ fixed\ text\ before\ the\ file\ ([0-9]+),\ due\ lines\ ([0-9]+),\ the\ file\ ([0-9]+)$ ]]; then
    sum=$(( ${BASH_REMATCH[1]} + ${BASH_REMATCH[2]} + ${BASH_REMATCH[3]} ))
fi
[ "$rc" = 0 ] && [ -n "$sn" ] && [ "$sum" = "$sn" ] \
  && ok "--size: the split goes to stderr and adds up to N ($sn)" || bad "--size split: rc=$rc n=$sn sum=$sum err=$se"
# 17.6 The hard-cap refusal and the over-cap warning name the fixed text before the file.
stamp17=$(date '+%F %H:%M')
python3 - "$roles/cap17.md" "$roles/over17.md" "$stamp17" <<'PY'
import sys
cap, over, stamp = sys.argv[1:4]
open(cap, "w").write(
    f'---\nrole: "Cap17 role"\nsyg_role: true\nstatus: "busy"\nupdated: {stamp}\n---\n\n'
    f'## Charter\n{"c" * 400}\n\n## Handoff\n```sh\n## Ignored\n```\n'
    f'- curated handoff bullet {"h" * 6000}\n\n## Next\n{"n" * 2100}\n'
)
open(over, "w").write(
    f'---\nrole: "Over17 role"\nsyg_role: true\nstatus: "busy"\nupdated: {stamp}\n---\n\n'
    f'## Charter\n{"c" * 500}\n\n## Handoff\n{"h" * 6300}\n\n## Next\n{"n" * 2200}\n'
)
PY
err=$("$CR" --note "$(printf '%0200d' 0)" --file "$roles/cap17.md" 2>&1); rc=$?
[ "$rc" = 1 ] && [[ "$err" =~ refused,\ nothing\ written:\ cap17\.md\ would\ render\ [0-9]+/10000\ chars\ at\ session\ start\ \(over\ by\ [0-9]+\)\.\ Fixed\ text\ before\ the\ file:\ [0-9]+\.\ Largest\ sections: ]] \
  && ok "the hard-cap refusal names the fixed text before the file" || bad "refusal fixed text: rc=$rc err=$err"
err=$("$CR" --set route=lane-two --file "$roles/over17.md" 2>&1 >/dev/null); rc=$?
[ "$rc" = 0 ] && [[ "$err" =~ warning:\ over17\.md\ renders\ [0-9]+/10000\ chars\ at\ session\ start\ \(over\ by\ [0-9]+\)\.\ Fixed\ text\ before\ the\ file:\ [0-9]+\.\ Largest\ sections: ]] \
  && ok "the over-cap warning names the fixed text before the file" || bad "over-cap fixed text: rc=$rc err=$err"
# 17.7 next_due reads "* " and "N) " items as due items too.
printf -- '---\nrole: "Due role"\nsyg_role: true\n---\n\n## Next\n* starred due item (due 2000-01-01)\n1) numbered paren item (due 2000-01-01)\n- plain due item (due 2000-01-01)\n' > "$roles/due17.md"
dl=$(python3 -I -B "$REPO/plugins/seyag/lib/next_due.py" lines "$roles/due17.md" 2000000000)
[ "$(grep -c '^Due now' <<< "$dl")" = 3 ] && grep -q 'starred due item' <<< "$dl" && grep -q 'numbered paren item' <<< "$dl" \
  && ok "next_due reads \"* \" and \"N) \" items as due items" || bad "next_due markers: $dl"
# 17.8 --stamp skips a divider line in ## Next; a "N) " item still derives the status.
printf -- '---\nrole: "Stamp17 role"\nstatus: "old"\nsyg_role: true\n---\n\n## Next\n* * *\n- - -\n___\n1) numbered live task\n- later step\n' > "$roles/stamp17.md"
"$CR" --stamp --file "$roles/stamp17.md" >/dev/null 2>&1; rc=$?
[ "$rc" = 0 ] && grep -qx 'status: "numbered live task"' "$roles/stamp17.md" \
  && ok "--stamp skips divider lines in ## Next and reads the N) item" || bad "--stamp divider: rc=$rc $(grep status: "$roles/stamp17.md")"
# 17.9 --stamp on a file already over the cap: a status that shrinks writes it and warns.
python3 - "$roles/stover.md" "$stamp17" <<'PY'
import sys
path, stamp = sys.argv[1:3]
open(path, "w").write(
    f'---\nrole: "Stover role"\nstatus: "an old status text that is longer than the live task"\nupdated: {stamp}\nstatus_at: {stamp}\nsyg_role: true\n---\n\n'
    f'## Charter\n{"c" * 500}\n\n## Handoff\n{"h" * 6300}\n\n## Next\n- live task\n{"n" * 2200}\n'
)
PY
err=$("$CR" --stamp --file "$roles/stover.md" 2>&1 >/dev/null); rc=$?
[ "$rc" = 0 ] && grep -qx 'status: "live task"' "$roles/stover.md" && grep -q 'warning: stover.md renders' <<< "$err" \
  && ok "--stamp on an over-cap file writes the status and warns" || bad "--stamp over cap: rc=$rc err=$err"
# 17.10 --stamp's status survives a --json round trip: quotes, a backslash and a colon come back unchanged.
printf -- '---\nrole: "Round role"\nstatus: "old"\nsyg_role: true\n---\n\n## Next\n- say "hi" back\\slash: colon\n' > "$roles/round.md"
"$CR" --stamp --file "$roles/round.md" >/dev/null 2>&1; rc=$?
got=$("$CR" --json 2>/dev/null | jq -r '.roles[] | select(.file == "round.md") | .status')
[ "$rc" = 0 ] && [ "$got" = 'say "hi" back\slash: colon' ] \
  && ok "--stamp status round-trips quotes, a backslash and a colon through --json" || bad "--stamp round trip: rc=$rc got=$got"

# 18. Review leftovers: one definition each of fences, filler words, tags and the role marker, the hint's
# verb, --lint's frontmatter and near-miss notes, unreadable files, --json on an empty dir, and symlinked
# role dirs in hook mode.
t18="$home/task18"; mkdir -p "$t18"

# 18.1 A fenced "## Needs Owner" heading is not a heading, so its undated bullet is not linted.
printf -- '---\nrole: "Fence role"\nsyg_role: true\n---\n\n```markdown\n## Needs Owner\n- Undated example inside a fence\n```\n' > "$t18/fenced.md"
fence_out=$("$CR" --lint --file "$t18/fenced.md" 2>&1); rc=$?
[ "$rc" = 0 ] && grep -qF 'claude-role --lint: ok' <<< "$fence_out" \
  && ok "--lint: a fenced ## Needs Owner heading with an undated bullet passes" \
  || bad "--lint fenced heading: rc=$rc out=$fence_out"

# 18.2 Filler words: "none.." is refused by --need, and "nothing open" is no item in --json's needs.
printf -- '---\nrole: "Filler role"\nsyg_role: true\n---\n\n## Needs Owner\n- nothing open\n- Real ask (added 2026-12-01)\n' > "$t18/filler.md"
filler_before=$(cat "$t18/filler.md")
"$CR" --need "none.." --file "$t18/filler.md" >/dev/null 2>&1; rc=$?
[ "$rc" = 2 ] && [ "$(cat "$t18/filler.md")" = "$filler_before" ] \
  && ok "--need refuses 'none..' as a placeholder (exit 2, file untouched)" \
  || bad "--need none..: rc=$rc"
filler_json=$(SYG_ROLE_DIR="$t18" "$CR" --json)
needs_n=$(jq -r '.roles[] | select(.file == "filler.md") | .needs | length' <<< "$filler_json")
[ "$needs_n" = 1 ] && ! grep -qF 'nothing open' <<< "$filler_json" \
  && ok "--json: 'nothing open' is not a needs item (one real item remains)" \
  || bad "--json nothing open: needs=$needs_n"

# 18.3 The hint names the verb the user wrote: a flag-like --note text is not the verb.
err=$(SYG_ROLE_DIR="$t18" "$CR" --note "--stamp" alpha 2>&1 >/dev/null); rc=$?
[ "$rc" = 2 ] && grep -qxF "claude-role --note: unknown argument 'alpha'" <<< "$err" \
  && ok "--note: a flag-like note text is not read as the hint's verb" \
  || bad "--note flag-like hint: rc=$rc err=[$err]"

# 18.4 The first syg_role: line decides the marker, as is_role does.
mkdir -p "$t18/m1" "$t18/m2"
printf -- '---\nrole: "Two markers"\nsyg_role: true\nsyg_role: false\n---\n\n## Needs Owner\n- Undated under two markers\n' > "$t18/m1/two.md"
printf -- '---\nrole: "Reverse markers"\nsyg_role: false\nsyg_role: true\n---\n\n## Needs Owner\n- Undated under reverse markers\n' > "$t18/m2/rev.md"
m1_out=$(SYG_ROLE_DIR="$t18/m1" "$CR" --lint 2>&1); rc1=$?
m2_err=$(SYG_ROLE_DIR="$t18/m2" "$CR" --lint 2>&1 >/dev/null); rc2=$?
[ "$rc1" = 1 ] && grep -qF 'two.md:8: Needs Owner: undated bullet' <<< "$m1_out" \
  && [ "$rc2" = 0 ] && grep -qxF 'claude-role: 1 files skipped: no syg_role marker (claude-role --migrate --dry-run)' <<< "$m2_err" \
  && ok "--lint: a second syg_role: line does not override the first (true stays a role, false stays out)" \
  || bad "--lint first marker: rc1=$rc1 rc2=$rc2 out=[$m1_out] err=[$m2_err]"

# 18.5 Unclosed frontmatter: the marker and role are read to EOF, no body line is linted, one violation at line 1.
printf -- '---\nrole: "Open role"\nsyg_role: true\nstatus: "ok"\n\n## Needs Owner\n- Undated under open frontmatter\n' > "$t18/open.md"
open_out=$("$CR" --lint --file "$t18/open.md" 2>&1); rc=$?
open_n=$(grep -c "open.md:" <<< "$open_out")
[ "$rc" = 1 ] && [ "$open_n" = 1 ] \
  && grep -qxF "$t18/open.md:1: frontmatter: not closed (no second '---' line), so the readers see no sections" <<< "$open_out" \
  && ok "--lint: unclosed frontmatter is one violation at line 1" \
  || bad "--lint unclosed: rc=$rc n=$open_n out=[$open_out]"
mkdir -p "$t18/open-dir"; cp "$t18/open.md" "$t18/open-dir/open.md"
od_out=$(SYG_ROLE_DIR="$t18/open-dir" "$CR" --lint 2>&1); rc=$?
[ "$rc" = 1 ] && grep -qF "open.md:1: frontmatter: not closed" <<< "$od_out" \
  && ok "--lint dir mode: an unclosed marked role is linted at line 1" \
  || bad "--lint dir unclosed: rc=$rc out=[$od_out]"

# 18.5b An unclosed code fence in the body: one violation at the opener's line; the lines before it are linted.
printf -- '---\nrole: "Open fence"\nsyg_role: true\n---\n\n## Needs Owner\n- Undated before the fence\n```\n## Needs Owner\n- Undated inside the fence\n' > "$t18/open-fence.md"
of_out=$("$CR" --lint --file "$t18/open-fence.md" 2>&1); rc=$?
of_want=$(printf '%s\n%s' \
    "$t18/open-fence.md:7: Needs Owner: undated bullet (missing trailing (added YYYY-MM-DD))" \
    "$t18/open-fence.md:8: body: code fence not closed (no closing line), so the readers see nothing after it")
[ "$rc" = 1 ] && [ "$(grep -F "$t18/open-fence.md:" <<< "$of_out")" = "$of_want" ] \
  && ok "--lint: an unclosed code fence is one violation at the opener's line" \
  || bad "--lint unclosed fence: rc=$rc out=[$of_out]"

# 18.6 Two tags followed by text: the last tag of the run reports the text, once per bullet.
printf -- '---\nrole: "Two tags"\nsyg_role: true\n---\n\n## Needs Owner\n- Ask Dana (added 2026-12-01) (due 2026-12-05) junk\n' > "$t18/two-tags.md"
tt_out=$("$CR" --lint --file "$t18/two-tags.md" 2>&1); rc=$?
[ "$rc" = 1 ] && [ "$(grep -c 'trailing text' <<< "$tt_out")" = 1 ] \
  && grep -qxF "$t18/two-tags.md:7: Needs Owner: trailing text after (due 2026-12-05): 'junk'" <<< "$tt_out" \
  && ok "--lint: text after two tags is reported once, against the last tag" \
  || bad "--lint two tags: rc=$rc out=[$tt_out]"
printf -- '---\nrole: "Two tags reversed"\nsyg_role: true\n---\n\n## Needs Owner\n- Ask Dana (due 2026-12-05) (added 2026-12-01) junk\n' > "$t18/two-tags-rev.md"
ttr_out=$("$CR" --lint --file "$t18/two-tags-rev.md" 2>&1); rc=$?
[ "$rc" = 1 ] && [ "$(grep -c 'trailing text' <<< "$ttr_out")" = 1 ] \
  && grep -qxF "$t18/two-tags-rev.md:7: Needs Owner: trailing text after (added 2026-12-01): 'junk'" <<< "$ttr_out" \
  && ok "--lint: reversed two tags are reported once, against the last tag" \
  || bad "--lint reversed two tags: rc=$rc out=[$ttr_out]"

# 18.7 Near-miss tags are noted on stderr, one line each, and do not change the exit code.
printf -- '---\nrole: "Near miss"\nsyg_role: true\n---\n\n## Needs Owner\n- Ask (due by 2026-12-05) — unblocks x (added 2026-12-01)\n- Read it (added: 2026-12-02) — unblocks y (added 2026-12-01)\n' > "$t18/near.md"
"$CR" --lint --file "$t18/near.md" >/dev/null 2>"$t18/near.err"; rc=$?
near_want=$(printf '%s\n%s' \
    "claude-role --lint: note: $t18/near.md:7: '(due by 2026-12-05)' is read as text, not a (due ...) tag (use (due YYYY-MM-DD))" \
    "claude-role --lint: note: $t18/near.md:8: '(added: 2026-12-02)' is read as text, not a (added ...) tag (use (added YYYY-MM-DD))")
[ "$rc" = 0 ] && [ "$(cat "$t18/near.err")" = "$near_want" ] \
  && ok "--lint: a (due by DATE) near miss is noted on stderr, exit 0" \
  || bad "--lint near miss: rc=$rc err=[$(cat "$t18/near.err")]"
printf -- '---\nrole: "Prose tag"\nsyg_role: true\n---\n\n## Needs Owner\n- Read the brief (added context) — unblocks review (added 2026-12-01)\n' > "$t18/prose-added.md"
pa_err=$("$CR" --lint --file "$t18/prose-added.md" 2>&1 >/dev/null); rc=$?
[ "$rc" = 0 ] && [ -z "$pa_err" ] \
  && ok "--lint accepts (added context) prose beside a real (added YYYY-MM-DD) tag, silently" \
  || bad "--lint (added context): rc=$rc err=[$pa_err]"

# 18.8 --need accepts a dated bullet unchanged, and appends (added …) to a due-only bullet.
printf -- '---\nrole: "Need role"\nsyg_role: true\n---\n\n## Needs Owner\n' > "$t18/need.md"
"$CR" --need "Ask (added 2026-10-01) (due 2026-11-01)" --file "$t18/need.md" >/dev/null 2>&1; rc=$?
[ "$rc" = 0 ] && grep -qxF -- '- Ask (added 2026-10-01) (due 2026-11-01)' "$t18/need.md" \
  && ok "--need accepts 'Ask (added 2026-10-01) (due 2026-11-01)' unchanged" \
  || bad "--need dated unchanged: rc=$rc"
printf -- '---\nrole: "Need role"\nsyg_role: true\n---\n\n## Needs Owner\n' > "$t18/need2.md"
"$CR" --need "Ask (due 2026-11-01)" --file "$t18/need2.md" >/dev/null 2>&1; rc=$?
[ "$rc" = 0 ] && grep -qxF -- "- Ask (due 2026-11-01) (added $(date +%F))" "$t18/need2.md" \
  && ok "--need 'Ask (due 2026-11-01)' gets an (added …) tag appended" \
  || bad "--need due-only: rc=$rc $(cat "$t18/need2.md")"

# 18.9 A dangling symlink is named by the three read verbs and not counted as a marker skip.
dang="$t18/dangling"; mkdir -p "$dang"
printf -- '---\nrole: "Live dangling"\nsyg_role: true\n---\n' > "$dang/live.md"
ln -s "$t18/no-such-target.md" "$dang/dangling.md"
for verb in --board --in-person --json; do
    # shellcheck disable=SC2086  # intentional single-word verb
    err=$(SYG_ROLE_DIR="$dang" "$CR" $verb 2>&1 >/dev/null); rc=$?
    if [ "$rc" = 0 ] && grep -qxF "claude-role: skipping $dang/dangling.md: not a readable file" <<< "$err" \
        && ! grep -qF 'files skipped' <<< "$err"; then
        ok "$verb: a dangling symlink is named as not readable and not counted"
    else
        bad "$verb dangling symlink: rc=$rc err=[$err]"
    fi
done

# 18.10 An empty role dir gives --json an empty roles array.
mkdir -p "$t18/empty"
empty_json=$(SYG_ROLE_DIR="$t18/empty" "$CR" --json); rc=$?
[ "$rc" = 0 ] && [ "$(jq -c '.roles' <<< "$empty_json")" = '[]' ] \
  && ok "--json: an empty role dir gives roles: []" \
  || bad "--json empty dir: rc=$rc out=$empty_json"

# 18.11 Hook mode through a symlink and "..": the printed role path opens the real file, not the
# normalized path of the same name (the decoy beside the role dir).
sym="$t18/sym"; mkdir -p "$sym/real/inner"
printf -- '---\nrole: "Real alpha"\nsyg_role: true\n---\n' > "$sym/real/alpha.md"
printf -- '---\nrole: "Decoy alpha"\nsyg_role: true\n---\n' > "$sym/alpha.md"
ln -s "$sym/real/inner" "$sym/link"
hook_out=$(echo '{"source":"startup","cwd":"/nowhere/alpha"}' | SYG_ROLE_DIR="$sym/link/.." "$CR")
printed=$(sed -n 's/.*Your role file is \(.*\); its contents follow\..*/\1/p' <<< "$hook_out")
if grep -qF 'You are the "Real alpha" session' <<< "$hook_out" && [ -n "$printed" ] && cmp -s "$printed" "$sym/real/alpha.md"; then
    ok "hook mode: a role dir through a symlink and .. prints a path that opens the real file"
else
    bad "hook mode symlink: printed=[$printed] out=[$(head -n 1 <<< "$hook_out")]"
fi

# 18.12 A bullet with three trailing tags is the same bullet as its text: --need says already there and writes nothing.
printf -- '---\nrole: "Bare bullet"\nsyg_role: true\n---\n\n## Needs Owner\n- Approve schema — unblocks migration (added 2026-12-01) (due 2026-12-05) (added 2026-12-02)\n' > "$t18/bare.md"
bare_before=$(cat "$t18/bare.md")
bare_out=$("$CR" --need "Approve schema — unblocks migration" --file "$t18/bare.md" 2>/dev/null); rc=$?
[ "$rc" = 0 ] && grep -qxF 'already there: - Approve schema — unblocks migration (added 2026-12-01) (due 2026-12-05) (added 2026-12-02)' <<< "$bare_out" \
  && [ "$(cat "$t18/bare.md")" = "$bare_before" ] \
  && ok "--need: a bullet with three trailing tags is already there, and nothing is written" \
  || bad "--need three-tag bullet: rc=$rc out=[$bare_out]"

# 18.13-18.16 The hint skips the value of each value flag: a flag-like value is not the verb the hint names.
err=$("$CR" --need x --due --stamp strayword --file "$t18/bare.md" 2>&1 >/dev/null); rc=$?
[ "$rc" = 2 ] && grep -qxF "claude-role --need: unknown argument 'strayword'" <<< "$err" \
  && ok "--due: a flag-like --due value is skipped, so the hint names --need" \
  || bad "--due flag-like hint: rc=$rc err=[$err]"
err=$("$CR" --set status=ok --holds --stamp strayword --file "$t18/bare.md" 2>&1 >/dev/null); rc=$?
[ "$rc" = 2 ] && grep -qxF "claude-role --set: unknown argument 'strayword'" <<< "$err" \
  && ok "--holds: a flag-like --holds value is skipped, so the hint names --set" \
  || bad "--holds flag-like hint: rc=$rc err=[$err]"
err=$("$CR" --note hi --file --stamp strayword 2>&1 >/dev/null); rc=$?
[ "$rc" = 2 ] && grep -qxF "claude-role --note: unknown argument 'strayword'" <<< "$err" \
  && ok "--file: a flag-like --file value is skipped, so the hint names --note" \
  || bad "--file flag-like hint: rc=$rc err=[$err]"
err=$("$CR" --note hi --handoff --stamp strayword 2>&1 >/dev/null); rc=$?
[ "$rc" = 2 ] && grep -qxF "claude-role --note: unknown argument 'strayword'" <<< "$err" \
  && ok "--handoff: a flag-like --handoff value is skipped, so the hint names --note" \
  || bad "--handoff flag-like hint: rc=$rc err=[$err]"

# 18.17 render(): when os.path.samefile raises, the path keeps the spelling it was given; the normalized
# spelling is used only when the two name the same file (the control run, with samefile intact).
rh="$t18/render"; mkdir -p "$rh/dir"; printf x > "$rh/x.md"
rp="$rh/dir/../x.md"
rh_py='
import os, sys
sys.path.insert(0, sys.argv[1])
import role_head
if sys.argv[3] == "raise":
    def boom(a, b):
        raise OSError("boom")
    os.path.samefile = boom
sys.stdout.write(role_head.render("{path}", "r", sys.argv[2], "n", "i"))'
raised=$(python3 -I -B -c "$rh_py" "$REPO/plugins/seyag/lib" "$rp" raise 2>&1)
intact=$(python3 -I -B -c "$rh_py" "$REPO/plugins/seyag/lib" "$rp" intact 2>&1)
[ "$raised" = "$rp" ] && [ "$intact" = "$rh/x.md" ] \
  && ok "render: a samefile OSError keeps the given path spelling" \
  || bad "render samefile: raised=[$raised] intact=[$intact]"

# 19. Concurrent writers (TASK-648): an exclusive lock spans read, change and replace so parallel writes
# do not lose updates or leave lock files in the role dir.
t19="$home/t19"; mkdir -p "$t19"
rf="$t19/race.md"
printf -- '---\nrole: "Race role"\nsyg_role: true\nstatus: "init"\n---\n\n## Handoff\n- seed\n\n## Next\n- first\n' > "$rf"
pids=()
for i in 1 2 3 4 5 6 7 8; do
    "$CR" --note "concurrent-note-$i" --file "$rf" >/dev/null 2>&1 &
    pids+=("$!")
done
rc_all=0
for p in "${pids[@]}"; do wait "$p" || rc_all=1; done
found_notes=0
for i in 1 2 3 4 5 6 7 8; do
    grep -qF "concurrent-note-$i" "$rf" && found_notes=$((found_notes + 1))
done
[ "$rc_all" = 0 ] && [ "$found_notes" = 8 ] \
  && ok "concurrent --note: all 8 parallel writes landed" \
  || bad "concurrent --note: rc_all=$rc_all found=$found_notes/8"

mf_mix="$t19/mixed.md"
printf -- '---\nrole: "Mixed race"\nsyg_role: true\nstatus: "init"\n---\n\n## Handoff\n- seed\n\n## Next\n- first\n' > "$mf_mix"
pids=()
"$CR" --note "mixed-note" --file "$mf_mix" >/dev/null 2>&1 & pids+=("$!")
"$CR" --next "mixed-next" --file "$mf_mix" >/dev/null 2>&1 & pids+=("$!")
"$CR" --need "mixed-need — unblocks test" --file "$mf_mix" >/dev/null 2>&1 & pids+=("$!")
"$CR" --set holds="mixed-hold" --file "$mf_mix" >/dev/null 2>&1 & pids+=("$!")
rc_mix=0
for p in "${pids[@]}"; do wait "$p" || rc_mix=1; done
if [ "$rc_mix" = 0 ] \
  && grep -qF "mixed-note" "$mf_mix" \
  && grep -qF "mixed-next" "$mf_mix" \
  && grep -qF "mixed-need" "$mf_mix" \
  && grep -qF 'holds: "mixed-hold"' "$mf_mix"; then
    ok "concurrent mixed writers: note, next, need and holds all landed"
else
    bad "concurrent mixed writers: rc_mix=$rc_mix"
fi

mf_mig="$t19/migrate-race.md"
printf -- '---\nrole: "Mig Race"\nstatus: "init"\n---\n\n## Handoff\n- seed\n' > "$mf_mig"
"$CR" --migrate --file "$mf_mig" >/dev/null 2>&1 & p_mig=$!
"$CR" --note "after-migrate" --file "$mf_mig" >/dev/null 2>&1 & p_note=$!
wait "$p_mig"; rc_mig=$?
wait "$p_note"; rc_note=$?
if [ "$rc_mig" = 0 ] && [ "$rc_note" = 0 ] \
  && grep -qE '^syg_role: true$' "$mf_mig" \
  && grep -qF "after-migrate" "$mf_mig"; then
    ok "concurrent --migrate and --note: both marker and note landed"
else
    bad "concurrent --migrate and --note: rc_mig=$rc_mig rc_note=$rc_note"
fi

# 19a. Timeout + realpath canonicalization: holding role_lock on the real path blocks a waiter
# opening the symlinked path until timeout_s expires.
ln -s "$t19" "$home/t19-link"
ready_to="$t19/ready-timeout"
python3 -I -B - "$REPO/plugins/seyag/lib" "$rf" "$ready_to" <<'PY' &
import sys, time
sys.path.insert(0, sys.argv[1])
from role_lock import role_lock
with role_lock(sys.argv[2]):
    open(sys.argv[3], "w").close()
    time.sleep(0.6)
PY
p_hold=$!
to_res=$(python3 -I -B - "$REPO/plugins/seyag/lib" "$home/t19-link/race.md" "$ready_to" 2>&1 <<'PY'
import os, sys, time
sys.path.insert(0, sys.argv[1])
from role_lock import role_lock
deadline = time.monotonic() + 5.0
while not os.path.exists(sys.argv[3]) and time.monotonic() < deadline:
    time.sleep(0.01)
if not os.path.exists(sys.argv[3]):
    print("holder-not-ready")
    sys.exit(1)
try:
    with role_lock(sys.argv[2], timeout_s=0.15):
        print("acquired-unexpectedly")
        sys.exit(1)
except TimeoutError:
    print("timeout-ok")
PY
)
wait "$p_hold" || true
[ "$to_res" = "timeout-ok" ] \
  && ok "role_lock: timeout fires across symlinked path (realpath canonicalization)" \
  || bad "role_lock timeout: got [$to_res]"

# 19b. Contended CLI write waits for an active holder and finishes after the holder releases.
ready_w="$t19/ready-wait"
release_ns_file="$t19/release-ns"
python3 -I -B - "$REPO/plugins/seyag/lib" "$rf" "$ready_w" "$release_ns_file" <<'PY' &
import sys, time
sys.path.insert(0, sys.argv[1])
from role_lock import role_lock
with role_lock(sys.argv[2]):
    open(sys.argv[3], "w").close()
    time.sleep(0.25)
    with open(sys.argv[4], "w") as f:
        f.write(str(time.monotonic_ns()))
PY
p_whold=$!
for _ in $(seq 1 500); do [ -e "$ready_w" ] && break; sleep 0.01; done
rc_wait=0
"$CR" --note "waited-note" --file "$rf" >/dev/null 2>&1 || rc_wait=$?
cli_end_ns=$(python3 -I -B -c 'import time; print(time.monotonic_ns())')
wait "$p_whold" || true
release_ns=$(cat "$release_ns_file" 2>/dev/null || echo "")
[ "$rc_wait" = 0 ] && [ -n "$release_ns" ] && [ "$cli_end_ns" -ge "$release_ns" ] && grep -qF "waited-note" "$rf" \
  && ok "role_lock: contended CLI --note waits until holder releases and lands" \
  || bad "role_lock contended CLI --note: rc_wait=$rc_wait cli_end_ns=$cli_end_ns release_ns=[$release_ns]"

# 19c. Cross-environment writers with differing XDG_STATE_HOME and TMPDIR share the directory lock
# and leave zero .lock files anywhere under $home.
ce_file="$t19/cross-env.md"
printf -- '---\nrole: "Cross env"\nsyg_role: true\nstatus: "init"\n---\n\n## Handoff\n- seed\n\n## Next\n- first\n' > "$ce_file"
printf 'block\n' > "$t19/state-blocker"
mkdir -p "$home/tmp-a" "$home/tmp-b" "$home/state-b"
pids=()
for i in 1 2 3 4; do
    XDG_STATE_HOME="$t19/state-blocker" TMPDIR="$home/tmp-a" \
        "$CR" --note "xenv-a-$i" --file "$ce_file" >/dev/null 2>&1 &
    pids+=("$!")
done
for i in 1 2 3 4; do
    XDG_STATE_HOME="$home/state-b" TMPDIR="$home/tmp-b" \
        "$CR" --note "xenv-b-$i" --file "$ce_file" >/dev/null 2>&1 &
    pids+=("$!")
done
rc_ce=0
for p in "${pids[@]}"; do wait "$p" || rc_ce=1; done
found_ce=0
for i in 1 2 3 4; do
    grep -qF "xenv-a-$i" "$ce_file" && found_ce=$((found_ce + 1))
    grep -qF "xenv-b-$i" "$ce_file" && found_ce=$((found_ce + 1))
done
home_locks=$(find "$home" -name '*.lock')
[ "$rc_ce" = 0 ] && [ "$found_ce" = 8 ] && [ -z "$home_locks" ] \
  && ok "concurrent cross-env writers: all 8 landed and no .lock files under test home" \
  || bad "concurrent cross-env writers: rc_ce=$rc_ce found=$found_ce/8 home_locks=[$home_locks]"

lock_litter=$(find "$t19" "$roles" -name '*.lock')
[ -z "$lock_litter" ] \
  && ok "concurrent writers: no .lock files left in the role dir" \
  || bad "concurrent writers: lock litter found: $lock_litter"

echo "claude-role probe: $pass passed, $fail failed"
[ "$fail" = 0 ]
