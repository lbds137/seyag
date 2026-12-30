#!/bin/bash
# Fixture check for cwd-drift-guard.sh — run after ANY edit to the hook.
# Asserts the exit-code table over the shapes that matter: a bare git command
# whose pathspec exists only from the repo root, run from a drifted subdir
# cwd, blocks (exit 2); everything else (git -C, at-root, pnpm, no pathspec,
# a path that exists from the cwd, a skipped token class) passes.
#
# The hook asks the FILESYSTEM whether a path exists from the cwd or from the
# root, so this probe builds a real fixture repo in a temp dir (removed on
# exit):
#
#   root/NOTES.md  root/src/a.py  root/docs/x.md  root/.github/ci.yml
#   root/pkg/sub/local.txt  root/pkg/other/docs/y.md (a name in BOTH places;
#   it lives under pkg/other, not pkg/sub, because a pkg/sub/docs would make
#   `git add docs/x.md` from pkg/sub a both-places name too)
#   plus root entries named `~tilde`, `:magic`, `docs*`, `-dash`, so the
#   skipped-token cases pass ONLY because of the skip rule, not because the
#   name is missing from the root.
#   wt/ is a linked worktree of root.
#   The stray-copy section adds pkg/stray/docs/x.md (untracked, shadowing the
#   tracked root docs/x.md) and pkg/kept/docs/x.md (the same path, tracked).
#
# Ported from the source project's .claude/hooks/cwd-drift-guard.probe.sh. Its 22 tracker
# cases are dropped with the tracker rule; its folder-list case (.github) is
# kept as a dot-directory case.
#
# Usage: hooks/cwd-drift-guard.probe.sh   (from anywhere)

set -uo pipefail
# Hooks run here directly, not via run.sh: keep bytecode out of hooks/lib.
export PYTHONDONTWRITEBYTECODE=1

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
HOOK="$SCRIPT_DIR/cwd-drift-guard.sh"

TMP=$(mktemp -d) || { echo "FAIL [setup]: mktemp"; exit 1; }
trap 'rm -rf "$TMP"' EXIT
# Hermetic: git must not find a repo above the fixture (the temp dir could sit
# inside one), so a "not a repo" case means what it says.
export GIT_CEILING_DIRECTORIES="$TMP"
export XDG_STATE_HOME="$TMP/state"
ROOT="$TMP/root"
SUB="$ROOT/pkg/sub"
WT="$TMP/wt"
WT2="$TMP/wt2"
NOREPO="$TMP/norepo"

mkdir -p "$ROOT/src" "$ROOT/docs" "$ROOT/.github" "$SUB" "$ROOT/pkg/other/docs" \
  "$ROOT/~tilde" "$ROOT/docs*" "$NOREPO"
echo a >"$ROOT/src/a.py"
echo x >"$ROOT/docs/x.md"
echo n >"$ROOT/NOTES.md"
echo c >"$ROOT/.github/ci.yml"
echo m >"$ROOT/:magic"
echo d >"$ROOT/-dash"
echo l >"$SUB/local.txt"
echo s >"$ROOT/pkg/other/docs/y.md"
echo o >"$ROOT/pkg/other/o.txt"
git init -q "$ROOT" >/dev/null 2>&1
git -C "$ROOT" add -A >/dev/null 2>&1
git -C "$ROOT" -c user.email=probe@example.invalid -c user.name=probe \
  commit -q -m init >/dev/null 2>&1
git -C "$ROOT" worktree add -q -b probe-fixture "$WT" >/dev/null 2>&1
git -C "$ROOT" worktree add -q -b probe-fixture-2 "$WT2" >/dev/null 2>&1

if [ ! -e "$WT/.git" ] || [ ! -e "$WT/docs/x.md" ] || [ ! -d "$WT/pkg/sub" ] || [ ! -e "$WT2/.git" ]; then
  # Without the fixture every case below would pass or fail for the wrong
  # reason.
  echo "FAIL [setup]: could not build the fixture repo and worktree"
  exit 1
fi

fail=0
count=0
# check <expected-exit> <label> <command> <cwd|__NONE__>
# TOOL=<name> in the caller's environment overrides tool_name (default Bash).
# SESSION=<id> overrides session_id (default probe-<count>; __NONE__ omits it).
# AGENT=<id> sets agent_id (default __NONE__, which omits it).
# SYG_CWD_DRIFT_WORKTREE=<val> forwards the worktree toggle to the hook.
check() {
  local expected="$1" label="$2" cmd="$3" cwd="$4" tool="${TOOL:-Bash}" sess="${SESSION:-probe-$count}" agent="${AGENT:-__NONE__}" payload got
  # The command reaches jq on stdin, not argv, so a case past 128 KiB is not capped by exec.
  if [ "$cwd" = "__NONE__" ]; then
    payload=$(printf '%s' "$cmd" | jq -Rs --arg t "$tool" '{tool_name:$t,tool_input:{command:.}}')
  elif [ "$sess" = "__NONE__" ]; then
    payload=$(printf '%s' "$cmd" | jq -Rs --arg t "$tool" --arg d "$cwd" \
      '{tool_name:$t,tool_input:{command:.},cwd:$d}')
  elif [ "$agent" = "__NONE__" ]; then
    payload=$(printf '%s' "$cmd" | jq -Rs --arg t "$tool" --arg d "$cwd" --arg s "$sess" \
      '{tool_name:$t,tool_input:{command:.},cwd:$d,session_id:$s}')
  else
    payload=$(printf '%s' "$cmd" | jq -Rs --arg t "$tool" --arg d "$cwd" --arg s "$sess" --arg a "$agent" \
      '{tool_name:$t,tool_input:{command:.},cwd:$d,session_id:$s,agent_id:$a}')
  fi
  # Ambient SYG_CWD_DRIFT_WORKTREE must not leak into rows: force-clear it,
  # except the toggle row (TOGGLE_OFF=1) which pins the =0 opt-out.
  if [ "${TOGGLE_OFF:-0}" = 1 ]; then
    printf '%s' "$payload" | SYG_CWD_DRIFT_WORKTREE=0 bash "$HOOK" >/dev/null 2>&1
  else
    printf '%s' "$payload" | env -u SYG_CWD_DRIFT_WORKTREE bash "$HOOK" >/dev/null 2>&1
  fi
  got=$?
  count=$((count + 1))
  if [ "$got" != "$expected" ]; then
    echo "FAIL [$got≠$expected]: $label"
    fail=1
  else
    echo "ok   [$got]: $label"
  fi
}

# --- The core rule --------------------------------------------------------
check 2 "drift + root-relative dir pathspec" "git add docs/x.md" "$SUB"
check 2 "drift + bare root-file pathspec (NOTES.md)" "git add NOTES.md" "$SUB"
check 2 "drift pathspec on the line after another command" $'ls\ngit add docs/x.md' "$SUB"
check 2 "drift + dot-directory pathspec (.github)" "git add .github/ci.yml" "$SUB"
check 2 "drift one level down (pkg/other) + root pathspec" "git add src/a.py" "$ROOT/pkg/other"
check 2 "a path naming the drifted dir itself from inside it" "git add pkg/sub/local.txt" "$SUB"
check 0 "drift + path that exists from the cwd" "git add local.txt" "$SUB"
check 0 "a name existing in BOTH the cwd and the root" "git add docs/y.md" "$ROOT/pkg/other"
check 0 "a name existing in NEITHER place" "git add nowhere.txt" "$SUB"
check 0 "shell at repo root (no drift)" "git add docs/x.md" "$ROOT"
check 0 "git -C is root-anchored" "git -C $ROOT add docs/x.md" "$SUB"
check 0 "git -C \"\$(git rev-parse --show-toplevel)\" (the banner's fix)" \
  "git -C \"\$(git rev-parse --show-toplevel)\" add docs/x.md" "$SUB"
check 0 "pnpm from a subdir is legitimate" "pnpm --filter x test" "$SUB"
check 0 "git status (no pathspec)" "git status" "$SUB"
check 0 "git log (no pathspec)" "git log --oneline -5" "$SUB"
check 0 "not a repo" "git add docs/x.md" "$NOREPO"
check 0 "no cwd in payload (fail-safe)" "git add docs/x.md" "__NONE__"
check 0 "empty cwd in payload (fail-safe)" "git add docs/x.md" ""
TOOL=Read check 0 "non-Bash tool" "git add docs/x.md" "$SUB"

# --- `--` and positional words -------------------------------------------
check 2 "tokens after -- are pathspecs" "git checkout -- docs/x.md" "$SUB"
check 2 "a ref before -- does not hide the path after it" "git log main -- docs/x.md" "$SUB"
check 0 "after --, a path that exists from the cwd" "git checkout -- local.txt" "$SUB"

# --- Commit messages and quoting -----------------------------------------
check 0 "path-like text only INSIDE a quoted commit message" \
  "git commit -m \"update docs/x.md\"" "$SUB"
check 0 "an unquoted one-word -m message is not a path" "git commit -m docs" "$SUB"
check 0 "-am clusters: the message word is not a path" "git commit -am NOTES.md" "$SUB"
check 0 "a quoted pathspec is not judged (quote-stripped scan)" "git add \"docs/x.md\"" "$SUB"
# Two apostrophes STRADDLING a real pathspec. A naive two-pass quote strip
# pairs them and deletes the pathspec between; the shared scanner does not.
check 2 "apostrophes straddling a real pathspec" \
  "git commit -m \"it's\" && git add docs/x.md && echo \"don't\"" "$SUB"
check 0 "apostrophes, and the only path is inside quotes" \
  "git commit -m \"it's docs/x.md\" && echo \"don't\"" "$SUB"
check 0 "a heredoc commit message body is not scanned" \
  "git commit -F - <<'EOF'
git add docs/x.md
EOF" "$SUB"
check 2 "a comment-hidden opener does not swallow git add" \
  $'# <<x\ngit add docs/x.md\nx' "$SUB"
check 2 "a quote-hidden opener does not swallow git add" \
  $'echo "<<x"\ngit add docs/x.md\nx' "$SUB"
# An odd quote: bash skips a comment and runs the lines before an open quote.
check 2 "git add behind a comment with an apostrophe" $'# it\'s\ngit add docs/x.md' "$SUB"
check 2 "git add before a line that opens a quote" $'git add docs/x.md\necho "open' "$SUB"
check 2 "git add before a cd that opens a quote" $'git add docs/x.md\ncd "open' "$SUB"
check 2 "git add after an escaped quote in \$'...'" $'echo $\'it\\\'s\'\ngit add docs/x.md' "$SUB"
check 2 "git add after an apostrophe in a quoted substitution" $'x="$(echo "it\'s")"\ngit add docs/x.md' "$SUB"
check 2 "git add beside a heredoc message with an apostrophe, before an open quote" \
  $'git commit -m "$(cat <<\'EOF\'\nit\'s x\nEOF\n)" && git add docs/x.md\necho "open' "$SUB"
check 0 "git add on the line that opens a quote" $'git add docs/x.md; echo "open' "$SUB"
check 0 "git add after the line that opens a quote" $'echo "open\ngit add docs/x.md' "$SUB"
check 0 "quoted git add behind a comment with an apostrophe" $'# it\'s\necho "git add docs/x.md"' "$SUB"
check 0 "quoted git add before a line that opens a quote" $'echo "git add docs/x.md"\necho "open' "$SUB"

# --- Case and anchor flags -----------------------------------------------
check 2 "uppercase GIT is still detected" "GIT ADD docs/x.md" "$SUB"
check 0 "uppercase but root-anchored is exempt" "GIT -C $ROOT add docs/x.md" "$SUB"
check 0 "--git-dir is exempt" "git --git-dir=$ROOT/.git add docs/x.md" "$SUB"
check 0 "uppercase --git-dir (separate value) is exempt" "GIT --git-dir $ROOT/.git add docs/x.md" "$SUB"
# `-c key=val` overrides config and anchors nothing; folding it into `-C`
# would silently exempt a live shape.
check 2 "config -c does NOT exempt (it anchors nothing)" "git -c core.pager=cat add docs/x.md" "$SUB"
check 2 "uppercase GIT -c also does NOT exempt" "GIT -c core.pager=cat add docs/x.md" "$SUB"
check 2 "--git-directory is NOT --git-dir" "git --git-directory=x add docs/x.md" "$SUB"
# Quoted text merely CONTAINING the anchor flag must not exempt the real
# invocation beside it.
check 2 "quoted \"git -C\" does not exempt real drift" \
  "git commit -m \"see git -C /somewhere\" && git add docs/x.md" "$SUB"
check 2 "an anchored git earlier in the chain does not exempt a bare one" \
  "git -C $ROOT status && git add docs/x.md" "$SUB"

# --- Skipped token classes (each root entry exists, so only the skip allows)
check 0 "glob token is skipped" "git add docs*/x.md" "$SUB"
check 0 "absolute token is skipped" "git add $ROOT/docs/x.md" "$SUB"
check 0 "~ token is skipped" "git add ~tilde" "$SUB"
check 0 ": pathspec magic is skipped" "git add :magic" "$SUB"
check 0 "- token after -- is skipped" "git add -- -dash" "$SUB"
check 0 ". and .. tokens are skipped" "git add . ../../docs/x.md" "$SUB"
check 0 "unexpanded variable is skipped" "git add \$F/x.md" "$SUB"
check 0 "a redirection target is not a pathspec" "git diff > NOTES.md" "$SUB"
check 0 "a 2>&1 redirection does not split the command" "git status 2>&1" "$SUB"

# --- Command position and wrappers ---------------------------------------
check 2 "an env-assignment prefix does not hide git" "GIT_PAGER=cat git diff docs/x.md" "$SUB"
check 2 "timeout <n> git … is still git" "timeout 60 git add docs/x.md" "$SUB"
check 2 "git inside an unquoted substitution runs in the same cwd" \
  "x=\$(git ls-files docs) && echo \$x" "$SUB"
check 2 "git later in a pipeline" "echo hi | git hash-object --stdin docs/x.md" "$SUB"
check 0 "a git word that is only an echo argument" "echo git add docs/x.md" "$SUB"

# --- A `cd` inside the command -------------------------------------------
check 2 "cd into a subdir, then a root-relative git pathspec later in the chain" \
  "cd pkg/sub && git add docs/x.md" "$ROOT"
check 2 "cd into a subdir, tests, then git checkout -- <root path>" \
  "cd pkg/other && ls && git checkout -- src/a.py" "$ROOT"
check 0 "cd then git -C is still root-anchored" \
  "cd pkg/sub && git -C $ROOT checkout -- docs/x.md" "$ROOT"
check 0 "cd then a chain with no git step at all" "cd pkg/sub && ls" "$ROOT"
check 2 "a relative cd through .. still resolves to the drifted dir" \
  "cd ../other && git checkout -- src/a.py" "$SUB"
check 0 "cd to the repo root by absolute path self-corrects" "cd $ROOT && git add docs/x.md" "$SUB"
check 0 "cd to the root by a variable (unresolvable) allows" "cd \"\$ROOT_DIR\" && git add docs/x.md" "$SUB"
check 0 "cd out of the repo entirely is not this hook's concern" \
  "cd $NOREPO && git add docs/x.md" "$SUB"
# The separator strip before the classification is blind to escaping; the
# hook must fall open rather than compute a truncated cwd. The cwd is drifted
# so a 0 cannot come from the no-drift exit.
check 0 "an escaped separator in a cd target falls open" \
  "cd foo\\&bar && git add docs/x.md" "$SUB"
check 0 "a cd later in the chain stops the scan" "ls && cd $ROOT && git add docs/x.md" "$SUB"
check 0 "a subshell cd stops the scan" "(cd $ROOT && git add docs/x.md)" "$SUB"
# A leading cd on its own line (or after blank and comment lines) is read like
# one on the first line; a cd later in the text still stops the scan.
check 2 "cd on its own line, then a root-only path" $'cd .\ngit add docs/x.md' "$SUB"
check 2 "a root-only git step before a cd on its own line" $'git add docs/x.md\ncd /tmp' "$SUB"
check 2 "cd with && on the first line, then an echo line" $'cd pkg/sub && git add docs/x.md\necho a' "$ROOT"
check 2 "comment and blank lines before a leading cd" $'# note\n\ncd pkg/sub\ngit add docs/x.md' "$ROOT"
check 2 "a root-only git step before a cd to a literal quoted variable" $'git add docs/x.md\ncd "$V"' "$SUB"
check 0 "cd to the expanded repo root on its own line" "cd $ROOT"$'\n'"git add docs/x.md" "$SUB"
check 0 "cd to a literal quoted variable on its own line" "cd \"\$V\""$'\n'"git add docs/x.md" "$SUB"
check 0 "cd to a literal unquoted variable on its own line" "cd \$V"$'\n'"git add docs/x.md" "$SUB"
check 0 "cd to a command substitution on its own line" "cd \$(git rev-parse --show-toplevel)"$'\n'"git add docs/x.md" "$SUB"
check 0 "a cd in a subshell is not a leading cd" "(cd pkg/sub && true); git add docs/x.md" "$ROOT"
check 0 "a later cd on its own line still stops the scan" \
  "cd pkg/sub"$'\n'"ls"$'\n'"cd $ROOT"$'\n'"git add docs/x.md" "$ROOT"

# --- Stray copies ----------------------------------------------------------
# pkg/stray/docs/x.md is an UNTRACKED leftover of a drifted write, shadowing
# the tracked root docs/x.md; pkg/kept/docs/x.md is the same path TRACKED on
# purpose. Added after the fixture commit, so the tracked/untracked split is real.
# pkg/stray also holds a tracked keep.txt: a stray only counts inside a folder that
# already has tracked files. pkg/new has none (a package being scaffolded).
mkdir -p "$ROOT/pkg/stray/docs" "$ROOT/pkg/kept/docs" "$ROOT/pkg/new/docs"
echo stray >"$ROOT/pkg/stray/docs/x.md"
echo stray >"$ROOT/pkg/stray/NOTES.md"
echo keep >"$ROOT/pkg/stray/keep.txt"
echo kept >"$ROOT/pkg/kept/docs/x.md"
echo scaffold >"$ROOT/pkg/new/docs/x.md"
git -C "$ROOT" add pkg/kept/docs/x.md pkg/stray/keep.txt >/dev/null 2>&1
git -C "$ROOT" -c user.email=probe@example.invalid -c user.name=probe \
  commit -q -m kept >/dev/null 2>&1
echo s >"$ROOT/scratch.txt"; echo s >"$ROOT/pkg/stray/scratch.txt"   # untracked in both places
check 2 "an untracked stray shadowing a tracked root file blocks" "git add docs/x.md" "$ROOT/pkg/stray"
check 2 "a single-component stray (NOTES.md) blocks" "git add NOTES.md" "$ROOT/pkg/stray"
check 2 "a directory token holding a stray blocks" "git add docs" "$ROOT/pkg/stray"
check 2 "a read that would silently answer about the stray (git diff) blocks" "git diff docs/x.md" "$ROOT/pkg/stray"
check 0 "the same path tracked in the subdir too is intended" "git add docs/x.md" "$ROOT/pkg/kept"
check 0 "a folder with no tracked files (scaffolding) never counts as a stray" "git add docs/x.md" "$ROOT/pkg/new"
check 0 "untracked in both places is not a stray" "git add scratch.txt" "$ROOT/pkg/stray"
check 0 "an untracked new file with no root counterpart passes" "git add docs/new.md" "$ROOT/pkg/stray"
echo new >"$ROOT/pkg/stray/docs/new.md"
check 0 "…and still passes once the new file exists" "git add docs/new.md" "$ROOT/pkg/stray"
# A git that fails the ROOT-side ls-files must not turn "can't tell" into a block.
REAL_GIT=$(command -v git); FAKE="$TMP/fakebin"; mkdir -p "$FAKE"
cat >"$FAKE/git" <<EOF
#!/bin/bash
if [ "\$1" = "-C" ] && [ "\$2" = "$ROOT" ] && [ "\$3" = "ls-files" ]; then exit 128; fi
exec "$REAL_GIT" "\$@"
EOF
chmod +x "$FAKE/git"
PATH="$FAKE:$PATH" check 0 "a failing root-side git check allows (never adds a block)" "git add docs/x.md" "$ROOT/pkg/stray"

# --- Worktrees -----------------------------------------------------------
# A linked worktree's root is its own toplevel, so a root-relative pathspec
# from there resolves exactly as it does from the main checkout's root.
check 0 "a worktree ROOT is a git toplevel, not drift" "git diff docs/x.md" "$WT"
check 2 "a subdir INSIDE a worktree is still drift" "git add docs/x.md" "$WT/pkg/sub"

# --- Linked worktree state-changing git subcommands (warn-once) ----------
# A bare state-changing git command landing in a linked worktree blocks once
# per (session_id, effective_cwd), naming both trees, the branch, and the repair.
SESSION=s-escape check 2 "linked worktree: bare git commit blocks on first call" "git commit -m x" "$WT"
SESSION=s-escape check 0 "linked worktree: bare git commit allows on second call (warn-once)" "git commit -m x" "$WT"
SESSION=s-escape check 0 "linked worktree: later state-changing subcommand in same cwd+session allows" "git push" "$WT"

count=$((count + 1))
if [ -f "$XDG_STATE_HOME/seyag/cwd-drift-guard/s-escape" ] \
  && [ "$(cat "$XDG_STATE_HOME/seyag/cwd-drift-guard/s-escape")" = "$WT" ]; then
  echo "ok   [state]: state file records a warned effective cwd ($WT)"
else
  echo "FAIL [state]: state file missing or wrong content for s-escape"
  fail=1
fi

SESSION=s-escape check 2 "linked worktree: switching to another worktree in same session warns again" "git commit -m x" "$WT2"
SESSION=s-escape check 0 "linked worktree: second call in second worktree allows" "git commit -m x" "$WT2"
SESSION=s-escape check 0 "linked worktree: returning to an already-warned worktree allows" "git commit -m x" "$WT"
SESSION=s-escape check 2 "linked worktree: subdir inside worktree is a distinct effective cwd and warns" "git commit -m x" "$WT/pkg/sub"
SESSION=s-other  check 2 "linked worktree: a different session id warns independently" "git commit -m x" "$WT"

# Parallel subagent workers share session_id but carry distinct agent_id values:
AGENT=wa SESSION=s-par check 2 "parallel workers: agent A blocks in WT" "git commit -m x" "$WT"
AGENT=wa SESSION=s-par check 0 "agent A second call allows" "git commit -m x" "$WT"
AGENT=wb SESSION=s-par check 2 "parallel workers: agent B blocks in WT2 independently" "git commit -m x" "$WT2"
AGENT=wb SESSION=s-par check 0 "agent B second call allows" "git commit -m x" "$WT2"
AGENT=wa SESSION=s-par check 0 "agent A still allows after B's warn" "git commit -m x" "$WT"

# A stated absolute `cd <worktree>` passes and is recorded as known:
SESSION=s-cd check 0 "cd <worktree> && git commit from main checkout allows on the first call" "cd $WT && git commit -m x" "$ROOT"
SESSION=s-cd check 0 "then a bare git commit in that worktree allows (recorded as known)" "git commit -m x" "$WT"
# A relative leading cd lands where the drifted directory says, so it still warns:
SESSION=s-relcd check 2 "a relative leading cd into a worktree blocks" "cd wt && git commit -m x" "$TMP"
SESSION=s-relcd check 0 "a relative leading cd into a worktree blocks only once" "cd wt && git commit -m x" "$TMP"
# A stated absolute cd on its own line is recorded like one on the first line:
SESSION=s-cdline check 0 "cd <worktree> on its own line, then git commit from the main checkout allows" "cd $WT"$'\n'"git commit -m x" "$ROOT"
SESSION=s-cdline check 0 "then a bare git commit in that worktree allows (recorded as known)" "git commit -m x" "$WT"
check 2 "absolute cd into a worktree subdir with a root-only pathspec still blocks" "cd $WT/pkg/sub && git add docs/x.md" "$ROOT"

# The memo is a set: every warned directory stays known.
SESSION=s-alt check 2 "alternating worktrees: first call in WT blocks" "git commit -m x" "$WT"
SESSION=s-alt check 2 "alternating worktrees: first call in WT2 blocks" "git commit -m x" "$WT2"
SESSION=s-alt check 0 "alternating worktrees: back in WT allows" "git commit -m x" "$WT"
SESSION=s-alt check 0 "alternating worktrees: back in WT2 allows" "git commit -m x" "$WT2"

for par_wt in "$WT" "$WT2"; do
  jq -nc --arg d "$par_wt" '{tool_name:"Bash",tool_input:{command:"git commit -m x"},cwd:$d,session_id:"s-parallel"}' \
    | env -u SYG_CWD_DRIFT_WORKTREE bash "$HOOK" >/dev/null 2>&1 &
done
wait
count=$((count + 1))
if grep -qxF "$WT" "$XDG_STATE_HOME/seyag/cwd-drift-guard/s-parallel" \
  && grep -qxF "$WT2" "$XDG_STATE_HOME/seyag/cwd-drift-guard/s-parallel"; then
  echo "ok   [state]: two parallel warnings both stay in the state file"
else
  echo "FAIL [state]: two parallel warnings both stay in the state file"
  fail=1
fi

mkdir -p "$XDG_STATE_HOME/seyag/cwd-drift-guard"
echo "$WT" >"$XDG_STATE_HOME/seyag/cwd-drift-guard/s-oneline"
SESSION=s-oneline check 0 "an older one-line state file naming WT allows there" "git commit -m x" "$WT"
SESSION=s-oneline check 2 "an older one-line state file naming WT blocks in WT2" "git commit -m x" "$WT2"
SESSION=s-oneline check 0 "an older one-line state file: WT2 blocks only once" "git commit -m x" "$WT2"

# --- Nested `git worktree add` from inside a linked worktree --------------
check 2 "nested add: relative path under .claude/worktrees" "git worktree add .claude/worktrees/x" "$WT"
check 2 "nested add: -b <branch> <relative path> <start>" "git worktree add -b b1 sub/x origin/main" "$WT"
check 2 "nested add: after a stated cd" "cd $WT && git worktree add -b b1 sub/x" "$WT"
SESSION=s-nest check 2 "nested add: first call blocks" "git worktree add sub/x" "$WT"
SESSION=s-nest check 2 "nested add: the repeat blocks too (not warn-once)" "git worktree add sub/x" "$WT"
check 2 "nested add: --reason value and -- are not the path" "git worktree add --lock --reason why -- sub/x" "$WT"
check 2 "nested add: a -B value and a redirect are not the path" "git worktree add -B b1 2>err.log sub/x" "$WT"
check 2 "nested add: from a worktree subdir, landing inside the worktree" "git worktree add ../x" "$WT/pkg/sub"
check 0 "nested add: an absolute path allows" "git worktree add $WT/sub/x" "$WT"
check 0 "nested add: ../x from the worktree root allows" "git worktree add ../x" "$WT"
check 0 "nested add: git -C <main> allows" "git -C $ROOT worktree add sub/x" "$WT"
check 0 "nested add: the same relative add from the main checkout allows" "git worktree add .claude/worktrees/x" "$ROOT"
check 0 "nested add: git worktree list allows" "git worktree list" "$WT"
check 0 "nested add: a quoted path is skipped" "git worktree add \"sub/x\"" "$WT"
check 0 "nested add: a \$ path is skipped" "git worktree add sub/\$N" "$WT"
check 0 "nested add: a glob path is skipped" "git worktree add sub/x*" "$WT"
check 0 "nested add: a ~ path is skipped" "git worktree add ~/x" "$WT"
check 0 "nested add: a blank-escape path is skipped" "git worktree add sub/a\\ b" "$WT"
TOGGLE_OFF=1 check 0 "nested add: SYG_CWD_DRIFT_WORKTREE=0 disables the rule" "git worktree add sub/x" "$WT"

NEST_BANNER=$(jq -nc --arg d "$WT" \
  '{tool_name:"Bash",tool_input:{command:"git worktree add sub/x"},cwd:$d,session_id:"s-nest-banner"}' \
  | env -u SYG_CWD_DRIFT_WORKTREE bash "$HOOK" 2>&1 >/dev/null)
NEST_BANNER_RC=$?
count=$((count + 1))
if [ "$NEST_BANNER_RC" = 2 ] \
  && grep -qF 'CWD-DRIFT GUARD — nested worktree add blocked' <<<"$NEST_BANNER" \
  && grep -qF "$WT/sub/x" <<<"$NEST_BANNER" \
  && grep -qF "git -C \"$(realpath "$ROOT")\" worktree add" <<<"$NEST_BANNER"; then
  echo "ok   [banner]: nested-add message names the landing path and the main tree"
else
  echo "FAIL [banner]: nested-add message missing required fields (rc=$NEST_BANNER_RC)"
  fail=1
fi

# The shared argv parser: long-option prefixes, attached values, -h.
REAS_BANNER=$(jq -nc --arg d "$WT" \
  '{tool_name:"Bash",tool_input:{command:"git worktree add --lock --reas why sub/x"},cwd:$d,session_id:"s-reas"}' \
  | env -u SYG_CWD_DRIFT_WORKTREE bash "$HOOK" 2>&1 >/dev/null)
REAS_BANNER_RC=$?
count=$((count + 1))
if [ "$REAS_BANNER_RC" = 2 ] && grep -qE 'path given: +sub/x$' <<<"$REAS_BANNER"; then
  echo "ok   [banner]: nested add: an abbreviated --reason keeps its value out of the path"
else
  echo "FAIL [banner]: nested add: an abbreviated --reason keeps its value out of the path (rc=$REAS_BANNER_RC)"
  fail=1
fi
check 2 "nested add: --reason=<value> blocks" "git worktree add --lock --reason=why sub/x" "$WT"
check 0 "nested add: -h prints help and allows" "git worktree add -h sub/x" "$WT"

# The landing is computed physically, from git's root and prefix.
ln -s "$WT/pkg/sub" "$TMP/link-sub"
ln -s "$WT" "$TMP/link-root"
check 2 "nested add: ../x from a symlink to a worktree subdir, landing inside" "git worktree add ../x" "$TMP/link-sub"
check 0 "nested add: ../x from a symlink to the worktree root allows" "git worktree add ../x" "$TMP/link-root"

SESSION=__NONE__ check 0 "a stated absolute cd with no session_id allows" "cd $WT && git commit -m x" "$ROOT"

BOTH_BANNER=$(jq -nc --arg d "$WT/pkg/sub" \
  '{tool_name:"Bash",tool_input:{command:"git worktree add sub/x && git add docs/x.md"},cwd:$d,session_id:"s-both"}' \
  | env -u SYG_CWD_DRIFT_WORKTREE bash "$HOOK" 2>&1 >/dev/null)
BOTH_BANNER_RC=$?
count=$((count + 1))
if [ "$BOTH_BANNER_RC" = 2 ] \
  && grep -qF 'CWD-DRIFT GUARD — command blocked' <<<"$BOTH_BANNER" \
  && ! grep -qF 'nested worktree add blocked' <<<"$BOTH_BANNER"; then
  echo "ok   [banner]: a root-only pathspec and a nested add: the pathspec banner wins"
else
  echo "FAIL [banner]: a root-only pathspec and a nested add: the pathspec banner wins (rc=$BOTH_BANNER_RC)"
  fail=1
fi

echo untouched >"$TMP/link-target"
ln -s "$TMP/link-target" "$XDG_STATE_HOME/seyag/cwd-drift-guard/s-symlink"
SESSION=s-symlink check 0 "a state file that is a symlink allows" "git commit -m x" "$WT"
count=$((count + 1))
if [ "$(cat "$TMP/link-target")" = untouched ]; then
  echo "ok   [state]: a symlinked state file leaves the link's target unchanged"
else
  echo "FAIL [state]: a symlinked state file leaves the link's target unchanged"
  fail=1
fi

# Banner text assertions (names effective cwd, branch, payload/main tree, repair, confirm-once):
WT_BANNER=$(jq -nc --arg d "$WT" --arg c "git commit -m x" --arg s "s-banner" \
  '{tool_name:"Bash",tool_input:{command:$c},cwd:$d,session_id:$s}' | bash "$HOOK" 2>&1 >/dev/null)
WT_BANNER_RC=$?
count=$((count + 1))
# The banner prints MAIN_TREE as the worktree toplevel's realpath; derive the
# same value so the greps hold behind symlinked TMP dirs too.
MAIN_TREE_REAL=$(realpath "$ROOT")
if [ "$WT_BANNER_RC" = 2 ] \
  && grep -qF "$WT" <<<"$WT_BANNER" \
  && grep -qF "probe-fixture" <<<"$WT_BANNER" \
  && grep -qF "$MAIN_TREE_REAL" <<<"$WT_BANNER" \
  && grep -qF "anchor the git step: git -C \"$MAIN_TREE_REAL\" commit" <<<"$WT_BANNER" \
  && grep -qF "cd \"$MAIN_TREE_REAL\" first." <<<"$WT_BANNER" \
  && grep -qE 're-running|same command|warn-once' <<<"$WT_BANNER"; then
  echo "ok   [banner]: linked-worktree block message names both trees, branch, repair, and confirm-once"
else
  echo "FAIL [banner]: linked-worktree block message missing required fields (rc=$WT_BANNER_RC)"
  fail=1
fi

# Pathspec-drift banner bytes: the old heredoc emitted the repair line with a
# literal `git -C "$(git rev-parse --show-toplevel)"` — pin the exact bytes.
DRIFT_BANNER=$(jq -nc --arg d "$SUB" \
  '{tool_name:"Bash",tool_input:{command:"git add NOTES.md"},cwd:$d,session_id:"s-drift-banner"}' \
  | bash "$HOOK" 2>&1 >/dev/null)
DRIFT_BANNER_RC=$?
count=$((count + 1))
if [ "$DRIFT_BANNER_RC" = 2 ] \
  && grep -qF 'git -C "$(git rev-parse --show-toplevel)" <subcommand> <paths>' <<<"$DRIFT_BANNER"; then
  echo "ok   [banner]: pathspec-drift message carries the exact root-anchor bytes"
else
  echo "FAIL [banner]: pathspec-drift message wrong root-anchor bytes (rc=$DRIFT_BANNER_RC)"
  fail=1
fi

# Every state-changing subcommand in the list triggers the block:
for subcmd_case in \
  "tag:git tag v1" \
  "notes:git notes add -m note" \
  "merge:git merge main" \
  "rebase:git rebase main" \
  "reset:git reset --hard" \
  "cherry-pick:git cherry-pick HEAD" \
  "revert:git revert HEAD" \
  "stash:git stash" \
  "am:git am patch.mbox" \
  "checkout:git checkout -b feat" \
  "switch:git switch main" \
  "branch:git branch feat" \
  "push:git push origin HEAD"
do
  sc_name="${subcmd_case%%:*}"
  sc_cmd="${subcmd_case#*:}"
  check 2 "linked worktree state-changing subcommand ($sc_name) blocks" "$sc_cmd" "$WT"
done
check 2 "linked worktree: git branch -d stays blocked" "git branch -d feat" "$WT"
check 2 "linked worktree: git branch -D stays blocked" "git branch -D feat" "$WT"
check 2 "linked worktree: git stash pop stays blocked" "git stash pop" "$WT"
check 2 "linked worktree: git -c key=val before state-changing subcommand still blocks" \
  "git -c user.name=probe commit -m x" "$WT"

# Read-only and index-only subcommands in a linked worktree never trigger the rule:
check 0 "linked worktree: git status allows" "git status" "$WT"
check 0 "linked worktree: git log allows" "git log --oneline -5" "$WT"
check 0 "linked worktree: git diff allows" "git diff" "$WT"
check 0 "linked worktree: git add at worktree root allows" "git add docs/x.md" "$WT"
check 0 "linked worktree: git fetch allows" "git fetch" "$WT"
check 0 "linked worktree: bare git branch (read-only) allows" "git branch" "$WT"
check 0 "linked worktree: git branch read-only flags allow" "git branch -a --all -r --remotes -l --list --show-current -v -vv --verbose" "$WT"
check 0 "linked worktree: bare git tag (read-only) allows" "git tag" "$WT"
check 0 "linked worktree: git tag -l / --list allows" "git tag -l" "$WT"
check 0 "linked worktree: git tag -n allows" "git tag -n" "$WT"
check 0 "linked worktree: git notes list allows" "git notes list" "$WT"
check 0 "linked worktree: git notes show allows" "git notes show" "$WT"
check 0 "linked worktree: git stash list allows" "git stash list" "$WT"
check 0 "linked worktree: git stash show allows" "git stash show" "$WT"
check 0 "linked worktree: git push --dry-run allows" "git push origin HEAD --dry-run" "$WT"
check 0 "linked worktree: git push -n (short form) allows" "git push -n origin HEAD" "$WT"
check 0 "linked worktree: bare git notes (list) allows" "git notes" "$WT"

# Toggle and session_id fail-open rows:
TOGGLE_OFF=1 check 0 "linked worktree: SYG_CWD_DRIFT_WORKTREE=0 disables the rule" "git commit -m x" "$WT"
SESSION=__NONE__ check 0 "linked worktree: missing session_id in payload fails open" "git commit -m x" "$WT"
SESSION=../x     check 0 "linked worktree: invalid session_id (../x) fails open" "git commit -m x" "$WT"
AGENT=../x       check 0 "linked worktree: invalid agent_id (../x) fails open" "git commit -m x" "$WT"

# Rule is invisible off linked worktrees, and anchored commands pass:
check 0 "main checkout root: bare git commit allows (not a linked worktree)" "git commit -m x" "$ROOT"
check 0 "main checkout subdir: bare git commit with no pathspec allows" "git commit -m x" "$SUB"
check 0 "cd back to main checkout from worktree allows" "cd $ROOT && git commit -m x" "$WT"
check 0 "linked worktree: git -C <main> commit allows (anchored)" "git -C $ROOT commit -m x" "$WT"
check 0 "linked worktree: git --git-dir=<main>/.git commit allows (anchored)" \
  "git --git-dir=$ROOT/.git commit -m x" "$WT"
check 0 "linked worktree: git -C \"\$(git rev-parse --show-toplevel)\" commit allows" \
  "git -C \"\$(git rev-parse --show-toplevel)\" commit -m x" "$WT"

# 7-day state file pruning on write:
mkdir -p "$XDG_STATE_HOME/seyag/cwd-drift-guard"
echo "$WT" >"$XDG_STATE_HOME/seyag/cwd-drift-guard/stale-sess"
echo "$WT" >"$XDG_STATE_HOME/seyag/cwd-drift-guard/fresh-sess"
touch -d '8 days ago' "$XDG_STATE_HOME/seyag/cwd-drift-guard/stale-sess"
touch -d '2 days ago' "$XDG_STATE_HOME/seyag/cwd-drift-guard/fresh-sess"
SESSION=s-prune check 2 "linked worktree: write triggers prune of >7d state files" "git commit -m x" "$WT"
count=$((count + 1))
if [ ! -e "$XDG_STATE_HOME/seyag/cwd-drift-guard/stale-sess" ] \
  && [ -e "$XDG_STATE_HOME/seyag/cwd-drift-guard/fresh-sess" ]; then
  echo "ok   [prune]: >7d state file pruned and <7d state file preserved"
else
  echo "FAIL [prune]: expected stale-sess removed and fresh-sess kept"
  fail=1
fi

# Unwritable or unreadable state fails OPEN (exit 0). Skipped as root: the
# permission bits do not bind root, so the rows would false-fail.
echo not-a-dir >"$TMP/state-file"
XDG_STATE_HOME="$TMP/state-file" SESSION=s-badbase \
  check 0 "unwritable state base (file at XDG_STATE_HOME) fails open" "git commit -m x" "$WT"

if [ "$(id -u)" != 0 ]; then
  touch "$XDG_STATE_HOME/seyag/cwd-drift-guard/s-unreadable"
  chmod 000 "$XDG_STATE_HOME/seyag/cwd-drift-guard/s-unreadable"
  SESSION=s-unreadable check 0 "unreadable state file (000) fails open" "git commit -m x" "$WT"
  chmod 600 "$XDG_STATE_HOME/seyag/cwd-drift-guard/s-unreadable"

  chmod 500 "$XDG_STATE_HOME/seyag/cwd-drift-guard"
  SESSION=s-rodir check 0 "unwritable state dir (500) fails open" "git commit -m x" "$WT"
  chmod 700 "$XDG_STATE_HOME/seyag/cwd-drift-guard"
fi

# --- A command past 128 KiB (Linux's cap on one env string) --------------
BIG=$(printf '%*s' 214000 '' | tr ' ' x)
check 2 "drift behind a heredoc past 128 KiB still blocks" \
  "cat > notes.md <<'EOF'"$'\n'"$BIG"$'\nEOF\n'"git add docs/x.md" "$SUB"

# --- The raw-JSON prefilter (before any jq) and the one-jq read ---------------
# In raw JSON a newline or tab is the two characters \n or \t, so git after one
# has no space before it in the raw text. The raw prefilter must still let it through.
check 2 "git after a newline (raw \\n) still blocks" $'true\ngit add docs/x.md' "$SUB"
check 2 "git after a tab (raw \\t) still blocks" $'ls;\tgit add docs/x.md' "$SUB"
# A JSON \u escape for a letter of git: the raw text has no literal git, so only
# the \u alternative of the raw prefilter admits it.
BS=$(python3 -c 'import sys; sys.stdout.write(chr(92))')
g_raw=$(printf '{"tool_name":"Bash","tool_input":{"command":"%su0067it add docs/x.md"},"cwd":"%s"}' "$BS" "$SUB")
printf '%s' "$g_raw" | env -u SYG_CWD_DRIFT_WORKTREE bash "$HOOK" >/dev/null 2>&1
g_rc=$?
count=$((count + 1))
if [ "$g_rc" = 2 ]; then
  echo "ok   [2]: git spelled with a JSON \\u escape still blocks"
else
  echo "FAIL [$g_rc≠2]: git spelled with a JSON \\u escape still blocks"
  fail=1
fi

# A JSON NUL escape inside git (git<NUL> add): jq drops the NUL, as bash $() did,
# so the command is still judged as git add from a drifted subdir.
nul_raw=$(printf '{"tool_name":"Bash","tool_input":{"command":"git%su0000 add docs/x.md"},"cwd":"%s"}' "$BS" "$SUB")
printf '%s' "$nul_raw" | env -u SYG_CWD_DRIFT_WORKTREE bash "$HOOK" >/dev/null 2>&1
nul_rc=$?
count=$((count + 1))
if [ "$nul_rc" = 2 ]; then
  echo "ok   [2]: git with a JSON NUL escape inside (git<NUL> add) still blocks"
else
  echo "FAIL [$nul_rc≠2]: git with a JSON NUL escape inside (git<NUL> add) still blocks"
  fail=1
fi

# The jq shim counts each fork of jq, then runs the real one. It goes on PATH
# for the hook process only: payloads are built before, with the real jq.
JQ_REAL=$(command -v jq)
JQ_SHIM="$TMP/jq-shim"
JQ_COUNT="$TMP/jq-count"
mkdir -p "$JQ_SHIM"
cat >"$JQ_SHIM/jq" <<EOF
#!/bin/bash
echo x >>"$JQ_COUNT"
exec "$JQ_REAL" "\$@"
EOF
chmod +x "$JQ_SHIM/jq"
: >"$JQ_COUNT"
h_payload=$(jq -nc --arg d "$SUB" '{tool_name:"Bash",tool_input:{command:"ls"},cwd:$d}')
printf '%s' "$h_payload" | env -u SYG_CWD_DRIFT_WORKTREE PATH="$JQ_SHIM:$PATH" bash "$HOOK" >/dev/null 2>&1
h_rc=$?
h_forks=$(wc -l <"$JQ_COUNT" | tr -d ' ')
count=$((count + 1))
if [ "$h_rc" = 0 ] && [ "$h_forks" = 0 ]; then
  echo "ok   [0]: a non-git Bash command takes the raw fast path (0 jq forks)"
else
  echo "FAIL [rc=$h_rc, jq forks=$h_forks]: a non-git Bash command takes the raw fast path (0 jq forks)"
  fail=1
fi

# b-c. The cwd and transcript_path values are stripped before the raw prefilter,
#      so a path that spells git cannot cost the fast path. The git-spelling
#      payload in c is the positive control: the same payload with a git command
#      must reach the decode stage (a python3 fork), which proves the shim counts
#      and the prefilter lets git through.
PATH_PAYLOAD=$(jq -nc '{tool_name:"Bash",tool_input:{command:"ls"},cwd:"/nonexistent/git/digit",transcript_path:"/x/github/t.jsonl"}')
: >"$JQ_COUNT"
printf '%s' "$PATH_PAYLOAD" | env -u SYG_CWD_DRIFT_WORKTREE PATH="$JQ_SHIM:$PATH" bash "$HOOK" >/dev/null 2>&1
b_rc=$?
b_forks=$(wc -l <"$JQ_COUNT" | tr -d ' ')
count=$((count + 1))
if [ "$b_rc" = 0 ] && [ "$b_forks" = 0 ]; then
  echo "ok   [0]: a non-git command whose cwd and transcript_path spell git takes the raw fast path (0 jq forks)"
else
  echo "FAIL [rc=$b_rc, jq forks=$b_forks]: a non-git command whose cwd and transcript_path spell git takes the raw fast path (0 jq forks)"
  fail=1
fi

GIT_PATH_PAYLOAD=$(jq -nc '{tool_name:"Bash",tool_input:{command:"git status"},cwd:"/nonexistent/git/digit",transcript_path:"/x/github/t.jsonl"}')
# The decode stage no longer forks jq (the module reads fields with
# json.loads), so the positive control counts the decode fork itself: a
# python3 shim the way the jq shim above works. Payloads are built before,
# with the real interpreters.
PY_REAL=$(command -v python3)
PY_SHIM="$TMP/py-shim"
PY_COUNT="$TMP/py-count"
mkdir -p "$PY_SHIM"
cat >"$PY_SHIM/python3" <<EOF
#!/bin/bash
echo x >>"$PY_COUNT"
exec "$PY_REAL" "\$@"
EOF
chmod +x "$PY_SHIM/python3"
: >"$PY_COUNT"
printf '%s' "$GIT_PATH_PAYLOAD" | env -u SYG_CWD_DRIFT_WORKTREE PATH="$PY_SHIM:$PATH" bash "$HOOK" >/dev/null 2>&1
c_rc=$?
c_forks=$(wc -l <"$PY_COUNT" | tr -d ' ')
count=$((count + 1))
if [ "$c_rc" = 0 ] && [ "$c_forks" -ge 1 ]; then
  echo "ok   [0]: positive control: git in the same payload reaches the decode stage ($c_forks python3 forks)"
else
  echo "FAIL [rc=$c_rc, python3 forks=$c_forks]: positive control: git in the same payload reaches the decode stage"
  fail=1
fi

# d. Escaped-quote key spoof: in raw JSON every quote in the command is escaped,
#    so command text can never form a real `"cwd":` key. This row pins that a
#    command spelling the key still blocks: the git step after it is judged and
#    blocks (pathspec docs/x.md from the drifted subdir).
check 2 "escaped-quote key spoof in the command text: the git step after it still blocks" 'echo \"cwd\":\"x\" ; git add docs/x.md' "$SUB"

# e. The strip ends each cwd value at its real closing quote: a value that ends
#    in a backslash (JSON \\) or holds an escaped quote must not run on into the
#    command, so the git in the command survives the strip (>=1 python3 fork,
#    the decode stage). cwd is keyed before tool_input, so an overrunning match
#    would reach the command.
for E_CWD in '/nonexistent/a\' '/nonexistent/a"b'; do
  E_PAYLOAD=$(jq -nc --arg c "$E_CWD" '{tool_name:"Bash",cwd:$c,transcript_path:"/x/t.jsonl",tool_input:{command:"git status"}}')
  : >"$PY_COUNT"
  printf '%s' "$E_PAYLOAD" | env -u SYG_CWD_DRIFT_WORKTREE PATH="$PY_SHIM:$PATH" bash "$HOOK" >/dev/null 2>&1
  e_rc=$?
  e_forks=$(wc -l <"$PY_COUNT" | tr -d ' ')
  count=$((count + 1))
  if [ "$e_forks" -ge 1 ]; then
    echo "ok   [$e_rc]: cwd value $E_CWD: the strip ends at its closing quote, git in the command survives ($e_forks python3 forks)"
  else
    echo "FAIL [rc=$e_rc, python3 forks=$e_forks]: cwd value $E_CWD: the strip ends at its closing quote, git in the command survives"
    fail=1
  fi
done

# --- json-fields parity rows: _json_fields(payload_text) must reproduce the
# old one-jq read's 5-tuple byte for byte. The reference implementation here
# invokes jq with the module's _JQ_PROGRAM text (copied verbatim from the
# module at dispatch, before the port) and parses the @sh assignments the way
# the old _jq_fields did. At base _json_fields does not exist, so the import
# is the red (missing-name red). Each fixture is one row.
PF_OUT="$TMP/pf.out"
PF_ERR="$TMP/pf.err"
python3 -I -B - "$SCRIPT_DIR/lib/checks/cwd-drift-guard.py" >"$PF_OUT" 2>"$PF_ERR" <<'PYEOF'
import importlib.util, os, shlex, subprocess, sys

# hooks/lib on sys.path for the module's top-level `import json_fields` (the
# one-loader contract); entry left in place — check() needs it too.
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(sys.argv[1]))))
spec = importlib.util.spec_from_file_location("syg_probe_cdg", sys.argv[1])
m = importlib.util.module_from_spec(spec)
spec.loader.exec_module(m)

# VERBATIM copy of the module's pre-port _JQ_PROGRAM (dispatch-time lines
# 23-30); the reference invokes jq exactly like the old _jq_fields did.
PROG = (
    "def s: if . == null then \"\" elif type == \"string\" then . else tostring end\n"
    "    | split(([0]|implode)) | join(\"\")\n"
    "    | ([10]|implode) as $nl | until((endswith($nl)|not); .[:-1]);\n"
    "  \"TOOL_NAME=\\(.tool_name | s | @sh) CMD=\\(.tool_input.command | s | @sh)"
    " SHELL_CWD=\\(.cwd | s | @sh) RAW_SESSION_ID=\\((.session_id // \"\") | s | @sh)"
    " RAW_AGENT_ID=\\((.agent_id // \"\") | s | @sh)\"\n"
)


def ref_fields(text):
    proc = subprocess.run(["jq", "-r", PROG],
                          input=text.encode("utf-8", "surrogatepass"),
                          capture_output=True)
    if proc.returncode != 0:
        return None
    fields = {}
    for token in shlex.split(proc.stdout.decode("utf-8", "replace")):
        name, eq, value = token.partition("=")
        if eq:
            fields[name] = value
    return (fields.get("TOOL_NAME", ""), fields.get("CMD", ""),
            fields.get("SHELL_CWD", ""), fields.get("RAW_SESSION_ID", ""),
            fields.get("RAW_AGENT_ID", ""))


FIXTURES = [
    ("normal payload",
     '{"tool_name":"Bash","tool_input":{"command":"git add docs/x.md"},'
     '"cwd":"/r","session_id":"s1","agent_id":"a1"}',
     ("Bash", "git add docs/x.md", "/r", "s1", "a1")),
    ("missing tool_input/session_id/agent_id/cwd keys",
     '{"tool_name":"Bash"}', ("Bash", "", "", "", "")),
    ("tool_name null",
     '{"tool_name":null,"tool_input":{"command":"git status"},"cwd":"/r"}',
     ("", "git status", "/r", "", "")),
    ("tool_name 42",
     '{"tool_name":42,"tool_input":{"command":"git status"},"cwd":"/r"}',
     ("42", "git status", "/r", "", "")),
    ("tool_input null",
     '{"tool_name":"Bash","tool_input":null,"cwd":"/r"}',
     ("Bash", "", "/r", "", "")),
    ("tool_input is a string (jq errors)",
     '{"tool_name":"Bash","tool_input":"str","cwd":"/r"}', None),
    ("tool_input is an array (jq errors)",
     '{"tool_name":"Bash","tool_input":[1],"cwd":"/r"}', None),
    ("tool_input is true (jq errors)",
     '{"tool_name":"Bash","tool_input":true,"cwd":"/r"}', None),
    ("command 7",
     '{"tool_name":"Bash","tool_input":{"command":7},"cwd":"/r"}',
     ("Bash", "7", "/r", "", "")),
    ("command object",
     '{"tool_name":"Bash","tool_input":{"command":{"x":"y"}},"cwd":"/r"}',
     ("Bash", '{"x":"y"}', "/r", "", "")),
    ("command array",
     '{"tool_name":"Bash","tool_input":{"command":["a"]},"cwd":"/r"}',
     ("Bash", '["a"]', "/r", "", "")),
    ("command object with a DEL escape stays jq-escaped",
     '{"tool_name":"Bash","tool_input":{"command":{"x":"a\\u007fb"}},"cwd":"/r"}',
     ("Bash", '{"x":"a\\u007fb"}', "/r", "", "")),
    ("command array with a DEL escape stays jq-escaped",
     '{"tool_name":"Bash","tool_input":{"command":["a\\u007fb"]},"cwd":"/r"}',
     ("Bash", '["a\\u007fb"]', "/r", "", "")),
    ("command with a NUL escape strips it",
     '{"tool_name":"Bash","tool_input":{"command":"a\\u0000b"},"cwd":"/r"}',
     ("Bash", "ab", "/r", "", "")),
    ("command trailing newlines stripped, embedded kept",
     '{"tool_name":"Bash","tool_input":{"command":"a\\n\\nb\\n\\n\\n"},"cwd":"/r"}',
     ("Bash", "a\n\nb", "/r", "", "")),
    ("session_id false maps to empty",
     '{"tool_name":"Bash","tool_input":{"command":"git status"},"cwd":"/r","session_id":false}',
     ("Bash", "git status", "/r", "", "")),
    ("session_id 0 survives as 0",
     '{"tool_name":"Bash","tool_input":{"command":"git status"},"cwd":"/r","session_id":0}',
     ("Bash", "git status", "/r", "0", "")),
    ("invalid JSON is None",
     '{"tool_name":"Bash","tool_input":{"command":"git status"', None),
    ("top-level array is None", "[1,2]", None),
    ("unicode round-trips",
     '{"tool_name":"Bash","tool_input":{"command":"git add caf\\u00e9"},"cwd":"/r"}',
     ("Bash", "git add caf\u00e9", "/r", "", "")),
]

bad = 0
for label, text, want in FIXTURES:
    ref = ref_fields(text)
    new = m._json_fields(text)
    if ref != new:
        print("FAIL|json-fields parity: %s|ref=%r new=%r" % (label, ref, new))
        bad += 1
        continue
    if want is not None and new != want:
        print("FAIL|json-fields parity: %s|tuple %r misses the pinned value %r" % (label, new, want))
        bad += 1
        continue
    print("PASS|json-fields parity: %s|" % label)

# Huge-int fixture: jq and python may format big integers differently (jq 1.6
# prints 1e+20; jq 1.7 preserves the literal, matching python str), so the
# parity floor here is the VERDICT outcome only: both sides yield the same
# check() verdict — the command carries no git, so both are allow. Whether the
# two sides' cmd strings are byte-equal is left to the jq version in use.
ref = ref_fields('{"tool_name":"Bash","tool_input":{"command":100000000000000000000},"cwd":"/r"}')
new = m._json_fields('{"tool_name":"Bash","tool_input":{"command":100000000000000000000},"cwd":"/r"}')
if (ref is None or new is None or ref[0] != new[0] or "git" in ref[1] or "git" in new[1]
        or not ref[1] or not new[1]):
    print("FAIL|json-fields parity: huge-int command (verdict-outcome only)|ref=%r new=%r" % (ref, new))
    bad += 1
else:
    print("PASS|json-fields parity: huge-int command (verdict-outcome only; big-int byte format is jq-version dependent)|")

# Lone-surrogate rows (PR round 1, finding 2): json.loads keeps a lone
# \ud800 escape as a lone surrogate in the str, and a later utf-8 encode
# (cli_runner's) would raise UnicodeEncodeError — a traceback instead of a
# clean verdict. The module must NORMALIZE: one lone surrogate -> one
# U+FFFD, recursively (the container path too, since
# json.dumps(ensure_ascii=False) on a still-surrogate str re-creates the
# crash downstream). No jq reference is compared here: the jq on this
# machine (1.8.2) exits NON-ZERO on an unpaired-escape payload, so the old
# one-jq read failed open on it and ref_fields is None — byte parity would
# pin the jq version, not the module. The rows pin the decided port
# behavior: the normalized field, red at base (the raw lone surrogate).
for label, text, want_cmd in [
    ("lone \\ud800 escape normalizes to U+FFFD",
     '{"tool_name":"Bash","tool_input":{"command":"a\\ud800b"},"cwd":"/r"}',
     "a\ufffdb"),
    ("lone \\ud800 inside a container command",
     '{"tool_name":"Bash","tool_input":{"command":{"x":"a\\ud800b"}},"cwd":"/r"}',
     '{"x":"a\ufffdb"}'),
]:
    new = m._json_fields(text)
    if new is None or new[1] != want_cmd:
        print("FAIL|json-fields parity: %s|new=%r want_cmd=%r" % (label, new, want_cmd))
        bad += 1
        continue
    print("PASS|json-fields parity: %s|" % label)

# Surrogate PAIR positive control: json.loads combines the pair (valid
# input — jq exits 0 on it too), so both sides emit the raw emoji and full
# byte parity with ref_fields holds — the normalization must leave valid
# text byte-unchanged.
PAIR_TEXT = '{"tool_name":"Bash","tool_input":{"command":"git \\ud83d\\ude00 -x"},"cwd":"/r"}'
ref = ref_fields(PAIR_TEXT)
new = m._json_fields(PAIR_TEXT)
if ref != new:
    print("FAIL|json-fields parity: surrogate pair survives byte-identical|ref=%r new=%r" % (ref, new))
    bad += 1
else:
    print("PASS|json-fields parity: surrogate pair survives byte-identical|")
sys.exit(1 if bad else 0)
PYEOF
pf_rc=$?
# A non-zero rc with no row output is a fixture-script crash (at base: the
# missing-name red); row output always speaks for itself.
if [ -s "$PF_OUT" ]; then
  while IFS='|' read -r status label rest; do
    count=$((count + 1))
    if [ "$status" = PASS ]; then
      echo "ok   [json-fields parity]: $label"
    else
      echo "FAIL [json-fields parity]: $label $rest"
      fail=1
    fi
  done <"$PF_OUT"
elif [ "$pf_rc" -ne 0 ]; then
  count=$((count + 1))
  echo "FAIL [json-fields parity]: fixture script failed: $(head -c 200 "$PF_ERR")"
  fail=1
fi

# --- no-jq functions row: with NO jq binary on PATH the wrapper must still
# judge normally (the module reads fields with json.loads; jq is gone from the
# wrapper's preflights and the module's which() tuple). Stripped PATH: every
# ambient PATH entry except jq (and, like every probe run, nothing else is
# shimmed). The drift fixture must still block.
NJ="$TMP/nojq"
mkdir -p "$NJ/bin"
IFS=: read -ra NJ_DIRS <<< "$PATH"
for d in "${NJ_DIRS[@]}"; do
  [ -d "$d" ] || continue
  for f in "$d"/*; do
    [ -e "$f" ] || continue
    b=${f##*/}
    [ "$b" = jq ] && continue
    [ -e "$NJ/bin/$b" ] || ln -s "$f" "$NJ/bin/$b" 2>/dev/null
  done
done
NJ_PAYLOAD=$(jq -nc --arg d "$SUB" '{tool_name:"Bash",tool_input:{command:"git add docs/x.md"},cwd:$d,session_id:"s-nojq"}')
printf '%s' "$NJ_PAYLOAD" | env -u SYG_CWD_DRIFT_WORKTREE PATH="$NJ/bin" bash "$HOOK" >/dev/null 2>&1
nj_rc=$?
count=$((count + 1))
if ! PATH="$NJ/bin" command -v jq >/dev/null 2>&1 && [ "$nj_rc" = 2 ]; then
  echo "ok   [2]: no-jq functions: the guard still blocks its drift fixture with no jq binary (rc 2)"
else
  echo "FAIL [rc=$nj_rc]: no-jq functions: the guard must still block with no jq on PATH"
  fail=1
fi

# --- lone-surrogate end-to-end (PR round 1, finding 2): a drift pathspec
# token carrying a lone \ud800 escape lands verbatim in the block banner
# (_scan's blocked list prints the token), so at base the hook crashed at
# the output encode: json.loads kept the lone surrogate in the str and the
# utf-8 write raised UnicodeEncodeError -> traceback, rc 1. After the fix
# the field read normalizes and the guard still blocks (rc 2), with the
# token printed as U+FFFD. Red at base.
count=$((count + 1))
LS_PAYLOAD=$(printf '{"tool_name":"Bash","tool_input":{"command":"git add docs/x\\ud800.md"},"cwd":"%s","session_id":"s-lone-surrogate"}' "$SUB")
printf '%s' "$LS_PAYLOAD" | env -u SYG_CWD_DRIFT_WORKTREE bash "$HOOK" >/dev/null 2>"$TMP/ls.err"
ls_rc=$?
if [ "$ls_rc" = 2 ] && ! grep -q Traceback "$TMP/ls.err"; then
  echo "ok   [2]: lone-surrogate drift token still blocks (rc 2, no traceback)"
else
  echo "FAIL [rc=$ls_rc]: lone-surrogate drift token must still block without a traceback $(head -c 160 "$TMP/ls.err")"
  fail=1
fi

echo "---"
echo "$count cases"
[ "$fail" = 0 ] && echo "ALL PASS" || { echo "FAILURES"; exit 1; }
