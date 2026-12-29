#!/bin/bash
# Direct unit and importer-contract probe for plugins/seyag/lib/control_chars.py
# (SCRUB_RE / VISIBLE_RE / control_re), agy_discovery.CONTROL_RE, and
# pr_claim_diff._MARKED.
# Usage: tests/control-chars.probe.sh   (from anywhere)

set -uo pipefail
export PYTHONDONTWRITEBYTECODE=1
export SYG_CONFIG=0

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
LIB_DIR="$REPO/plugins/seyag/lib"
HOOKS_LIB_DIR="$REPO/plugins/seyag/hooks/lib"
fail=0
ok() { echo "ok:   $1"; }
bad() { echo "FAIL: $1"; fail=1; }

check_out=$(python3 -I -B - "$LIB_DIR" "$HOOKS_LIB_DIR" <<'PY'
import sys

lib_dir, hooks_lib_dir = sys.argv[1:3]
sys.path.insert(0, lib_dir)
sys.path.insert(1, hooks_lib_dir)

import control_chars
import agy_discovery
import pr_claim_diff

failures = []


def check(label, cond, detail=""):
    if cond:
        print(f"ok:   {label}")
    else:
        suffix = f" ({detail})" if detail else ""
        print(f"FAIL: {label}{suffix}")
        failures.append(label)


# 1. Factory matches precompiled constants.
scrub_built = control_chars.control_re(keep_tab_newline=False)
vis_built = control_chars.control_re(keep_tab_newline=True)
check(
    "control_re(keep_tab_newline=False) matches SCRUB_RE",
    scrub_built.pattern == control_chars.SCRUB_RE.pattern,
    f"{scrub_built.pattern!r} != {control_chars.SCRUB_RE.pattern!r}",
)
check(
    "control_re(keep_tab_newline=True) matches VISIBLE_RE",
    vis_built.pattern == control_chars.VISIBLE_RE.pattern,
    f"{vis_built.pattern!r} != {control_chars.VISIBLE_RE.pattern!r}",
)

# 2. Exhaustive BMP check (0x0000..0xFFFF).
expected_scrub = (
    set(range(0x00, 0x20))
    | set(range(0x7F, 0xA0))
    | {0x061C, 0x200E, 0x200F}
    | set(range(0x2028, 0x202F))
    | set(range(0x2066, 0x206A))
)
expected_vis = expected_scrub - {0x09, 0x0A}

got_scrub = {cp for cp in range(0x10000) if control_chars.SCRUB_RE.search(chr(cp))}
got_vis = {cp for cp in range(0x10000) if control_chars.VISIBLE_RE.search(chr(cp))}

check(
    "SCRUB_RE matches the exact expected BMP control/bidi set",
    got_scrub == expected_scrub,
    f"missing={sorted(expected_scrub - got_scrub)} extra={sorted(got_scrub - expected_scrub)}",
)
check(
    "VISIBLE_RE matches the exact expected BMP set minus tab and newline",
    got_vis == expected_vis,
    f"missing={sorted(expected_vis - got_vis)} extra={sorted(got_vis - expected_vis)}",
)
sym_diff = got_scrub ^ got_vis
check(
    "symmetric difference over BMP between SCRUB_RE and VISIBLE_RE is {0x09, 0x0A}",
    sym_diff == {0x09, 0x0A},
    f"got={sorted(sym_diff)}",
)
neither_chars = ("a", " ", "~", "\u200b", "\u200d")
neither_bad = [
    repr(ch) for ch in neither_chars
    if control_chars.SCRUB_RE.search(ch) or control_chars.VISIBLE_RE.search(ch)
]
check(
    "printable ASCII and zero-width chars match neither variant",
    not neither_bad,
    f"matched={neither_bad}",
)

# 3. Importer identity and variant difference (AC#3).
sample = "a\tb\nc\x1bd\u202ee\u2066f"
check(
    "agy_discovery.CONTROL_RE is control_chars.SCRUB_RE",
    agy_discovery.CONTROL_RE is control_chars.SCRUB_RE,
)
scrubbed = agy_discovery._scrub(sample)
check(
    "agy_discovery._scrub replaces tab, newline, ESC and bidi with _",
    scrubbed == "a_b_c_d_e_f",
    f"got={scrubbed!r}",
)
check(
    "pr_claim_diff._MARKED is control_chars.VISIBLE_RE",
    pr_claim_diff._MARKED is control_chars.VISIBLE_RE,
)
shown = pr_claim_diff.visible(sample)
check(
    "pr_claim_diff.visible keeps tab/newline and marks ESC and bidi",
    shown == "a\tb\nc<ESC>d<U+202E>e<U+2066>f",
    f"got={shown!r}",
)
crlf_shown = pr_claim_diff.visible("a\r\nb\rc")
check(
    "pr_claim_diff.visible normalizes CRLF to LF and marks lone CR",
    crlf_shown == "a\nb<U+000D>c",
    f"got={crlf_shown!r}",
)

sys.exit(1 if failures else 0)
PY
)
rc=$?
if [ -n "$check_out" ]; then
  printf '%s\n' "$check_out"
fi
if [ "$rc" -ne 0 ]; then
  bad "control_chars direct and importer checks failed (rc=$rc)"
fi

# 4. Subprocess sys.path cleanliness: importing pr_claim_diff must not leave plugins/seyag/lib on sys.path.
clean_out=$(python3 -I -B -c '
import os, sys
hooks_lib, lib_dir = sys.argv[1], os.path.normpath(sys.argv[2])
sys.path.insert(0, hooks_lib)
import pr_claim_diff
assert pr_claim_diff.visible("a\tb\x1b") == "a\tb<ESC>"
normed = [os.path.normpath(p) for p in sys.path]
assert lib_dir not in normed, f"{lib_dir} leaked onto sys.path: {sys.path}"
print("ok:   pr_claim_diff import leaves plugins/seyag/lib off sys.path")
' "$HOOKS_LIB_DIR" "$LIB_DIR" 2>&1)
clean_rc=$?
if [ "$clean_rc" -eq 0 ]; then
  printf '%s\n' "$clean_out"
else
  bad "pr_claim_diff sys.path cleanliness check failed (rc=$clean_rc): $clean_out"
fi

[ "$fail" -eq 0 ] && echo "control-chars probe: ALL PASSED" || echo "control-chars probe: FAILURES"
exit "$fail"
