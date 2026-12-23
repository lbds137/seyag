#!/usr/bin/env bash
# shellcheck disable=SC2034  # out, got, rc and check vars are read inside the eval'd check strings
# Probe for .claude/cloud/setup.sh (TASK-316). Covers CLAUDE_CODE_REMOTE refusal, non-root and
# root happy paths (test user copy, chown, env.user mode & PATH filtering, sandbox/suite lines),
# root user_fail fallback, apt-get retry/failure/re-check reporting, and index mode 100755.
# Hermetic: stubbed tools on PATH, tiny fixture repo, no real apt-get, no network.
set -u
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SU="$ROOT/.claude/cloud/setup.sh"
T=$(mktemp -d); trap 'chmod -R u+rwx "$T" 2>/dev/null; rm -rf "$T"' EXIT
pass=0; fail=0
ok() { pass=$((pass + 1)); echo "ok:   $1"; }
bad() { fail=$((fail + 1)); echo "FAIL: $1"; }
check() { if eval "$2"; then ok "$1"; else bad "$1"; fi; }

my_uid=$(id -u)

# 1. CLAUDE_CODE_REMOTE unset: refused, the variable is named, no env file
(cd "$ROOT" && env -u CLAUDE_CODE_REMOTE CLOUD_ENV_FILE="$T/env1.sh" bash "$SU" >/dev/null 2>"$T/err1"); rc=$?
check "unset CLAUDE_CODE_REMOTE: exit 2, stderr names it, no env file" '[ $rc -eq 2 ] && grep -q CLAUDE_CODE_REMOTE "$T/err1" && [ ! -e "$T/env1.sh" ]'

# 2. CLAUDE_CODE_REMOTE=false: refused
(cd "$ROOT" && CLAUDE_CODE_REMOTE=false CLOUD_ENV_FILE="$T/env2.sh" bash "$SU" >/dev/null 2>&1); rc=$?
check "CLAUDE_CODE_REMOTE=false: exit 2, no env file" '[ $rc -eq 2 ] && [ ! -e "$T/env2.sh" ]'

# Shared tool stubs (no real apt-get calls)
stub="$T/stub"; mkdir -p "$stub"
for t in jq python3 bwrap pasta ip column flock script gitleaks; do printf '#!/bin/sh\nexit 0\n' > "$stub/$t"; chmod +x "$stub/$t"; done
cat > "$stub/apt-get" <<EOF
#!/bin/sh
echo called > "$T/apt3.called"
exit 99
EOF
chmod +x "$stub/apt-get"

# 3. As an unprivileged user: the tools are stubbed, so no install runs; apt-get is stubbed to fail
#    loudly if it is ever called. The env file exports the sandbox requirement.
if [ "$my_uid" = 0 ]; then
  echo "SKIP: non-root case (run the probe as an unprivileged user)"
else
  out=$(cd "$ROOT" && PATH="$stub:$PATH" CLAUDE_CODE_REMOTE=true CLOUD_ENV_FILE="$T/env3.sh" bash "$SU" 2>&1); rc=$?
  got=$(bash -c '. "$1" && echo "$SYG_PROBE_REQUIRE_SANDBOX"' _ "$T/env3.sh" 2>&1)
  check "non-root: exit 0, env file exports SYG_PROBE_REQUIRE_SANDBOX=1" '[ $rc -eq 0 ] && [ "$got" = 1 ]'
  check "non-root: host and sandbox lines, no suite line, no install failure, apt-get not called" \
    'grep -q "^== host" <<<"$out" && grep -q "^sandbox as " <<<"$out" && ! grep -q "^suite as " <<<"$out" && ! grep -q "install FAILED" <<<"$out" && [ ! -e "$T/apt3.called" ]'
fi

# Tiny fixture checkout so cp -a is instant and sandbox probes stay hermetic even without rw /dev/net/tun
fx="$T/fxrepo"
mkdir -p "$fx/.claude/cloud" "$fx/tests" "$T/uhome"
cp "$SU" "$fx/.claude/cloud/setup.sh"
cat > "$fx/tests/sandbox-capable.sh" <<'EOF'
syg_can_bwrap() { return 0; }
syg_can_pasta() { return 0; }
EOF

# 4 & 5. Stubbed-root cases (skipped when running as real root so real host-prep paths are never touched)
if [ "$my_uid" = 0 ]; then
  echo "SKIP: stubbed-root cases (running as real root)"
else
  # 4. Root happy path (stubbed id, getent, chown, runuser)
  rs="$T/rs"; mkdir -p "$rs"
  real_id=$(type -P id)
  real_cp=$(type -P cp)
  cat > "$rs/id" <<EOF
#!/bin/sh
case "\${1:-}" in
  -u) echo 0 ;;
  -un) echo root ;;
  probeuser|root) exit 0 ;;
  *) exec "$real_id" "\$@" ;;
esac
EOF
  cat > "$rs/getent" <<EOF
#!/bin/sh
case "\${2:-}" in
  root) printf 'root:x:0:0::%s:/bin/sh\n' "$T/roothome" ;;
  probeuser) printf 'probeuser:x:1001:1001::%s:/bin/sh\n' "$T/uhome" ;;
  *) exit 2 ;;
esac
EOF
  cat > "$rs/chown" <<EOF
#!/bin/sh
printf '%s\n' "\$*" >> "$T/chown.log"
EOF
  cat > "$rs/runuser" <<'EOF'
#!/bin/sh
while [ $# -gt 0 ]; do
  case "$1" in
    -u) shift 2 ;;
    --) shift; break ;;
    *) break ;;
  esac
done
exec "$@"
EOF
  chmod +x "$rs/id" "$rs/getent" "$rs/chown" "$rs/runuser"

  out=$(PATH="$rs:$stub:$PATH" CLAUDE_CODE_REMOTE=true CLOUD_ENV_FILE="$T/env4.sh" CLOUD_TEST_USER=probeuser \
    bash "$fx/.claude/cloud/setup.sh" 2>&1); rc=$?
  got4=$(bash -c '. "$1" && echo "$SYG_PROBE_REQUIRE_SANDBOX"' _ "$T/env4.sh.user" 2>&1)
  mode4=$(stat -c %a "$T/env4.sh.user" 2>/dev/null || echo missing)
  want_suite="suite as probeuser: runuser -u probeuser -- bash -c $(printf %q "cd $(printf %q "$T/uhome/cloud/repo") && . $(printf %q "$T/env4.sh.user") && bash tests/run-probes.sh -j 0")"
  check "root happy path: exit 0, env.user mode 644 and exports SYG_PROBE_REQUIRE_SANDBOX=1" \
    '[ $rc -eq 0 ] && [ "$mode4" = 644 ] && [ "$got4" = 1 ]'
  check "root happy path: checkout copied, chown logged, existing-user note, sandbox and suite lines exact" \
    '[ -f "$T/uhome/cloud/repo/.claude/cloud/setup.sh" ] && grep -qxF -- "-R probeuser: $T/uhome/cloud" "$T/chown.log" && grep -q "^test user note: probeuser already existed" <<<"$out" && grep -q "^sandbox as probeuser: bwrap=ok pasta=ok$" <<<"$out" && grep -qxF -- "$want_suite" <<<"$out"'

  # 4b. User env PATH filtering
  mkdir -p "$T/pclosed" "$T/popen"
  chmod 000 "$T/pclosed"
  path_out=$(PATH="$T/pclosed:$T/popen::/usr/bin:/bin" /bin/bash -c '. "$1" && echo "$PATH"' _ "$T/env4.sh.user" 2>&1)
  chmod 700 "$T/pclosed"
  check "user env PATH filtering drops unsearchable and empty entries" \
    '[ "$path_out" = "$T/popen:/usr/bin:/bin" ]'

  # 5. Root user_fail fallback: failing copy still prints sandbox as root and omits suite line
  cat > "$rs/cp" <<EOF
#!/bin/sh
case "\$*" in
  *uhome/cloud*) exit 1 ;;
  *) exec "$real_cp" "\$@" ;;
esac
EOF
  chmod +x "$rs/cp"
  out=$(PATH="$rs:$stub:$PATH" CLAUDE_CODE_REMOTE=true CLOUD_ENV_FILE="$T/env5.sh" CLOUD_TEST_USER=probeuser \
    bash "$fx/.claude/cloud/setup.sh" 2>&1); rc=$?
  rm -f "$rs/cp"
  check "root user_fail: exit 0, test user FAILED, sandbox as root, no suite line, env file written" \
    '[ $rc -eq 0 ] && grep -q "^test user FAILED: copy into" <<<"$out" && grep -q "^sandbox as root: bwrap=ok pasta=ok$" <<<"$out" && ! grep -q "^suite as " <<<"$out" && [ -f "$T/env5.sh" ]'

  # 5b. Root uid-0 guard: CLOUD_TEST_USER=root is refused before touching its home dir
  mkdir -p "$T/roothome/cloud/repo"
  echo keep > "$T/roothome/cloud/repo/keep"
  out=$(PATH="$rs:$stub:$PATH" CLAUDE_CODE_REMOTE=true CLOUD_ENV_FILE="$T/env5b.sh" CLOUD_TEST_USER=root \
    bash "$fx/.claude/cloud/setup.sh" 2>&1); rc=$?
  check "root uid-0 guard: exit 0, refusing uid 0, sandbox as root, no suite line, home untouched" \
    '[ $rc -eq 0 ] && grep -q "^test user FAILED: refusing uid 0 for root" <<<"$out" && grep -q "^sandbox as root: bwrap=ok pasta=ok$" <<<"$out" && ! grep -q "^suite as " <<<"$out" && [ -f "$T/roothome/cloud/repo/keep" ]'

  # 5c. Symlinked workspace guard: symlinked $T/uhome/cloud is refused and target sentinel stays untouched
  rm -rf "$T/uhome/cloud"
  mkdir -p "$T/symtarget/repo"
  echo keep-sym > "$T/symtarget/repo/keep"
  ln -s "$T/symtarget" "$T/uhome/cloud"
  out=$(PATH="$rs:$stub:$PATH" CLAUDE_CODE_REMOTE=true CLOUD_ENV_FILE="$T/env5c.sh" CLOUD_TEST_USER=probeuser \
    bash "$fx/.claude/cloud/setup.sh" 2>&1); rc=$?
  rm -f "$T/uhome/cloud"
  check "root symlink guard: exit 0, refusing symlinked workspace, sandbox as root, no suite line, target untouched" \
    '[ $rc -eq 0 ] && grep -q "^test user FAILED: refusing symlinked workspace" <<<"$out" && grep -q "^sandbox as root: bwrap=ok pasta=ok$" <<<"$out" && ! grep -q "^suite as " <<<"$out" && [ -f "$T/symtarget/repo/keep" ]'
fi

# 6. apt retry, failure reporting, and STILL MISSING re-check (hermetic non-root id stub)
minbin="$T/minbin"; mkdir -p "$minbin"
for c in bash sh uname nproc git grep mktemp mv cat sed cut tail timeout sleep rm dirname env chmod stat ls; do
  cp_bin=$(type -P "$c") && ln -s "$cp_bin" "$minbin/$c"
done
cat > "$minbin/id" <<'EOF'
#!/bin/sh
case "${1:-}" in
  -u) echo 1000 ;;
  -un) echo nonroot ;;
  *) echo 1000 ;;
esac
EOF
cat > "$minbin/sudo" <<'EOF'
#!/bin/sh
[ "${1:-}" = -n ] && shift
exec "$@"
EOF
cat > "$minbin/apt-get" <<EOF
#!/bin/sh
case "\$1" in
  update)
    echo upd >> "$T/apt.calls"
    echo "E: fake mirror down"
    exit 100
    ;;
  install)
    if [ "\${4:-}" = jq ]; then
      printf '#!/bin/sh\nexit 0\n' > "$minbin/jq"
      chmod +x "$minbin/jq"
      exit 0
    fi
    echo "E: Unable to locate package \${4:-}"
    exit 100
    ;;
esac
EOF
chmod +x "$minbin/id" "$minbin/sudo" "$minbin/apt-get"

mkdir -p "$T/ghome"   # a scratch HOME: gitleaks is missing here, and its install goes to ~/.local/bin
out=$(env PATH="$minbin" HOME="$T/ghome" CLAUDE_CODE_REMOTE=true CLOUD_APT_RETRY_SLEEP=0 CLOUD_ENV_FILE="$T/env6.sh" \
  bash "$fx/.claude/cloud/setup.sh" 2>&1); rc=$?
apt_calls=$(wc -l < "$T/apt.calls" 2>/dev/null || echo 0)
apt_err_cnt=$(grep -cxF '  apt: E: fake mirror down' <<<"$out")
check "apt retry: exit 0, 2 update calls, both failure messages and apt tails printed" \
  '[ $rc -eq 0 ] && [ "$apt_calls" -eq 2 ] && grep -qxF "apt-get update failed (status 100), retrying in 0 s:" <<<"$out" && grep -qxF "apt-get update failed again (status 100):" <<<"$out" && [ "$apt_err_cnt" -eq 2 ]'
check "apt install: installed jq cleared from STILL MISSING; failed bubblewrap reported and STILL MISSING" \
  'grep -qxF "installed jq" <<<"$out" && grep -qxF "install FAILED: bubblewrap (status 100)" <<<"$out" && grep -qxF "  apt: E: Unable to locate package bubblewrap" <<<"$out" && grep -qxF "bwrap: STILL MISSING after installs" <<<"$out" && ! grep -qxF "jq: STILL MISSING after installs" <<<"$out"'

# 6b. gitleaks comes from tests/install-gitleaks.sh; a stub script stands in, so nothing is downloaded
gl_setup() { # gl_setup: runs setup.sh with the fixture's stub install script; sets out and rc
  out=$(env PATH="$minbin" HOME="$T/ghome" CLAUDE_CODE_REMOTE=true CLOUD_APT_RETRY_SLEEP=0 \
    CLOUD_ENV_FILE="$T/env6b.sh" bash "$fx/.claude/cloud/setup.sh" 2>&1); rc=$?
}
printf 'echo "no pinned build" >&2\nexit 3\n' > "$fx/tests/install-gitleaks.sh"
gl_setup
check "gitleaks install failed: exit 0, status and last line printed, STILL MISSING" \
  '[ $rc -eq 0 ] && grep -qxF "gitleaks: MISSING" <<<"$out" && grep -qxF "install FAILED: gitleaks (status 3)" <<<"$out" && grep -qxF "  gitleaks: no pinned build" <<<"$out" && grep -qxF "gitleaks: STILL MISSING after installs" <<<"$out"'
cat > "$fx/tests/install-gitleaks.sh" <<EOF
"$(type -P mkdir)" -p "\$1" && printf '#!/bin/sh\nexit 0\n' > "\$1/gitleaks" && chmod +x "\$1/gitleaks"
EOF
gl_setup
got=$(env PATH=/nowhere "$(type -P bash)" -c '. "$1" && command -v gitleaks' _ "$T/env6b.sh" 2>&1)
check "gitleaks installed into ~/.local/bin when not root: said so, not STILL MISSING, on the env file's PATH" \
  '[ $rc -eq 0 ] && [ "$got" = "$T/ghome/.local/bin/gitleaks" ] && grep -qxF "installed gitleaks" <<<"$out" && ! grep -q "FAILED: gitleaks\|gitleaks: STILL MISSING" <<<"$out"'
rm -f "$fx/tests/install-gitleaks.sh"

# 7. Existing directory as CLOUD_ENV_FILE: exit 1 and no leftover temp file (hermetic non-root id stub)
mkdir -p "$T/envdir" "$T/nrid"
cp "$minbin/id" "$T/nrid/id"
(PATH="$T/nrid:$stub:$PATH" CLAUDE_CODE_REMOTE=true CLOUD_ENV_FILE="$T/envdir" bash "$fx/.claude/cloud/setup.sh" >/dev/null 2>&1); rc=$?
leftover=$(compgen -G "$T/envdir.*" || true)
check "CLOUD_ENV_FILE is an existing directory: exit 1, no temp file left behind" \
  '[ $rc -eq 1 ] && [ -d "$T/envdir" ] && [ -z "$leftover" ]'

# 8. The script is executable in git
check "setup.sh is mode 100755 in the index" 'git -C "$ROOT" ls-files -s .claude/cloud/setup.sh | grep -q "^100755 "'

echo "cloud-setup probe: $pass ok, $fail failed"
[ "$fail" -eq 0 ]
