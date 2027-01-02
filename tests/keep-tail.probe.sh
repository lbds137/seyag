#!/bin/bash
# Fixture check for bin/keep-tail: same bytes as tail/head, the full stream saved, nothing lost on any failure.
# Usage: tests/keep-tail.probe.sh   (from anywhere)

set -uo pipefail
KT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/plugins/seyag/bin/keep-tail"
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
# Hermetic: no seyag config file, no job dir and no session of the caller reach the bin.
mkdir -p "$T/xdg-empty" "$T/home"
export XDG_CONFIG_HOME="$T/xdg-empty" HOME="$T/home"
unset CLAUDE_PROJECT_DIR SYG_CONFIG CLAUDE_JOB_DIR CLAUDE_CODE_SESSION_ID ANTIGRAVITY_CONVERSATION_ID
export SYG_SCRATCH_ROOT="$T/root" SYG_SESSION_ID=probe-1
fail=0
ok() { echo "ok:   $1"; }
bad() { echo "FAIL: $1"; fail=1; }
STORE="$T/root/probe-1/keep-tail"
saved() { find "$STORE" -name 'out-*.log' 2>/dev/null; }
clear_store() { rm -rf "${T:?}/root"; }
# run INPUT-FILE ARG...: stdout in $T/out, stderr in $T/err, exit code in rc.
run() { local in=$1; shift; "$KT" "$@" <"$in" >"$T/out" 2>"$T/err"; rc=$?; }
NOTICE_RE='^keep-tail: showed (last|first) [0-9]+ of [0-9]+ lines; full output: /.+/out-[^/]+\.log \(the command.s own exit status is not shown\)$'

# --- same bytes as tail -n N and head -n N ---
seq 1 100 >"$T/plain"
printf 'a\nb\nc' >"$T/nonl"
: >"$T/empty"
printf '\n\n\n\n' >"$T/blank"
printf 'x\0y\n\377\376z\n\0\n\200tail' >"$T/binary"
{ head -c 70000 /dev/zero | tr '\0' q; printf '\n'; seq 1 40000; head -c 70000 /dev/zero | tr '\0' r; } >"$T/big"
for f in plain nonl empty blank binary big; do
  for n in 0 1 3 99999; do
    run "$T/$f" "$n"; a=$rc
    tail -n "$n" "$T/$f" >"$T/want"; cmp -s "$T/want" "$T/out"; b=$?
    run "$T/$f" --head "$n"; c=$rc
    head -n "$n" "$T/$f" >"$T/want"; cmp -s "$T/want" "$T/out"; d=$?
    [ "$a$b$c$d" = 0000 ] && ok "same bytes as tail and head: $f, N=$n" \
      || bad "same bytes as tail and head: $f, N=$n (tail rc=$a cmp=$b, head rc=$c cmp=$d)"
  done
done

# --- something dropped: the notice and the saved file ---
clear_store; run "$T/plain" 5
file=$(saved)
[ "$rc" = 0 ] && [ -n "$file" ] \
  && [ "$(cat "$T/err")" = "keep-tail: showed last 5 of 100 lines; full output: $file (the command's own exit status is not shown)" ] \
  && ok "notice names the count and the file" || bad "notice names the count and the file: rc=$rc err=$(cat "$T/err")"
[ -n "$file" ] && cmp -s "$T/plain" "$file" && ok "saved file equals the input" || bad "saved file equals the input"
[ -n "$file" ] && [ "$(stat -c %a "$file")" = 600 ] && [ "$(stat -c %a "$STORE")" = 700 ] \
  && ok "saved file is 600 in a 700 dir" || bad "saved file is 600 in a 700 dir"
clear_store; run "$T/binary" --head 1
file=$(saved)
[ -n "$file" ] && cmp -s "$T/binary" "$file" && ok "saved file equals a binary input under --head" || bad "saved file equals a binary input under --head"
[ "$(cat "$T/err")" = "keep-tail: showed first 1 of 4 lines; full output: $file (the command's own exit status is not shown)" ] \
  && ok "--head notice says first, and counts a last line with no newline" || bad "--head notice: $(cat "$T/err")"

# --- nothing dropped: no file, no notice ---
for args in 100 101 "--head 100"; do
  clear_store
  # shellcheck disable=SC2086
  run "$T/plain" $args
  [ "$rc" = 0 ] && cmp -s "$T/plain" "$T/out" && [ ! -s "$T/err" ] && [ -d "$STORE" ] && [ -z "$(saved)" ] \
    && ok "nothing dropped leaves no file and no notice: $args" || bad "nothing dropped: $args: rc=$rc err=$(cat "$T/err") files=$(saved)"
done

# --- the producer always runs to its end ---
clear_store
seq 1 400000 2>/dev/null | "$KT" --head 1 >"$T/out" 2>"$T/err"; st=("${PIPESTATUS[@]}")
file=$(saved)
[ "${st[*]}" = "0 0" ] && [ "$(cat "$T/out")" = 1 ] && [ -n "$file" ] && [ "$(wc -l <"$file")" = 400000 ] \
  && ok "producer of >1 MB is not killed under --head 1" || bad "producer under --head 1: statuses=${st[*]} out=$(head -c 80 "$T/out")"

# --- the stream cannot be saved: everything is printed, with the reason ---
whole_case() { # LABEL REASON-ERE ARG... (env for the bin in WENV)
  local label=$1 re=$2; shift 2
  env ${WENV[@]+"${WENV[@]}"} "$KT" "$@" <"$T/big" >"$T/out" 2>"$T/err"; rc=$?
  [ "$rc" = 0 ] && cmp -s "$T/big" "$T/out" && [ "$(wc -l <"$T/err")" = 1 ] && grep -qE "$re" "$T/err" \
    && ok "$label" || bad "$label: rc=$rc bytes=$(wc -c <"$T/out") of $(wc -c <"$T/big") err=$(cat "$T/err")"
}
WENV=(-u SYG_SESSION_ID)
whole_case "no session id prints everything" 'could not save the full output .*no usable session id.*printing all of it$' 3
whole_case "no session id prints everything under --head" 'no usable session id' --head 3
mkdir -m 755 "$T/open-root"
WENV=(SYG_SCRATCH_ROOT="$T/open-root")
whole_case "a refused scratch dir prints everything" 'mode is not 700' 3
WENV=()
if [ "$(id -u)" != 0 ]; then
  clear_store; mkdir -m 700 "$T/root" "$T/root/probe-1" "$STORE"; chmod 500 "$STORE"
  # scratch-dir itself refuses a dir whose mode is not 700.
  whole_case "a read-only store prints everything" 'could not save the full output' 3
  chmod 700 "$STORE"
fi
# A file-size limit makes the write fail part way (EFBIG) as a full disk would. stdout is a pipe, which the
# limit does not touch; the cat that drains it runs outside the limited shell.
for args in 3 "--head 3" 99999; do
  clear_store
  # shellcheck disable=SC2086
  { (ulimit -f 100; exec "$KT" $args <"$T/big" 2>"$T/kt.err"); echo "$?" >"$T/kt.rc"; } | cat >"$T/out"
  [ "$(cat "$T/kt.rc")" = 0 ] && cmp -s "$T/big" "$T/out" && [ "$(wc -l <"$T/kt.err")" = 1 ] \
    && grep -qE 'could not save the full output \(File too large\); printing all of it$' "$T/kt.err" && [ -z "$(saved)" ] \
    && ok "a write that fails part way loses nothing: $args" \
    || bad "a write that fails part way: $args: rc=$(cat "$T/kt.rc") bytes=$(wc -c <"$T/out") of $(wc -c <"$T/big") err=$(cat "$T/kt.err")"
done
# The file vanishes while the command still runs.
clear_store; mkfifo "$T/fifo"
"$KT" 2 <"$T/fifo" >"$T/out" 2>"$T/err" & pid=$!
exec 7>"$T/fifo"; seq 1 50 >&7
for _ in $(seq 1 100); do [ -n "$(saved)" ] && break; sleep 0.1; done
rm -rf "$STORE"; seq 51 100 >&7; exec 7>&-
wait "$pid"; rc=$?
[ "$rc" = 0 ] && cmp -s "$T/plain" "$T/out" && grep -q 'its file was deleted' "$T/err" \
  && ok "a saved file deleted during the run prints everything" || bad "deleted file: rc=$rc err=$(cat "$T/err")"
# Requires GNU stat -c for the size poll below.
# The saved file is emptied under the run: the final read fails, so its path is named. N=2 cuts, N=500 keeps all.
for n in 2 500; do
  clear_store; rm -f "${T:?}/fifo"; mkfifo "$T/fifo"
  "$KT" "$n" <"$T/fifo" >"$T/out" 2>"$T/err" & pid=$!
  exec 7>"$T/fifo"; seq 1 100 >&7
  file=""
  for _ in $(seq 1 100); do
    file=$(saved)
    [ -n "$file" ] && [ "$(stat -c %s "$file")" = 292 ] && break
    sleep 0.1
  done
  [ -n "$file" ] && : >"$file"
  exec 7>&-
  wait "$pid"; rc=$?
  [ "$rc" = 1 ] && [ "$(wc -l <"$T/err")" = 1 ] && [ -n "$file" ] && grep -qF "full output: $file" "$T/err" \
    && ! grep -q Traceback "$T/err" \
    && ok "a failed final read names the saved file: N=$n" \
    || bad "failed final read, N=$n: rc=$rc file=$file err=$(cat "$T/err")"
done

# --- retention ---
clear_store; run "$T/plain" 1
printf 'mine\n' >"$STORE/notes.txt"; mkdir "$STORE/out-dir.log"
touch -d '2001-01-01' "$STORE/notes.txt"
first=$(find "$STORE" -type f -name 'out-*.log'); touch -d '2001-01-02' "$first"
for _ in $(seq 1 19); do run "$T/plain" 1; done
[ "$(find "$STORE" -type f -name 'out-*.log' | wc -l)" = 20 ] && [ -e "$first" ] \
  && ok "20 runs keep 20 files" || bad "20 runs keep 20 files: $(find "$STORE" -type f -name 'out-*.log' | wc -l)"
run "$T/plain" 1
last=$(sed -n 's/.*full output: \(.*\) (the command.*/\1/p' "$T/err")
[ "$(find "$STORE" -type f -name 'out-*.log' | wc -l)" = 20 ] && [ ! -e "$first" ] && [ -e "$last" ] \
  && ok "run 21 keeps 20, drops the oldest and keeps its own" || bad "run 21: $(find "$STORE" -type f -name 'out-*.log' | wc -l) files, last=$last"
[ -e "$STORE/notes.txt" ] && [ -d "$STORE/out-dir.log" ] && ok "retention leaves other files alone" || bad "retention removed an unrelated file"

# --- bad usage: exit 2, stdin printed whole ---
for args in "" "x" "+5" "-5" "--" "--head" "--head x" "5 --head" "5 --" "1x"; do
  # shellcheck disable=SC2086
  run "$T/big" $args
  [ "$rc" = 2 ] && cmp -s "$T/big" "$T/out" && grep -q '^keep-tail: usage: ' "$T/err" \
    && ok "bad usage loses nothing: '$args'" || bad "bad usage '$args': rc=$rc bytes=$(wc -c <"$T/out")"
done

# --- positional FILE argument ---
# run_open_stdin LIMIT ARG...: stdin is a FIFO held read-write (never reaches EOF).
# Kills the child and sets rc=124 if it does not exit within LIMIT seconds.
run_open_stdin() {
  local limit=$1 fifo="$T/open-stdin-fifo" pid ticks i
  shift
  [ -p "$fifo" ] || mkfifo "$fifo"
  exec 8<>"$fifo"
  if [ -n "${RUN_DIR:-}" ]; then
    (cd "$RUN_DIR" && exec env ${WENV[@]+"${WENV[@]}"} "$KT" "$@") <&8 8>&- >"$T/out" 2>"$T/err" &
  else
    env ${WENV[@]+"${WENV[@]}"} "$KT" "$@" <&8 8>&- >"$T/out" 2>"$T/err" &
  fi
  pid=$!
  ticks=$((limit * 10))
  rc=""
  for ((i = 0; i < ticks; i++)); do
    kill -0 "$pid" 2>/dev/null || break
    sleep 0.1
  done
  if kill -0 "$pid" 2>/dev/null; then
    kill -KILL "$pid" 2>/dev/null || true
    wait "$pid" 2>/dev/null || true
    rc=124
  else
    wait "$pid"; rc=$?
  fi
  exec 8>&-
}

for f in plain nonl empty blank binary big; do
  for n in 0 1 3 99999; do
    "$KT" "$n" "$T/$f" </dev/null >"$T/out" 2>"$T/err"; a=$?
    tail -n "$n" "$T/$f" >"$T/want"; cmp -s "$T/want" "$T/out"; b=$?
    "$KT" --head "$n" "$T/$f" </dev/null >"$T/out" 2>"$T/err"; c=$?
    head -n "$n" "$T/$f" >"$T/want"; cmp -s "$T/want" "$T/out"; d=$?
    [ "$a$b$c$d" = 0000 ] && ok "FILE same bytes as tail and head: $f, N=$n" \
      || bad "FILE same bytes as tail and head: $f, N=$n (tail rc=$a cmp=$b, head rc=$c cmp=$d)"
  done
done

clear_store; run_open_stdin 3 5 "$T/plain"
file=$(saved); tail -n 5 "$T/plain" >"$T/want"
[ "$rc" = 0 ] && cmp -s "$T/want" "$T/out" && [ -n "$file" ] && cmp -s "$T/plain" "$file" \
  && [ "$(cat "$T/err")" = "keep-tail: showed last 5 of 100 lines; full output: $file (the command's own exit status is not shown)" ] \
  && ok "FILE tail with open stdin does not hang" \
  || bad "FILE tail with open stdin: rc=$rc err=$(cat "$T/err")"

clear_store; run_open_stdin 3 --head 3 "$T/plain"
file=$(saved); head -n 3 "$T/plain" >"$T/want"
[ "$rc" = 0 ] && cmp -s "$T/want" "$T/out" && [ -n "$file" ] && cmp -s "$T/plain" "$file" \
  && [ "$(cat "$T/err")" = "keep-tail: showed first 3 of 100 lines; full output: $file (the command's own exit status is not shown)" ] \
  && ok "FILE --head with open stdin does not hang" \
  || bad "FILE --head with open stdin: rc=$rc err=$(cat "$T/err")"

clear_store; run_open_stdin 3 100 "$T/plain"
[ "$rc" = 0 ] && cmp -s "$T/plain" "$T/out" && [ ! -s "$T/err" ] && [ -z "$(saved)" ] \
  && ok "FILE nothing dropped with open stdin leaves no file and no notice" \
  || bad "FILE nothing dropped with open stdin: rc=$rc err=$(cat "$T/err") files=$(saved)"

WENV=(-u SYG_SESSION_ID)
run_open_stdin 3 3 "$T/big"
WENV=()
[ "$rc" = 0 ] && cmp -s "$T/big" "$T/out" && [ "$(wc -l <"$T/err")" = 1 ] && grep -qE 'no usable session id' "$T/err" \
  && ok "FILE scratch-dir fallback prints full file with open stdin" \
  || bad "FILE scratch-dir fallback: rc=$rc bytes=$(wc -c <"$T/out") err=$(cat "$T/err")"

clear_store; run "$T/plain" 3 -
file_t=$(saved); tail -n 3 "$T/plain" >"$T/want"
ok_t=0
[ "$rc" = 0 ] && cmp -s "$T/want" "$T/out" && [ -n "$file_t" ] && cmp -s "$T/plain" "$file_t" \
  && grep -q 'showed last 3 of 100' "$T/err" && ok_t=1
clear_store; run "$T/plain" --head 3 -
file_h=$(saved); head -n 3 "$T/plain" >"$T/want"
ok_h=0
[ "$rc" = 0 ] && cmp -s "$T/want" "$T/out" && [ -n "$file_h" ] && cmp -s "$T/plain" "$file_h" \
  && grep -q 'showed first 3 of 100' "$T/err" && ok_h=1
[ "$ok_t$ok_h" = 11 ] && ok "dash reads stdin: tail and --head" \
  || bad "dash reads stdin: tail=$ok_t head=$ok_h rc=$rc err=$(cat "$T/err")"

sub="$T/dash-files"; mkdir -p "$sub"
seq 1 10 >"$sub/--head"; seq 21 30 >"$sub/-"
RUN_DIR="$sub"
clear_store; run_open_stdin 3 3 -- --head
file_a=$(saved); tail -n 3 "$sub/--head" >"$T/want"
ok_a=0
[ "$rc" = 0 ] && cmp -s "$T/want" "$T/out" && [ -n "$file_a" ] && cmp -s "$sub/--head" "$file_a" \
  && grep -q 'showed last 3 of 10' "$T/err" && ok_a=1
clear_store; run_open_stdin 3 -- 3 -
file_b=$(saved); tail -n 3 "$sub/-" >"$T/want"
ok_b=0
[ "$rc" = 0 ] && cmp -s "$T/want" "$T/out" && [ -n "$file_b" ] && cmp -s "$sub/-" "$file_b" \
  && grep -q 'showed last 3 of 10' "$T/err" && ok_b=1
RUN_DIR=""
[ "$ok_a$ok_b" = 11 ] && ok "double-dash opens literal dash-prefixed files with open stdin" \
  || bad "double-dash literal files: a=$ok_a b=$ok_b rc=$rc err=$(cat "$T/err")"

clear_store; rm -f "${T:?}/in-fifo"; mkfifo "$T/in-fifo"
seq 1 50 >"$T/in-fifo" & prod_pid=$!
run_open_stdin 3 --head 3 "$T/in-fifo"
if kill -0 "$prod_pid" 2>/dev/null; then
  kill -KILL "$prod_pid" 2>/dev/null || true
  wait "$prod_pid" 2>/dev/null || true
  prod_rc=124
else
  wait "$prod_pid"; prod_rc=$?
fi
file=$(saved); seq 1 3 >"$T/want"; seq 1 50 >"$T/want-full"
[ "$prod_rc" = 0 ] && [ "$rc" = 0 ] && cmp -s "$T/want" "$T/out" && [ -n "$file" ] && cmp -s "$T/want-full" "$file" \
  && ok "FILE FIFO drains producer under --head with open stdin" \
  || bad "FILE FIFO drains producer: prod_rc=$prod_rc rc=$rc err=$(cat "$T/err")"

clear_store; run_open_stdin 3 5 "$T/no-such-file"
[ "$rc" = 1 ] && [ ! -s "$T/out" ] && grep -qF "$T/no-such-file" "$T/err" && [ -z "$(saved)" ] \
  && ok "FILE missing exits 1 with open stdin and no saved file" \
  || bad "FILE missing: rc=$rc out=$(cat "$T/out") err=$(cat "$T/err") files=$(saved)"

clear_store; run_open_stdin 3 5 "$T"
[ "$rc" = 1 ] && [ ! -s "$T/out" ] && grep -q 'Is a directory' "$T/err" && [ -z "$(saved)" ] \
  && ok "FILE directory exits 1 with open stdin and no saved file" \
  || bad "FILE directory: rc=$rc out=$(cat "$T/out") err=$(cat "$T/err") files=$(saved)"

if [ "$(id -u)" != 0 ]; then
  clear_store; printf 'secret\n' >"$T/unreadable"; chmod 000 "$T/unreadable"
  run_open_stdin 3 5 "$T/unreadable"
  chmod 600 "$T/unreadable"
  [ "$rc" = 1 ] && [ ! -s "$T/out" ] && grep -qF "$T/unreadable" "$T/err" && [ -z "$(saved)" ] \
    && ok "FILE unreadable exits 1 with open stdin and no saved file" \
    || bad "FILE unreadable: rc=$rc out=$(cat "$T/out") err=$(cat "$T/err") files=$(saved)"
fi

clear_store; extra_ok=1; extra_bad=""
for spec in "5|$T/plain|$T/nonl" "--head|5|$T/plain|$T/nonl" "5|--|$T/plain|$T/nonl" "--|5|$T/plain|$T/nonl"; do
  IFS='|' read -r -a eargs <<<"$spec"
  run_open_stdin 3 "${eargs[@]}"
  if [ "$rc" != 2 ] || [ -s "$T/out" ] || ! grep -q '^keep-tail: usage: ' "$T/err" || [ -n "$(saved)" ]; then
    extra_ok=0
    extra_bad="${extra_bad} [$spec: rc=$rc err=$(cat "$T/err")]"
  fi
done
[ "$extra_ok" = 1 ] && ok "extra FILE args exit 2 without reading stdin" \
  || bad "extra FILE args:$extra_bad"

# --- a dead stdout ---
clear_store
{ seq 1 400000 2>/dev/null; echo "$?" >"$T/prod.rc"; } | { "$KT" 300000 2>"$T/err"; echo "$?" >"$T/kt.rc"; } | true
file=$(saved)
[ "$(cat "$T/prod.rc")" = 0 ] && [ "$(cat "$T/kt.rc")" = 0 ] && ! grep -q Traceback "$T/err" && [ "$(wc -l <"$T/err")" = 1 ] \
  && [ -n "$file" ] && grep -qF "full output: $file" "$T/err" && [ "$(wc -l <"$file")" = 400000 ] \
  && ok "closed stdout pipe: no traceback, producer finishes, file named" \
  || bad "closed stdout pipe: producer=$(cat "$T/prod.rc") rc=$(cat "$T/kt.rc") err=$(cat "$T/err")"
clear_store
"$KT" 2 <"$T/plain" 2>"$T/err" >&-; rc=$?
[ "$rc" = 0 ] && grep -qE "$NOTICE_RE" "$T/err" && cmp -s "$T/plain" "$(saved)" \
  && ok "stdout closed at start does not write into the saved file" || bad "stdout closed at start: rc=$rc err=$(cat "$T/err")"
"$KT" 3 0>"$T/wronly" >"$T/out" 2>"$T/err"; rc=$?
[ "$rc" = 1 ] && grep -q 'stdin stopped early' "$T/err" && ! grep -q Traceback "$T/err" \
  && ok "unreadable stdin exits 1 with a reason" || bad "unreadable stdin: rc=$rc err=$(cat "$T/err")"

"$KT" --help >"$T/out" 2>"$T/err" </dev/null; rc=$?
[ "$rc" = 0 ] && grep -q 'keep-tail --head N' "$T/out" && grep -q 'keep-tail \[--head\] N FILE' "$T/out" \
  && ok "--help prints the usage" || bad "--help: rc=$rc"

exit "$fail"
