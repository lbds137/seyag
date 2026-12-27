"""Per-command approval tokens.

A guard's block text tells the session to put `NAME=1` in front of a command
the owner approved. The token then counts for that command only:

  - the pipeline it prefixes a stage of: `NAME=1 rm -r x`, `env NAME=1 rm -r x`,
    `NAME=1 sudo rm -r x`, `NAME=1 find . -name y | xargs rm`;
  - the commands inside a wrapper it prefixes: `NAME=1 bash -c '...'`,
    `NAME=1 eval ...`.

The same text anywhere else in the command approves nothing: another command
of a chain, a comment, a quoted string, another program's argument, an
`export`, or a bare assignment on its own.
"""

import shlex

from shell_quotes import command_pipelines, unwrap_runners, wrapped_command_strings


def own_prefix(raw):
    """The words of one simple command that come before its program word:
    its assignments and runner words (`env`, `sudo`, `xargs`, ...)."""
    argv, _ = unwrap_runners(raw)
    return raw[: len(raw) - len(argv)]


def key(pipeline):
    """A hashable form of one `command_pipelines` pipeline."""
    return tuple(tuple(raw) for raw in pipeline)


def approved_pipelines(text, assignment):
    """The pipelines of `text`, as `key()` values, that `assignment` (the whole
    word, e.g. "SYG_ALLOW_RM=1") approves."""
    approved = set()
    if assignment not in text:
        return approved
    for pipeline in command_pipelines(text):
        if not any(assignment in own_prefix(raw) for raw in pipeline):
            continue
        approved.add(key(pipeline))
        joined = " | ".join(shlex.join(raw) for raw in pipeline)
        for inner in wrapped_command_strings(joined):
            approved.update(key(p) for p in command_pipelines(inner))
    return approved


def unapproved(hits, text, assignment):
    """`hits` (dicts carrying the `pipeline` they were found in, as
    `delete_commands.analyze` builds them) without those `assignment` approves."""
    approved = approved_pipelines(text, assignment)
    if not approved:
        return hits
    return [h for h in hits if key(h["pipeline"]) not in approved]
