---
id: TASK-373
title: 'brief-fields: reject a .git segment case-insensitively in allowed_paths (.GIT/config on case-insensitive filesystems)'
status: Done
assignee: []
created_date: '2026-12-07T20:20:00Z'
labels:
  - brief-fields
  - security
dependencies: []
priority: medium
ordinal: 373000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
From the #636 review (claude[bot] PASS 7241aedc, low 4), filed rather than carried because it touches security: `allowed_paths` bounds what a runner lets a worker write. #636 (0.3.289) rejects `.git` segments through `case "/$p/" in */.git/*` in `plugins/seyag/bin/brief-fields`, but the match is case-sensitive. `.GIT/config` passes, and on a case-insensitive filesystem (macOS default, some Windows checkouts) it resolves to the git dir.

Fix shape as filed (superseded: `${p,,}` follows the locale, so it was replaced by bracket patterns in #637 round 1; see Final Summary): match the segment against the lowercased path (`${p,,}`) and add a probe row (`.GIT/config` and `a/.Git/x` rejected; `.github` still valid).

Start condition: the next brief-fields PR, or before any runner enforces `allowed_paths` as a write scope, whichever comes first (the same trigger as TASK-370).
<!-- SECTION:DESCRIPTION:END -->

## Final Summary

<!-- SECTION:FINAL_SUMMARY:BEGIN -->
Shipped in 0.3.290. `brief-fields` now matches the `.git` segment case-insensitively with bracket patterns (`dotgit_alias`), not the locale-dependent `${p,,}` the first push used: the #637 review showed `.GIT` lowercasing to `.gıt` under tr_TR (reproduced). `.GIT/config`, `a/.Git/x` and `b/.gIt` are rejected under any locale. On the owner's ruling, the names NTFS and HFS+ resolve to `.git` are rejected too (`git~1`, trailing dots or spaces, a `:` stream, HFS+ ignorable code points, mirroring git's own checks). `.GITHUB/x`, `a/.Gitignore`, `.git.bak/x` and `.git-blame-ignore-revs` stay valid. Probe rows cover mixed case, a Turkish locale and the aliases; each was red on its base, and the purpose canary (restoring `${p,,}`) reddens the locale and alias rows. The rest of the class, 10 other locale-dependent case-folding sites, is TASK-374. The same PR folds #636 review lows 1-3: the delegation skill's Brief fields bullet names the `.`/`.git` and placeholder rules, a comment explains the `item`/`label` duplicate wording (stderr text unchanged), and under `--allowlist` a placeholder command is reported once, as a placeholder only (new probe row; removing the `continue` reddens it).
<!-- SECTION:FINAL_SUMMARY:END -->
