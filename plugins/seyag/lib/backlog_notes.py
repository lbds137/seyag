"""Shared backlog task-card notes extraction and line-loss counting.

Used by plugins/seyag/bin/backlog-lint (HEAD line-loss check) and
plugins/seyag/hooks/lib/prepush_backlog.py (pre-push notes-drop check).
No top-level side effects.
"""
from collections import Counter

NOTES_BEGIN = "<!-- SECTION:NOTES:BEGIN -->"
NOTES_END = "<!-- SECTION:NOTES:END -->"
NOTES_HEADINGS = ("implementation notes", "notes")


def notes_text(text):
    """The notes text of a card file: between `<!-- SECTION:NOTES:BEGIN -->` and
    `<!-- SECTION:NOTES:END -->` when both markers are present in that order,
    else the lines under the first `## Implementation Notes` or `## Notes`
    heading up to the next `## ` heading or the end; "" when neither shape is
    there."""
    begin = text.find(NOTES_BEGIN)
    end = text.find(NOTES_END)
    if begin != -1 and end != -1 and begin < end:
        return text[begin + len(NOTES_BEGIN):end]
    under = []
    in_notes = False
    for line in text.splitlines():
        if in_notes:
            if line.startswith("## "):
                break
            under.append(line)
        elif line.startswith("## ") and line[3:].strip().casefold() in NOTES_HEADINGS:
            in_notes = True
    return "\n".join(under)


def notes_lines(text):
    """Non-blank lines of a card's notes section, with trailing whitespace stripped."""
    return [line.rstrip() for line in notes_text(text).splitlines() if line.strip()]


def lost_notes_lines(old_text, new_text):
    """Count of non-blank notes-section lines present in old_text (with multiplicity)
    that are missing from new_text. Returns 0 when old_text has no non-blank notes."""
    old_counts = Counter(notes_lines(old_text))
    if not old_counts:
        return 0
    new_counts = Counter(notes_lines(new_text))
    return sum((old_counts - new_counts).values())
