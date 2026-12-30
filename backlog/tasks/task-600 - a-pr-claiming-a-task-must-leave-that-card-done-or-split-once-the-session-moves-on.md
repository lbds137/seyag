---
id: TASK-600
title: 'a PR claiming a task must leave that card Done or split once the session moves on'
status: Done
assignee:
  - Seyag
created_date: '2026-12-26T00:04:26Z'
updated_date: '2026-12-27T08:02:00Z'
labels:
  - hooks
  - backlog-md
dependencies: []
priority: high
type: enhancement
ordinal: 600000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
the coordinator ruling, relayed 2026-12-25. Observed case (public facts of this repo): TASK-596 shipped in 0.12.7 — its CHANGELOG section and the #972 merge are on main — yet its card on main stayed `status: In Progress` with 0 of 4 boxes ticked. Nothing noticed, because nothing tests a PR's card claims against the card files it carries.

Absence verification: `skills/backlog-md/SKILL.md:86` states "the move to Done rides the unit's PR as usual" with no mechanism behind it. Searched `pr-open`, `backlog-lint` and the backlog-md skill (variants: claim/card/Done/fate; positive control: the SKILL.md:86 line): nothing checks a claimed card's fate against its PR.

The ruling, four parts:

(a) A PR claiming a task (TASK-N in its title or body) must change that card's file in the same diff — `Done` with its boxes ticked, or a stays-open line naming what remains and why. The stays-open fate counts only while the same session goes straight on with the next part; it expires the moment the session moves on.

(b) Once the session moves on, the card is Done or split — stays-open is no longer a fate: the finished part closes Done; the remainder goes to one new card (or an existing fitting one) that names the old card and keeps its priority, with dependents re-pointed. A far-off wait is not a stays-open: it goes Deferred with a testable trigger per (c).

(c) A split-off card with a near wait stays open `blocked_on`; a far wait goes Deferred with a scriptable trigger — `after:YYYY-MM-DD`, `task:<repo>:TASK-N done`, `upstream:… closed`, `touches:…` — never a bare `event:` text (fleet checks cannot test it alone).

(d) The rule lands in `skills/backlog-md/SKILL.md` (that line plus the Done-and-archive bullet) and in a CHECK that catches both a half-ticked claimed card whose claim was released and a fully untouched one; a card with no boxes at all is not exempt (its file must still change; only tick-based refusals need boxes).

The check is this card's unit, built after the TASK-593 guard-fix PR and before TASK-254. Hook location (pr-open / the ready step / pr-closeout / CI) is the implementing session's call — earlier is better — and it must work for any repo on the backlog-md surface (`SYG_TRACKING_SURFACE=backlog-md`), not just this one.

Red-first cases, verbatim:
- refuse: a claimed card untouched (0 of N ticked)
- refuse: a claimed card partially ticked (e.g. 3 of 5) with the claim released
- refuse: a stays-open line whose claim has released (the claiming session moved on)
- pass: the card Done
- pass: a stays-open line with the claim live
- pass: a card that was split
- pass: a PR naming no task
- pass: a PR only mentioning another card as a reference
- pass: a card with no boxes at all (file still changed)
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 the skill carries the rule (claim-release + Done/split/blocked/trigger wording, generic) and points at the check
- [x] #2 a check refuses the two refusal shapes and passes the six pass shapes, running on any backlog-md repo
- [x] #3 probe rows pin every red-first case and the card records the chosen hook location
<!-- AC:END -->

## Final Summary

<!-- SECTION:FINAL_SUMMARY:BEGIN -->
Hook location: `bin/card-fate`, run by `pr-open` (any repo with a `backlog/config.yml`) and by this repo's CI on pull requests. Probe: `tests/card-fate.probe.sh`.

Limits: a raw `gh pr create` in another repo skips the check, and a claim released after the PR opened is not seen.
<!-- SECTION:FINAL_SUMMARY:END -->
