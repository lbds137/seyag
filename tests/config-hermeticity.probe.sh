#!/usr/bin/env bash
# Config hermeticity lint: every tests/*.probe.sh invoking a config-reading bin
# under plugins/seyag/bin/ must sandbox config (export SYG_CONFIG=0, env -i, or
# all 4 canonical controls: XDG_CONFIG_HOME, HOME=, CLAUDE_PROJECT_DIR, SYG_CONFIG).
# Controls are checked file-wide across the probe plus sourced tests/*.sh fixtures
# (not per-invocation). Static discovery does not track PATH=.../plugins/seyag/bin:...,
# $VAR/bin/<name> for variables other than PLUGIN/PLUGIN_DIR, or a trailing / on a
# bin-dir variable assignment (e.g., BIN=".../plugins/seyag/bin/").
# Usage: tests/config-hermeticity.probe.sh   (from anywhere)

set -uo pipefail
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
fail=0
ok() { echo "ok:   $1"; }
bad() { echo "FAIL: $1"; fail=1; }

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
REAL_PY3=$(command -v python3) || { bad "python3 not on PATH"; exit 1; }

run_lint() {
  "$REAL_PY3" -I -B - "$1" <<'PYEOF'
import os
import re
import subprocess
import sys

repo = sys.argv[1]
DIRECT_CFG_RE = re.compile(r"(?:^|\W)(?:syg_config_env|config-env\.sh|import\s+config_env|from\s+config_env\s+import)\b")
SOURCE_RE = re.compile(r"(?:^|[;&|]\s*)(?:\.|source)\s+([^\s;|&]+)")
BIN_VAR_RE = re.compile(r"\b([A-Za-z_][A-Za-z0-9_]*)=([^\n]*plugins/seyag/bin)(?![/\w.-])")
TEMP_RHS_RE = re.compile(r'^["\']?\$\{?(?:(?:T|TMP|TMPDIR|tmp|t)(?:\}|(?=/))|rmem[A-Za-z0-9_]*|fix[A-Za-z0-9_]*)')
TEMP_PREFIX_RE = re.compile(r'\$\{?(?:(?:T|TMP|TMPDIR|tmp|t)(?:\}|(?=/))|rmem[A-Za-z0-9_]*|fix[A-Za-z0-9_]*)\}?/[^\s"\';|&()]*$')
SKIP_SEG_RE = re.compile(
    r'>\s*["\']?\$\{?[A-Za-z0-9_]+\}?/plugins/seyag/bin/[^\s;&|]*'
    r'|(?:^\s*|[;&|]\s*)(?:chmod|grep)\b[^\n;&|]*plugins/seyag/bin/[^\n;&|]*'
)
STORE_LINT_RE = re.compile(r'(?:^|[;&|(\s])(?:bash\s+)?["\']?(?:\$\{?(?:REPO|REPO_ROOT|ROOT)\}?/)?tests/store-lint\.sh(?![\w.-])')

M = re.MULTILINE
GLOBAL_KILL_RE = re.compile(r"(?:^|[;&|(\s])export\b[^\n;#]*\bSYG_CONFIG=0(?:\s|$|[;&|)])", M)
ENV_I_RE = re.compile(r"(?:^|[;&|(\s])env\s+-i(?:\s|$)", M)
CONTROLS = [
    ("XDG_CONFIG_HOME", (re.compile(r"(?:^|[;&|(\s])XDG_CONFIG_HOME=", M), re.compile(r"\bunset\b[^\n;#]*\bXDG_CONFIG_HOME\b", M), re.compile(r"\benv\b[^\n;#]*-u\s+XDG_CONFIG_HOME\b", M), re.compile(r"^(?=[^\n#]*\bunset\b)[^\n#]*\bcompgen\s+-v[^\n#]*\bXDG_", M))),
    ("HOME=", (re.compile(r"(?:^|[;&|(\s])HOME=", M),)),
    ("CLAUDE_PROJECT_DIR", (re.compile(r"\bunset\b[^\n;#]*\bCLAUDE_PROJECT_DIR\b", M), re.compile(r"\benv\b[^\n;#]*-u\s+CLAUDE_PROJECT_DIR\b", M), re.compile(r"(?:^|[;&|(\s])CLAUDE_PROJECT_DIR=", M))),
    ("SYG_CONFIG", (re.compile(r"\bunset\b[^\n;#]*\bSYG_CONFIG\b", M), re.compile(r"\benv\b[^\n;#]*-u\s+SYG_CONFIG\b", M), re.compile(r"^(?=[^\n#]*\bunset\b)[^\n#]*\bcompgen\s+-v[^\n#]*\bSYG_", M), re.compile(r"(?:^|[;&|(\s])SYG_CONFIG=0(?:\s|$|[;&|)])", M))),
]


def git_ls(root, prefix):
    out = subprocess.run(
        ["git", "-C", root, "ls-files", "--cached", "--others", "--exclude-standard", "-z", "--", prefix],
        capture_output=True, check=True,
    ).stdout.decode("utf-8", "replace")
    return [p for p in out.split("\0") if p]


def discover_config_bins(root):
    bin_dir = os.path.normpath(os.path.join(root, "plugins/seyag/bin"))
    cfg_bins, symlinks, regular_nc = set(), {}, {}
    for path in dict.fromkeys(git_ls(root, "plugins/seyag/bin/")):
        if os.path.dirname(path) != "plugins/seyag/bin":
            continue
        name = os.path.basename(path)
        full = os.path.join(bin_dir, name)
        if os.path.islink(full):
            symlinks[name] = os.readlink(full)
        elif os.path.isfile(full):
            try:
                with open(full, "rb") as fh:
                    text = fh.read().decode("utf-8")
            except (UnicodeDecodeError, OSError):
                continue
            nc = "\n".join(ln for ln in text.splitlines() if not ln.lstrip().startswith("#"))
            regular_nc[name] = nc
            if DIRECT_CFG_RE.search(nc):
                cfg_bins.add(name)
    while True:
        added = False
        for name, target in symlinks.items():
            if name in cfg_bins:
                continue
            resolved = os.path.normpath(os.path.join(bin_dir, target))
            if os.path.dirname(resolved) == bin_dir and os.path.basename(resolved) in cfg_bins:
                cfg_bins.add(name)
                added = True
        if cfg_bins:
            alt = "|".join(re.escape(b) for b in sorted(cfg_bins, key=len, reverse=True))
            wrap_re = re.compile(r"(?:\$\{?(?:SCRIPT_DIR|DIR|BIN|HERE)\}?|plugins/seyag/bin)/(" + alt + r")(?![\w.-])")
            for name, nc in regular_nc.items():
                if name not in cfg_bins and wrap_re.search(nc):
                    cfg_bins.add(name)
                    added = True
        if not added:
            break
    return cfg_bins


def load_with_sources(path, tests_dir, seen):
    rp = os.path.realpath(path)
    if rp in seen:
        return ""
    seen.add(rp)
    try:
        with open(path, "rb") as fh:
            text = fh.read().decode("utf-8")
    except (UnicodeDecodeError, OSError):
        return ""
    parts = [text]
    for ln in text.splitlines():
        if ln.lstrip().startswith("#"):
            continue
        for m in SOURCE_RE.finditer(ln):
            base = os.path.basename(m.group(1).strip("\"'"))
            if base.endswith(".sh"):
                cand = os.path.join(tests_dir, base)
                if os.path.isfile(cand):
                    sub = load_with_sources(cand, tests_dir, seen)
                    if sub:
                        parts.append(sub)
    return "\n".join(parts)


def compile_direct_re(cfg_bins):
    if not cfg_bins:
        return None
    alt = "|".join(re.escape(b) for b in sorted(cfg_bins, key=len, reverse=True))
    return re.compile(r"(?:plugins/seyag/bin|\$\{?(?:PLUGIN|PLUGIN_DIR)\}?/bin)/(" + alt + r")(?![\w.-])")


def find_invoked_cfg_bins(code, cfg_bins, direct_re=None):
    nc_lines = [ln for ln in code.splitlines() if not ln.lstrip().startswith("#")]
    nc_code = "\n".join(nc_lines)
    bin_vars = {m.group(1) for m in BIN_VAR_RE.finditer(nc_code) if not TEMP_RHS_RE.match(m.group(2))}
    if direct_re is None:
        direct_re = compile_direct_re(cfg_bins)
    vars_re = None
    if cfg_bins and bin_vars:
        alt = "|".join(re.escape(b) for b in sorted(cfg_bins, key=len, reverse=True))
        valt = "|".join(re.escape(v) for v in sorted(bin_vars, key=len, reverse=True))
        vars_re = re.compile(r"\$\{?(?:" + valt + r")\}?/(" + alt + r")(?![\w.-])")
    invoked = set()
    for ln in nc_lines:
        scan_ln = SKIP_SEG_RE.sub(" ", ln)
        if direct_re is not None:
            for m in direct_re.finditer(scan_ln):
                if not TEMP_PREFIX_RE.search(scan_ln[:m.start()]):
                    invoked.add(m.group(1))
        if vars_re is not None:
            for m in vars_re.finditer(scan_ln):
                invoked.add(m.group(1))
        for m in STORE_LINT_RE.finditer(scan_ln):
            if not scan_ln[:m.start()].rstrip().endswith((",", "[")):
                invoked.add("backlog-lint(via store-lint.sh)")
    return sorted(invoked)


def check_hermeticity(code):
    nc = re.sub(r"\\\n[ \t]*", " ", "\n".join(ln for ln in code.splitlines() if not ln.lstrip().startswith("#")))
    if GLOBAL_KILL_RE.search(nc) or ENV_I_RE.search(nc):
        return []
    return [name for name, pats in CONTROLS if not any(p.search(nc) for p in pats)]


DEMO_BINS = {"demo-cfg", "demo-alias", "demo-wrap"}
MUST_PASS = [
    ("canonical sandbox", 'export XDG_CONFIG_HOME="$T/xdg" HOME="$T/home"\nunset CLAUDE_PROJECT_DIR SYG_CONFIG\n"$REPO/plugins/seyag/bin/demo-cfg"'),
    ("bulk unset SYG_/XDG_", 'unset $(compgen -v | grep -E "^(SYG_|XDG_)") CLAUDE_PROJECT_DIR\nexport HOME="$T/home"\n"$REPO/plugins/seyag/bin/demo-cfg"'),
    ("export SYG_CONFIG=0", 'export SYG_CONFIG=0\n"$REPO/plugins/seyag/bin/demo-cfg"'),
    ("export TZ=UTC SYG_CONFIG=0", 'export TZ=UTC SYG_CONFIG=0\n"$REPO/plugins/seyag/bin/demo-cfg"'),
    ("env -i", 'env -i PATH="$PATH" "$REPO/plugins/seyag/bin/demo-cfg"'),
    ("BASE_ENV array", 'BASE_ENV=(env -u CLAUDE_SESSION_ID SYG_CONFIG=0 HOME="$T/h" XDG_CONFIG_HOME="$T/x" CLAUDE_PROJECT_DIR="$T/p")\n"${BASE_ENV[@]}" "$REPO/plugins/seyag/bin/demo-cfg"'),
    ("non-config bin", '"$REPO/plugins/seyag/bin/demo-plain"'),
    ("fixture creation/assert", 'printf x >"$rmem3/plugins/seyag/bin/demo-cfg"\nchmod 0755 "$rmem3/plugins/seyag/bin/demo-cfg"\ngrep -q plugins/seyag/bin/demo-cfg <<<"$out"\n"$T/plugins/seyag/bin/demo-cfg"'),
    ("comment-only", '# "$REPO/plugins/seyag/bin/demo-cfg"\n# bash tests/store-lint.sh'),
    ("toml array literal", 'store_lint = ["bash", "tests/store-lint.sh"]'),
    ("indented chmod/grep", '  chmod 0755 "$rmem3/plugins/seyag/bin/demo-cfg"\n  grep -q plugins/seyag/bin/demo-cfg <<<"$out"'),
]
MUST_FAIL = [
    ("no sandbox direct", '"$REPO/plugins/seyag/bin/demo-cfg"', None),
    ("no sandbox bin var", 'B="$REPO/plugins/seyag/bin"\n"$B/demo-cfg"', None),
    ("missing HOME=", 'export XDG_CONFIG_HOME="$T/x"\nunset CLAUDE_PROJECT_DIR SYG_CONFIG\n"$REPO/plugins/seyag/bin/demo-cfg"', "HOME="),
    ("missing XDG_CONFIG_HOME", 'export HOME="$T/h"\nunset CLAUDE_PROJECT_DIR SYG_CONFIG\n"$REPO/plugins/seyag/bin/demo-cfg"', "XDG_CONFIG_HOME"),
    ("missing CLAUDE_PROJECT_DIR", 'export XDG_CONFIG_HOME="$T/x" HOME="$T/h"\nunset SYG_CONFIG\n"$REPO/plugins/seyag/bin/demo-cfg"', "CLAUDE_PROJECT_DIR"),
    ("missing SYG_CONFIG", 'export XDG_CONFIG_HOME="$T/x" HOME="$T/h"\nunset CLAUDE_PROJECT_DIR\n"$REPO/plugins/seyag/bin/demo-cfg"', "SYG_CONFIG"),
    ("non-exported SYG_CONFIG=0", 'B="$REPO/plugins/seyag/bin"\nSYG_CONFIG=0 "$B/demo-cfg"', "HOME="),
    ("unsandboxed store-lint.sh", 'bash "$REPO/tests/store-lint.sh"', None),
    ("piped grep after real bin", '"$REPO/plugins/seyag/bin/demo-cfg" | grep -q plugins/seyag/bin/demo-cfg', None),
    ("redirect after real bin", '"$REPO/plugins/seyag/bin/demo-cfg" >"$T/plugins/seyag/bin/out"', None),
]
ctrl_bad = []
for label, snippet in MUST_PASS:
    inv = find_invoked_cfg_bins(snippet, DEMO_BINS)
    if label in ("non-config bin", "fixture creation/assert", "comment-only", "toml array literal", "indented chmod/grep"):
        if inv:
            ctrl_bad.append(f"PASS/{label}: unexpected invoked={inv}")
    else:
        missing = check_hermeticity(snippet)
        if not inv or missing:
            ctrl_bad.append(f"PASS/{label}: inv={inv} missing={missing}")
for label, snippet, need in MUST_FAIL:
    inv = find_invoked_cfg_bins(snippet, DEMO_BINS)
    missing = check_hermeticity(snippet) if inv else []
    if not inv or not missing or (need and need not in missing):
        ctrl_bad.append(f"FAIL/{label}: inv={inv} missing={missing}")
if ctrl_bad:
    for item in ctrl_bad:
        print("CONTROL " + item)
    sys.exit(3)

cfg_bins = discover_config_bins(repo)
direct_re = compile_direct_re(cfg_bins)
tests_dir = os.path.join(repo, "tests")
n_scanned = 0
found = []
for path in sorted(dict.fromkeys(git_ls(repo, "tests/"))):
    if os.path.dirname(path) != "tests" or not path.endswith(".probe.sh") or path == "tests/config-hermeticity.probe.sh":
        continue
    full = os.path.join(repo, path)
    if not os.path.isfile(full):
        continue
    code = load_with_sources(full, tests_dir, set())
    invoked = find_invoked_cfg_bins(code, cfg_bins, direct_re)
    if not invoked:
        continue
    n_scanned += 1
    missing = check_hermeticity(code)
    if missing:
        found.append(f"{path}: invokes {', '.join(invoked)}; missing {', '.join(missing)}")
for v in found:
    print("VIOLATION " + v)
print(f"SCANNED {n_scanned}")
print(f"BINS {len(cfg_bins)}")
sys.exit(4 if found else 0)
PYEOF
}

# --- A & A1. Classifier controls and live repo scan ----------------------------
LINT_OUT=$(run_lint "$REPO")
LINT_RC=$?
if [ "$LINT_RC" -eq 3 ]; then
  bad "A1: classifier positive/negative controls misclassified:"
  printf '%s\n' "$LINT_OUT" | sed 's/^/        /'
elif [ "$LINT_RC" -ne 0 ] && [ "$LINT_RC" -ne 4 ]; then
  bad "lint: unexpected exit $LINT_RC from run_lint:"
  printf '%s\n' "$LINT_OUT" | sed 's/^/        /'
else
  ok "A1: classifier positive/negative controls passed"
  SCANNED=$(printf '%s\n' "$LINT_OUT" | sed -n 's/^SCANNED //p')
  BINS=$(printf '%s\n' "$LINT_OUT" | sed -n 's/^BINS //p')
  if [ -z "$SCANNED" ] || [ -z "$BINS" ]; then
    bad "lint: missing SCANNED/BINS summary from run_lint (rc=$LINT_RC):"
    printf '%s\n' "$LINT_OUT" | sed 's/^/        /'
  elif [ "$LINT_RC" -eq 4 ]; then
    bad "lint: config-reading bin probe lacks config sandboxing:"
    printf '%s\n' "$LINT_OUT" | grep -vE '^(SCANNED|BINS) ' | sed 's/^/        /'
  elif [ "$SCANNED" -lt 50 ]; then
    bad "lint: scanned count ${SCANNED:-0} < 50 (vacuous scan guard)"
  else
    ok "lint: every config-reading bin probe carries config sandboxing ($SCANNED probes scanned, $BINS config-reading bins)"
  fi
fi

# --- A2. Temp git repo integration fixture ------------------------------------
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
FIX="$TMP/fixture"
mkdir -p "$FIX/plugins/seyag/bin" "$FIX/tests"
git -C "$FIX" init -q
git -C "$FIX" config user.name probe
git -C "$FIX" config user.email probe@example.invalid
printf '%s\n' '#!/usr/bin/env bash' 'syg_config_env "$REPO"' >"$FIX/plugins/seyag/bin/demo-cfg"
ln -s demo-cfg "$FIX/plugins/seyag/bin/demo-alias"
printf '%s\n' '#!/usr/bin/env bash' 'SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"' '"$SCRIPT_DIR/demo-cfg" "$@"' >"$FIX/plugins/seyag/bin/demo-wrap"
printf '%s\n' '#!/usr/bin/env bash' 'echo plain' >"$FIX/plugins/seyag/bin/demo-plain"
printf '%s\n' 'export SYG_CONFIG=0' 'REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"' 'DC="$REPO/plugins/seyag/bin/demo-cfg"' >"$FIX/tests/demo-fixture.sh"
printf '%s\n' '#!/usr/bin/env bash' 'T=$(mktemp -d)' 'export XDG_CONFIG_HOME="$T/xdg" HOME="$T/home"' 'unset CLAUDE_PROJECT_DIR SYG_CONFIG' 'REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"' '"$REPO/plugins/seyag/bin/demo-cfg"' >"$FIX/tests/demo-ok.probe.sh"
printf '%s\n' '#!/usr/bin/env bash' 'REPO_TESTS="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"' '. "$REPO_TESTS/demo-fixture.sh"' '"$DC"' >"$FIX/tests/demo-sourced.probe.sh"
printf '%s\n' '#!/usr/bin/env bash' 'REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"' '"$REPO/plugins/seyag/bin/demo-plain"' >"$FIX/tests/demo-plain.probe.sh"
printf '%s\n' 'tests/demo-ignored.probe.sh' >"$FIX/.gitignore"
git -C "$FIX" add .gitignore plugins/seyag/bin/demo-cfg plugins/seyag/bin/demo-alias plugins/seyag/bin/demo-wrap plugins/seyag/bin/demo-plain tests/demo-fixture.sh tests/demo-ok.probe.sh tests/demo-sourced.probe.sh tests/demo-plain.probe.sh
git -C "$FIX" commit -q -m init

printf '%s\n' '#!/usr/bin/env bash' 'REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"' '"$REPO/plugins/seyag/bin/demo-alias"' >"$FIX/tests/demo-untracked-alias.probe.sh"
printf '%s\n' '#!/usr/bin/env bash' 'REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"' '"$REPO/plugins/seyag/bin/demo-wrap"' >"$FIX/tests/demo-untracked-wrap.probe.sh"
printf '%s\n' '#!/usr/bin/env bash' 'REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"' '"$REPO/plugins/seyag/bin/demo-cfg"' >"$FIX/tests/demo-ignored.probe.sh"

A2_OUT=$(run_lint "$FIX"); A2_RC=$?
if [ "$A2_RC" -eq 4 ] \
  && grep -qE '^VIOLATION tests/demo-untracked-alias\.probe\.sh:.*demo-alias' <<<"$A2_OUT" \
  && grep -qE '^VIOLATION tests/demo-untracked-wrap\.probe\.sh:.*demo-wrap' <<<"$A2_OUT" \
  && ! grep -qE 'demo-ok\.probe\.sh|demo-sourced\.probe\.sh|demo-plain\.probe\.sh|demo-ignored\.probe\.sh' <<<"$A2_OUT" \
  && grep -qxF 'SCANNED 4' <<<"$A2_OUT"; then
  ok "A2: lint catches untracked violating alias/wrapper probes and skips gitignored and non-config probes"
else
  bad "A2: expected rc=4, alias+wrap violations, no false flags, SCANNED 4 (rc=$A2_RC): $A2_OUT"
fi

rm -f "$FIX/tests/demo-untracked-alias.probe.sh" "$FIX/tests/demo-untracked-wrap.probe.sh"
A2B_OUT=$(run_lint "$FIX"); A2B_RC=$?
if [ "$A2B_RC" -eq 0 ] \
  && ! grep -qF 'VIOLATION' <<<"$A2B_OUT" \
  && grep -qxF 'SCANNED 2' <<<"$A2B_OUT"; then
  ok "A2: lint passes after removing untracked violating probes"
else
  bad "A2: expected rc=0, no VIOLATION, SCANNED 2 after removing violating probes (rc=$A2B_RC): $A2B_OUT"
fi

exit "$fail"
