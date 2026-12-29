#!/bin/bash
# Fixture check for broad-walk-guard.sh: exit-code table over the command shapes that matter.
# Usage: hooks/broad-walk-guard.probe.sh   (from anywhere)

set -uo pipefail
# Hooks run here directly, not via run.sh: keep bytecode out of hooks/lib.
export PYTHONDONTWRITEBYTECODE=1
HOOK="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/broad-walk-guard.sh"
fail=0
run() { # $1 want-rc, $2 command, $3 cwd (default: a project folder); $4 env mode:
        # in (default) the exported knob, off knob unset, empty knob empty,
        # rel knob relative (treated as unset), link knob at the symlinked
        # path, tilde knob '~/mnt' under $THOME, hlink HOME at the symlinked
        # home, mres knob through a symlinked parent, root knob at /
  local rc shown=$2 mode=${4:-in} env_args=() label=""
  case "$mode" in
    in)    label=" (in ${3:-project})" ;;
    off)   env_args=(env -u SYG_BROAD_WALK_MOUNT_DIR); label=" (knob unset)" ;;
    empty) env_args=(env SYG_BROAD_WALK_MOUNT_DIR=); label=" (knob empty)" ;;
    rel)   env_args=(env SYG_BROAD_WALK_MOUNT_DIR=mnt); label=" (knob relative)" ;;
    link)  env_args=(env SYG_BROAD_WALK_MOUNT_DIR="$LINK"); label=" (knob symlink)" ;;
    tilde) env_args=(env HOME="$THOME" SYG_BROAD_WALK_MOUNT_DIR='~/mnt'); label=" (knob ~-form)" ;;
    hlink) env_args=(env HOME="$HLINK"); label=" (home symlink)" ;;
    mres)  env_args=(env SYG_BROAD_WALK_MOUNT_DIR="$PLINK/mnt"); label=" (knob symlinked parent)" ;;
    root)  env_args=(env SYG_BROAD_WALK_MOUNT_DIR=/); label=" (knob /)" ;;
  esac
  # The command reaches jq on stdin, not argv, so a case past 128 KiB is not capped by exec.
  printf '%s' "$2" | jq -Rsc --arg d "${3:-$HOME/Projects/seyag}" '{tool_input: {command: .}, cwd: $d}' |
    "${env_args[@]}" bash "$HOOK" >/dev/null 2>&1
  rc=$?
  [ ${#shown} -gt 200 ] && shown="${shown:0:40}...[${#2} bytes]...${shown: -30}"
  if [ "$rc" = "$1" ]; then echo "ok   [$rc]: $shown$label"; else echo "FAIL [$rc want $1]: $shown"; fail=1; fi
}
# A heredoc past Linux's 128 KiB cap on one env string (MAX_ARG_STRLEN) in front of a case.
BIGDOC=$'git commit -F - <<\'EOF\'\n'"$(printf '%*s' 214000 '' | tr ' ' x)"$'\nEOF\n'

# The mount fixture: a tmp dir the knob points at, so the mount cases never
# touch a real mount. Exported for the whole run (context-block-gate precedent);
# the module matches path text literally (expanduser + normpath on both sides,
# no symlink resolution), so pwd -P keeps the exported knob and the command
# text on one literal form.
FIXTURE=$(cd "$(mktemp -d)" && pwd -P)
THOME='' HREAL='' PREAL='' PLINK=''
trap 'rm -rf "$FIXTURE" "$THOME" "$HREAL"' EXIT
MNT="$FIXTURE/mnt"
mkdir -p "$MNT/Books"
MNT=$(cd "$MNT" && pwd -P)
export SYG_BROAD_WALK_MOUNT_DIR="$MNT"
# The same mount through a symlink path: knob and walk match on the literal
# spelled text, so this row blocks exactly like the $MNT rows.
ln -s "$MNT" "$FIXTURE/link"
LINK="$FIXTURE/link"
# A temp home holding the mount: a knob spelled '~/mnt' must be expanded at
# read time, against the invocation's HOME.
THOME=$(mktemp -d)
mkdir -p "$THOME/mnt/Books"
# A symlinked home: HOME keeps the literal spelling (resolve() never resolves
# symlinks, so `find ~` matches), and the deny set also holds realpath(HOME)
# for resolved-form walks: a resolved payload cwd, or `find /var/home/u` on
# an atomic distro where /home is a symlink.
HREAL=$(cd "$(mktemp -d)" && pwd -P)
mkdir -p "$HREAL/walked"
HLINK="$FIXTURE/homelink"
ln -s "$HREAL" "$HLINK"
# The same mount behind a symlinked parent folder: the parent resolves to
# $PREAL, the leaf (mnt) stays literal.
PREAL="$FIXTURE/preal"
mkdir -p "$PREAL/mnt/Books"
PLINK="$FIXTURE/plink"
ln -s "$PREAL" "$PLINK"

# Blocked: walks of /, /home, the home folder or the configured mount.
run 2 'find / -name errors.go'
run 2 'find / -path /home/example/share -prune -o -name "*.go" -print 2>/dev/null | head'
run 2 'find ~ -name foo'
run 2 'find $HOME -type f'
run 2 'find "${HOME}/" -newer x'
run 2 'find /home -name x'
run 2 "find '$MNT/Books' -name \"*.pdf\""
run 2 "find '$MNT' -maxdepth 2 -name x"       # shallow, but inside the mount
run 2 "find '$MNT' -maxdepth 1"               # any depth at the mount root lists the share
run 2 "find '$MNT/Books' -maxdepth 2 -name x" # below the top level, but two levels deep
run 2 "find /tmp '$MNT' -maxdepth 1"
run 2 "find '$MNT/Books' -maxdepth 1 -maxdepth 5" # GNU find honours the LAST -maxdepth
run 2 'find ~ -maxdepth 1 -maxdepth 5'
run 2 'cd /tmp && find -L / -name x'
run 2 'du -sh ~'
run 2 'du -sh /* 2>/dev/null'  # the shell expands /* to every top-level folder
run 2 'du -sh ~/* | sort -h'
run 0 'du -sh ./*'
run 2 'grep -rn TODO ~'
run 2 'grep -R foo /'
run 2 'rg pattern ~'
run 2 'fd errors.go /'
run 2 'sudo find / -xdev -name x'
run 2 'timeout 60 find / -name x'
run 2 'find . -name x' "$HOME"
run 2 'du -sh .' "$MNT"
# Command boundaries come from the shared splitter (lib/shell_quotes.py simple_commands).
run 2 $'cd /tmp\nfind / -name x'               # a newline ends the cd
run 2 $'cd /tmp && find \\\n/ -name x'         # backslash-newline continues the find
run 2 "bash -c 'find / -name x'"
run 2 'echo "$(find / -name x)"'
run 2 'echo ${x:-a #b}; echo "$(find / -name x)"'
run 2 'echo "$(echo ${x:-a #b}; find / -name x)"'
run 2 'x="$(find / -name x)"'
run 2 'echo `find / -name x`'
run 2 'x=`find / -name x`'
run 2 'echo "`find / -name x`"'
run 2 '`find / -name x`'
run 2 '2>/dev/null find / -name x'
run 2 '> f find / -name x'
run 0 $'echo "cd /tmp\nfind / -name x"'       # a quoted newline is text, not a boundary
run 2 $'# it\'s here\nfind / -name x'           # an apostrophe in a comment opens no quote
run 2 $'echo hi # don\'t worry\nfind / -name x'
run 2 $'# <<x\nfind / -name x\nx'               # comment-hidden opener does not swallow find
run 2 $'echo "<<x"\nfind / -name x\nx'          # quote-hidden opener does not swallow find
run 0 '# find / -name x'                        # a comment is not a command
run 2 "sudo bash -c 'find / -name x'"           # a runner before the wrapper
run 2 "timeout 60 bash -c 'find / -name x'"
run 2 'eval find / -name x'                     # eval joins its arguments
run 2 'env find / -name x'
run 2 'bash <<< "find / -name x"'               # a here-string fed to a shell
run 2 'echo "find / -name x" | bash'            # echo piped into a shell
run 2 "watch -n 5 'find / -name x'"             # watch runs its joined args via sh -c
run 2 "watch -q 3 'find / -name x'"             # -q/--equexit take a value too
run 0 "watch -n 5 'ls -la'"
# A walker given no path walks the cwd.
run 2 'grep -rl "SEB" --include="*.md" 2>/dev/null | head' "$MNT/Books"
run 2 'du -sh' "$HOME"
run 2 'rg pattern' "$HOME"
run 0 'ls | rg pattern' "$HOME"                 # rg fed by a pipe reads stdin
run 0 'grep -rn TODO' "$HOME/Projects/seyag"
run 0 'ls -la /proc/$(pgrep -f x | head -1)/fd 2>&1 | tail' "$HOME"   # /fd is the rest of a word
# A command past 128 KiB still reaches the analysis.
run 2 "${BIGDOC}find / -name x"
run 0 "${BIGDOC}find . -name x"
# An option's value is not a path: these walk the cwd (the home folder).
run 2 'rg -n -C 3 foo' "$HOME"
run 2 'rg -t md foo' "$HOME"
run 2 'rg --context 3 foo' "$HOME"
run 2 'grep -rn -A 3 foo' "$HOME"
run 2 'grep -rnC 3 foo' "$HOME"                  # a cluster ending in a value flag
run 2 'grep -rnA3 foo' "$HOME"                   # the value attached to the cluster
run 2 'fd -e md foo' "$HOME"
run 2 'fd -x rm foo' "$HOME"                     # -x's command is not a path either
# fd's -x/-X command ends at a `;` word; fd reads its own args again after it.
run 2 'fd -x echo {} \; foo /'
run 2 "fd -x echo {} ';' foo ~"
run 2 'fd --exec echo {} \; foo /'
run 2 "fd -X ls \; -e md . '$MNT'"
run 2 "fd foo --search-path '$MNT'"
run 2 'fd foo --base-directory /'
run 2 'rg --files ~'                             # --files takes no pattern: every operand is a path
run 2 'rg --files /'
run 2 "rg --files '$MNT/Books' | head"
run 0 'rg -n foo -g "*.ts" src' "$HOME"
run 0 'rg -n -C 3 foo src' "$HOME"
run 0 'fd -e md foo src' "$HOME"
run 0 'grep -rnC3 foo src' "$HOME"
run 0 'grep -r -e foo src' "$HOME"
run 0 'fd -e md foo src -x wc -l /' "$HOME"      # / belongs to the command fd runs
# Allowed.
run 0 'find . -name "*.go"'
run 0 'find ~/Projects/seyag -name "*.sh"'
run 0 'find ~/go/pkg/mod -maxdepth 3 -name errors.go'
run 0 'find / -maxdepth 1 -type d'
run 0 'find ~ -maxdepth 2 -name "*.md"'
# -maxdepth 1 below the mount's top level is one readdir, like ls (the path need not exist).
run 0 "find '$MNT/Shared/Project Files/Archive/Notes' -maxdepth 1 -type d | wc -l"
run 0 "find '$MNT/Books' -maxdepth 1"
run 0 'find ~ -maxdepth 5 -maxdepth 1' # last -maxdepth wins: 1, so only one readdir at the mount root
run 0 'du -sh /tmp/node-compile-cache'
run 0 'grep -n foo ~/.bashrc'
run 0 'grep foo /etc/hosts'
run 0 'grep -rn TODO .'
run 0 'rg -n pattern ~/Projects'
run 0 "ls '$MNT'"
run 0 'echo "find / is dangerous"'
run 0 'git log --grep=find'
run 0 'SYG_ALLOW_BROAD_WALK=1 find / -name x'
# Per-command approval token (lib/approval_token.py).
run 2 'SYG_ALLOW_BROAD_WALK=1 find / -name x && find ~ -name y'
msg=$(jq -nc --arg c 'SYG_ALLOW_BROAD_WALK=1 find / -name x && find ~ -name y' --arg d "$HOME/Projects/seyag" '{tool_input: {command: $c}, cwd: $d}' \
  | bash "$HOOK" 2>&1 >/dev/null)
case "$msg" in
  *'find /'*) echo "FAIL stderr lists approved find /: $msg"; fail=1 ;;
  *'find ~'*) echo "ok   stderr lists only unapproved find ~" ;;
  *) echo "FAIL stderr missing unapproved find ~: $msg"; fail=1 ;;
esac
run 2 'find ~ -name y; SYG_ALLOW_BROAD_WALK=1 find / -name x'
run 2 'find / -name x # SYG_ALLOW_BROAD_WALK=1'
run 2 'echo "SYG_ALLOW_BROAD_WALK=1" && find / -name x'
run 2 'echo SYG_ALLOW_BROAD_WALK=1; find / -name x'
run 2 'export SYG_ALLOW_BROAD_WALK=1; find / -name x'
run 2 'SYG_ALLOW_BROAD_WALK=1; find / -name x'
run 2 'SYG_ALLOW_BROAD_WALK=1 | find / -name x'
run 2 'find / -name SYG_ALLOW_BROAD_WALK=1'
run 2 'XSYG_ALLOW_BROAD_WALK=1 find / -name x'
run 2 'SYG_ALLOW_BROAD_WALK=0 find / -name x'
run 2 'SYG_ALLOW_BROAD_WALK=1 SYG_ALLOW_BROAD_WALK=0 find / -name x'
run 2 'SYG_ALLOW_BROAD_WALK=1 ls && du -sh ~'
run 2 'SYG_ALLOW_RM=1 find / -name x'
run 2 'SYG_ALLOW_BROAD_WALK=1 echo "$(find / -name x)"'
run 2 "SYG_ALLOW_BROAD_WALK=1 bash -c 'find / -name x' && find / -name x"
run 2 "find / -name x && SYG_ALLOW_BROAD_WALK=1 bash -c 'find / -name x'"
run 2 "SYG_ALLOW_BROAD_WALK=1 bash -c \"bash -c 'find / -name x'\" && find / -name x"
run 0 'SYG_ALLOW_BROAD_WALK=1 find / -name x && SYG_ALLOW_BROAD_WALK=1 du -sh ~'
run 0 'cd /tmp && SYG_ALLOW_BROAD_WALK=1 find / -name x'
run 0 'env SYG_ALLOW_BROAD_WALK=1 find / -name x'
run 0 'SYG_ALLOW_BROAD_WALK=1 sudo find / -name x'
run 0 'FOO=1 SYG_ALLOW_BROAD_WALK=1 find / -name x'
run 0 'SYG_ALLOW_BROAD_WALK=1 find / -name x | head'
run 0 'find / -name x | SYG_ALLOW_BROAD_WALK=1 head'
run 0 "SYG_ALLOW_BROAD_WALK=1 bash -c 'find / -name x'"
run 0 "SYG_ALLOW_BROAD_WALK=1 eval 'find / -name x'"
run 0 "SYG_ALLOW_BROAD_WALK=1 bash -c \"bash -c 'find / -name x'\""
run 0 'echo "$(SYG_ALLOW_BROAD_WALK=1 find / -name x)"'
run 0 'SYG_ALLOW_BROAD_WALK=0 SYG_ALLOW_BROAD_WALK=1 find / -name x'
# Unset or empty knob: no mount watching. The fixture dir WOULD be watched if
# the knob pointed at it (the blocked rows above prove that); without it the
# same walk is allowed. These rows name no real mount.
run 0 "find '$MNT'" '' off
run 0 "find '$MNT' -maxdepth 2" '' off
run 0 'du -sh .' "$MNT/Books" off
run 0 "find '$MNT'" '' empty
run 0 'du -sh .' "$MNT/Books" empty
# A relative knob value is treated as unset: only an absolute path watches.
run 0 "find '$MNT'" '' rel
# Literal-match rows: the knob and the walk must agree on the spelled path
# (expanduser + normpath both sides, no symlink resolution). Red-first at the
# realpath version: the knob was realpath'd but the walk was not, so a
# symlinked mount path never matched and the walk was allowed.
run 2 "find '$LINK/Books' -name \"*.pdf\"" '' link
run 2 'find ~/mnt -maxdepth 1' '' tilde
run 2 'find ~ -name x' '' hlink
run 2 'find . -name x' "$HREAL" hlink # payload cwd in resolved form: the realpath(HOME) member
# Round-3 medium: a knob spelled through a symlinked parent also matches the parent-resolved walk spelling; the leaf stays literal (never realpath'd).
run 2 "find '$PLINK/mnt/Books' -name \"*.pdf\"" '' mres # literal spelling through the symlinked parent still blocks
run 2 "find '$PREAL/mnt/Books' -name x" '' mres         # the walk in the resolved spelling blocks (the fix)
run 2 'find . -name x' "$PREAL/mnt/Books" mres          # payload cwd in the resolved spelling blocks (the fix)
# A knob of / would half-block shallow walks of /: it is treated as unset instead.
run 0 'find / -maxdepth 2 -name x' '' root
run 0 ''
exit $fail
