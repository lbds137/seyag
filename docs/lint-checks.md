# Lint checks by kind of change

Each check reads the whole repo or a whole file set, so it can fail on a change no feature probe covers. A spec's gate list names the rows that match its unit, and a worker runs those files directly, never the suite.

| The change touches | Run |
|---|---|
| any shell file | `tests/shell-syntax.probe.sh`; the driver also runs `plugins/seyag/bin/shellcheck-gate -S warning` |
| a file in `tests/`, or a hook probe | `tests/pipe-early-exit.probe.sh` |
| a Python file | `tests/shell-syntax.probe.sh`, `tests/json-line-readers.probe.sh` |
| Python started from a file under `plugins/` | `tests/python-isolation.probe.sh` |
| an environment setting, or the files that read one | `python3 tests/config-reference.py --check`, `tests/config-env.probe.sh` |
| a probe that runs a tool from `plugins/seyag/bin/`, or a hook through `run.sh` | `tests/config-hermeticity.probe.sh` |
| a new or renamed hook or tool | `tests/hook-wiring.probe.sh`, `tests/docs-coverage.probe.sh` |
| a new or renamed skill or rule file | `tests/docs-coverage.probe.sh` |
| a skill | `tests/skill-body-cap.probe.sh`, `tests/skill-name-lint.probe.sh` |
| rules, CLAUDE.md or a skill description | `plugins/seyag/bin/lines-check --check` |
| a file over 1,500 lines, or a new shared mechanism | `plugins/seyag/bin/homes-check` |
| a surface listed in `docs/harness-parity.md` | `plugins/seyag/bin/parity-matrix-lint --diff-base origin/main --pr-body FILE` |
| the changelog | `tests/changelog-format.probe.sh` |
| a task in `backlog/` | `bash tests/store-lint.sh` (after committing) |
| any tracked text | `tests/coupling-lint.probe.sh` |
