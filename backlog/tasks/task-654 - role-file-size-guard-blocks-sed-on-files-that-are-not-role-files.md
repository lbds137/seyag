---
id: TASK-654
title: 'role-file-size-guard blocks some sed -i commands on files that are not role files'
status: Done
assignee:
  - Seyag
created_date: '2026-12-31T15:35:44Z'
updated_date: '2026-12-31T18:40:00Z'
labels: []
dependencies: []
priority: medium
ordinal: 654000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Reproduced at 9f641f46 by feeding the hook sample payloads, with `SYG_ROLE_DIR=<notes>/roles` and role files present:

1. Blocked: `sed -i "s/x/$(date +%Y)/" <notes>/other.md` (a literal path one level above `roles/`). The same command with a fixed script is allowed, and so is the same command on a file outside `<notes>`.
2. Blocked: `f=$(pick); sed -i '/[ab]/d' "$f"`. The message names the sed script as the role file. `/x/d` and `s/[ab]/c/` with the same `"$f"` are allowed, and so is `/[ab]/d` on a literal backlog path.

Cause, from reading the code (no fix tried): in the sed branch of `_eval_writer`, one unresolved file entry makes the guard run `_could_target_role` over all of `args_words`, the sed script and resolved paths included. `_parse_sed_inplace` also returns `args[j:]` as files when it meets an unresolved argument after `-i`, so an unresolved script counts as a file. `_could_target_role` is then true for any word whose folder is an ancestor of the role dir.

Possible direction: leave the script out of the target test, judge resolved paths with `_is_role_candidate`, and keep `_could_target_role` for unresolved operands. TASK-609 is the guard's original card.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 Both commands above are allowed
- [x] #2 An unresolved script on a real role file still blocks
<!-- AC:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
2026-12-31: the sed path now judges only file operands (plus a script word bash could split), and any unresolved argument leaves no sandbox result. A third shape also reproduced and is fixed: `sed -i "/$pat/d" <any file>`. Folded from the #1018 lows: the docs read cap, and the claim about which interpreter writes are judged (a bare `python3 -c` with a literal `open()` passes; run 2026-12-31).
<!-- SECTION:NOTES:END -->
