"""The environment every pre-push check gives the git calls that read what a push sends.

Every pre-push check reads the real objects and the real parents, because a replace
ref or a grafts file could show it a clean stand-in or hide commits the push puts on
the branch. The grafts path cannot exist: git opens a plain /dev/null as a grafts
file and prints a deprecation hint on stderr, which the secret scan takes for a
failed scan. Importing this module runs nothing.
"""

import os

NO_GRAFTS = "/dev/null/none"


def git_env():
    """A copy of this process's environment for a git call that reads what a push sends."""
    return {**os.environ, "GIT_NO_REPLACE_OBJECTS": "1", "GIT_GRAFT_FILE": NO_GRAFTS}
