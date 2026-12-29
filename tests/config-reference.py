#!/usr/bin/env python3
"""Generate and check docs/config.md against plugins/seyag/config/knobs.tsv and plugin code."""

import argparse
import os
import re
import stat
import sys
from pathlib import Path

# Add any new environment variable prefix or exact name scanned in plugins/ here.
# Not scanned: variables that the Claude Code or Antigravity harness, git, gh, the shell or XDG
# define and seyag only reads (CLAUDE_PROJECT_DIR, CLAUDE_PLUGIN_ROOT, CLAUDE_JOB_DIR, CLAUDE_CODE_*,
# CLAUDE_PID, ANTIGRAVITY_APP_DATA_DIR, ANTIGRAVITY_CONVERSATION_ID, ANTHROPIC_BASE_URL,
# ANTHROPIC_AUTH_TOKEN, ANTHROPIC_API_KEY, GIT_COMMON_DIR, GIT_CONFIG_GLOBAL, GH_*, XDG_*, CDPATH,
# HOME), and helper plumbing a hook sets on the same command line that starts its helper (CWD,
# PT_STATE, LIVE_ROOTS, HT_TRANSCRIPT). Any other environment read in plugins/ uses a prefix below,
# never a generic name such as ROOT. The exact
# names above that come from those systems are listed because seyag honours them as overrides.
# A name must appear literally somewhere in a scanned file; a name built at runtime ("SYG_ALLOW_$x", prefix + k) needs a literal mention (a comment is enough) or it escapes the parity check.
SCAN_PREFIXES = (
    "SYG_",
    "CLAUDE_USAGE_",
    "ZAI_",
    "PLUGIN_RELEASE_",
    "PRICE_TABLE_",
    "SECURITY_SWEEP_",
    "RAILWAY_OPS_",
    "CONTEXT_AUDIT_",
    "LINES_CHECK_",
    "OPENROUTER_",
    "CC_ROUTE_",
    "PR_CI_WAIT_",
    "TZUROT_ALLOW_",
)
SCAN_EXACT_NAMES = (
    "CLAUDE_PROJECTS_DIR",
    "CLAUDE_SESSION_ARCHIVE",
    "SESSION_LEDGER",
    "SEYAG_KEYS_BIN",
    "CLAUDE_VERSIONS_DIR",
    "CLAUDE_PLUGIN_REGISTRY",
    "ANTHROPIC_ADMIN_API_KEY",
    "CLAUDE_CONFIG_DIR",
)
# Mirrors config-env.sh's _SYG_CFG_PROJECT_EXEC alongside the _CMD suffix class (pinned by tests/config-env.probe.sh case (o5)).
EXEC_REFUSED_EXTRA = ("SYG_STATUSLINE_ZAI_USAGE",)
# Mirrors config-env.sh's _SYG_CFG_PROJECT_SECURE (pinned by tests/config-env.probe.sh case (w)): the credential-store, billing/lane and worktree-cleanup knobs (including the worktree auto-removal set).
SECURE_REFUSED_EXTRA = (
    "SYG_KEYS_NAME",
    "SYG_KEYS_WITH_KEY",
    "ZAI_AUTH_TOKEN",
    "SYG_CREDIT_WHEN",
    "SYG_CREDIT_ROUTE",
    "SYG_WORKTREE_BRANCH_RE",
    "SYG_WORKTREE_BRANCH_REWRITE",
    "SYG_WORKTREE_LOCK_AGE_MIN",
    "SYG_WORKTREE_BACKUP_ALLOW_VOLATILE",
    "SYG_WORKTREE_BACKUP_KEEP_DAYS",
    "SYG_WORKTREE_BACKUP_PRUNE",
    "SYG_WORKTREE_REGENERABLE",
    "SYG_WORKTREE_BASE",
    "SYG_WORKTREE_ELIGIBLE_REASONS",
    "SYG_WORKTREE_PR_CHECK",
    "SYG_WORKTREE_KEEP_FILE",
    "SYG_WORKTREE_ROOTS",
    "SYG_WORKTREE_STEER",
)

GROUPS = (
    "guards",
    "stop-gates",
    "session",
    "statusline",
    "usage",
    "credit",
    "pr",
    "worktrees",
    "release",
    "routing",
    "misc",
)
SCOPES = ("user", "internal", "command")
VALID_FLAGS = ("-", "envonly", "path", "host", "envonly path")
MAX_DESCRIPTION_LEN = 220
# A knobs.tsv default with this prefix is plain prose: rendered unbackticked, prefix dropped.
PROSE_PREFIX = "prose:"
# knobs.tsv's growth cap: the number of scope=user rows must equal N, so a new user
# setting raises N (with its reason) in the same diff and a removed one lowers it.
CEILING_RE = re.compile(r"^# user-ceiling: (\d+) \(reason: (.*)\)$")
# Near-miss spellings (`#user-ceiling:`, `# User-Ceiling :`) are claimed as ceiling
# lines and reported malformed, not read as a plain comment then "missing".
CEILING_PREFIX_RE = re.compile(r"^#\s*user-ceiling\s*:", re.IGNORECASE)
# Review low #644(4), disposition DECIDED (this note, not a CI change): the ceiling
# check is self-consistent per tree — user_count must exactly equal the declared
# ceiling (over and under both error). It cannot see a stale-branch merge: the
# automerge job pins the HEAD SHA CI judged, not the base, so a rebase merge of a
# branch CI judged at an older base can land main with the ceiling one off from its
# user rows (two same-value bumps three-way-merge clean). Detection already exists:
# the push-to-main probes run reports it after the fact (red main), the same gap
# class as the release-notes check (.github/workflows/probes.yml's header), and this
# check's over-error names the fix — raise the ceiling to the actual count.
# Prevention (a ruleset or workflow-flow change) stays deferred while that workflow
# file is under active change traffic.

NAME_RE = re.compile(
    r"\b(?:"
    + "|".join(re.escape(p) for p in SCAN_PREFIXES)
    + r")[A-Z0-9_]*[A-Z0-9]\b|\b(?:"
    + "|".join(re.escape(n) for n in SCAN_EXACT_NAMES)
    + r")\b"
)


def scan_plugins(root: Path) -> dict[str, set[str]]:
    plugins_dir = root / "plugins"
    seyag_dir = plugins_dir / "seyag"
    knobs_path = (seyag_dir / "config" / "knobs.tsv").resolve()
    readers: dict[str, set[str]] = {}
    if not plugins_dir.is_dir():
        return readers

    for dirpath, dirnames, filenames in os.walk(plugins_dir, followlinks=False):
        dirnames[:] = sorted(d for d in dirnames if d != "__pycache__")
        for fname in sorted(filenames):
            if fname.endswith(".md") or fname.endswith(".probe.sh"):
                continue
            fpath = Path(dirpath) / fname
            try:
                st = fpath.lstat()
            except OSError:
                continue
            if not stat.S_ISREG(st.st_mode):
                continue
            if fpath.resolve() == knobs_path:
                continue
            try:
                raw = fpath.read_bytes()
            except OSError:
                continue

            try:
                rel = fpath.relative_to(seyag_dir).as_posix()
            except ValueError:
                rel = fpath.relative_to(plugins_dir).as_posix()

            try:
                text = raw.decode("utf-8")
            except UnicodeDecodeError:
                # Names are ASCII, so replacement characters still leave every name findable.
                print(
                    f"config-reference: warning: {rel} is not valid UTF-8; scanned with replacement characters",
                    file=sys.stderr,
                )
                text = raw.decode("utf-8", errors="replace")

            for match in NAME_RE.finditer(text):
                name = match.group(0)
                # config-env.sh mentions the SCAN_EXACT_NAMES (harness-owned
                # names) only to refuse them — its skip list is pinned against
                # this exact list by tests/config-env.probe.sh case (j) — so it
                # is not a reader and must not appear under "Found in".
                if rel == "hooks/lib/config-env.sh" and name in SCAN_EXACT_NAMES:
                    continue
                # lib/role_head.py names SYG_ROLE_NOTE_MAX_AGE_DAYS only inside DEFAULT_PREAMBLE prose.
                if rel == "lib/role_head.py" and name == "SYG_ROLE_NOTE_MAX_AGE_DAYS":
                    continue
                readers.setdefault(name, set()).add(rel)

    return readers


def load_and_validate_knobs(
    knobs_path: Path, scanned: dict[str, set[str]]
) -> tuple[dict[str, dict[str, str]], list[str]]:
    errors: list[str] = []
    rows: dict[str, dict[str, str]] = {}

    if not knobs_path.is_file():
        errors.append(f"config-reference: missing knobs file {knobs_path}")
        return rows, errors

    try:
        lines = knobs_path.read_text(encoding="utf-8").splitlines()
    except OSError as exc:
        errors.append(f"config-reference: cannot read {knobs_path}: {exc}")
        return rows, errors

    ceiling: int | None = None
    ceiling_seen = False  # a malformed ceiling line was already reported; skip "missing"
    for lineno, raw in enumerate(lines, start=1):
        stripped = raw.strip()
        if CEILING_PREFIX_RE.match(stripped):
            ceiling_seen = True
            match = CEILING_RE.match(stripped)
            if not match or not match.group(2).strip():
                errors.append(
                    f"config-reference: knobs.tsv:{lineno} malformed user-ceiling line (expected '# user-ceiling: N (reason: why the cap is N)')"
                )
            elif ceiling is not None:
                errors.append(f"config-reference: knobs.tsv:{lineno} duplicate user-ceiling line")
            else:
                ceiling = int(match.group(1))
            continue
        if not stripped or stripped.startswith("#"):
            continue
        parts = raw.split("\t")
        if len(parts) != 6:
            row_id = parts[0].strip() if parts and parts[0].strip() else f"line {lineno}"
            errors.append(
                f"config-reference: {row_id} in knobs.tsv:{lineno} has {len(parts)} fields (expected 6)"
            )
            continue
        name, scope, group, default, description, flags = (p.strip() for p in parts)
        if not name:
            errors.append(f"config-reference: line {lineno} in knobs.tsv has empty name")
            continue
        if name in rows:
            errors.append(f"config-reference: {name} has duplicate row in knobs.tsv:{lineno}")
            continue
        if scope not in SCOPES:
            errors.append(
                f"config-reference: {name} in knobs.tsv:{lineno} has invalid scope {scope!r} (expected user, internal or command)"
            )
        if group not in GROUPS:
            errors.append(
                f"config-reference: {name} in knobs.tsv:{lineno} has invalid group {group!r} (expected one of {', '.join(GROUPS)})"
            )
        if not default:
            errors.append(f"config-reference: {name} in knobs.tsv:{lineno} has empty default")
        if default.startswith(PROSE_PREFIX) and not default[len(PROSE_PREFIX):].strip():
            errors.append(f"config-reference: {name} in knobs.tsv:{lineno} has empty prose default")
        if not description:
            errors.append(f"config-reference: {name} in knobs.tsv:{lineno} has empty description")
        elif len(description) > MAX_DESCRIPTION_LEN:
            errors.append(
                f"config-reference: {name} in knobs.tsv:{lineno} description is {len(description)} chars (max {MAX_DESCRIPTION_LEN})"
            )
        if flags not in VALID_FLAGS:
            errors.append(
                f"config-reference: {name} in knobs.tsv:{lineno} has invalid flags {flags!r} (expected '-', 'envonly', 'path', 'host', or 'envonly path')"
            )
        elif scope != "user" and flags != "-":
            errors.append(
                f"config-reference: {name} in knobs.tsv:{lineno} has flags {flags!r} on scope={scope!r} row (non-'-' flags are only valid on scope='user' rows)"
            )

        rows[name] = {
            "name": name,
            "scope": scope,
            "group": group,
            "default": default,
            "description": description,
            "flags": flags,
        }

    user_count = sum(1 for row in rows.values() if row["scope"] == "user")
    if ceiling is None:
        if not ceiling_seen:
            errors.append(
                f"config-reference: knobs.tsv has no '# user-ceiling: N (reason: ...)' line (it has {user_count} scope=user rows)"
            )
    elif user_count > ceiling:
        errors.append(
            f"config-reference: knobs.tsv has {user_count} scope=user rows, over its user-ceiling of {ceiling}: "
            "make the new name internal or command scope, or raise the ceiling in the same diff; the reason should name the row and why a user must set it (not checked)"
        )
    elif user_count < ceiling:
        errors.append(
            f"config-reference: knobs.tsv has {user_count} scope=user rows, under its user-ceiling of {ceiling}: lower the ceiling to {user_count}"
        )

    for name in sorted(scanned):
        if name not in rows:
            by = ", ".join(sorted(scanned[name]))
            errors.append(f"config-reference: {name} read by {by} has no knobs.tsv row")

    for name in sorted(rows):
        if name not in scanned:
            errors.append(
                f"config-reference: {name} in knobs.tsv is stale (not read by any scanned file in plugins/)"
            )

    return rows, errors


def escape_cell(text: str) -> str:
    return text.replace("|", r"\|")


def format_default(default: str) -> str:
    if default == "unset":
        return "unset"
    if default.startswith(PROSE_PREFIX):
        return escape_cell(default[len(PROSE_PREFIX):].strip())
    return f"`{escape_cell(default)}`"


def format_readers(paths: set[str]) -> str:
    return ", ".join(f"`{escape_cell(p)}`" for p in sorted(paths))


def format_config_col(row: dict[str, str]) -> str:
    flag_tokens = set(row["flags"].split()) if row["flags"] != "-" else set()
    if row["name"] in SCAN_EXACT_NAMES or "envonly" in flag_tokens:
        return "env only"
    if (
        row["name"].endswith("_CMD")
        or row["name"] in EXEC_REFUSED_EXTRA
        or row["name"] in SECURE_REFUSED_EXTRA
        or "path" in flag_tokens
        or "host" in flag_tokens
    ):
        return "user only"
    return "user + project"


def render_doc(rows: dict[str, dict[str, str]], scanned: dict[str, set[str]]) -> str:
    prefixes_list = ", ".join(f"`{p}*`" for p in SCAN_PREFIXES)
    exact_list = ", ".join(f"`{n}`" for n in SCAN_EXACT_NAMES)

    env_allows = [
        f"`{name}`"
        for name in sorted(rows)
        if rows[name]["scope"] == "user"
        and name.startswith("SYG_ALLOW_")
        and "envonly" in rows[name]["flags"].split()
    ]
    exception_line = (
        "Exception: the per-command `SYG_ALLOW_*` bypasses of the shell guards are written into the command itself "
        "(for example `SYG_ALLOW_RM=1 rm -r build`), not into settings or a config file; they are listed under "
        "Command-text bypasses below."
    )
    if env_allows:
        if len(env_allows) == 1:
            allow_list, verb, obj, subj = env_allows[0], "is", "it", "it stays"
        elif len(env_allows) == 2:
            allow_list, verb, obj, subj = f"{env_allows[0]} and {env_allows[1]}", "are", "them", "they stay"
        else:
            allow_list = f"{', '.join(env_allows[:-1])}, and {env_allows[-1]}"
            verb, obj, subj = "are", "them", "they stay"
        exception_line += (
            f" {allow_list} {verb} also read from the environment (environment only: no config file can set {obj}), "
            f"so {subj} in the guards table."
        )

    out: list[str] = [
        "# Configuration Reference",
        "",
        "Generated by `tests/config-reference.py --write` from `plugins/seyag/config/knobs.tsv`; do not edit by hand.",
        "",
        "## Scope",
        "",
        f"Every environment variable with prefix {prefixes_list}, plus {exact_list}, found in files under `plugins/` other than `*.md` and `*.probe.sh`. Not listed: variables that the Claude Code harness, `gh`, the shell or XDG define and seyag only reads (for example `CLAUDE_PROJECT_DIR`, `CLAUDE_PLUGIN_ROOT`, `CLAUDE_JOB_DIR`, `CLAUDE_CODE_*`, `ANTHROPIC_BASE_URL`, `ANTHROPIC_AUTH_TOKEN`, `ANTHROPIC_API_KEY`, `GH_*`, `XDG_*`, `HOME`); the listed names from those systems are ones seyag honours as overrides. `Found in` lists every such file that mentions the name, comments included, except `hooks/lib/config-env.sh` for the harness-owned names, which it mentions only to refuse them.",
        "",
        "## How to set a value",
        "",
        "Set user variables in a seyag config file: `${XDG_CONFIG_HOME:-$HOME/.config}/seyag/config.toml` for user scope, or `.claude/seyag.toml` in the project for project scope (project keys win; rules under Config files below):",
        "",
        "```toml",
        'syg_profile = "full"   # sets SYG_PROFILE',
        "```",
        "",
        "To override a config-file value, set the variable in the environment, most often the `env` block of a Claude Code `settings.json` (`~/.claude/settings.json` for user scope, `.claude/settings.json` for project scope, or `.claude/settings.local.json` for local scope; the more specific scope wins). Precedence: environment, then config file, then the built-in default. A `Config` cell of `env only` marks the variables only the environment can set:",
        "",
        "```json",
        "{",
        '  "env": {',
        '    "SYG_PROFILE": "full"',
        "  }",
        "}",
        "```",
        "",
        "A `Config` cell of `user only` marks the variables a project config file cannot set — command-execution knobs, security-material knobs, path-valued and host knobs; they are set in the environment or the user config file only.",
        "When a project `.claude/seyag.toml` turns the opt-in `security` component off (the session-start security-sweep line would have run under the user scope), session start prints one `Security alerts: not checked` line naming the file and the selection knobs it set; the notice is silenced only by dropping `security` from the user scope — no project-scope setting silences it.",
        "",
        exception_line,
        "",
        "## Config files (config.toml)",
        "",
        "An optional TOML file fills in knobs the environment left unset: user `${XDG_CONFIG_HOME:-$HOME/.config}/seyag/config.toml`, then project `${CLAUDE_PROJECT_DIR:-$PWD}/.claude/seyag.toml` (project keys overwrite user keys). The environment wins over both, even when set to the empty string. Keys map mechanically to env names, the key path uppercased with the separators turned into underscores: `claude_usage_week_reserve = 61` and `[claude_usage]` + `week_reserve = 61` both set `CLAUDE_USAGE_WEEK_RESERVE`. A key applies iff its env name is a user-scope row of this registry, does not carry `envonly` (environment-only rows, rendered `env only` in the `Config` column alongside the harness-owned names, cannot be set from any config file), and is not harness-owned; command-execution knobs — names ending `_CMD` and the binary-path knobs the loader lists beside them — the security-material knobs in the loader's `_SYG_CFG_PROJECT_SECURE` list (credential-store, billing/lane and worktree-cleanup names, rendered `user only`), path-valued knobs (registry `path` flag, rendered `user only`), and host knobs (registry `host` flag, rendered `user only`) cannot be set from the project file. Subset per line: blank, full-line comment, `[section]` header, or `key = value` with a quoted string (basic `\"`, escapes `\\\\` `\\\"` `\\t` `\\n` only, or literal `'`), an integer, a float, or `true`/`false` (exported as `1`/`0`); strings and paths must be quoted, and arrays, inline tables, multiline strings and trailing content are unsupported (after a multiline-string opener warning, the string body is skipped to its closing delimiter); a comment may follow a value but not a section header. `SYG_CONFIG=0` disables the loader. A bad file warns on stderr (warnings name file and line; file content is never echoed; name text is bounded (40 characters)) and is skipped, never blocks a hook — and warns again on every hook call. Both project files are trusted once you trust the repo. `.claude/seyag.toml` can set any project-allowed knob, guard bypasses included. The project's `.claude/settings.json` `env` block can set every knob, the `user only` ones too, because it reaches seyag as environment values. The refusals above are therefore not a security boundary against a repo: read both files before you trust one.",
    ]

    for group in GROUPS:
        group_rows = [
            rows[name]
            for name in sorted(rows)
            if rows[name]["scope"] == "user" and rows[name]["group"] == group
        ]
        if not group_rows:
            continue
        out.extend(
            [
                "",
                f"## {group}",
                "",
                "| Name | Default | What it does | Found in | Config |",
                "| --- | --- | --- | --- | --- |",
            ]
        )
        for r in group_rows:
            name_cell = f"`{escape_cell(r['name'])}`"
            default_cell = format_default(r["default"])
            desc_cell = escape_cell(r["description"])
            read_by_cell = format_readers(scanned[r["name"]])
            config_cell = format_config_col(r)
            out.append(f"| {name_cell} | {default_cell} | {desc_cell} | {read_by_cell} | {config_cell} |")

    command_rows = [
        rows[name] for name in sorted(rows) if rows[name]["scope"] == "command"
    ]
    if command_rows:
        out.extend(
            [
                "",
                "## Command-text bypasses",
                "",
                "Read only from the text of the command being run (for example `SYG_ALLOW_RM=1 rm -r build`), never from the environment or a config file; the config loader refuses them as unknown keys.",
                "",
                "| Name | What it does | Found in |",
                "| --- | --- | --- |",
            ]
        )
        for r in command_rows:
            name_cell = f"`{escape_cell(r['name'])}`"
            desc_cell = escape_cell(r["description"])
            read_by_cell = format_readers(scanned[r["name"]])
            out.append(f"| {name_cell} | {desc_cell} | {read_by_cell} |")

    internal_rows = [
        rows[name] for name in sorted(rows) if rows[name]["scope"] == "internal"
    ]
    if internal_rows:
        out.extend(
            [
                "",
                "## Internal names",
                "",
                "| Name | Found in | Note |",
                "| --- | --- | --- |",
            ]
        )
        for r in internal_rows:
            name_cell = f"`{escape_cell(r['name'])}`"
            read_by_cell = format_readers(scanned[r["name"]])
            note_cell = escape_cell(r["description"])
            out.append(f"| {name_cell} | {read_by_cell} | {note_cell} |")

    out.append("")
    return "\n".join(out)


def main(argv: list[str] | None = None) -> int:
    default_root = Path(__file__).resolve().parent.parent
    parser = argparse.ArgumentParser(
        description="Generate or check docs/config.md from plugins/seyag/config/knobs.tsv."
    )
    parser.add_argument(
        "--root",
        type=Path,
        default=default_root,
        help="Repository root directory (default: parent of tests/).",
    )
    mode = parser.add_mutually_exclusive_group(required=True)
    mode.add_argument(
        "--write",
        action="store_true",
        help="Write docs/config.md when knobs.tsv is valid.",
    )
    mode.add_argument(
        "--check",
        action="store_true",
        help="Validate knobs.tsv and check that docs/config.md is up to date.",
    )
    args = parser.parse_args(argv)

    root = args.root.resolve()
    knobs_path = root / "plugins" / "seyag" / "config" / "knobs.tsv"
    doc_path = root / "docs" / "config.md"

    scanned = scan_plugins(root)
    rows, errors = load_and_validate_knobs(knobs_path, scanned)
    if errors:
        for err in errors:
            print(err, file=sys.stderr)
        return 1

    rendered = render_doc(rows, scanned)

    if args.write:
        doc_path.parent.mkdir(parents=True, exist_ok=True)
        doc_path.write_bytes(rendered.encode("utf-8"))
        return 0

    if not doc_path.is_file():
        print(
            "config-reference: docs/config.md is missing; regenerate with python3 tests/config-reference.py --write",
            file=sys.stderr,
        )
        return 1

    try:
        mismatch = doc_path.read_bytes() != rendered.encode("utf-8")
    except OSError as exc:
        print(f"config-reference: cannot read docs/config.md: {exc}", file=sys.stderr)
        return 1

    if mismatch:
        print(
            "config-reference: docs/config.md is out of date with plugins/seyag/config/knobs.tsv; regenerate with python3 tests/config-reference.py --write",
            file=sys.stderr,
        )
        return 1

    return 0


if __name__ == "__main__":
    sys.exit(main())
