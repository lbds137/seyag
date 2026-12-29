#!/bin/bash
# Fixture check for push-bypass-guard.sh — run after ANY edit to the hook, its
# check module, lib/outbound.py's bypass tokens or lib/prepush_state.py.
# Builds throwaway git repos under a mktemp dir (removed on exit) with a scratch
# global config whose core.hooksPath is the plugin's git-hooks dir, and pins:
# where the pre-push direct-push check applies (a private repo too), a push or
# config write that skips the hook blocks (exit 2, fixed-string message);
# elsewhere, and for bypass shapes that leave the hook running, it passes.
#
# Usage: hooks/push-bypass-guard.probe.sh   (from anywhere)

set -uo pipefail
# Hooks run here directly, not via run.sh: keep bytecode out of hooks/lib.
export PYTHONDONTWRITEBYTECODE=1
export SYG_CONFIG=0
unset SYG_DISABLE SYG_ENABLE SYG_PROFILE SYG_DIRECT_PUSH SYG_ALLOW_DIRECT_PUSH \
  SYG_HOOK_TIMEOUT_SECONDS SYG_HOOK_GIT_TIMEOUT_SECONDS UNSETVAR

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
HOOK="$SCRIPT_DIR/push-bypass-guard.sh"
RUN="$SCRIPT_DIR/run.sh"

TMP=$(mktemp -d) || { echo "FAIL [setup]: mktemp"; exit 1; }
trap 'rm -rf "$TMP"' EXIT
export HOME="$TMP/home" XDG_CACHE_HOME="$TMP/xdg-cache" XDG_STATE_HOME="$TMP/xdg-state"
export GIT_CEILING_DIRECTORIES="$TMP"
mkdir -p "$HOME"

HOOKS_DIR=$(cd "$SCRIPT_DIR/../git-hooks" && pwd)
ACTIVE="$TMP/gactive" # the scratch global config with the pre-push installed
printf '[core]\n\thooksPath = %s\n' "$HOOKS_DIR" >"$ACTIVE"
export GIT_CONFIG_GLOBAL="$ACTIVE" GIT_CONFIG_SYSTEM=/dev/null

# --- fixtures ---------------------------------------------------------------
mkrepo() { # <dir> [origin url]
  git init -q "$1"
  [ -z "${2:-}" ] || git -C "$1" remote add origin "$2"
}
PRIV="$TMP/priv"; mkrepo "$PRIV" "git@github.com:acme/widget.git"
CASED="$TMP/cased"; mkrepo "$CASED" "https://GitHub.COM/acme/widget.git"
PUSHURL="$TMP/pushurl"; mkrepo "$PUSHURL" "$TMP/mirror.git"
git -C "$PUSHURL" remote set-url --push origin "git@github.com:acme/widget.git"
SECOND="$TMP/second"; mkrepo "$SECOND" "$TMP/mirror.git"
git -C "$SECOND" remote add upstream "https://github.com/acme/widget.git"
OTHERHOST="$TMP/otherhost"; mkrepo "$OTHERHOST" "git@git.example.invalid:acme/widget.git"
SSHURL="$TMP/sshurl"; mkrepo "$SSHURL" "ssh://git@github.com/acme/widget.git"
HTTPSURL="$TMP/httpsurl"; mkrepo "$HTTPSURL" "https://github.com/acme/widget"
HOSTALIAS="$TMP/hostalias"; mkrepo "$HOSTALIAS" "git@github.com-x:acme/widget"
INPATH="$TMP/inpath"; mkrepo "$INPATH" "https://example.com/github.com/x"
# The remote's NAME holds the host, its URL does not.
NAMED="$TMP/named"; mkrepo "$NAMED"
git -C "$NAMED" remote add github.com "$TMP/mirror.git"
NOREMOTE="$TMP/noremote"; mkrepo "$NOREMOTE"
HUSKY="$TMP/husky"; mkrepo "$HUSKY" "git@github.com:acme/widget.git"
git -C "$HUSKY" config core.hooksPath .husky/_
PUB="$TMP/pub"; mkrepo "$PUB" "git@github.com:acme/widget.git"
git -C "$PUB" config seyag.publicRepo true
# An alias that skips the hook: `enforcing` reads that repo as not guarded, but
# a plain push there still runs the direct-push check.
ALIASED="$TMP/aliased"; mkrepo "$ALIASED" "git@github.com:acme/widget.git"
git -C "$ALIASED" config alias.yeet 'push --no-verify'
# Harmless aliases: one that pushes, one that reaches it, one that never pushes.
ALIASP="$TMP/aliasp"; mkrepo "$ALIASP" "git@github.com:acme/widget.git"
git -C "$ALIASP" config alias.p push
git -C "$ALIASP" config alias.pp p
git -C "$ALIASP" config alias.co checkout
git -C "$ALIASP" config alias.ci commit
git -C "$ALIASP" config alias.cc ci
git -C "$ALIASP" config alias.cv 'commit -v'
git -C "$ALIASP" config alias.sh '!git status'
git -C "$ALIASP" config alias.sp send-pack
git -C "$ALIASP" config alias.opt '-p commit'
git -C "$ALIASP" config alias.two commit
git -C "$ALIASP" config alias.two.command push
PLAIN="$TMP/plain"; mkdir -p "$PLAIN"

# gitshim <name> <sh case arms on "$*">: a git that answers those calls itself,
# logs every call to <dir>/calls and hands the rest to the real git.
gitshim() {
  mkdir -p "$TMP/$1"
  printf '#!/bin/sh\nprintf "%%s\\n" "$*" >>"%s/calls"\ncase "$*" in\n%s\nesac\nexec "%s" "$@"\n' \
    "$TMP/$1" "$2" "$(type -P git)" >"$TMP/$1/git"
  chmod +x "$TMP/$1/git"
}
LISTED='printf "status\\nlog\\nwhatchanged\\npush\\n"; exit 0;;'
gitshim depgit "*--list-cmds=builtins*) $LISTED
*--list-cmds=deprecated*) echo whatchanged; exit 0;;"
gitshim oldgit "*--list-cmds=builtins*) $LISTED
*--list-cmds=deprecated*) exit 128;;"
gitshim nolist '*--list-cmds=*) exit 129;;'
gitshim emptylist '*--list-cmds=*) exit 0;;'
gitshim slowlist '*--list-cmds=*) sleep 4; exit 0;;'
gitshim slowdep "*--list-cmds=builtins*) $LISTED
*--list-cmds=deprecated*) sleep 4; exit 0;;"
gitshim slowalias '*alias.*) sleep 4; exit 1;;'
DEPGIT=(PATH="$TMP/depgit:$PATH") OLDGIT=(PATH="$TMP/oldgit:$PATH")

FAILURES=0
ok() { printf 'PASS  %s\n' "$1"; }
bad() {
  printf 'FAIL  %s\n' "$1"
  sed 's/^/      /' "$TMP/out"
  FAILURES=$((FAILURES + 1))
}

payload() { # <cwd> <cmd>
  jq -nc --arg c "$1" --arg cmd "$2" '{tool_name:"Bash",tool_input:{command:$cmd},cwd:$c}'
}

# run <expected-exit> <label> <cwd> <env args...> -- <cmd>
run() {
  local expected="$1" label="$2" cwd="$3" actual
  shift 3
  local envs=()
  while [ "$1" != "--" ]; do
    envs+=("$1")
    shift
  done
  shift
  payload "$cwd" "$1" | env "${envs[@]+"${envs[@]}"}" timeout 30 "$HOOK" >"$TMP/out" 2>&1
  actual=$?
  if [ "$actual" -eq "$expected" ] && { [ "$expected" -ne 0 ] || [ ! -s "$TMP/out" ]; }; then
    ok "(exit $actual)  $label"
  else
    bad "(exit $actual, expected $expected)  $label"
  fi
}

# names <label> <tokens>: the LAST run's whole output is the message for them.
names() {
  printf 'blocked: %s would get a push past the seyag pre-push direct-push check, which is in force for this repo.\nDrop it. Only on the owner'\''s word: prefix the command itself with SYG_ALLOW_DIRECT_PUSH=1.\n' "$2" >"$TMP/want"
  if cmp -s "$TMP/want" "$TMP/out"; then ok "(message)  $1"; else bad "(message)  $1"; fi
}

has() { # <label> <fixed string>: in the LAST run's output
  if grep -qF -- "$2" "$TMP/out"; then ok "(output)  $1"; else bad "(output)  $1"; fi
}

# =============================================================================
# 1. Hook-skipping shapes in a private repo with a github.com remote
# =============================================================================
run 2 "private: git push --no-verify" "$PRIV" -- "git push --no-verify origin main"
names "the message is the two fixed lines" "--no-verify"
run 2 "private: git push --no-veri (prefix)" "$PRIV" -- "git push --no-veri origin main"
run 2 "private: git push --no-v (shortest prefix)" "$PRIV" -- "git push origin main --no-v"
run 0 "twin: git push --no-thin" "$PRIV" -- "git push --no-thin origin main"
run 0 "twin: git push -n is --dry-run" "$PRIV" -- "git push -n origin main"
run 0 "twin: git push" "$PRIV" -- "git push origin main"
run 0 "twin: git commit --no-verify skips no pre-push" "$PRIV" -- "git commit --no-verify -m x; git push"
run 2 "private: git -c core.hooksPath= push" "$PRIV" -- "git -c core.hooksPath=/dev/null push origin main"
names "names -c core.hooksPath" "-c core.hooksPath"
run 2 "private: git -c core.HOOKSPATH= (key case)" "$PRIV" -- "git -c core.HOOKSPATH=/x push"
run 2 "private: git -c core.hooksPath= on a command other than push" "$PRIV" -- "git -c core.hooksPath=/x fetch"
run 2 "private: git --config-env=core.hooksPath=" "$PRIV" -- "git --config-env=core.hooksPath=V push"
run 2 "private: git -c include.path=" "$PRIV" -- "git -c include.path=/x push"
run 2 "private: git -c includeIf.*" "$PRIV" -- "git -c includeIf.gitdir:/x.path=/y push"
run 2 "private: git config core.hooksPath <value>" "$PRIV" -- "git config core.hooksPath /x"
names "names the write" "git config write of core.hooksPath"
run 2 "private: git config --unset core.hooksPath" "$PRIV" -- "git config --unset core.hooksPath"
run 2 "private: git config set include.path" "$PRIV" -- "git config set include.path /x"
run 2 "private: git config --edit" "$PRIV" -- "git config --edit"
run 2 "private: git config --remove-section core" "$PRIV" -- "git config --remove-section core"
run 2 "private: git config rename-section core" "$PRIV" -- "git config rename-section core kore"
run 0 "read twin: git config --get core.hooksPath" "$PRIV" -- "git config --get core.hooksPath"
run 0 "read twin: git config core.hooksPath" "$PRIV" -- "git config core.hooksPath"
run 2 "private: HOME= on a push" "$PRIV" -- "HOME=/tmp/acme git push origin main"
run 2 "private: XDG_CONFIG_HOME= on a push" "$PRIV" -- "XDG_CONFIG_HOME=/tmp/acme git push"
run 2 "private: env -i on a push" "$PRIV" -- "env -i git push origin main"
run 2 "private: env -u HOME on a push" "$PRIV" -- "env -u HOME git push origin main"
run 0 "twin: HOME= on another git command" "$PRIV" -- "HOME=/tmp/acme git status; git push"
run 2 "private: git send-pack" "$PRIV" -- "git send-pack git@github.com:acme/widget.git main"
names "names git send-pack" "git send-pack"
run 2 "two tokens are both named" "$PRIV" -- "git -c core.hooksPath=/x push --no-verify"
names "both tokens, in order" "-c core.hooksPath, --no-verify"

# --- aliases: only a value that itself skips the hook ---
run 2 "private: git config alias write holding --no-verify" "$PRIV" -- "git config alias.p 'push --no-verify'"
names "names alias.*, not the alias" "git config write of alias.*"
run 2 "private: git -c alias holding --no-verify" "$PRIV" -- "git -c alias.p='push --no-verify' p origin main"
run 2 "private: git config set alias holding hooksPath (value case)" "$PRIV" -- \
  "git config set alias.p '!git -c core.HooksPath=/x push'"
run 2 "private: alias value holding env -i" "$PRIV" -- "git config alias.p '!env -i git push'"
run 2 "private: --config-env alias.* (the value is not visible)" "$PRIV" -- "git --config-env=alias.p=V p"
run 2 "private: --config-env alias.* (space form)" "$PRIV" -- "git --config-env alias.p=V p"
run 0 "twin: git config --global alias.co checkout" "$PRIV" -- "git config --global alias.co checkout"
run 0 "twin: git -c alias.co=checkout" "$PRIV" -- "git -c alias.co=checkout co main"
run 0 "twin: removing an alias by a value pattern" "$PRIV" -- "git config --unset alias.p 'push --no-verify'"

# --- GIT_CONFIG_*: only beside a push ---
run 2 "private: GIT_CONFIG_GLOBAL= on a push" "$PRIV" -- "GIT_CONFIG_GLOBAL=/dev/null git push origin main"
names "names GIT_CONFIG_GLOBAL" "GIT_CONFIG_GLOBAL"
run 2 "private: an exported GIT_CONFIG_GLOBAL before a push" "$PRIV" -- \
  "export GIT_CONFIG_GLOBAL=/dev/null; git push origin main"
run 2 "private: GIT_CONFIG_COUNT= beside git send-pack names both" "$PRIV" -- \
  "GIT_CONFIG_COUNT=0 git send-pack /x main"
names "both tokens" "git send-pack, GIT_CONFIG_COUNT"
run 0 "twin: GIT_CONFIG_GLOBAL= on git init" "$PRIV" -- "GIT_CONFIG_GLOBAL=/dev/null git init /tmp/acme"
run 0 "twin: GIT_CONFIG_GLOBAL= beside the word push only" "$PRIV" -- \
  "GIT_CONFIG_GLOBAL=/dev/null git stash push -m x"
# The push's own directory decides, not the session's.
run 2 "GIT_CONFIG_GLOBAL= on a push in another repo (git -C)" "$PLAIN" -- \
  "GIT_CONFIG_GLOBAL=/dev/null git -C $PRIV push origin main"
run 0 "twin: the pushed repo is out of scope, the cwd is in scope" "$PRIV" -- \
  "GIT_CONFIG_GLOBAL=/dev/null git -C $OTHERHOST push origin main"

# --- SYG_DIRECT_PUSH and SYG_DIRECT_PUSH_*: the hook runs, its direct-push check
# --- is off or misled; counted like GIT_CONFIG_*, only beside a push ---
run 2 "private: SYG_DIRECT_PUSH=0 on a push" "$PRIV" -- "SYG_DIRECT_PUSH=0 git push origin main"
names "names SYG_DIRECT_PUSH" "SYG_DIRECT_PUSH"
run 2 "private: an exported SYG_DIRECT_PUSH=0 before a push" "$PRIV" -- \
  "export SYG_DIRECT_PUSH=0; git push origin main"
run 2 "private: assigned, then exported by name" "$PRIV" -- \
  "SYG_DIRECT_PUSH=0; export SYG_DIRECT_PUSH; git push origin main"
run 2 "private: env SYG_DIRECT_PUSH=0 git push" "$PRIV" -- "env SYG_DIRECT_PUSH=0 git push origin main"
run 2 "private: SYG_DIRECT_PUSH='0' (quoted)" "$PRIV" -- "SYG_DIRECT_PUSH='0' git push origin main"
run 2 "private: SYG_DIRECT_PUSH read from input" "$PRIV" -- \
  "read -r SYG_DIRECT_PUSH <f; export SYG_DIRECT_PUSH; git push origin main"
for v in "SKIP='*'" "EXEMPT_PATHS='**'" URL_OVERRIDE=/x GH=/x CACHE_TTL=9999999; do
  run 2 "private: SYG_DIRECT_PUSH_$v on a push" "$PRIV" -- "SYG_DIRECT_PUSH_$v git push origin main"
  names "names SYG_DIRECT_PUSH_${v%%=*}" "SYG_DIRECT_PUSH_${v%%=*}"
  run 2 "private: export SYG_DIRECT_PUSH_$v before a push" "$PRIV" -- \
    "export SYG_DIRECT_PUSH_$v; git push origin main"
done
run 2 "private: SYG_DIRECT_PUSH=0 beside git send-pack names both" "$PRIV" -- \
  "SYG_DIRECT_PUSH=0 git send-pack /x main"
names "both tokens (send-pack)" "git send-pack, SYG_DIRECT_PUSH"
run 0 "twin: SYG_DIRECT_PUSH=1 is the check's own default" "$PRIV" -- "SYG_DIRECT_PUSH=1 git push origin main"
run 0 "twin: export SYG_DIRECT_PUSH=1" "$PRIV" -- "export SYG_DIRECT_PUSH=1; git push origin main"
run 2 "SYG_DIRECT_PUSH=1 does not cover a later =0 in one export" "$PRIV" -- \
  "export SYG_DIRECT_PUSH=1 SYG_DIRECT_PUSH=0; git push origin main"
run 0 "twin: SYG_DIRECT_PUSH=0 with no push in the command" "$PRIV" -- \
  "SYG_DIRECT_PUSH=0 git stash push -m x"
run 0 "twin: export SYG_DIRECT_PUSH=0 with no push in the command" "$PRIV" -- \
  "export SYG_DIRECT_PUSH=0; git config --get push.default"
run 0 "twin: another name ending in SYG_DIRECT_PUSH" "$PRIV" -- "MY_SYG_DIRECT_PUSH=0 git push origin main"
run 0 "twin: SYG_DIRECT_PUSH=0 where the check does not apply" "$OTHERHOST" -- \
  "SYG_DIRECT_PUSH=0 git push origin main"
run 0 "twin: the pushed repo is out of scope, the cwd is in scope (SYG_DIRECT_PUSH=0)" "$PRIV" -- \
  "SYG_DIRECT_PUSH=0 git -C $OTHERHOST push origin main"
run 2 "SYG_DIRECT_PUSH=0 on a push in another repo (git -C)" "$PLAIN" -- \
  "SYG_DIRECT_PUSH=0 git -C $PRIV push origin main"
run 0 "twin: SYG_DIRECT_PUSH=\"1\" (double quotes)" "$PRIV" -- 'SYG_DIRECT_PUSH="1" git push origin main'
run 0 "twin: export SYG_DIRECT_PUSH='1' (single quotes)" "$PRIV" -- \
  "export SYG_DIRECT_PUSH='1'; git push origin main"
run 2 "private: SYG_DIRECT_PUSH=\"0\"" "$PRIV" -- 'SYG_DIRECT_PUSH="0" git push origin main'
run 2 "private: SYG_DIRECT_PUSH=\"1\"0 is not 1" "$PRIV" -- 'SYG_DIRECT_PUSH="1"0 git push origin main'

# --- the same variables beside a git command that may push by another name: any
# --- subcommand that is not a git builtin (an alias, a script, an external one)
run 2 "alias p=push: SYG_DIRECT_PUSH=0 git p" "$ALIASP" -- "SYG_DIRECT_PUSH=0 git p origin main"
names "names SYG_DIRECT_PUSH (alias)" "SYG_DIRECT_PUSH"
run 2 "alias p=push: SYG_DIRECT_PUSH_SKIP='*' git p" "$ALIASP" -- "SYG_DIRECT_PUSH_SKIP='*' git p origin main"
run 2 "alias p=push: an exported SYG_DIRECT_PUSH=0" "$ALIASP" -- "export SYG_DIRECT_PUSH=0; git p origin main"
run 2 "a chained alias (pp=p, p=push)" "$ALIASP" -- "SYG_DIRECT_PUSH=0 git pp origin main"
run 2 "git -c alias.p=push p" "$PRIV" -- "SYG_DIRECT_PUSH=0 git -c alias.p=push p origin main"
names "names only the variable (-c alias)" "SYG_DIRECT_PUSH"
run 2 "-c options, then an alias" "$ALIASP" -- "SYG_DIRECT_PUSH=0 git -c user.name=x -c push.default=current p"
run 2 "--config-env (space form), then an alias" "$ALIASP" -- "SYG_DIRECT_PUSH=0 git --config-env user.name=V p"
run 2 "--config-env= form, then an alias" "$ALIASP" -- "SYG_DIRECT_PUSH=0 git --config-env=user.name=V p"
run 2 "GIT_CONFIG_GLOBAL= on an alias (no push word in the text)" "$ALIASP" -- "GIT_CONFIG_GLOBAL=/x git p origin main"
names "names GIT_CONFIG_GLOBAL (alias)" "GIT_CONFIG_GLOBAL"
run 2 "GIT_CONFIG_COUNT= on an alias" "$ALIASP" -- "GIT_CONFIG_COUNT=0 git p"
run 2 "git co (an alias that pushes nothing) counts too: no alias is resolved" "$ALIASP" -- \
  "SYG_DIRECT_PUSH=0 git co main"
run 2 "an external subcommand counts" "$PRIV" -- "SYG_DIRECT_PUSH=0 git acme-publish"
run 2 "a subcommand held in a variable counts" "$PRIV" -- 'SYG_DIRECT_PUSH=0 git $SUB origin main'
run 2 "a deprecated builtin, which git lets an alias replace, counts" "$PRIV" "${DEPGIT[@]}" -- \
  "SYG_DIRECT_PUSH=0 git whatchanged origin main"
run 0 "twin: a git with no deprecated list keeps it a builtin" "$PRIV" "${OLDGIT[@]}" -- \
  "SYG_DIRECT_PUSH=0 git whatchanged origin main"
run 0 "twin: a builtin beside SYG_DIRECT_PUSH=0" "$ALIASP" -- "SYG_DIRECT_PUSH=0 git status"
run 0 "twin: a builtin beside GIT_CONFIG_GLOBAL=" "$ALIASP" -- "GIT_CONFIG_GLOBAL=/dev/null git config --get user.name"
run 0 "twin: -c options, then a builtin" "$PRIV" -- "SYG_DIRECT_PUSH=0 git -c user.name=x log -1"
run 0 "twin: --config-env (space form), then a builtin" "$PRIV" -- "SYG_DIRECT_PUSH=0 git --config-env user.name=V log -1"
run 0 "twin: --config-env= form, then a builtin" "$PRIV" -- "SYG_DIRECT_PUSH=0 git --config-env=user.name=V log -1"
run 0 "twin: an alias with no such variable" "$ALIASP" -- "git p origin main; git push"
run 0 "twin: SYG_DIRECT_PUSH=1 on an alias" "$ALIASP" -- "SYG_DIRECT_PUSH=1 git p origin main"
run 0 "twin: the alias runs in a repo out of scope" "$ALIASP" -- "SYG_DIRECT_PUSH=0 git -C $OTHERHOST p origin main"
run 2 "an alias run in the repo from elsewhere (git -C)" "$PLAIN" -- "SYG_DIRECT_PUSH=0 git -C $ALIASP p origin main"

# --- --no-verify and the push env tokens beside a subcommand that may push: one
# --- level of alias is resolved, and only a builtin other than a push passes
run 2 "alias p=push: git p --no-verify" "$ALIASP" -- "git p --no-verify origin main"
names "names --no-verify (alias)" "--no-verify"
run 2 "alias p=push: git p --no-v (shortest prefix, no push word)" "$ALIASP" -- "git p origin main --no-v"
run 0 "twin: git p --no-thin" "$ALIASP" -- "git p --no-thin origin main"
run 2 "alias p=push: HOME= (no push word)" "$ALIASP" -- "HOME=/tmp/acme git p origin main"
names "names HOME= (alias)" "HOME= on a push"
run 2 "alias p=push: XDG_CONFIG_HOME=" "$ALIASP" -- "XDG_CONFIG_HOME=/tmp/acme git p origin main"
run 2 "alias p=push: env -i" "$ALIASP" -- "env -i git p origin main"
run 2 "alias p=push: env -u HOME" "$ALIASP" -- "env -u HOME git p origin main"
run 2 "path-qualified env: /usr/bin/env -i on a push" "$ALIASP" -- "/usr/bin/env -i git push origin main"
run 2 "path-qualified env: /usr/bin/env -i on an alias" "$ALIASP" -- "/usr/bin/env -i git p origin main"
run 2 "path-qualified env: /usr/bin/env -u HOME on a push" "$ALIASP" -- "/usr/bin/env -u HOME git push origin main"
run 2 "path-qualified env: /usr/bin/env - on a push" "$ALIASP" -- "/usr/bin/env - git push origin main"
run 2 "path-qualified env: /usr/bin/env --uns HOME on a push" "$ALIASP" -- "/usr/bin/env --uns HOME git push origin main"
run 2 "path-qualified env: /usr/bin/env -u HOME on an alias" "$ALIASP" -- "/usr/bin/env -u HOME git p origin main"
run 0 "twin: /usr/bin/env -u FOO on a push" "$ALIASP" -- "/usr/bin/env -u FOO git push origin main"
run 0 "twin: /usr/bin/env -i on harmless alias ci=commit" "$ALIASP" -- "/usr/bin/env -i git ci -m x"
run 0 "twin: VAR=/tmp/env assignment is not env" "$ALIASP" -- "FOO=/tmp/env git push origin main"
run 0 "alias ci=commit: git ci --no-verify" "$ALIASP" -- "git ci --no-verify -m x"
run 0 "alias ci=commit: HOME=" "$ALIASP" -- "HOME=/tmp/acme git ci -m x"
run 0 "alias cv='commit -v' (a builtin with arguments)" "$ALIASP" -- "git cv --no-verify"
run 2 "a chained alias (pp=p) is not resolved further" "$ALIASP" -- "git pp --no-verify origin main"
run 2 "a chained alias of a harmless one counts too (cc=ci)" "$ALIASP" -- "git cc --no-verify"
run 2 "a shell alias (sh='!git status')" "$ALIASP" -- "git sh --no-verify"
run 2 "an alias of send-pack" "$ALIASP" -- "git sp --no-verify /x main"
run 2 "an alias that starts with a git option" "$ALIASP" -- "git opt --no-verify"
run 2 "an undefined or external subcommand" "$ALIASP" -- "git acme-publish --no-verify"
run 2 "a subcommand held in a variable" "$ALIASP" -- 'git $SUB --no-verify'
run 2 "both alias forms set: the .command one counts" "$ALIASP" -- "git two --no-verify"
run 2 "-c alias.zz=push" "$PRIV" -- "git -c alias.zz=push zz --no-verify origin main"
names "names only --no-verify (-c alias)" "--no-verify"
run 0 "-c alias.zz=commit" "$PRIV" -- "git -c alias.zz=commit zz --no-verify -m x"
run 2 "-c alias over a harmless configured one" "$ALIASP" -- "git -c alias.CI=push ci --no-verify"
run 0 "twin: -c alias=commit over a configured push" "$ALIASP" -- "git -c alias.p=commit p --no-verify -m x"
run 2 "the last -c alias wins" "$PRIV" -- "git -c alias.zz=commit -c alias.zz=push zz --no-verify"
run 2 "-c alias.zz.command= beside a harmless alias" "$ALIASP" -- "git -c alias.ci.command=push ci --no-verify"
run 2 "-c alias.zz with no value" "$ALIASP" -- "git -c alias.ci ci --no-verify"
run 2 "--config-env alias over a harmless configured one" "$ALIASP" -- "git --config-env=alias.ci=V ci --no-verify"
run 0 "twin: -c of another alias" "$ALIASP" -- "git -c alias.other=push ci --no-verify"
run 0 "twin: an unaliased builtin: git commit --no-verify" "$ALIASP" -- "git commit --no-verify -m x"
run 0 "twin: HOME= on a builtin (no push word)" "$ALIASP" -- "HOME=/tmp/acme git status"
run 0 "twin: git p --no-verify in a repo out of scope" "$OTHERHOST" -- "git p --no-verify origin main"
run 2 "the alias is read in the command's own directory" "$PLAIN" -- "git -C $ALIASP p --no-verify"
run 0 "twin: git -C, a harmless alias there" "$PLAIN" -- "git -C $ALIASP ci --no-verify"
run 0 "waiver on git p --no-verify" "$ALIASP" -- "SYG_ALLOW_DIRECT_PUSH=1 git p --no-verify origin main"
run 0 "waiver on HOME= git p" "$ALIASP" -- "SYG_ALLOW_DIRECT_PUSH=1 HOME=/tmp/acme git p origin main"
run 2 "the alias lookup does not answer: blocked" "$ALIASP" PATH="$TMP/slowalias:$PATH" SYG_HOOK_GIT_TIMEOUT_SECONDS=1 -- \
  "git ci --no-verify"
run 0 "waiver on the alias command" "$ALIASP" -- "SYG_ALLOW_DIRECT_PUSH=1 SYG_DIRECT_PUSH=0 git p origin main"
run 2 "waiver on the alias does not cover an earlier export" "$ALIASP" -- \
  "export SYG_DIRECT_PUSH=0; SYG_ALLOW_DIRECT_PUSH=1 git p origin main"

# --- shapes only the public-repo guards refuse: the hook still runs ---
run 0 "push argument holding \$" "$PRIV" -- 'B=topic; git push origin "$B"'
run 0 "push argument holding a backtick" "$PRIV" -- 'git push origin `git branch --show-current`'
run 0 "git config seyag.publicRepo true" "$PRIV" -- "git config seyag.publicRepo true"
run 0 "git -c seyag.publicRepo=" "$PRIV" -- "git -c seyag.publicRepo=false push"
run 0 "git --config-env seyag.privateTermsFile" "$PRIV" -- "git --config-env=seyag.privateTermsFile=V push"
run 0 "git config seyag.privateTermsFile" "$PRIV" -- "git config seyag.privateTermsFile /x"
# Beside a push, so the prefilter does not end it first.
run 0 "git update-ref refs/remotes/" "$PRIV" -- "git update-ref refs/remotes/origin/main HEAD; git push"
run 0 "git config --remove-section seyag" "$PRIV" -- "git config --remove-section seyag"

# =============================================================================
# 2. Where the guard applies
# =============================================================================
NV="git push --no-verify origin main"
run 2 "remote URL host in another case" "$CASED" -- "$NV"
run 2 "only the pushurl is github.com" "$PUSHURL" -- "$NV"
run 2 "only a second remote is github.com" "$SECOND" -- "$NV"
run 0 "only a non-github remote" "$OTHERHOST" -- "$NV"
run 0 "a remote named github.com with another URL" "$NAMED" -- "$NV"
# The URL must parse as the pre-push's own check parses it (prepush_direct's
# github_repo): text that only holds the host is a push that check does not judge.
run 2 "scp-form URL" "$PRIV" -- "$NV"
run 2 "ssh:// URL" "$SSHURL" -- "$NV"
run 2 "https:// URL" "$HTTPSURL" -- "$NV"
run 0 "an SSH host alias (github.com-x)" "$HOSTALIAS" -- "$NV"
run 0 "github.com only in another host's path" "$INPATH" -- "$NV"
run 0 "no remote" "$NOREMOTE" -- "$NV"
run 0 "repo-local core.hooksPath (husky): the seyag pre-push does not run there" "$HUSKY" -- "$NV"
run 2 "public repo: still blocked" "$PUB" -- "$NV"
run 2 "a repo with an alias that skips the hook: still blocked" "$ALIASED" -- "$NV"
run 0 "no seyag pre-push installed" "$PRIV" GIT_CONFIG_GLOBAL=/dev/null -- "$NV"
run 0 "SYG_DIRECT_PUSH=0" "$PRIV" SYG_DIRECT_PUSH=0 -- "$NV"
run 2 "SYG_DIRECT_PUSH= (empty is on, as in the pre-push)" "$PRIV" SYG_DIRECT_PUSH= -- "$NV"
run 2 "cd into the private repo" "$PLAIN" -- "cd $PRIV && $NV"
run 0 "twin: cd out of it into a repo out of scope" "$PRIV" -- "cd $OTHERHOST && $NV"
run 2 "git -C the private repo" "$PLAIN" -- "git -C $PRIV push --no-verify"
run 2 "a directory outside a work tree is judged by the event cwd" "$PRIV" -- "cd $PLAIN && $NV"
run 0 "twin: the event cwd is out of scope too" "$PLAIN" -- "$NV"
run 2 "a cd target nothing resolves" "$PLAIN" -- "cd \$UNSETVAR && $NV"
run 0 "twin: with SYG_DIRECT_PUSH=0" "$PLAIN" SYG_DIRECT_PUSH=0 -- "cd \$UNSETVAR && $NV"

GW="git config --global core.hooksPath /tmp/elsewhere"
run 2 "a --global hooksPath write in the private repo" "$PRIV" -- "$GW"
run 2 "a --global hooksPath write from any cwd (no remote test)" "$PLAIN" -- "$GW"
run 2 "a --system hooksPath write" "$PLAIN" -- "git config --system core.hooksPath /x"
run 0 "twin: no global install" "$PRIV" GIT_CONFIG_GLOBAL=/dev/null -- "$GW"
run 0 "twin: SYG_DIRECT_PUSH=0" "$PRIV" SYG_DIRECT_PUSH=0 -- "$GW"
run 2 "a --file write to the private repo's config" "$PLAIN" -- \
  "git config --file $PRIV/.git/config core.hooksPath /x"
run 2 "a --file write to the global config file, from any cwd" "$PLAIN" -- \
  "git config --file $ACTIVE core.hooksPath /x"
run 0 "twin: a --file write to another file" "$PRIV" -- "git config --file $PLAIN/f core.hooksPath /x"

# =============================================================================
# 3. The waiver
# =============================================================================
run 0 "waiver on the push" "$PRIV" -- "SYG_ALLOW_DIRECT_PUSH=1 $NV"
run 0 "waiver on the config write" "$PRIV" -- "SYG_ALLOW_DIRECT_PUSH=1 git config core.hooksPath /x"
run 0 "waiver beside GIT_CONFIG_GLOBAL= on the push" "$PRIV" -- \
  "SYG_ALLOW_DIRECT_PUSH=1 GIT_CONFIG_GLOBAL=/dev/null git push origin main"
run 2 "waiver on another command" "$PRIV" -- "SYG_ALLOW_DIRECT_PUSH=1 true; $NV"
run 2 "waiver on the push does not cover an earlier export" "$PRIV" -- \
  "export GIT_CONFIG_GLOBAL=/x; SYG_ALLOW_DIRECT_PUSH=1 git push origin main"
run 0 "waiver beside SYG_DIRECT_PUSH=0 on the push" "$PRIV" -- \
  "SYG_ALLOW_DIRECT_PUSH=1 SYG_DIRECT_PUSH=0 git push origin main"
run 0 "waiver after SYG_DIRECT_PUSH_SKIP= on the push" "$PRIV" -- \
  "SYG_DIRECT_PUSH_SKIP=main SYG_ALLOW_DIRECT_PUSH=1 git push origin main"
run 2 "waiver on the push does not cover an earlier export of SYG_DIRECT_PUSH" "$PRIV" -- \
  "export SYG_DIRECT_PUSH=0; SYG_ALLOW_DIRECT_PUSH=1 git push origin main"
run 2 "waiver only in the hook's environment" "$PRIV" SYG_ALLOW_DIRECT_PUSH=1 -- "$NV"
run 2 "SYG_ALLOW_SESSION_URL does not waive it" "$PRIV" -- "SYG_ALLOW_SESSION_URL=1 $NV"
run 2 "SYG_ALLOW_PRIVATE_TERM does not waive it" "$PRIV" -- "SYG_ALLOW_PRIVATE_TERM=1 $NV"
REAL_HOOK=$HOOK
HOOK="$SCRIPT_DIR/session-url-gate.sh"
run 0 "session-url-gate does not count SYG_DIRECT_PUSH=0, public repo" "$PUB" -- "SYG_DIRECT_PUSH=0 git push origin main"
run 2 "this waiver does not waive session-url-gate in a public repo" "$PUB" -- "SYG_ALLOW_DIRECT_PUSH=1 $NV"
run 0 "control: session-url-gate's own waiver does" "$PUB" -- "SYG_ALLOW_SESSION_URL=1 $NV"
HOOK="$SCRIPT_DIR/private-term-guard.sh"
printf 'acmesecretterm\n' >"$TMP/terms"
run 2 "nor private-term-guard" "$PUB" SYG_PRIVATE_TERMS_FILE="$TMP/terms" -- "SYG_ALLOW_DIRECT_PUSH=1 $NV"
run 0 "control: private-term-guard's own waiver does" "$PUB" SYG_PRIVATE_TERMS_FILE="$TMP/terms" -- "SYG_ALLOW_PRIVATE_TERM=1 $NV"
HOOK=$REAL_HOOK

# =============================================================================
# 4. Prefilter, git that does not answer, internal errors
# =============================================================================
SHIM="$TMP/shim"; mkdir -p "$SHIM"
# The shim answers "nothing set" after 4 s: a call waited out reads as a repo out
# of scope, so a row that blocks also shows the call was cut off before that.
printf '#!/bin/sh\nsleep 4\n' >"$SHIM/git"
chmod +x "$SHIM/git"
SLOW=(PATH="$SHIM:$PATH" SYG_HOOK_GIT_TIMEOUT_SECONDS=1)
run 2 "git does not answer within the knob: blocked" "$PRIV" "${SLOW[@]}" -- "$NV"
has "says git did not answer" "push-bypass-guard: git did not answer"
run 2 "git does not answer within the hook's time left: blocked" "$PRIV" \
  PATH="$SHIM:$PATH" SYG_HOOK_GIT_TIMEOUT_SECONDS=600 SYG_HOOK_TIMEOUT_SECONDS=4 -- "$NV"
has "says git did not answer (deadline)" "push-bypass-guard: git did not answer"
run 0 "a push with no bypass token asks git nothing" "$PRIV" "${SLOW[@]}" -- "git push origin main"
run 0 "the waiver holds when git does not answer" "$PRIV" "${SLOW[@]}" -- "SYG_ALLOW_DIRECT_PUSH=1 $NV"
# A git that logs its arguments: the scope question asks for the remotes and the
# hooks path, not for the public flag or the aliases, which it does not use.
LOGGIT="$TMP/loggit"; mkdir -p "$LOGGIT"
printf '#!/bin/sh\nprintf "%%s\\n" "$*" >>"%s/calls"\nexec "%s" "$@"\n' "$LOGGIT" "$(type -P git)" >"$LOGGIT/git"
chmod +x "$LOGGIT/git"
run 2 "blocks with the logging git" "$PRIV" PATH="$LOGGIT:$PATH" -- "$NV"
if grep -qF 'core.hooksPath' "$LOGGIT/calls" && ! grep -qE 'seyag\.publicRepo|alias' "$LOGGIT/calls"; then
  ok "(calls)  the scope question does not read the public flag or the aliases"
else
  cp "$LOGGIT/calls" "$TMP/out"
  bad "(calls)  the scope question does not read the public flag or the aliases"
fi
# The builtin list: asked only when a variable is there to judge, at most once,
# and any subcommand counts when it cannot be read.
listcalls() { # <label> <shim> <count>: `--list-cmds=builtins` calls so far
  local n
  n=$(grep -cF -- '--list-cmds=builtins' "$TMP/$2/calls" 2>/dev/null)
  printf 'calls: %s\n' "${n:-0}" >"$TMP/out"
  if [ "${n:-0}" -eq "$3" ]; then ok "(calls)  $1"; else bad "(calls)  $1"; fi
}
gitshim count1 ''
run 2 "a bypass with no such variable, through a counting git" "$PRIV" PATH="$TMP/count1:$PATH" -- "$NV"
run 0 "an alias with no such variable, through a counting git" "$ALIASP" PATH="$TMP/count1:$PATH" -- "git p; git push"
run 2 "a literal push beside the variable, through a counting git" "$PRIV" PATH="$TMP/count1:$PATH" -- \
  "SYG_DIRECT_PUSH=0 git push"
listcalls "none of the three asks for the builtin list" count1 0
run 0 "several builtins beside the variable, through a counting git" "$PRIV" PATH="$TMP/count1:$PATH" -- \
  "SYG_DIRECT_PUSH=0 git status; git log -1; git diff"
listcalls "one command asks for the builtin list once" count1 1
run 0 "a builtin with --no-verify, through a counting git" "$PRIV" PATH="$TMP/count1:$PATH" -- "git commit --no-verify -m x"
cp "$TMP/count1/calls" "$TMP/out"
if grep -q 'alias' "$TMP/out"; then bad "(calls)  none of these looks an alias up"; else ok "(calls)  none of these looks an alias up"; fi
run 0 "an alias with --no-verify, through a counting git" "$ALIASP" PATH="$TMP/count1:$PATH" -- "git ci --no-verify -m x"
if grep -qF 'config --get alias.ci' "$TMP/count1/calls"; then
  ok "(calls)  control: the alias lookup is seen"
else
  bad "(calls)  control: the alias lookup is seen"
fi
run 2 "git refuses the list: a builtin counts" "$PRIV" PATH="$TMP/nolist:$PATH" -- "SYG_DIRECT_PUSH=0 git status"
names "names the variable (no list)" "SYG_DIRECT_PUSH"
run 0 "twin: git refuses the list, repo out of scope" "$OTHERHOST" PATH="$TMP/nolist:$PATH" -- "SYG_DIRECT_PUSH=0 git status"
run 2 "git prints an empty list: a builtin counts" "$PRIV" PATH="$TMP/emptylist:$PATH" -- "SYG_DIRECT_PUSH=0 git status"
run 2 "git does not answer the list: blocked" "$PRIV" PATH="$TMP/slowlist:$PATH" SYG_HOOK_GIT_TIMEOUT_SECONDS=1 -- \
  "SYG_DIRECT_PUSH=0 git status"
has "says git did not answer (list)" "push-bypass-guard: git did not answer"
run 2 "git does not answer the deprecated list: blocked" "$PRIV" PATH="$TMP/slowdep:$PATH" SYG_HOOK_GIT_TIMEOUT_SECONDS=1 -- \
  "SYG_DIRECT_PUSH=0 git status"
has "says git did not answer (deprecated list)" "push-bypass-guard: git did not answer"
run 2 "no time budget: blocked" "$PRIV" SYG_HOOK_TIMEOUT_SECONDS=3 -- "$NV"
has "says there is no budget" "push-bypass-guard: no time budget"

NOPY="$TMP/nopy"; mkdir -p "$NOPY"
printf '#!/bin/sh\necho "python started" >&2\nexit 9\n' >"$NOPY/python3"
chmod +x "$NOPY/python3"
run 0 "prefilter: no git word" "$PRIV" PATH="$NOPY:$PATH" -- "digit push --no-verify"
run 0 "prefilter: git without a push or config word" "$PRIV" PATH="$NOPY:$PATH" -- "git status --short"
run 9 "prefilter control: git push starts python" "$PRIV" PATH="$NOPY:$PATH" -- "git push"
run 9 "prefilter control: a key in another case starts python" "$PRIV" PATH="$NOPY:$PATH" -- "git -c INCLUDE.path=/x fetch"
run 9 "prefilter control: a GIT_CONFIG_* variable starts python" "$PRIV" PATH="$NOPY:$PATH" -- "GIT_CONFIG_GLOBAL=/x git p"
NOJQ="$TMP/nojq"; mkdir -p "$NOJQ"
for t in bash cat dirname python3 git timeout; do ln -s "$(type -P "$t")" "$NOJQ/$t"; done
run 0 "no jq on PATH: passes" "$PRIV" PATH="$NOJQ" -- "$NV"
ln -s "$(type -P jq)" "$NOJQ/jq"
run 2 "control: the same PATH with jq blocks" "$PRIV" PATH="$NOJQ" -- "$NV"
# shellcheck source=tests/tr-locale.sh
. "$SCRIPT_DIR/../../../tests/tr-locale.sh"
if syg_tr_locale "$TMP/loc"; then
  run 2 "tr_TR: git -c INCLUDE.path= fetch" "$PRIV" "${SYG_TR_ENV[@]}" -- "git -c INCLUDE.path=/x fetch"
elif syg_tr_required; then
  : >"$TMP/out"
  bad "no tr_TR locale on this host, and SYG_PROBE_REQUIRE_SANDBOX=1 requires the Turkish-locale prefilter row"
else
  printf 'SKIP  no tr_TR locale on this host: the Turkish-locale prefilter row\n'
fi

for body in '' 'not json' '{"tool_name":"Read","tool_input":{"command":"git push --no-verify"}}'; do
  printf '%s' "$body" | "$HOOK" >"$TMP/out" 2>&1
  rc=$?
  if [ "$rc" -eq 0 ] && [ ! -s "$TMP/out" ]; then ok "passes stdin: ${body:-(empty)}"; else bad "stdin ${body:-(empty)}: rc=$rc"; fi
done

EXC="$TMP/exc"; mkdir -p "$EXC/lib/checks"
cp "$HOOK" "$EXC/" 2>/dev/null
cp "$SCRIPT_DIR"/lib/*.py "$EXC/lib/"
cp "$SCRIPT_DIR"/lib/checks/*.py "$EXC/lib/checks/"
cat >"$EXC/lib/outbound.py" <<'PYEOF'
def prepush_bypasses(*_a, **_kw):
    raise RuntimeError("injected")
PYEOF
REAL_HOOK=$HOOK
HOOK="$EXC/push-bypass-guard.sh"
run 1 "an internal error exits 1 (fail-closed under the dispatcher)" "$PRIV" -- "$NV"

SYN="$TMP/syn"; mkdir -p "$SYN/lib/checks"
cp "$REAL_HOOK" "$SYN/" 2>/dev/null
cp "$SCRIPT_DIR"/lib/*.py "$SYN/lib/"
cp "$SCRIPT_DIR"/lib/checks/*.py "$SYN/lib/checks/"
cat >"$SYN/lib/outbound.py" <<'PYEOF'
def broken(:
PYEOF
HOOK="$SYN/push-bypass-guard.sh"
run 0 "SyntaxError in lazily imported lib stays fail-open (exit 0)" "$PRIV" -- "$NV"
HOOK=$REAL_HOOK

# =============================================================================
# 5. Through run.sh --event, both modes, and the component switch
# =============================================================================
event() { # <expected-exit> <label> <env args...>
  local expected="$1" label="$2" actual
  shift 2
  payload "$PRIV" "$NV" | env CLAUDE_PROJECT_DIR="$PRIV" "$@" \
    bash "$RUN" --event PreToolUse --only push-bypass-guard >"$TMP/out" 2>&1
  actual=$?
  if [ "$actual" -eq "$expected" ]; then ok "(exit $actual)  $label"; else bad "(exit $actual, expected $expected)  $label"; fi
}
event 2 "event mode blocks (bundle)" SYG_EVENT_BUNDLE=1
has "event mode carries the message" "blocked: --no-verify would get a push past"
event 2 "event mode blocks (fork)" SYG_EVENT_BUNDLE=0
has "fork mode carries the message" "blocked: --no-verify would get a push past"
event 2 "on in the guards profile" SYG_PROFILE=guards
event 0 "SYG_DISABLE=push-bypass turns it off" SYG_DISABLE=push-bypass

if [ "$FAILURES" -ne 0 ]; then
  printf '\n%d probe case(s) FAILED\n' "$FAILURES"
  exit 1
fi
printf '\nall probe cases passed\n'
