#!/usr/bin/env bash
# Probe for plugins/seyag/bin/doc-lint: narration findings with path:line:word
# and the summary count, --verbose matched-line echo (R1); clean fixture (R2);
# built-in excludes plus the SYG_DOC_LINT_EXCLUDES knob (R3); the
# SYG_DOC_LINT=0 toggle and its exact stderr note (R4); the generated-marker
# skip over the first 5 lines (R5); the repo scan over tracked *.md and *.sh,
# state-consistent until the going-public writing standard lands and the
# hooks' narration is fixed (R6); usage and environment errors (R7);
# a listing failure exiting 2 with no clean summary (R8); a NUL-bearing md
# rejected as not text with its stderr note and no findings (R9); narration
# in a tracked .sh scanned like .md (R-sh1) with a clean .sh control (R-sh2);
# the running doc-lint script itself never flagged, a tracked copy included
# (R-self); a NUL-bearing .sh rejected as not text (R-bin9).
# Usage: bash tests/doc-lint.probe.sh   (from anywhere)
set -uo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BIN="$REPO/plugins/seyag/bin/doc-lint"
STANDARD="$REPO/plugins/seyag/skills/going-public/SKILL.md"

fail=0
ok() { echo "ok:   $1"; }
bad() { echo "FAIL: $1"; fail=1; }

# Hermetic: no inherited knob reaches the bin.
unset SYG_DOC_LINT SYG_DOC_LINT_EXCLUDES

t=$(mktemp -d)
trap 'rm -rf "$t"' EXIT

# A throwaway repo of tracked *.md fixtures: git init + add (ls-files reads
# the index, so no commit is needed), one helper per phase.
fixture_repo() {
  mkdir -p "$1"
  git init -q "$1"
}
track_fixtures() {
  (cd "$1" && git add -A) >/dev/null 2>&1
}

# At the base ref the bin does not exist: every row must FAIL recognizably
# there (probe-red-check classifies the red), not error out silently.
need_bin() {
  if [ ! -x "$BIN" ]; then
    bad "doc-lint bin missing or not executable: $BIN"
    return 1
  fi
  return 0
}

# R1: narration fixture exits 1 naming path:line:word per hit
# (case-insensitive), with its summary count; --verbose echoes the
# whitespace-trimmed matched line after each finding.
r1="$t/r1"
fixture_repo "$r1"
cat >"$r1/doc.md" <<'EOF'
she drives from her phone.
And She approved it.
she did it herself.
he repaired it himself.
The shell history shows it.
EOF
if need_bin; then
  track_fixtures "$r1"
  # Untracked, written only after staging: tracked files are the scan's
  # universe, so the count pins stay at 7.
  printf 'she never signed off\n' >"$r1/extra.md"
  out1=$("$BIN" --root "$r1"); rc1=$?
  [ "$rc1" = 1 ] \
    && grep -qxF 'doc.md:1: she' <<<"$out1" \
    && grep -qxF 'doc.md:1: her' <<<"$out1" \
    && grep -qxF 'doc.md:2: She' <<<"$out1" \
    && grep -qxF 'doc.md:3: she' <<<"$out1" \
    && grep -qxF 'doc.md:3: herself' <<<"$out1" \
    && grep -qxF 'doc.md:4: he' <<<"$out1" \
    && grep -qxF 'doc.md:4: himself' <<<"$out1" \
    && grep -qxF 'doc-lint: 7 narration finding(s) across 1 file(s)' <<<"$out1" \
    && ok "R1: narration fixture exits 1 with path:line:word findings and the summary count (self-forms matched whole)" \
    || bad "R1: narration fixture (rc=$rc1 out=$out1)"
  out1v=$("$BIN" --root "$r1" --verbose); rc1v=$?
  [ "$rc1v" = 1 ] && grep -qxF '  she drives from her phone.' <<<"$out1v" \
    && ok "R1: --verbose prints the whitespace-trimmed matched line after the finding" \
    || bad "R1: --verbose (rc=$rc1v out=$out1v)"
fi

# R2: clean fixture exits 0 with no finding lines and the zero summary.
r2="$t/r2"
fixture_repo "$r2"
printf '# Clean fixture\n\nThe owner reads reports, and every reviewer signs off.\n' >"$r2/README.md"
if need_bin; then
  track_fixtures "$r2"
  out2=$("$BIN" --root "$r2"); rc2=$?
  [ "$rc2" = 0 ] \
    && [ -z "$(grep -E ':[0-9]+: ' <<<"$out2")" ] \
    && grep -qxF 'doc-lint: 0 narration finding(s) across 1 file(s)' <<<"$out2" \
    && ok "R2: clean fixture exits 0 with no findings and the zero summary" \
    || bad "R2: clean fixture (rc=$rc2 out=$out2)"
fi

# R3: built-in excludes honored (CHANGELOG* and *.probe.sh basenames,
# backlog/**, tests/**, CLAUDE.md exact) and SYG_DOC_LINT_EXCLUDES adds a glob
# on top.
r3="$t/r3"
fixture_repo "$r3"
mkdir -p "$r3/backlog/tasks" "$r3/tests" "$r3/plugins/hooks"
printf 'she approved this entry\n' >"$r3/CHANGELOG.md"
printf 'he said so\n' >"$r3/backlog/tasks/old.md"
printf 'her call\n' >"$r3/tests/fixture.md"
printf 'she triggers the probe\n' >"$r3/plugins/hooks/sample.probe.sh"
printf 'his deck\n' >"$r3/CLAUDE.md"
printf 'The project reads its own reports.\n' >"$r3/README.md"
if need_bin; then
  track_fixtures "$r3"
  out3=$("$BIN" --root "$r3"); rc3=$?
  [ "$rc3" = 0 ] \
    && ! grep -qF 'CHANGELOG.md' <<<"$out3" \
    && ! grep -qF 'backlog/tasks/old.md' <<<"$out3" \
    && ! grep -qF 'tests/fixture.md' <<<"$out3" \
    && ! grep -qF 'sample.probe.sh' <<<"$out3" \
    && ! grep -qF 'CLAUDE.md' <<<"$out3" \
    && grep -qxF 'doc-lint: 0 narration finding(s) across 1 file(s)' <<<"$out3" \
    && ok "R3: CHANGELOG*, *.probe.sh, backlog/**, tests/** and CLAUDE.md are skipped" \
    || bad "R3: built-in excludes (rc=$rc3 out=$out3)"
fi

# R3b: SYG_DOC_LINT_EXCLUDES adds a glob to the built-ins; without it the
# same file is a finding.
r3b="$t/r3b"
fixture_repo "$r3b"
mkdir -p "$r3b/docs/private"
printf 'she keeps notes there\n' >"$r3b/docs/private/notes.md"
printf 'The project reads its own reports.\n' >"$r3b/README.md"
printf 'she approved this entry\n' >"$r3b/CHANGELOG.md"
if need_bin; then
  track_fixtures "$r3b"
  out3x=$(SYG_DOC_LINT_EXCLUDES='docs/private/*' "$BIN" --root "$r3b" 2>&1); rc3x=$?
  [ "$rc3x" = 0 ] && ! grep -qF 'docs/private/notes.md' <<<"$out3x" \
    && ! grep -qF 'CHANGELOG.md' <<<"$out3x" \
    && ok "R3: SYG_DOC_LINT_EXCLUDES adds a glob on top of the built-ins (docs/private/* and CHANGELOG* both skipped)" \
    || bad "R3: excludes knob (rc=$rc3x out=$out3x)"
  out3u=$("$BIN" --root "$r3b" 2>/dev/null); rc3u=$?
  [ "$rc3u" = 1 ] && grep -qxF 'docs/private/notes.md:1: she' <<<"$out3u" \
    && ! grep -qF 'CHANGELOG.md' <<<"$out3u" \
    && ok "R3: without the knob the same file is a finding and CHANGELOG* stays skipped (knob is additive, not replacing)" \
    || bad "R3: no-knob control (rc=$rc3u out=$out3u)"
fi

# R8: a listing failure exits 2 with its stderr note and no clean summary.
r8="$t/r8"
fixture_repo "$r8"
printf 'she approved it\n' >"$r8/doc.md"
if need_bin; then
  track_fixtures "$r8"
  printf 'corrupt' >"$r8/.git/index"
  out8=$("$BIN" --root "$r8" 2>/dev/null); rc8=$?
  err8=$("$BIN" --root "$r8" 2>&1 1>/dev/null); rc8b=$?
  [ "$rc8" = 2 ] && [ "$rc8b" = 2 ] \
    && ! grep -qF 'narration finding(s)' <<<"$out8" \
    && grep -qF 'cannot list tracked files' <<<"$err8" \
    && ok "R8: corrupt-index listing failure exits 2 with the note and no clean summary" \
    || bad "R8: listing failure (rc=$rc8 rc2=$rc8b out=$out8 err=$err8)"
fi

# R9: a NUL-bearing md is not text: the scan fails on it (exit 2) with its
# stderr note naming the file, no findings and no summary on stdout.
r9="$t/r9"
fixture_repo "$r9"
printf 'she approves it\n\x00trailer\n' >"$r9/bin.md"
if need_bin; then
  track_fixtures "$r9"
  out9=$("$BIN" --root "$r9" 2>/dev/null); rc9=$?
  err9=$("$BIN" --root "$r9" 2>&1 1>/dev/null); rc9b=$?
  [ "$rc9" = 2 ] && [ "$rc9b" = 2 ] \
    && [ -z "$(grep -E ':[0-9]+: ' <<<"$out9")" ] \
    && ! grep -qF 'narration finding(s)' <<<"$out9" \
    && grep -qF 'doc-lint: binary file skipped, not text:' <<<"$err9" \
    && grep -qF 'bin.md' <<<"$err9" \
    && ok "R9: NUL-bearing md exits 2 with the binary-skip note and no findings or summary" \
    || bad "R9: binary md (rc=$rc9 rc2=$rc9b out=$out9 err=$err9)"
fi

# R4: SYG_DOC_LINT=0 exits 0 with exactly one stderr note and empty stdout.
r4="$t/r4"
fixture_repo "$r4"
printf 'she approved it\n' >"$r4/doc.md"
if need_bin; then
  track_fixtures "$r4"
  out4=$(SYG_DOC_LINT=0 "$BIN" --root "$r4" 2>/dev/null); rc4=$?
  err4=$(SYG_DOC_LINT=0 "$BIN" --root "$r4" 2>&1 1>/dev/null); rc4b=$?
  [ "$rc4" = 0 ] && [ -z "$out4" ] \
    && [ "$rc4b" = 0 ] && [ "$err4" = 'doc-lint: disabled (SYG_DOC_LINT=0)' ] \
    && ok "R4: SYG_DOC_LINT=0 exits 0 with the exact one-line stderr note" \
    || bad "R4: toggle (rc=$rc4 out=$out4 err=$err4 rc2=$rc4b)"
fi

# R5: a generated-marker match in the first 5 lines skips the whole file;
# a marker past line 5 does not (control file still scanned).
r5="$t/r5"
fixture_repo "$r5"
{
  printf '# Generated fixture\n\n'
  printf 'Generated by `tests/config-reference.py --write` from `plugins/seyag/config/knobs.tsv`; do not edit by hand.\n'
  printf '\nPlain prose line.\n'
  printf 'she runs the release.\n'
} >"$r5/gen.md"
{
  printf 'Plain line one.\n'
  printf 'he opens the merge.\n'
  printf 'Plain line three.\n'
  printf 'Plain line four.\n'
  printf 'Plain line five.\n'
  printf 'contents generated by a templater\n'
} >"$r5/late.md"
if need_bin; then
  track_fixtures "$r5"
  out5=$("$BIN" --root "$r5"); rc5=$?
  [ "$rc5" = 1 ] \
    && ! grep -qF 'gen.md' <<<"$out5" \
    && grep -qxF 'late.md:2: he' <<<"$out5" \
    && ok "R5: generated marker in the first 5 lines skips the file; a line-6 marker does not" \
    || bad "R5: generated-marker skip (rc=$rc5 out=$out5)"
fi

# R-sh1: narration in a tracked .sh is scanned like .md: an echo line and a
# comment line each yield a path:line:word finding, with the summary count.
rsh="$t/rsh"
fixture_repo "$rsh"
printf '#!/bin/bash\necho "so it can reach her"\n# and the guard waits for him\n' >"$rsh/hook.sh"
if need_bin; then
  track_fixtures "$rsh"
  outsh=$("$BIN" --root "$rsh"); rcsh=$?
  [ "$rcsh" = 1 ] \
    && grep -qxF 'hook.sh:2: her' <<<"$outsh" \
    && grep -qxF 'hook.sh:3: him' <<<"$outsh" \
    && grep -qxF 'doc-lint: 2 narration finding(s) across 1 file(s)' <<<"$outsh" \
    && ok "R-sh1: narration in a tracked .sh is scanned like .md (echo line and comment line both flagged)" \
    || bad "R-sh1: narration .sh (rc=$rcsh out=$outsh)"
fi

# R-sh2: clean .sh control — shell identifiers that merely contain pronoun
# substrings must not match (word-boundary behavior over .sh).
rsh2="$t/rsh2"
fixture_repo "$rsh2"
printf 'this=1\nhead -n 1 "$0" | shift 0\nlocal history=()\n# audit note\n' >"$rsh2/tool.sh"
if need_bin; then
  track_fixtures "$rsh2"
  outsh2=$("$BIN" --root "$rsh2"); rcsh2=$?
  [ "$rcsh2" = 0 ] \
    && [ -z "$(grep -E ':[0-9]+: ' <<<"$outsh2")" ] \
    && grep -q 'doc-lint: 0 narration finding(s)' <<<"$outsh2" \
    && ok "R-sh2: clean .sh control exits 0 (this/head/shift/history/audit note not matched)" \
    || bad "R-sh2: clean .sh control (rc=$rcsh2 out=$outsh2)"
fi

# R-self: the running doc-lint script never flags itself. A tracked .sh copy
# of the bin sits in the fixture repo alongside one narration .sh and one
# narration .md: the .sh suffix puts the copy in the scan universe, so this
# row discriminates self-exclusion — without it the copy's own PATTERN/usage
# lines would match. Both narration files are flagged (exactly 2 findings
# across 2 files), and no finding names the copy.
rself="$t/rself"
fixture_repo "$rself"
printf 'she signs the release\n' >"$rself/notes.md"
printf '# runs after her review\n' >"$rself/run.sh"
if need_bin; then
  mkdir -p "$rself/tools"
  cp "$BIN" "$rself/tools/doc-lint.sh"
  chmod +x "$rself/tools/doc-lint.sh"
  track_fixtures "$rself"
  outself=$("$rself/tools/doc-lint.sh" --root "$rself" 2>/dev/null); rcself=$?
  [ "$rcself" = 1 ] \
    && grep -qxF 'notes.md:1: she' <<<"$outself" \
    && grep -qxF 'run.sh:1: her' <<<"$outself" \
    && ! grep -qF 'tools/doc-lint.sh' <<<"$outself" \
    && grep -qxF 'doc-lint: 2 narration finding(s) across 2 file(s)' <<<"$outself" \
    && ok "R-self: the running doc-lint copy is not flagged while both narration files are" \
    || bad "R-self: self-exclusion (rc=$rcself out=$outself)"
fi

# R-bin9: a NUL-bearing .sh is not text: the scan fails on it (exit 2) with
# its stderr note naming the file, no findings and no summary on stdout.
rb="$t/rb9"
fixture_repo "$rb"
printf 'echo ok\n\x00trailer\n' >"$rb/kill.sh"
if need_bin; then
  track_fixtures "$rb"
  outb=$("$BIN" --root "$rb" 2>/dev/null); rcb=$?
  errb=$("$BIN" --root "$rb" 2>&1 1>/dev/null); rcbb=$?
  [ "$rcb" = 2 ] && [ "$rcbb" = 2 ] \
    && [ -z "$(grep -E ':[0-9]+: ' <<<"$outb")" ] \
    && ! grep -qF 'narration finding(s)' <<<"$outb" \
    && grep -qF 'doc-lint: binary file skipped, not text:' <<<"$errb" \
    && grep -qF 'kill.sh' <<<"$errb" \
    && ok "R-bin9: NUL-bearing .sh exits 2 with the binary-skip note and no findings or summary" \
    || bad "R-bin9: binary .sh (rc=$rcb rc2=$rcbb out=$outb err=$errb)"
fi

# R6: the repo scan. The writing standard (Part A) lands before this unit's
# PR, so the row is state-consistent: with 'general audience' present in the
# going-public standard the scan must be green; without it the repo knowingly
# carries narration and the scan must still find it (exit 1). After Part A
# merges the green assertion is the standing gate. The hooks-state branch
# leads using an independent git-grep oracle scoped to doc-lint's exact
# universe and excludes under plugins/seyag/hooks/ (avoiding a circular check
# on doc-lint's own output), then splits doc-lint's findings into hook_hits
# and non_hook_hits: while the hooks carry narration the scan must exit 1 with
# non-empty hook_hits and zero findings outside plugins/seyag/hooks/ (holding
# the rest of the repo to green); once the hooks are fixed it must be green
# again and the md marker branch below governs.
if need_bin; then
  marker=$(grep -c 'general audience' "$STANDARD")
  repo_hook_hits=$(git -C "$REPO" grep -Ein '\b(she|he|her|hers|him|his|herself|himself)\b' -- 'plugins/seyag/hooks/*.sh' 'plugins/seyag/hooks/*.md' ':(exclude)*.probe.sh' || true)
  out6=$("$BIN" --root "$REPO" 2>/dev/null); rc6=$?
  finding_lines=$(grep -E '^.+:[0-9]+: ' <<<"$out6" || true)
  hook_hits=$(grep -E '^plugins/seyag/hooks/' <<<"$finding_lines" || true)
  non_hook_hits=$(grep -Ev '^plugins/seyag/hooks/' <<<"$finding_lines" || true)
  if [ -n "$repo_hook_hits" ]; then
    [ "$rc6" = 1 ] && [ -n "$hook_hits" ] && [ -z "$non_hook_hits" ] \
      && ok "R6: repo scan finds only plugins/seyag/hooks narration while the hooks carry it (rest of repo green)" \
      || bad "R6: repo scan should report only plugins/seyag/hooks narration (rc=$rc6 non_hook_hits=$non_hook_hits out=$out6)"
  elif [ "$marker" -ge 1 ]; then
    [ "$rc6" = 0 ] && [ -z "$finding_lines" ] \
      && grep -qF 'doc-lint: 0 narration finding(s)' <<<"$out6" \
      && ok "R6: repo scan is green over tracked docs (writing standard present)" \
      || bad "R6: repo scan should be green (rc=$rc6 out=$out6)"
  else
    [ "$rc6" = 1 ] \
      && ok "R6: repo scan still finds the known narration while the writing standard is absent (pre-Part-A state)" \
      || bad "R6: repo scan should report the pre-Part-A narration (rc=$rc6 out=$out6)"
  fi
fi

# R7: usage and environment errors exit 2; -h exits 0 with usage text.
if need_bin; then
  err7=$("$BIN" --nope 2>&1 >/dev/null); rc7=$?
  [ "$rc7" = 2 ] && [[ $err7 == *Usage:* ]] \
    && ok "R7: unknown option exits 2 with usage on stderr" \
    || bad "R7: unknown option (rc=$rc7 err=$err7)"
  err7b=$("$BIN" --root 2>&1 >/dev/null); rc7b=$?
  [ "$rc7b" = 2 ] && [[ $err7b == *Usage:* ]] \
    && ok "R7: --root with no value exits 2 with usage on stderr" \
    || bad "R7: missing --root value (rc=$rc7b err=$err7b)"
  err7c=$("$BIN" --root "$t/plain" 2>&1 >/dev/null); rc7c=$?
  [ "$rc7c" = 2 ] \
    && ok "R7: --root on a missing directory exits 2" \
    || bad "R7: missing-dir root (rc=$rc7c err=$err7c)"
  mkdir -p "$t/plain"
  err7d=$("$BIN" --root "$t/plain" 2>&1 >/dev/null); rc7d=$?
  [ "$rc7d" = 2 ] \
    && ok "R7: --root on an existing non-git directory exits 2" \
    || bad "R7: plain-dir root after mkdir (rc=$rc7d err=$err7d)"
  out7h=$("$BIN" -h); rc7h=$?
  [ "$rc7h" = 0 ] && [[ $out7h == *Usage:* ]] \
    && ok "R7: -h exits 0 and prints usage" \
    || bad "R7: -h (rc=$rc7h out=$out7h)"
fi

exit "$fail"
