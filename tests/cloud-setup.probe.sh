#!/usr/bin/env bash
# shellcheck disable=SC2034  # out, got and rc are read inside the eval'd check strings
# Probe for .claude/cloud/setup.sh (TASK-316). It refuses unless CLAUDE_CODE_REMOTE is "true" (exit 2,
# no env file). As an unprivileged user, with the suite's tools stubbed, it exits 0 and writes an env
# file that exports the sandbox requirement, prints the host and sandbox lines, and prints no suite
# line. Hermetic: stub tools on PATH, no apt-get, no network.
set -u
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SU="$ROOT/.claude/cloud/setup.sh"
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
pass=0; fail=0
ok() { pass=$((pass + 1)); echo "ok:   $1"; }
bad() { fail=$((fail + 1)); echo "FAIL: $1"; }
check() { if eval "$2"; then ok "$1"; else bad "$1"; fi; }

# 1. CLAUDE_CODE_REMOTE unset: refused, the variable is named, no env file
(cd "$ROOT" && env -u CLAUDE_CODE_REMOTE CLOUD_ENV_FILE="$T/env1.sh" bash "$SU" >/dev/null 2>"$T/err1"); rc=$?
check "unset CLAUDE_CODE_REMOTE: exit 2, stderr names it, no env file" '[ $rc -eq 2 ] && grep -q CLAUDE_CODE_REMOTE "$T/err1" && [ ! -e "$T/env1.sh" ]'

# 2. CLAUDE_CODE_REMOTE=false: refused
(cd "$ROOT" && CLAUDE_CODE_REMOTE=false CLOUD_ENV_FILE="$T/env2.sh" bash "$SU" >/dev/null 2>&1); rc=$?
check "CLAUDE_CODE_REMOTE=false: exit 2, no env file" '[ $rc -eq 2 ] && [ ! -e "$T/env2.sh" ]'

# 3. As an unprivileged user: the tools are stubbed, so no install runs; apt-get is stubbed to fail
#    loudly if it is ever called. The env file exports the sandbox requirement.
if [ "$(id -u)" = 0 ]; then
  echo "SKIP: non-root case (run the probe as an unprivileged user)"
else
  stub="$T/stub"; mkdir -p "$stub"
  for t in jq python3 bwrap pasta flock script; do printf '#!/bin/sh\nexit 0\n' > "$stub/$t"; chmod +x "$stub/$t"; done
  printf '#!/bin/sh\nexit 99\n' > "$stub/apt-get"; chmod +x "$stub/apt-get"
  out=$(cd "$ROOT" && PATH="$stub:$PATH" CLAUDE_CODE_REMOTE=true CLOUD_ENV_FILE="$T/env3.sh" bash "$SU" 2>&1); rc=$?
  got=$(bash -c '. "$1" && echo "$SYG_PROBE_REQUIRE_SANDBOX"' _ "$T/env3.sh" 2>&1)
  check "non-root: exit 0, env file exports SYG_PROBE_REQUIRE_SANDBOX=1" '[ $rc -eq 0 ] && [ "$got" = 1 ]'
  check "non-root: host and sandbox lines, no suite line, no install failure" \
    'grep -q "^== host" <<<"$out" && grep -q "^sandbox as " <<<"$out" && ! grep -q "^suite as " <<<"$out" && ! grep -q "install FAILED" <<<"$out"'
fi

# 4. The script is executable in git
check "setup.sh is mode 100755 in the index" 'git -C "$ROOT" ls-files -s .claude/cloud/setup.sh | grep -q "^100755 "'

echo "cloud-setup probe: $pass ok, $fail failed"
[ "$fail" -eq 0 ]
