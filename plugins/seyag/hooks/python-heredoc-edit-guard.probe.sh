#!/bin/bash
# Fixture check for python-heredoc-edit-guard.sh — run after ANY edit to the
# hook. The hook reads no repo state — it decides purely from the command
# text and (for the written-then-run halves) from temp script files it is
# pointed at — so the probe needs only the JSON payload shape the PreToolUse
# hook receives on stdin, plus a mktemp fixture dir for those files.
#
# Usage: hooks/python-heredoc-edit-guard.probe.sh   (from anywhere)

set -uo pipefail
# Hooks run here directly, not via run.sh: keep bytecode out of hooks/lib.
export PYTHONDONTWRITEBYTECODE=1

SCRIPT_DIR=$(CDPATH='' cd -- "$(dirname "${BASH_SOURCE[0]}")" && pwd)
HOOK="$SCRIPT_DIR/python-heredoc-edit-guard.sh"

FAILURES=0

# Fixture dirs for the two-step (written-then-run) cases, removed on exit.
PROBE_TMP=$(mktemp -d)
# A second fixture dir OUTSIDE /tmp: the Half B scope pin says scripts there
# are not detected, and this probe must prove it. Not under TMPDIR either, so
# the expanded-TMPDIR prefix cannot accidentally match.
NOTMP_DIR=$(mktemp -d "$HOME/t275-probe-notmp-XXXXXX")
trap 'rm -rf "$PROBE_TMP" "$NOTMP_DIR"' EXIT

# run <expected-exit> <label> <tool_name> <command>
run() {
  local expected="$1" label="$2" tool="$3" cmd="$4"
  printf '%s' "$cmd" | jq -Rsc --arg t "$tool" '{tool_name:$t,tool_input:{command:.}}' \
    | timeout "${RUN_TIMEOUT:-20}" "$HOOK" >/dev/null 2>&1
  local actual=$?
  if [ "$actual" -eq "$expected" ]; then
    printf 'PASS  (exit %d)  %s\n' "$actual" "$label"
  else
    printf 'FAIL  (exit %d, expected %d)  %s\n' "$actual" "$expected" "$label"
    FAILURES=$((FAILURES + 1))
  fi
}

# --- case 1: python heredoc that edits a file (read, replace, write) → blocks -
CMD1=$(cat <<'CMDEOF'
python3 - <<'EOF'
p = "x.txt"
s = open(p).read()
open(p,'w').write(s.replace("a", "b"))
EOF
CMDEOF
)
run 2 "python heredoc editing a file" "Bash" "$CMD1"

# --- case 1a: writing a NEW file with no read of it → passes -----------------
CMD1A=$(cat <<'CMDEOF'
python3 - <<'EOF'
p = "x.txt"
s = "hello"
open(p,'w').write(s)
EOF
CMDEOF
)
run 0 "python heredoc writing a file it never reads" "Bash" "$CMD1A"

# --- case 1b: reads one file, writes a DIFFERENT derived output → passes -----
# The generation shape seen in real transcripts: input JSON/CSV/source in,
# a /tmp dump or staged copy out.
CMD1B=$(cat <<'CMDEOF'
python3 - "$f" <<'EOF'
import sys
f=sys.argv[1]; t=open(f).read()
t2=t.replace("fee: 1", "fee: 2")
open('/tmp/dec_new.md','w').write(t2); print("staged")
EOF
CMDEOF
)
run 0 "read one file, write a different one" "Bash" "$CMD1B"

# --- case 1c: the sub(p, old, new) helper edit → blocks ----------------------
CMD1C=$(cat <<'CMDEOF'
cd ~/Documents/notes && python3 - <<'EOF'
def sub(p, old, new):
    s = open(p).read(); assert s.count(old) == 1, (p, old[:60]); open(p, 'w').write(s.replace(old, new))
sub('QUICK_REFERENCE.md', 'a', 'b')
EOF
CMDEOF
)
run 2 "sub(p, old, new) helper edit" "Bash" "$CMD1C"

# --- case 1d: Path variable, read_text then write_text → blocks --------------
CMD1D=$(cat <<'CMDEOF'
python3 - <<'EOF'
from pathlib import Path
f=Path("src/extract.py"); t=f.read_text()
t=t.replace("a","b",1); f.write_text(t)
EOF
CMDEOF
)
run 2 "Path var read_text + write_text" "Bash" "$CMD1D"

# --- case 1e: argv target, with-open read then with-open write → blocks ------
CMD1E=$(cat <<'CMDEOF'
python3 - "$F" <<'EOF'
import sys
p = sys.argv[1]
with open(p, encoding='utf-8') as fh:
    s = fh.read()
with open(p, 'w', encoding='utf-8') as fh:
    fh.write(s + "x")
EOF
CMDEOF
)
run 2 "with-open read then write of an argv path" "Bash" "$CMD1E"

# --- case 1f: a heredoc piped to cat that merely MENTIONS open(...) → passes -
# A PR body quoting code: checks 1 and 2 can match on prose, check 3 finds no
# read of the same target.
CMD1F=$(cat <<'CMDEOF'
gh pr edit 1 --body "$(cat <<'EOF'
Replaces the python3 - <<EOF rewrite that did open(out,'w').write(body).
EOF
)"
CMDEOF
)
run 0 "prose mention of an inline write passes" "Bash" "$CMD1F"

# --- case 2: python heredoc, read-only → passes -------------------------------
CMD2=$(cat <<'CMDEOF'
python3 - <<'EOF'
p = "x.txt"
print(open(p).read())
EOF
CMDEOF
)
run 0 "python heredoc read-only" "Bash" "$CMD2"

# --- case 3: node -e editing a file → blocks; writing a new one passes -------
run 2 "node -e readFileSync + writeFileSync edit" "Bash" \
  "node -e \"const fs=require('fs'); fs.writeFileSync('x', fs.readFileSync('x','utf8').replace('a','b'))\""
run 0 "node -e writeFileSync of a new file" "Bash" "node -e \"require('fs').writeFileSync('x','y')\""

# --- case 4: bypass env var → passes despite write shape ----------------------
CMD4=$(cat <<'CMDEOF'
SYG_ALLOW_HEREDOC_EDIT=1 python3 - <<'EOF'
s = open("x.txt").read()
open("x.txt",'w').write(s + "hello")
EOF
CMDEOF
)
run 0 "SYG_ALLOW_HEREDOC_EDIT=1 bypasses" "Bash" "$CMD4"

# --- case 4a: legacy TZUROT_ALLOW_HEREDOC_EDIT=1 still bypasses (transition) --
run 0 "legacy TZUROT_ALLOW_HEREDOC_EDIT=1 bypasses" "Bash" "${CMD4/SYG_/TZUROT_}"

# --- case 4b: quote-adjacent mention of the bypass literal does NOT bypass -----
# The anchor requires statement position before the name (start, whitespace,
# `;`, `&`, `|`; optional `export `) and whitespace/`;`/`&`/`|`/end after
# `=1`, so a bare-name mention hugged by quotes or punctuation cannot
# bypass. (A prose mention with spaces on both sides still would, as would a
# string quoting the full `export VAR=1;` statement — closing those needs a
# stricter statement-prefix grammar that false-blocks other deliberate
# bypass prefixes; the anchor narrows, not perfects.)
CMD4B=$(cat <<'CMDEOF'
python3 - <<'EOF'
s = open("x.txt").read()
open("x.txt",'w').write(s + "prefix with 'SYG_ALLOW_HEREDOC_EDIT=1'.")
EOF
CMDEOF
)
run 2 "quote-adjacent bypass literal still blocks" "Bash" "$CMD4B"

# --- case 4c-4f: bypass statement forms (TASK-330) — `VAR=1;` and
# `export VAR=1;` before the command, SYG and legacy TZUROT spellings ------
CMD4C=$(cat <<'CMDEOF'
SYG_ALLOW_HEREDOC_EDIT=1; python3 - <<'EOF'
s = open("x.txt").read()
open("x.txt",'w').write(s + "hello")
EOF
CMDEOF
)
run 0 "SYG_ALLOW_HEREDOC_EDIT=1; statement bypasses" "Bash" "$CMD4C"

CMD4D=$(cat <<'CMDEOF'
export SYG_ALLOW_HEREDOC_EDIT=1; cd /tmp && python3 - <<'EOF'
s = open("x.txt").read()
open("x.txt",'w').write(s + "hello")
EOF
CMDEOF
)
run 0 "export SYG_ALLOW_HEREDOC_EDIT=1; statement bypasses a compound" "Bash" "$CMD4D"

CMD4E=$(cat <<'CMDEOF'
TZUROT_ALLOW_HEREDOC_EDIT=1; python3 - <<'EOF'
s = open("x.txt").read()
open("x.txt",'w').write(s + "hello")
EOF
CMDEOF
)
run 0 "legacy TZUROT_ALLOW_HEREDOC_EDIT=1; statement bypasses" "Bash" "$CMD4E"

CMD4F=$(cat <<'CMDEOF'
export TZUROT_ALLOW_HEREDOC_EDIT=1; python3 - <<'EOF'
s = open("x.txt").read()
open("x.txt",'w').write(s + "hello")
EOF
CMDEOF
)
run 0 "legacy export TZUROT_ALLOW_HEREDOC_EDIT=1; statement bypasses" "Bash" "$CMD4F"

# --- case 4g: the bare statement literal quoted mid-string does NOT bypass ---
# The name is preceded by `"` (not in the anchor class), so the block must
# hold. Residual (flat-string matching, the same class as whitespace-hugged
# prose): a string quoting the full `export SYG_ALLOW_HEREDOC_EDIT=1;`
# statement still bypasses — the space after `export ` anchors the name.
CMD4G=$(cat <<'CMDEOF'
python3 - <<'EOF'
s = open("x.txt").read()
open("x.txt",'w').write(s + "\"SYG_ALLOW_HEREDOC_EDIT=1;\"")
EOF
CMDEOF
)
run 2 "quoted statement form mid-string still blocks" "Bash" "$CMD4G"

# --- case 4h: a different value (=10, =1x) is not a bypass -------------------
CMD4H1=$(cat <<'CMDEOF'
SYG_ALLOW_HEREDOC_EDIT=10; python3 - <<'EOF'
s = open("x.txt").read()
open("x.txt",'w').write(s + "hello")
EOF
CMDEOF
)
run 2 "SYG_ALLOW_HEREDOC_EDIT=10; statement does not bypass" "Bash" "$CMD4H1"

CMD4H2=$(cat <<'CMDEOF'
SYG_ALLOW_HEREDOC_EDIT=1x; python3 - <<'EOF'
s = open("x.txt").read()
open("x.txt",'w').write(s + "hello")
EOF
CMDEOF
)
run 2 "SYG_ALLOW_HEREDOC_EDIT=1x; statement does not bypass" "Bash" "$CMD4H2"

# --- case 4i: the trailing anchor covers && and | after =1 -------------------
# The bypass var matches as a text token, not as a working env assignment
# (`VAR=1 | cmd` sets nothing for the child).
CMD4I1=$(cat <<'CMDEOF'
SYG_ALLOW_HEREDOC_EDIT=1 && python3 - <<'EOF'
s = open("x.txt").read()
open("x.txt",'w').write(s + "hello")
EOF
CMDEOF
)
run 0 "SYG_ALLOW_HEREDOC_EDIT=1 && statement bypasses" "Bash" "$CMD4I1"

CMD4I2=$(cat <<'CMDEOF'
SYG_ALLOW_HEREDOC_EDIT=1 | python3 - <<'EOF'
s = open("x.txt").read()
open("x.txt",'w').write(s + "hello")
EOF
CMDEOF
)
run 0 "SYG_ALLOW_HEREDOC_EDIT=1 | statement bypasses" "Bash" "$CMD4I2"

CMD4I3=$(cat <<'CMDEOF'
SYG_ALLOW_HEREDOC_EDIT=1&& python3 - <<'EOF'
s = open("x.txt").read()
open("x.txt",'w').write(s + "hello")
EOF
CMDEOF
)
run 0 "SYG_ALLOW_HEREDOC_EDIT=1&& unspaced bypasses" "Bash" "$CMD4I3"

CMD4I4=$(cat <<'CMDEOF'
SYG_ALLOW_HEREDOC_EDIT=1| python3 - <<'EOF'
s = open("x.txt").read()
open("x.txt",'w').write(s + "hello")
EOF
CMDEOF
)
run 0 "SYG_ALLOW_HEREDOC_EDIT=1| unspaced bypasses" "Bash" "$CMD4I4"

CMD4I5='python3 -c '"'"'open("x.txt","w").write(open("x.txt").read())'"'"'; SYG_ALLOW_HEREDOC_EDIT=1'
run 0 "command ending in SYG_ALLOW_HEREDOC_EDIT=1 bypasses" "Bash" "$CMD4I5"

# --- case 4j: pins the documented residual — a string quoting the full
# export statement BYPASSES (rc 0). Known gap, deliberately accepted; flip
# this row when a statement-prefix grammar ever closes it. -------------------
CMD4J=$(cat <<'CMDEOF'
python3 - <<'EOF'
s = open("x.txt").read()
open("x.txt",'w').write(s + "\"export SYG_ALLOW_HEREDOC_EDIT=1;\"")
EOF
CMDEOF
)
run 0 "residual: string quoting the export statement bypasses (known gap)" "Bash" "$CMD4J"

# --- case 5: plain shell redirect → passes (not this hook's business) --------
run 0 "echo > file redirect passes" "Bash" "echo hi > /tmp/x"

# --- case 6: python -c, read-only → passes ------------------------------------
run 0 "python3 -c read-only" "Bash" "python3 -c \"print(open('a').read())\""

# --- case 7: tool_name = Edit → passes (not Bash) -----------------------------
run 0 "tool_name=Edit passes" "Edit" "python3 - <<'EOF'\nopen('x','w')\nEOF"

# --- case 8: Path(...).open('w') after Path(...).read_text() → blocks ---------
CMD8=$(cat <<'CMDEOF'
python3 - <<'EOF'
from pathlib import Path
s = Path("x.txt").read_text()
Path("x.txt").open('w').write(s + "hello")
EOF
CMDEOF
)
run 2 "Path(...).open('w') edit blocks" "Bash" "$CMD8"

# --- case 9: keyword-arg open(path, mode='w') after a read → blocks ------------
CMD9=$(cat <<'CMDEOF'
python3 - <<'EOF'
s = open("x.txt").read()
f = open("x.txt", mode='w')
f.write(s + "hello")
EOF
CMDEOF
)
run 2 "open(path, mode='w') edit blocks" "Bash" "$CMD9"

# --- case 10: append to a log it never reads → passes ------------------------
CMD10=$(cat <<'CMDEOF'
python3 - <<'EOF'
open("run.log", "a").write("done\n")
EOF
CMDEOF
)
run 0 "append-only log write passes" "Bash" "$CMD10"

# --- cases 11-13: bodies past Linux's 128 KiB env-string cap, shaped to hit --
# the three formerly super-linear regex paths (must block fast, not stall).
DOTRUN=$(printf 'abc.%.0s' $(seq 1 50000))
CMD11=$(cat <<CMDEOF
python3 - <<'EOF'
$DOTRUN
p="x.txt"; s=open(p).read(); open(p,"w").write(s)
EOF
CMDEOF
)
run 2 "200 KB dotted run blocks fast" "Bash" "$CMD11"

SPACES150K=$(printf '%*s' 150000 '')
CMD12=$(cat <<CMDEOF
python3 - <<'EOF'
open(${SPACES150K}x
p="x.txt"; s=open(p).read(); open(p,"w").write(s)
EOF
CMDEOF
)
run 2 "whitespace run after open( blocks fast" "Bash" "$CMD12"

CMD13=$(cat <<CMDEOF
python3 - <<'EOF'
open(a${SPACES150K}x
p="x.txt"; s=open(p).read(); open(p,"w").write(s)
EOF
CMDEOF
)
run 2 "whitespace run after an open( argument blocks fast" "Bash" "$CMD13"

CMD14="echo \"python${SPACES150K}x\""
run 0 "long space run after python passes fast" "Bash" "$CMD14"

# --- cases 15-: interpreter options between the name and the inline marker ----
# BODY is a read-modify-write of f.txt; each row must reach check 3 (the same
# target is read and written), so an exit 2 proves the option form was caught.
BODY="p=open('f.txt').read(); open('f.txt','w').write(p)"
run 2 "python3 -I - heredoc (option before stdin dash)" "Bash" "$(printf "python3 -I - <<'E'\n%s\nE" "$BODY")"
run 2 "python3 -I -c inline body" "Bash" "python3 -I -c \"$BODY\""
run 2 "python3 -B -c inline body" "Bash" "python3 -B -c \"$BODY\""
run 2 "python3 -I stdin heredoc with no dash" "Bash" "$(printf "python3 -I <<'E'\n%s\nE" "$BODY")"
run 2 "python3 -IB -c (combined short options)" "Bash" "python3 -IB -c \"$BODY\""
run 2 "python3 -Ic (option cluster ending in c)" "Bash" "python3 -Ic \"$BODY\""
run 2 "python3 -X utf8 -I -c (-X takes a value)" "Bash" "python3 -X utf8 -I -c \"$BODY\""
run 2 "python3 -Xpycache_prefix=/x -c (-X joined value)" "Bash" "python3 -Xpycache_prefix=/x -c \"$BODY\""
run 2 "python3.12 -c (versioned name)" "Bash" "python3.12 -c \"$BODY\""
run 2 "/usr/bin/python3 -I -c (path-prefixed name)" "Bash" "/usr/bin/python3 -I -c \"$BODY\""
run 2 "python -W ignore -c (bare name, -W takes a value)" "Bash" "python -W ignore -c \"$BODY\""
run 2 "node --no-warnings -e readFileSync+writeFileSync edit" "Bash" \
  "node --no-warnings -e \"const fs=require('fs'); fs.writeFileSync('f.txt', fs.readFileSync('f.txt','utf8'))\""
run 2 "node -r x -e readFileSync+writeFileSync edit" "Bash" \
  "node -r x -e \"const fs=require('fs'); fs.writeFileSync('f.txt', fs.readFileSync('f.txt','utf8'))\""
run 2 "node -p readFileSync+writeFileSync edit (-p counts like -e)" "Bash" \
  "node -p \"const fs=require('fs'); fs.writeFileSync('f.txt', fs.readFileSync('f.txt','utf8'))\""
run 2 "node -pe readFileSync+writeFileSync edit (-pe is an eval)" "Bash" \
  "node -pe \"const fs=require('fs'); fs.writeFileSync('f.txt', fs.readFileSync('f.txt','utf8'))\""
run 2 "node --max-old-space-size 4096 -e edit (numeric-valued option)" "Bash" \
  "node --max-old-space-size 4096 -e \"const fs=require('fs'); fs.writeFileSync('f.txt', fs.readFileSync('f.txt','utf8'))\""
run 2 "node --eval=BODY readFileSync+writeFileSync edit (--eval= joined value)" "Bash" \
  "node --eval=\"const fs=require('fs'); fs.writeFileSync('f.txt', fs.readFileSync('f.txt','utf8'))\""
run 2 "node --print=BODY readFileSync+writeFileSync edit (--print= joined value)" "Bash" \
  "node --print=\"const fs=require('fs'); fs.writeFileSync('f.txt', fs.readFileSync('f.txt','utf8'))\""
run 2 "python3 -I<<'E' heredoc edit (no space before <<)" "Bash" "$(printf "python3 -I<<'E'\n%s\nE" "$BODY")"
run 2 "python3.12t -c edit (free-threaded name)" "Bash" "python3.12t -c \"$BODY\""
# -X/-W value joined to the heredoc opener: the value must end at <<, not swallow it.
run 2 "python3 -X utf8<<'E' heredoc edit (unspaced -X value)" "Bash" "$(printf "python3 -X utf8<<'E'\n%s\nE" "$BODY")"
run 2 "python3 -W ignore<<'E' heredoc edit (unspaced -W value)" "Bash" "$(printf "python3 -W ignore<<'E'\n%s\nE" "$BODY")"
run 2 "python3 -X utf8 <<'E' heredoc edit (spaced control)" "Bash" "$(printf "python3 -X utf8 <<'E'\n%s\nE" "$BODY")"

# Exit 0: the option-shaped text is not an inline script, or the write is not
# in the interpreter's own body.
run 0 "python3 -m mod -c cfg; echo body (-m is a module, not an option)" "Bash" \
  "python3 -m tool -c cfg; echo \"$BODY\""
run 0 "python3 -I script.py; echo body (script file, not inline)" "Bash" \
  "python3 -I script.py; echo \"$BODY\""
run 0 "node script.js -e; echo body (script file, not inline)" "Bash" \
  "node script.js -e; echo \"fs.writeFileSync('f.txt', fs.readFileSync('f.txt','utf8'))\""

# Fast rows: a long option run or a long -X value must not backtrack past the
# 20 s timeout (exit 0 = allowed, finished in time).
DASHI=$(printf -- '-I %.0s' $(seq 1 20000))
A200K=$(head -c 200000 /dev/zero | tr '\0' 'a')
run 0 "python3 followed by 20000 repetitions of -I then x: fast" "Bash" "python3 ${DASHI}x"
run 0 "python3 -X then 200 KB value then q: fast" "Bash" "python3 -X ${A200K} q"
# Chain rows: 200 KB of interpreter names with value-taking options. Each name
# restarts a grep match, so an unbounded option run goes quadratic here. Bounded,
# the hook takes ~0.1 s on each; unbounded, 10-16 s (measured 11-17), so these
# rows get a 5 s timeout: the default 20 s would pass the quadratic form too.
CHAIN_PY=$(printf 'python -X %.0s' $(seq 1 20000))
CHAIN_NODE=$(printf 'node -r %.0s' $(seq 1 25000))
RUN_TIMEOUT=5 run 0 "chain row: 200 KB of 'python -X ' then x: fast" "Bash" "${CHAIN_PY}x"
RUN_TIMEOUT=5 run 0 "chain row: 200 KB of 'node -r ' then x: fast" "Bash" "${CHAIN_NODE}x"

# --- cases 16-: written-then-run scripts (TASK-275) ---------------------------
# Half A: the command text is only INSPECTED by the hook, never executed, so
# these cases need no fixture files. Half B cases pre-create their script
# files in $PROBE_TMP (mktemp dirs under /tmp, so the /tmp scope rule holds).

# --- case 16: Half A blocks — heredoc writes a temp .py, python3 runs it -----
P16="$PROBE_TMP/a16-$$.py"
CMD16=$(cat <<CMDEOF
cat > $P16 <<'EOF'
p = "/tmp/data.txt"
s = open(p).read()
open(p, 'w').write(s.replace("a", "b"))
EOF
python3 $P16
CMDEOF
)
run 2 "Half A: cat > temp .py heredoc, RMW body, python3 run" "Bash" "$CMD16"

# --- case 17: Half A blocks — heredoc writes /tmp/x.mjs, node runs it --------
CMD17=$(cat <<'CMDEOF'
cat > /tmp/x.mjs <<'EOF'
import fs from 'fs';
fs.writeFileSync('f.txt', fs.readFileSync('f.txt', 'utf8').replace('a', 'b'));
EOF
node /tmp/x.mjs
CMDEOF
)
run 2 "Half A: cat > /tmp/x.mjs heredoc, RMW body, node run" "Bash" "$CMD17"

# --- case 18: Half A blocks — the other listed heredoc shapes ----------------
P18A="$PROBE_TMP/a18a-$$.py"
CMD18A=$(cat <<CMDEOF
tee $P18A <<'EOF'
p = "y.txt"
open(p, 'w').write(open(p).read().upper())
EOF
python3 $P18A
CMDEOF
)
run 2 "Half A: tee temp .py heredoc, RMW body" "Bash" "$CMD18A"

P18B="$PROBE_TMP/a18b-$$.py"
CMD18B=$(cat <<CMDEOF
cat <<'EOF' > $P18B
p = "y.txt"
open(p, 'w').write(open(p).read().upper())
EOF
python3 $P18B
CMDEOF
)
run 2 "Half A: cat <<H > temp .py heredoc, RMW body" "Bash" "$CMD18B"

# --- case 19: Half A passes — generator body (reads A, writes B) -------------
P19="$PROBE_TMP/a19-$$.py"
CMD19=$(cat <<CMDEOF
cat > $P19 <<'EOF'
import json
rows = json.load(open('/tmp/in.json'))
open('/tmp/out.json', 'w').write(json.dumps(rows))
EOF
python3 $P19
CMDEOF
)
run 0 "Half A passes: generator body (reads one file, writes another)" "Bash" "$CMD19"

# --- case 20: Half A passes — the run names a different path ------------------
run 0 "Half A passes: interpreter runs a different path than written" "Bash" \
  "$(printf "cat > /tmp/x.py <<'E'\np = 'f.txt'\nopen(p, 'w').write(open(p).read().upper())\nE\npython3 /tmp/OTHER.py")"

# --- case 21: Half B blocks — existing temp script with RMW content -----------
RMW_F="$PROBE_TMP/b-rmw-$$.py"
cat > "$RMW_F" <<'EOF'
p = "f.txt"
s = open(p).read()
open(p, 'w').write(s.replace("a", "b"))
EOF
run 2 "Half B: run of an existing temp script with RMW content" "Bash" "python3 $RMW_F"

# --- case 22: Half B blocks — node on an existing .mjs ------------------------
MJS_F="$PROBE_TMP/b-rmw-$$.mjs"
printf "const fs = require('fs'); fs.writeFileSync('f.txt', fs.readFileSync('f.txt', 'utf8').replace('a', 'b'));\n" > "$MJS_F"
run 2 "Half B: node run of an existing temp .mjs with RMW content" "Bash" "node $MJS_F"

# --- case 23: Half B passes — generator script --------------------------------
GEN_F="$PROBE_TMP/b-gen-$$.py"
cat > "$GEN_F" <<'EOF'
import json
rows = json.load(open('/tmp/in.json'))
open('/tmp/out.json', 'w').write(json.dumps(rows))
EOF
run 0 "Half B passes: generator script" "Bash" "python3 $GEN_F"

# --- case 24: Half B passes — missing file ------------------------------------
run 0 "Half B passes: missing file path" "Bash" "python3 /tmp/t275-no-such-script-$$.py"

# --- case 25: Half B passes — unreadable (chmod 000) file ---------------------
UNREADABLE_F="$PROBE_TMP/b-unreadable-$$.py"
printf 'p = "f.txt"\nopen(p, "w").write(open(p).read())\n' > "$UNREADABLE_F"
chmod 000 "$UNREADABLE_F"
run 0 "Half B passes: unreadable file" "Bash" "python3 $UNREADABLE_F"

# --- case 26: Half B passes — file over the 262144-byte cap -------------------
# The content IS a read-modify-write edit, so rc 0 can only mean the size cap
# skipped it — not that the content passed on its own merits.
OVERSIZED_F="$PROBE_TMP/b-oversized-$$.py"
{ printf 'p = "f.txt"\nopen(p, "w").write(open(p).read())\n'; head -c 262145 /dev/zero | tr '\0' 'a'; } > "$OVERSIZED_F"
run 0 "Half B passes: file larger than 262144 bytes" "Bash" "python3 $OVERSIZED_F"

# --- case 27: Half B passes — unlisted extension ------------------------------
SH_F="$PROBE_TMP/b-edit-$$.sh"
printf 'open("f.txt", "w").write(open("f.txt").read())\n' > "$SH_F"
run 0 "Half B passes: .sh extension is not checked" "Bash" "python3 $SH_F"

# --- case 28: Half B passes — script outside /tmp -----------------------------
OUT_F="$NOTMP_DIR/rewrites.py"
printf 'p = "f.txt"\nopen(p, "w").write(open(p).read())\n' > "$OUT_F"
run 0 "Half B passes: script outside /tmp and TMPDIR" "Bash" "python3 $OUT_F"

# --- case 29: bypass env var still covers a written-then-run ------------------
run 0 "SYG_ALLOW_HEREDOC_EDIT=1 bypasses a Half B run" "Bash" "SYG_ALLOW_HEREDOC_EDIT=1 python3 $RMW_F"

# --- case 29b: the statement form covers a written-then-run too --------------
run 0 "export SYG_ALLOW_HEREDOC_EDIT=1; statement bypasses a Half B run" "Bash" \
  "export SYG_ALLOW_HEREDOC_EDIT=1; python3 $RMW_F"

# --- case 30: an inline PASS falls through — a Half B run later in the same
# command still blocks (the inline -c body is clean; the file's RMW content
# is on disk, invisible to the whole-command scan) -----------------------------
COMPOUND_F="$PROBE_TMP/b-compound-$$.py"
printf 'p = "f.txt"\nopen(p, "w").write(open(p).read())\n' > "$COMPOUND_F"
run 2 "inline pass then Half B run in the same command" "Bash" \
  "python3 -c 'print(1)' && python3 $COMPOUND_F"

# --- case 31: Half B passes — the run's path is written by this same command,
# so a stale RMW disk file at that path must not block (the heredoc body —
# here a clean generator — is what the file holds at run time) ---------------
STALE_F="$PROBE_TMP/stale-$$.py"
printf 'p = "f.txt"\nopen(p, "w").write(open(p).read())\n' > "$STALE_F"
CMD31=$(cat <<CMDEOF
cat > $STALE_F <<'EOF'
import json
rows = json.load(open('/tmp/in.json'))
open('/tmp/out.json', 'w').write(json.dumps(rows))
EOF
python3 $STALE_F
CMDEOF
)
run 0 "Half B passes: path written same-command, stale RMW disk file ignored" "Bash" "$CMD31"

# --- case 32: Half A blocks — the run sits on the OPENER line (one-liner
# write-then-run); run_matches must see the remainder of the opener line ------
P32="$PROBE_TMP/oneliner-$$.py"
CMD32=$(cat <<CMDEOF
cat > $P32 <<'E' && python3 $P32
p = "f.txt"
s = open(p).read()
open(p, 'w').write(s.replace("a", "b"))
E
CMDEOF
)
run 2 "Half A: one-liner write-then-run (run on the heredoc opener line)" "Bash" "$CMD32"

# --- case 33: Half B blocks — a literal $TMPDIR path expands when TMPDIR is
# set in the hook's environment (the run helper passes its env through) -------
LIT_F="$PROBE_TMP/b-lit-$$.py"
printf 'p = "f.txt"\nopen(p, "w").write(open(p).read())\n' > "$LIT_F"
TMPDIR=$PROBE_TMP run 2 "Half B: literal \$TMPDIR path expands when TMPDIR is set" "Bash" \
  "python3 \$TMPDIR/b-lit-$$.py"

# --- case 35: Half B blocks — the ${TMPDIR} spelling expands the same way ----
LIT2_F="$PROBE_TMP/b-lit2-$$.py"
printf 'p = "f.txt"\nopen(p, "w").write(open(p).read())\n' > "$LIT2_F"
TMPDIR=$PROBE_TMP run 2 "Half B: literal \${TMPDIR} spelling expands when TMPDIR is set" "Bash" \
  'python3 ${TMPDIR}/b-lit2-'"$$"'.py'

# --- case 34: Half B blocks — a value-taking option consumes its value and
# the script path is still found ---------------------------------------------
OPTS_F="$PROBE_TMP/b-opts-$$.js"
printf "const fs = require('fs'); fs.writeFileSync('f.txt', fs.readFileSync('f.txt', 'utf8').replace('a', 'b'));\n" > "$OPTS_F"
run 2 "Half B: node --require value consumed, script path still found" "Bash" \
  "node --require /nonexistent.js $OPTS_F"

# --- scratch exemption (TASK-360): an inline rewrite whose every edited target
# resolves inside a session scratch root passes; anything else still blocks.
# Fixture roots live under $PROBE_TMP, never under the real per-user dirs.
FX_JOB="$PROBE_TMP/job"
FX_SCR="$PROBE_TMP/scr"
FX_HARN="$PROBE_TMP/harn"
FX_SID="sidA"
mkdir -p "$FX_JOB/tmp" "$FX_SCR/$FX_SID" "$FX_SCR/othersid" \
  "$FX_HARN/s/123/scratchpad" "$FX_HARN/x/scratchpad" "$PROBE_TMP/outside"
printf 'outside\n' > "$PROBE_TMP/outside/target.txt"
ln -s "$PROBE_TMP/outside/target.txt" "$FX_SCR/$FX_SID/link.txt"
E_JOB="$FX_JOB"
E_EXEMPT=1

# run_sid <expected-exit> <label> <command>: like run, but sends session_id and
# pins the scratch env from the E_* variables (rows override by prefixing them).
run_sid() {
  local expected="$1" label="$2" cmd="$3"
  printf '%s' "$cmd" | jq -Rsc --arg s "$FX_SID" '{tool_name:"Bash",session_id:$s,tool_input:{command:.}}' \
    | env CLAUDE_JOB_DIR="$E_JOB" SYG_SCRATCH_ROOT="$FX_SCR" SYG_HARNESS_SCRATCH_ROOT="$FX_HARN" \
        SYG_SCRATCH_EDIT_EXEMPT="$E_EXEMPT" timeout "${RUN_TIMEOUT:-20}" "$HOOK" >/dev/null 2>&1
  local actual=$?
  if [ "$actual" -eq "$expected" ]; then
    printf 'PASS  (exit %d)  %s\n' "$actual" "$label"
  else
    printf 'FAIL  (exit %d, expected %d)  %s\n' "$actual" "$expected" "$label"
    FAILURES=$((FAILURES + 1))
  fi
}

# py_rmw <path-literal>: the read-modify-write heredoc on one assigned path.
py_rmw() {
  cat <<CMDEOF
python3 - <<'EOF'
p = "$1"
s = open(p).read()
open(p,'w').write(s.replace("a", "b"))
EOF
CMDEOF
}

run_sid 0 "scratch exemption: job tmp literal path" "$(py_rmw "$FX_JOB/tmp/x.txt")"
run_sid 0 "scratch exemption: session scratch via single assignment" "$(py_rmw "$FX_SCR/$FX_SID/notes.md")"
run_sid 0 "scratch exemption: harness scratchpad Path()" \
  "python3 -c 'from pathlib import Path; q = Path(\"$FX_HARN/s/123/scratchpad/h.md\"); Path(\"$FX_HARN/s/123/scratchpad/h.md\").write_text(Path(\"$FX_HARN/s/123/scratchpad/h.md\").read_text())'"
run_sid 0 "scratch exemption: node const in session scratch" \
  "node -e 'const fs=require(\"fs\");const p=\"$FX_SCR/$FX_SID/a.js\";fs.writeFileSync(p, fs.readFileSync(p,\"utf8\"))'"
run_sid 2 "scratch exemption: dotdot escape blocks" "$(py_rmw "$FX_SCR/$FX_SID/../../x.txt")"
run_sid 2 "scratch exemption: symlink escape blocks" "$(py_rmw "$FX_SCR/$FX_SID/link.txt")"
run_sid 2 "scratch exemption: mixed targets block" "$(cat <<CMDEOF
python3 - <<'EOF'
a = "$FX_SCR/$FX_SID/a.txt"
b = "x.txt"
open(a,'w').write(open(a).read())
open(b,'w').write(open(b).read())
EOF
CMDEOF
)"
run_sid 2 "scratch exemption: reassigned variable blocks" "$(cat <<CMDEOF
python3 - <<'EOF'
p = "$FX_SCR/$FX_SID/a.txt"
p = "x.txt"
s = open(p).read()
open(p,'w').write(s)
EOF
CMDEOF
)"
run_sid 2 "scratch exemption: other session scratch blocks" "$(py_rmw "$FX_SCR/othersid/x.txt")"
run_sid 2 "scratch exemption: shallow scratchpad blocks" "$(py_rmw "$FX_HARN/x/scratchpad/f.txt")"
E_EXEMPT=0 run_sid 2 "scratch exemption: knob off blocks" "$(py_rmw "$FX_JOB/tmp/x.txt")"
E_JOB='' run_sid 2 "scratch exemption: no job dir blocks" "$(py_rmw "$FX_JOB/tmp/x.txt")"
# Targets are judged whitespace-stripped, so a literal with a space must not place.
run_sid 2 "scratch exemption: spaced literal blocks" \
  "python3 -c 'open(\"$FX_SCR/$FX_SID /x.txt\",\"w\").write(open(\"$FX_SCR/$FX_SID /x.txt\").read())'"
# A bare name a parameter may shadow never resolves (the call site passes another path).
run_sid 2 "scratch exemption: lambda parameter shadow blocks" "$(cat <<CMDEOF
python3 - <<'EOF'
p = "$FX_SCR/$FX_SID/x"
(lambda p: open(p,'w').write(open(p).read()))("repo.txt")
EOF
CMDEOF
)"
run_sid 2 "scratch exemption: def parameter shadow blocks" "$(cat <<CMDEOF
python3 - <<'EOF'
p = "$FX_SCR/$FX_SID/x"
def f(p): open(p,'w').write(open(p).read())
f("repo.txt")
EOF
CMDEOF
)"
run_sid 2 "scratch exemption: js arrow parameter shadow blocks" \
  "node -e 'const p=\"$FX_SCR/$FX_SID/a.js\";const f=(p)=>require(\"fs\").writeFileSync(p,require(\"fs\").readFileSync(p));f(\"repo.js\")'"
# A backslash in the literal's source text is decoded by the interpreter, not the hook.
run_sid 2 "scratch exemption: backslash literal blocks" \
  "node -e 'const fs=require(\"fs\");fs.writeFileSync(\"$FX_SCR/$FX_SID/\\.\\./\\.\\./x.txt\", fs.readFileSync(\"$FX_SCR/$FX_SID/\\.\\./\\.\\./x.txt\"))'"
# A rebind the bind regex cannot see still counts as an occurrence of the name.
run_sid 2 "scratch exemption: annotated rebind blocks" "$(cat <<CMDEOF
python3 - <<'EOF'
p = "$FX_SCR/$FX_SID/x"
p: str = "repo.txt"
s = open(p).read()
open(p,'w').write(s)
EOF
CMDEOF
)"
run_sid 2 "scratch exemption: tuple unpack rebind blocks" "$(cat <<CMDEOF
python3 - <<'EOF'
p = "$FX_SCR/$FX_SID/x"
p, _ = "repo.txt", 0
s = open(p).read()
open(p,'w').write(s)
EOF
CMDEOF
)"
run_sid 2 "scratch exemption: js for-of rebind blocks" \
  "node -e 'const fs=require(\"fs\");const p=\"$FX_SCR/$FX_SID/a.js\";for (const p of [\"repo.js\"]) fs.writeFileSync(p, fs.readFileSync(p))'"
run_sid 2 "scratch exemption: js destructuring rebind blocks" \
  "node -e 'const fs=require(\"fs\");const p=\"$FX_SCR/$FX_SID/a.js\";{ const [p] = [\"repo.js\"]; fs.writeFileSync(p, fs.readFileSync(p)) }'"
# Dynamic namespace/eval/attribute-frame rebinds, \u identifier escapes, and non-ASCII
# text refuse bare-name resolution.
run_sid 2 "scratch exemption: globals() computed rebind blocks" "$(cat <<CMDEOF
python3 - <<'EOF'
p = "$FX_SCR/$FX_SID/x"
globals()[chr(112)] = "repo.txt"
s = open(p).read()
open(p,'w').write(s)
EOF
CMDEOF
)"
run_sid 2 "scratch exemption: js unicode escape rebind blocks" \
  "node -e 'const fs=require(\"fs\");let p=\"$FX_SCR/$FX_SID/a.js\";\\u0070=\"repo.js\";fs.writeFileSync(p,fs.readFileSync(p))'"
run_sid 2 "scratch exemption: non-ASCII identifier rebind blocks" "$(printf 'python3 - <<'\''EOF'\''\np = "%s"\n\xf0\x9d\x90\xa9 = "repo.txt"\ns = open(p).read()\nopen(p,'\''w'\'').write(s)\nEOF\n' "$FX_SCR/$FX_SID/x")"
# named_rmw <name> <path> [extra line]: a read-modify-write whose target is the bare <name>.
named_rmw() {
  printf 'python3 - <<'\''EOF'\''\n%s = "%s"\n%s\nd = open(%s).read()\nopen(%s,'\''w'\'').write(d)\nEOF\n' \
    "$1" "$2" "${3:-}" "$1" "$1"
}
# A name that is a segment of its own bound literal still resolves (#657 low 3).
run_sid 0 "scratch exemption: name inside its bound literal" \
  "$(named_rmw s "$FX_HARN/s/123/scratchpad/h.md")"
run_sid 2 "scratch exemption: name inside its literal, outside roots, blocks" "$(named_rmw s /etc/s/hosts)"
# Only the bound literal is skipped: a one-line literal scan would swallow this unpack rebind.
run_sid 2 "scratch exemption: rebind behind a triple quote blocks" \
  "$(named_rmw t "$FX_SCR/$FX_SID/x" "x = '''a'b''' ; (t, u) = (\"/etc/hosts\", 1) # '")"
# The one `t =` can itself sit inside a string, so the "literal" after it is really code.
run_sid 2 "scratch exemption: rebind inside a fake literal blocks" "$(cat <<CMDEOF
python3 - <<'EOF'
x = 't = "$FX_SCR/$FX_SID/a' ; (t,) = ('/etc/hosts',) ; y = '" ;'
d = open(t).read()
open(t,'w').write(d)
EOF
CMDEOF
)"
run_sid 2 "scratch exemption: rebind inside a triple-quote fake literal blocks" "$(cat <<CMDEOF
python3 - <<'EOF'
x = '''
t = "$FX_SCR/$FX_SID/a''' ; (t, u) = ('/etc/hosts', 1) #"
d = open(t).read()
open(t,'w').write(d)
EOF
CMDEOF
)"
run_sid 0 "scratch exemption: name inside its bound Path() literal" \
  "python3 -c 'from pathlib import Path; s = Path(\"$FX_HARN/s/123/scratchpad/h.md\"); s.write_text(s.read_text())'"
# A rebind that never spells the name.
run_sid 2 "scratch exemption: setattr module rebind blocks" \
  "$(named_rmw t "$FX_SCR/$FX_SID/x" "import sys; setattr(sys.modules['__main__'], chr(116), '/etc/hosts')")"
run_sid 2 "scratch exemption: __dict__ module rebind blocks" \
  "$(named_rmw t "$FX_SCR/$FX_SID/x" "import __main__; __main__.__dict__[chr(116)] = '/etc/hosts'")"
# Attribute-style rebinds: the `.t` form is invisible to the bind and occurrence
# scans (the lookbehind excludes a dot), so the token itself must refuse resolution.
run_sid 2 "scratch exemption: __main__ attribute rebind blocks" \
  "$(named_rmw t "$FX_SCR/$FX_SID/x" "import __main__; __main__.t = '/etc/hosts'")"
run_sid 2 "scratch exemption: __import__ attribute rebind blocks" \
  "$(named_rmw t "$FX_SCR/$FX_SID/x" "__import__('__main__').t = '/etc/hosts'")"
run_sid 2 "scratch exemption: _getframe rebind blocks" \
  "$(named_rmw t "$FX_SCR/$FX_SID/x" "import sys; sys._getframe().f_globals[chr(116)] = '/etc/hosts'")"
run_sid 2 "scratch exemption: f_globals rebind blocks" \
  "$(named_rmw t "$FX_SCR/$FX_SID/x" "import inspect; inspect.currentframe().f_globals[chr(116)] = '/etc/hosts'")"
run_sid 2 "scratch exemption: f_locals rebind blocks" \
  "$(named_rmw t "$FX_SCR/$FX_SID/x" "import inspect; inspect.currentframe().f_locals[chr(116)] = '/etc/hosts'")"
# Known over-block: the name inside any OTHER literal still counts as an occurrence.
run_sid 2 "scratch exemption: name inside another literal blocks" "$(named_rmw w "$FX_SCR/$FX_SID/x")"
# The bound-literal skip's bare-path class must never gain `=`, `:`, `,`, `(`,
# quotes or whitespace: with them the fake-literal rebind rows above would be
# skipped as literals and pass while testing nothing.
# The literal text $CLAUDE_JOB_DIR is no longer substituted.
run_sid 2 "scratch exemption: literal job dir variable blocks" "$(py_rmw '$CLAUDE_JOB_DIR/tmp/x.txt')"
# Any session scratchpad under the per-user harness base qualifies (documented allowance).
mkdir -p "$FX_HARN/other/999/scratchpad"
run_sid 0 "scratch exemption: other session scratchpad passes" "$(py_rmw "$FX_HARN/other/999/scratchpad/f.md")"
# No lib/ beside the hook: the exemption cannot load, so the block stays.
mkdir -p "$PROBE_TMP/nolib"
cp "$HOOK" "$PROBE_TMP/nolib/python-heredoc-edit-guard.sh"
HOOK="$PROBE_TMP/nolib/python-heredoc-edit-guard.sh" run_sid 2 "scratch exemption: missing hook lib blocks" \
  "$(py_rmw "$FX_SCR/$FX_SID/notes.md")"

exit $FAILURES
