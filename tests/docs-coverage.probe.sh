#!/bin/bash
# Docs coverage: every shipped tool, skill, rule and hook script is named in
# the README or one of the hand-written docs files.
# Usage: tests/docs-coverage.probe.sh   (from anywhere)
#
# DOCS is an explicit list, never docs/*.md: docs/config.md is generated and
# names most files, so a glob would pass whatever the hand-written docs leave out.
#
# What counts as naming, inside inline code on one line (fenced blocks do not count):
# - a tool, rule or hook: a code span holding the name, with no [A-Za-z0-9_-]
#   on either side (`long-job-chain-guard` does not name `long-job`);
# - a skill: the span `NAME`, or a span holding `seyag:NAME` or `skills/NAME/`,
#   because a name such as `eval` is also an ordinary word.
#
# SYG_DOCS_COVERAGE_REPO points the real-tree check at another tree.

set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
REPO="${SYG_DOCS_COVERAGE_REPO:-$HERE}"
DOCS=(README.md docs/install.md docs/hooks.md docs/tools.md docs/skills.md docs/development.md)
fail=0
ok() { echo "ok:   $1"; }
bad() { echo "FAIL: $1"; fail=1; }

# Print each inline code span of the files in $@, one per line, without backticks.
code_spans() {
  awk '
    FNR == 1 { fence = 0 }
    /^[[:space:]]*(```|~~~)/ { fence = !fence; next }
    fence { next }
    { n = split($0, part, "`"); for (i = 2; i < n; i += 2) print part[i] }
  ' "$@"
}

# Print "KIND NAME PATH" for each shipped path under root $1.
shipped() {
  local root=$1 f name
  for f in "$root"/plugins/seyag/bin/*; do
    [ -f "$f" ] && echo "bin ${f##*/} ${f#"$root"/}"
  done
  for f in "$root"/plugins/seyag/skills/*/; do
    [ -d "$f" ] || continue
    f=${f%/}
    echo "skill ${f##*/} ${f#"$root"/}/"
  done
  for f in "$root"/plugins/seyag/rules/*.md; do
    [ -f "$f" ] && echo "rule ${f##*/} ${f#"$root"/}"
  done
  for f in "$root"/plugins/seyag/hooks/*.sh; do
    case "$f" in *.probe.sh) continue ;; esac
    [ -f "$f" ] || continue
    name=${f##*/}
    echo "hook ${name%.sh} ${f#"$root"/}"
  done
}

# True when a span in $3 names the $1 (kind) called $2.
named() {
  local kind=$1 name=${2//./\\.} spans=$3 edge='[^A-Za-z0-9_-]' re
  if [ "$kind" = skill ]; then
    re="^$name\$|(^|$edge)seyag:$name($edge|\$)|(^|$edge)skills/$name/"
  else
    re="(^|$edge)$name($edge|\$)"
  fi
  grep -Eq -e "$re" <<<"$spans"
}

# Print one line per problem in the tree at root $1: a missing doc, a kind with
# no shipped path, or an uncovered path. Silent when everything is covered.
check_tree() {
  local root=$1 doc files=() spans list kind name path
  for doc in "${DOCS[@]}"; do
    if [ -f "$root/$doc" ]; then files+=("$root/$doc"); else echo "missing doc: $doc"; fi
  done
  [ "${#files[@]}" -gt 0 ] || return 0
  spans=$(code_spans "${files[@]}")
  list=$(shipped "$root")
  for kind in bin skill rule hook; do
    grep -q "^$kind " <<<"$list" || echo "no $kind found: its path pattern matched nothing"
  done
  while read -r kind name path; do
    [ -n "$kind" ] || continue
    named "$kind" "$name" "$spans" || echo "uncovered $kind: $path"
  done <<<"$list"
}

# --- fixture: a small tree, broken one way at a time ---
FX=$(mktemp -d) || { bad "mktemp failed"; exit 1; }
trap 'rm -rf "$FX"' EXIT
P="$FX/plugins/seyag"
mkdir -p "$P/bin" "$P/skills/eval" "$P/rules" "$P/hooks" "$FX/docs"
: >"$P/bin/demo-tool"
: >"$P/rules/core.md"
: >"$P/hooks/demo-tool-chain-guard.sh"
: >"$P/hooks/demo-tool-chain-guard.probe.sh"
for doc in "${DOCS[@]}"; do echo "# Doc" >"$FX/$doc"; done
echo 'The `core.md` rules.' >"$FX/README.md"
echo '| `demo-tool-chain-guard` | blocks a chain |' >"$FX/docs/hooks.md"

# expect NAME WANT: check_tree on the fixture prints exactly WANT.
expect() {
  local got
  got=$(check_tree "$FX")
  if [ "$got" = "$2" ]; then ok "$1"; else bad "$1: want [$2], got [$got]"; fi
}
no_bin="uncovered bin: plugins/seyag/bin/demo-tool"
no_skill="uncovered skill: plugins/seyag/skills/eval/"

printf '%s\n' 'Run `bash -c "eval x"`, an eval.' >"$FX/docs/skills.md"
expect "a longer name and a passing mention cover nothing" "$no_bin"$'\n'"$no_skill"
printf '%s\n' '```' 'x `demo-tool` x' '```' 'plain demo-tool' >"$FX/docs/tools.md"
echo 'Use `eval`.' >"$FX/docs/skills.md"
expect "a fenced or unquoted name does not cover a tool" "$no_bin"
echo '| `plugins/seyag/bin/demo-tool` | runs a job |' >"$FX/docs/tools.md"
expect "a covered tree passes (skill as a bare span)" ""
echo 'Use `seyag:eval`.' >"$FX/docs/skills.md"
expect "a skill named as seyag:NAME is covered" ""
echo 'See `plugins/seyag/skills/eval/`.' >"$FX/docs/skills.md"
expect "a skill named by its folder is covered" ""
echo 'Named only in the generated file: `demo-tool`.' >"$FX/docs/config.md"
echo '# Tools' >"$FX/docs/tools.md"
expect "docs/config.md does not count" "$no_bin"
echo 'The `demo-tool` tool.' >"$FX/docs/tools.md"
mv "$FX/docs/install.md" "$FX/install.md"
expect "a missing docs file is reported" "missing doc: docs/install.md"
mv "$FX/install.md" "$FX/docs/install.md"
mv "$P/rules/core.md" "$FX/core.md"
expect "a pattern that matches nothing is reported" "no rule found: its path pattern matched nothing"

# --- the real tree ---
problems=$(check_tree "$REPO")
if [ -n "$problems" ]; then
  while IFS= read -r line; do bad "$line"; done <<<"$problems"
fi

if [ "$fail" -ne 0 ]; then exit 1; fi
count=$(shipped "$REPO" | wc -l)
ok "docs coverage: $count shipped paths, each named in at least one of ${#DOCS[@]} files"
