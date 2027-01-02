---
id: TASK-73
title: 'memory-route-gate: new memory files written through Bash bypass the gate'
status: Done
assignee: []
created_date: '2026-11-22T05:50:00Z'
labels:
  - guards
  - memory
dependencies: []
priority: low
ordinal: 73000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Write-time memory routing shipped as `memory-route-gate` (b4f8671, component `memory-route`, on in `full`). It refuses a Write that creates a new file in the memory directory until the frontmatter carries a `why-memory:` line of at least three words, and it prints the doc-audit routing table.

Its header lists a known gap: Bash writes (`printf >`, `tee`, `cp`) do not go through Write. The gap had no tracking entry until now.

Fix: add a Bash-side check for redirections, tee and cp whose target is a new `.md` directly under a memory directory. Reuse the gate's directory resolution, and add probe cases.
<!-- SECTION:DESCRIPTION:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
- Migrated `memory-route-gate` to Python check module `plugins/seyag/hooks/lib/checks/memory-route-gate.py` with thin wrapper `plugins/seyag/hooks/memory-route-gate.sh` and `"runner": "python"` wired under both `Bash` and `Edit|Write|MultiEdit|NotebookEdit` in `plugins/seyag/hooks/events.json`.
- Gated Bash creates targeting a new `.md` (excluding `MEMORY.md`, subdirectories, and existing files) directly inside a resolved memory directory across output redirections (`>`, `>>`, `>|`, `&>`, `&>>`, `1>`, `1>>`, `2>`, `2>>`, `>&file`), `tee`, `cp`, `mv`, and `install`, tracking `cd`/`pushd`/`popd`, shell variables, single-item `for` bindings, `vfiles` staged chains, heredocs, here-strings, command groups, `bash -c`/`sh -c`/`eval`/`flock` wrappers, and command substitutions.
- Added section 16 Bash write cases to `plugins/seyag/hooks/memory-route-gate.probe.sh` and added `memory-route-gate` bundle equivalence and rc-2 Bash/Write block verdict rows to `tests/event-bundle.probe.sh`.
- Updated `docs/hooks.md` and regenerated `docs/harness-coverage.md` and `docs/config.md`.
- Round 2: extracted shared pure stateless Bash content-walk helpers into `plugins/seyag/hooks/lib/bash_content_walk.py` (used by both `role-file-size-guard.py` and `memory-route-gate.py`), cleaned up `memory-route-gate.py` formatting, added builtin redirect judging before state mutations, gated `touch` and `<>` (and fixed non-1/2/& fd handling), exempted `mv` renames of existing memory `.md` files, preserved escaped characters (`\$`, `` \` ``, `\\`, `\\\n`) in unquoted heredocs, added sentinel-based dynamic `echo` evaluation, restored `os.path.exists` for dangling-symlink parity with `[ -e ]`, documented known gaps, and expanded `memory-route-gate.probe.sh` section 17 coverage.
<!-- SECTION:NOTES:END -->
