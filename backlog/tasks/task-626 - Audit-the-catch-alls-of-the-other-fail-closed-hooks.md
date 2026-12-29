---
id: TASK-626
title: Audit the catch-alls of the other fail-closed hooks
status: Done
assignee: []
created_date: '2026-12-27T19:36:00Z'
labels: []
dependencies: []
priority: medium
ordinal: 626000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
0.12.19 lets an exception out of check() block for fail-closed hooks, and removed the catch-alls in the recursive-rm, discard, force-push and push-tree judges. The other fail-closed hooks' own catch-alls are unaudited. A missing module or a SyntaxError still fails open by design (lib/fail_closed.py).
<!-- SECTION:DESCRIPTION:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
Audited all 8 remaining `"onFailure": "block"` hooks in `plugins/seyag/hooks/events.json` (leaving the 4 already audited in `a690d0a1` untouched):
- `publish-gate`: removed `) || exit 0` exit swallow (`publish-gate.sh`), removed `except Exception: return None` in `parse_github_remote_url`, narrowed `git_run` to `(OSError, subprocess.SubprocessError)`, updated header comment.
- `env-print-guard`: removed `command_pipelines` catch-all returning `""`, removed `@_fail_closed(None)` on `detect_secret_file_print`, `@_fail_closed(False)` on `secret_print_reaches_transcript`, and `@_fail_closed(False)` on `_is_pure_transform`; narrowed `_CWD` to `OSError`; routed the single-payload Bash path in `env-print-guard.sh` through `lib/cli_runner.py checks/env-print-guard` so fork and bundle modes both fail closed; kept fail-closed allowance helpers intact.
- `pr-merge-review-check`: removed catch-alls in `scan_invocations` `sub_view`, `deep_wrapper_args`, `extract` (`scan_invocations` and `root_sub_merge`), and `check` (`extract`); narrowed `json.loads` to `ValueError`; kept top-level `_SYG_LIBS_LOADED` fallback, advisory `pr_claim_diff` fallback, and fail-closed `cd_affects_merge`/`heredoc_bodies_inert` catch-alls; updated `pr-merge-review-check.sh` header comment.
- `pr-body-ref-gate`: removed catch-alls in `_find_body_file_flag` (plus dead `_FB_LONG_RE`/`_FB_SHORT_RE`), `_command_view`, and `_has_gh_pr_short_flag`; relayed `SYG_HOOK_FAIL_CLOSED`-listed non-{0,2} exits in `pr-body-ref-gate.sh` instead of falling through to the bash fallback; updated comments.
- `session-url-gate` and `push-bypass-guard`: added `except SyntaxError: return allow` ahead of `except Exception:` on lazy imports and judgment blocks so a half-saved lib stays fail-open per `lib/fail_closed.py`; narrowed `json.loads` to `ValueError`; updated stale comments.
- `private-term-guard`: wrapper already propagates errors; removed `except Exception: return None, False` in shared `lib/outbound.py` `_gh_wrapper_argv`.
- `upstream-submission-guard`: check module already propagates; removed `except Exception: return None` in `lib/upstream_guard_lib.py` `parse_github_remote_url`, narrowed `git_run` to `(OSError, subprocess.SubprocessError)`, updated header comment.
- `lib/fail_closed.py` (`#987 round 2 L-d`): clarified module docstring on top-level `_load` (fail-open) vs lazy imports inside `check()` (fail-closed except `SyntaxError`).
<!-- SECTION:NOTES:END -->

## Final Summary

<!-- SECTION:FINAL_SUMMARY:BEGIN -->
Closed the fail-open catch-alls across all 8 previously unaudited fail-closed hooks (`publish-gate`, `env-print-guard`, `pr-merge-review-check`, `pr-body-ref-gate`, `session-url-gate`, `push-bypass-guard`, `private-term-guard`, `upstream-submission-guard`), aligned fork/bundle crash handling for `env-print-guard` and `pr-body-ref-gate`, kept `SyntaxError` fail-open in `session-url-gate` and `push-bypass-guard`, and clarified `lib/fail_closed.py`'s docstring (`#987 round 2 L-d`).
<!-- SECTION:FINAL_SUMMARY:END -->
