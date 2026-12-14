---
id: TASK-286
title: 'api-credit: trim per-call Python startup (lazy imports, pre-parser dispatch)'
status: Done
assignee: []
created_date: '2026-11-29T12:12:00Z'
updated_date: '2026-12-14T09:26:00Z'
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

## Final Summary

<!-- SECTION:FINAL_SUMMARY:BEGIN -->
Shipped in PR #748 (`712e3c8f`, cloud suite `b286-927f59dab5-20261214T090950Z` 170/170 green, `claude[bot]` PASS `927f59da`):
- Moved subcommand-specific stdlib imports (`argparse`, `fcntl`, `glob`, `hmac`, `re`, `shlex`, `signal`, `subprocess`, `tempfile`, `decimal`, `urllib.parse`, `zoneinfo`) into their call sites in `plugins/seyag/bin/api-credit`, keeping core imports, `config_env`, and top-level `_CACHE_ID_KEY` intact.
- Added pre-parser fast path (`_fast_parse_args` / `_parse_args_argparse`) in `main()` for canonical `hook`, `statusline`, `balance`, `daily`, and `calibrate` calls, bypassing `argparse` and Python 3.14's `_colorize`/`dataclasses`/`inspect` import chain on both local 3.14.6 and `ubuntu-26.04` CI while keeping full `argparse` fallback parity for `--help`, abbreviations, `--`, and invalid args.
- Interleaved 3-pair `user+sys` on unchanged `tests/api-credit.probe.sh` (byte-identical 149 `ok:` lines; Python 3.14.6): Pair 1 `45.868s -> 31.219s` (`-31.9%`), Pair 2 median `45.084s -> 30.271s` (`-32.9%`), Pair 3 `43.335s -> 29.288s` (`-32.4%`); mean `44.762s -> 30.259s` (`-14.503s`, `-32.4%`). `hooks/api-credit-ledger.probe.sh` and `tests/statusline.probe.sh` green.
- Added probe cases `43f` (`#722` low 2 covering failure cache hit), `45a` (CLI parser fallback parity), and `45b` (positive-controlled `-X importtime` pin); folded all four `#722` carried lows.
<!-- SECTION:FINAL_SUMMARY:END -->
