---
id: TASK-351
title: >-
  render cap: don't count the fixed preamble against role content; echo preamble
  deltas
status: Done
assignee: []
created_date: '2026-12-04T13:12:00Z'
labels: []
dependencies: []
priority: medium
ordinal: 350000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
The rendered-size cap counts the SYG_ROLE_PREAMBLE_FILE override's fixed text together with the role file's own content, so one preamble edit can silently tip every near-cap role over the cap at once. Observed 2026-12-04 on a deployment using an override: a +278-byte line-2 edit pushed two roles from under-cap to 10018/10112 rendered; the fleet ROLE-SIZE check caught it hours later, and nothing at edit time echoed the cost (the preamble is edited as a plain file, outside claude-role's write path).

Fix direction (either or both):
- Cap the role-owned content and account for the preamble separately: render cap applies to the role file's own text; the preamble's rendered size is reported beside it (size output, stamp output, and the fleet ROLE-SIZE row show both numbers). A fixed machine header should not compete with role content for the same budget, and a preamble that grows huge should trip its own limit (e.g. a preamble cap or a warning past a threshold), not the roles'.
- Echo the delta when the preamble changes: when the rendered size moves because of the preamble file (not the role file), size/stamp output says so ("render includes preamble P: +N since last seen" or similar), so the edit-time silence is closed.

Tests beside the existing role-size probes: cap-count rows with an override preamble present; a near-cap role staying under when the preamble grows but the file does not; the delta echo on a preamble change.
<!-- SECTION:DESCRIPTION:END -->

## Final Summary

<!-- SECTION:FINAL_SUMMARY:BEGIN -->
Shipped: `--size` prints the split of its number (fixed text before the file, due lines, the file) on stderr, and the over-cap warning and the hard-cap refusal name the size of the fixed text. The stdout line is unchanged because outside readers match it whole.

Ruled out: a separate cap for the preamble. The 10,000 is the limit Claude Code puts on the whole hook output, so the preamble has to count. Ruled out: echoing only what changed in the preamble. It needs a state file per role, and a session that starts fresh has never seen the earlier text.
<!-- SECTION:FINAL_SUMMARY:END -->
