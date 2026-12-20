---
id: TASK-501
title: A session that says it did not check something must check it
status: Done
assignee: []
created_date: '2026-12-20T16:16:00Z'
updated_date: '2026-12-20T22:22:00Z'
labels: []
dependencies: []
priority: high
ordinal: 501000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Owner rule (2026-12-20, relayed by a peer session): an admission such as 'I have not checked X' must be followed by checking X at once. Build a hook on Stop (closing message) and PreToolUse on AskUserQuestion (question AND every option description; status-claim-cite.sh reads only the question text), also SendMessage and PushNotification. Match first-person admissions: I have not/did not check, verify, look into, trace, read, confirm (contracted forms too); 'not checked by me'; 'I am not sure whether'; close variants. Block once: check it now, then rewrite with the result; removing the sentence without checking is worse. Pass when the sentence names a real blocker (no access, needs the owner's yes, a job still running, a cost needing approval); 'it would take a while' is not one. One core.md line under Evidence and claims if it fits the size limit. Probes red first: 'I haven't checked what happens to memories made from a deleted message.' blocks; a named blocker passes. Generic public wording; ships with its own toggle. Sonnet build, Opus review on the PR.
<!-- SECTION:DESCRIPTION:END -->

## Implementation Notes

Shipped: #810 (0.3.351) and follow-up #813 (0.3.354). Review lows: 6 pinned design; 7 rejected (false positives on the replay); 9 deferred (a probe row through the hooks/run.sh path, carried in the lows file).
