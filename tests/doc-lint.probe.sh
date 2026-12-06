#!/usr/bin/env bash
# Probe for plugins/seyag/bin/doc-lint: owner-narration findings with
# path:line:word and split summary counts, --verbose matched-line echo (R1);
# clean fixture (R2); built-in excludes plus SYG_DOC_LINT_EXCLUDES (R3);
# SYG_DOC_LINT=0 toggle and its exact stderr note (R4); generated-marker skip
# over the first 5 lines (R5); green repo scan over tracked *.md, *.sh, and
# extensionless #! scripts with hermetic env and an independent file-count
# oracle (R6); usage and environment errors (R7); listing failure exiting 2
# with no clean summary (R8); NUL-bearing md rejected as not text (R9);
# tracked .sh narration and clean control (R-sh1, R-sh2); self-exclusion
# (R-self); NUL-bearing .sh rejection (R-bin9); extensionless tracked #!
# scripts vs non-scripts/binaries/dotfiles/symlinks (R-ext1, R-ext2,
# R-ext-self, R-ext-bin); --root subdirectory and symlinked-root handling
# (R-subdir, R-symlink-root); tracked *.md and *.sh symlinks skipped (R-sym);
# and structural private-memory-ref findings, negative controls, built-in
# memory-tooling excludes, SYG_DOC_LINT_MEMORY_EXCLUDES, and combined counts
# (R-mem1..R-mem5).
# Usage: bash tests/doc-lint.probe.sh   (from anywhere)
set -uo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BIN="$REPO/plugins/seyag/bin/doc-lint"

fail=0
ok() { echo "ok:   $1"; }
bad() { echo "FAIL: $1"; fail=1; }

# Hermetic: no inherited knob reaches the bin.
unset SYG_DOC_LINT SYG_DOC_LINT_EXCLUDES SYG_DOC_LINT_MEMORY_EXCLUDES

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
    && grep -qxF 'doc-lint: 7 finding(s) (7 narration, 0 memory-ref) across 1 file(s)' <<<"$out1" \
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
    && grep -qxF 'doc-lint: 0 finding(s) (0 narration, 0 memory-ref) across 1 file(s)' <<<"$out2" \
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
    && grep -qxF 'doc-lint: 0 finding(s) (0 narration, 0 memory-ref) across 1 file(s)' <<<"$out3" \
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
    && ! grep -qF 'finding(s)' <<<"$out8" \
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
    && ! grep -qF 'finding(s)' <<<"$out9" \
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
    && grep -qxF 'doc-lint: 2 finding(s) (2 narration, 0 memory-ref) across 1 file(s)' <<<"$outsh" \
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
    && grep -qF 'doc-lint: 0 finding(s) (0 narration, 0 memory-ref)' <<<"$outsh2" \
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
    && grep -qxF 'doc-lint: 2 finding(s) (2 narration, 0 memory-ref) across 2 file(s)' <<<"$outself" \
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
    && ! grep -qF 'finding(s)' <<<"$outb" \
    && grep -qF 'doc-lint: binary file skipped, not text:' <<<"$errb" \
    && grep -qF 'kill.sh' <<<"$errb" \
    && ok "R-bin9: NUL-bearing .sh exits 2 with the binary-skip note and no findings or summary" \
    || bad "R-bin9: binary .sh (rc=$rcb rc2=$rcbb out=$outb err=$errb)"
fi

# R-ext1: extensionless tracked #! scripts (100755 executable and 100644
# non-executable) with narration are flagged, while in the same fixture repo
# an extensionless non-script file without #!, an extensionless ELF-like
# binary, a dotfile with #!, and a tracked extensionless symlink (120000) are
# all skipped (not flagged and not counted).
rext1="$t/rext1"
fixture_repo "$rext1"
mkdir -p "$rext1/bin"
printf '#!/bin/bash\n# she runs this tool\necho ok\n' >"$rext1/bin/tool"
chmod 0755 "$rext1/bin/tool"
printf '#!/usr/bin/env bash\necho "send to him"\n' >"$rext1/bin/helper"
chmod 0644 "$rext1/bin/helper"
printf 'License note: she wrote this text.\n' >"$rext1/LICENSE"
printf '\x7fELF\x02\x01\x01\x00she\x00binary\n' >"$rext1/bin/compiled"
chmod 0755 "$rext1/bin/compiled"
printf '#!/bin/bash\n# she configured this dotfile\n' >"$rext1/.rc"
chmod 0755 "$rext1/.rc"
ln -s tool "$rext1/bin/alias"
if need_bin; then
  track_fixtures "$rext1"
  outext1=$("$BIN" --root "$rext1" 2>/dev/null); rcext1=$?
  [ "$rcext1" = 1 ] \
    && grep -qxF 'bin/tool:2: she' <<<"$outext1" \
    && grep -qxF 'bin/helper:2: him' <<<"$outext1" \
    && ! grep -qF 'LICENSE' <<<"$outext1" \
    && ! grep -qF 'bin/compiled' <<<"$outext1" \
    && ! grep -qF '.rc' <<<"$outext1" \
    && ! grep -qF 'bin/alias' <<<"$outext1" \
    && grep -qxF 'doc-lint: 2 finding(s) (2 narration, 0 memory-ref) across 2 file(s)' <<<"$outext1" \
    && ok "R-ext1: extensionless #! scripts (100755 and 100644) flagged while non-script, ELF binary, dotfile, and symlink are skipped" \
    || bad "R-ext1: extensionless #! scripts (rc=$rcext1 out=$outext1)"
fi

# R-ext2: clean extensionless #! script passes (rc=0, 0 findings across 1 file).
rext2="$t/rext2"
fixture_repo "$rext2"
mkdir -p "$rext2/bin"
printf '#!/bin/bash\nthis=1\nhead -n 1 "$0" >/dev/null\n# clean helper\n' >"$rext2/bin/clean-tool"
chmod 0755 "$rext2/bin/clean-tool"
if need_bin; then
  track_fixtures "$rext2"
  outext2=$("$BIN" --root "$rext2"); rcext2=$?
  [ "$rcext2" = 0 ] \
    && [ -z "$(grep -E ':[0-9]+: ' <<<"$outext2")" ] \
    && grep -qxF 'doc-lint: 0 finding(s) (0 narration, 0 memory-ref) across 1 file(s)' <<<"$outext2" \
    && ok "R-ext2: clean extensionless #! script exits 0 across 1 file" \
    || bad "R-ext2: clean extensionless #! script (rc=$rcext2 out=$outext2)"
fi

# R-ext-self: an extensionless tracked copy of doc-lint (no .sh suffix) is
# self-excluded while a sibling extensionless narration script is flagged.
rexts="$t/rexts"
fixture_repo "$rexts"
mkdir -p "$rexts/bin"
printf '#!/bin/bash\n# triggered by her workflow\n' >"$rexts/bin/other"
chmod 0755 "$rexts/bin/other"
if need_bin; then
  cp "$BIN" "$rexts/bin/doc-lint"
  chmod 0755 "$rexts/bin/doc-lint"
  track_fixtures "$rexts"
  outexts=$("$rexts/bin/doc-lint" --root "$rexts" 2>/dev/null); rcexts=$?
  [ "$rcexts" = 1 ] \
    && grep -qxF 'bin/other:2: her' <<<"$outexts" \
    && ! grep -qF 'bin/doc-lint' <<<"$outexts" \
    && grep -qxF 'doc-lint: 1 finding(s) (1 narration, 0 memory-ref) across 1 file(s)' <<<"$outexts" \
    && ok "R-ext-self: extensionless tracked doc-lint copy is self-excluded while sibling script is flagged" \
    || bad "R-ext-self: extensionless self-exclusion (rc=$rcexts out=$outexts)"
fi

# R-ext-bin: an extensionless tracked #! script with a NUL byte exits 2 with
# the binary-skip stderr note naming the file and no findings or summary.
rextb="$t/rextb"
fixture_repo "$rextb"
mkdir -p "$rextb/bin"
printf '#!/bin/bash\necho ok\n\x00trailer\n' >"$rextb/bin/nul-tool"
chmod 0755 "$rextb/bin/nul-tool"
if need_bin; then
  track_fixtures "$rextb"
  outextb=$("$BIN" --root "$rextb" 2>/dev/null); rcextb=$?
  errextb=$("$BIN" --root "$rextb" 2>&1 1>/dev/null); rcextbb=$?
  [ "$rcextb" = 2 ] && [ "$rcextbb" = 2 ] \
    && [ -z "$(grep -E ':[0-9]+: ' <<<"$outextb")" ] \
    && ! grep -qF 'finding(s)' <<<"$outextb" \
    && grep -qF 'doc-lint: binary file skipped, not text:' <<<"$errextb" \
    && grep -qF 'bin/nul-tool' <<<"$errextb" \
    && ok "R-ext-bin: NUL-bearing extensionless #! script exits 2 with the binary-skip note and no findings or summary" \
    || bad "R-ext-bin: binary extensionless #! script (rc=$rcextb rc2=$rcextbb out=$outextb err=$errextb)"
fi

# R-subdir: --root pointing to a subdirectory of a git repo scans only files
# under that subdirectory (paths printed DIR-relative) and preserves
# self-exclusion for a tracked copy inside the subdirectory.
rsub="$t/rsub"
fixture_repo "$rsub"
mkdir -p "$rsub/sub"
printf 'he edited the top file\n' >"$rsub/top.md"
printf 'she wrote the sub note\n' >"$rsub/sub/note.md"
if need_bin; then
  cp "$BIN" "$rsub/sub/doc-lint"
  chmod 0755 "$rsub/sub/doc-lint"
  track_fixtures "$rsub"
  outsub=$("$rsub/sub/doc-lint" --root "$rsub/sub" 2>/dev/null); rcsub=$?
  [ "$rcsub" = 1 ] \
    && grep -qxF 'note.md:1: she' <<<"$outsub" \
    && ! grep -qF 'top.md' <<<"$outsub" \
    && grep -qxF 'doc-lint: 1 finding(s) (1 narration, 0 memory-ref) across 1 file(s)' <<<"$outsub" \
    && ok "R-subdir: --root on a subdirectory scans DIR-relative, self-excludes sub/doc-lint, and skips parent files" \
    || bad "R-subdir: subdir --root (rc=$rcsub out=$outsub)"
fi

# R-symlink-root: --root pointing through a symlink resolves physical paths so
# self-exclusion still holds when invoked via either the physical path or the
# symlink, and error messages preserve the caller-supplied --root path.
rsym="$t/rsym-real"
fixture_repo "$rsym"
mkdir -p "$rsym/bin"
printf 'she checked the symlinked root\n' >"$rsym/guide.md"
link_root="$t/link-root"
ln -s "$rsym" "$link_root"
if need_bin; then
  cp "$BIN" "$rsym/bin/doc-lint"
  chmod 0755 "$rsym/bin/doc-lint"
  track_fixtures "$rsym"
  outsym1=$("$rsym/bin/doc-lint" --root "$link_root" 2>/dev/null); rcsym1=$?
  outsym2=$("$link_root/bin/doc-lint" --root "$link_root" 2>/dev/null); rcsym2=$?
  [ "$rcsym1" = 1 ] && [ "$rcsym2" = 1 ] \
    && grep -qxF 'guide.md:1: she' <<<"$outsym1" \
    && ! grep -qF 'bin/doc-lint' <<<"$outsym1" \
    && grep -qxF 'doc-lint: 1 finding(s) (1 narration, 0 memory-ref) across 1 file(s)' <<<"$outsym1" \
    && grep -qxF 'guide.md:1: she' <<<"$outsym2" \
    && ! grep -qF 'bin/doc-lint' <<<"$outsym2" \
    && grep -qxF 'doc-lint: 1 finding(s) (1 narration, 0 memory-ref) across 1 file(s)' <<<"$outsym2" \
    && ok "R-symlink-root: symlinked --root preserves self-exclusion via physical and symlink invocations" \
    || bad "R-symlink-root: symlinked --root (rc1=$rcsym1 rc2=$rcsym2 out1=$outsym1 out2=$outsym2)"
  printf 'corrupt' >"$rsym/.git/index"
  errsym=$("$BIN" --root "$link_root" 2>&1 1>/dev/null); rcsyme=$?
  [ "$rcsyme" = 2 ] \
    && grep -qF "cannot list tracked files: $link_root" <<<"$errsym" \
    && ! grep -qF "$rsym" <<<"$errsym" \
    && ok "R-symlink-root: listing error preserves caller-supplied symlinked --root path" \
    || bad "R-symlink-root: error path display (rc=$rcsyme err=$errsym)"
fi

# R-sym: tracked *.md and *.sh symlinks (120000) pointing to narration-bearing
# targets are skipped and not counted in the scanned total.
rsymlinks="$t/rsymlinks"
fixture_repo "$rsymlinks"
printf 'she approved it and checked shared memory\n' >"$rsymlinks/target.txt"
printf '# Clean doc\n\nNo owner narration here.\n' >"$rsymlinks/clean.md"
ln -s target.txt "$rsymlinks/link.md"
ln -s target.txt "$rsymlinks/link.sh"
if need_bin; then
  track_fixtures "$rsymlinks"
  outsyml=$("$BIN" --root "$rsymlinks" 2>/dev/null); rcsyml=$?
  [ "$rcsyml" = 0 ] \
    && ! grep -qF 'link.md' <<<"$outsyml" \
    && ! grep -qF 'link.sh' <<<"$outsyml" \
    && grep -qxF 'doc-lint: 0 finding(s) (0 narration, 0 memory-ref) across 1 file(s)' <<<"$outsyml" \
    && ok "R-sym: tracked *.md and *.sh symlinks are skipped and not counted" \
    || bad "R-sym: tracked symlinks (rc=$rcsyml out=$outsyml)"
fi

# R-mem1: private-memory-ref findings across .md, .sh, and extensionless #!
# scripts covering every sub-pattern, with exact path:line: memory-ref: match
# lines, exact summary counts, and --verbose trimmed line echo.
rmem1="$t/rmem1"
fixture_repo "$rmem1"
mkdir -p "$rmem1/bin"
cat >"$rmem1/doc.md" <<'EOF'
Check the shared memory first.
Settings live in machine-local memory.
Do not cite private memory here.
See memory "Model roles + usage posture" for details.
EOF
cat >"$rmem1/script.sh" <<'EOF'
#!/bin/bash
# See memory ("Upstream stance") before posting.
echo "Check memory, 'Local policy' first"
# Refs: [[user_name_and_pronouns]]
EOF
cat >"$rmem1/bin/tool" <<'EOF'
#!/bin/bash
# Linked from [[Model roles + usage posture]]
# Dated note [[2026-12-06-note]]
# Alias [[foo|bar]]
EOF
chmod 0755 "$rmem1/bin/tool"
if need_bin; then
  track_fixtures "$rmem1"
  outm1=$("$BIN" --root "$rmem1" 2>/dev/null); rcm1=$?
  [ "$rcm1" = 1 ] \
    && grep -qxF 'doc.md:1: memory-ref: shared memory' <<<"$outm1" \
    && grep -qxF 'doc.md:2: memory-ref: machine-local memory' <<<"$outm1" \
    && grep -qxF 'doc.md:3: memory-ref: private memory' <<<"$outm1" \
    && grep -qxF 'doc.md:4: memory-ref: memory "Model roles + usage posture"' <<<"$outm1" \
    && grep -qxF 'script.sh:2: memory-ref: memory ("Upstream stance"' <<<"$outm1" \
    && grep -qxF "script.sh:3: memory-ref: memory, 'Local policy'" <<<"$outm1" \
    && grep -qxF 'script.sh:4: memory-ref: [[user_name_and_pronouns]]' <<<"$outm1" \
    && grep -qxF 'bin/tool:2: memory-ref: [[Model roles + usage posture]]' <<<"$outm1" \
    && grep -qxF 'bin/tool:3: memory-ref: [[2026-12-06-note]]' <<<"$outm1" \
    && grep -qxF 'bin/tool:4: memory-ref: [[foo|bar]]' <<<"$outm1" \
    && grep -qxF 'doc-lint: 10 finding(s) (0 narration, 10 memory-ref) across 3 file(s)' <<<"$outm1" \
    && ok "R-mem1: private-memory-ref sub-patterns flagged across .md, .sh, and extensionless #! scripts" \
    || bad "R-mem1: private-memory-ref findings (rc=$rcm1 out=$outm1)"
  outm1v=$("$BIN" --root "$rmem1" --verbose 2>/dev/null); rcm1v=$?
  [ "$rcm1v" = 1 ] \
    && grep -qxF '  Check the shared memory first.' <<<"$outm1v" \
    && grep -qxF '  # Refs: [[user_name_and_pronouns]]' <<<"$outm1v" \
    && ok "R-mem1: --verbose echoes the trimmed matched line for memory-ref findings" \
    || bad "R-mem1: --verbose (rc=$rcm1v out=$outm1v)"
fi

# R-mem2: clean negative controls — bash [[ ... ]], POSIX classes, regex char
# classes, JSON/Python arrays, closing-quote memory phrases, and log prefixes
# must not trigger memory-ref findings.
rmem2="$t/rmem2"
fixture_repo "$rmem2"
cat >"$rmem2/clean.sh" <<'EOF'
#!/bin/bash
if [[ -n "$x" ]] && [[ "$a" = "$b" ]]; then
  echo "waiting for memory" "$file"
  echo "out of memory "
fi
# POSIX classes: [[:space:]] and [[:cntrl:]]
# Regex class: [[^]]*
EOF
cat >"$rmem2/notes.md" <<'EOF'
JSON arrays: `[["a"]]`, `[[0]]`, `[[1, 2]]`, `[[a[0]]]`.
Log line: `log("free memory: " + val)`.
EOF
if need_bin; then
  track_fixtures "$rmem2"
  outm2=$("$BIN" --root "$rmem2" 2>/dev/null); rcm2=$?
  [ "$rcm2" = 0 ] \
    && [ -z "$(grep -E ':[0-9]+: ' <<<"$outm2")" ] \
    && grep -qxF 'doc-lint: 0 finding(s) (0 narration, 0 memory-ref) across 2 file(s)' <<<"$outm2" \
    && ok "R-mem2: clean negative controls produce zero memory-ref findings" \
    || bad "R-mem2: negative controls (rc=$rcm2 out=$outm2)"
fi

# R-mem3: built-in memory-tooling paths (skills/doc-audit/* and
# bin/context-audit, both nested and root-relative) skip the memory-ref check
# while STILL running the owner-narration check.
rmem3="$t/rmem3"
fixture_repo "$rmem3"
mkdir -p "$rmem3/plugins/seyag/skills/doc-audit" "$rmem3/plugins/seyag/bin" \
  "$rmem3/skills/doc-audit" "$rmem3/bin"
printf 'Audit shared memory and [[links]] after she reviews.\n' >"$rmem3/plugins/seyag/skills/doc-audit/SKILL.md"
printf '#!/bin/bash\n# he inspects shared memory and [[links]]\n' >"$rmem3/plugins/seyag/bin/context-audit"
chmod 0755 "$rmem3/plugins/seyag/bin/context-audit"
printf 'Audit private memory and [[refs]] for her review.\n' >"$rmem3/skills/doc-audit/SKILL.md"
printf '#!/bin/bash\n# machine-local memory and [[note]] for him\n' >"$rmem3/bin/context-audit"
chmod 0755 "$rmem3/bin/context-audit"
if need_bin; then
  track_fixtures "$rmem3"
  outm3=$("$BIN" --root "$rmem3" 2>/dev/null); rcm3=$?
  [ "$rcm3" = 1 ] \
    && grep -qxF 'plugins/seyag/skills/doc-audit/SKILL.md:1: she' <<<"$outm3" \
    && grep -qxF 'plugins/seyag/bin/context-audit:2: he' <<<"$outm3" \
    && grep -qxF 'skills/doc-audit/SKILL.md:1: her' <<<"$outm3" \
    && grep -qxF 'bin/context-audit:2: him' <<<"$outm3" \
    && ! grep -qF 'memory-ref:' <<<"$outm3" \
    && grep -qxF 'doc-lint: 4 finding(s) (4 narration, 0 memory-ref) across 4 file(s)' <<<"$outm3" \
    && ok "R-mem3: built-in memory-tooling excludes skip memory-ref while still flagging owner narration" \
    || bad "R-mem3: built-in memory excludes (rc=$rcm3 out=$outm3)"
  outm3sub=$("$BIN" --root "$rmem3/plugins/seyag" 2>/dev/null); rcm3sub=$?
  [ "$rcm3sub" = 1 ] \
    && grep -qxF 'skills/doc-audit/SKILL.md:1: she' <<<"$outm3sub" \
    && grep -qxF 'bin/context-audit:2: he' <<<"$outm3sub" \
    && ! grep -qF 'memory-ref:' <<<"$outm3sub" \
    && grep -qxF 'doc-lint: 2 finding(s) (2 narration, 0 memory-ref) across 2 file(s)' <<<"$outm3sub" \
    && ok "R-mem3: subdir --root also honors root-relative built-in memory-tooling excludes" \
    || bad "R-mem3: subdir built-in memory excludes (rc=$rcm3sub out=$outm3sub)"
fi

# R-mem4: SYG_DOC_LINT_MEMORY_EXCLUDES adds globs to memory-ref exemptions
# (narration still runs, built-in excludes stay active); without it the file's
# memory-ref is flagged; SYG_DOC_LINT_EXCLUDES skips both checks.
rmem4="$t/rmem4"
fixture_repo "$rmem4"
mkdir -p "$rmem4/docs/audit" "$rmem4/skills/doc-audit"
printf 'Check shared memory and [[note]] after she reviews.\n' >"$rmem4/docs/audit/guide.md"
printf 'Audit shared memory and [[links]].\n' >"$rmem4/skills/doc-audit/SKILL.md"
printf '# Clean\n\nPublic notes.\n' >"$rmem4/README.md"
if need_bin; then
  track_fixtures "$rmem4"
  outm4x=$(SYG_DOC_LINT_MEMORY_EXCLUDES='docs/audit/*' "$BIN" --root "$rmem4" 2>/dev/null); rcm4x=$?
  [ "$rcm4x" = 1 ] \
    && grep -qxF 'docs/audit/guide.md:1: she' <<<"$outm4x" \
    && ! grep -qF 'memory-ref:' <<<"$outm4x" \
    && grep -qxF 'doc-lint: 1 finding(s) (1 narration, 0 memory-ref) across 3 file(s)' <<<"$outm4x" \
    && ok "R-mem4: SYG_DOC_LINT_MEMORY_EXCLUDES skips memory-ref while narration still runs and built-ins stay exempt" \
    || bad "R-mem4: memory-excludes knob (rc=$rcm4x out=$outm4x)"
  outm4u=$("$BIN" --root "$rmem4" 2>/dev/null); rcm4u=$?
  [ "$rcm4u" = 1 ] \
    && grep -qxF 'docs/audit/guide.md:1: she' <<<"$outm4u" \
    && grep -qxF 'docs/audit/guide.md:1: memory-ref: shared memory' <<<"$outm4u" \
    && grep -qxF 'docs/audit/guide.md:1: memory-ref: [[note]]' <<<"$outm4u" \
    && ! grep -qF 'skills/doc-audit/SKILL.md' <<<"$outm4u" \
    && grep -qxF 'doc-lint: 3 finding(s) (1 narration, 2 memory-ref) across 3 file(s)' <<<"$outm4u" \
    && ok "R-mem4: without SYG_DOC_LINT_MEMORY_EXCLUDES the file's memory-ref is flagged while built-ins stay exempt" \
    || bad "R-mem4: no-knob control (rc=$rcm4u out=$outm4u)"
  outm4all=$(SYG_DOC_LINT_EXCLUDES='docs/audit/*' "$BIN" --root "$rmem4" 2>/dev/null); rcm4all=$?
  [ "$rcm4all" = 0 ] \
    && ! grep -qF 'docs/audit/guide.md' <<<"$outm4all" \
    && grep -qxF 'doc-lint: 0 finding(s) (0 narration, 0 memory-ref) across 2 file(s)' <<<"$outm4all" \
    && ok "R-mem4: SYG_DOC_LINT_EXCLUDES skips both narration and memory-ref checks" \
    || bad "R-mem4: full-excludes control (rc=$rcm4all out=$outm4all)"
fi

# R-mem5: combined narration + memory-ref findings in one file report exact
# split counts, and SYG_DOC_LINT=0 disables both checks.
rmem5="$t/rmem5"
fixture_repo "$rmem5"
cat >"$rmem5/combo.md" <<'EOF'
she checked shared memory and [[status_note]].
he updated private memory with her notes.
EOF
if need_bin; then
  track_fixtures "$rmem5"
  outm5=$("$BIN" --root "$rmem5" 2>/dev/null); rcm5=$?
  [ "$rcm5" = 1 ] \
    && grep -qxF 'combo.md:1: she' <<<"$outm5" \
    && grep -qxF 'combo.md:2: he' <<<"$outm5" \
    && grep -qxF 'combo.md:2: her' <<<"$outm5" \
    && grep -qxF 'combo.md:1: memory-ref: shared memory' <<<"$outm5" \
    && grep -qxF 'combo.md:1: memory-ref: [[status_note]]' <<<"$outm5" \
    && grep -qxF 'combo.md:2: memory-ref: private memory' <<<"$outm5" \
    && grep -qxF 'doc-lint: 6 finding(s) (3 narration, 3 memory-ref) across 1 file(s)' <<<"$outm5" \
    && ok "R-mem5: combined narration + memory-ref findings report exact split counts" \
    || bad "R-mem5: combined findings (rc=$rcm5 out=$outm5)"
  outm5d=$(SYG_DOC_LINT=0 "$BIN" --root "$rmem5" 2>/dev/null); rcm5d=$?
  errm5d=$(SYG_DOC_LINT=0 "$BIN" --root "$rmem5" 2>&1 1>/dev/null); rcm5db=$?
  [ "$rcm5d" = 0 ] && [ -z "$outm5d" ] \
    && [ "$rcm5db" = 0 ] && [ "$errm5d" = 'doc-lint: disabled (SYG_DOC_LINT=0)' ] \
    && ok "R-mem5: SYG_DOC_LINT=0 disables both narration and memory-ref checks" \
    || bad "R-mem5: SYG_DOC_LINT=0 toggle (rc=$rcm5d rc2=$rcm5db out=$outm5d err=$errm5d)"
fi

# R6: the repo scan over tracked *.md, *.sh, and extensionless #! scripts must
# be green under a hermetic environment (knobs explicitly unset) and scan at
# least the independently counted regular tracked *.md/*.sh (outside built-in
# and generated excludes) plus regular extensionless #! bins under
# plugins/seyag/bin/ excluding doc-lint.
if need_bin; then
  md_sh_count=0
  bin_extless_count=0
  prev6=""
  while IFS= read -r -d '' entry6; do
    [ -n "$entry6" ] || continue
    meta6=${entry6%%$'\t'*}
    rel6=${entry6#*$'\t'}
    mode6=${meta6%% *}
    [ -n "$rel6" ] || continue
    [ "$rel6" = "$prev6" ] && continue
    prev6=$rel6
    case "$mode6" in
      100644 | 100755) ;;
      *) continue ;;
    esac
    base6=${rel6##*/}
    case "$base6" in
      CHANGELOG* | *.probe.sh) continue ;;
    esac
    case "$rel6" in
      backlog/* | tests/* | CLAUDE.md | plugins/seyag/bin/doc-lint) continue ;;
    esac
    f6="$REPO/$rel6"
    [ -r "$f6" ] || continue
    prefix6=$(head -n 5 "$f6" 2>/dev/null | tr -d '\0') || continue
    if grep -Eiq 'generated (from|by|file)' <<<"$prefix6"; then
      continue
    fi
    case "$base6" in
      *.md | *.sh)
        md_sh_count=$((md_sh_count + 1))
        ;;
      *.*) ;;
      *)
        case "$rel6" in
          plugins/seyag/bin/*)
            magic6=$(LC_ALL=C head -c 2 "$f6" 2>/dev/null | tr '\0' 'x') || continue
            [ "$magic6" = '#!' ] && bin_extless_count=$((bin_extless_count + 1))
            ;;
        esac
        ;;
    esac
  done < <(git -C "$REPO" -c core.quotePath=false ls-files -s -z)
  expected_floor=$((md_sh_count + bin_extless_count))
  out6=$(env -u SYG_DOC_LINT -u SYG_DOC_LINT_EXCLUDES -u SYG_DOC_LINT_MEMORY_EXCLUDES "$BIN" --root "$REPO" 2>/dev/null); rc6=$?
  finding_lines=$(grep -E '^.+:[0-9]+: ' <<<"$out6" || true)
  scanned6=0
  if [[ "$out6" =~ across[[:space:]]+([0-9]+)[[:space:]]+file\(s\) ]]; then
    scanned6="${BASH_REMATCH[1]}"
  fi
  [ "$rc6" = 0 ] && [ -z "$finding_lines" ] \
    && grep -qF 'doc-lint: 0 finding(s) (0 narration, 0 memory-ref)' <<<"$out6" \
    && [ "$bin_extless_count" -ge 20 ] \
    && [ "$scanned6" -ge "$expected_floor" ] \
    && ok "R6: repo scan is green over tracked docs and extensionless #! scripts ($scanned6 files >= $expected_floor oracle [$md_sh_count md/sh + $bin_extless_count bin])" \
    || bad "R6: repo scan (rc=$rc6 scanned=$scanned6 floor=$expected_floor md_sh=$md_sh_count bin=$bin_extless_count out=$out6)"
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
