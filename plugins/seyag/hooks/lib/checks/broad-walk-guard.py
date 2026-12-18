"""broad-walk-guard check module.

`check(payload_text)` reproduces, byte for byte, what hooks/broad-walk-guard.sh
printed and exited before its inline python scan moved here: the jq field reads,
the bypass and walker prefilters, the walker scan itself (the inline body,
verbatim, with the command on fd 3 and CWD in the environment, the old
invocation's contract), and the block text. Fail-open like the old wrapper: no
jq/python3, unparsable input or command, lib import failure -> (0, "", "").
"""

import io
import json
import os
import shutil
import sys
import tempfile

import json_fields

# The directory this machine watches as a network mount (rclone-style), or None
# when none is configured: unset or empty disables mount watching, and a
# relative value, / or // is treated as unset. Read once,
# here, not via resolve() at match time: the value gets the same literal
# normalization the scan applies to command paths (expanduser + normpath, no
# symlink resolution), so a knob spelled through a symlink matches a walk
# spelled the same way. MOUNT_DIR_RESOLVED holds the second spelling a walk
# may carry: realpath of the parent components above the mount root, with the
# leaf kept literal. No realpath of the full knob here on purpose: it would
# lstat the mount at import — bundle mode imports this module per Bash call,
# and a wedged mount would hang the hook in uninterruptible I/O. An envonly
# knob — read from the environment only; the config loader has no
# registration for it.
_MOUNT_VALUE = os.environ.get("SYG_BROAD_WALK_MOUNT_DIR", "")
_MOUNT_EXPANDED = os.path.expanduser(_MOUNT_VALUE)
_MOUNT_NORMALIZED = os.path.normpath(_MOUNT_EXPANDED)
MOUNT_DIR = (
    None if _MOUNT_VALUE == "" or not os.path.isabs(_MOUNT_EXPANDED)
                       or _MOUNT_NORMALIZED in ("/", "//")
    else _MOUNT_NORMALIZED
)
MOUNT_DIR_RESOLVED = (
    None if MOUNT_DIR is None
    else os.path.join(os.path.realpath(os.path.dirname(MOUNT_DIR)),
                      os.path.basename(MOUNT_DIR))
)


def _bare(value):
    """jq's `// empty` in front of the shared `s` read: null AND false yield
    nothing, everything else reads like `jq -r`."""
    return "" if value is None or value is False else json_fields.s(value)


def _fields(payload_text):
    """(cmd, cwd) as the old wrapper's two jq reads produced them. Returns
    None wherever the old wrapper exited 0 (an unparsable payload)."""
    try:
        payload = json.loads(payload_text)
    except Exception:
        return None
    payload = json_fields.normalize_surrogates(payload)
    if not isinstance(payload, dict):
        return None
    tool_input = payload.get("tool_input")
    command = tool_input.get("command") if isinstance(tool_input, dict) else None
    return _bare(command), _bare(payload.get("cwd"))


def _run_scan(cmd, cwd):
    """The moved inline scan: run with the command on fd 3 (its read happens
    once, at body start) and CWD in the environment, the old invocation's
    contract. fd 3 is a temp FILE, like bash's 3<<<"$CMD": a pipe would block
    past 64 KiB. The temp file is unlinked as soon as fd 3 is dup2'd, so a
    SIGKILL mid-judge leaves no path in $TMPDIR; the open fd keeps the inode
    alive for the judge's read. mkstemp and the write sit inside the
    restoring try, so an early error closes the fd, unlinks the temp file,
    restores the saved fd 3, and returns None — the old failure value (the
    caller allows)."""
    try:
        saved_fd3 = os.dup(3)
    except OSError:
        saved_fd3 = None
    fd = None
    tmp_path = None
    saved_stdout = None
    buf = io.StringIO()
    old_stdout = sys.stdout
    old_env = {name: os.environ[name] for name in ("CWD",) if name in os.environ}
    ok = True
    try:
        fd, tmp_path = tempfile.mkstemp(prefix="syg-judge-cmd.")
        os.write(fd, cmd.encode("utf-8", "surrogateescape") + b"\n")
        os.close(fd)
        fd = None
        fd3 = os.open(tmp_path, os.O_RDONLY)
        if fd3 != 3:
            os.dup2(fd3, 3)
            os.close(fd3)
        os.unlink(tmp_path)  # fd 3 keeps the inode alive for the judge's read
        tmp_path = None      # the finally's guarded unlink becomes a no-op
        saved_stdout = os.dup(1)
        sys.stdout = buf
        os.environ["CWD"] = cwd
        # --- the moved inline scan, verbatim (os/sys are this module's own
        # imports; the old body's inline `import os, sys` would make them
        # function-local and unbind the uses above); hooks/lib is already on
        # sys.path (the one-loader contract) ---
        from shell_quotes import command_pipelines, strip_redirections, unwrap_runners

        HOME = os.path.normpath(os.path.expanduser("~"))
        BROAD = {"/", "/home", HOME, os.path.realpath(HOME)}
        CWD = os.environ.get("CWD") or os.getcwd()


        def resolve(path):
            for var in ("${HOME}", "$HOME"):
                if path == var or path.startswith(var + "/"):
                    path = HOME + path[len(var):]
            path = os.path.expanduser(path)
            glob = min((path.find(c) for c in "*?[" if c in path), default=-1)
            if glob >= 0:  # the shell expands it: judge the folder it expands in (/* walks /home too)
                path = os.path.dirname(path[:glob]) or "."
            if not os.path.isabs(path):
                path = os.path.join(CWD, path)
            return os.path.normpath(path)


        def in_mount(path):
            if MOUNT_DIR is None:
                return False
            path = resolve(path)
            return (path == MOUNT_DIR or path == MOUNT_DIR_RESOLVED
                    or path.startswith(MOUNT_DIR + "/")
                    or path.startswith(MOUNT_DIR_RESOLVED + "/"))


        def broad(path):
            return resolve(path) in BROAD or in_mount(path)


        # Per walker: the short and long options that take a SEPARATE value (never a path), and the
        # options that start another command's args, up to a `;` word (fd -x/-X run it per result).
        VALUE_OPTS = {
            "rg": (set("gtTABCmefjMdEr"),
                   {"--glob", "--iglob", "--type", "--type-not", "--max-depth", "--max-count",
                    "--context", "--before-context", "--after-context", "--regexp", "--file",
                    "--threads", "--max-columns", "--encoding", "--replace", "--sort", "--sortr",
                    "--type-add"},
                   set()),
            "grep": (set("ABCmefdD"),
                     {"--include", "--exclude", "--exclude-dir", "--context", "--before-context",
                      "--after-context", "--max-count", "--regexp", "--file"},
                     set()),
            "fd": (set("eEtdxXjSc"),
                   {"--extension", "--exclude", "--type", "--max-depth", "--min-depth", "--exact-depth",
                    "--exec", "--exec-batch", "--threads", "--size", "--changed-within",
                    "--changed-before", "--owner", "--color", "--base-directory", "--search-path"},
                   {"-x", "-X", "--exec", "--exec-batch"}),
        }
        for _alias, _walker in (("egrep", "grep"), ("fgrep", "grep"), ("ugrep", "grep"), ("fdfind", "fd")):
            VALUE_OPTS[_alias] = VALUE_OPTS[_walker]


        def scan(prog, args):
            """(positionals, options) of a walker's args: options as (name, value or None), with a
            value-taking option's value (attached `-C3`/`--context=3`, or the next word) never read
            as a positional. Short clusters split (`-nC 3` is -n, then -C 3). `--` ends options."""
            short_values, long_values, stops = VALUE_OPTS.get(prog, (set(), set(), set()))
            pos, opts = [], []
            i = 0
            while i < len(args):
                a = args[i]
                i += 1
                if a == "--":
                    pos += args[i:]
                    break
                if a.startswith("--"):
                    key, eq, value = a.partition("=")
                    value = value if eq else None
                    if key in long_values and not eq and i < len(args):
                        value, i = args[i], i + 1
                    opts.append((key, value))
                elif a.startswith("-") and a != "-":
                    for j in range(1, len(a)):
                        if a[j] in short_values:
                            value = a[j + 1:] or None
                            if value is None and i < len(args):
                                value, i = args[i], i + 1
                            opts.append(("-" + a[j], value))
                            break
                        opts.append(("-" + a[j], None))
                else:
                    pos.append(a)
                    continue
                if opts and opts[-1][0] in stops:
                    # fd's command runs up to a `;` word (`\;` and `';'` both arrive as `;`), and fd
                    # parses its own args after it; with no `;`, the rest of argv is the command.
                    if ";" not in args[i:]:
                        break
                    i = args.index(";", i) + 1
            return pos, opts

        hits = []
        # With no path operand each walker walks the cwd ("."), except rg fed by a pipe (it reads stdin).
        command = os.fsdecode(open(3, "rb").read()).removesuffix("\n")
        cmds = [(argv, k == 0) for pipeline in command_pipelines(command)
                for k, argv in enumerate(pipeline)]
        for argv, first_in_pipeline in cmds:
            argv, _ = unwrap_runners(argv)  # assignments, sudo/env/timeout 60/nice -n 5/xargs -n 1/...
            if not argv:
                continue
            argv = argv[:1] + strip_redirections(argv[1:])
            prog, args = os.path.basename(argv[0]), argv[1:]
            roots = []
            if prog == "find":
                i = 0
                while i < len(args) and args[i] in ("-H", "-L", "-P"):
                    i += 1
                while i < len(args) and not args[i].startswith(("-", "(", "!")):
                    roots.append(args[i])
                    i += 1
                roots = roots or ["."]
                if "-maxdepth" in args:
                    j = len(args) - 1 - args[::-1].index("-maxdepth")
                    if j + 1 < len(args) and args[j + 1].isdigit() and int(args[j + 1]) <= 2:
                        if int(args[j + 1]) <= 1:  # one readdir, like ls: only the mount root lists it all
                            roots = [r for r in roots if MOUNT_DIR is not None
                                     and (resolve(r) == MOUNT_DIR
                                          or resolve(r) == MOUNT_DIR_RESOLVED)]
                        else:
                            roots = [r for r in roots if in_mount(r)]  # shallow, but still in the mount
            elif prog == "du":
                roots = [a for a in args if not a.startswith("-")] or ["."]
            elif prog in ("fd", "fdfind"):
                pos, opts = scan(prog, args)
                roots = pos[1:]  # the first is the pattern
                roots += [v for k, v in opts if k in ("--search-path", "--base-directory") and v]
                roots = roots or ["."]
            elif prog == "rg":
                pos, opts = scan(prog, args)
                names = {k for k, _ in opts}
                no_pattern = names & {"-e", "--regexp", "-f", "--file", "--files", "--type-list"}
                roots = pos if no_pattern else pos[1:]
                roots = roots or (["."] if first_in_pipeline else [])
            elif prog in ("grep", "egrep", "fgrep", "ugrep"):
                pos, opts = scan(prog, args)
                names = {k for k, _ in opts}
                if names & {"-r", "-R", "--recursive", "--dereference-recursive"}:
                    roots = pos if names & {"-e", "--regexp", "-f", "--file"} else pos[1:]
                    roots = roots or ["."]
            hits += [prog + " " + r for r in roots if broad(r)]

        print("\n".join(hits))
    except Exception:
        ok = False  # the old traceback exit: the caller allows
    finally:
        # Leave the environment and fd 3 as found (the bundle runs
        # other members after this), on EVERY path — an early fd-3 setup error
        # closes the fd, unlinks the temp file, restores the saved fd 3 and
        # returns the failure value below.
        if fd is not None:
            try:
                os.close(fd)
            except OSError:
                pass
        if tmp_path is not None:
            try:
                os.unlink(tmp_path)
            except OSError:
                pass
        if saved_stdout is not None:
            sys.stdout = old_stdout
            os.dup2(saved_stdout, 1)
            os.close(saved_stdout)
        for name in ("CWD",):
            if name in old_env:
                os.environ[name] = old_env[name]
            else:
                os.environ.pop(name, None)
        if saved_fd3 is not None:
            os.dup2(saved_fd3, 3)
            os.close(saved_fd3)
        else:
            try:
                os.close(3)
            except OSError:
                pass
    return buf.getvalue() if ok else None


def check(payload_text):
    allow = (0, "", "")
    if shutil.which("jq") is None or shutil.which("python3") is None:
        return allow
    fields = _fields(payload_text)
    if fields is None:
        return allow
    cmd, cwd = fields
    if not cmd:
        return allow
    if "SYG_ALLOW_BROAD_WALK=1" in cmd:
        return allow
    # Cheap prefilter: nothing to do unless a walking command appears at all.
    if not any(word in cmd for word in ("find", "du", "grep", "rg", "fd")):
        return allow

    hits = _run_scan(cmd, cwd)
    if hits is None:
        return allow
    hits = hits.rstrip("\n")
    if not hits:
        return allow

    indented = "".join("  - " + line + "\n" for line in hits.split("\n"))
    head = "BROAD-WALK GUARD — this walk starts at /, the home folder"
    if MOUNT_DIR is not None:
        head += ", or inside the configured mount directory"
    mount_note = ""
    if MOUNT_DIR is not None:
        mount_note = (
            "The configured directory (SYG_BROAD_WALK_MOUNT_DIR) is a network mount (rclone-style): a walk\n"
            "that reaches it lists the whole share over the network and can wedge the mount. "
        )
    stderr = (
        head + "\n"
        "\n"
        + indented
        + "\n"
        + mount_note
        + "Start the walk where the thing lives instead:\n"
        "  the project folder, or ~/Documents/dev-docs for environment files;\n"
        "  Go modules: ~/go/pkg/mod (missing one: go mod download -json <mod>@<ver>);\n"
        "  mise tools: ~/.local/share/mise; commands on PATH: command -v <name>.\n"
        "If a broad walk is really meant, prefix the command with SYG_ALLOW_BROAD_WALK=1.\n"
    )
    return (2, "", stderr)
