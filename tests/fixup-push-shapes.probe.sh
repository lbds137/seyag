#!/bin/bash
# Hermetic probe for TASK-85, TASK-428, and #534 shapes in plugins/seyag/bin/fixup-push:
# amend! (with body), --fixup=reword, fixup! amend! chains, same-base reworded,
# locally squashed, cross-commit fixup --resolved, rewritten-base --onto-base /
# rebased / --resolved recovery, shape compositions, and manual: sequences.
# Never touches GitHub.
#
# Usage: tests/fixup-push-shapes.probe.sh   (from anywhere)

set -uo pipefail
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR GIT_OBJECT_DIRECTORY GIT_ALTERNATE_OBJECT_DIRECTORIES GIT_NAMESPACE GIT_CONFIG_PARAMETERS GIT_CONFIG_COUNT GIT_REPLACE_REF_BASE GIT_DIFF_OPTS GIT_EXTERNAL_DIFF GIT_ALLOW_PROTOCOL GIT_SSH GIT_SSH_VARIANT GIT_PROXY_COMMAND
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null GIT_CONFIG_NOSYSTEM=1

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
BIN_DIR="$SCRIPT_DIR/../plugins/seyag/bin"
BIN="$BIN_DIR/fixup-push"

WORK=$(mktemp -d)
export WORK
trap 'rm -rf "$WORK"' EXIT
FAKE_BIN="$WORK/fakebin"
HOME_DIR="$WORK/home"
WT_TMP="$WORK/tmp"
mkdir -p "$FAKE_BIN" "$HOME_DIR" "$WT_TMP"
export HOME="$HOME_DIR"

cat > "$FAKE_BIN/gh" <<'SHIM'
#!/bin/bash
set -uo pipefail
CMD=${1:-}; shift || true
case $CMD in
  repo) printf 'acme/widget main\n'; exit 0 ;;
  pr)
    sub=${1:-}; shift || true
    [ "$sub" = "list" ] && { printf '0\n'; exit 0; }
    printf '42\tOPEN\tfeat\tmain\tfalse\tacme/widget\n'
    exit 0
    ;;
  api)
    endpoint=""
    while [ $# -gt 0 ]; do
      case $1 in
        --hostname|--jq) shift ;;
        -*) echo "gh shim: unexpected api flag: $1" >&2; exit 64 ;;
        *) endpoint=$1 ;;
      esac
      shift
    done
    case $endpoint in
      repos/acme/widget/rules/branches/feat) printf '0\n'; exit 0 ;;
      repos/acme/widget/branches/feat) printf 'false\n'; exit 0 ;;
    esac
    ;;
esac
echo "gh shim: unexpected call: $CMD $*" >&2
exit 64
SHIM
chmod +x "$FAKE_BIN/gh"

ORIGIN_PATH="$WORK/origin.git"
ORIGIN="$ORIGIN_PATH"
ORIGIN_URL="ssh://git@github.com/acme/widget.git"
CLONE="$WORK/clone"

cat > "$WORK/fakessh" <<SSH
#!/bin/bash
set -uo pipefail
last_arg="\${@: -1}"
cmd="\${last_arg//\/acme\/widget.git/$ORIGIN_PATH}"
cmd="\${cmd//acme\/widget.git/$ORIGIN_PATH}"
exec sh -c "\$cmd"
SSH
chmod +x "$WORK/fakessh"
export GIT_SSH_COMMAND="$WORK/fakessh"

git init -q --bare "$ORIGIN_PATH"
git clone -q "$ORIGIN_URL" "$CLONE" || { echo "FAIL: initial clone failed" >&2; exit 1; }
git -C "$CLONE" checkout -q -b main
git -C "$CLONE" config user.email t@example.invalid
git -C "$CLONE" config user.name t
git -C "$CLONE" config commit.gpgsign false
git -C "$CLONE" config tag.gpgsign false

printf 'base-line-1\n' > "$CLONE/f1.txt"
printf 'base-line-2\n' > "$CLONE/f2.txt"
git -C "$CLONE" add f1.txt f2.txt
git -C "$CLONE" commit -qm "initial base"
git -C "$CLONE" push -q -u origin main

git -C "$CLONE" checkout -q -b feat
printf 'feat1-v1\n' > "$CLONE/f1.txt"
git -C "$CLONE" commit -qam "first feat commit"
printf 'feat2-v1\n' > "$CLONE/f2.txt"
git -C "$CLONE" commit -qam "second feat commit"
git -C "$CLONE" push -q -u origin feat
git -C "$CLONE" fetch -q "$ORIGIN_URL" main feat

SNAP="$WORK/snap"
mkdir "$SNAP" \
  && cp -a "$CLONE" "$SNAP/clone" \
  && cp -a "$ORIGIN_PATH" "$SNAP/origin.git" \
  || { echo "FAIL: fixture snapshot could not be taken" >&2; exit 1; }

reset_fixture() {
  rm -rf "$CLONE" "$ORIGIN_PATH" \
    && cp -a "$SNAP/clone" "$CLONE" \
    && cp -a "$SNAP/origin.git" "$ORIGIN_PATH" \
    || { echo "FAIL: reset_fixture could not restore the snapshot" >&2; exit 1; }
  git -C "$CLONE" update-index -q --refresh || { echo "FAIL: reset_fixture could not refresh index" >&2; exit 1; }
}

run_fp() {
  (cd "$CLONE" && env PATH="$FAKE_BIN:$PATH" TMPDIR="$WT_TMP" bash "$BIN" "$@")
}

fail=0
ok() { echo "ok:   $1"; }
bad() { echo "FAIL: $1"; fail=1; }

LAST_OUT=""
LAST_REM_AFTER=""
assert_pushed() {
  local label=$1 expected_shape=$2 expected_ahead=$3
  shift 3
  local rem_before loc_before rc loc_after
  rem_before=$(git -C "$ORIGIN" rev-parse refs/heads/feat)
  loc_before=$(git -C "$CLONE" rev-parse HEAD)
  LAST_OUT=$(run_fp "$@" 2>&1); rc=$?
  LAST_REM_AFTER=$(git -C "$ORIGIN" rev-parse refs/heads/feat)
  loc_after=$(git -C "$CLONE" rev-parse HEAD)
  [ "$rc" -eq 0 ] \
    && grep -qxF "fixup-push: pushed feat ${rem_before:0:7}..${loc_after:0:7} (${expected_shape}), lease ${rem_before:0:7}; local was ${loc_before:0:7}, ${expected_ahead} local-only commit(s) included" <<<"$LAST_OUT" \
    && [ "$LAST_REM_AFTER" = "$loc_after" ] && [ "$LAST_REM_AFTER" != "$rem_before" ] \
    && ok "$label: pushed (${expected_shape}), ${expected_ahead} local-only" \
    || bad "$label: rc=$rc (out: $LAST_OUT)"
}

assert_refusal() {
  local label=$1 expected_msg=$2
  shift 2
  local rem_before loc_before out err rc rem_after loc_after lines
  rem_before=$(git -C "$ORIGIN" rev-parse refs/heads/feat)
  loc_before=$(git -C "$CLONE" rev-parse HEAD)
  out=$("$@" 2>"$WORK/err"); rc=$?
  err=$(cat "$WORK/err")
  rem_after=$(git -C "$ORIGIN" rev-parse refs/heads/feat)
  loc_after=$(git -C "$CLONE" rev-parse HEAD)
  lines=$(wc -l < "$WORK/err")
  [ "$rc" -eq 1 ] && [ -z "$out" ] && [ "$lines" -eq 1 ] \
    && grep -qF "fixup-push: refused: $expected_msg" <<<"$err" \
    && [ "$rem_after" = "$rem_before" ] && [ "$loc_after" = "$loc_before" ] \
    && ok "$label: refused ($expected_msg), refs unchanged" \
    || bad "$label: rc=$rc out=[$out] err=[$err] rem=$rem_before->$rem_after loc=$loc_before->$loc_after"
}

LAST_MANUAL=""
assert_refusal_manual() {
  local label=$1 expected_msg=$2 expected_manual=$3
  shift 3
  local rem_before loc_before out err rc rem_after loc_after line1 line2 lines
  LAST_MANUAL=""
  rem_before=$(git -C "$ORIGIN" rev-parse refs/heads/feat)
  loc_before=$(git -C "$CLONE" rev-parse HEAD)
  out=$("$@" 2>"$WORK/err"); rc=$?
  err=$(cat "$WORK/err")
  rem_after=$(git -C "$ORIGIN" rev-parse refs/heads/feat)
  loc_after=$(git -C "$CLONE" rev-parse HEAD)
  lines=$(wc -l < "$WORK/err")
  line1=$(sed -n '1p' <<<"$err")
  line2=$(sed -n '2p' <<<"$err")
  LAST_MANUAL=${line2#fixup-push: manual: }
  if [ "$rc" -eq 1 ] && [ -z "$out" ] && [ "$lines" -eq 2 ] \
    && grep -qF "fixup-push: refused: $expected_msg" <<<"$line1" \
    && [[ "$line2" == "fixup-push: manual: "* ]] \
    && [ "$rem_after" = "$rem_before" ] && [ "$loc_after" = "$loc_before" ] \
    && { [ -z "$expected_manual" ] || [ "$LAST_MANUAL" = "$expected_manual" ]; }; then
    ok "$label: refused + manual sequence, refs unchanged"
  else
    bad "$label: rc=$rc out=[$out] err=[$err] want_manual=[$expected_manual]"
  fi
}

setup_cross_commit_conflict() {
  reset_fixture
  git -C "$CLONE" reset -q --hard origin/main
  printf 'line-c1\n' > "$CLONE/f1.txt"
  git -C "$CLONE" commit -qam "c1 edit f1"
  printf 'line-c2\n' > "$CLONE/f1.txt"
  printf 'f2-from-c2\n' > "$CLONE/f2.txt"
  git -C "$CLONE" commit -qam "c2 edit f1 and f2"
  printf 'line-fix\n' > "$CLONE/f1.txt"
  git -C "$CLONE" commit -qam "fixup! c1 edit f1"
}

resolve_cross_commit_conflict() {
  local extra_in_c1=${1:-}
  if GIT_EDITOR=true GIT_SEQUENCE_EDITOR=true git -C "$CLONE" rebase -q -i --autosquash --keep-base origin/main >/dev/null 2>&1; then
    bad "cross-commit fixture: expected autosquash to conflict"; return 1
  fi
  printf 'line-fix-c1\n' > "$CLONE/f1.txt"
  git -C "$CLONE" add f1.txt
  if [ -n "$extra_in_c1" ]; then
    printf 'sneaky-in-c1\n' > "$CLONE/$extra_in_c1"
    git -C "$CLONE" add "$extra_in_c1"
  fi
  if GIT_EDITOR=true git -C "$CLONE" rebase --continue >/dev/null 2>&1; then
    bad "cross-commit fixture: expected c2 pick to conflict"; return 1
  fi
  printf 'line-fix\n' > "$CLONE/f1.txt"
  git -C "$CLONE" add f1.txt
  if [ -n "$extra_in_c1" ]; then
    printf 'f2-from-c2\n' > "$CLONE/$extra_in_c1"
    git -C "$CLONE" add "$extra_in_c1"
  fi
  if ! GIT_EDITOR=true git -C "$CLONE" rebase --continue >/dev/null 2>&1; then
    bad "cross-commit fixture: rebase --continue failed"
    git -C "$CLONE" rebase --abort >/dev/null 2>&1 || true
    return 1
  fi
}

# s1. amend! commit with replacement body (content + subject + body).
reset_fixture
printf 'feat1-amended-v2\n' > "$CLONE/f1.txt"
git -C "$CLONE" commit -qa -m "amend! first feat commit" -m "first feat amended" -m "replacement body text"
git -C "$CLONE" push -q origin feat
old_tree=$(git -C "$CLONE" rev-parse "HEAD^{tree}")
assert_pushed "s1. amend! with body" "squash" 0
rem_tree=$(git -C "$ORIGIN" rev-parse "refs/heads/feat^{tree}")
first_msg=$(git -C "$ORIGIN" log -1 --format=%B "${LAST_REM_AFTER}~1")
subjs=$(git -C "$ORIGIN" log --format=%s "refs/heads/main..$LAST_REM_AFTER")
[ "$rem_tree" = "$old_tree" ] && grep -qF "first feat amended" <<<"$first_msg" \
  && grep -qF "replacement body text" <<<"$first_msg" && ! grep -q '^amend!' <<<"$subjs" \
  && ok "s1. tree matches, subject+body replaced, no amend! left" \
  || bad "s1. post-state (msg=[$first_msg] subjs=[$subjs])"

# s2. --fixup=reword-style empty amend! commit + --onto-base.
reset_fixture
git -C "$CLONE" commit -q --allow-empty -m "amend! first feat commit" -m "first feat reworded"
git -C "$CLONE" push -q origin feat
git -C "$CLONE" checkout -q main
printf 's2-main\n' > "$CLONE/s2-main.txt"
git -C "$CLONE" add s2-main.txt
git -C "$CLONE" commit -qm "s2 main move"
git -C "$CLONE" push -q origin main
new_base=$(git -C "$CLONE" rev-parse HEAD)
git -C "$CLONE" checkout -q feat
assert_pushed "s2. empty amend! + --onto-base" "squash+onto-base ${new_base:0:7}" 0 --onto-base
first_subj=$(git -C "$ORIGIN" log -1 --format=%s "${LAST_REM_AFTER}~1")
[ "$first_subj" = "first feat reworded" ] \
  && ok "s2. message replaced after --onto-base" || bad "s2. subj=[$first_subj]"

# s3. amend! with body + fixup! amend! chain.
reset_fixture
printf 'feat1-chain-1\n' > "$CLONE/f1.txt"
git -C "$CLONE" commit -qa -m "amend! first feat commit" -m "first feat chained"
printf 'feat1-chain-2\n' > "$CLONE/f1.txt"
git -C "$CLONE" commit -qam "fixup! amend! first feat commit"
git -C "$CLONE" push -q origin feat
old_tree=$(git -C "$CLONE" rev-parse "HEAD^{tree}")
assert_pushed "s3. amend! + fixup! amend! chain" "squash" 0
rem_tree=$(git -C "$ORIGIN" rev-parse "refs/heads/feat^{tree}")
cnt=$(git -C "$ORIGIN" rev-list --count "refs/heads/main..$LAST_REM_AFTER")
first_subj=$(git -C "$ORIGIN" log -1 --format=%s "${LAST_REM_AFTER}~1")
[ "$rem_tree" = "$old_tree" ] && [ "$cnt" -eq 2 ] && [ "$first_subj" = "first feat chained" ] \
  && ok "s3. both folded, amended message kept, tree matches" || bad "s3. cnt=$cnt subj=[$first_subj]"

# s3b. prefix-only amend! target must not match fixup! amend! (exact match required).
reset_fixture
printf 'feat1-prefix-1\n' > "$CLONE/f1.txt"
git -C "$CLONE" commit -qa -m "amend! first feat commit extra" -m "replacement body"
printf 'feat1-prefix-2\n' > "$CLONE/f1.txt"
git -C "$CLONE" commit -qam "fixup! amend! first feat commit"
assert_refusal "s3b. prefix-only amend! does not match fixup! amend!" \
  "fixup! amend! has no earlier amend! commit" \
  run_fp

# s4. amend! with whitespace-only body -> refused + manual:.
reset_fixture
printf 'feat1-ws-body\n' > "$CLONE/f1.txt"
printf 'amend! first feat commit\n\n   \t  \n' > "$WORK/s4_msg.txt"
git -C "$CLONE" commit -qa --cleanup=verbatim -F "$WORK/s4_msg.txt"
assert_refusal_manual "s4. amend! whitespace-only body" "amend! commit has no replacement message body" "" run_fp

# s5. orphan amend! (with body, no matching target) -> refused squash proof failed.
reset_fixture
printf 'feat1-orphan-amend\n' > "$CLONE/f1.txt"
git -C "$CLONE" commit -qa -m "amend! no such commit" -m "replacement subject"
assert_refusal "s5. orphan amend! with body" "squash proof failed" run_fp

# s6. amend! whose replacement body starts with fixup! spoof -> refused squash proof failed.
reset_fixture
printf 'feat1-spoof\n' > "$CLONE/f1.txt"
git -C "$CLONE" commit -qa -m "amend! first feat commit" -m "fixup! spoof"
assert_refusal "s6. amend! body starting with fixup!" "squash proof failed" run_fp

# s7. single-commit pushed branch, message-only --amend (TASK-85 Note 1).
reset_fixture
git -C "$CLONE" reset -q --hard HEAD~1
git -C "$CLONE" push -q --force origin feat
git -C "$CLONE" commit -q --amend -m "re-derived message"
assert_pushed "s7. single-commit message-only amend" "reworded" 0
rem_subj=$(git -C "$ORIGIN" log -1 --format=%s "$LAST_REM_AFTER")
[ "$rem_subj" = "re-derived message" ] && ok "s7. remote subject updated" || bad "s7. subj=[$rem_subj]"

# s8. single-commit pushed branch, tree altered by --amend -> refused.
reset_fixture
git -C "$CLONE" reset -q --hard HEAD~1
git -C "$CLONE" push -q --force origin feat
printf 'altered-tree\n' > "$CLONE/f1.txt"
git -C "$CLONE" commit -qa --amend -m "re-derived message"
assert_refusal "s8. single-commit tree altered" "remote branch has commits not in local (same base point: not a rebase)" run_fp

# s9. single-commit pushed branch, parent altered (rebased onto older non-ancestor commit) -> refused.
reset_fixture
older_main=$(git -C "$CLONE" rev-parse origin/main)
git -C "$CLONE" checkout -q main
printf 's9-main\n' > "$CLONE/s9-main.txt"
git -C "$CLONE" add s9-main.txt
git -C "$CLONE" commit -qm "s9 main move"
git -C "$CLONE" push -q origin main
newer_main=$(git -C "$CLONE" rev-parse HEAD)
git -C "$CLONE" checkout -q -B feat "$newer_main"
printf 's9-feat\n' > "$CLONE/f1.txt"
git -C "$CLONE" commit -qam "s9 feat commit"
git -C "$CLONE" push -q --force origin feat
git -C "$CLONE" rebase -q --onto "$older_main" "$newer_main" feat
assert_refusal "s9. parent altered to older commit" "remote branch has commits not in local (local is not on a later base point than the remote)" run_fp

# s10. multi-commit pushed branch, earlier commit c1 reworded + 1 local-only commit -> (reworded), 1 local-only.
reset_fixture
cat > "$WORK/s10_ed.sh" <<'ED'
#!/bin/bash
printf 'first feat reworded\n' > "$1"
ED
chmod +x "$WORK/s10_ed.sh"
GIT_SEQUENCE_EDITOR="sed -i '1s/^pick/reword/'" GIT_EDITOR="$WORK/s10_ed.sh" git -C "$CLONE" rebase -q -i origin/main
printf 's10-extra\n' > "$CLONE/s10-extra.txt"
git -C "$CLONE" add s10-extra.txt
git -C "$CLONE" commit -qm "s10 local-only commit"
assert_pushed "s10. earlier commit reworded + 1 local-only" "reworded" 1
first_subj=$(git -C "$ORIGIN" log -1 --format=%s "${LAST_REM_AFTER}~2")
[ "$first_subj" = "first feat reworded" ] && ok "s10. earlier commit subject updated" || bad "s10. subj=[$first_subj]"

# s11. multi-commit pushed branch, sneaky edit in c1 reverted in c2 -> refused.
reset_fixture
c2_sha=$(git -C "$CLONE" rev-parse HEAD)
git -C "$CLONE" checkout -q HEAD~1
printf 'sneaky\n' > "$CLONE/s11-sneaky.txt"
git -C "$CLONE" add s11-sneaky.txt
git -C "$CLONE" commit -q --amend --no-edit
git -C "$CLONE" cherry-pick "$c2_sha" >/dev/null
git -C "$CLONE" rm -q s11-sneaky.txt
git -C "$CLONE" commit -q --amend --no-edit
git -C "$CLONE" checkout -q -B feat HEAD
assert_refusal "s11. sneaky intermediate edit reverted in tip" "remote branch has commits not in local (same base point: not a rebase)" run_fp

# s12. TASK-85 Note 2 exact repro: base commit + two pushed fixup! commits; autosquashed locally; folded tip reworded.
reset_fixture
git -C "$CLONE" reset -q --hard HEAD~1
printf 'feat1-fix1\n' > "$CLONE/f1.txt"
git -C "$CLONE" commit -qam "fixup! first feat commit"
printf 'feat1-fix2\n' > "$CLONE/f1.txt"
git -C "$CLONE" commit -qam "fixup! first feat commit"
git -C "$CLONE" push -q --force origin feat
GIT_EDITOR=true GIT_SEQUENCE_EDITOR=true git -C "$CLONE" rebase -q -i --autosquash --keep-base origin/main
git -C "$CLONE" commit -q --amend -m "first feat squashed and reworded"
old_tree=$(git -C "$CLONE" rev-parse "HEAD^{tree}")
assert_pushed "s12. Note 2 autosquashed + reworded" "squashed" 0
rem_tree=$(git -C "$ORIGIN" rev-parse "refs/heads/feat^{tree}")
rem_subj=$(git -C "$ORIGIN" log -1 --format=%s "$LAST_REM_AFTER")
[ "$rem_tree" = "$old_tree" ] && [ "$rem_subj" = "first feat squashed and reworded" ] \
  && ok "s12. tree matches and message updated" || bad "s12. subj=[$rem_subj]"

# s13. multi-commit [c1, c2, fixup! c1] autosquashed locally + 1 local-only commit -> (squashed), 1 local-only.
reset_fixture
printf 'feat1-s13-fix\n' > "$CLONE/f1.txt"
git -C "$CLONE" commit -qam "fixup! first feat commit"
git -C "$CLONE" push -q origin feat
GIT_EDITOR=true GIT_SEQUENCE_EDITOR=true git -C "$CLONE" rebase -q -i --autosquash --keep-base origin/main
printf 's13-local\n' > "$CLONE/s13-local.txt"
git -C "$CLONE" add s13-local.txt
git -C "$CLONE" commit -qm "s13 local-only commit"
assert_pushed "s13. multi-commit autosquashed + 1 local-only" "squashed" 1

# s14. [c1, c2, fixup! c1] autosquashed locally with sneaky edit in c1' reverted in c2' -> refused.
reset_fixture
printf 'feat1-s14-fix\n' > "$CLONE/f1.txt"
git -C "$CLONE" commit -qam "fixup! first feat commit"
git -C "$CLONE" push -q origin feat
GIT_EDITOR=true GIT_SEQUENCE_EDITOR=true git -C "$CLONE" rebase -q -i --autosquash --keep-base origin/main
c2_sha=$(git -C "$CLONE" rev-parse HEAD)
git -C "$CLONE" checkout -q HEAD~1
printf 's14-sneaky\n' > "$CLONE/s14-sneaky.txt"
git -C "$CLONE" add s14-sneaky.txt
git -C "$CLONE" commit -q --amend --no-edit
git -C "$CLONE" cherry-pick "$c2_sha" >/dev/null
git -C "$CLONE" rm -q s14-sneaky.txt
git -C "$CLONE" commit -q --amend --no-edit
git -C "$CLONE" checkout -q -B feat HEAD
assert_refusal "s14. autosquashed sneaky edit without --resolved" \
  "remote branch has commits not in local (same base point: not a rebase)" \
  run_fp
assert_refusal "s14b. autosquashed sneaky edit even with --resolved" \
  "remote branch has commits not in local (same base point: not a rebase)" \
  run_fp --resolved

# s15. single-commit full fold of 2 pushed non-fixup commits [c1, c2] -> [c_all] -> (squashed).
reset_fixture
old_tree=$(git -C "$CLONE" rev-parse "HEAD^{tree}")
git -C "$CLONE" reset -q --soft origin/main
git -C "$CLONE" commit -qm "combined feat commit"
assert_pushed "s15. single-commit full fold" "squashed" 0
rem_tree=$(git -C "$ORIGIN" rev-parse "refs/heads/feat^{tree}")
[ "$rem_tree" = "$old_tree" ] && ok "s15. identical tree" || bad "s15. tree mismatch"

# s16. cross-commit fixup conflict: (a) pushed fixup!, (b) local-only fixup!, (c) resolved locally.
setup_cross_commit_conflict
git -C "$CLONE" push -q --force origin feat
mb_s16=$(git -C "$CLONE" merge-base HEAD origin/main)
old_s16=$(git -C "$CLONE" rev-parse HEAD)
assert_refusal_manual "s16a. cross-commit pushed fixup!" \
  "autosquash failed" \
  "GIT_EDITOR=true GIT_SEQUENCE_EDITOR=true git rebase -i --autosquash --keep-base $mb_s16; # resolve conflicts, run GIT_EDITOR=true git rebase --continue, then: git diff --quiet $old_s16 HEAD && fixup-push --resolved" \
  run_fp

git -C "$CLONE" push -q --force origin "HEAD~1:refs/heads/feat"
assert_refusal_manual "s16b. cross-commit local-only fixup!" \
  "autosquash failed" \
  "git push $ORIGIN_URL HEAD:refs/heads/feat && GIT_EDITOR=true GIT_SEQUENCE_EDITOR=true git rebase -i --autosquash --keep-base $mb_s16; # resolve conflicts, run GIT_EDITOR=true git rebase --continue, then: git diff --quiet $old_s16 HEAD && fixup-push --resolved" \
  run_fp

git -C "$CLONE" push -q --force origin feat
resolve_cross_commit_conflict
assert_refusal "s16c1. cross-commit resolved without --resolved" \
  "remote branch has commits not in local (cross-commit fixup fold could not be verified automatically; if you resolved fixup conflicts, rerun with --resolved)" \
  run_fp

rem_before=$(git -C "$ORIGIN" rev-parse refs/heads/feat)
loc_before=$(git -C "$CLONE" rev-parse HEAD)
out=$(run_fp --resolved --dry-run 2>&1); rc=$?
rem_after=$(git -C "$ORIGIN" rev-parse refs/heads/feat)
loc_after=$(git -C "$CLONE" rev-parse HEAD)
[ "$rc" -eq 0 ] && grep -qxF "fixup-push: dry run: would push feat ${rem_before:0:7}..${loc_before:0:7} (resolved), lease ${rem_before:0:7}, 0 local-only commit(s) included" <<<"$out" \
  && grep -qxF "fixup-push: resolved, re-review: f1.txt" <<<"$out" \
  && [ "$rem_after" = "$rem_before" ] && [ "$loc_after" = "$loc_before" ] \
  && ok "s16c2. cross-commit --resolved --dry-run: output and refs unchanged" \
  || bad "s16c2. dry-run rc=$rc (out: $out)"

assert_pushed "s16c3. cross-commit --resolved" "resolved" 0 --resolved
grep -qxF "fixup-push: resolved, re-review: f1.txt" <<<"$LAST_OUT" \
  && ok "s16c3. re-review line printed" || bad "s16c3. missing re-review (out: $LAST_OUT)"

# s17. cross-commit --resolved security: intermediate c1' touches f2.txt (outside fixup_paths), c2' restores it.
setup_cross_commit_conflict
git -C "$CLONE" push -q --force origin feat
resolve_cross_commit_conflict f2.txt
assert_refusal "s17. cross-commit --resolved intermediate outside fixup_paths" \
  "resolved proof failed: intermediate commit 1 differs from the remote's matching commit outside the fixup files: f2.txt" \
  run_fp --resolved

# s18. cross-commit --resolved security: final tree c2' differs from R.
setup_cross_commit_conflict
git -C "$CLONE" push -q --force origin feat
resolve_cross_commit_conflict
printf 'line-wrong\n' > "$CLONE/f1.txt"
git -C "$CLONE" commit -qa --amend --no-edit
assert_refusal "s18. cross-commit --resolved final tree differs" \
  "resolved proof failed: folded tree differs from remote tip" \
  run_fp --resolved

# s19. squash! manual-sequence end-to-end execution.
reset_fixture
printf 'feat1-squash-v2\n' > "$CLONE/f1.txt"
git -C "$CLONE" commit -qam "squash! first feat commit"
git -C "$CLONE" push -q origin feat
old_tree=$(git -C "$CLONE" rev-parse "HEAD^{tree}")
mb_s19=$(git -C "$CLONE" merge-base HEAD origin/main)
old_s19=$(git -C "$CLONE" rev-parse HEAD)
assert_refusal_manual "s19a. squash! prints exact manual sequence" \
  "squash! commits need a message edit (set GIT_EDITOR)" \
  "GIT_SEQUENCE_EDITOR=true git rebase -i --autosquash --keep-base $mb_s19 && git diff --quiet $old_s19 HEAD && fixup-push" \
  run_fp

cat > "$WORK/s19_ed.sh" <<'ED'
#!/bin/bash
printf 'first feat squashed via manual\n' > "$1"
ED
chmod +x "$WORK/s19_ed.sh"
out=$(cd "$CLONE" && env PATH="$FAKE_BIN:$BIN_DIR:$PATH" TMPDIR="$WT_TMP" GIT_EDITOR="$WORK/s19_ed.sh" bash -c "$LAST_MANUAL" 2>&1); rc=$?
rem_after=$(git -C "$ORIGIN" rev-parse refs/heads/feat)
loc_after=$(git -C "$CLONE" rev-parse HEAD)
rem_tree=$(git -C "$ORIGIN" rev-parse "refs/heads/feat^{tree}")
first_subj=$(git -C "$ORIGIN" log -1 --format=%s "${rem_after}~1")
[ "$rc" -eq 0 ] && grep -qF "(squashed)" <<<"$out" \
  && [ "$rem_after" = "$loc_after" ] && [ "$rem_tree" = "$old_tree" ] \
  && [ "$first_subj" = "first feat squashed via manual" ] \
  && ok "s19b. manual sequence end-to-end: pushed (squashed) with updated message" \
  || bad "s19b. post-state rc=$rc (subj=[$first_subj] out=[$out])"

push_rewritten_main() {
  local new_tip=$1
  git -C "$CLONE" push -q origin "$new_tip:refs/heads/tmp-rewritten-main"
  git -C "$ORIGIN" update-ref refs/heads/main "$new_tip"
  git -C "$ORIGIN" update-ref -d refs/heads/tmp-rewritten-main
}

# s20. rewritten base (M1 amended on m.txt -> M1') + --onto-base --dry-run and push.
reset_fixture
M0=$(git -C "$CLONE" rev-parse origin/main)
git -C "$CLONE" checkout -q main
printf 'm1-orig\n' > "$CLONE/m.txt"
git -C "$CLONE" add m.txt
git -C "$CLONE" commit -qm "base M1"
M1=$(git -C "$CLONE" rev-parse HEAD)
git -C "$CLONE" push -q origin main
git -C "$CLONE" checkout -q -B feat "$M1"
printf 'feat1-v1\n' > "$CLONE/f1.txt"
git -C "$CLONE" commit -qam "first feat commit"
printf 'feat2-v1\n' > "$CLONE/f2.txt"
git -C "$CLONE" commit -qam "second feat commit"
git -C "$CLONE" push -q --force origin feat
git -C "$CLONE" checkout -q --detach "$M0"
printf 'm1-amended\n' > "$CLONE/m.txt"
git -C "$CLONE" add m.txt
git -C "$CLONE" commit -qm "base M1 amended"
M1P=$(git -C "$CLONE" rev-parse HEAD)
push_rewritten_main "$M1P"
git -C "$CLONE" checkout -q feat

rem_before=$(git -C "$ORIGIN" rev-parse refs/heads/feat)
loc_before=$(git -C "$CLONE" rev-parse HEAD)
out=$(run_fp --onto-base --dry-run 2>&1); rc=$?
rem_after=$(git -C "$ORIGIN" rev-parse refs/heads/feat)
loc_after=$(git -C "$CLONE" rev-parse HEAD)
[ "$rc" -eq 0 ] \
  && grep -qE "^fixup-push: dry run: would push feat ${rem_before:0:7}\.\.[0-9a-f]{7} \(onto-base ${M1P:0:7} from ${M1:0:7}\), lease ${rem_before:0:7}, 0 local-only commit\(s\) included$" <<<"$out" \
  && [ "$rem_after" = "$rem_before" ] && [ "$loc_after" = "$loc_before" ] \
  && ok "s20a. rewritten base --onto-base --dry-run: output and refs unchanged" \
  || bad "s20a. dry-run rc=$rc (out: $out)"

assert_pushed "s20b. rewritten base --onto-base" "onto-base ${M1P:0:7} from ${M1:0:7}" 0 --onto-base
cnt=$(git -C "$ORIGIN" rev-list --count "refs/heads/main..$LAST_REM_AFTER")
m_txt=$(git -C "$ORIGIN" show "$LAST_REM_AFTER:m.txt")
f1_txt=$(git -C "$ORIGIN" show "$LAST_REM_AFTER:f1.txt")
f2_txt=$(git -C "$ORIGIN" show "$LAST_REM_AFTER:f2.txt")
[ "$cnt" -eq 2 ] && [ "$m_txt" = "m1-amended" ] && [ "$f1_txt" = "feat1-v1" ] && [ "$f2_txt" = "feat2-v1" ] \
  && ok "s20b. commit count and content verified" \
  || bad "s20b. cnt=$cnt m=[$m_txt] f1=[$f1_txt] f2=[$f2_txt]"

# s21. rewritten base where origin/main was fetched at M2 (M0 -> M1 -> M2), feat branched from M1 (not a reflog tip), then origin/main rewritten to M1'.
reset_fixture
M0=$(git -C "$CLONE" rev-parse origin/main)
git -C "$CLONE" checkout -q main
printf 'm1-s21\n' > "$CLONE/m1.txt"
git -C "$CLONE" add m1.txt
git -C "$CLONE" commit -qm "base M1"
M1=$(git -C "$CLONE" rev-parse HEAD)
printf 'm2-s21\n' > "$CLONE/m2.txt"
git -C "$CLONE" add m2.txt
git -C "$CLONE" commit -qm "base M2"
git -C "$CLONE" push -q origin main
git -C "$CLONE" checkout -q -B feat "$M1"
printf 'feat1-v1\n' > "$CLONE/f1.txt"
git -C "$CLONE" commit -qam "first feat commit"
printf 'feat2-v1\n' > "$CLONE/f2.txt"
git -C "$CLONE" commit -qam "second feat commit"
git -C "$CLONE" push -q --force origin feat
git -C "$CLONE" checkout -q --detach "$M0"
printf 'm1p-s21\n' > "$CLONE/m.txt"
git -C "$CLONE" add m.txt
git -C "$CLONE" commit -qm "base M1P s21"
M1P=$(git -C "$CLONE" rev-parse HEAD)
push_rewritten_main "$M1P"
git -C "$CLONE" checkout -q feat

assert_pushed "s21. rewritten base from ancestor of fetched tip" "onto-base ${M1P:0:7} from ${M1:0:7}" 0 --onto-base
cnt=$(git -C "$ORIGIN" rev-list --count "refs/heads/main..$LAST_REM_AFTER")
m_txt=$(git -C "$ORIGIN" show "$LAST_REM_AFTER:m.txt")
f1_txt=$(git -C "$ORIGIN" show "$LAST_REM_AFTER:f1.txt")
f2_txt=$(git -C "$ORIGIN" show "$LAST_REM_AFTER:f2.txt")
[ "$cnt" -eq 2 ] && [ "$m_txt" = "m1p-s21" ] && [ "$f1_txt" = "feat1-v1" ] && [ "$f2_txt" = "feat2-v1" ] \
  && ok "s21. rewritten base from ancestor of fetched tip: commit count and content verified" \
  || bad "s21. cnt=$cnt m=[$m_txt] f1=[$f1_txt] f2=[$f2_txt]"

# s22. rewritten base conflict (M1 -> M1' on f1.txt conflicting with feat's F1) + manual recovery + --resolved.
reset_fixture
M0=$(git -C "$CLONE" rev-parse origin/main)
git -C "$CLONE" checkout -q main
printf 'm1-f1\n' > "$CLONE/f1.txt"
git -C "$CLONE" commit -qam "base M1 f1"
M1=$(git -C "$CLONE" rev-parse HEAD)
git -C "$CLONE" push -q origin main
git -C "$CLONE" checkout -q -B feat "$M1"
printf 'feat1-v1\n' > "$CLONE/f1.txt"
git -C "$CLONE" commit -qam "first feat commit"
git -C "$CLONE" push -q --force origin feat
git -C "$CLONE" checkout -q --detach "$M0"
printf 'm1p-f1-conflict\n' > "$CLONE/f1.txt"
git -C "$CLONE" commit -qam "base M1P conflict"
M1P=$(git -C "$CLONE" rev-parse HEAD)
push_rewritten_main "$M1P"
git -C "$CLONE" checkout -q feat

assert_refusal_manual "s22a. rewritten base conflict" \
  "base branch main was rewritten (old fork point ${M1:0:7}, new tip ${M1P:0:7}); rebase onto main conflicts" \
  "GIT_EDITOR=true GIT_SEQUENCE_EDITOR=true git rebase --onto $M1P $M1; # resolve conflicts, run GIT_EDITOR=true git rebase --continue, then: fixup-push --resolved" \
  run_fp --onto-base

if GIT_EDITOR=true GIT_SEQUENCE_EDITOR=true git -C "$CLONE" rebase -q --onto "$M1P" "$M1" >/dev/null 2>&1; then
  bad "s22b. expected rebase conflict"
fi
printf 'resolved-f1\n' > "$CLONE/f1.txt"
git -C "$CLONE" add f1.txt
if ! GIT_EDITOR=true git -C "$CLONE" rebase --continue >/dev/null 2>&1; then
  bad "s22b. rebase --continue failed"
  git -C "$CLONE" rebase --abort >/dev/null 2>&1 || true
fi
assert_pushed "s22b. rewritten base conflict manual recovery + --resolved" "resolved" 0 --resolved
grep -qxF "fixup-push: resolved, re-review: f1.txt" <<<"$LAST_OUT" \
  && ok "s22b. rewritten base conflict manual recovery + --resolved: re-review line printed" \
  || bad "s22b. missing re-review (out: $LAST_OUT)"

# s23a. already rebased locally off rewritten base (M1 -> M1') -> plain fixup-push pushes (rebased).
reset_fixture
M0=$(git -C "$CLONE" rev-parse origin/main)
git -C "$CLONE" checkout -q main
printf 'm1-s23a\n' > "$CLONE/m.txt"
git -C "$CLONE" add m.txt
git -C "$CLONE" commit -qm "base M1 s23a"
M1=$(git -C "$CLONE" rev-parse HEAD)
git -C "$CLONE" push -q origin main
git -C "$CLONE" checkout -q -B feat "$M1"
printf 'feat1-v1\n' > "$CLONE/f1.txt"
git -C "$CLONE" commit -qam "first feat commit"
printf 'feat2-v1\n' > "$CLONE/f2.txt"
git -C "$CLONE" commit -qam "second feat commit"
git -C "$CLONE" push -q --force origin feat
git -C "$CLONE" checkout -q --detach "$M0"
printf 'm1p-s23a\n' > "$CLONE/m.txt"
git -C "$CLONE" add m.txt
git -C "$CLONE" commit -qm "base M1P s23a"
M1P=$(git -C "$CLONE" rev-parse HEAD)
push_rewritten_main "$M1P"
git -C "$CLONE" checkout -q feat
git -C "$CLONE" fetch -q origin main
git -C "$CLONE" rebase -q --onto "$M1P" "$M1"
assert_pushed "s23a. rewritten base already rebased cleanly" "rebased" 0

# s23b. origin/main reset backwards from M1 to M0, user ran git rebase --onto M0 M1 -> plain fixup-push pushes (rebased).
reset_fixture
M0=$(git -C "$CLONE" rev-parse origin/main)
git -C "$CLONE" checkout -q main
printf 'm1-s23b\n' > "$CLONE/m.txt"
git -C "$CLONE" add m.txt
git -C "$CLONE" commit -qm "base M1 s23b"
M1=$(git -C "$CLONE" rev-parse HEAD)
git -C "$CLONE" push -q origin main
git -C "$CLONE" checkout -q -B feat "$M1"
printf 'feat1-v1\n' > "$CLONE/f1.txt"
git -C "$CLONE" commit -qam "first feat commit"
git -C "$CLONE" push -q --force origin feat
git -C "$ORIGIN" update-ref refs/heads/main "$M0"
git -C "$CLONE" fetch -q origin main
git -C "$CLONE" rebase -q --onto "$M0" "$M1"
assert_pushed "s23b. rewritten base reset back to M0 and rebased" "rebased" 0

# s24. rewritten base where M1' absorbed F1 -> refused naming rewritten base, refs unchanged.
reset_fixture
M0=$(git -C "$CLONE" rev-parse origin/main)
git -C "$CLONE" checkout -q main
printf 'm1-s24\n' > "$CLONE/m.txt"
git -C "$CLONE" add m.txt
git -C "$CLONE" commit -qm "base M1 s24"
M1=$(git -C "$CLONE" rev-parse HEAD)
git -C "$CLONE" push -q origin main
git -C "$CLONE" checkout -q -B feat "$M1"
printf 'feat1-v1\n' > "$CLONE/f1.txt"
git -C "$CLONE" commit -qam "first feat commit"
git -C "$CLONE" push -q --force origin feat
git -C "$CLONE" checkout -q --detach "$M0"
printf 'feat1-v1\n' > "$CLONE/f1.txt"
git -C "$CLONE" commit -qam "base M1P absorbed F1"
M1P=$(git -C "$CLONE" rev-parse HEAD)
push_rewritten_main "$M1P"
git -C "$CLONE" checkout -q feat

rem_before=$(git -C "$ORIGIN" rev-parse refs/heads/feat)
loc_before=$(git -C "$CLONE" rev-parse HEAD)
out=$(run_fp --onto-base 2>"$WORK/err"); rc=$?
err=$(cat "$WORK/err")
rem_after=$(git -C "$ORIGIN" rev-parse refs/heads/feat)
loc_after=$(git -C "$CLONE" rev-parse HEAD)
lines=$(wc -l < "$WORK/err")
if [ "$rc" -eq 1 ] && [ -z "$out" ] && [ "$lines" -eq 1 ] \
  && grep -qF "fixup-push: refused: base branch main was rewritten (old fork point ${M1:0:7}, new tip ${M1P:0:7}); rebase proof failed" <<<"$err" \
  && [ "$rem_after" = "$rem_before" ] && [ "$loc_after" = "$loc_before" ]; then
  ok "s24. rewritten base absorbed feat commit: refused naming rewritten base, refs unchanged"
else
  bad "s24: rc=$rc out=[$out] err=[$err] rem=$rem_before->$rem_after loc=$loc_before->$loc_after"
fi

# s25. rewritten base security: remote origin/feat already on new base M1', local feat still on old base M1.
reset_fixture
M0=$(git -C "$CLONE" rev-parse origin/main)
git -C "$CLONE" checkout -q main
printf 'm1-s25\n' > "$CLONE/m.txt"
git -C "$CLONE" add m.txt
git -C "$CLONE" commit -qm "base M1 s25"
M1=$(git -C "$CLONE" rev-parse HEAD)
git -C "$CLONE" push -q origin main
git -C "$CLONE" checkout -q -B feat "$M1"
printf 'feat1-v1\n' > "$CLONE/f1.txt"
git -C "$CLONE" commit -qam "first feat commit"
git -C "$CLONE" checkout -q --detach "$M0"
printf 'm1p-s25\n' > "$CLONE/m.txt"
git -C "$CLONE" add m.txt
git -C "$CLONE" commit -qm "base M1P s25"
M1P=$(git -C "$CLONE" rev-parse HEAD)
push_rewritten_main "$M1P"
printf 'feat1-v1\n' > "$CLONE/f1.txt"
git -C "$CLONE" commit -qam "first feat commit"
git -C "$CLONE" push -q --force origin HEAD:refs/heads/feat
git -C "$CLONE" checkout -q feat
assert_refusal "s25. local on old rewritten base while remote on new base" \
  "remote branch has commits not in local (local is not on a later base point than the remote)" \
  run_fp

# s26. diverged ($rebased) manual: text with --onto-base onto_step (non-rewritten and rewritten base).
cat > "$WORK/s26_ed.sh" <<'ED'
#!/bin/bash
printf 'first feat reworded s26\n' > "$1"
ED
chmod +x "$WORK/s26_ed.sh"

reset_fixture
old_base=$(git -C "$CLONE" rev-parse origin/main)
git -C "$CLONE" checkout -q main
printf 's26a-main\n' > "$CLONE/s26a-main.txt"
git -C "$CLONE" add s26a-main.txt
git -C "$CLONE" commit -qm "s26a main move"
git -C "$CLONE" push -q origin main
new_base=$(git -C "$CLONE" rev-parse HEAD)
git -C "$CLONE" checkout -q feat
GIT_SEQUENCE_EDITOR="sed -i '1s/^pick/reword/'" GIT_EDITOR="$WORK/s26_ed.sh" git -C "$CLONE" rebase -q -i "$old_base"
printf 'feat2-s26a-sq\n' > "$CLONE/f2.txt"
git -C "$CLONE" commit -qam "squash! second feat commit"
mb_s26a=$(git -C "$CLONE" merge-base HEAD "$new_base")
old_s26a=$(git -C "$CLONE" rev-parse HEAD)
rem_s26a=$(git -C "$ORIGIN" rev-parse refs/heads/feat)
assert_refusal_manual "s26a. diverged rebased manual: with --onto-base onto_step" \
  "squash! commits need a message edit (set GIT_EDITOR)" \
  "GIT_SEQUENCE_EDITOR=true git rebase -i --autosquash --keep-base $mb_s26a && git diff --quiet $old_s26a HEAD && GIT_EDITOR=true GIT_SEQUENCE_EDITOR=true git rebase $new_base && git push --force-with-lease=refs/heads/feat:$rem_s26a $ORIGIN_URL HEAD:refs/heads/feat" \
  run_fp --onto-base

reset_fixture
M0=$(git -C "$CLONE" rev-parse origin/main)
git -C "$CLONE" checkout -q main
printf 'm1-s26b\n' > "$CLONE/m.txt"
git -C "$CLONE" add m.txt
git -C "$CLONE" commit -qm "base M1 s26b"
M1=$(git -C "$CLONE" rev-parse HEAD)
git -C "$CLONE" push -q origin main
git -C "$CLONE" checkout -q -B feat "$M1"
printf 'feat1-v1\n' > "$CLONE/f1.txt"
git -C "$CLONE" commit -qam "first feat commit"
printf 'feat2-v1\n' > "$CLONE/f2.txt"
git -C "$CLONE" commit -qam "second feat commit"
git -C "$CLONE" push -q --force origin feat
git -C "$CLONE" checkout -q --detach "$M0"
printf 'm1p-s26b\n' > "$CLONE/m.txt"
git -C "$CLONE" add m.txt
git -C "$CLONE" commit -qm "base M1P s26b"
M1P=$(git -C "$CLONE" rev-parse HEAD)
push_rewritten_main "$M1P"
git -C "$CLONE" checkout -q feat
GIT_SEQUENCE_EDITOR="sed -i '1s/^pick/reword/'" GIT_EDITOR="$WORK/s26_ed.sh" git -C "$CLONE" rebase -q -i "$M1"
printf 'feat2-s26b-sq\n' > "$CLONE/f2.txt"
git -C "$CLONE" commit -qam "squash! second feat commit"
old_s26b=$(git -C "$CLONE" rev-parse HEAD)
rem_s26b=$(git -C "$ORIGIN" rev-parse refs/heads/feat)
assert_refusal_manual "s26b. diverged rebased manual: with rewritten --onto-base onto_step" \
  "squash! commits need a message edit (set GIT_EDITOR)" \
  "GIT_SEQUENCE_EDITOR=true git rebase -i --autosquash --keep-base $M1 && git diff --quiet $old_s26b HEAD && GIT_EDITOR=true GIT_SEQUENCE_EDITOR=true git rebase --onto $M1P $M1 && git push --force-with-lease=refs/heads/feat:$rem_s26b $ORIGIN_URL HEAD:refs/heads/feat" \
  run_fp --onto-base

# s27. reworded --dry-run, then reworded + local fixup! + --onto-base.
reset_fixture
old_base=$(git -C "$CLONE" rev-parse origin/main)
git -C "$CLONE" checkout -q main
printf 's27-main\n' > "$CLONE/s27-main.txt"
git -C "$CLONE" add s27-main.txt
git -C "$CLONE" commit -qm "s27 main move"
git -C "$CLONE" push -q origin main
new_base=$(git -C "$CLONE" rev-parse HEAD)
git -C "$CLONE" checkout -q feat
GIT_SEQUENCE_EDITOR="sed -i '1s/^pick/reword/'" GIT_EDITOR="$WORK/s10_ed.sh" git -C "$CLONE" rebase -q -i "$old_base"

rem_before=$(git -C "$ORIGIN" rev-parse refs/heads/feat)
loc_before=$(git -C "$CLONE" rev-parse HEAD)
out=$(run_fp --dry-run 2>&1); rc=$?
rem_after=$(git -C "$ORIGIN" rev-parse refs/heads/feat)
loc_after=$(git -C "$CLONE" rev-parse HEAD)
[ "$rc" -eq 0 ] \
  && grep -qxF "fixup-push: dry run: would push feat ${rem_before:0:7}..${loc_before:0:7} (reworded), lease ${rem_before:0:7}, 0 local-only commit(s) included" <<<"$out" \
  && [ "$rem_after" = "$rem_before" ] && [ "$loc_after" = "$loc_before" ] \
  && ok "s27a. reworded --dry-run: output and refs unchanged" \
  || bad "s27a. dry-run rc=$rc (out: $out)"

printf 'feat2-s27-fix\n' > "$CLONE/f2.txt"
git -C "$CLONE" commit -qam "fixup! second feat commit"
assert_pushed "s27b. reworded + fixup! + --onto-base" "reworded+squash+onto-base ${new_base:0:7}" 1 --onto-base

# s28. squashed --dry-run, squashed + local amend! + --onto-base, and C1 full fold with remote fixup!.
reset_fixture
old_base=$(git -C "$CLONE" rev-parse origin/main)
printf 'feat1-s28-fix\n' > "$CLONE/f1.txt"
git -C "$CLONE" commit -qam "fixup! first feat commit"
git -C "$CLONE" push -q origin feat
git -C "$CLONE" checkout -q main
printf 's28-main\n' > "$CLONE/s28-main.txt"
git -C "$CLONE" add s28-main.txt
git -C "$CLONE" commit -qm "s28 main move"
git -C "$CLONE" push -q origin main
new_base=$(git -C "$CLONE" rev-parse HEAD)
git -C "$CLONE" checkout -q feat
GIT_EDITOR=true GIT_SEQUENCE_EDITOR=true git -C "$CLONE" rebase -q -i --autosquash --keep-base "$old_base"

rem_before=$(git -C "$ORIGIN" rev-parse refs/heads/feat)
loc_before=$(git -C "$CLONE" rev-parse HEAD)
out=$(run_fp --dry-run 2>&1); rc=$?
rem_after=$(git -C "$ORIGIN" rev-parse refs/heads/feat)
loc_after=$(git -C "$CLONE" rev-parse HEAD)
[ "$rc" -eq 0 ] \
  && grep -qxF "fixup-push: dry run: would push feat ${rem_before:0:7}..${loc_before:0:7} (squashed), lease ${rem_before:0:7}, 0 local-only commit(s) included" <<<"$out" \
  && [ "$rem_after" = "$rem_before" ] && [ "$loc_after" = "$loc_before" ] \
  && ok "s28a. squashed --dry-run: output and refs unchanged" \
  || bad "s28a. dry-run rc=$rc (out: $out)"

printf 'feat2-s28-amended\n' > "$CLONE/f2.txt"
git -C "$CLONE" commit -qa -m "amend! second feat commit" -m "second feat amended s28" -m "s28 body"
assert_pushed "s28b. squashed + amend! + --onto-base" "squashed+squash+onto-base ${new_base:0:7}" 1 --onto-base

reset_fixture
printf 'feat1-s28c-fix\n' > "$CLONE/f1.txt"
git -C "$CLONE" commit -qam "fixup! first feat commit"
git -C "$CLONE" push -q origin feat
old_tree=$(git -C "$CLONE" rev-parse "HEAD^{tree}")
git -C "$CLONE" reset -q --soft origin/main
git -C "$CLONE" commit -qm "full fold with remote fixup"
assert_pushed "s28c. C1 single-commit full fold with remote fixup!" "squashed" 0
rem_tree=$(git -C "$ORIGIN" rev-parse "refs/heads/feat^{tree}")
[ "$rem_tree" = "$old_tree" ] && ok "s28c. identical tree" || bad "s28c. tree mismatch"

# s29. #731 review-low coverage.
# s29a: criss-cross merge-base >1 non-B line -> refused ambiguous.
reset_fixture
M0=$(git -C "$CLONE" rev-parse origin/main)
git -C "$CLONE" checkout -q --detach "$M0"
printf 'x-s29a\n' > "$CLONE/x.txt"
git -C "$CLONE" add x.txt
git -C "$CLONE" commit -qm "X s29a"
X=$(git -C "$CLONE" rev-parse HEAD)
git -C "$CLONE" checkout -q --detach "$M0"
printf 'y-s29a\n' > "$CLONE/y.txt"
git -C "$CLONE" add y.txt
git -C "$CLONE" commit -qm "Y s29a"
Y=$(git -C "$CLONE" rev-parse HEAD)
git -C "$CLONE" checkout -q -B main "$X"
git -C "$CLONE" merge -q --no-edit "$Y"
git -C "$CLONE" push -q origin main
git -C "$CLONE" checkout -q -B feat "$Y"
git -C "$CLONE" merge -q --no-edit "$X"
printf 'feat1-s29a\n' > "$CLONE/f1.txt"
git -C "$CLONE" commit -qam "first feat commit"
git -C "$CLONE" push -q --force origin feat
git -C "$CLONE" checkout -q --detach "$M0"
printf 'm1p-s29a\n' > "$CLONE/m.txt"
git -C "$CLONE" add m.txt
git -C "$CLONE" commit -qm "base M1P s29a"
M1P=$(git -C "$CLONE" rev-parse HEAD)
push_rewritten_main "$M1P"
git -C "$CLONE" checkout -q feat
assert_refusal "s29a. criss-cross merge-base with rewritten tip" "ambiguous rewritten-base fork point for main" run_fp --onto-base

# s29a2: negative control — criss-cross merge bases X, Y are BOTH ancestors of new B -> must NOT false-refuse.
reset_fixture
M0=$(git -C "$CLONE" rev-parse origin/main)
git -C "$CLONE" checkout -q --detach "$M0"
printf 'x-s29a2\n' > "$CLONE/x.txt"
git -C "$CLONE" add x.txt
git -C "$CLONE" commit -qm "X s29a2"
X=$(git -C "$CLONE" rev-parse HEAD)
git -C "$CLONE" checkout -q --detach "$M0"
printf 'y-s29a2\n' > "$CLONE/y.txt"
git -C "$CLONE" add y.txt
git -C "$CLONE" commit -qm "Y s29a2"
Y=$(git -C "$CLONE" rev-parse HEAD)
git -C "$CLONE" checkout -q -B main "$X"
git -C "$CLONE" merge -q --no-edit "$Y"
git -C "$CLONE" push -q origin main
git -C "$CLONE" checkout -q --detach "$Y"
git -C "$CLONE" merge -q --no-edit "$X"
M_new=$(git -C "$CLONE" rev-parse HEAD)
push_rewritten_main "$M_new"
git -C "$CLONE" fetch -q origin main
git -C "$CLONE" checkout -q -B feat "$M_new"
printf 'feat1-s29a2\n' > "$CLONE/f1.txt"
git -C "$CLONE" commit -qam "first feat commit"
printf 'feat1-s29a2-fix\n' > "$CLONE/f1.txt"
git -C "$CLONE" commit -qam "fixup! first feat commit"
git -C "$CLONE" push -q --force origin feat
assert_pushed "s29a2. criss-cross merge bases all inside B do not false-refuse" "squash" 0

# s29b: incomparable candidates from two independent rewritten base tips (ff call site).
reset_fixture
M0=$(git -C "$CLONE" rev-parse origin/main)
git -C "$CLONE" checkout -q main
printf 'm1a-s29b\n' > "$CLONE/m1a.txt"
git -C "$CLONE" add m1a.txt
git -C "$CLONE" commit -qm "base M1a s29b"
M1a=$(git -C "$CLONE" rev-parse HEAD)
git -C "$CLONE" push -q origin main
git -C "$CLONE" checkout -q --detach "$M0"
printf 'm1b-s29b\n' > "$CLONE/m1b.txt"
git -C "$CLONE" add m1b.txt
git -C "$CLONE" commit -qm "base M1b s29b"
M1b=$(git -C "$CLONE" rev-parse HEAD)
push_rewritten_main "$M1b"
git -C "$CLONE" fetch -q origin main
git -C "$CLONE" checkout -q -B feat "$M1a"
git -C "$CLONE" merge -q --no-edit "$M1b"
printf 'feat1-s29b\n' > "$CLONE/f1.txt"
git -C "$CLONE" commit -qam "first feat commit"
git -C "$CLONE" push -q --force origin feat
AMB_TIP=$(git -C "$CLONE" rev-parse HEAD)
git -C "$CLONE" checkout -q --detach "$M0"
printf 'm1c-s29b\n' > "$CLONE/m1c.txt"
git -C "$CLONE" add m1c.txt
git -C "$CLONE" commit -qm "base M1c s29b"
M1c=$(git -C "$CLONE" rev-parse HEAD)
push_rewritten_main "$M1c"
git -C "$CLONE" checkout -q feat
assert_refusal "s29b. incomparable rewritten-base candidates (ff path)" "ambiguous rewritten-base fork point for main" run_fp --onto-base

# s29b2: diverged fpR call site -> refused ambiguous.
git -C "$CLONE" checkout -q -B feat "$M1c"
printf 'feat1-s29b-loc\n' > "$CLONE/f1.txt"
git -C "$CLONE" commit -qam "first feat commit"
assert_refusal "s29b2. incomparable rewritten-base candidates (diverged fpR path)" "ambiguous rewritten-base fork point for main" run_fp

# s29b3: diverged fp call site -> refused ambiguous.
git -C "$CLONE" push -q --force origin feat
git -C "$CLONE" checkout -q -B feat "$AMB_TIP"
assert_refusal "s29b3. incomparable rewritten-base candidates (diverged fp path)" "ambiguous rewritten-base fork point for main" run_fp

# s29c: ff branch with R strict ancestor of fp -> ahead counts fp..OLD, not R..OLD.
reset_fixture
M0=$(git -C "$CLONE" rev-parse origin/main)
git -C "$CLONE" checkout -q main
printf 'm1-s29c\n' > "$CLONE/m.txt"
git -C "$CLONE" add m.txt
git -C "$CLONE" commit -qm "base M1 s29c"
M1=$(git -C "$CLONE" rev-parse HEAD)
git -C "$CLONE" push -q origin main
git -C "$CLONE" push -q --force origin "$M0:refs/heads/feat"
git -C "$CLONE" checkout -q -B feat "$M1"
printf 'feat1-s29c\n' > "$CLONE/f1.txt"
git -C "$CLONE" commit -qam "first feat commit"
printf 'feat2-s29c\n' > "$CLONE/f2.txt"
git -C "$CLONE" commit -qam "second feat commit"
git -C "$CLONE" checkout -q --detach "$M0"
printf 'm1p-s29c\n' > "$CLONE/m.txt"
git -C "$CLONE" add m.txt
git -C "$CLONE" commit -qm "base M1P s29c"
M1P=$(git -C "$CLONE" rev-parse HEAD)
push_rewritten_main "$M1P"
git -C "$CLONE" checkout -q feat
assert_pushed "s29c. rewritten base ff branch with R ancestor of fp" "onto-base ${M1P:0:7} from ${M1:0:7}" 2 --onto-base
cnt=$(git -C "$ORIGIN" rev-list --count "refs/heads/main..$LAST_REM_AFTER")
m_txt=$(git -C "$ORIGIN" show "$LAST_REM_AFTER:m.txt")
f1_txt=$(git -C "$ORIGIN" show "$LAST_REM_AFTER:f1.txt")
f2_txt=$(git -C "$ORIGIN" show "$LAST_REM_AFTER:f2.txt")
[ "$cnt" -eq 2 ] && [ "$m_txt" = "m1p-s29c" ] && [ "$f1_txt" = "feat1-s29c" ] && [ "$f2_txt" = "feat2-s29c" ] \
  && ok "s29c. rewritten base ff branch with R ancestor of fp: commit count and content verified" \
  || bad "s29c. cnt=$cnt m=[$m_txt] f1=[$f1_txt] f2=[$f2_txt]"

# s29d: cannot determine fork point for main refusal when R and fp are incomparable ancestors of OLD.
reset_fixture
M0=$(git -C "$CLONE" rev-parse origin/main)
git -C "$CLONE" checkout -q main
printf 'm1-s29d\n' > "$CLONE/m.txt"
git -C "$CLONE" add m.txt
git -C "$CLONE" commit -qm "base M1 s29d"
M1=$(git -C "$CLONE" rev-parse HEAD)
git -C "$CLONE" push -q origin main
git -C "$CLONE" checkout -q -B feat "$M0"
printf 'feat1-s29d\n' > "$CLONE/f1.txt"
git -C "$CLONE" commit -qam "first feat commit"
git -C "$CLONE" push -q --force origin feat
git -C "$CLONE" merge -q --no-edit "$M1"
git -C "$CLONE" checkout -q --detach "$M0"
printf 'm1p-s29d\n' > "$CLONE/m.txt"
git -C "$CLONE" add m.txt
git -C "$CLONE" commit -qm "base M1P s29d"
M1P=$(git -C "$CLONE" rev-parse HEAD)
push_rewritten_main "$M1P"
git -C "$CLONE" checkout -q feat
assert_refusal "s29d. R and fp incomparable ancestors of OLD" "cannot determine fork point for main" run_fp --onto-base

# s29e: plain squash without --onto-base on a rewritten base using --keep-base "$range_base".
reset_fixture
M0=$(git -C "$CLONE" rev-parse origin/main)
git -C "$CLONE" checkout -q --detach "$M0"
printf 'side-s29e\n' > "$CLONE/side.txt"
git -C "$CLONE" add side.txt
git -C "$CLONE" commit -qm "side s29e"
SIDE=$(git -C "$CLONE" rev-parse HEAD)
git -C "$CLONE" checkout -q main
printf 'm1a-s29e\n' > "$CLONE/m.txt"
git -C "$CLONE" add m.txt
git -C "$CLONE" commit -qm "main m1a s29e"
git -C "$CLONE" merge -q --no-ff --no-edit "$SIDE"
M1=$(git -C "$CLONE" rev-parse HEAD)
git -C "$CLONE" push -q origin main
git -C "$CLONE" checkout -q -B feat "$M1"
printf 'feat1-s29e-v1\n' > "$CLONE/f1.txt"
git -C "$CLONE" commit -qam "first feat commit"
printf 'feat2-s29e-v1\n' > "$CLONE/f2.txt"
git -C "$CLONE" commit -qam "second feat commit"
printf 'feat1-s29e-v2\n' > "$CLONE/f1.txt"
git -C "$CLONE" commit -qam "fixup! first feat commit"
git -C "$CLONE" push -q --force origin feat
old_tree=$(git -C "$CLONE" rev-parse "HEAD^{tree}")
git -C "$CLONE" checkout -q --detach "$M0"
printf 'm1p-s29e\n' > "$CLONE/m.txt"
git -C "$CLONE" add m.txt
git -C "$CLONE" commit -qm "base M1P s29e"
M1P=$(git -C "$CLONE" rev-parse HEAD)
push_rewritten_main "$M1P"
git -C "$CLONE" checkout -q feat
assert_pushed "s29e. plain squash without --onto-base on rewritten base" "squash" 0
rem_tree=$(git -C "$ORIGIN" rev-parse "refs/heads/feat^{tree}")
parent2=$(git -C "$ORIGIN" rev-parse "${LAST_REM_AFTER}~2")
cnt=$(git -C "$ORIGIN" rev-list --count "${M1}..${LAST_REM_AFTER}")
m_txt=$(git -C "$ORIGIN" show "${LAST_REM_AFTER}:m.txt")
f1_txt=$(git -C "$ORIGIN" show "${LAST_REM_AFTER}:f1.txt")
subjs=$(git -C "$ORIGIN" log --format=%s "${M1}..${LAST_REM_AFTER}")
[ "$rem_tree" = "$old_tree" ] && [ "$parent2" = "$M1" ] && [ "$cnt" -eq 2 ] \
  && [ "$m_txt" = "m1a-s29e" ] && [ "$f1_txt" = "feat1-s29e-v2" ] \
  && ! grep -q 'fixup!' <<<"$subjs" \
  && ok "s29e. plain squash preserved rewritten merge base M1 and folded fixup" \
  || bad "s29e. tree=$rem_tree/$old_tree parent2=$parent2/$M1 cnt=$cnt m=[$m_txt] f1=[$f1_txt] subjs=[$subjs]"

exit $fail
