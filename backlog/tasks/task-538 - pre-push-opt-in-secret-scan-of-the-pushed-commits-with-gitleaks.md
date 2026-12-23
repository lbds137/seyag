---
id: TASK-538
title: 'pre-push: opt-in secret scan of the pushed commits with gitleaks'
status: Done
assignee:
  - seyag
created_date: '2026-12-22T14:17:00Z'
updated_date: '2026-12-23T13:34:00Z'
labels:
  - hooks
  - probes
dependencies: []
priority: medium
type: feature
ordinal: 538000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
An opt-in layer in `plugins/seyag/git-hooks/pre-push` that runs gitleaks over what a push sends and refuses a push that carries a secret. The owner picked it on 2026-12-22. Searched the repo and the store for gitleaks, trufflehog, secret scan and credential scan: today only the going-public skill (a manual history scan) and `security-sweep` (GitHub alerts, after the push) cover secrets.

Requested shape:
- A knob, for example `SYG_PRE_PUSH_SECRET_SCAN`: a path to a gitleaks config, or 1 for the default rules. Unset is off. It is read from the environment or the user's config.toml only; a project's `.claude/seyag.toml` can neither turn it off nor name another config (same treatment as `SYG_PRIVATE_TERMS_FILE`).
- Public and private repos alike, before the repo's own pre-push.
- Scan only the pushed commits, with the range `lib/prepush_scan.py` already works out. A new ref on a remote with no tracking refs scans its whole history.
- A hit blocks and names the commit, file, line and rule, never the value, and says how to clear it (amend, or an allowlist entry for a false positive).
- With the knob set, a missing gitleaks, an unreadable config or a gitleaks error refuses the push with the reason. By report gitleaks exits 1 for hits and for some errors, so `--exit-code N` is needed to tell them apart.

To settle in the spec:
- Whether an inline `gitleaks:allow` or a repo's `.gitleaksignore` may excuse a commit. Leaning no (`--ignore-gitleaks-allow`): otherwise the commit being judged can excuse itself.
- The allowlist for this repo's own fixtures: the requester found 5 default-rule hits in its history, all under `tests/` (config-env, zai-usage and safe-worktree-clean probes).

Reported by the requester with gitleaks 8.30.1, not re-measured here: 1.5 to 1.8 s for one commit, 2.0 to 3.6 s for 30 on a loaded machine. Planted fake keys for five services and a plain password line were caught; a password inside a postgres URL was not caught by the default rules.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 With the knob unset the hook runs no gitleaks and its output is unchanged
- [x] #2 With the knob set, a planted fake key in a pushed commit refuses the push in a public and in a private repo; the message names commit, file, line and rule and never the value
- [x] #3 Only commits the push sends are scanned; a secret already on the remote does not block
- [x] #4 Knob set and gitleaks missing, its config unreadable or a scan error: the push is refused with that reason, told apart from a hit
- [x] #5 A project .claude/seyag.toml cannot turn the scan off or change its config
- [x] #6 This repo's own test fixtures pass the scan, and a probe row covers each case above
<!-- AC:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
Shipped in #900 (8acf5d67). Follow-up: TASK-560 (the public-repo scan still honours a grafts file).
<!-- SECTION:NOTES:END -->
