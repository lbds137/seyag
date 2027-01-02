"""Wrapper shapes `shell_quotes.wrapped_command_strings` asks about: a shell named by a variable
or glob, `source`/`.` reading stdin or a process substitution, `flock … FILE -c CMD`, and
here-strings. Imports nothing from shell_quotes; the caller passes the wrapper shell names."""
import fnmatch
import re

WRAPPER_SHELLS = ("bash", "sh", "zsh", "dash", "ksh")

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
