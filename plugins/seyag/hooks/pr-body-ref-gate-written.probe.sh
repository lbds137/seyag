#!/bin/bash
# Fixture check for the written-file reading of pr-body-ref-gate.sh (TASK-381),
# split from pr-body-ref-gate.probe.sh the way pr-merge-review-check-review.probe.sh
# splits its probe. A PR body file that the SAME Bash command writes is judged by
# what the command leaves in it (a text the command spells out: a `cat > F` or
# `tee F` fed by one heredoc) or skipped with a note when the text is not known
# (`sed -i`, a pipe into `tee`, a heredoc that bash expands). It is never
# judged by the file's old contents, which the command is about to replace.
#
# Every case runs in a THROWAWAY git repo built here, with its own ack file per
# call, so this probe never reads or writes the real claim-ack state.
#
# Usage: plugins/seyag/hooks/pr-body-ref-gate-written.probe.sh   (from anywhere)

set -uo pipefail
# Hooks run here directly, not via run.sh: keep bytecode out of hooks/lib.
export PYTHONDONTWRITEBYTECODE=1

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
HOOK="$SCRIPT_DIR/pr-body-ref-gate.sh"

TMPDIR_PROBE=$(mktemp -d)
cleanup() { rm -rf "$TMPDIR_PROBE"; }
trap cleanup EXIT

REPO="$TMPDIR_PROBE/repo"
FIXHOME="$TMPDIR_PROBE/home"
fail=0
OUT=""
RC=0
ACK_SEQ=0

NOTE='skipped (body file written in this command'
BLOCK='all 4 call sites'
DIRTY='This fixes all 4 call sites.'

# Fixture repo: a tracker/ tree committed and registered as origin/main, a
# clean.md on disk, and an empty sub/ directory for the `cd sub` rows.
make_fixture() {
  mkdir -p "$REPO/tracker/tasks" "$REPO/tracker/archive/tasks" "$REPO/tracker/docs" \
    "$REPO/sub" "$FIXHOME"
  git -C "$REPO" init -q
  git -C "$REPO" config user.email probe@example.invalid
  git -C "$REPO" config user.name probe
  echo "task" >"$REPO/tracker/tasks/task-100 - Real Task.md"
  echo "doc" >"$REPO/tracker/docs/doc-11 - Theme Doc.md"
  printf 'Clean.\n' >"$REPO/clean.md"
  git -C "$REPO" add -A
  git -C "$REPO" commit -qm init
  git -C "$REPO" update-ref refs/remotes/origin/main HEAD
}

# set_old <clean|dirty> <relative path>: the body file's OLD contents on disk.
set_old() {
  case "$1" in
    clean) printf 'Clean old body.\n' >"$REPO/$2" ;;
    dirty) printf '%s\n' "$DIRTY" >"$REPO/$2" ;;
  esac
}

# run_row [ack file] <command> [HOME]: the hook over one Bash command, its
# combined output in OUT and its exit code in RC. An empty ack file argument
# gets a fresh one per call.
run_row() {
  local ack=$1 cmd=$2 home=${3:-$HOME}
  if [ -z "$ack" ]; then
    ACK_SEQ=$((ACK_SEQ + 1))
    ack="$TMPDIR_PROBE/ack-$ACK_SEQ"
  fi
  OUT=$(jq -n --arg c "$cmd" '{tool_name:"Bash",tool_input:{command:$c}}' \
    | (cd "$REPO" && HOME="$home" SYG_PR_BODY_ACK_FILE="$ack" timeout 60 bash "$HOOK") 2>&1)
  RC=$?
}

# check_row <label> <want rc> <must contain or ""> <must not contain or ""> [empty]
# The optional fifth argument makes the combined output required to be empty.
check_row() {
  local label=$1 want=$2 has=$3 hasnot=$4 empty=${5:-}
  local ok=1
  [ "$RC" = "$want" ] || ok=0
  if [ -n "$has" ] && ! grep -qF -- "$has" <<<"$OUT"; then ok=0; fi
  if [ -n "$hasnot" ] && grep -qF -- "$hasnot" <<<"$OUT"; then ok=0; fi
  if [ -n "$empty" ] && [ -n "$OUT" ]; then ok=0; fi
  if [ "$ok" = 1 ]; then
    echo "ok: $label"
  else
    echo "FAIL: $label — rc $RC want $want; output: ${OUT%%$'\n'*}"
    fail=1
  fi
}

make_fixture

# 1. redirect over a dirty old file: exit 0 and the note.
set_old dirty b.md
run_row "" "printf 'Clean.' > b.md && gh pr create --base main --title t --body-file b.md"
check_row "redirect (printf) over a dirty old file is skipped with a note" 0 "$NOTE" "$BLOCK"

# 2. `| tee F` over a dirty old file: same.
set_old dirty b.md
run_row "" "printf 'Clean.' | tee b.md && gh pr create --base main --title t --body-file b.md"
check_row "tee over a dirty old file is skipped with a note" 0 "$NOTE" "$BLOCK"

# 3. sed -i, then a PR create with backslash-continued lines and a ' #12' title.
set_old dirty b.md
run_row "" "sed -i 's/x/y/' b.md && gh pr create --base main \\
  --title 'Tidy the gate #12' \\
  --body-file b.md"
check_row "sed -i then a continued PR create is skipped with a note" 0 "$NOTE" "$BLOCK"

# 4. quoted heredoc, clean, with a ## heading, an apostrophe and a backslash,
#    over a dirty old file: exit 0 and NO note (the command's text is judged).
set_old dirty b.md
run_row "" "cat > b.md <<'EOF'
## Heading
It's a back\\slash in a quoted heredoc.
EOF
gh pr create --base main --title 'Heading test' --body-file b.md"
check_row "a quoted heredoc body with a heading and an apostrophe is judged, not skipped" 0 "" "$NOTE" empty

# 5. quoted heredoc, dirty, over a clean old file: blocks on the claim.
set_old clean b.md
run_row "" "cat > b.md <<'EOF'
This fixes all 4 call sites.
EOF
gh pr create --base main --title t --body-file b.md"
check_row "a dirty quoted heredoc over a clean old file blocks" 2 "$BLOCK" ""

# 6. cat <<'EOF' > F, dirty: blocks.
set_old clean b.md
run_row "" "cat <<'EOF' > b.md
This fixes all 4 call sites.
EOF
gh pr create --base main --title t --body-file b.md"
check_row "a dirty heredoc with the redirect before the opener blocks" 2 "$BLOCK" ""

# 7. heredoc into a new \"\$B\", clean: passes.
run_row "" "B=new.md
cat > \"\$B\" <<'EOF'
Clean.
EOF
gh pr create --base main --title t --body-file \"\$B\""
check_row "a clean heredoc into a new variable path passes" 0 "" "" empty

# 8. the same into a new variable path, dirty: blocks.
run_row "" "B=new2.md
cat > \"\$B\" <<'EOF'
This fixes all 4 call sites.
EOF
gh pr create --base main --title t --body-file \"\$B\""
check_row "a dirty heredoc into a new variable path blocks" 2 "$BLOCK" ""

# 9. cat >> F <<'EOF' over a dirty old file: the note (an append is not known).
set_old dirty b.md
run_row "" "cat >> b.md <<'EOF'
Clean addition.
EOF
gh pr create --base main --title t --body-file b.md"
check_row "an append heredoc over a dirty old file is skipped with a note" 0 "$NOTE" "$BLOCK"

# 10. unquoted delimiter with \$HOME in the body: the note (bash expands it).
set_old clean b.md
run_row "" "cat > b.md <<EOF
Home is \$HOME
EOF
gh pr create --base main --title t --body-file b.md"
check_row "an unquoted heredoc with an expanding variable is skipped with a note" 0 "$NOTE" "$BLOCK"

# 11. unquoted delimiter, no expansion, dirty: blocks.
set_old clean b.md
run_row "" "cat > b.md <<EOF
This fixes all 4 call sites.
EOF
gh pr create --base main --title t --body-file b.md"
check_row "an unquoted heredoc with no expansion and a claim blocks" 2 "$BLOCK" ""

# 12. dirty quoted heredoc, then sed -i on it: the note.
set_old clean b.md
run_row "" "cat > b.md <<'EOF'
This fixes all 4 call sites.
EOF
sed -i 's/a/b/' b.md
gh pr create --base main --title t --body-file b.md"
check_row "a later sed -i on a heredoc-written body file is skipped with a note" 0 "$NOTE" "$BLOCK"

# 13. control: a write AFTER the gh command, dirty old file: still blocks.
set_old dirty b.md
run_row "" "gh pr create --base main --title t --body-file b.md && cat > b.md <<'EOF'
Clean.
EOF"
check_row "control: a write after the PR create does not change the old file's judgment" 2 "$BLOCK" ""

# 14. control: a write to another file, dirty body file: still blocks.
set_old dirty b.md
run_row "" "cat > other.md <<'EOF'
Clean.
EOF
gh pr create --base main --title t --body-file b.md"
check_row "control: a write to another file leaves the dirty body file judged" 2 "$BLOCK" ""

# 15. cd sub && cat > b.md <<'EOF' (dirty), then the PR create: blocks.
set_old clean b.md
run_row "" "cd sub && cat > b.md <<'EOF'
This fixes all 4 call sites.
EOF
gh pr create --base main --title t --body-file b.md"
check_row "a heredoc written after a cd is judged in that directory" 2 "$BLOCK" ""

# 16. cd sub, then --body-file b.md, dirty sub/b.md: blocks.
set_old clean b.md
set_old dirty sub/b.md
run_row "" "cd sub && gh pr create --base main --title t --body-file b.md"
check_row "a relative body file after a cd is read from that directory" 2 "$BLOCK" ""

# 17. gh api -X PATCH ... -F body=@F after a dirty heredoc: blocks.
set_old clean b.md
run_row "" "cat > b.md <<'EOF'
This fixes all 4 call sites.
EOF
gh api -X PATCH repos/o/r/pulls/5 -F body=@b.md"
check_row "gh api PATCH with -F body=@ over a dirty heredoc blocks" 2 "$BLOCK" ""

# 18. --body \"\$(cat F)\" after a dirty heredoc: blocks.
set_old clean b.md
run_row "" "cat > b.md <<'EOF'
This fixes all 4 call sites.
EOF
gh pr create --base main --title t --body \"\$(cat b.md)\""
check_row "a command-substitution body over a dirty heredoc blocks" 2 "$BLOCK" ""

# 19. --body-file - < F after a dirty heredoc: blocks.
set_old clean b.md
run_row "" "cat > b.md <<'EOF'
This fixes all 4 call sites.
EOF
gh pr create --base main --title t --body-file - < b.md"
check_row "stdin from a dirty heredoc-written file blocks" 2 "$BLOCK" ""

# 20. F=clean.md, a PR edit with --body-file \"\$F\", then F=x; grep -F \"\$F\": passes.
run_row "" "F=clean.md
gh pr edit 7 --base main --body-file \"\$F\"
F=x; grep -F \"\$F\" y"
check_row "a later grep -F on the same variable does not change the PR edit's path" 0 "" "" empty

# 21. F=~/b.md with HOME at the fixture, --body-file \"\$F\", dirty: blocks.
printf '%s\n' "$DIRTY" >"$FIXHOME/b.md"
run_row "" "F=~/b.md
gh pr create --base main --title t --body-file \"\$F\"" "$FIXHOME"
check_row "a tilde path set in the command reads the file under HOME" 2 "$BLOCK" ""

# 22. ack: the block of row 5 (the old file clean), then the same text on disk
#     with the same ack file and a plain --body-file: passes.
ACK_ROW22="$TMPDIR_PROBE/ack-row22"
set_old clean b.md
run_row "$ACK_ROW22" "cat > b.md <<'EOF'
This fixes all 4 call sites.
EOF
gh pr create --base main --title t --body-file b.md"
first_ok=0
if [ "$RC" = 2 ] && grep -qF -- "$BLOCK" <<<"$OUT"; then first_ok=1; fi
set_old dirty b.md
run_row "$ACK_ROW22" "gh pr create --base main --title t --body-file b.md"
if [ "$first_ok" = 1 ]; then
  check_row "a retry of an acked claim block with the same text on disk passes" 0 "" "" empty
else
  echo "FAIL: a retry of an acked claim block with the same text on disk passes — the first call did not block (rc $RC)"
  fail=1
fi

# 23. the not-resolvable banner names --body as the second way out.
run_row "" "gh pr create --base main --title t --body-file \"\$TASK381_UNSET_VAR/b.md\""
check_row "the not-resolvable banner names --body as the second way out" 2 "or pass the text itself with --body." ""

# 24. tee F <<'EOF', dirty: the heredoc is tee's own input, so it is judged.
set_old clean b.md
run_row "" "tee b.md <<'EOF'
This fixes all 4 call sites.
EOF
gh pr create --base main --title t --body-file b.md"
check_row "a dirty heredoc fed to tee blocks" 2 "$BLOCK" ""

# 25. a read after the create does not reset the file: a dirty old b.md, then
#     the create (it reads the dirty file), then a write and a gh pr view: blocks.
set_old dirty b.md
run_row "" "gh pr create --base main --title t --body-file b.md && printf done > b.md && gh pr view --web"
check_row "a later write and gh pr view do not change the create's read of a dirty file" 2 "$BLOCK" ""

# 26. a clean top-level b.md and a dirty sub/b.md: cd sub, then the create, then a
#     cd back and a gh pr view. The create reads the dirty sub/b.md: blocks.
set_old clean b.md
set_old dirty sub/b.md
run_row "" "cd sub && gh pr create --base main --title t --body-file b.md && cd .. && gh pr view"
check_row "a create in sub reads sub/b.md even when a later cd moves back" 2 "$BLOCK" ""

# 27. a gh pr comment whose --body names b.md does not make b.md the body file:
#     the dirty heredoc written after it is not what the create reads.
set_old clean b.md
run_row "" "gh pr comment 5 --body 'See b.md.' && cat > b.md <<'EOF'
This fixes all 4 call sites.
EOF
gh pr create --base main --title t --body-file b.md"
check_row "a gh pr comment naming b.md does not hide a dirty heredoc written before the create" 2 "$BLOCK" ""

# 28. a dirty old file, then the create, then a write and a gh pr edit: blocks.
set_old dirty b.md
run_row "" "gh pr create --base main --title t --body-file b.md && printf x > b.md && gh pr edit 5 --body-file b.md"
check_row "a write after the create does not clear the old dirty judgment on a later gh pr edit" 2 "$BLOCK" ""

# 29. <<- with a tab-indented dirty body and a tab-indented EOF, then the create: blocks.
set_old clean b.md
run_row "" $'cat > b.md <<-\'EOF\'\n\tThis fixes all 4 call sites.\n\tEOF\ngh pr create --base main --title t --body-file b.md'
check_row "a tab-indented <<- heredoc with a dirty body blocks" 2 "$BLOCK" ""

# 30. two heredocs, the create reads b.md (clean body): passes, output empty.
set_old dirty b.md
run_row "" "cat > a.md <<'A'
This fixes all 4 call sites.
A
cat > b.md <<'B'
Clean.
B
gh pr create --base main --title t --body-file b.md"
check_row "two heredocs: the create reads the clean one for its own file" 0 "" "" empty

# 31. the same two with the bodies swapped: the create reads the dirty b.md: blocks.
set_old clean b.md
run_row "" "cat > a.md <<'A'
Clean.
A
cat > b.md <<'B'
This fixes all 4 call sites.
B
gh pr create --base main --title t --body-file b.md"
check_row "two heredocs with the bodies swapped: the dirty one for b.md blocks" 2 "$BLOCK" ""

# 32. a heredoc fed to cat, piped into tee: tee has no body of its own, so the
#     write is skipped with a note (not judged by the cat text).
set_old dirty b.md
run_row "" "cat <<'EOF' | tee b.md
Clean.
EOF
gh pr create --base main --title t --body-file b.md"
check_row "a heredoc piped into tee is skipped with a note" 0 "$NOTE" "$BLOCK"

# 33. a clean quoted heredoc into b.md in a command that also holds echo SYGHEREDOC:
#     the heredoc is not renamed there, so the write is skipped with a note.
set_old dirty b.md
run_row "" "cat > b.md <<'EOF'
Clean.
EOF
echo SYGHEREDOC && gh pr create --base main --title t --body-file b.md"
check_row "a write in a command that also holds SYGHEREDOC is skipped with a note" 0 "$NOTE" "$BLOCK"

# 34. gh takes -R before the subcommand: the write is still seen.
set_old clean b.md
run_row "" "cat > b.md <<'EOF'
This fixes all 4 call sites.
EOF
gh -R o/r pr create --base main --title t --body-file b.md"
check_row "gh -R o/r pr create over a dirty heredoc blocks" 2 "$BLOCK" ""

# 35. a piped body names no file in the gh command: a read after a later write
#     still does not count as a PR write.
set_old dirty b.md
run_row "" "cat b.md | gh pr create --base main --title t --body-file - && printf x > b.md && gh pr view --web"
check_row "a dirty body piped into the create blocks despite a later write and gh pr view" 2 "$BLOCK" ""

[ "$fail" = 0 ] && echo "ALL PASS" || echo "FAILURES"
exit $fail
