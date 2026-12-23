#!/usr/bin/env bash
# Cloud VM setup for this repo (TASK-316), run once per cloud run from the checkout root.
# It prints what the VM has, installs the suite's missing tools where it can, prepares the sandbox
# where it can (root only), and writes an env file that every later Bash call sources (the Bash tool
# keeps no exports between calls). As root, it also copies the checkout to an unprivileged test user
# and prints the line that runs the suite as that user: the permission-denial probes can't fail as
# root, and SYG_PROBE_REQUIRE_SANDBOX=1 in the env file turns "this VM can't sandbox" into a failure.
# Exit codes: 0 = env file written; 1 = the checkout root or the env file could not be written (no
# env file); 2 = refused (CLAUDE_CODE_REMOTE is not "true", so this is not a cloud session).
# Installs, sandbox prep and the test user are best effort and reported, so the run shows what is
# still missing. Report lines it can print:
#   == host, == installs (best effort), == sandbox host prep, == env file <path>, == test user
#   <tool>: <path|MISSING>; installed <pkg>; install FAILED: <pkg> (status N) and apt's last lines;
#   apt-get update failed (status N), retrying in <S> s; apt-get update failed again (status N);
#   no apt-get; still missing: <pkgs>; <tool>: STILL MISSING after installs;
#   installed gitleaks; install FAILED: gitleaks (status N) and the last lines of
#   tests/install-gitleaks.sh (into /usr/local/bin as root, else ~/.local/bin);
#   sandbox prep: <what changed>; sandbox prep FAILED: <what>; test user note: <info>; test user FAILED: <why>;
#   sandbox as <user>: bwrap=ok|no|timeout|? pasta=ok|no|timeout|?; tun: MISSING (or the ls -l line);
#   suite as <user>: runuser -u <user> -- bash -c <command>
set -u
cd "$(dirname "$0")"/../.. || exit 1
[ "${CLAUDE_CODE_REMOTE:-}" = true ] || { echo "cloud setup: refusing: CLAUDE_CODE_REMOTE is not true (not a cloud session)" >&2; exit 2; }
envf=${CLOUD_ENV_FILE:-/tmp/cloud-env.sh}

echo "== host"
uname -n; nproc; . /etc/os-release 2>/dev/null && echo "${PRETTY_NAME:-unknown}"
echo "bash: $BASH_VERSION"
for t in jq python3 git grep bwrap pasta ip column timeout flock script gitleaks; do
  printf '%s: %s\n' "$t" "$(command -v "$t" || echo MISSING)"
done

# command:package pairs the suite calls. Re-checked after the installs below.
pairs="jq:jq python3:python3 bwrap:bubblewrap pasta:passt ip:iproute2 column:bsdextrautils flock:util-linux script:bsdutils"
echo "== installs (best effort)"
need=()
for cp in $pairs; do
  command -v "${cp%%:*}" >/dev/null || need+=("${cp#*:}")
done
if [ ${#need[@]} -gt 0 ]; then
  sudo=; [ "$(id -u)" = 0 ] || sudo="sudo -n"
  if command -v apt-get >/dev/null; then
    # apt's own error is kept and its last lines printed on failure. The update gets one retry.
    alog=$(mktemp) || alog=/dev/null
    apt_tail() { tail -n 3 "$alog" | cut -c1-200 | sed 's/^/  apt: /'; }
    wait_s=${CLOUD_APT_RETRY_SLEEP:-15}   # a probe sets this to 0
    for try in 1 2; do   # each failure line carries the status: a timeout (124) prints nothing else
      if timeout -k 10 120 $sudo apt-get update -qq >"$alog" 2>&1; then break; else rc=$?; fi
      if [ "$try" = 1 ]; then echo "apt-get update failed (status $rc), retrying in $wait_s s:"; apt_tail; sleep "$wait_s"
      else echo "apt-get update failed again (status $rc):"; apt_tail; fi
    done
    for p in "${need[@]}"; do
      if timeout -k 10 180 $sudo env DEBIAN_FRONTEND=noninteractive apt-get install -y -qq "$p" >"$alog" 2>&1; then echo "installed $p"
      else rc=$?; echo "install FAILED: $p (status $rc)"; apt_tail; fi
    done
    [ "$alog" = /dev/null ] || rm -f "$alog"
  else
    echo "no apt-get; still missing: ${need[*]}"
  fi
fi
# gitleaks has no apt package: the repo's own script installs the pinned release.
gpath=
if ! command -v gitleaks >/dev/null; then
  if [ "$(id -u)" = 0 ]; then gdest=/usr/local/bin; else gdest="$HOME/.local/bin"; fi
  if gout=$(timeout -k 10 420 bash tests/install-gitleaks.sh "$gdest" 2>&1); then
    echo "installed gitleaks"
    # Not on PATH yet (~/.local/bin on many hosts): put it there, here and in the env file.
    command -v gitleaks >/dev/null || { gpath=$gdest; PATH="$gdest:$PATH"; }
  else rc=$?; echo "install FAILED: gitleaks (status $rc)"; tail -n 3 <<<"$gout" | cut -c1-200 | sed 's/^/  gitleaks: /'; fi
fi
for cp in $pairs gitleaks; do
  command -v "${cp%%:*}" >/dev/null || echo "${cp%%:*}: STILL MISSING after installs"
done

echo "== sandbox host prep"
if [ "$(id -u)" = 0 ]; then
  # Others need read and write on the tun device for pasta (the mode's last digit is 6 or 7).
  if [ -e /dev/net/tun ]; then
    case "$(stat -c %a /dev/net/tun)" in
      *[67]) ;;
      *) if chmod 666 /dev/net/tun; then echo "sandbox prep: chmod 666 /dev/net/tun"
         else echo "sandbox prep FAILED: chmod 666 /dev/net/tun"; fi ;;
    esac
  fi
  f=/proc/sys/kernel/apparmor_restrict_unprivileged_userns
  if [ -e "$f" ] && [ "$(cat "$f")" = 1 ]; then
    if echo 0 > "$f"; then echo "sandbox prep: $f 1 -> 0"; else echo "sandbox prep FAILED: write 0 to $f"; fi
  fi
  f=/proc/sys/kernel/unprivileged_userns_clone
  if [ -e "$f" ] && [ "$(cat "$f")" = 0 ]; then
    if echo 1 > "$f"; then echo "sandbox prep: $f 0 -> 1"; else echo "sandbox prep FAILED: write 1 to $f"; fi
  fi
else
  echo "sandbox prep: skipped (not root)"
fi

write_env_exports() {
  printf '%s\n' \
    'export SYG_PROBE_REQUIRE_SANDBOX=1' \
    'export PYTHONDONTWRITEBYTECODE=1' \
    'export LC_ALL=C.UTF-8'
  [ -z "$gpath" ] || printf 'export PATH=%q:"$PATH"\n' "$gpath"
}

tmp=$(mktemp "$envf.XXXXXX") || { echo "cloud setup: can't create a temp file beside $envf" >&2; exit 1; }
{ echo "# written by .claude/cloud/setup.sh; source before running repo tools" \
  && write_env_exports
} > "$tmp" && mv -fT -- "$tmp" "$envf" || { rm -f "$tmp"; echo "cloud setup: can't write $envf" >&2; exit 1; }
echo "== env file $envf"; cat "$envf"
echo "user $(id -un) (uid $(id -u))"

# sandbox_line USER DIR [ENVFILE]: bwrap and pasta verdicts for USER in the checkout at DIR, then the tun device.
sandbox_line() {
  local u=$1 d=$2 uenv=${3:-} out rc b p
  local probe='. tests/sandbox-capable.sh && { syg_can_bwrap && echo bwrap=ok || echo bwrap=no; } && { syg_can_pasta && echo pasta=ok || echo pasta=no; }'
  [ -n "$uenv" ] && probe=". $(printf %q "$uenv") && $probe"
  local runner=()
  [ "$(id -u)" = 0 ] && runner=(runuser -u "$u" --)
  out=$(cd "$d" && timeout 30 "${runner[@]}" bash -c "$probe" 2>/dev/null); rc=$?
  b=$(sed -n 's/^bwrap=//p' <<<"$out"); p=$(sed -n 's/^pasta=//p' <<<"$out")
  if [ "$rc" = 124 ]; then
    if [ -z "$b" ]; then b="timeout"
    elif [ -z "$p" ]; then p="timeout"; fi
  fi
  echo "sandbox as $u: bwrap=${b:-?} pasta=${p:-?}"
  ls -l /dev/net/tun 2>/dev/null || echo "tun: MISSING"
}

# Root ignores file modes, so the suite's permission-denial checks can't fail as root. As root, copy
# the checkout to an unprivileged user and print the line that runs the suite as that user. Best
# effort: any failed step says so, and the suite still runs as root with the env file above.
src=$(pwd -P)
if [ "$(id -u)" != 0 ]; then
  sandbox_line "$(id -un)" "$src"
  exit 0
fi
echo "== test user"
tuser=${CLOUD_TEST_USER:-cloudtest}
user_fail() { echo "test user FAILED: $1; run the suite as root"; sandbox_line "$(id -un)" "$src"; exit 0; }
[[ $tuser =~ ^[a-z_][a-z0-9_-]*$ ]] || user_fail "invalid user name: $tuser"
existed=0
if id "$tuser" >/dev/null 2>&1; then
  existed=1
else
  useradd -m "$tuser" >/dev/null 2>&1 || user_fail "useradd $tuser"
fi
tpasswd=$(getent passwd "$tuser") || tpasswd=
tuid=; thome=
IFS=: read -r _ _ tuid _ _ thome _ <<< "$tpasswd"
[[ $tuid =~ ^[0-9]+$ ]] && [ "$((10#$tuid))" -ne 0 ] || user_fail "refusing uid ${tuid:-unknown} for $tuser"
[ -n "$thome" ] && [ "$thome" != / ] && [ -d "$thome" ] && [ ! -L "$thome" ] || user_fail "invalid home for $tuser"
twork="$thome/cloud"; trepo="$twork/repo"   # fixed names, so a checkout called anything can't collide
[ ! -L "$twork" ] && [ ! -L "$trepo" ] || user_fail "refusing symlinked workspace under $thome"
[ "$existed" = 1 ] && echo "test user note: $tuser already existed (uid $tuid); replacing $trepo"
# cp -a, not rsync (rsync can be one of the failed installs). A re-run clears stale files first.
[ -n "$src" ] && [ "$src" != / ] || user_fail "copy into $twork (no source dir)"
rm -rf -- "$trepo" && mkdir -p "$trepo" && cp -a -- "$src/." "$trepo/" || user_fail "copy into $twork"
chown -R "$tuser:" "$twork" || user_fail "chown $twork"
uenv="$envf.user"
utmp=$(mktemp "$uenv.XXXXXX") || user_fail "create temp file for $uenv"
{ echo "# written by .claude/cloud/setup.sh for $tuser; source before running repo tools" \
  && write_env_exports \
  && echo '_p=; IFS=: read -ra _ds <<< "$PATH"; for _d in "${_ds[@]}"; do [ -n "$_d" ] && [ -d "$_d" ] && [ -x "$_d" ] && _p="${_p:+$_p:}$_d"; done; PATH=$_p; unset _p _d _ds'
} > "$utmp" && chmod 644 "$utmp" && mv -fT -- "$utmp" "$uenv" || { rm -f "$utmp"; user_fail "write $uenv"; }
sandbox_line "$tuser" "$trepo" "$uenv"
printf 'suite as %s: runuser -u %q -- bash -c %q\n' "$tuser" "$tuser" "cd $(printf %q "$trepo") && . $(printf %q "$uenv") && bash tests/run-probes.sh -j 0"
