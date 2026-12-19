"""Shared parser and inert-value classifier for SYG_BROAD_WALK_MOUNT_DIR.

String operations only (no filesystem access on the configured value: a stat
of a wedged network mount would hang). Shared between
lib/checks/broad-walk-guard.py (which uses mount_dir) and session-start.sh
(which runs this file as a script to surface a set-but-inert value).
"""

import os
import sys


def mount_dir(value):
    """Return the normalized mount directory, or None when value is empty,
    not absolute after expanduser, or normalizes to / or //."""
    if not value:
        return None
    expanded = os.path.expanduser(value)
    if not os.path.isabs(expanded):
        return None
    normalized = os.path.normpath(expanded)
    if normalized in ("/", "//"):
        return None
    return normalized


def inert_reason(value):
    """Return why a non-empty value disables mount watching, or None when
    value is empty or resolves to a watched directory."""
    if not value or mount_dir(value) is not None:
        return None
    if not os.path.isabs(os.path.expanduser(value)):
        return "is a relative path"
    return "resolves to the filesystem root"


if __name__ == "__main__":
    reason = inert_reason(os.environ.get("SYG_BROAD_WALK_MOUNT_DIR", ""))
    if reason is not None:
        print(reason)
    sys.exit(0)
