#!/bin/bash
# Fixture check for plugins/seyag/bin/price-table — the managed modelPricing
# table generator. Covers: --emit shape (row count, four fields per row, in
# range, positive-control keys and rates, the glm-5.4 and gpt-terra pins),
# --merge (foreign keys survive; table rows replace the installed ones; an
# installed row the table lacks is kept verbatim unless --prune drops it, named
# on stderr; --prune refused without --merge or --apply; unreadable/unparseable
# managed file fails loudly), --audit (default 30d window; covered ids not
# flagged; uncovered flagged with its file; installed-only ids (priced by the
# managed file, not the table) told apart from uncovered ones and exit 0; an
# unreadable managed file is noted and the audit goes on; <synthetic> markers
# skipped; garbage/naive timestamps never hide an id; --since both directions),
# --sync (4-field drift against a fixture OR models JSON incl. a cacheWrite
# drift and a :nitro alias resolution; no write; clean failure on a dead URL),
# --apply (the ! sudo install -D line printed, merged content in the tmpfile,
# kept installed rows and the local-tag stderr line, no sudo run).
# Also: --audit's PRICE_TABLE_AUDIT_SKIP (dir: and id: entries, bad entries, the
# skip summary line), the process-pool branch (PRICE_TABLE_POOL_MIN_BYTES=0 gives
# the inline report), the scan traps (quoted, tool-input, escaped and out-of-window
# lines; an unterminated last line), --merge's non-object overrides and unusable
# kept rows, --apply --prune, and an installed-only claude id through the dotted
# and dated rules; --audit's stdout line for invalid local tags; one regex pass
# per scan block; a part-way read failure and an unopenable file named on stderr;
# --sync's note on an unpublished cacheWrite that is not the prompt rate.
# Hermetic: fixture managed files, fixture projects dir and fixture models URL
# (file:// via PRICE_TABLE_MODELS_URL); no network, no real caches, no sudo.
# Timestamps are relative to now, so no fixture ever goes stale.
# Usage: tests/price-table.probe.sh

set -uo pipefail
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=tests/deep-line-row.sh
. "$REPO/tests/deep-line-row.sh" || { echo "FAIL: cannot source tests/deep-line-row.sh"; exit 1; }
PT="$REPO/plugins/seyag/bin/price-table"
[ -f "$PT" ] || { echo "price-table.probe: no price-table at $PT"; exit 2; }
fail=0
ok() { echo "ok:   $1"; }
bad() { echo "FAIL: $1"; fail=1; }

T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/proj/subagents" "$T/proj2" "$T/home/.claude"
# Hermetic config: no user or project seyag config file and no inherited knob reach the bin.
mkdir -p "$T/xdg"
export XDG_CONFIG_HOME="$T/xdg" HOME="$T/home"
unset CLAUDE_PROJECT_DIR SYG_CONFIG PRICE_TABLE_LOCAL_TAGS PRICE_TABLE_AUDIT_SKIP PRICE_TABLE_POOL_MIN_BYTES
# The audit reads the managed file too: point it at one that does not exist (a per-command setting still wins).
export PRICE_TABLE_MANAGED_FILE="$T/absent.json"

recent=$(date -u -d '-1 day' +%Y-%m-%dT%H:%M:%SZ)
old=$(date -u -d '-60 days' +%Y-%m-%dT%H:%M:%SZ)
naive=$(date -u -d '-1 day' +%Y-%m-%dT%H:%M:%S)   # no offset: naive timestamp

# --emit: shape of the candidate
emit=$("$PT" --emit)
if python3 - "$emit" <<'PY'
import json, sys
o = json.loads(sys.argv[1])["modelPricing"]["overrides"]
rows = list(o.items())
assert len(rows) == 48, f"row count {len(rows)}"
for k, v in rows:
    assert set(v) == {"input", "output", "cacheRead", "cacheWrite"}, f"{k}: fields {sorted(v)}"
    assert all(isinstance(v[f], (int, float)) and 0 <= v[f] <= 10000 for f in v), f"{k}: {v}"
assert "~z-ai/glm-flash-latest:nitro" in o, "nitro key missing"
assert "~z-ai/glm-flash-latest" in o, "bare alias key missing"
assert "glm-5.3-flash[1m]" in o, "bracket-suffix key missing"
assert "google/gemini-3.1-flash-lite" in o, "gemini-lite key missing"
# corrected rates (the table's current OR values) pinned
assert o["~z-ai/glm-flash-latest"]["output"] == 0.6, "alias output not the live rate"
assert o["~z-ai/glm-flash-latest:nitro"]["output"] == 0.6, "nitro output not the live rate"
assert o["z-ai/glm-5.3"]["output"] == 1.554, "glm-5.3 output not the live rate"
assert o["glm-5.4[1m]"]["output"] == 4.40, "glm-5.4 output rate"
assert o["z-ai/glm-5.4"]["output"] == 4.40, "OR glm-5.4 output rate"
assert o["z-ai/glm-5.4"]["cacheWrite"] == 1.40, "OR glm-5.4 cacheWrite prompt-rate assumption"
assert o["~z-ai/glm-latest"]["output"] == 4.4, "glm-latest output not the live rate"
assert o["~openai/gpt-astra-latest"]["cacheWrite"] == 10, "astra cacheWrite"
assert o["~openai/gpt-sol-latest"]["cacheWrite"] == 2.5, "sol cacheWrite"
assert o["~openai/gpt-luna-latest"]["cacheWrite"] == 0.125, "luna cacheWrite"
assert o["~google/gemini-pro-latest"]["cacheWrite"] == 4, "gemini-pro cacheWrite (prompt-rate assumption)"
assert o["~google/gemini-flash-latest"]["cacheWrite"] == 1.5, "gemini-flash cacheWrite (prompt-rate assumption)"
assert o["google/gemini-3.1-flash-lite"]["cacheWrite"] == 0.0833333333333333, "gemini-lite cacheWrite (OR's published input_cache_write)"
assert o["google/gemini-3.8-flash"]["cacheWrite"] == 0.0416666666666667, "gemini-3.8-flash cacheWrite (OR's published input_cache_write)"
assert o["google/gemini-3.1-pro-preview"]["cacheWrite"] == 0.375, "gemini-3.1-pro-preview cacheWrite (OR's published input_cache_write)"
assert o["~anthropic/claude-fable-latest"] == {"input": 8, "output": 40, "cacheRead": 0.2, "cacheWrite": 10}, "anthropic alias row not the synced rates"
assert o["z-ai/glm-5.3"] == {"input": 0.0774, "output": 1.554, "cacheRead": 0.0765, "cacheWrite": 0.0774}, "glm-5.3 row not the synced OR rates (cacheWrite = prompt-rate assumption)"
assert o["~z-ai/glm-flash-latest"] == {"input": 0.11, "output": 0.6, "cacheRead": 0.02, "cacheWrite": 0.11}, "glm-flash alias row not the synced OR rates (cacheWrite = prompt-rate assumption)"
assert o["~z-ai/glm-latest"] == {"input": 1.4, "output": 4.4, "cacheRead": 0.26, "cacheWrite": 1.4}, "glm-latest alias row not the synced OR rates (cacheWrite = prompt-rate assumption)"
assert o["gemma4:26b"] == {"input": 0.075, "output": 0.225, "cacheRead": 0.0375, "cacheWrite": 0.075}, "gemma4:26b list-equivalent row (cacheWrite = prompt-rate assumption)"
assert o["qwen4:35b-a3b"]["input"] == 0.02, "qwen4:35b-a3b list-equivalent input"
assert o["gemini-4-neon"]["cacheWrite"] == 3, "direct gemini-4-neon cacheWrite (input rate)"
assert o["google/gemini-4-carbon"]["cacheWrite"] == 4, "OR gemini-4-carbon cacheWrite (prompt-rate assumption)"
assert o["google/gemini-4-hydrogen"]["cacheWrite"] == 1.5, "OR gemini-4-hydrogen cacheWrite (prompt-rate assumption)"
assert o["google/gemini-4-neon"]["cacheWrite"] == 3, "OR gemini-4-neon cacheWrite (prompt-rate assumption)"
assert o["glm-5.4"] == {"input": 1.4, "output": 4.4, "cacheRead": 0.26, "cacheWrite": 0}, "bare glm-5.4 row (cacheWrite 0: the z.ai promo)"
assert o["~openai/gpt-terra-latest"]["input"] == 1 and o["~openai/gpt-terra-latest"]["output"] == 5, "gpt-terra input/output rates"
PY
then ok "--emit: 48 rows, four fields each in range, positive-control keys + corrected rates"
else bad "--emit: candidate shape"; fi
if echo "$emit" | python3 -c '
import json,sys
o=json.load(sys.stdin)["modelPricing"]["overrides"]
assert list(o)==sorted(o), "keys not sorted"
assert all(isinstance(x,(int,float)) for r in o.values() for x in r.values()), "string values"
'; then ok "--emit: keys sorted, numeric values"; else bad "--emit: sort/values"; fi

# --json: machine-readable shape
if python3 - "$PT" <<'PY'
import json, subprocess, sys
o = json.loads(subprocess.run([sys.argv[1], "--json"], capture_output=True, text=True).stdout)
assert set(o) == {"table", "or_keys", "long", "list_equivalent"}, f"keys {sorted(o)}"
assert len(o["table"]) == 48, "row count"
assert len(o["or_keys"]) == 22, f"or_keys count {len(o['or_keys'])}"
assert "~z-ai/glm-flash-latest:nitro" in o["or_keys"], "nitro not an or_key"
assert "glm-5.3-flash" not in o["or_keys"], "z.ai-direct key is not an or_key"
assert set(o["long"]) <= set(o["table"]), f"long keys not in table: {set(o['long']) - set(o['table'])}"
PY
then ok "--json: table + or_keys + long + list_equivalent, 48 rows, 22 OR keys"; else bad "--json: shape"; fi
"$PT" --json | jq -e '.table["claude-haiku-5-5"] == {input:0.1,output:0.5,cacheRead:0.01,cacheWrite:0.125}' >/dev/null \
  && ok "--json: claude-haiku-5-5 priced (0.1 / 0.5 / 0.01 / 0.125)" || bad "--json: claude-haiku-5-5 row"
"$PT" --json | jq -e '.long["claude-haiku-5-5"] == {above:100000,input:0.5,output:2.5,cacheRead:0.05,cacheWrite:0.625}
    and ((.long | keys) - (.table | keys)) == [] and .table["claude-sonnet-5-5"].cacheRead == 0.1' >/dev/null \
  && ok "--json: claude-haiku-5-5 long card (>100k: 0.5 / 2.5 / 0.05 / 0.625), every long key in table, claude-sonnet-5-5 cacheRead 0.1" \
  || bad "--json: long cards / sonnet cacheRead"
"$PT" --json | jq -e '.table["google/gemini-3.8-flash"].input == 0.825 and .table["google/gemini-3.1-pro-preview"] == {input:2,output:12,cacheRead:0.2,cacheWrite:0.375}
    and (.or_keys | index("google/gemini-3.8-flash")) != null and (.or_keys | index("google/gemini-3.1-pro-preview")) != null' >/dev/null \
  && ok "--json: gemini-3.8-flash and gemini-3.1-pro-preview priced and OR-checked" || bad "--json: new gemini rows"
"$PT" --json | jq -e '.table["claude-fable-5-2"] == {input:8,output:40,cacheRead:0.2,cacheWrite:10}' >/dev/null \
  && ok "--json: claude-fable-5-2 priced (8 / 40 / 0.2 / 10)" || bad "--json: claude-fable-5-2 row"
"$PT" --json | jq -e '(.or_keys | index("google/gemini-4-neon")) != null and (.or_keys | index("gemini-4-neon")) == null
    and .list_equivalent == ["gemma4:26b","qwen4:35b-a3b"]' >/dev/null \
  && ok "--json: OR gemini-4 rows OR-checked, direct gemini-4 rows not; list_equivalent = the two family keys with the knob unset" \
  || bad "--json: gemini-4 or_keys / list_equivalent (knob unset)"

# AC#1: PRICE_TABLE_LOCAL_TAGS expands each valid tag to an exact key with its family's tuple.
tags="gemma4:26b-cc128k qwen4:35b-a3b-cc64k bogus:1b-x"
PRICE_TABLE_LOCAL_TAGS="$tags" "$PT" --emit > "$T/tag-emit.json" 2> "$T/tag-emit.err"
if jq -e '.modelPricing.overrides as $o
    | $o["gemma4:26b-cc128k"] == $o["gemma4:26b"] and $o["gemma4:26b-cc128k"] == {input:0.075,output:0.225,cacheRead:0.0375,cacheWrite:0.075}
    and $o["qwen4:35b-a3b-cc64k"] == $o["qwen4:35b-a3b"] and $o["qwen4:35b-a3b-cc64k"] == {input:0.02,output:0.15,cacheRead:0.0012,cacheWrite:0.02}
    and ($o | has("bogus:1b-x") | not) and ($o | length) == 50' "$T/tag-emit.json" >/dev/null; then
    ok "--emit with PRICE_TABLE_LOCAL_TAGS: valid tags emitted as exact keys with the family tuple, bogus tag absent (50 rows)"
else bad "--emit with PRICE_TABLE_LOCAL_TAGS: $(cat "$T/tag-emit.json" "$T/tag-emit.err" | head -c 600)"; fi
[ "$(cat "$T/tag-emit.err")" = "price-table: PRICE_TABLE_LOCAL_TAGS: bogus:1b-x matches no local family row; skipped" ] \
  && ok "--emit with PRICE_TABLE_LOCAL_TAGS: stderr carries exactly the skipped line for the invalid tag" \
  || bad "--emit with PRICE_TABLE_LOCAL_TAGS: stderr: $(cat "$T/tag-emit.err")"
PRICE_TABLE_LOCAL_TAGS="$tags" "$PT" --json 2>/dev/null | jq -e '.list_equivalent == ["gemma4:26b","gemma4:26b-cc128k","qwen4:35b-a3b","qwen4:35b-a3b-cc64k"]
    and (.list_equivalent | index("claude-opus-5-5")) == null and (.table | length) == 50' >/dev/null \
  && ok "--json with PRICE_TABLE_LOCAL_TAGS: list_equivalent = families + expanded tags, not claude-opus-5-5" \
  || bad "--json with PRICE_TABLE_LOCAL_TAGS: list_equivalent"
# a size-mismatched or bare-prefix tag is not a family member; an existing TABLE key keeps its row
PRICE_TABLE_LOCAL_TAGS="gemma4:31b-cc64k gemma4:26bxy gemma4:26b- claude-opus-5-5" "$PT" --emit 2> "$T/tag-bad.err" \
  | jq -e '(.modelPricing.overrides | length) == 48 and .modelPricing.overrides["claude-opus-5-5"].input == 4' >/dev/null \
  && [ "$(grep -c 'matches no local family row; skipped' "$T/tag-bad.err")" = 4 ] \
  && ok "PRICE_TABLE_LOCAL_TAGS: other-size, bare-prefix (no - boundary) and empty-suffix tags skipped; existing TABLE key untouched" \
  || bad "PRICE_TABLE_LOCAL_TAGS: invalid-tag handling: $(cat "$T/tag-bad.err")"

# --merge: foreign key survives, table rows replace the installed ones, an
# installed row the table lacks is kept verbatim, other modelPricing keys stay.
mg="$T/managed.json"
printf '%s' '{"permissions":{"deny":["Bash(rm)"]},"modelPricing":{"note":"kept","overrides":{"stale":{"input":1,"output":1,"cacheRead":1,"cacheWrite":1},"claude-opus-5-5":{"input":99,"output":99,"cacheRead":99,"cacheWrite":99}}}}' > "$mg"
if PRICE_TABLE_MANAGED_FILE="$mg" "$PT" --merge > "$T/merged.json" 2> "$T/merge.err" \
   && python3 - "$T/merged.json" <<'PY'
import json, sys
m = json.load(open(sys.argv[1]))
assert m["permissions"] == {"deny": ["Bash(rm)"]}, "foreign key lost"
assert m["modelPricing"]["note"] == "kept", "other modelPricing key lost"
o = m["modelPricing"]["overrides"]
assert o["stale"] == {"input": 1, "output": 1, "cacheRead": 1, "cacheWrite": 1}, "installed row the table lacks not kept verbatim"
assert o["claude-opus-5-5"]["input"] == 4, "installed table row not replaced by the table"
assert len(o) == 49, f"row count {len(o)}"
PY
then ok "--merge: foreign key kept, table rows replaced, installed row the table lacks kept"; else bad "--merge: foreign key kept, table rows replaced, installed row the table lacks kept"; fi
if [ "$(cat "$T/merge.err")" = "price-table: kept 1 installed row(s) the table lacks: stale (--prune drops them)" ]; then
    ok "--merge: kept rows named on stderr with the --prune hint"
else bad "--merge: kept rows named on stderr with the --prune hint: $(cat "$T/merge.err")"; fi
prune_ok=0
if PRICE_TABLE_MANAGED_FILE="$mg" "$PT" --merge --prune > "$T/pruned.json" 2> "$T/prune.err"; then
    python3 - "$T/pruned.json" <<'PY' && prune_ok=1
import json, sys
m = json.load(open(sys.argv[1]))
assert m["permissions"] == {"deny": ["Bash(rm)"]}, "foreign key lost under --prune"
assert "stale" not in m["modelPricing"]["overrides"], "pruned row survived"
assert len(m["modelPricing"]["overrides"]) == 48, "pruned row count"
PY
fi
if [ "$prune_ok" = 1 ] && [ "$(cat "$T/prune.err")" = "price-table: dropped 1 installed row(s) the table lacks: stale" ]; then
    ok "--merge --prune: installed row dropped and named on stderr"
else bad "--merge --prune: installed row dropped and named on stderr: $(cat "$T/prune.err")"; fi
# A pruned local tag gets no keep-in-step advice; an installed modelPricing that is not an object is replaced aloud.
printf '%s' '{"modelPricing":{"overrides":{"gemma4:26b-cc512k":{"input":1,"output":1,"cacheRead":1,"cacheWrite":1}}}}' > "$T/ptag.json"
PRICE_TABLE_MANAGED_FILE="$T/ptag.json" "$PT" --merge --prune > /dev/null 2> "$T/ptag.err"
if [ "$(cat "$T/ptag.err")" = "price-table: dropped 1 installed row(s) the table lacks: gemma4:26b-cc512k" ]; then
    ok "--merge --prune: dropped local tag gets no keep-in-step line"
else bad "--merge --prune: dropped local tag line: $(cat "$T/ptag.err")"; fi
printf '%s' '{"modelPricing":["x"]}' > "$T/nondict.json"
if PRICE_TABLE_MANAGED_FILE="$T/nondict.json" "$PT" --merge 2> "$T/nd.err" | jq -e '.modelPricing.overrides | length == 48' >/dev/null \
   && [ "$(cat "$T/nd.err")" = "price-table: installed modelPricing is not usable (list); replaced" ]; then
    ok "--merge: an installed modelPricing that is not an object is replaced with a note"
else bad "--merge: non-object modelPricing: $(cat "$T/nd.err")"; fi
if "$PT" --prune --emit >"$T/pr.out" 2> "$T/pr.err"; then bad "--prune without --merge or --apply is refused: exit 0"
elif [ -s "$T/pr.out" ] || ! grep -qF -- '--prune goes with --merge or --apply' "$T/pr.err"; then
    bad "--prune without --merge or --apply is refused: $(cat "$T/pr.err")"
else ok "--prune without --merge or --apply is refused"; fi
if PRICE_TABLE_MANAGED_FILE="$T/absent.json" "$PT" --merge | python3 -c '
import json,sys
m=json.load(sys.stdin)
assert list(m)==["modelPricing"], "missing-file merge printed extra keys"
'; then ok "--merge: missing managed file -> bare modelPricing candidate"; else bad "--merge: missing file"; fi

# S1: unreadable and unparseable managed files fail loudly, never silently {}
printf 'not json at all' > "$T/bad.json"
printf '[1,2]' > "$T/list.json"
printf 'x' > "$T/noperm.json"
chmod 000 "$T/noperm.json" 2>/dev/null
for f in bad list; do
    if PRICE_TABLE_MANAGED_FILE="$T/$f.json" "$PT" --merge > "$T/out" 2>&1; then
        bad "--merge: invalid JSON ($f) did not fail"
    elif grep -q 'Traceback' "$T/out" || ! grep -q '^price-table:' "$T/out"; then
        bad "--merge: invalid JSON ($f) not a clean one-line error: $(cat "$T/out")"
    else
        ok "--merge: invalid JSON ($f) fails loudly and cleanly"
    fi
done
# Skip when chmod doesn't stick (root, or a filesystem that ignores it): the
# file is then readable and the assertion would false-FAIL.
if cat "$T/noperm.json" >/dev/null 2>&1; then
    ok "--merge: unreadable managed file skipped (chmod 000 does not stick here)"
elif PRICE_TABLE_MANAGED_FILE="$T/noperm.json" "$PT" --merge > "$T/out" 2>&1; then
    bad "--merge: unreadable managed file did not fail"
elif grep -q 'Traceback' "$T/out" || ! grep -q '^price-table:' "$T/out"; then
    bad "--merge: unreadable file not a clean one-line error: $(cat "$T/out")"
else
    ok "--merge: unreadable managed file fails loudly and cleanly"
fi
chmod 600 "$T/noperm.json" 2>/dev/null || true

# Deep-line row: a transcript line nested too deep is skipped like a broken one, so the two
# uncovered ids on the good lines around it are reported exactly as without it. The same file
# is audited twice (good lines only, then with the deep line between them) and the outputs
# must match. The stack is pinned for the audit runs only (in subshells, status checked): how
# deep is too deep follows the stack size.
mkdir -p "$T/deep/p"
deep=$(deep_json)
g1="{\"type\":\"assistant\",\"message\":{\"model\":\"deep-good-one\"},\"timestamp\":\"$recent\"}"
g2="{\"type\":\"assistant\",\"message\":{\"model\":\"deep-good-two\"},\"timestamp\":\"$recent\"}"
printf '%s\n%s\n' "$g1" "$g2" >"$T/deep/p/a.jsonl"
dbase=$( (ulimit -Ss 8192 || exit 99; CLAUDE_PROJECTS_DIR="$T/deep" "$PT" --audit 2>&1; echo "rc=$?") ); pin1=$?
{ printf '%s\n' "$g1"; printf '{"type":"assistant","message":{"model":"deep-deep-id"},"z":%s}\n' "$deep"; printf '%s\n' "$g2"; } >"$T/deep/p/a.jsonl"
ddeep=$( (ulimit -Ss 8192 || exit 99; CLAUDE_PROJECTS_DIR="$T/deep" "$PT" --audit 2>&1; echo "rc=$?") ); pin2=$?
if [ "$pin1" = 0 ] && [ "$pin2" = 0 ] && [ "$dbase" = "$ddeep" ] \
  && grep -q 'uncovered: deep-good-one' <<<"$ddeep" && grep -q 'uncovered: deep-good-two' <<<"$ddeep"; then
  ok "--audit: a deep line between good lines leaves the report unchanged (both good ids reported)"
else
  bad "--audit with a deep line: pin=$pin1/$pin2, outputs equal=$([ "$dbase" = "$ddeep" ] && echo yes || echo no): $ddeep"
fi
rm -rf "$T/deep" # later rows audit $T itself

# --audit: fixture corpus, timestamps relative to now.
# main: covered ids only. subagent: an uncovered id (recent), a <synthetic>
# marker, and an uncovered id on a garbage-timestamp line. extra: an uncovered
# id with a naive timestamp. proj2: an uncovered id 60 days back.
printf '%s\n' \
  "{\"type\":\"assistant\",\"message\":{\"model\":\"glm-5.3-flash\"},\"timestamp\":\"$recent\"}" \
  "{\"type\":\"assistant\",\"message\":{\"model\":\"z-ai/glm-5.3-flash\"},\"timestamp\":\"$recent\"}" \
  "{\"type\":\"assistant\",\"message\":{\"model\":\"glm-5.3-flash[1m]\"},\"timestamp\":\"$recent\"}" \
  "{\"type\":\"assistant\",\"message\":{\"model\":\"~z-ai/glm-flash-latest:nitro\"},\"timestamp\":\"$recent\"}" \
  "{\"type\":\"assistant\",\"message\":{\"model\":\"claude-opus-4-8-20251001[1m]\"},\"timestamp\":\"$recent\"}" \
  "{\"type\":\"assistant\",\"message\":{\"model\":\"claude-fable-5-2\"},\"timestamp\":\"$recent\"}" \
  "{\"type\":\"assistant\",\"message\":{\"model\":\"anthropic/claude-haiku-5.5\"},\"timestamp\":\"$recent\"}" \
  "{\"type\":\"assistant\",\"message\":{\"model\":\"anthropic/claude-fable-5.2[1m]\"},\"timestamp\":\"$recent\"}" \
  "{\"type\":\"assistant\",\"message\":{\"model\":\"anthropic/claude-opus-5.5-20261101\"},\"timestamp\":\"$recent\"}" \
  "{\"type\":\"assistant\",\"message\":{\"model\":\"claude-opus-5.5\"},\"timestamp\":\"$recent\"}" \
  > "$T/proj/main.jsonl"
printf '%s\n' \
  "{\"type\":\"assistant\",\"message\":{\"model\":\"brand-new-model\"},\"timestamp\":\"$recent\"}" \
  "{\"type\":\"assistant\",\"message\":{\"model\":\"<synthetic>\"},\"timestamp\":\"$recent\"}" \
  '{"type":"assistant","message":{"model":"also-uncovered"},"timestamp":"not-a-timestamp"}' \
  "{\"type\":\"assistant\",\"message\":{\"model\":\"claude-haiku-4-5-20251001\"},\"timestamp\":\"$recent\"}" \
  "{\"type\":\"assistant\",\"message\":{\"model\":\"z-ai/glm-5.3-flash-20260826\"},\"timestamp\":\"$recent\"}" \
  "{\"type\":\"assistant\",\"message\":{\"model\":\"anthropic/claude-unknown-9.9\"},\"timestamp\":\"$recent\"}" \
  "{\"type\":\"assistant\",\"message\":{\"model\":\"anthropic/claude-haiku-5.5:batch\"},\"timestamp\":\"$recent\"}" \
  > "$T/proj/subagents/agent-1.jsonl"
# A second file for brand-new-model (sorts after proj/): the pool row needs one id
# in two files, so a reversed file order names a different file.
printf '%s\n' "{\"type\":\"assistant\",\"message\":{\"model\":\"brand-new-model\"},\"timestamp\":\"$recent\"}" \
  > "$T/proj2/second.jsonl"
printf '%s\n' "{\"type\":\"assistant\",\"message\":{\"model\":\"naive-model\"},\"timestamp\":\"$naive\"}" \
  > "$T/proj/extra.jsonl"
printf '%s\n' "{\"type\":\"assistant\",\"message\":{\"model\":\"old-model\"},\"timestamp\":\"$old\"}" \
  > "$T/proj2/main.jsonl"
mkdir -p "$T/proj/mined-corpus"
printf '%s\n' "{\"type\":\"assistant\",\"message\":{\"model\":\"corpus-only-model\"},\"timestamp\":\"$recent\"}" \
  > "$T/proj/mined-corpus/c.jsonl"

# Default (30d) audit: the two recent uncovered ids and the naive-ts one
# flagged; old-model outside the default window NOT flagged (this line is the
# default-window pin); covered ids and the marker never flagged.
aout=$(CLAUDE_PROJECTS_DIR="$T" "$PT" --audit 2>&1); rc=$?
if [ "$rc" = 1 ]; then ok "--audit: exit 1 on uncovered ids (default window)"; else bad "--audit: exit $rc, want 1: $aout"; fi
for u in brand-new-model also-uncovered naive-model; do
    grep -q "uncovered: $u" <<<"$aout" && ok "--audit: $u flagged with its file" \
                                                 || bad "--audit: $u missing from: $aout"
done
grep -q 'subagents/agent-1.jsonl' <<<"$aout" && ok "--audit: file of the uncovered id named" || bad "--audit: file not named: $aout"
grep -q 'old-model' <<<"$aout" && bad "--audit: 60-day-old id outside the default 30d window still flagged: $aout" \
                                || ok "--audit: 60-day-old id outside the default window not flagged"
grep -q 'corpus-only-model' <<<"$aout" && bad "--audit: mined-corpus id flagged: $aout" \
                                       || ok "--audit: mined-corpus skipped"
grep -q '<synthetic>' <<<"$aout" && bad "--audit: marker id flagged: $aout" \
                                 || ok "--audit: <synthetic> marker id skipped"
grep -q 'claude-haiku-4-5-20251001' <<<"$aout" && bad "--audit: claude-* dated snapshot flagged (bare row covers it): $aout" \
                                               || ok "--audit: claude-* dated snapshot covered by its bare row"
grep -q 'claude-opus-4-8-20251001\[1m\]' <<<"$aout" && bad "--audit: combined dated+bracket form flagged (bracket then date strip): $aout" \
                                                 || ok "--audit: combined dated+bracket form covered (bracket then date strip)"
grep -q 'z-ai/glm-5.3-flash-20260826' <<<"$aout" && ok "--audit: OR permaslug flagged (no strip on non-claude ids)" \
                                                 || bad "--audit: OR permaslug not flagged: $aout"
grep -E 'uncovered: (glm-5\.3-flash|z-ai/glm-5\.3-flash|glm-5\.3-flash\[1m\]|~z-ai/glm-flash-latest:nitro)( |$)' <<<"$aout" \
  && bad "--audit: covered id flagged: $aout" \
  || ok "--audit: covered ids (bare, slug, [1m], nitro alias) not flagged"
grep -E 'uncovered: (claude-fable-5-2|claude-opus-5\.5|anthropic/claude-haiku-5\.5|anthropic/claude-fable-5\.2\[1m\]|anthropic/claude-opus-5\.5-20261101)( |$)' <<<"$aout" \
  && bad "--audit: covered claude-fable-5-2 or anthropic/claude-* dotted id flagged: $aout" \
  || ok "--audit: claude-fable-5-2, bare-dotted claude-opus-5.5 and anthropic/claude-* dotted ids (bare, [1m], dated) not flagged"
grep -qF 'uncovered: anthropic/claude-unknown-9.9 ' <<<"$aout" \
  && ok "--audit: unknown anthropic/claude-* id flagged" \
  || bad "--audit: unknown anthropic/claude-* id not flagged: $aout"
grep -qF 'uncovered: anthropic/claude-haiku-5.5:batch ' <<<"$aout" \
  && ok "--audit: anthropic/claude-* :batch variant flagged (suffix not stripped)" \
  || bad "--audit: anthropic/claude-* :batch variant not flagged: $aout"

# Local families + gemini-4: own corpus, knob = one configured tag. The configured
# tag and the gemini-4 ids are covered; another tag of the same family is flagged
# WITH the family hint; same name at another size, and a bare-prefix id with no
# - boundary, are flagged WITHOUT it.
mkdir -p "$T/aud/p"
printf '%s\n' \
  "{\"type\":\"assistant\",\"message\":{\"model\":\"gemma4:26b-cc128k\"},\"timestamp\":\"$recent\"}" \
  "{\"type\":\"assistant\",\"message\":{\"model\":\"gemma4:26b-cc512k\"},\"timestamp\":\"$recent\"}" \
  "{\"type\":\"assistant\",\"message\":{\"model\":\"gemma4:31b-cc64k\"},\"timestamp\":\"$recent\"}" \
  "{\"type\":\"assistant\",\"message\":{\"model\":\"gemma4:26bxy\"},\"timestamp\":\"$recent\"}" \
  "{\"type\":\"assistant\",\"message\":{\"model\":\"gemini-4-neon\"},\"timestamp\":\"$recent\"}" \
  "{\"type\":\"assistant\",\"message\":{\"model\":\"google/gemini-4-hydrogen\"},\"timestamp\":\"$recent\"}" \
  > "$T/aud/p/main.jsonl"
lout=$(PRICE_TABLE_LOCAL_TAGS="gemma4:26b-cc128k" CLAUDE_PROJECTS_DIR="$T/aud" "$PT" --audit 2>&1); lrc=$?
[ "$lrc" = 1 ] && ok "--audit (local fixture): exit 1 with uncovered local ids" || bad "--audit (local fixture): exit $lrc: $lout"
grep -qF 'uncovered: gemma4:26b-cc128k ' <<<"$lout" \
  && bad "--audit: configured local tag flagged: $lout" \
  || ok "--audit: configured local tag (PRICE_TABLE_LOCAL_TAGS) not flagged"
l512=$(grep -F 'uncovered: gemma4:26b-cc512k ' <<<"$lout"); l31=$(grep -F 'uncovered: gemma4:31b-cc64k ' <<<"$lout"); lxy=$(grep -F 'uncovered: gemma4:26bxy ' <<<"$lout")
grep -qF '[local family gemma4:26b has a row; add the tag to PRICE_TABLE_LOCAL_TAGS]' <<<"$l512" \
  && ok "--audit: unconfigured tag of a covered family flagged with the hint naming gemma4:26b" \
  || bad "--audit: cc512k hint missing: $lout"
grep -qF 'local family' <<<"$l31" \
  && bad "--audit: gemma4:31b-cc64k (other size) got a family hint: $lout" \
  || { grep -qF 'uncovered: gemma4:31b-cc64k ' <<<"$lout" \
       && ok "--audit: same name at another size flagged without a hint" \
       || bad "--audit: gemma4:31b-cc64k not flagged: $lout"; }
grep -qF 'local family' <<<"$lxy" \
  && bad "--audit: gemma4:26bxy (no - boundary) got a family hint: $lout" \
  || { grep -qF 'uncovered: gemma4:26bxy ' <<<"$lout" \
       && ok "--audit: bare-prefix id without the - boundary flagged without a hint" \
       || bad "--audit: gemma4:26bxy not flagged: $lout"; }
grep -E 'uncovered: (gemini-4-neon|google/gemini-4-hydrogen)( |$)' <<<"$lout" \
  && bad "--audit: gemini-4 id flagged: $lout" \
  || ok "--audit: gemini-4-neon and google/gemini-4-hydrogen not flagged"

# --since 90d: window mechanism in the other direction.
aout90=$(CLAUDE_PROJECTS_DIR="$T" "$PT" --audit --since 90d 2>&1); rc90=$?
if [ "$rc90" = 1 ] && grep -q 'uncovered: old-model' <<<"$aout90"; then
    ok "--audit --since 90d: old-model flagged inside the widened window"
else
    bad "--audit --since 90d: exit $rc90: $aout90"
fi
# --since 7d: recent ids still in, old out.
aout7=$(CLAUDE_PROJECTS_DIR="$T" "$PT" --audit --since 7d 2>&1); rc7=$?
if [ "$rc7" = 1 ]; then ok "--audit --since 7d: exit 1"; else bad "--audit --since 7d: exit $rc7"; fi
grep -q 'brand-new-model' <<<"$aout7" || bad "--audit --since 7d: brand-new-model lost: $aout7"
grep -q 'also-uncovered' <<<"$aout7" && ok "--audit --since 7d: garbage-timestamp entry not hidden by the window" \
                                     || bad "--audit --since 7d: garbage-timestamp id skipped: $aout7"
grep -q 'old-model' <<<"$aout7" && bad "--audit --since 7d: pre-window entry not filtered: $aout7" \
                                || ok "--audit --since 7d: pre-window entry filtered"
# B2: no projects dir -> clean error, not a traceback.
if CLAUDE_PROJECTS_DIR="$T/no-such-root" "$PT" --audit > "$T/out" 2>&1; then
    bad "--audit: missing projects dir did not fail"
elif grep -q 'Traceback' "$T/out" || ! grep -q '^price-table:' "$T/out"; then
    bad "--audit: missing projects dir not a clean error: $(cat "$T/out")"
else
    ok "--audit: missing projects dir fails with a clean one-line error"
fi

# Installed-only ids: an id the managed file prices but the table does not cover
# is named as installed only (not uncovered); the local-family tag gets the
# PRICE_TABLE_LOCAL_TAGS fix, a plain id the table-row fix. Same run as the
# uncovered local tag gemma4:31b-cc64k (not installed), which stays uncovered.
amg="$T/aud-managed.json"
printf '%s' '{"modelPricing":{"overrides":{"gemma4:26b-cc512k":{"input":0.1,"output":0.2,"cacheRead":0.01,"cacheWrite":0.1},"hand-added-model":{"input":1,"output":2,"cacheRead":0.1,"cacheWrite":1}}}}' > "$amg"
ao=$(PRICE_TABLE_MANAGED_FILE="$amg" PRICE_TABLE_LOCAL_TAGS="gemma4:26b-cc128k" CLAUDE_PROJECTS_DIR="$T/aud" "$PT" --audit 2>&1); arc=$?
if [ "$arc" = 1 ] \
   && grep -qF 'installed only: gemma4:26b-cc512k  (' <<<"$ao" \
   && grep -qF '[priced by the managed file, not by the table built now; add the tag to PRICE_TABLE_LOCAL_TAGS]' <<<"$ao" \
   && grep -qF 'uncovered: gemma4:31b-cc64k  (' <<<"$ao" \
   && ! grep -qF 'uncovered: gemma4:26b-cc512k' <<<"$ao"; then
    ok "--audit: installed-only id told apart from an uncovered one, naming the knob"
else bad "--audit: installed-only id told apart from an uncovered one, naming the knob (exit $arc): $ao"; fi
# installed-only ids alone: exit 0, no uncovered line, the summary names them, no 'has a table row' line.
mkdir -p "$T/io/p"
printf '%s\n' "{\"type\":\"assistant\",\"message\":{\"model\":\"hand-added-model\"},\"timestamp\":\"$recent\"}" > "$T/io/p/main.jsonl"
io=$(PRICE_TABLE_MANAGED_FILE="$amg" CLAUDE_PROJECTS_DIR="$T/io" "$PT" --audit 2>&1); iorc=$?
if [ "$iorc" = 0 ] && grep -qF 'installed only: hand-added-model  (' <<<"$io" \
   && grep -qF '[priced by the managed file, not by the table built now; add a table row]' <<<"$io" \
   && grep -qF 'audit: 1 model id(s) priced only by the managed file' <<<"$io" \
   && ! grep -qF 'uncovered:' <<<"$io" && ! grep -qF 'has a table row' <<<"$io"; then
    ok "--audit: installed-only ids alone exit 0"
else bad "--audit: installed-only ids alone exit 0 (exit $iorc): $io"; fi
# an unreadable managed file is noted on stderr and the audit goes on without it.
ua=$(PRICE_TABLE_MANAGED_FILE="$T/bad.json" CLAUDE_PROJECTS_DIR="$T/proj" "$PT" --audit 2>"$T/ua.err"); uarc=$?
if [ "$uarc" = 1 ] && grep -qF 'uncovered: brand-new-model' <<<"$ua" \
   && grep -qF 'is not valid JSON (audit goes on without it)' "$T/ua.err" && ! grep -q 'Traceback' "$T/ua.err"; then
    ok "--audit: unreadable managed file noted, audit goes on"
else bad "--audit: unreadable managed file noted, audit goes on (exit $uarc): $(cat "$T/ua.err") / $ua"; fi

# --sync: fixture OR models JSON. z-ai/glm-5.3-flash output drifts (9.99);
# ~openai/gpt-luna-latest cacheWrite drifts (0.125 -> 0.225); ~z-ai alias rows
# carry the live 0.0000000784 completion (no drift); :nitro absent from the
# feed and resolved via its bare alias; the z-ai rows publish no cache-write
# field (their cacheWrite is never checked).
models="$T/models.json"
python3 - "$models" <<'PY'
import json, sys
rows = [
    ("z-ai/glm-5.3-flash", "0.00000011", "0.00000999", "0.00000002", None),
    ("z-ai/glm-5.3", "0.0000000774", "0.000001554", "0.0000000765", None),
    ("~z-ai/glm-flash-latest", "0.00000011", "0.0000006", "0.00000002", None),
    ("~z-ai/glm-latest", "0.0000014", "0.0000044", "0.00000026", None),
    ("~anthropic/claude-fable-latest", "0.000008", "0.00004", "0.0000002", "0.00001"),
    ("~openai/gpt-sol-latest", "0.000002", "0.00001", "0.0000001", "0.0000025"),
    ("~openai/gpt-luna-latest", "0.0000001", "0.0000005", "0.00000001", "0.000000225"),
    ("~google/gemini-flash-latest", "0.0000015", "0.0000075", "0.000000075", None),
    ("google/gemini-3.1-flash-lite", "0.00000025", "0.0000015", "0.000000025", "0.0000000833333333333333"),
    # local family source: completion drifted 0.225 -> 0.3, the rest as the table
    ("google/gemma-4-26b-a4b-it", "0.000000075", "0.0000003", "0.0000000375", None),
]
out = []
for mid, prompt, completion, cr, cw in rows:
    p = {"prompt": prompt, "completion": completion, "input_cache_read": cr}
    if cw is not None:
        p["input_cache_write"] = cw
    out.append({"id": mid, "pricing": p})
json.dump({"data": out}, open(sys.argv[1], "w"))
PY
before=$(find "$T" -type f | sort)
sout=$(PRICE_TABLE_MODELS_URL="file://$models" "$PT" --sync 2>&1); rc=$?
if [ "$rc" = 0 ]; then ok "--sync: exit 0"; else bad "--sync: exit $rc: $sout"; fi
grep -q 'z-ai/glm-5.3-flash output: table 0.6 -> live 9.99' <<<"$sout" \
  && ok "--sync: prompt-rate drift reported with table vs live" || bad "--sync: output drift report wrong: $sout"
grep -q '~openai/gpt-luna-latest cacheWrite: table 0.125 -> live 0.225' <<<"$sout" \
  && ok "--sync: cacheWrite drift checked and reported" || bad "--sync: cacheWrite drift missing: $sout"
grep -q '11 row(s) checked' <<<"$sout" && ok "--sync: summary states rows checked (10 OR rows + the gemma4:26b family)" || bad "--sync: summary wrong: $(head -1 <<<"$sout")"
grep -qF '  gemma4:26b output: table 0.225 -> live 0.3' <<<"$sout" \
  && ok "--sync: local family checked against its OR source slug, drift reported under the family key" \
  || bad "--sync: gemma4:26b family drift missing: $sout"
grep -q ':nitro' <<<"$(grep 'not in the feed' <<<"$sout")" && bad "--sync: nitro not resolved via its bare alias: $sout" \
                                                           || ok "--sync: :nitro resolved via its bare alias (not in the missing list)"
grep -q 'z-ai/glm-5.3 cacheWrite' <<<"$sout" && bad "--sync: checked unpublished z-ai cacheWrite: $sout" \
                                             || ok "--sync: z-ai cacheWrite (unpublished) left table-specified"
if python3 - "$PT" "$models" <<'PY'
import json, sys, subprocess, os
pt, mx = sys.argv[1], sys.argv[2]
env = dict(os.environ, PRICE_TABLE_MODELS_URL="file://" + mx)
out = subprocess.run([pt, "--sync"], capture_output=True, text=True, env=env).stdout
c = json.loads(out[out.index("{"):])["modelPricing"]["overrides"]
assert abs(c["z-ai/glm-5.3-flash"]["output"] - 9.99) < 1e-9, "output drift not in candidate"
assert abs(c["~openai/gpt-luna-latest"]["cacheWrite"] - 0.225) < 1e-9, "cacheWrite drift not in candidate"
assert c["z-ai/glm-5.3-flash"]["cacheWrite"] == 0.11, "sync touched unpublished cacheWrite"
assert c["~z-ai/glm-flash-latest"]["output"] == 0.6, "non-drift row changed"
PY
then ok "--sync: updated candidate has the drifts, untouched rows and unpublished cacheWrite intact"
else bad "--sync: updated candidate wrong"; fi
[ "$before" = "$(find "$T" -type f | sort)" ] && ok "--sync: wrote nothing (no new or changed fixture files)" || bad "--sync: wrote something: $(diff <(echo "$before") <(find "$T" -type f | sort))"
# --sync: a model that publishes no cacheWrite drifts in its prompt rate. Its unpublished-cacheWrite note comes after
# the drift list and names the NEW prompt rate (the convention follows the candidate, not the old table row).
sdm="$T/models-drift-note.json"
printf '%s' '{"data":[{"id":"~google/gemini-flash-latest","pricing":{"prompt":"0.000002","completion":"0.0000075","input_cache_read":"0.000000075"}}]}' > "$sdm"
sdo=$(PRICE_TABLE_MODELS_URL="file://$sdm" "$PT" --sync 2>&1); sdrc=$?
sd_drift=$(grep -n '^  ~google/gemini-flash-latest input: table 1.5 -> live 2$' <<<"$sdo" | cut -d: -f1)
sd_note=$(grep -n '^sync: ~google/gemini-flash-latest cacheWrite: table 1.5, not published by the feed (convention: the prompt rate 2)$' <<<"$sdo" | cut -d: -f1)
[ "$sdrc" = 0 ] && [ -n "$sd_drift" ] && [ -n "$sd_note" ] && [ "$sd_note" -gt "$sd_drift" ] \
  && ok "--sync: an unpublished cacheWrite note follows the drift list and names the new prompt rate" \
  || bad "--sync: drift-then-note (rc $sdrc, drift line $sd_drift, note line $sd_note): $sdo"
# S6: dead URL -> clean one-line failure.
if PRICE_TABLE_MODELS_URL="file://$T/no-such-models.json" "$PT" --sync > "$T/out" 2>&1; then
    bad "--sync: dead URL did not fail"
elif grep -q 'Traceback' "$T/out" || ! grep -q '^price-table:' "$T/out"; then
    bad "--sync: dead URL not a clean one-line error: $(cat "$T/out")"
else
    ok "--sync: dead URL fails with a clean one-line error"
fi
# S2: empty feed -> no-rows-checked failure, not a false "no drift".
printf '{"data": []}' > "$T/empty.json"
if PRICE_TABLE_MODELS_URL="file://$T/empty.json" "$PT" --sync > "$T/out" 2>&1; then
    bad "--sync: empty feed did not fail"
elif ! grep -q 'no OR rows checked' "$T/out"; then
    bad "--sync: empty feed message wrong: $(cat "$T/out")"
else
    ok "--sync: empty feed reports no OR rows checked and exits nonzero"
fi

# --sync: a row whose feed entry publishes no input_cache_write and whose table
# cacheWrite is not the prompt rate is named; the rows on the convention are not.
# All feed rates are the table's, so nothing drifts.
nw="$T/nowrite.json"
python3 - "$nw" <<'PY'
import json, sys
rows = [
    ("google/gemini-3.1-flash-lite", "0.00000025", "0.0000015", "0.000000025"),
    ("~google/gemini-pro-latest", "0.000004", "0.00002", "0.0000002"),
    ("~google/gemini-flash-latest", "0.0000015", "0.0000075", "0.000000075"),
    ("google/gemini-4-carbon", "0.000004", "0.00002", "0.0000002"),
    ("google/gemini-4-hydrogen", "0.0000015", "0.0000075", "0.000000075"),
    ("google/gemini-4-neon", "0.000003", "0.000015", "0.00000015"),
]
json.dump({"data": [{"id": m, "pricing": {"prompt": p, "completion": c, "input_cache_read": r}}
                    for m, p, c, r in rows]}, open(sys.argv[1], "w"))
PY
nwo=$(PRICE_TABLE_MODELS_URL="file://$nw" "$PT" --sync 2>&1); nwrc=$?
if [ "$nwrc" = 0 ] \
   && grep -qxF 'sync: google/gemini-3.1-flash-lite cacheWrite: table 0.0833333, not published by the feed (convention: the prompt rate 0.25)' <<<"$nwo" \
   && [ "$(grep -c 'not published by the feed' <<<"$nwo")" = 1 ] \
   && grep -qF '; no drift' <<<"$nwo"; then
    ok "--sync: a cacheWrite the feed does not publish and that is not the prompt rate is named"
else bad "--sync: a cacheWrite the feed does not publish and that is not the prompt rate is named (rc $nwrc): $nwo"; fi

# --apply: merged tmpfile, the ! line with the tmpfile path, -D, no sudo run.
PATH_NOSUDO="$T/nosudo"
mkdir -p "$PATH_NOSUDO"
printf '#!/bin/bash\necho "SUDO-RAN $*" >> %s/sudo-ran\nexit 0\n' "$T" > "$PATH_NOSUDO/sudo"
chmod +x "$PATH_NOSUDO/sudo"
apout=$(PRICE_TABLE_MANAGED_FILE="$mg" PATH="$PATH_NOSUDO:$PATH" "$PT" --apply)
line=$(echo "$apout" | tail -1)
tmp=$(echo "$apout" | head -1)
if [ "$line" = "! sudo install -D -m 644 $tmp $mg" ]; then
    ok "--apply: the ! sudo install -D line printed with the tmpfile path and the merged-from managed path"
else
    bad "--apply: line shape wrong: $line"
fi
[ -f "$tmp" ] || bad "--apply: tmpfile missing"
if jq -e '.permissions == {"deny":["Bash(rm)"]} and (.modelPricing.overrides | length == 49)' "$tmp" >/dev/null 2>&1; then
    ok "--apply: existing managed file's foreign keys survive into the tmpfile"
else
    bad "--apply: tmpfile did not merge the existing managed content: $(cat "$tmp")"
fi
rm "$tmp"
apout2=$(PRICE_TABLE_MANAGED_FILE="$T/absent.json" PATH="$PATH_NOSUDO:$PATH" "$PT" --apply)
line2=$(echo "$apout2" | tail -1)
tmp2=$(echo "$apout2" | head -1)
if [ "$line2" = "! sudo install -D -m 644 $tmp2 $T/absent.json" ]; then
    ok "--apply: absent managed file -> bare candidate, ! line names that same path"
else
    bad "--apply: absent-file line shape wrong: $line2"
fi
if jq -e 'keys == ["modelPricing"] and (.modelPricing.overrides | length == 48)' "$tmp2" >/dev/null 2>&1; then
    ok "--apply: absent managed file -> bare candidate in tmpfile"
else
    bad "--apply: absent-file tmpfile wrong: $(cat "$tmp2")"
fi
rm "$tmp2"
# S1: --apply on a broken managed file fails loudly, before any tmpfile exists.
tmpcount=$(find "${TMPDIR:-/tmp}" -maxdepth 1 -name 'price-table-*.json' 2>/dev/null | wc -l)
if PRICE_TABLE_MANAGED_FILE="$T/bad.json" PATH="$PATH_NOSUDO:$PATH" "$PT" --apply > "$T/out" 2>&1; then
    bad "--apply: broken managed file did not fail"
elif grep -q 'Traceback' "$T/out" || ! grep -q '^price-table:' "$T/out"; then
    bad "--apply: broken managed file not a clean one-line error: $(cat "$T/out")"
elif [ "$(find "${TMPDIR:-/tmp}" -maxdepth 1 -name 'price-table-*.json' 2>/dev/null | wc -l)" != "$tmpcount" ]; then
    bad "--apply: failure leaked a tmpfile"
else
    ok "--apply: broken managed file fails loudly, no tmpfile leaked"
fi
[ -f "$T/sudo-ran" ] && bad "--apply: sudo stub was invoked" || ok "--apply: sudo never ran"
# --apply keeps an installed local tag the table lacks, names it on stderr with the
# PRICE_TABLE_LOCAL_TAGS hint, and keeps stdout at its two lines.
lmg="$T/local-managed.json"
printf '%s' '{"modelPricing":{"overrides":{"gemma4:26b-cc512k":{"input":0.1,"output":0.2,"cacheRead":0.01,"cacheWrite":0.1}}}}' > "$lmg"
lapp=$(PRICE_TABLE_MANAGED_FILE="$lmg" PATH="$PATH_NOSUDO:$PATH" "$PT" --apply 2> "$T/lapp.err")
ltmp=$(echo "$lapp" | head -1)
if [ "$(echo "$lapp" | wc -l)" = 2 ] \
   && [ "$(cat "$T/lapp.err")" = "$(printf '%s\n%s' 'price-table: kept 1 installed row(s) the table lacks: gemma4:26b-cc512k (--prune drops them)' 'price-table: local tag(s) gemma4:26b-cc512k: list them in PRICE_TABLE_LOCAL_TAGS to keep their rates in step with the table')" ] \
   && jq -e '.modelPricing.overrides["gemma4:26b-cc512k"].input == 0.1 and (.modelPricing.overrides | length == 49)' "$ltmp" >/dev/null 2>&1; then
    ok "--apply: kept local tag named with PRICE_TABLE_LOCAL_TAGS, stdout still two lines"
else bad "--apply: kept local tag named with PRICE_TABLE_LOCAL_TAGS, stdout still two lines: stdout=$lapp stderr=$(cat "$T/lapp.err")"; fi
rm -f "$ltmp"

# --audit: PRICE_TABLE_AUDIT_SKIP. dir:GLOB leaves out whole project folders, id:GLOB
# ignores ids; what was left out is named on the last stdout line.
sk="$T/skip"
mkdir -p "$sk/-tmp-x-scratchpad-y" "$sk/realproj"
printf '%s\n' "{\"type\":\"assistant\",\"message\":{\"model\":\"placeholder-a\"},\"timestamp\":\"$recent\"}" > "$sk/-tmp-x-scratchpad-y/main.jsonl"
printf '%s\n' \
  "{\"type\":\"assistant\",\"message\":{\"model\":\"placeholder-b\"},\"timestamp\":\"$recent\"}" \
  "{\"type\":\"assistant\",\"message\":{\"model\":\"real-uncovered\"},\"timestamp\":\"$recent\"}" \
  > "$sk/realproj/main.jsonl"
sko=$(CLAUDE_PROJECTS_DIR="$sk" PRICE_TABLE_AUDIT_SKIP="dir:-tmp-* id:placeholder-b" "$PT" --audit 2>&1); skrc=$?
wo=$(CLAUDE_PROJECTS_DIR="$sk" "$PT" --audit 2>&1); wrc=$?
if [ "$skrc" = 1 ] && grep -qF 'uncovered: real-uncovered  (' <<<"$sko" \
   && ! grep -qF 'placeholder-a' <<<"$sko" && ! grep -qF 'uncovered: placeholder-b' <<<"$sko" \
   && [ "$(tail -n 1 <<<"$sko")" = 'audit: PRICE_TABLE_AUDIT_SKIP left out 1 project dir(s) and 1 model id(s): placeholder-b' ] \
   && [ "$wrc" = 1 ] && grep -qF 'uncovered: placeholder-a  (' <<<"$wo" \
   && grep -qF 'uncovered: placeholder-b  (' <<<"$wo" && grep -qF 'uncovered: real-uncovered  (' <<<"$wo" \
   && ! grep -qF 'PRICE_TABLE_AUDIT_SKIP' <<<"$wo"; then
    ok "--audit: PRICE_TABLE_AUDIT_SKIP leaves out a scratch dir and a placeholder id, a real uncovered id still counts"
else bad "--audit: PRICE_TABLE_AUDIT_SKIP leaves out a scratch dir and a placeholder id (rc $skrc): $sko / $wo"; fi
s2=$(CLAUDE_PROJECTS_DIR="$sk" PRICE_TABLE_AUDIT_SKIP="dir:-tmp-* id:placeholder-b id:real-uncovered" "$PT" --audit 2>&1); s2rc=$?
if [ "$s2rc" = 0 ] && grep -qxF 'audit: every model id in the last 30d of transcripts has a table row' <<<"$s2" \
   && [ "$(tail -n 1 <<<"$s2")" = 'audit: PRICE_TABLE_AUDIT_SKIP left out 1 project dir(s) and 2 model id(s): placeholder-b, real-uncovered' ]; then
    ok "--audit: only skipped ids left exits 0 and still names them"
else bad "--audit: only skipped ids left exits 0 and still names them (rc $s2rc): $s2"; fi
be=$(CLAUDE_PROJECTS_DIR="$sk" PRICE_TABLE_AUDIT_SKIP="dir:-tmp-* bogus-entry id:" "$PT" --audit 2>"$T/be.err"); berc=$?
if [ "$berc" = 1 ] \
   && [ "$(cat "$T/be.err")" = "$(printf '%s\n%s' 'price-table: PRICE_TABLE_AUDIT_SKIP: bogus-entry is neither dir:GLOB nor id:GLOB; ignored' 'price-table: PRICE_TABLE_AUDIT_SKIP: id: is neither dir:GLOB nor id:GLOB; ignored')" ] \
   && grep -qF 'uncovered: real-uncovered  (' <<<"$be" && ! grep -qF 'placeholder-a' <<<"$be" \
   && [ "$(tail -n 1 <<<"$be")" = 'audit: PRICE_TABLE_AUDIT_SKIP left out 1 project dir(s) and 0 model id(s)' ]; then
    ok "--audit: a bad PRICE_TABLE_AUDIT_SKIP entry is named and ignored"
else bad "--audit: a bad PRICE_TABLE_AUDIT_SKIP entry is named and ignored (rc $berc): $(cat "$T/be.err") / $be"; fi

# --audit: invalid PRICE_TABLE_LOCAL_TAGS are one stdout line, before the skip
# line, in both outcomes; a repeated tag is listed once.
bt="bogus:1b-x gemma4:31b-x bogus:1b-x"
want_tags='audit: PRICE_TABLE_LOCAL_TAGS has 2 invalid tag(s), matching no local family row: bogus:1b-x, gemma4:31b-x'
bu=$(PRICE_TABLE_LOCAL_TAGS="$bt" CLAUDE_PROJECTS_DIR="$sk" PRICE_TABLE_AUDIT_SKIP="dir:-tmp-* id:placeholder-b" "$PT" --audit 2>/dev/null); burc=$?
bc=$(PRICE_TABLE_LOCAL_TAGS="$bt" CLAUDE_PROJECTS_DIR="$sk" PRICE_TABLE_AUDIT_SKIP="dir:-tmp-* id:placeholder-b id:real-uncovered" "$PT" --audit 2>/dev/null); bcrc=$?
if [ "$burc" = 1 ] && [ "$bcrc" = 0 ] \
   && grep -qF 'uncovered: real-uncovered  (' <<<"$bu" \
   && [ "$(tail -n 2 <<<"$bu")" = "$(printf '%s\n%s' "$want_tags" 'audit: PRICE_TABLE_AUDIT_SKIP left out 1 project dir(s) and 1 model id(s): placeholder-b')" ] \
   && [ "$(tail -n 2 <<<"$bc")" = "$(printf '%s\n%s' "$want_tags" 'audit: PRICE_TABLE_AUDIT_SKIP left out 1 project dir(s) and 2 model id(s): placeholder-b, real-uncovered')" ] \
   && [ "$(grep -c 'invalid tag(s)' <<<"$bu")" = 1 ] && [ "$(grep -c 'invalid tag(s)' <<<"$bc")" = 1 ]; then
    ok "--audit: invalid local tags listed on stdout, before the skip line"
else bad "--audit: invalid local tags listed on stdout, before the skip line (rc $burc/$bcrc): $bu / $bc"; fi
gt=$(PRICE_TABLE_LOCAL_TAGS="gemma4:26b-cc128k" CLAUDE_PROJECTS_DIR="$sk" "$PT" --audit 2>&1)
if grep -qF 'uncovered: real-uncovered  (' <<<"$gt" && ! grep -qF 'invalid tag(s)' <<<"$gt"; then
    ok "--audit: no invalid-tag line when every local tag is valid"
else bad "--audit: no invalid-tag line when every local tag is valid: $gt"; fi

# --audit: the process pool (PRICE_TABLE_POOL_MIN_BYTES=0) gives the inline report.
# brand-new-model sits in two files, so the pool must keep the file order.
pin=$(CLAUDE_PROJECTS_DIR="$T" "$PT" --audit 2>"$T/pin.err"; echo "rc=$?")
ppo=$(PRICE_TABLE_POOL_MIN_BYTES=0 CLAUDE_PROJECTS_DIR="$T" "$PT" --audit 2>"$T/ppo.err"; echo "rc=$?")
if [ -n "$pin" ] && [ "$pin" = "$ppo" ] && [ ! -s "$T/ppo.err" ] && grep -qF 'uncovered: brand-new-model  (' <<<"$pin"; then
    ok "--audit: the process pool gives the same report as the inline scan"
else bad "--audit: the process pool gives the same report as the inline scan: inline <<$pin>> pool <<$ppo>> stderr $(cat "$T/ppo.err")"; fi

# --audit: scan traps. Quoted (user line), tool-input and escaped-text ids are not
# reported; an id whose first line is outside the window and whose second is inside
# is; an id on an unterminated last line is.
mkdir -p "$T/traps/p"
printf '%s\n' \
  "{\"type\":\"user\",\"message\":{\"model\":\"quoted-user-model\"},\"timestamp\":\"$recent\"}" \
  '{"type":"assistant","message":{"model":"claude-haiku-5-5","content":[{"type":"text","text":"say \"model\":\"escaped-text-model\" now"}]}}' \
  "{\"type\":\"assistant\",\"message\":{\"model\":\"claude-haiku-5-5\",\"content\":[{\"type\":\"tool_use\",\"input\":{\"model\":\"tool-input-model\"}}]},\"timestamp\":\"$recent\"}" \
  "{\"type\":\"assistant\",\"message\":{\"model\":\"window-model\"},\"timestamp\":\"$old\"}" \
  "{\"type\":\"assistant\",\"message\":{\"model\":\"window-model\"},\"timestamp\":\"$recent\"}" \
  > "$T/traps/p/main.jsonl"
printf '%s' "{\"type\":\"assistant\",\"message\":{\"model\":\"unterminated-model\"},\"timestamp\":\"$recent\"}" >> "$T/traps/p/main.jsonl"
tro=$(CLAUDE_PROJECTS_DIR="$T/traps" "$PT" --audit 2>&1); trc=$?
if [ "$trc" = 1 ] && grep -qF 'uncovered: window-model  (' <<<"$tro" \
   && grep -qF 'uncovered: unterminated-model  (' <<<"$tro" \
   && [ "$(grep -c '^uncovered:' <<<"$tro")" = 2 ] \
   && ! grep -qF 'quoted-user-model' <<<"$tro" && ! grep -qF 'escaped-text-model' <<<"$tro" \
   && ! grep -qF 'tool-input-model' <<<"$tro"; then
    ok "--audit: only a real assistant model inside the window counts (quoted, tool-input and old lines do not)"
else bad "--audit: only a real assistant model inside the window counts (rc $trc): $tro"; fi

# --merge: a non-object overrides is named as modelPricing.overrides.
printf '%s' '{"modelPricing":{"overrides":["x"]}}' > "$T/ovr.json"
if PRICE_TABLE_MANAGED_FILE="$T/ovr.json" "$PT" --merge > "$T/ovr.out" 2> "$T/ovr.err" \
   && [ "$(cat "$T/ovr.err")" = "price-table: installed modelPricing.overrides is not usable (list); replaced" ] \
   && jq -e '.modelPricing.overrides | length == 48' "$T/ovr.out" >/dev/null; then
    ok "--merge: a non-object overrides is named as modelPricing.overrides"
else bad "--merge: a non-object overrides is named as modelPricing.overrides: $(cat "$T/ovr.err")"; fi

# --merge: a kept row that is not an object of four numbers is kept and named.
printf '%s' '{"modelPricing":{"overrides":{"ok-kept":{"input":1,"output":2,"cacheRead":1,"cacheWrite":1},"odd-row":5,"short-row":{"input":1,"output":2,"cacheRead":1},"bool-row":{"input":true,"output":1,"cacheRead":1,"cacheWrite":1}}}}' > "$T/shape.json"
if PRICE_TABLE_MANAGED_FILE="$T/shape.json" "$PT" --merge > "$T/shape.out" 2> "$T/shape.err" \
   && grep -qxF 'price-table: kept row(s) with an unusable shape: bool-row, odd-row, short-row (fix or --prune)' "$T/shape.err" \
   && jq -e '.modelPricing.overrides["ok-kept"].input == 1 and .modelPricing.overrides["odd-row"] == 5 and (.modelPricing.overrides | length == 52)' "$T/shape.out" >/dev/null; then
    ok "--merge: a kept row with an unusable shape is named"
else bad "--merge: a kept row with an unusable shape is named: $(cat "$T/shape.err")"; fi

# --apply --prune: the installed row the table lacks is dropped from the tmpfile.
ap=$(PRICE_TABLE_MANAGED_FILE="$mg" PATH="$PATH_NOSUDO:$PATH" "$PT" --apply --prune 2> "$T/apr.err"); aptmp=$(echo "$ap" | head -1)
if [ "$(echo "$ap" | wc -l)" = 2 ] && [ "$(cat "$T/apr.err")" = "price-table: dropped 1 installed row(s) the table lacks: stale" ] \
   && jq -e '.permissions == {"deny":["Bash(rm)"]} and (.modelPricing.overrides | (has("stale") | not) and length == 48)' "$aptmp" >/dev/null 2>&1; then
    ok "--apply --prune: installed row dropped from the tmpfile"
else bad "--apply --prune: installed row dropped from the tmpfile: $ap / $(cat "$T/apr.err")"; fi
rm -f "$aptmp"

# --audit: an installed-only claude id matched through the dotted and dated rules.
nv="$T/nova"
mkdir -p "$nv/p"
printf '%s\n' "{\"type\":\"assistant\",\"message\":{\"model\":\"anthropic/claude-nova-9.9-20260101\"},\"timestamp\":\"$recent\"}" > "$nv/p/main.jsonl"
printf '%s' '{"modelPricing":{"overrides":{"claude-nova-9-9":{"input":1,"output":2,"cacheRead":0.1,"cacheWrite":1}}}}' > "$T/nova.json"
nvo=$(PRICE_TABLE_MANAGED_FILE="$T/nova.json" CLAUDE_PROJECTS_DIR="$nv" "$PT" --audit 2>&1); nvrc=$?
if [ "$nvrc" = 0 ] && grep -qF 'installed only: anthropic/claude-nova-9.9-20260101  (' <<<"$nvo" && ! grep -qF 'uncovered:' <<<"$nvo"; then
    ok "--audit: installed-only claude id matched through the dotted and dated rules"
else bad "--audit: installed-only claude id matched through the dotted and dated rules (rc $nvrc): $nvo"; fi

# Scan fallbacks and the scan block: the script is loaded as a module (no new env seam)
# and the pool, the block size and the scan's own functions are patched in place.
pyo=$(python3 -I -B - "$PT" "$T" 2>"$T/py.err" <<'PY'
import concurrent.futures, contextlib, datetime, importlib.machinery, importlib.util, io, os, pathlib, sys
from concurrent.futures.process import BrokenProcessPool

PT, T = sys.argv[1], sys.argv[2]
loader = importlib.machinery.SourceFileLoader("price_table_probe", PT)
spec = importlib.util.spec_from_loader("price_table_probe", loader)
pt = importlib.util.module_from_spec(spec)
sys.modules[spec.name] = pt  # a pool worker pickles scan_all's functions by module name
loader.exec_module(pt)

since = datetime.datetime.now(datetime.timezone.utc) - datetime.timedelta(days=30)
files = pt.project_files(pathlib.Path(T), [])[0]
rows = []


def scan_with(min_bytes):
    os.environ["PRICE_TABLE_POOL_MIN_BYTES"] = str(min_bytes)
    return pt.scan_all(files, since)


class NoPool:
    calls = 0

    def __init__(self, *args, **kwargs):
        NoPool.calls += 1
        raise OSError("no pool here")


class BrokenPool:
    calls = 0

    def __init__(self, *args, **kwargs):
        BrokenPool.calls += 1

    def __enter__(self):
        return self

    def __exit__(self, *exc):
        return False

    def map(self, *args, **kwargs):
        raise BrokenProcessPool("a worker died")


inline = scan_with(10 ** 12)


def with_cpus(n):
    """Patch the CPU count the worker count reads, so a one-CPU machine still attempts a pool."""
    saved = os.cpu_count, getattr(os, "process_cpu_count", None)
    os.cpu_count = lambda: n
    if saved[1] is not None:
        os.process_cpu_count = lambda: n
    return saved


def restore_cpus(saved):
    os.cpu_count = saved[0]
    if saved[1] is not None:
        os.process_cpu_count = saved[1]


# Which rows really fork: the two fake-pool rows below replace ProcessPoolExecutor and never fork;
# the ValueError row forks a real pool (CPU count faked to 4); the bash row above forks only where
# the machine has more than one CPU.
def pool_case(cls):
    real = concurrent.futures.ProcessPoolExecutor
    cpus = with_cpus(4)
    concurrent.futures.ProcessPoolExecutor = cls
    try:
        got = scan_with(0)
    finally:
        concurrent.futures.ProcessPoolExecutor = real
        restore_cpus(cpus)
    if cls.calls == 0:
        raise AssertionError("the pool was never attempted")
    if got != inline:
        raise AssertionError(f"pool result {got} differs from inline {inline}")


IN_PROCESS = []


def failing_scan(path, since_):
    # Module level so a pool can pickle it by name. Only the parent's own calls land in IN_PROCESS;
    # a worker's call appends to its own copy.
    IN_PROCESS.append(path)
    raise ValueError("line is not JSON in a worker")


def value_error_case():
    in_process = IN_PROCESS
    real_scan = pt.scan_file
    pt.scan_file = failing_scan
    cpus = with_cpus(4)
    try:
        scan_with(0)
    except ValueError as exc:
        if "not JSON" not in str(exc):
            raise
    else:
        raise AssertionError("the worker's ValueError never reached the caller")
    finally:
        pt.scan_file = real_scan
        restore_cpus(cpus)
    if in_process:
        raise AssertionError(f"scan_file ran in-process {len(in_process)} time(s) after the worker's ValueError")


def block_case():
    trap = os.path.join(T, "traps", "p", "main.jsonl")
    normal = pt.scan_file(trap, since)
    saved = pt.SCAN_BLOCK
    pt.SCAN_BLOCK = 7
    try:
        small = pt.scan_file(trap, since)
    finally:
        pt.SCAN_BLOCK = saved
    if not normal or small != normal:
        raise AssertionError(f"normal block {normal} differs from 7-byte block {small}")


class CountingKey:
    """MODEL_KEY with its findall and finditer calls counted."""

    def __init__(self, real):
        self.real, self.calls = real, 0

    def findall(self, *args):
        self.calls += 1
        return self.real.findall(*args)

    def finditer(self, *args):
        self.calls += 1
        return self.real.finditer(*args)


def one_pass_case():
    trap = os.path.join(T, "traps", "p", "main.jsonl")
    normal = pt.scan_file(trap, since)
    real = pt.MODEL_KEY
    pt.MODEL_KEY = counting = CountingKey(real)
    try:
        counted = pt.scan_file(trap, since)
    finally:
        pt.MODEL_KEY = real
    if counting.calls != 1:
        raise AssertionError(f"{counting.calls} regex passes over one block")
    if not normal or counted != normal:
        raise AssertionError(f"counted scan {counted} differs from {normal}")


class SecondReadFails:
    """A binary file whose second read() raises."""

    def __init__(self, path, mode):
        self.fh, self.reads = open(path, mode), 0

    def __enter__(self):
        return self

    def __exit__(self, *exc):
        self.fh.close()
        return False

    def read(self, size):
        self.reads += 1
        if self.reads == 2:
            raise OSError("disk gone")
        return self.fh.read(size)

    def readline(self):
        return self.fh.readline()


def scan_stderr(path, opener=None):
    """scan_file() with the module's open patched: (ids, stderr text)."""
    err = io.StringIO()
    if opener is not None:
        pt.open = opener
    try:
        with contextlib.redirect_stderr(err):
            got = pt.scan_file(path, since)
    finally:
        if opener is not None:
            del pt.open
    return got, err.getvalue()


def part_way_case():
    path = os.path.join(T, "partway.jsonl")
    line = '{"type":"assistant","message":{"model":"%s"}}\n'
    with open(path, "w") as fh:
        fh.write(line % "first-block-model" + line % "second-block-model")
    saved = pt.SCAN_BLOCK
    pt.SCAN_BLOCK = 8  # read(8) then readline(): each block is one line
    try:
        got, err = scan_stderr(path, SecondReadFails)
    finally:
        pt.SCAN_BLOCK = saved
    want = f"price-table: {path}: read failed part-way (disk gone); the rest of the file is not checked\n"
    if got != ["first-block-model"] or err != want:
        raise AssertionError(f"ids {got}, stderr {err!r}")


class FirstReadFails(SecondReadFails):
    """A binary file whose first read() raises."""

    def read(self, size):
        self.reads += 1
        if self.reads == 1:
            raise OSError("disk gone")
        return self.fh.read(size)


def first_read_case():
    path = os.path.join(T, "firstread.jsonl")
    with open(path, "w") as fh:
        fh.write('{"type":"assistant","message":{"model":"first-block-model"}}\n')
    got, err = scan_stderr(path, FirstReadFails)
    want = f"price-table: {path}: read failed (disk gone); not checked\n"
    if got != [] or err != want:
        raise AssertionError(f"ids {got}, stderr {err!r}")


def cannot_open_case():
    path = os.path.join(T, "no-such-transcript.jsonl")

    def refuse(*args):
        raise PermissionError("not allowed")

    got, err = scan_stderr(path, refuse)
    if got != [] or err != f"price-table: {path}: cannot open (not allowed); not checked\n":
        raise AssertionError(f"refused open: ids {got}, stderr {err!r}")
    got, err = scan_stderr(path)
    if got != [] or err != "":
        raise AssertionError(f"vanished file: ids {got}, stderr {err!r}")


def row(name, fn):
    try:
        fn()
        rows.append(("OK", name, ""))
    except Exception as exc:
        rows.append(("BAD", name, f"{type(exc).__name__}: {exc}".replace("\t", " ").replace("\n", " ")))


row("--audit scan: a pool that cannot be made gives the inline result", lambda: pool_case(NoPool))
row("--audit scan: a broken pool gives the inline result", lambda: pool_case(BrokenPool))
row("--audit scan: a ValueError from scan_file in a worker propagates without an in-process rescan", value_error_case)
row("--audit scan: a small scan block gives the same ids as the normal block", block_case)
row("--audit scan: one regex pass per block", one_pass_case)
row("--audit scan: a read that fails part-way is named on stderr and keeps the ids found before it", part_way_case)
row("--audit scan: a read that fails on the first block is named as not checked", first_read_case)
row("--audit scan: a file that cannot be opened is named, a vanished one is not", cannot_open_case)
for verdict, name, detail in rows:
    print(f"{verdict}\t{name}\t{detail}")
PY
); pyrc=$?
while IFS=$'\t' read -r verdict name detail; do
    if [ "$verdict" = OK ]; then ok "$name"; else bad "$name: $detail"; fi
done <<<"$pyo"
[ "$pyrc" = 0 ] || bad "scan fallback rows: the python harness exited $pyrc: $(cat "$T/py.err")"

# --audit: an id: skip on an id only the managed file prices leaves it out of the installed-only list and names it last.
nvs=$(PRICE_TABLE_AUDIT_SKIP="id:anthropic/claude-nova-*" PRICE_TABLE_MANAGED_FILE="$T/nova.json" CLAUDE_PROJECTS_DIR="$nv" "$PT" --audit 2>"$T/nvs.err"); nvsrc=$?
if [ "$nvsrc" = 0 ] && ! grep -qF 'installed only:' <<<"$nvs" && [ ! -s "$T/nvs.err" ] \
   && [ "$(tail -n 1 <<<"$nvs")" = 'audit: PRICE_TABLE_AUDIT_SKIP left out 0 project dir(s) and 1 model id(s): anthropic/claude-nova-9.9-20260101' ]; then
    ok "--audit: an id: skip on an installed-only id leaves it out of the installed-only list and names it last"
else bad "--audit: an id: skip on an installed-only id leaves it out of the installed-only list and names it last (rc $nvsrc): $nvs / $(cat "$T/nvs.err")"; fi

# --audit: a managed file whose top level is not an object is noted without the "fix it first" half.
printf '%s' '[1,2]' > "$T/list.json"
PRICE_TABLE_MANAGED_FILE="$T/list.json" CLAUDE_PROJECTS_DIR="$T/traps" "$PT" --audit >/dev/null 2>"$T/lso.err"
if grep -qxF "price-table: managed file $T/list.json is not a JSON object (top level list) (audit goes on without it)" "$T/lso.err" && ! grep -qF 'fix it first' "$T/lso.err"; then
    ok "--audit: an unusable managed file is noted with its reason, without the fix-it half"
else bad "--audit: an unusable managed file is noted with its reason, without the fix-it half: $(cat "$T/lso.err")"; fi

if [ "$fail" = 0 ]; then echo "price-table.probe: PASS"; else echo "price-table.probe: FAIL"; exit 1; fi