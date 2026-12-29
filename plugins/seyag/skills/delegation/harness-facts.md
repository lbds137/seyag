# Harness facts

Each was seen in a real session. Check the version before relying on one.

**Shell**
- `set -e` is not reliable inside the shell tool. Chain with `&&` and verify by content.
- `eval "$(grep KEY file)"` sets shell variables, not exported ones. Export them (`set -a; …; set +a` for multiple lines, or prefix `export` for one), then check from the child process.
- Backticks inside a double-quoted argument run when the command runs. Use single quotes. Treat such a command as already executed.
- `git show --stat` shortens long paths, so a search over it can miss files. Use `git show --name-only --format=`.
- npm 11 ignores a second key added inside an existing `overrides` object. Delete the stale nested entry from the lockfile, reinstall, and confirm that the audit count moved.
- A test server binds to loopback: `python3 -m http.server PORT --bind 127.0.0.1`. Auto mode refuses one that listens on all interfaces.

**Edit tool**
- A trailing space at the end of `new_string` can be lost. End replacements on a visible character and read the line back.
- `\uXXXX` typed into an edit may land as the character itself. Use `String.fromCodePoint(0x…)` or `\u{…}`, and check the file's code points. Count occurrences with `grep -o … | wc -l`, not `grep -c`.

**Permission rules** (Claude Code 2.1.345, docs and live probes)
- Allow, ask and deny lists add up across all settings files; nothing replaces anything, and any deny wins.
- File rules are written `Edit(path)`. `Write(path)` and `NotebookEdit(path)` match nothing. A bare tool name removes the tool. A `Read` deny also blocks editing that path.
- A `!pattern` can't reopen a folder that a rule blocks as a whole.
- "Read the repo, write only to scratch" is `permissions.blockWritesOutsideWorkingDirectories: true` (2.1.314 or later) with scratch as a working directory and `Edit(//absolute/tree/**)` denied. It does not cover shell writes, so deny the shell too or use the sandbox.
- `//path` is absolute; `/path` in a file passed with `--settings` starts at that file's folder, and in project settings at the main working directory. `/permissions` lists each rule with its source.

**Auto mode** (Claude Code)
- An allow rule matches the start of the command. A leading `cd … &&`, an environment variable, or an extra flag such as `pnpm -s` stops it from matching. Make the allowed command the whole command, and write files in a separate step first: when a compound command is blocked, none of it ran.
- A new rule works at once, without a restart.
- Read the parent key before calling a settings line an allow rule: `permissions.allow` is one, `autoMode.soft_deny` is the opposite.
- The verdict can differ between identical commands. After a block, name it to the owner once and hand over the command. Never reword it to get past the check. An agent can't add its own allow rule.
- Guard authors: offer a way to satisfy the guard's intent before offering an environment-variable escape, which no allow rule can match.
