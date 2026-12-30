"""Per-command approval tokens.

A guard's block text tells the session to put `NAME=1` in front of a command
The owner approved. The token then counts for that command only:

  - the pipeline it prefixes a stage of: `NAME=1 rm -r x`, `env NAME=1 rm -r x`,
    `NAME=1 sudo rm -r x`, `NAME=1 find . -name y | xargs rm`;
  - the commands inside a wrapper it prefixes: `NAME=1 bash -c '...'`,
    `NAME=1 eval ...`.

The same text anywhere else in the command approves nothing: another command
of a chain, a comment, a quoted string, another program's argument, an
`export`, or a bare assignment on its own. Repeated assignments of the same
variable follow bash's last-assignment-wins rule.
"""

from shell_quotes import command_pipelines, strip_redirections, unwrap_runners


def own_prefix(raw, unwrapped=None):
    """The words of one simple command that come before its program word:
    its assignments and runner words (`env`, `sudo`, `xargs`, ...)."""
    if unwrapped is None:
        unwrapped, _ = unwrap_runners(raw)
    return raw[: max(0, len(raw) - len(unwrapped))]


def prefix_approves(prefix, assignment):
    """True when `prefix` leaves `assignment` (e.g. "SYG_ALLOW_RM=1") active
    for the command, scanning left to right so the last assignment wins."""
    if not assignment or "=" not in assignment:
        return False
    name = assignment.split("=", 1)[0] + "="
    approved = False
    for w in prefix:
        if w.startswith(name):
            approved = w == assignment
    return approved


def carries_bypass(raw, assignment, *, unwrapped=None, argv=None, require_program=True):
    """True when `raw` carries `assignment` in its own prefix (as
    `unwrap_runners` reads it, before `_past_env_operands`) and, when
    `require_program` is True, runs a program rather than only redirections."""
    if not assignment:
        return False
    if unwrapped is None:
        unwrapped, _ = unwrap_runners(raw)
    if require_program and (not unwrapped or not strip_redirections(unwrapped if argv is None else argv)):
        return False
    return prefix_approves(own_prefix(raw, unwrapped), assignment)


def pipeline_approved(pipeline, assignment):
    """True when any stage of `pipeline` carries `assignment` in its own prefix."""
    return any(carries_bypass(raw, assignment) for raw in pipeline)


def marked_pipelines(text, assignment, body_spans=True):
    """Return `(pipeline, approved)` pairs for `text` tagged by occurrence."""
    if not assignment or assignment not in text:
        return [(p, False) for p in command_pipelines(text, body_spans)]
    return command_pipelines(text, body_spans, mark=lambda p: pipeline_approved(p, assignment))


def unapproved(hits, text, assignment):
    """`hits` (dicts carrying `pipeline_index` and `pipeline`, as
    `delete_commands.analyze` builds them) without those `assignment` approves."""
    if not hits or not assignment or assignment not in text:
        return hits
    tagged = marked_pipelines(text, assignment)
    approved_idx = {i for i, (_, ok) in enumerate(tagged) if ok}
    if not approved_idx:
        return hits
    return [
        h for h in hits
        if (h["pipeline_index"] not in approved_idx
            if "pipeline_index" in h
            else not any(ok and p == h["pipeline"] for p, ok in tagged))
    ]
