"""subagent-alias-notice check module.

`check(payload_text)` adds context (never a block) to an Agent call whose
subagent model setting leads to a model id that is not a Claude id. The wrapper
hooks/subagent-alias-notice.sh and the bundle runner both call it. Returns
`(rc, stdout, stderr)`; rc is always 0. Any exception -> (0, "", "").

The order of the reads, the once-per-caller marker and the texts are in the
wrapper's header. The agent definition lookup (`_definition`) matches the
frontmatter `name`, never the filename.

No top-level side effects: importing this module runs nothing.
"""

import json
import os
import re
import time

import json_fields
import model_id

ALIAS_VARS = {
    "opus": "ANTHROPIC_DEFAULT_OPUS_MODEL",
    "sonnet": "ANTHROPIC_DEFAULT_SONNET_MODEL",
    "haiku": "ANTHROPIC_DEFAULT_HAIKU_MODEL",
    "fable": "ANTHROPIC_DEFAULT_FABLE_MODEL",
}
SUBAGENT_VAR = "CLAUDE_CODE_SUBAGENT_MODEL"
FORCE_VAR = "CLAUDE_CODE_SUBAGENT_MODEL_FORCE"
BUILTIN_MODEL = {
    "claude-code-guide": "haiku",
    "web-fetch": "haiku",
    "statusline-setup": "sonnet",
}
SILENT = (0, "", "")
MAX_FILES = 500
MAX_FRONTMATTER_BYTES = 65536
PRUNE_AFTER_SECS = 14 * 86400


def _valid_id(value):
    """The state-key shape handback-live-task-gate.py validates (bare id
    characters, and not one of the dot names)."""
    return bool(re.fullmatch(r"[A-Za-z0-9._-]+", value)) and value not in (".", "..")


_QUOTED_END_RE = re.compile(r"(?:[ \t]*|[ \t]+#.*)\Z")


def _scalar(value):
    """A frontmatter value: a quoted value ends at the next same quote when
    only whitespace or a ` #comment` follows; otherwise one pair of matching
    outer quotes is stripped, or for an unquoted value a trailing ` #comment`
    is cut."""
    v = value.strip()
    if v[:1] in ("\"", "'"):
        end = v.find(v[0], 1)
        if end != -1 and _QUOTED_END_RE.match(v, end + 1):
            return v[1:end]
    if len(v) >= 2 and v[0] == v[-1] and v[0] in "\"'":
        return v[1:-1]
    return v.split(" #", 1)[0].strip()


def _frontmatter(path):
    """(name, model) from a file's top-level frontmatter, or None when the file
    has no frontmatter block or no closing `---` within the read cap. A key
    that is absent comes back as None (the model as "" when empty)."""
    try:
        with open(path, "rb") as f:
            raw = f.read(MAX_FRONTMATTER_BYTES)
    except OSError:
        return None
    text = raw.decode("utf-8", "replace")
    if text.startswith("\ufeff"):
        text = text[1:]
    lines = [ln.rstrip("\r") for ln in text.split("\n")]
    if not lines or lines[0].rstrip() != "---":
        return None
    end = None
    for i in range(1, len(lines)):
        if lines[i].rstrip() == "---":
            end = i
            break
    if end is None:
        return None
    name = None
    model = None
    for ln in lines[1:end]:
        if not ln or ln[0] in (" ", "\t") or ":" not in ln:
            continue
        key, _, value = ln.partition(":")
        key = key.rstrip()
        if key == "name" and name is None:
            name = _scalar(value)
        elif key == "model" and model is None:
            model = _scalar(value)
    return name, model or ""


def _md_files(folder, budget):
    """(path, subfolder parts) for each *.md under `folder`, sorted, links to
    directories not followed. `budget` is a one-item list holding the files
    still allowed; it is shared across folders and drawn down as files are
    yielded."""

    def walk(d, parts):
        if budget[0] <= 0:
            return
        try:
            entries = sorted(os.listdir(d))
        except OSError:
            return
        for entry in entries:
            p = os.path.join(d, entry)
            if os.path.islink(p) and os.path.isdir(p):
                continue
            if os.path.isdir(p):
                yield from walk(p, parts + [entry])
            elif entry.endswith(".md") and os.path.isfile(p):
                if budget[0] <= 0:
                    return
                budget[0] -= 1
                yield p, parts

    yield from walk(folder, [])


def _find_in(folder, wanted, plugin=None, budget=None):
    """(True, model) for the first file under `folder` whose id is `wanted`,
    else None. Plain match: the frontmatter name. Plugin match: the plugin
    name, the subfolders, then the frontmatter name, joined with ':'. A
    `budget` list is shared with the caller; None gives this folder its own
    MAX_FILES."""
    if budget is None:
        budget = [MAX_FILES]
    for path, parts in _md_files(folder, budget):
        fm = _frontmatter(path)
        if fm is None or fm[0] is None:
            continue
        name, model = fm
        if plugin is None:
            ident = name
        else:
            ident = ":".join([plugin] + parts + [name])
        if ident == wanted:
            return True, model
    return None


def _project_chain(cwd):
    """The directories whose .claude/agents count, nearest first: from cwd up
    to the first one holding .git (that one included); with no .git above, only
    cwd. An empty list when cwd is not a directory."""
    if not isinstance(cwd, str) or not os.path.isdir(cwd):
        return []
    start = os.path.abspath(cwd)
    cur = start
    chain = []
    while True:
        chain.append(cur)
        if os.path.exists(os.path.join(cur, ".git")):
            return chain
        parent = os.path.dirname(cur)
        if parent == cur:
            return [start]
        cur = parent


def _plugin_definition(wanted):
    """Only this plugin: its root's agents folder, ids built from its name."""
    root = os.environ.get("CLAUDE_PLUGIN_ROOT")
    if not root:
        here = os.path.realpath(__file__)  # .../hooks/lib/checks/<name>.py
        root = os.path.dirname(os.path.dirname(os.path.dirname(os.path.dirname(here))))
    try:
        with open(os.path.join(root, ".claude-plugin", "plugin.json"), "rb") as f:
            plugin_name = json.loads(f.read().decode("utf-8", "replace")).get("name")
    except Exception:
        return None
    if not isinstance(plugin_name, str) or not plugin_name:
        return None
    return _find_in(os.path.join(root, "agents"), wanted, plugin=plugin_name)


def _definition(subagent_type, cwd):
    """(found, model) for the agent definition of `subagent_type`. found is
    False when no definition matched; model is "" when the match has none."""
    if ":" in subagent_type:
        hit = _plugin_definition(subagent_type)
    else:
        hit = None
        budget = [MAX_FILES]
        for d in _project_chain(cwd):
            hit = _find_in(os.path.join(d, ".claude", "agents"), subagent_type, budget=budget)
            if hit is not None:
                break
        if hit is None:
            config_dir = os.environ.get("CLAUDE_CONFIG_DIR")
            if not config_dir:
                home = os.environ.get("HOME", "")
                config_dir = os.path.join(home, ".claude") if home else ""
            if config_dir:
                hit = _find_in(os.path.join(config_dir, "agents"), subagent_type, budget=budget)
    if hit is None:
        return False, ""
    return hit


def _emit(text):
    out = json_fields.dumps({
        "hookSpecificOutput": {
            "hookEventName": "PreToolUse",
            "additionalContext": text,
        }
    })
    return (0, out + "\n", "")


def _prune_callers(parent, keep):
    """Remove the sibling caller folders under `parent` (not `keep`) whose
    mtime is over PRUNE_AFTER_SECS old: their regular files, then the folder.
    Links are never followed, and every error is ignored."""
    cutoff = time.time() - PRUNE_AFTER_SECS
    try:
        with os.scandir(parent) as entries:
            for entry in entries:
                try:
                    if entry.name == keep or not entry.is_dir(follow_symlinks=False):
                        continue
                    if entry.stat(follow_symlinks=False).st_mtime >= cutoff:
                        continue
                    with os.scandir(entry.path) as inner:
                        for f in inner:
                            try:
                                if f.is_file(follow_symlinks=False):
                                    os.unlink(f.path)
                            except OSError:
                                pass
                    os.rmdir(entry.path)
                except OSError:
                    pass
    except OSError:
        pass


def _claim(sid, aid, key):
    """The once-per-caller marker. True when this call should warn, False when
    an earlier call already warned for this caller and alias, None when no
    marker can be kept (an id missing or invalid, or the state folder cannot
    be written): warn without one. A new caller folder prunes the old ones."""
    if not _valid_id(sid) or (aid and not _valid_id(aid)):
        return None
    caller = sid + ("." + aid if aid else "")
    state_base = os.environ.get("XDG_STATE_HOME") or os.path.join(
        os.environ.get("HOME", ""), ".local", "state")
    parent = os.path.join(state_base, "seyag", "subagent-alias-notice")
    state_dir = os.path.join(parent, caller)
    try:
        os.makedirs(parent, exist_ok=True)
    except OSError:
        return None
    try:
        os.makedirs(state_dir)
    except FileExistsError:
        pass
    except OSError:
        return None
    else:
        _prune_callers(parent, caller)
    try:
        fd = os.open(os.path.join(state_dir, key), os.O_CREAT | os.O_EXCL | os.O_WRONLY, 0o600)
    except FileExistsError:
        return False
    except OSError:
        return None
    os.close(fd)
    return True


def _check(payload_text):
    env = os.environ
    names = list(ALIAS_VARS.values()) + [SUBAGENT_VAR]
    if not any(model_id.is_other_model(env.get(n, "")) for n in names):
        return SILENT
    payload = json.loads(payload_text)
    payload = json_fields.normalize_surrogates(payload)
    if not isinstance(payload, dict) or payload.get("tool_name") != "Agent":
        return SILENT
    tool_input = payload.get("tool_input")
    if not isinstance(tool_input, dict):
        return SILENT

    raw_type = tool_input.get("subagent_type")
    sub_type = raw_type.strip() if isinstance(raw_type, str) else ""
    if not sub_type:
        sub_type = "general-purpose"
    if sub_type == "fork":
        return SILENT

    raw_model = tool_input.get("model")
    call_model = raw_model.strip() if isinstance(raw_model, str) else ""
    sub_value = env.get(SUBAGENT_VAR, "").strip()
    force = env.get(FORCE_VAR, "").strip() == "1"

    if force:
        value, source = sub_value, SUBAGENT_VAR
        if not value:
            return SILENT
    elif call_model:
        value, source = call_model, "the call"
    else:
        found, model = _definition(sub_type, payload.get("cwd"))
        if found and model:
            value, source = model, "the agent definition"
        elif not found and sub_type in BUILTIN_MODEL:
            value, source = BUILTIN_MODEL[sub_type], "the built-in agent's own default"
        elif not found and sub_type in ("Explore", "Plan"):
            return SILENT
        elif found or sub_type in ("general-purpose", "claude"):
            value, source = sub_value, SUBAGENT_VAR
            if not value:
                return SILENT
        else:
            return SILENT

    force_note = ""
    if force and call_model:
        force_note = (' The model named in the call ("' + call_model
                      + '") is ignored: CLAUDE_CODE_SUBAGENT_MODEL_FORCE is on.')

    resolved = model_id.strip_suffix(value).lower()
    if resolved == "inherit":
        return SILENT
    if resolved == "best":
        resolved = "opus"
    if resolved in ALIAS_VARS:
        var = ALIAS_VARS[resolved]
        real = env.get(var, "").strip()
        if not model_id.is_other_model(real):
            return SILENT
        key = resolved
        text = ('subagent-alias-notice: this subagent\'s model is "' + resolved
                + '" (from ' + source + '), and in this session "' + resolved
                + '" maps to "' + real + '" through ' + var
                + ', which is not a Claude model id. If the work needs a Claude model, do not send it this way. '
                + 'If the mapping is intended, carry on. Shown once to each caller for "' + resolved + '".')
    else:
        if source != SUBAGENT_VAR or not model_id.is_other_model(value):
            return SILENT
        key = "subagent-variable"
        text = ('subagent-alias-notice: this subagent takes its model from CLAUDE_CODE_SUBAGENT_MODEL, which is "'
                + value + '", not a Claude model id. If the work needs a Claude model, do not send it this way. '
                + 'If the setting is intended, carry on. Shown once to each caller.')
    text += force_note

    sid = json_fields.s(payload.get("session_id"))
    aid = json_fields.s(payload.get("agent_id"))
    claimed = _claim(sid, aid, key)
    if claimed is False:
        return SILENT
    return _emit(text)


def check(payload_text):
    try:
        return _check(payload_text)
    except Exception:
        return SILENT
