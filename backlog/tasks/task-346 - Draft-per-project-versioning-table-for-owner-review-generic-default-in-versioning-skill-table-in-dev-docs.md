---
id: TASK-346
title: >-
  Draft per-project versioning table for owner review (generic default in
  versioning skill, table in the private notes repo)
status: Done
assignee:
  - seyag-a
created_date: '2026-12-03T22:20:00Z'
updated_date: '2027-01-01T18:42:00Z'
labels: []
dependencies: []
priority: medium
ordinal: 346000
---

## Ask (owner-approved draft)

The owner approved (via the coordinator, 2026-12-03 17:25): "Yes, draft the table (Recommended)". Draft the per-project versioning table for her review; for each project give: the scheme, why, what triggers a change (e.g. a scheduled launch window), and where the notes live. Context: she likes consistency, but some projects may need to version differently — the table is where the nuance lands.

## Split (seyag is public)

- Generic part — the shared default (semver; the PR completing each batch bumps the version and writes the notes, per the versioning skill) plus how to record a one-line written exception per differing project — goes in the versioning skill (seyag).
- The per-project table names private projects: draft it in the private notes repo, NOT seyag.
- The owner reviews the table before any repo changes.

## Inventory (the coordinator, 2026-12-03 17:25)

Inventory + owner context live in the private notes repo: `plans/versioning-table-draft.md` (commit f8b1e7a6; the coordinator syncs origin). Private project names stay out of this public store; this task tracks the work, not the data.

Priority: medium, after TASK-344 (or during a 342A PR-wait gap).

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
Review leftovers that belong to this task (read against the code 2026-12-17, still open then):
- L157.1 versioning skill: Confirm the CHANGELOG date convention in seyag:versioning and align, riding TASK-346's versioning-skill work. [CHANGELOG.md:15 still reads '## 0.3.326 - 2026-12-15' (the local merge date)]
2027-01-01 07:04 EST (Seyag A, z.ai): re-read the card and plans/versioning-table-draft.md in the private notes repo — the proposed shape and the Tzurot DM-mechanism evidence (Deck, 2026-12-03) already sit in the draft; its Rows-to-fill note lands the per-project rows only after the owner reviews the shape, and the Ask gates any repo change on that same review. Blocker now written as data in frontmatter. When the unit unblocks, refresh the stale inventory rows first — the seyag row still reads 0.3.267 while the CHANGELOG head is 0.15.0 (2026-12-29).
2027-01-01 08:06 EST (Seyag A): the Tzurot half of the wait is moot — origin-probed (`gh release list`): Tzurot left beta before 2026-12-27 (latest release v3.8.0, 2026-12-30, Latest-flagged; v3.5.1..v3.8.0 carry no prerelease flags). Deck instructed the re-ask cover the shape only, with a recommendation, and the draft's inventory be refreshed first: done — rows are origin truth as of 01-01 (commit 0a9369879 in the private notes repo; leket is really at v0.26.8 with 93 tags, etzah at 5.0.0 in setup.py, yagpdb has no version field and no version tags).
2027-01-01 08:32 EST (Seyag A): shape APPROVED — relayed by the coordinator (its session ask, the owner's pick "Yes, that shape (Recommended)", 08:28 EST, verbatim question quoted in the relay; relay ruling checked, non-destructive, binds). Rows fill after the current unit per the coordinator's directive; the filled table returns to the owner before any project changes. Wait moved to the final-table review.

2027-01-01 12:23 EST (Seyag A): the rows are filled and queued to the coordinator session for relay to the owner (its fleet inbox; its relay gate is closed — its week resets Sun 01-03 01:00 EST — so delivery lands at the next session-start drain or then). Evidence read fresh this turn from local checkouts: manifests, release tooling, workflow files, READMEs, CHANGELOG heads; the tzurot DM-mechanism cites remain the draft's 12-03 code-read. No repo changes anywhere; the versioning-skill edit and the L157.1 which-date residue stay gated on her final-table review (blocked_on unchanged).

2027-01-01 12:59 EST (Seyag A): ACCEPTED — the owner reviewed via the coordinator's ask (12:42 EST); picks verbatim: "Yes, with that change (Recommended)" (table accepted, machloket-server amended to its own scheme: independent fork, own semver 0.x, first version 0.1.0 at the public opening 2027-01-11, notes and tags in its GitHub releases) and "Yes, only Seyag's (Recommended)" (retro tags: seyag only). blocked_on cleared; remaining work: the versioning-skill edit (generic default + exception mechanism) plus the L157.1 which-date line. Accepted table landed in the private notes repo's versioning plan (b3957c83f); the coordinator's factual corrections of 12:53 EST folded in. Retro-tags and the TASK-953 seyag half filed as their own cards.

2027-01-01 13:32 EST (Seyag A): Done — this PR completes the card. Accepted table landed in the private notes repo (b3957c83f, 12:42 EST owner picks recorded on the card above); the versioning-skill exception mechanism + L157.1 merge-day date convention land in the PR that carries this change; PR number cited post-merge per the #819 convention. Retro-tags split to TASK-675; the TASK-953 seyag half is TASK-676.

2027-01-01 13:42 EST (Seyag A): merged as #1072 (31f2df53), rebase-merge after claude-review + full cloud probe suite green (212/212 on the exact tree). Parity-drift CI failure was a PR-body edit race, resolved by the check's own documented rerun. Retro-tags remain on TASK-675.
<!-- SECTION:NOTES:END -->
