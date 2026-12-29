#!/usr/bin/env bash
# env-print-guard.sh — PreToolUse guard (Bash, and Read|Grep for shape 3)
# blocking bulk environment and secret file dumps into the session transcript.
#
# Blocks three leak shapes:
#   1. A pipeline segment whose command word (by basename) is `env` (with no
#      target command to execute), argumentless `printenv`, or argumentless
#      `set`, unless a downstream segment in the same pipeline reduces output
#      to variable names or counts via the names-only allowlist (without first
#      teeing to `/dev/stderr`, `/dev/fd/2`, `/dev/stdout`, `/dev/fd/1`,
#      `/dev/tty`, or their transcript aliases below):
#        - `cut -s -d= -f1` (or `--only-delimited` with `-d '=' -f 1`; `-s` is
#          required so continuation lines of multi-line values—which carry no
#          `=`—are dropped instead of passed whole; `sed 's/=.*//'` and
#          `awk -F= '{print $1}'` are not allowlisted for the same reason)
#        - `jq` with `keys` / `keys_unsorted` (stdin mode)
#        - `wc` (only `-l`/`-w`/`-c`/`-m`/`-L` and `--lines`/`--words`/
#          `--bytes`/`--chars`/`--max-line-length`, with no file operands)
#        - `grep -c` (count-only)
#      Value-preserving filters (`grep`, `head`, `tail`, `sort`, or name-keyed
#      redactions like `sed 's/TOKEN=.*/TOKEN=…/'` or `jq del(...)`) do not
#      satisfy the names-only requirement, and only a pure transform from
#      `_is_pure_transform`'s allowlist may sit between the dump and the
#      selector — anything else kills the allowance.
#   2. `jq` reading a `.env`, `.env.*`, `*.env`, or `settings*.json` file
#      (e.g. `settings.json`, `settings.local.json`, matched case-insensitively
#      with example/sample/template/tmpl/dist/defaults/schema names exempt)
#      with any filter outside the narrow allowlist: (a) final `|`-stage `keys`
#      / `keys_unsorted`, or (b) a pure dotted identifier chain (`.foo.bar.baz`,
#      optionally `?` per stage) that is not `.env` and does not stop at `.env`
#      (`.env` and `.env?` deny; `.env.VAR`, `.model`, `.name` allow), unless
#      its stdout ends at a file (see file sinks below). Variable-held paths
#      assigned earlier in the same command (`f=.env; jq . "$f"`) are expanded.
#   3. `cat`, `tac`, `head`, `tail`, `less`, `more`, `nl`, `bat`/`batcat`,
#      `grep`/`egrep`/`fgrep`, `rg`, `sed`/`gsed`, or `awk`/`gawk`/`mawk`/`nawk`
#      reading a secrets file: an env file (`.env`, `.env.*`, `*.env`), `.netrc`
#      / `_netrc` (and dotted suffixes), or private key files (`.pem`, `.key`,
#      `.p12`, `.pfx`, `.p8`, `.jks`, `.keystore`, `.ppk`, SSH `id_rsa`/
#      `id_ed25519`/`id_ecdsa`/`id_dsa` variants, and `identity`/`id_*` under
#      `.ssh/`), as a file operand, a `< file` redirection, or a positive `rg`
#      `-g`/`--glob`/`--iglob` (a trailing `*` glob counts; public certs/keys
#      like `cert.pem`, `fullchain.pem`, `ca.pem`, `public.key`, and `*.pub`
#      pass). Example files pass: a name with an `example`, `sample`,
#      `template`, `tmpl`, `dist`, `defaults` or `schema` part (`.env.example`,
#      `.env.local.sample`, `template.env`, `.netrc.example`,
#      `server.key.sample`). Per-command variable assignments (`f=.env; cat "$f"`,
#      `export`, `for`, `+=`, `${VAR:-default}`, and shell-wrapper prefixes) are
#      expanded before matching. This shape is a careless read, so its rule is
#      looser than shapes 1 and 2, and anything that plainly does not print
#      passes:
#        - `grep`/`rg` `-c`/`-q`/`-l`, `rg --files`, `sed -i`/`--in-place`,
#          `gawk -i inplace`, and pattern-only `grep`/`rg` (`ls -a | grep .env`);
#        - a names-only selector or a silent grep/rg later in the pipeline
#          (`cat .env | cut -s -d= -f1`, `| wc -l`, `| grep -q KEY`, `| rg -c`);
#        - a later stage outside the pure-transform and passthrough-printer sets
#          (a consumer or value redaction such as `| xargs`,
#          `| sed 's/=.*/=<hidden>/'`, `| while read`): not judged; downstream
#          printers (`less`, `more`, `tac`, `nl`, `column`, `tr`, `rev`, `awk`,
#          non-redacting `sed`, non-silent `grep`/`rg`) stay judged;
#        - stdout redirected to a file or /dev/null (or `>& file`, `>&-`) on the
#          printing stage or a passthrough stage after it (`cat .env > copy`,
#          `cat .env | sort > f`), judged by the redirection's shape alone,
#          without the file-sink rules below; `>&2`, `1>&file`, /dev/stderr,
#          /dev/stdout and /dev/tty still print;
#        - a pipeline whose every occurrence sits inside a `$(...)` or backtick
#          span (`TOKEN=$(grep '^TOKEN=' .env | cut -d= -f2)`): the output is
#          captured.
#      The same file names are refused to the `Read` and `Grep` tools
#      (events.json wires this hook on `Read|Grep` too; `Grep` passes
#      omitted/`files_with_matches`/`count` `output_mode`); their messages name
#      the shell routes, since a tool call has no command to prefix.
#
# Accepted gaps:
#   - bare `export`, `export -p`, bare `declare`, `declare -x`, `declare -p`,
#     `alias`, `typeset -p`, absolute-path `printenv` under a renamed binary,
#     and selectors expressed in languages other than the allowlist are unseen;
#   - the guard models the `jq`/`env`/`set`/`printenv` command words and the
#     shape-3 file printers only — `/proc/self/environ`, `/proc/$$/environ`
#     (and `/proc/*/environ` siblings), `jq . < settings.json`, and
#     `cat settings.json | jq .` are unseen;
#   - shape 3 does not see `diff`, editors, `grep -r`/`rg` over a folder that
#     holds a secret file without naming it, variables set in an earlier tool
#     call or from command substitution, a captured value that is then echoed
#     (`echo "$(cat .env)"`), and other file-reading tools;
#   - `awk -F= '{print $1}'` stays denied (shape 1's rule: continuation lines
#     of multi-line values carry no `=` and pass whole; use `cut -s -d= -f1`);
#   - variable-built `.ssh` directory paths (`d=~/.ssh; cat "$d/id_deploy"`)
#     miss the bash `_ADMIT_RE` fast path when neither `.ssh/` nor an
#     `id_rsa`-family name appears literally;
#   - the jq check is an allowlist of provably-narrow shapes; aggregation
#     filters (`to_entries`, `{env}`, `..`, `del(...)`, comma lists) deny even
#     when their intent looks narrow;
#   - a keyed reread after a selector (`env | cut -s -d= -f1 | xargs printenv`)
#     prints every value and is unseen;
#   - `grep -o` patterns cannot be analyzed safely for names-only output, so
#     none are allowlisted (the fleet's `env $(env | grep -oE '^[A-Z_]*' | …)`
#     launcher pattern needs the bypass prefix or a `cut -s -d= -f1` rewrite);
#   - `jq '.x|keys' file` prints a bare-string value inside jq's error,
#     accepted because `.env` is an object by the settings schema and this is
#     the guard's recommended form;
#   - `sort -tc` over-blocks because the cluster is not value-parsed;
#   - `wc -` over-blocks, since the wc allowlist has no bare `-`; safe, and
#     left that way;
#   - a jq dump's downstream refuses `cut` and `jq` even for `jq -r` output,
#     deliberately, so no later edit should turn it into an allow.
# `bash -c 'env'` / `sh -c printenv` wrapper strings are descended into by
# `lib/shell_quotes.py`'s `command_pipelines` and blocked.
#
# File sinks (allowed by design because the guard's scope is transcript output):
#   - File targets: a dump segment whose stdout ends at a file (`env > f`,
#     `jq . .env > f 2>/dev/null`, `jq . settings.json &> f`, `>/dev/null`) and
#     an intermediate `tee` file (`env | tee /tmp/f | cut -s -d= -f1`) pass when
#     the target is a plain path (optionally after a `~` prefix or a bare
#     `$VAR` / `${VAR}` prefix whose `VAR` is in `_TRUSTED_TARGET_VARS` —
#     `HOME`, `TMPDIR`, `TMP`, `TEMP`, `XDG_CACHE_HOME`, `XDG_RUNTIME_DIR`,
#     `XDG_STATE_HOME`, `XDG_DATA_HOME`, `XDG_CONFIG_HOME`, `CLAUDE_JOB_DIR`,
#     `CLAUDE_PROJECT_DIR`, plus valid space-separated names from
#     `SYG_EPG_TRUSTED_VARS` — in a single-statement command (`_SINGLE_STATEMENT`)
#     with no `${…=…}` expansion and no assignment of that name (`_ASSIGNED_VARS`))
#     outside `/dev`, `/proc`, `/sys`, or `/dev/null` itself; every other
#     variable target, process substitution, expansions with operators, globs,
#     `..`, and device, proc, or sys paths fail closed. A heredoc opener anywhere
#     in the raw command also disables variable-target and relative-target trust,
#     and the raw-text assignment scan stays unanchored as defense in depth
#     against the lib split disagreeing with bash (it over-denies a word merely
#     containing `read NAME`, e.g. a jq `.thread HOME`).
#   - Redirect parser and fail-closed forms: one redirect parser scans every
#     word of the segment (`int(digits)` on at most 9 digits normalises `01`,
#     `001` to fd 1; a leading digit run longer than 9 fails the redirect match
#     and hits the unparsed `>`/`<` rule); on fd 1, `>|`, `<>`, `<&`, `>&` with
#     a `$`/backtick/`'`/`"` target, `&>`/`&>>` to a non-file target, a dangling
#     redirect with no target word (including `>|` split by the tokenizer), or
#     any word containing `>` or `<` outside the redirect grammar fails closed.
#   - Substitutions and the legacy `> /dev/null` exemption: process substitution
#     (`<(` or `>(`) anywhere in the raw command disables both file-sink and
#     downstream selector allowances, and command substitution (`$(` or
#     backtick) disables general file-sink allowance; for `stdout_sent_off_transcript`,
#     both fall back to the legacy `> /dev/null` exemption
#     (`_stdout_discarded_to_devnull`; its `require_stderr_sink` form, used by
#     jq sinks, demands an explicit fd-2 sink there too, closing the exemption's
#     stdout-only form for jq).
#   - Quoted redirects: raw commands matching `(['"\\])[0-9]*&?>` fail closed
#     in `stdout_sent_off_transcript` (returning False without the `/dev/null`
#     fallback, because quote stripping in `_tokens` cannot distinguish a
#     quoted `'>'` or `'>x'` operand from a redirect).
#   - Relative targets: plain relative targets resolve against the hook input's
#     `.cwd` via `os.path.realpath`, failing closed when `.cwd` is missing, not
#     absolute, or fails resolution, when `command_pipelines` yields more than
#     one pipeline, when the command contains `cd` or `pushd`, when any
#     pipeline segment's command word (by basename, after leading `NAME=value`
#     assignments and unwrapped runners) is `eval`, `source`, or `.`, or when the
#     raw command contains any `<<` (not `<<<`), including arithmetic shifts.
#   - Downstream stdout redirects: downstream selector allowance stops when an
#     earlier downstream segment is a transcript `tee` or carries an fd-1
#     redirect (`>`-family on fd 1, `&>`, or a dangling `>`).
#   - Downstream side channels: every segment between the dump and the selector
#     must be a pure transform from `_is_pure_transform`'s allowlist — the
#     set and its option constraints live in that one docstring. sed, awk,
#     dd, xargs, parallel, any shell, any interpreter and jq are not in the
#     set, so each kills the allowance; shape-based, so a harmless
#     `sed 's/x/y/'` between the dump and the selector denies too.
#   - jq stderr: for `jq` file sinks, the allowance applies only when stdout is
#     sent off the transcript AND fd 2 is also sent to a file target or
#     `/dev/null` in the same segment (`2>/dev/null`, `2>f`, `&>f`, `>f 2>&1`,
#     tracked last-writer-wins with `2>&1` resolving to wherever fd 1 points at
#     that moment) — a stdout-only `> /dev/null` no longer suffices, because jq
#     error text (values from a deliberate `.K|tonumber` / `fromjson` failure)
#     reaches the transcript on fd 2, so the legacy `> /dev/null` exemption is
#     closed for jq sinks (non-jq commands keep it); `jq` filters containing
#     bareword `debug`, `stderr`, `input_filename`, `error`, `halt_error`,
#     `$__loc__`, or `$__prog_args` always skip the file-sink allowance
#     (including `> /dev/null`) because those builtins write values to stderr.
#   - Exception handling: allowance helpers (`is_file_target`,
#     `stdout_sent_off_transcript`, `is_transcript_tee`, `_has_fd1_redirect`,
#     `_has_eval_or_source`), `_SINGLE_STATEMENT`, `_TRUSTED_TARGET_VARS`, and
#     `_ASSIGNED_VARS` fail closed on any exception; unexpected errors out of
#     the scanner core propagate through `cli_runner.py` and fail closed under
#     `run.sh` (`events.json` `"onFailure": "block"`).
#   - Accepted gaps: a trusted directory variable's value set outside the
#     command and a symlinked absolute file target are trusted
#     (`ln -s /dev/stderr /tmp/x; env > /tmp/x`),
#     and a later `cat f` of that file in a separate segment is unseen;
#     `env -i` / `env -i CMD` and `printenv NAME` keyed reads are allowed by
#     design.
# Double-quoted command substitutions and backtick spans are surfaced as
# commands by `lib/shell_quotes.py` (`command_pipelines`) and blocked. Heredoc
# bodies written to a file (`cat > f <<EOF`) are stripped as data by
# `command_pipelines` (unless fed to a stdin-script shell or inside an executed
# substitution span), so guard-shaped text inside a written file passes. An
# unquoted heredoc body's `$(env)` is read as a command, as elsewhere.
# A bash array initialization like `scrub=(env …)` is parsed
# as a parenthesized subshell, so an array whose literal elements start with
# `env`/`printenv` blocks the assignment (observed on real fleet tooling in
# replay; lib/shell_quotes-level classification, follow-up filed).
#
# Bypass: put `SYG_ALLOW_ENV_PRINT=1` anywhere in the bypassed segment's own
# words when a full environment or secret-file dump is explicitly intended.
#
# Deny channel: delivers via stderr + exit 2, same as the repo's other Bash guards.
# Fail-open on missing jq/python3. Unexpected core errors propagate through
# cli_runner.py and block under run.sh (events.json "onFailure": "block").
# Batch mode (SYG_EPG_BATCH=1): internal batch/verdict-record affordance for the probe and
# tooling (production wiring never sets SYG_EPG_BATCH); reads NDJSON payloads on stdin and
# emits one `<rc><TAB><base64(stderr-text)>` record line per input payload on stdout (exit 0;
# stderr text is base64-encoded because jq-file deny messages embed filter and file text that
# may contain newlines or tabs, while env-dump deny messages embed only a fixed command word).
# Batch mode still ignores scanner return codes (fails open on a scanner crash), unlike the
# production single-payload path through cli_runner.py.

set -uo pipefail

command -v jq >/dev/null 2>&1 || exit 0
command -v python3 >/dev/null 2>&1 || exit 0

TRUSTED_VARS="${SYG_EPG_TRUSTED_VARS:-}"

# Pure-bash admission: no pipe, so no SIGPIPE-vs-pipefail interaction — the
# pipeline form could fail OPEN when grep -q's early exit killed a large
# printf mid-write. A here-string is not needed; =~ reads the variable.
# The command words are lowercase only; secret file names count in any case.
_ADMIT_RE='(^|[^A-Za-z0-9_])(env|printenv|set|jq)([^A-Za-z0-9_]|$)|\.[eE][nN][vV]([^A-Za-z0-9_]|$)|[._][nN][eE][tT][rR][cC]([^A-Za-z0-9_]|$)|\.([pP][eE][mM]|[kK][eE][yY]|[pP]12|[pP][fF][xX]|[pP]8|[jJ][kK][sS]|[kK][eE][yY][sS][tT][oO][rR][eE]|[pP][pP][kK])([^A-Za-z0-9_]|$)|(^|[^A-Za-z0-9_])[iI][dD]_([rR][sS][aA]|[eE][dD]25519|[eE][cC][dD][sS][aA]|[dD][sS][aA])([^A-Za-z0-9]|$)|\.[sS][sS][hH]/'
_SECRET_BASE_RE='\.[eE][nN][vV]|^[._][nN][eE][tT][rR][cC](\.|$)|\.([pP][eE][mM]|[kK][eE][yY]|[pP]12|[pP][fF][xX]|[pP]8|[jJ][kK][sS]|[kK][eE][yY][sS][tT][oO][rR][eE]|[pP][pP][kK])\*?$|^[iI][dD]_([rR][sS][aA]|[eE][dD]25519|[eE][cC][dD][sS][aA]|[dD][sS][aA])'
_SECRET_SSH_RE='(^|/)\.[sS][sS][hH]/(.*/)?([iI][dD]_|[iI][dD][eE][nN][tT][iI][tT][yY]$)'
_SECRET_GLOB_RE='\.[eE][nN][vV]|[._][nN][eE][tT][rR][cC]|\.([pP][eE][mM]|[kK][eE][yY]|[pP]12|[pP][fF][xX]|[pP]8|[jJ][kK][sS]|[kK][eE][yY][sS][tT][oO][rR][eE]|[pP][pP][kK])([^A-Za-z0-9_]|$)|[iI][dD]_([rR][sS][aA]|[eE][dD]25519|[eE][cC][dD][sS][aA]|[dD][sS][aA])|\.[sS][sS][hH]/|\{'

_maybe_secret_path() {
  local p=$1 base
  [ -n "$p" ] || return 1
  p=${p%\*}
  base=${p##*/}
  [[ "$base" =~ $_SECRET_BASE_RE || "$p" =~ $_SECRET_SSH_RE ]]
}

LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib"

# TASK-438 port: the scanner heredoc moved to lib/checks/env-print-guard.py.
# SCAN_SRC is used only by SYG_EPG_BATCH=1 batch mode below (exec'd per
# payload via _batch_entry); the single-payload path runs check() through
# lib/cli_runner.py.
SCAN_SRC="$LIB_DIR/checks/env-print-guard.py"

if [ "${SYG_EPG_BATCH:-}" = "1" ]; then
  _RAW_LINES=()
  mapfile -t _RAW_LINES 2>/dev/null || exit 0
  _total="${#_RAW_LINES[@]}"
  [ "$_total" -gt 0 ] || exit 0

  # EXTRACT phase: one interpreter spawn parses NDJSON lines from fd 3 (NUL-framed)
  # and emits NUL-framed `status NUL command NUL cwd NUL` records on stdout.
  _EXT=()
  mapfile -d '' _EXT < <(
    SYG_LIB_DIR="$LIB_DIR" python3 -I "${SYG_PY_CACHE_ARG:--B}" -c '
import json, sys
for raw in open(3, "rb").read().split(b"\0")[:-1]:
    try:
        obj = json.loads(raw.decode("utf-8"))
        if not isinstance(obj, dict):
            sys.stdout.buffer.write(b"F\0\0\0")
            continue
        ti = obj.get("tool_input")
        if ti is None or ti is False:
            cmd = ""
        elif not isinstance(ti, dict):
            sys.stdout.buffer.write(b"F\0\0\0")
            continue
        else:
            cv = ti.get("command")
            if cv is None or cv is False:
                cmd = ""
            elif not isinstance(cv, str):
                # Documented divergences from single-path jq -r:
                # 1. jq stringifies non-string command values; batch treats non-string
                #    command as out-of-contract input (the probe never sends one) and
                #    emits the F marker (per-payload fail-open).
                # 2. Ill-formed JSON or lone-surrogate UTF-8 encode errors (caught by
                #    the outer per-payload except) fail open per payload via F without
                #    aborting later payloads in the batch (jq replaces lone surrogates
                #    with U+FFFD).
                sys.stdout.buffer.write(b"F\0\0\0")
                continue
            else:
                cmd = cv
        cwv = obj.get("cwd")
        cwd = cwv if isinstance(cwv, str) else ""
        cmd = cmd.replace("\0", "").rstrip("\n")
        cwd = cwd.replace("\0", "").rstrip("\n")
        out_rec = b"O\0" + cmd.encode("utf-8") + b"\0" + cwd.encode("utf-8") + b"\0"
    except Exception:
        out_rec = b"F\0\0\0"
    sys.stdout.buffer.write(out_rec)
' 3< <(printf '%s\0' "${_RAW_LINES[@]}") 2>/dev/null
  )

  # Admission loop: F -> allow; O -> existing _ADMIT_RE check. If the extract record
  # count does not equal _total * 3 (batch-level extract failure or framing mismatch),
  # fail open with all-allow records for the whole flush rather than shifting verdicts.
  _ADMITTED_FLAG=()
  _ADMITTED_PAIRS=()
  _ext_len="${#_EXT[@]}"
  if [ "$_ext_len" -ne $((_total * 3)) ]; then
    for ((_i = 0; _i < _total; _i++)); do
      printf '0\t\n'
    done
    exit 0
  fi
  for ((_i = 0; _i < _total; _i++)); do
    _base=$((_i * 3))
    if [ "${_EXT[$_base]}" = "O" ]; then
      cmd="${_EXT[$((_base + 1))]}"
      cwd="${_EXT[$((_base + 2))]}"
      if [ -n "$cmd" ] && [[ "$cmd" =~ $_ADMIT_RE ]]; then
        _ADMITTED_FLAG[_i]=1
        _ADMITTED_PAIRS+=("$cwd" "$cmd")
      else
        _ADMITTED_FLAG[_i]=0
      fi
    else
      _ADMITTED_FLAG[_i]=0
    fi
  done

  # SCAN phase: one interpreter spawn executes the module source (fd 4) and
  # then calls its _batch_entry per NUL-framed (cwd, command) pair of admitted
  # payloads (fd 3), emitting NUL-framed base64(REASON + "\n") per admitted
  # payload on stdout (empty if allowed). __name__ is injected as a non-main
  # token so the module's own `if __name__ == "__main__"` guard stays dormant
  # inside exec — the explicit _batch_entry() call after the exec is the ONE
  # real entry, not a second one (under "__main__" the module self-invoked
  # inside exec and its sys.exit aborted the pair). __file__ is injected into
  # the exec globals so the module's guarded lib bootstrap resolves.
  _SCAN_OUT=()
  if [ "${#_ADMITTED_PAIRS[@]}" -gt 0 ]; then
    mapfile -d '' _SCAN_OUT < <(
      SYG_EPG_SCAN_SRC="$SCAN_SRC" SYG_EPG_TRUSTED_VARS="$TRUSTED_VARS" python3 -I "${SYG_PY_CACHE_ARG:--B}" -c '
import base64, fcntl, os, sys, tempfile
sys.stdout.flush()
saved_out = os.dup(1)
with open(4, "rb") as _f4:
    scanner_src = _f4.read().decode("utf-8")
with open(3, "rb") as _f3:
    raw_pairs = _f3.read().split(b"\0")[:-1]
for idx in range(0, len(raw_pairs), 2):
    cwd_s = raw_pairs[idx].decode("utf-8")
    cmd_b = raw_pairs[idx + 1] + b"\n"
    os.environ["SYG_EPG_CWD"] = cwd_s
    r_fd, w_fd = os.pipe()
    if len(cmd_b) > 32768:
        try:
            fcntl.fcntl(w_fd, fcntl.F_SETPIPE_SZ, len(cmd_b) + 4096)
            os.write(w_fd, cmd_b)
            os.close(w_fd)
        except Exception:
            os.close(r_fd)
            os.close(w_fd)
            try:
                if len(cmd_b) > 1048576:
                    raise ValueError("above pipe-max-size")
                with tempfile.TemporaryFile() as _tf:
                    _tf.write(cmd_b)
                    _tf.flush()
                    _tf.seek(0)
                    r_fd = os.dup(_tf.fileno())
            except Exception:
                os.write(saved_out, b"\0")
                continue
    else:
        os.write(w_fd, cmd_b)
        os.close(w_fd)
    cap_r, cap_w = os.pipe()
    if len(cmd_b) > 32768:
        try:
            fcntl.fcntl(cap_w, fcntl.F_SETPIPE_SZ, len(cmd_b) + 4096)
        except Exception:
            os.close(cap_r)
            os.close(cap_w)
            try:
                if len(cmd_b) > 1048576:
                    raise ValueError("above pipe-max-size")
                with tempfile.TemporaryFile() as _ctf:
                    cap_r = os.dup(_ctf.fileno())
                    cap_w = os.dup(_ctf.fileno())
            except Exception:
                os.close(r_fd)
                os.write(saved_out, b"\0")
                continue
    if r_fd != 3:
        os.dup2(r_fd, 3)
        os.close(r_fd)
    os.dup2(cap_w, 1)
    if cap_w != 1:
        os.close(cap_w)
    crashed = False
    try:
        fresh_globals = {"__name__": "syg_epg_batch", "__builtins__": __builtins__,
                    "__file__": os.environ["SYG_EPG_SCAN_SRC"]}
        exec(compile(scanner_src, "<env-print-guard>", "exec"), fresh_globals)
        fresh_globals["_batch_entry"]()
    except SystemExit as exc:
        if exc.code not in (None, 0):
            crashed = True
    except Exception:
        crashed = True
    finally:
        try:
            sys.stdout.flush()
        except Exception:
            pass
        os.dup2(saved_out, 1)
        try:
            os.close(3)
        except OSError:
            pass
    try:
        os.lseek(cap_r, 0, os.SEEK_SET)
    except OSError:
        pass
    with os.fdopen(cap_r, "rb") as _cf:
        out_b = _cf.read()
    reason_b = b"" if crashed else out_b.replace(b"\0", b"").rstrip(b"\n")
    if reason_b:
        b64_b = base64.b64encode(reason_b + b"\n")
    else:
        b64_b = b""
    os.write(saved_out, b64_b + b"\0")
' 3< <(printf '%s\0' "${_ADMITTED_PAIRS[@]}") 4< "$SCAN_SRC" 2>/dev/null
    )
  fi

  # Record composition: walk payload index order interleaving pre-admission allows
  # with scan results. A missing scan result (batch-level scan failure) fails open
  # to an allow record (`0<TAB>`), mirroring single-path `|| exit 0`; probe anchors
  # catch any drift.
  _scan_idx=0
  _scan_len="${#_SCAN_OUT[@]}"
  for ((_i = 0; _i < _total; _i++)); do
    if [ "${_ADMITTED_FLAG[$_i]}" -eq 1 ]; then
      if [ "$_scan_idx" -lt "$_scan_len" ] && [ -n "${_SCAN_OUT[$_scan_idx]}" ]; then
        printf '2\t%s\n' "${_SCAN_OUT[$_scan_idx]}"
      else
        printf '0\t\n'
      fi
      _scan_idx=$((_scan_idx + 1))
    else
      printf '0\t\n'
    fi
  done
  exit 0
fi

INPUT=$(cat 2>/dev/null) || exit 0
[ -n "$INPUT" ] || exit 0

COMMAND=$(printf '%s' "$INPUT" | jq -r '.tool_input.command // empty' 2>/dev/null) || exit 0
if [ -z "$COMMAND" ]; then
  # No command: the Read or Grep tool on a secrets file (shape 3). events.json
  # runs this wrapper on Read|Grep (no `runner: python`), so the basename test
  # keeps python off the path for every other read/grep. It must admit every
  # name secret_file_reads.secret_file knows, in any letter case; check() decides.
  _M=()
  # On jq failure, _M stays empty and the case below falls through to exit 0.
  mapfile -d '' _M < <(
    printf '%s' "$INPUT" | jq -j '
      if .tool_name == "Read" then
        "Read\u0000" + ((.tool_input.file_path // "") | tostring) + "\u0000"
      elif .tool_name == "Grep" then
        "Grep\u0000" + ((.tool_input.output_mode // "") | tostring) + "\u0000"
        + ((.tool_input.path // "") | tostring) + "\u0000"
        + ((.tool_input.glob // "") | tostring) + "\u0000"
      else empty end
    ' 2>/dev/null
  )
  case "${_M[0]:-}" in
    Read)
      if _maybe_secret_path "${_M[1]:-}"; then
        exec python3 -I "${SYG_PY_CACHE_ARG:--B}" "$LIB_DIR/cli_runner.py" checks/env-print-guard <<<"$INPUT"
      fi
      ;;
    Grep)
      case "${_M[1]:-}" in
        "" | files_with_matches | count) exit 0 ;;
      esac
      if _maybe_secret_path "${_M[2]:-}" \
        || [[ "${_M[3]:-}" =~ $_SECRET_GLOB_RE ]] \
        || [[ "${_M[2]:-}" =~ (^|/)\.[sS][sS][hH]/?$ && -n "${_M[3]:-}" ]]; then
        exec python3 -I "${SYG_PY_CACHE_ARG:--B}" "$LIB_DIR/cli_runner.py" checks/env-print-guard <<<"$INPUT"
      fi
      ;;
  esac
  exit 0
fi
[[ "$COMMAND" =~ $_ADMIT_RE ]] || exit 0

exec python3 -I "${SYG_PY_CACHE_ARG:--B}" "$LIB_DIR/cli_runner.py" checks/env-print-guard <<<"$INPUT"
