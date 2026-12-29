---
id: TASK-627
title: 'env-print-guard: env-file reads it does not see'
status: Done
assignee: []
created_date: '2026-12-27T19:36:00Z'
updated_date: '2026-12-29T21:06:00Z'
labels: []
dependencies: []
priority: medium
ordinal: 627000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Shape 3 (0.12.19) knows env files by name and a fixed set of printers. Unseen: rg, sed, awk, the Grep tool, a path held in a variable, .netrc and key files.
<!-- SECTION:DESCRIPTION:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
#987 review L3: a downstream printer is excused as a consumer (cat .env | less, | more, | tac, | nl, | column -t, | awk 1, | tr a a).
Shipped in PR #1022: extracted shape 3 into `plugins/seyag/hooks/lib/secret_file_reads.py` (`#987` L10), added `bat`/`batcat`, `rg`, `sed`/`gsed`, `awk`/`gawk`/`mawk`/`nawk`, `grep --include`, `.netrc`/`_netrc` and private key files, per-command variable expansion (shape 2 and shape 3), the `Grep` tool (wired on `Read|Grep` with basename fast path, `#987` r2 L-g), downstream printer passthrough (`#987` L3), `_stdout_redirected_away` `>&` fix (`#987` L4), and `jq` case/example alignment (`#987` L5). `sed` value redaction applies strictly to single-command full-line `s` scripts on env files only.
<!-- SECTION:NOTES:END -->
