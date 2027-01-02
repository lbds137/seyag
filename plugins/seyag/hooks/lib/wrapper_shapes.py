"""Wrapper shapes `shell_quotes.wrapped_command_strings` asks about: a shell named by a variable
or glob, `source`/`.` reading stdin or a process substitution, `flock … FILE -c CMD`, and
here-strings. Imports nothing from shell_quotes; the caller passes the wrapper shell names."""
import fnmatch
import re

_SHELL_VARIABLE = re.compile(r"^(?:\$(?:SHELL|BASH)|\$\{(?:SHELL|BASH)(?::-.*)?\})$")
_STDIN_PATHS = ("/dev/stdin", "/dev/fd/0", "/proc/self/fd/0")
_FLOCK_VALUE_LONG = ("--timeout", "--conflict-exit-code")


def is_shell_word(word, shells):
    """True when `word`, as a command, is `$SHELL`/`$BASH` (braced or `:-` defaulted too) or a
    glob with a literal letter whose basename matches one of `shells`."""
    if _SHELL_VARIABLE.match(word):
        return True
    name = word.rsplit("/", 1)[-1]
    if not any(c in name for c in "*?["):
        return False
    if not re.search(r"[A-Za-z]", re.sub(r"\[[^\]]*\]|[*?]", "", name)):
        return False
    return any(fnmatch.fnmatchcase(shell, name) for shell in shells)


def here_strings(argv):
    """The text of each here-string (`<<< word`, `<<<word`) in `argv`."""
    found = []
    for j, word in enumerate(argv):
        opener = re.match(r"^\d*<<<", word)
        if not opener:
            continue
        if word == opener.group(0):
            if j + 1 < len(argv):
                found.append(argv[j + 1])
        else:
            found.append(word[opener.end() :])
    return found


def echoed_text(argv):
    """The arguments `argv` prints when it is `echo`/`printf`, joined, as a list of at most one."""
    if not argv or argv[0].rsplit("/", 1)[-1] not in ("echo", "printf"):
        return []
    args = argv[1:]
    while args and re.match(r"^-[neE]+$", args[0]):
        args = args[1:]
    return [" ".join(args)] if args else []


def source_strings(argv, upstream, following):
    """What `source`/`.` (`argv`) runs from stdin or a process substitution. `upstream` is the
    command piped into it; `following` is the next pipeline, which holds the interior of a
    `<(…)`: `_tokens` leaves `<(` as a `<` word ending `argv` and a `(` operator."""
    args = argv[2:] if argv[1:2] == ["--"] else argv[1:]
    if not args:
        return []
    interior = following[0] if len(following) == 1 else []
    if args == ["<"]:
        return echoed_text(interior)
    if args[0] not in _STDIN_PATHS:
        return []
    if args[-2:] == ["<", "<"]:
        return echoed_text(interior)
    return here_strings(argv) + echoed_text(upstream)


def flock_strings(argv):
    """The command of `flock [options] FILE -c CMD` (`--command`, `--command=CMD`, a `-c`
    cluster), as a list of at most one. Only the word right after FILE counts."""
    j = 1
    while j < len(argv) and argv[j].startswith("-") and argv[j] != "-":
        flag = argv[j]
        j += 1
        if flag == "--":
            break
        if flag.startswith("--"):
            takes_value = flag in _FLOCK_VALUE_LONG
        else:
            # `-w 5`, `-xw 5` take the next word; `-w5` carries its own.
            takes_value = re.match(r"^-[^wE]*[wE]$", flag) is not None
        if takes_value:
            j += 1
    rest = argv[j + 1 :]
    if not rest:
        return []
    if rest[0].startswith("--command="):
        return [rest[0].split("=", 1)[1]]
    if rest[0] == "--command" or re.match(r"^-[A-Za-z]*c$", rest[0]):
        return rest[1:2]
    return []


_SU_VALUE_SHORT = frozenset(("w", "g", "G", "s", "u"))
_SU_VALUE_LONG = ("--whitelist-environment", "--group", "--supp-group", "--shell", "--user")


def su_strings(argv):
    """The `-c` / `--command` / `--session-command` string of `su` or `runuser`,
    allowing GNU-reordered options after `<user>` (stopped at `--`)."""
    j = 1
    while j < len(argv):
        a = argv[j]
        if a == "--":
            break
        if a.startswith("--"):
            if a.startswith(("--command=", "--session-command=")):
                return [a.split("=", 1)[1]]
            if a in ("--command", "--session-command"):
                return argv[j + 1 : j + 2]
            if a in _SU_VALUE_LONG:
                j += 2
                continue
        elif a.startswith("-") and a != "-":
            for idx in range(1, len(a)):
                ch = a[idx]
                if ch == "c":
                    val = a[idx + 1 :]
                    return [val] if val else argv[j + 1 : j + 2]
                if ch in _SU_VALUE_SHORT:
                    if idx + 1 == len(a):
                        j += 1
                    break
        j += 1
    return []


def unwrap_runuser(argv):
    """When `runuser` has `-u`/`--user` and no `-c`/`--command`/`--session-command`
    before `--`, return the trailing command argv (else None)."""
    has_user = False
    j = 1
    while j < len(argv):
        a = argv[j]
        if a == "--":
            return argv[j + 1 :] if has_user else None
        if a.startswith("--"):
            if a in ("--command", "--session-command") or a.startswith(("--command=", "--session-command=")):
                return None
            if a == "--user":
                has_user = True
                j += 2
                continue
            if a.startswith("--user="):
                has_user = True
            elif a in _SU_VALUE_LONG:
                j += 2
                continue
        elif a.startswith("-") and a != "-":
            for idx in range(1, len(a)):
                ch = a[idx]
                if ch == "c":
                    return None
                if ch == "u":
                    has_user = True
                    if idx + 1 == len(a):
                        j += 1
                    break
                if ch in _SU_VALUE_SHORT:
                    if idx + 1 == len(a):
                        j += 1
                    break
        else:
            return argv[j:] if has_user else None
        j += 1
    return None


def sg_strings(argv):
    """The `-c CMD` / `-cCMD` string of `sg [-] [GROUP] -c CMD`. Requires `-c`,
    so `ast-grep`'s `sg scan`/`sg run` never match."""
    j = 1
    if j < len(argv) and argv[j] == "-":
        j += 1
    if j < len(argv) and not argv[j].startswith("-"):
        j += 1
    if j < len(argv):
        if argv[j] == "-c":
            return argv[j + 1 : j + 2]
        if argv[j].startswith("-c") and len(argv[j]) > 2:
            return [argv[j][2:]]
    return []


_SCRIPT_VALUE_SHORT = frozenset(("I", "O", "B", "T", "m", "E", "o"))
_SCRIPT_VALUE_LONG = (
    "--log-in", "--log-out", "--log-io", "--log-timing",
    "--logging-format", "--echo", "--output-limit",
)


def script_strings(argv):
    """The `-c` / `--command` string of `script`, allowing options after the
    typescript filename (stopped at `--`). `-t` takes only an optional attached
    argument, so it never consumes the next word."""
    j = 1
    while j < len(argv):
        a = argv[j]
        if a == "--":
            break
        if a.startswith("--"):
            if a.startswith("--command="):
                return [a.split("=", 1)[1]]
            if a == "--command":
                return argv[j + 1 : j + 2]
            if a in _SCRIPT_VALUE_LONG:
                j += 2
                continue
        elif a.startswith("-") and a != "-":
            for idx in range(1, len(a)):
                ch = a[idx]
                if ch == "c":
                    val = a[idx + 1 :]
                    return [val] if val else argv[j + 1 : j + 2]
                if ch == "t":
                    break
                if ch in _SCRIPT_VALUE_SHORT:
                    if idx + 1 == len(a):
                        j += 1
                    break
        j += 1
    return []


# `-newerXY` and `-D` are intentionally omitted.
_FIND_VALUE_OPTS = frozenset((
    "-name", "-iname", "-path", "-ipath", "-wholename", "-iwholename",
    "-regex", "-iregex", "-lname", "-ilname", "-type", "-xtype", "-perm",
    "-user", "-group", "-uid", "-gid", "-size", "-mtime", "-mmin",
    "-atime", "-amin", "-ctime", "-cmin", "-newer", "-anewer", "-cnewer",
    "-mindepth", "-maxdepth", "-printf", "-fprintf", "-fprint", "-fprint0",
    "-fls", "-fstype", "-inum", "-links", "-samefile", "-context",
))
_FIND_EXEC_OPTS = frozenset(("-exec", "-execdir", "-ok", "-okdir"))


def find_exec_argvs(argv):
    """Inner argv lists of every `-exec`/`-execdir`/`-ok`/`-okdir` action in `find`,
    skipping the values of value-taking find tests so `-name -exec` is not misread."""
    found = []
    j = 1
    while j < len(argv):
        a = argv[j]
        if a in _FIND_VALUE_OPTS:
            j += 2
            continue
        if a in _FIND_EXEC_OPTS:
            inner = []
            j += 1
            while j < len(argv) and argv[j] not in (";", "+"):
                inner.append(argv[j])
                j += 1
            if inner:
                found.append(inner)
        j += 1
    return found


def extra_wrapper_strings(name, argv, recurse):
    """Command strings carried by `su`, `runuser`, `sg`, `script`, or `find -exec`."""
    if name in ("su", "runuser"):
        return su_strings(argv)
    if name == "sg":
        return sg_strings(argv)
    if name == "script":
        return script_strings(argv)
    if name == "find":
        out = []
        for inner in find_exec_argvs(argv):
            out.extend(recurse([[inner]]))
        return out
    return ()
