#!/usr/bin/env bash
# tests/process-baseline.probe.sh: hermetic probe for plugins/seyag/bin/process-baseline.
# Fixture repos use invented names only (alpha-repo, beta-repo, gamma-repo).

set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PB="$REPO_ROOT/plugins/seyag/bin/process-baseline"

FAILURES=0
ok()   { echo "ok: $1"; }
fail() { echo "FAIL: $1"; FAILURES=$((FAILURES + 1)); }

echo "=== process-baseline probe ==="

T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT
# Hermetic config convention (copy into every probe whose bin calls syg_config_env):
# sandbox XDG_CONFIG_HOME and HOME under the probe's mktemp dir and unset CLAUDE_PROJECT_DIR
# and SYG_CONFIG so no ambient user/project seyag config file or inherited toggle leaks in.
mkdir -p "$T/xdg" "$T/home"
export XDG_CONFIG_HOME="$T/xdg" HOME="$T/home"
unset CLAUDE_PROJECT_DIR SYG_CONFIG

WORKFLOW_GOOD='name: review
on: pull_request
jobs:
  claude-review:
    runs-on: ubuntu-latest
    steps:
      - run: echo review
  automerge:
    needs: claude-review
    if: contains(needs.claude-review.outputs.verdict, '"'"'VERDICT: PASS'"'"')
    runs-on: ubuntu-latest
    steps:
      - run: echo merge
'

printf 'template body\n' >"$T/tpl.md"

cat >"$T/baseline.toml" <<'EOF'
[[item]]
path = ".claude/cloud/suite.md"

[[item]]
path = ".github/workflows/review.yml"
automerge_job = "automerge"

[[item]]
path = "docs/tpl.md"
template = "tpl.md"
EOF

mkrepo() {
  local name=$1
  mkdir -p "$T/$name/.claude/cloud" "$T/$name/.github/workflows" "$T/$name/docs"
  echo "suite" >"$T/$name/.claude/cloud/suite.md"
  printf '%s\n' "$WORKFLOW_GOOD" >"$T/$name/.github/workflows/review.yml"
  printf 'template body\n' >"$T/$name/docs/tpl.md"
}

mkrepo alpha-repo
mkrepo beta-repo

# pbrun ARGS...: run the script with the fixture baseline; EXFILE env (optional) names exemptions.
pbrun() {
  local ex=()
  if [ -n "${EXFILE:-}" ]; then ex=(SYG_PROCESS_EXEMPTIONS="$EXFILE"); fi
  env -u SYG_PROCESS_BASELINE -u SYG_PROCESS_EXEMPTIONS \
    SYG_PROCESS_BASELINE="$T/baseline.toml" "${ex[@]}" "$PB" "$@"
}

# expect LABEL RC PATTERN ARGS...: run and check the exit code and that output contains PATTERN.
expect() {
  local label=$1 want=$2 pat=$3
  shift 3
  local out rc
  out=$("$@" 2>&1)
  rc=$?
  if [ "$rc" -eq "$want" ] && { [ -z "$pat" ] || grep -qF -- "$pat" <<<"$out"; }; then
    ok "$label"
  else
    fail "$label: rc=$rc want $want, pattern [$pat]; output: $out"
  fi
}

# 0. Opt-in: unset means not configured, exit 0.
out=$(env -u SYG_PROCESS_BASELINE -u SYG_PROCESS_EXEMPTIONS "$PB" --repo "$T/alpha-repo" 2>&1)
rc=$?
if [ "$rc" -eq 0 ] && [ "$out" = "process-baseline: not configured" ]; then
  ok "unset SYG_PROCESS_BASELINE prints not configured and exits 0"
else
  fail "unset baseline: rc=$rc out=$out"
fi

# 1. A clean pair of repos exits 0.
expect "all items present and matching is clean" 0 "clean" \
  pbrun --repo "$T/alpha-repo" --repo "$T/beta-repo"

# 2. AC1: a missing required item is reported and exits 1.
rm "$T/beta-repo/.claude/cloud/suite.md"
expect "missing required item exits 1 and names the repo" 1 "DRIFT beta-repo: .claude/cloud/suite.md: required item is missing" \
  pbrun --repo "$T/alpha-repo" --repo "$T/beta-repo"

# 3. AC2: an exemption with a reason suppresses the missing report for that repo only.
EX="$T/ex-suite.toml"
cat >"$EX" <<'EOF'
[[exemption]]
repo = "beta-repo"
path = ".claude/cloud/suite.md"
reason = "no suite yet"
EOF
EXFILE="$EX" expect "exemption suppresses the missing item for its repo" 0 "clean" \
  pbrun --repo "$T/alpha-repo" --repo "$T/beta-repo"

# 3b. ...and only for that repo: a third repo missing it is still drift.
mkrepo gamma-repo
rm "$T/gamma-repo/.claude/cloud/suite.md"
EXFILE="$EX" expect "exemption does not cover another repo" 1 "DRIFT gamma-repo" \
  pbrun --repo "$T/alpha-repo" --repo "$T/beta-repo" --repo "$T/gamma-repo"
mkrepo gamma-repo

# 4. AC3: an exemption without a reason exits 2.
cat >"$T/ex-noreason.toml" <<'EOF'
[[exemption]]
repo = "beta-repo"
path = ".claude/cloud/suite.md"
reason = ""
EOF
EXFILE="$T/ex-noreason.toml" expect "exemption without a reason exits 2" 2 "a non-empty reason is required" \
  pbrun --repo "$T/alpha-repo" --repo "$T/beta-repo"

# 4b. An exemption that names no item or watch path is a config error.
cat >"$T/ex-orphan.toml" <<'EOF'
[[exemption]]
repo = "beta-repo"
path = "nothing/here.md"
reason = "stale"
EOF
EXFILE="$T/ex-orphan.toml" expect "exemption naming no item or watch exits 2" 2 "names no item or watch path" \
  pbrun --repo "$T/alpha-repo" --repo "$T/beta-repo"

# 5. AC4: a template mismatch is reported as drift.
printf 'changed\n' >"$T/beta-repo/docs/tpl.md"
expect "template mismatch is drift" 1 "DRIFT beta-repo: docs/tpl.md: bytes differ from the baseline template" \
  pbrun --repo "$T/alpha-repo" --repo "$T/beta-repo"
printf 'template body\n' >"$T/beta-repo/docs/tpl.md"
echo "suite" >"$T/beta-repo/.claude/cloud/suite.md"

# 6. AC5: a watched path present in one repo and absent in another is an unexplained difference.
cat >>"$T/baseline.toml" <<'EOF'

[[watch]]
path = ".github/change-class.toml"
EOF
echo "policy" >"$T/alpha-repo/.github/change-class.toml"
expect "watch present in one repo only is unexplained drift" 1 "DRIFT beta-repo: .github/change-class.toml: watched path is present in other repos but absent here, unexplained" \
  pbrun --repo "$T/alpha-repo" --repo "$T/beta-repo"

# 6b. ...explained by an exemption for that repo.
cat >"$T/ex-watch.toml" <<'EOF'
[[exemption]]
repo = "beta-repo"
path = ".github/change-class.toml"
reason = "watch-only file, not adopted here"
EOF
EXFILE="$T/ex-watch.toml" expect "watch difference explained by an exemption is clean" 0 "clean" \
  pbrun --repo "$T/alpha-repo" --repo "$T/beta-repo"

# 6c. ...explained by a declared optional item for that path (no exemption needed).
cat >"$T/baseline-watch-item.toml" <<'EOF'
[[item]]
path = ".github/change-class.toml"
required = false

[[watch]]
path = ".github/change-class.toml"
EOF
expect "watch difference explained by an item is clean" 0 "clean" \
  env -u SYG_PROCESS_EXEMPTIONS SYG_PROCESS_BASELINE="$T/baseline-watch-item.toml" "$PB" --repo "$T/alpha-repo" --repo "$T/beta-repo"
rm "$T/alpha-repo/.github/change-class.toml"

# 7. A stale exemption (its path now exists in the repo) is a warning and exits 0.
cat >"$T/ex-stale.toml" <<'EOF'
[[exemption]]
repo = "alpha-repo"
path = ".claude/cloud/suite.md"
reason = "no suite yet"
EOF
EXFILE="$T/ex-stale.toml" expect "stale exemption is a warning, exit 0" 0 "WARN alpha-repo: .claude/cloud/suite.md: stale exemption" \
  pbrun --repo "$T/alpha-repo" --repo "$T/beta-repo"

# 8. AC8: the automerge job checks.
WF="$T/beta-repo/.github/workflows/review.yml"
cp "$WF" "$T/wf-good.yml"

sed '/^    needs: claude-review$/d' "$T/wf-good.yml" >"$WF"
expect "automerge without needs claude-review is drift" 1 "the automerge job does not need claude-review" \
  pbrun --repo "$T/alpha-repo" --repo "$T/beta-repo"

sed "s/VERDICT: PASS/APPROVED/" "$T/wf-good.yml" >"$WF"
expect "automerge without a VERDICT: PASS gate is drift" 1 "does not gate on VERDICT: PASS" \
  pbrun --repo "$T/alpha-repo" --repo "$T/beta-repo"

sed '/^  automerge:$/,$d' "$T/wf-good.yml" >"$WF"
expect "missing automerge job is drift" 1 "no automerge job" \
  pbrun --repo "$T/alpha-repo" --repo "$T/beta-repo"

cat >"$WF" <<'EOF'
name: review
on: pull_request
jobs:
  claude-review:
    runs-on: ubuntu-latest
    steps:
      - run: echo review
  automerge:
    if: github.actor == 'dependabot[bot]'
    runs-on: ubuntu-latest
    steps:
      - run: echo merge
EOF
expect "dependabot-only automerge path passes" 0 "clean" \
  pbrun --repo "$T/alpha-repo" --repo "$T/beta-repo"
cp "$T/wf-good.yml" "$WF"

# 9. --json: one parseable object with the status and findings.
rm "$T/beta-repo/.claude/cloud/suite.md"
json_out=$(pbrun --json --repo "$T/alpha-repo" --repo "$T/beta-repo" 2>/dev/null)
json_rc=$?
if [ "$json_rc" -eq 1 ] && printf '%s' "$json_out" | python3 -I -c '
import json, sys
d = json.load(sys.stdin)
assert d["status"] == "drift", d["status"]
assert any(f["repo"] == "beta-repo" and f["level"] == "drift" for f in d["findings"]), d
assert d["repos"] == ["alpha-repo", "beta-repo"], d["repos"]
'; then
  ok "--json prints status, repos and findings and exits 1 on drift"
else
  fail "--json output wrong (rc=$json_rc): $json_out"
fi
echo "suite" >"$T/beta-repo/.claude/cloud/suite.md"

# 10. Usage and config errors exit 2.
expect "no repos given exits 2" 2 "" pbrun
printf 'this is = = not toml\n' >"$T/bad.toml"
expect "a malformed baseline exits 2 with a message" 2 "is not valid TOML" \
  env -u SYG_PROCESS_EXEMPTIONS SYG_PROCESS_BASELINE="$T/bad.toml" "$PB" --repo "$T/alpha-repo"
# A baseline that is not UTF-8 is a config error (exit 2), not an uncaught traceback.
printf 'x = "\377"\n' >"$T/latin1.toml"
expect "a non-UTF-8 baseline exits 2 with a message" 2 "is not valid UTF-8" \
  env -u SYG_PROCESS_EXEMPTIONS SYG_PROCESS_BASELINE="$T/latin1.toml" "$PB" --repo "$T/alpha-repo"
# A repos file that is not UTF-8 is the same class: exit 2 with a message.
printf '\377\n' >"$T/latin1-repos.txt"
expect "a non-UTF-8 repos file exits 2 with a message" 2 "is not valid UTF-8" \
  pbrun --repos-file "$T/latin1-repos.txt"

# 11. --repos-file reads directories, skipping blanks and comments.
printf '# repos\n\n%s\n%s\n' "$T/alpha-repo" "$T/beta-repo" >"$T/repos.txt"
expect "--repos-file is read" 0 "clean" \
  pbrun --repos-file "$T/repos.txt"

# 12. Config-error path: a repo that is not a directory exits 2.
expect "a missing repo directory exits 2" 2 "repo is not a directory" \
  pbrun --repo "$T/no-such-repo"

# 13. A single (non-doubled) item table is a config error, not a crash.
cat >"$T/baseline-single-item.toml" <<'EOF'
[item]
path = ".claude/cloud/suite.md"
EOF
expect "single-table item section is a config error (exit 2)" 2 "must be a list of entries" \
  env -u SYG_PROCESS_EXEMPTIONS SYG_PROCESS_BASELINE="$T/baseline-single-item.toml" "$PB" --repo "$T/alpha-repo"

# 14. A scalar item section is a config error.
printf 'item = "x"\n' >"$T/baseline-scalar.toml"
expect "scalar item section is a config error (exit 2)" 2 "must be a list of entries" \
  env -u SYG_PROCESS_EXEMPTIONS SYG_PROCESS_BASELINE="$T/baseline-scalar.toml" "$PB" --repo "$T/alpha-repo"

# 15. A single (non-doubled) exemption table is a config error.
cat >"$T/ex-single.toml" <<'EOF'
[exemption]
repo = "beta-repo"
path = ".claude/cloud/suite.md"
reason = "no suite yet"
EOF
EXFILE="$T/ex-single.toml" expect "single-table exemption section is a config error (exit 2)" 2 "[exemption] must be a list of entries" \
  pbrun --repo "$T/alpha-repo" --repo "$T/beta-repo"

# 16. A negated dependabot if condition does not qualify for the carve-out.
cat >"$WF" <<'EOF'
name: review
on: pull_request
jobs:
  claude-review:
    runs-on: ubuntu-latest
    steps:
      - run: echo review
  automerge:
    if: github.actor != 'dependabot[bot]'
    runs-on: ubuntu-latest
    steps:
      - run: echo merge
EOF
expect "negated dependabot condition does not qualify (drift)" 1 "does not gate on VERDICT: PASS" \
  pbrun --repo "$T/alpha-repo" --repo "$T/beta-repo"
cp "$T/wf-good.yml" "$WF"

# 17. A dependabot mention in a comment only does not qualify for the carve-out.
cat >"$WF" <<'EOF'
name: review
on: pull_request
jobs:
  claude-review:
    runs-on: ubuntu-latest
    steps:
      - run: echo review
  automerge:
    # TODO dependabot handling
    runs-on: ubuntu-latest
    steps:
      - run: echo merge
EOF
expect "comment-only dependabot mention does not qualify (drift)" 1 "does not gate on VERDICT: PASS" \
  pbrun --repo "$T/alpha-repo" --repo "$T/beta-repo"
cp "$T/wf-good.yml" "$WF"

# 18. A required=false item that is absent from the repo is not drift.
cat >"$T/baseline-opt.toml" <<'EOF'
[[item]]
path = "optional.md"
required = false
EOF
expect "required=false item may be absent (clean)" 0 "clean" \
  env -u SYG_PROCESS_EXEMPTIONS SYG_PROCESS_BASELINE="$T/baseline-opt.toml" "$PB" --repo "$T/alpha-repo"

# 19. template and automerge_job on one item is a config error.
cat >"$T/baseline-both.toml" <<'EOF'
[[item]]
path = ".github/workflows/review.yml"
automerge_job = "automerge"
template = "tpl.md"
EOF
expect "template and automerge_job together are a config error (exit 2)" 2 "cannot both be set" \
  env -u SYG_PROCESS_EXEMPTIONS SYG_PROCESS_BASELINE="$T/baseline-both.toml" "$PB" --repo "$T/alpha-repo"

# 20. Duplicate item paths pin current behavior: each entry is checked, so a missing
# file is reported once per duplicate entry (not silently passed).
cat >"$T/baseline-dup.toml" <<'EOF'
[[item]]
path = ".claude/cloud/suite.md"

[[item]]
path = ".claude/cloud/suite.md"
EOF
rm "$T/alpha-repo/.claude/cloud/suite.md"
expect "duplicate item paths pin current behavior" 1 "required item is missing" \
  env -u SYG_PROCESS_EXEMPTIONS SYG_PROCESS_BASELINE="$T/baseline-dup.toml" "$PB" --repo "$T/alpha-repo"
echo "suite" >"$T/alpha-repo/.claude/cloud/suite.md"

# 21. A watch path present in every repo is no difference.
cat >>"$T/baseline.toml" <<'EOF'

[[watch]]
path = "NOTES.md"
EOF
echo "notes" >"$T/alpha-repo/NOTES.md"
echo "notes" >"$T/beta-repo/NOTES.md"
expect "watch path present in every repo stays silent (clean)" 0 "clean" \
  pbrun --repo "$T/alpha-repo" --repo "$T/beta-repo"

# 22. A config.toml can supply SYG_PROCESS_BASELINE (config_env) with the env unset.
mkdir -p "$T/xdg/seyag"
printf 'SYG_PROCESS_BASELINE = "%s"\n' "$T/baseline.toml" >"$T/xdg/seyag/config.toml"
expect "config.toml supplies SYG_PROCESS_BASELINE via config_env" 0 "clean" \
  env -u SYG_PROCESS_BASELINE -u SYG_PROCESS_EXEMPTIONS -u CLAUDE_PROJECT_DIR -u SYG_CONFIG \
    XDG_CONFIG_HOME="$T/xdg" "$PB" --repo "$T/alpha-repo" --repo "$T/beta-repo"

# 23. An unreadable item file is a drift finding, not a crash.
cat >"$T/baseline-read.toml" <<'EOF'
[[item]]
path = "docs/tpl.md"
template = "tpl.md"
EOF
chmod 000 "$T/beta-repo/docs/tpl.md"
if cat "$T/beta-repo/docs/tpl.md" >/dev/null 2>&1; then
  # root, and a user with CAP_DAC_OVERRIDE, reads through chmod 000, so the fixture cannot reproduce EACCES there: skip.
  ok "unreadable item file is a drift finding (skipped: mode 000 is readable here)"
else
  expect "unreadable item file is a drift finding" 1 "cannot read docs/tpl.md" \
    env -u SYG_PROCESS_EXEMPTIONS SYG_PROCESS_BASELINE="$T/baseline-read.toml" "$PB" --repo "$T/beta-repo"
fi
chmod 644 "$T/beta-repo/docs/tpl.md"

# 24. An item file that is not a regular file is a drift finding, not a hang.
mkfifo "$T/beta-repo/pipe.md"
cat >"$T/baseline-fifo.toml" <<'EOF'
[[item]]
path = "pipe.md"
required = false
EOF
expect "item file that is not a regular file is a drift finding" 1 "not a regular file: pipe.md" \
  env -u SYG_PROCESS_EXEMPTIONS SYG_PROCESS_BASELINE="$T/baseline-fifo.toml" "$PB" --repo "$T/beta-repo"
rm "$T/beta-repo/pipe.md"

# 25. --json with no repos prints the JSON object and exits 2.
json_out=$(pbrun --json 2>/dev/null)
json_rc=$?
if [ "$json_rc" -eq 2 ] && printf '%s' "$json_out" | python3 -I -c '
import json, sys
d = json.load(sys.stdin)
assert d["status"] == "config_error", d
assert any("give at least one" in e for e in d["config_errors"]), d
'; then
  ok "--json with no repos prints the JSON object and exits 2"
else
  fail "--json no repos: rc=$json_rc out=$json_out"
fi

# 26. An unknown key on an item is a config error.
cat >"$T/baseline-unknown-key.toml" <<'EOF'
[[item]]
path = ".claude/cloud/suite.md"
requried = false
EOF
expect "unknown item key is a config error (exit 2)" 2 'has unknown key "requried"' \
  env -u SYG_PROCESS_EXEMPTIONS SYG_PROCESS_BASELINE="$T/baseline-unknown-key.toml" "$PB" --repo "$T/alpha-repo"

# 27. A negation-wrapped dependabot equality does not qualify for the carve-out.
cat >"$WF" <<'EOF'
name: review
on: pull_request
jobs:
  claude-review:
    runs-on: ubuntu-latest
    steps:
      - run: echo review
  automerge:
    if: ${{ !(github.actor == 'dependabot[bot]') }}
    runs-on: ubuntu-latest
    steps:
      - run: echo merge
EOF
expect "negation-wrapped dependabot equality does not qualify (drift)" 1 "does not gate on VERDICT: PASS" \
  pbrun --repo "$T/alpha-repo" --repo "$T/beta-repo"
cp "$T/wf-good.yml" "$WF"

# 28. A benign conjunction with the dependabot equality still qualifies.
cat >"$WF" <<'EOF'
name: review
on: pull_request
jobs:
  claude-review:
    runs-on: ubuntu-latest
    steps:
      - run: echo review
  automerge:
    if: github.actor == 'dependabot[bot]' && github.event_name == 'pull_request'
    runs-on: ubuntu-latest
    steps:
      - run: echo merge
EOF
expect "benign conjunction with the dependabot equality still qualifies" 0 "clean" \
  pbrun --repo "$T/alpha-repo" --repo "$T/beta-repo"
cp "$T/wf-good.yml" "$WF"

# 29. An unreadable repos-file reports the read error on give-up, not just the hint.
mkfifo "$T/repos.fifo"
expect "unreadable repos-file reports the read error on give-up" 2 "not a regular file" \
  pbrun --repos-file "$T/repos.fifo"
rm "$T/repos.fifo"

# 30. A stale exemption on a watch path is a warning (mirrors case 7's item-path shape).
cat >"$T/ex-stale-watch.toml" <<'EOF'
[[exemption]]
repo = "alpha-repo"
path = "NOTES.md"
reason = "notes not adopted here"
EOF
EXFILE="$T/ex-stale-watch.toml" expect "stale exemption on a watch path is a warning" 0 "WARN alpha-repo: NOTES.md: stale exemption" \
  pbrun --repo "$T/alpha-repo" --repo "$T/beta-repo"

# 31. A needs list naming only claude-review-legacy does not satisfy the requirement.
cat >"$WF" <<'EOF'
name: review
on: pull_request
jobs:
  claude-review-legacy:
    runs-on: ubuntu-latest
    steps:
      - run: echo review
  automerge:
    needs: claude-review-legacy
    if: contains(needs.claude-review-legacy.outputs.verdict, 'VERDICT: PASS')
    runs-on: ubuntu-latest
    steps:
      - run: echo merge
EOF
expect "needs claude-review-legacy does not satisfy the review-job requirement" 1 "does not need claude-review" \
  pbrun --repo "$T/alpha-repo" --repo "$T/beta-repo"
cp "$T/wf-good.yml" "$WF"

# 32. An unparsable baseline does not flood per-exemption follow-on errors.
cat >"$T/ex-flood.toml" <<'EOF'
[[exemption]]
repo = "beta-repo"
path = "nothing/here.md"
reason = "stale"

[[exemption]]
repo = "beta-repo"
path = "also/missing.md"
reason = "stale"
EOF
out=$(env -u SYG_PROCESS_EXEMPTIONS SYG_PROCESS_BASELINE="$T/bad.toml" SYG_PROCESS_EXEMPTIONS="$T/ex-flood.toml" "$PB" --repo "$T/alpha-repo" 2>&1)
rc=$?
if [ "$rc" -eq 2 ] && grep -qF "is not valid TOML" <<<"$out" && ! grep -qF "names no item or watch path" <<<"$out"; then
  ok "unparsable baseline does not flood per-exemption follow-on errors"
else
  fail "unparsable baseline flood: rc=$rc out=$out"
fi

# 33. An exemption for a repo that is not being checked is a warning.
cat >"$T/ex-unchecked.toml" <<'EOF'
[[exemption]]
repo = "delta-repo"
path = ".claude/cloud/suite.md"
reason = "no suite yet"
EOF
EXFILE="$T/ex-unchecked.toml" expect "exemption for an unchecked repo is a warning" 0 "WARN delta-repo: .claude/cloud/suite.md" \
  pbrun --repo "$T/alpha-repo" --repo "$T/beta-repo"

# 34. A column-0 comment inside the job block does not end the scan.
cat >"$WF" <<'EOF'
name: review
on: pull_request
jobs:
  claude-review:
    runs-on: ubuntu-latest
    steps:
      - run: echo review
  automerge:
    needs: claude-review
# ci note: merge waits on the review verdict
    if: contains(needs.claude-review.outputs.verdict, 'VERDICT: PASS')
    runs-on: ubuntu-latest
    steps:
      - run: echo merge
EOF
expect "column-0 comment inside the job block does not end the scan" 0 "clean" \
  pbrun --repo "$T/alpha-repo" --repo "$T/beta-repo"
cp "$T/wf-good.yml" "$WF"

# 35. A comparison chained onto the dependabot equality (== false) is not the
# whitelist shape: the carve-out does not qualify.
cat >"$WF" <<'EOF'
name: review
on: pull_request
jobs:
  claude-review:
    runs-on: ubuntu-latest
    steps:
      - run: echo review
  automerge:
    if: github.actor == 'dependabot[bot]' == false
    runs-on: ubuntu-latest
    steps:
      - run: echo merge
EOF
expect "chained == false after the dependabot equality does not qualify (drift)" 1 "does not gate on VERDICT: PASS" \
  pbrun --repo "$T/alpha-repo" --repo "$T/beta-repo"
cp "$T/wf-good.yml" "$WF"

# 36. A != negation chained onto the dependabot equality is not the whitelist shape.
cat >"$WF" <<'EOF'
name: review
on: pull_request
jobs:
  claude-review:
    runs-on: ubuntu-latest
    steps:
      - run: echo review
  automerge:
    if: github.actor == 'dependabot[bot]' != true
    runs-on: ubuntu-latest
    steps:
      - run: echo merge
EOF
expect "chained != true after the dependabot equality does not qualify (drift)" 1 "does not gate on VERDICT: PASS" \
  pbrun --repo "$T/alpha-repo" --repo "$T/beta-repo"
cp "$T/wf-good.yml" "$WF"

# 37. The whitelist matches the actor equality written with double quotes too
# (quote style is not part of the shape).
cat >"$WF" <<'EOF'
name: review
on: pull_request
jobs:
  claude-review:
    runs-on: ubuntu-latest
    steps:
      - run: echo review
  automerge:
    if: github.actor == "dependabot[bot]"
    runs-on: ubuntu-latest
    steps:
      - run: echo merge
EOF
expect "double-quoted dependabot equality matches the whitelist (clean)" 0 "clean" \
  pbrun --repo "$T/alpha-repo" --repo "$T/beta-repo"
cp "$T/wf-good.yml" "$WF"

# 38. A key-indent needs list (the sequence at the key's own indent) satisfies
# the claude-review requirement.
cat >"$WF" <<'EOF'
name: review
on: pull_request
jobs:
  claude-review:
    runs-on: ubuntu-latest
    steps:
      - run: echo review
  automerge:
    needs:
    - claude-review
    if: contains(needs.claude-review.outputs.verdict, 'VERDICT: PASS')
    runs-on: ubuntu-latest
    steps:
      - run: echo merge
EOF
expect "key-indent needs list satisfies the review-job requirement" 0 "clean" \
  pbrun --repo "$T/alpha-repo" --repo "$T/beta-repo"
cp "$T/wf-good.yml" "$WF"

# 39. The standard indented multi-line needs form satisfies the requirement too.
cat >"$WF" <<'EOF'
name: review
on: pull_request
jobs:
  claude-review:
    runs-on: ubuntu-latest
    steps:
      - run: echo review
  automerge:
    needs:
      - claude-review
    if: contains(needs.claude-review.outputs.verdict, 'VERDICT: PASS')
    runs-on: ubuntu-latest
    steps:
      - run: echo merge
EOF
expect "indented multi-line needs list satisfies the review-job requirement" 0 "clean" \
  pbrun --repo "$T/alpha-repo" --repo "$T/beta-repo"
cp "$T/wf-good.yml" "$WF"

# 40. A template resolving to a directory is a config error (exit 2), not a crash.
mkdir -p "$T/tpl-dir"
cat >"$T/baseline-tpldir.toml" <<'EOF'
[[item]]
path = "docs/tpl.md"
template = "tpl-dir"
EOF
expect "template resolving to a directory is a config error (exit 2)" 2 "is not a regular file" \
  env -u SYG_PROCESS_EXEMPTIONS SYG_PROCESS_BASELINE="$T/baseline-tpldir.toml" "$PB" --repo "$T/alpha-repo"

# 41. Two --repo entries for the same directory are a config error (a shared basename).
expect "two --repo entries for one directory are a config error (exit 2)" 2 "share a basename" \
  pbrun --repo "$T/alpha-repo" --repo "$T/alpha-repo"

# 42. A trailing slash on --repo names the same repo (basename after normpath).
expect "a trailing slash on --repo is clean" 0 "clean" \
  pbrun --repo "$T/alpha-repo/" --repo "$T/beta-repo"

# 43. A ${{ }} wrapper mixed with literal text after it is a string template
# (truthy for every actor): the carve-out does not qualify.
cat >"$WF" <<'EOF'
name: review
on: pull_request
jobs:
  claude-review:
    runs-on: ubuntu-latest
    steps:
      - run: echo review
  automerge:
    if: ${{ github.actor == 'dependabot[bot]' && true }} && true
    runs-on: ubuntu-latest
    steps:
      - run: echo merge
EOF
expect "wrapped equality with literal text after the wrapper does not qualify (drift)" 1 "does not gate on VERDICT: PASS" \
  pbrun --repo "$T/alpha-repo" --repo "$T/beta-repo"
cp "$T/wf-good.yml" "$WF"

# 44. Literal conjunct text carrying its own ${{ }} does not qualify.
cat >"$WF" <<'EOF'
name: review
on: pull_request
jobs:
  claude-review:
    runs-on: ubuntu-latest
    steps:
      - run: echo review
  automerge:
    if: github.actor == 'dependabot[bot]' && ${{ true }}
    runs-on: ubuntu-latest
    steps:
      - run: echo merge
EOF
expect "conjunct holding a second wrapper does not qualify (drift)" 1 "does not gate on VERDICT: PASS" \
  pbrun --repo "$T/alpha-repo" --repo "$T/beta-repo"
cp "$T/wf-good.yml" "$WF"

# 45. A conjunct followed by a stray }} and a chained comparison does not qualify.
cat >"$WF" <<'EOF'
name: review
on: pull_request
jobs:
  claude-review:
    runs-on: ubuntu-latest
    steps:
      - run: echo review
  automerge:
    if: github.actor == 'dependabot[bot]' && x }} == false
    runs-on: ubuntu-latest
    steps:
      - run: echo merge
EOF
expect "conjunct with a stray }} and chained comparison does not qualify (drift)" 1 "does not gate on VERDICT: PASS" \
  pbrun --repo "$T/alpha-repo" --repo "$T/beta-repo"
cp "$T/wf-good.yml" "$WF"

# 46. A bare half-wrapper (closing }} with no opening ${{) does not qualify.
cat >"$WF" <<'EOF'
name: review
on: pull_request
jobs:
  claude-review:
    runs-on: ubuntu-latest
    steps:
      - run: echo review
  automerge:
    if: github.actor == 'dependabot[bot]' }}
    runs-on: ubuntu-latest
    steps:
      - run: echo merge
EOF
expect "bare half-wrapper does not qualify (drift)" 1 "does not gate on VERDICT: PASS" \
  pbrun --repo "$T/alpha-repo" --repo "$T/beta-repo"
cp "$T/wf-good.yml" "$WF"

# 47. A complete ${{ }} wrapper around the equality alone still qualifies.
cat >"$WF" <<'EOF'
name: review
on: pull_request
jobs:
  claude-review:
    runs-on: ubuntu-latest
    steps:
      - run: echo review
  automerge:
    if: ${{ github.actor == 'dependabot[bot]' }}
    runs-on: ubuntu-latest
    steps:
      - run: echo merge
EOF
expect "complete wrapper around the equality alone qualifies" 0 "clean" \
  pbrun --repo "$T/alpha-repo" --repo "$T/beta-repo"
cp "$T/wf-good.yml" "$WF"

# 48. Paths compare in normalized form: an exemption naming a/b matches an item
# entered as ./a/b.
cat >"$T/baseline-norm.toml" <<'EOF'
[[item]]
path = "./.claude/cloud/suite.md"
EOF
cat >"$T/ex-norm.toml" <<'EOF'
[[exemption]]
repo = "beta-repo"
path = ".claude/cloud/suite.md"
reason = "no suite yet"
EOF
rm "$T/beta-repo/.claude/cloud/suite.md"
expect "exemption path matches a differently spelled item path" 0 "clean" \
  env -u SYG_PROCESS_EXEMPTIONS SYG_PROCESS_BASELINE="$T/baseline-norm.toml" SYG_PROCESS_EXEMPTIONS="$T/ex-norm.toml" "$PB" --repo "$T/alpha-repo" --repo "$T/beta-repo"
echo "suite" >"$T/beta-repo/.claude/cloud/suite.md"

# 49. The path "." cannot name a file item: a config error, not a per-repo drift.
cat >"$T/baseline-dot.toml" <<'EOF'
[[item]]
path = "."
EOF
expect "the path . is a config error (exit 2)" 2 "cannot name a file" \
  env -u SYG_PROCESS_EXEMPTIONS SYG_PROCESS_BASELINE="$T/baseline-dot.toml" "$PB" --repo "$T/alpha-repo"

# 50. The exemption loop normalizes too: an exemption entered as ./a/b matches an
# item entered plain (case 48's spelling moved to the exemption side).
cat >"$T/ex-norm2.toml" <<'EOF'
[[exemption]]
repo = "beta-repo"
path = "./.claude/cloud/suite.md"
reason = "no suite yet"
EOF
rm "$T/beta-repo/.claude/cloud/suite.md"
EXFILE="$T/ex-norm2.toml" expect "exemption entered with a ./ prefix matches a plain item path" 0 "clean" \
  pbrun --repo "$T/alpha-repo" --repo "$T/beta-repo"
echo "suite" >"$T/beta-repo/.claude/cloud/suite.md"

# 51. The watch loop normalizes too: a watch entered as ./p matches an exemption
# entered plain (case 7's shape, spelling moved to the watch side).
mkdir -p "$T/alpha-repo/docs"
echo x >"$T/alpha-repo/docs/only-alpha.md"
cat >"$T/baseline-wdot.toml" <<'EOF'
[[watch]]
path = "./docs/only-alpha.md"
EOF
cat >"$T/ex-wdot.toml" <<'EOF'
[[exemption]]
repo = "beta-repo"
path = "docs/only-alpha.md"
reason = "not adopted here"
EOF
expect "watch entered with a ./ prefix matches a plain exemption path" 0 "clean" \
  env -u SYG_PROCESS_EXEMPTIONS SYG_PROCESS_BASELINE="$T/baseline-wdot.toml" SYG_PROCESS_EXEMPTIONS="$T/ex-wdot.toml" "$PB" --repo "$T/alpha-repo" --repo "$T/beta-repo"

# 52. An inline # comment tail on a needs line does not satisfy the requirement.
cat >"$WF" <<'EOF'
name: review
on: pull_request
jobs:
  claude-review:
    runs-on: ubuntu-latest
    steps:
      - run: echo review
  automerge:
    needs: build  # TODO add claude-review
    if: contains(needs.build.outputs.verdict, 'VERDICT: PASS')
    runs-on: ubuntu-latest
    steps:
      - run: echo merge
EOF
expect "needs naming only build with claude-review in a comment does not qualify (drift)" 1 "does not need claude-review" \
  pbrun --repo "$T/alpha-repo" --repo "$T/beta-repo"
cp "$T/wf-good.yml" "$WF"

# 53. A real dependency beside an inline comment tail still qualifies.
cat >"$WF" <<'EOF'
name: review
on: pull_request
jobs:
  claude-review:
    runs-on: ubuntu-latest
    steps:
      - run: echo review
  automerge:
    needs: claude-review  # gate
    if: contains(needs.claude-review.outputs.verdict, 'VERDICT: PASS')
    runs-on: ubuntu-latest
    steps:
      - run: echo merge
EOF
expect "needs claude-review with an inline comment tail qualifies" 0 "clean" \
  pbrun --repo "$T/alpha-repo" --repo "$T/beta-repo"
cp "$T/wf-good.yml" "$WF"

# 54. An unknown top-level section in the baseline (the plural items typo) is a
# config error, not a silently-dropped section.
cat >"$T/baseline-unknown-section.toml" <<'EOF'
[[item]]
path = ".claude/cloud/suite.md"

[[items]]
path = ".claude/cloud/suite.md"
EOF
expect "unknown top-level section in baseline is a config error (exit 2)" 2 'unknown top-level section "items"' \
  env -u SYG_PROCESS_EXEMPTIONS SYG_PROCESS_BASELINE="$T/baseline-unknown-section.toml" "$PB" --repo "$T/alpha-repo"

# 55. An unknown top-level section in the exemptions file is a config error too.
cat >"$T/ex-unknown-section.toml" <<'EOF'
[[exemption]]
repo = "beta-repo"
path = ".claude/cloud/suite.md"
reason = "no suite yet"

[[exempts]]
repo = "beta-repo"
path = "NOTES.md"
reason = "typo section"
EOF
EXFILE="$T/ex-unknown-section.toml" expect "unknown top-level section in exemptions is a config error (exit 2)" 2 'unknown top-level section "exempts"' \
  pbrun --repo "$T/alpha-repo" --repo "$T/beta-repo"

# 56. A baseline that loads but checks nothing (no item, no watch) is a config
# error: every repo would report clean on it.
printf '# nothing to check\n' >"$T/baseline-empty.toml"
expect "baseline with no item and no watch entries is a config error (exit 2)" 2 "no item and no watch entries" \
  env -u SYG_PROCESS_EXEMPTIONS SYG_PROCESS_BASELINE="$T/baseline-empty.toml" "$PB" --repo "$T/alpha-repo"

# 57. An item symlinked outside its repo is drift and its bytes are never read
# (the outside bytes match the template: the false pass is the point).
mkdir -p "$T/outside"
printf 'template body\n' >"$T/outside/target.md"
rm "$T/alpha-repo/docs/tpl.md"
ln -s "$T/outside/target.md" "$T/alpha-repo/docs/tpl.md"
expect "item symlinked outside its repo is drift and its bytes are not read" 1 "item resolves outside the repo" \
  pbrun --repo "$T/alpha-repo" --repo "$T/beta-repo"

# 58. A symlink resolving inside the repo is fine (containment satisfied).
mkdir -p "$T/alpha-repo/templates"
printf 'template body\n' >"$T/alpha-repo/templates/tpl.md"
rm "$T/alpha-repo/docs/tpl.md"
ln -s ../templates/tpl.md "$T/alpha-repo/docs/tpl.md"
expect "item symlinked inside the repo is clean (containment satisfied)" 0 "clean" \
  pbrun --repo "$T/alpha-repo" --repo "$T/beta-repo"

# 59. The filesystem root has no basename to name a repo: a config error.
expect "--repo / is a config error (empty basename)" 2 "is the filesystem root and has no basename to name" \
  pbrun --repo /

# 60. --json prints one object for each outcome: not configured, clean, warning-only, and a bad repo.
mkdir -p "$T/xdg-empty"
json_unset=$(env -u SYG_PROCESS_BASELINE -u SYG_PROCESS_EXEMPTIONS XDG_CONFIG_HOME="$T/xdg-empty" "$PB" --json --repo "$T/alpha-repo" 2>/dev/null)
json_rc=$?
if [ "$json_rc" -eq 0 ] && printf '%s' "$json_unset" | python3 -I -c '
import json, sys
d = json.load(sys.stdin)
assert d == {"status": "not_configured", "repos": [], "config_errors": [], "findings": []}, d
'; then
  ok "--json without a baseline prints not_configured and exits 0"
else
  fail "--json without a baseline: rc=$json_rc out=$json_unset"
fi

json_clean=$(pbrun --json --repo "$T/alpha-repo" --repo "$T/beta-repo" 2>/dev/null)
json_rc=$?
if [ "$json_rc" -eq 0 ] && printf '%s' "$json_clean" | python3 -I -c '
import json, sys
d = json.load(sys.stdin)
assert d["status"] == "clean", d
assert d["config_errors"] == [] and d["findings"] == [], d
'; then
  ok "--json on clean repos prints clean with no findings and exits 0"
else
  fail "--json on clean repos: rc=$json_rc out=$json_clean"
fi

json_warn=$(EXFILE="$T/ex-stale.toml" pbrun --json --repo "$T/alpha-repo" --repo "$T/beta-repo" 2>/dev/null)
json_rc=$?
if [ "$json_rc" -eq 0 ] && printf '%s' "$json_warn" | python3 -I -c '
import json, sys
d = json.load(sys.stdin)
assert d["status"] == "clean", d
assert len(d["findings"]) == 1, d
assert d["findings"][0]["level"] == "warning" and d["findings"][0]["repo"] == "alpha-repo", d
'; then
  ok "--json with only a warning stays clean and exits 0"
else
  fail "--json with only a warning: rc=$json_rc out=$json_warn"
fi

json_bad=$(pbrun --json --repo "$T/alpha-repo" --repo "$T/no-such-repo" 2>/dev/null)
json_rc=$?
if [ "$json_rc" -eq 2 ] && printf '%s' "$json_bad" | python3 -I -c '
import json, sys
d = json.load(sys.stdin)
assert d["status"] == "config_error", d
assert any("repo is not a directory" in e for e in d["config_errors"]), d
assert d["findings"] == [], d
'; then
  ok "--json with a bad repo prints config_error with no findings and exits 2"
else
  fail "--json with a bad repo: rc=$json_rc out=$json_bad"
fi

if [ "$FAILURES" -eq 0 ]; then
  echo "=== process-baseline probe: all passed ==="
  exit 0
fi
echo "=== process-baseline probe: $FAILURES failure(s) ==="
exit 1
