---
id: TASK-286
title: 'api-credit: trim per-call Python startup (lazy imports, pre-parser dispatch)'
status: To Do
assignee: []
created_date: '2026-11-29T12:12:00Z'
labels:
  - bin
  - api-credit
  - test-speed
dependencies: []
priority: low
ordinal: 286000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
`tests/api-credit.probe.sh` (48.0 s in the duration table; 37.6 s measured 2026-11-29 at load ~1) has no probe-side speedup: it is CPU-bound (`time`: real 37.6 s, user+sys 37.7 s), with no sleep or timeout gap over 1.6 s in a PS4/EPOCHREALTIME trace, and its 255 `python3 api-credit` calls are 220 distinct command lines. The repeats are state transitions (idempotence, TTL cache, the 20-way concurrency case), not redundant fixture builds. About 28 s of the run is those calls at roughly 135 ms each.

Measured split of one `hook` call on Python 3.14.6, local: about 25 ms interpreter start, about 20 ms compiling the 1799-line script (a `__main__` script is never bytecode-cached), and about 20 ms for `_colorize` (on 3.14, building any `argparse.ArgumentParser` imports `_colorize` -> `dataclasses` -> `inspect`, even with `color=False`). `tempfile`, `subprocess`, `zoneinfo`, `hashlib` and `urllib.parse` add roughly 20 ms more. The ceiling is about 40 ms per call, 25 to 30 percent of the probe (about 10 s), plus a little on real `hook` and `statusline` calls. Those are already cheap in practice: the ledger hook pre-filters in bash, and `bin/statusline` caches its call.

Candidate shapes: lazy-import the modules only some subcommands need; dispatch `hook` and `statusline` before the parser is built, with `--help`, unknown-argument and exit-code behaviour kept identical; or move the body into an importable sibling module so its bytecode is cached. CI runs ubuntu-latest's python3, which may predate 3.14, so the `_colorize` part may be a local-only saving; check the runner's version first.

Acceptance: the unchanged probe prints the same `ok:` lines; `hooks/api-credit-ledger.probe.sh` and the statusline probe stay green; the before/after user+sys is recorded, measured interleaved.
<!-- SECTION:DESCRIPTION:END -->
