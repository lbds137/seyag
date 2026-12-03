---
id: TASK-201
title: >-
  security-sweep (b): py/weak-sensitive-data-hashing dismissed twice in seyag
  (#4, #5) - structural fix
status: Done
assignee:
  - Seyag B
created_date: '2026-11-26T13:54:00Z'
updated_date: '2026-12-03T14:31:00Z'
labels:
  - security
dependencies: []
priority: low
ordinal: 199000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
TASK-144 rule (b): a rule's second dismissal files a structural fix. Live `security-sweep --json` on this repo (2026-11-26) shows dismissed_by_rule {"py/weak-sensitive-data-hashing": 2}: alerts #4 and #5, both dismissed 2026-10-18 as false positive ("SHA-256 of a random high-entropy API key used only as a cache..."), path plugins/seyag/bin/api-credit; both now carry fixed_at (code moved/changed since).

Options in the skill's order: (1) not test-only, so no paths-ignore; (2) by-design sink: hash the key through a construct CodeQL does not treat as password hashing (e.g. hmac with a fixed label, or hashlib.blake2b keyed) or add a models-as-data barrier; (3) else record an accepted risk (won't fix). Check the current api-credit code first: if the hashing is gone, close as obsolete with the evidence.

Also seen in a consumer repo (not filed here): another rule dismissed 3x as won't fix in a legacy tree; that repo's own session owns it.
<!-- SECTION:DESCRIPTION:END -->

## Final Summary

<!-- SECTION:FINAL_SUMMARY:BEGIN -->
Fixed by #555 (merged 00bcae7d, rebase-merged over #563/#564/#565): the live-cache ident is now HMAC-SHA256 under a fixed public label (bin/api-credit:1058 key, :1120-1121 construction); probe rows pin both ident shapes plus the old-format migration miss->refetch. Folds the two #525 documentation lows (price-table --audit usage; rates_for() covered() back-reference). Framing corrected in review: the ident stores neither input verbatim and carries no confidentiality - offline guessing is impractical only because admin keys are high-entropy, a property of the key, not of this code. CodeQL quietness is structural (hmac has no hashing-operation sink in its python crypto model); runtime-confirmed by the post-merge analyses on main (00bcae7d, 2026-12-03T14:24Z): no open alerts, #4/#5 remain dismissed.
<!-- SECTION:FINAL_SUMMARY:END -->
