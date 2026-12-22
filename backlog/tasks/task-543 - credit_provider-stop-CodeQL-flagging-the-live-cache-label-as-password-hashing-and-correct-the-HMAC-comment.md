---
id: TASK-543
title: >-
  credit_provider: stop CodeQL flagging the live-cache label as password
  hashing, and correct the HMAC comment
status: To Do
assignee: []
created_date: '2026-12-22T21:40:00Z'
labels:
  - security
  - bin
dependencies: []
priority: low
ordinal: 543000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Third dismissal of py/weak-sensitive-data-hashing in this repo (#4 and #5 on 2026-10-18, #12 on 2026-12-22, each by owner ruling as a false positive), so the security-sweep skill asks for a structural fix.

Alert #12: plugins/seyag/lib/credit_provider.py:395, hmac.new(_CACHE_ID_KEY, raw_id, sha256). CodeQL's data flow starts at the ANTHROPIC_ADMIN_API_KEY read in admin_key_source() (line 244) and ends in _cache_id_hash(). The result only labels an entry in a local cache file.

TASK-201 replaced the bare SHA-256 with HMAC on the reading that CodeQL's Python model has no hashing sink for hmac. CodeQL 2.27.7 reports the HMAC, so that reading no longer holds. The comment above _CACHE_ID_KEY still states it as the reason for the HMAC form.

Work:
- Correct that comment.
- Find a fix that lasts through the next move or rename of the function. Candidate: a models-as-data extension that marks _cache_id_hash as a barrier for this query. Not checked yet: whether CodeQL default setup loads an extension from this repo for Python, and whether this query accepts a barrier from one. Default setup takes no config file, and leaving it is the owner's call.
- Do not switch to a slow password hash: it adds CPU time to each cache read for no real gain with a random key (offered to the owner on 2026-12-22, not chosen).
- If no extension works, record that here and close as an accepted risk.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 The comment above _CACHE_ID_KEY no longer says the HMAC form avoids the CodeQL alert
- [ ] #2 Either an extension keeps the query quiet on main, shown by a CodeQL analysis after a change to the flagged function, or the notes record why none works
<!-- AC:END -->
