---
name: review-response
description: 'PR review-response iteration: classify each finding by EDIT SHAPE (trivial → auto-apply as a test-gated fixup commit; semantic → decided when engineering-only, ASK when it has a product, user-visible, spend, data, taste or security dimension or changes an existing test assertion or external contract; async boundary changes need a second opinion), check reviewer-vs-agent signal conflict, batch-present five sections, step back at ~3 automated rounds (rule of thumb), and hard-cap at ~6 — hand off to a fresh context or the owner. Invoke as /review-response (seyag:review-response) the moment a claude-review or human reviewer posts findings on a PR — before applying anything. Also invoke when the PR''s claude-review check quota-walls (fast is_error failures): run the rule-0 substitute before anything else.'
---

# Review-Response Iteration

When `claude-review` or any PR reviewer returns findings, the agent follows this procedure **instead of** asking the user about every item. Run it the moment findings land, as part of the project's own PR-monitoring/ship flow, before anything is applied.

## Why this procedure exists

This procedure shifts trivial chores to auto-apply (under tight constraints) and engineering-only behavior changes to reported decisions, while preserving explicit approval for anything with a product, user-visible, spend, data, taste, or security dimension, and for any change to an existing test assertion or an external contract. An async boundary change is decided only after a required second opinion.

**Key design principle**: `claude-review` may share a model family with a Claude driver, or be cross-family on another harness; in either case it has no special epistemic authority. When the reviewer's severity label conflicts with the agent's own classification, that's **uncertainty**, not an override opportunity in either direction. The safe resolution is always ASK.

## The rules

### 0. Reviewer unavailable: the quota-wall substitute

When the PR's `claude-review` CI check cannot run because the Anthropic
weekly quota is exhausted — the signature is fast failures with
`is_error: true` on the check result (typically ×2–3) against the week meter
at its cap — the gate is not dead, the reviewer is: this substitute fills the
required review gate (`core.md § Subagents by default`) while the automated PR
review job is unavailable. Owner ruling: substitute, don't loop.

- **Substitute reviewer**: a fresh-context review subagent on the current
  lane — never the authoring session, read-only, adversarial. Its report
  ranks findings BLOCKER / SHOULD-FIX / NIT and carries an intent-match
  paragraph (what the diff is FOR, in the reviewer's own words, so a
  mismatch is itself a finding). Its brief names its scratch: under the
  dir `scratch-dir <unit>-review` prints, where deletes need no approval.
- **The dispatching session posts the verdict as a comment on the PR
  itself** — the audit trail lives on the PR, not in session chat, and the
  read-only subagent cannot post it — stating explicitly that it
  substitutes the quota-walled `claude-review`, naming the head SHA it
  reviewed, and never carrying an `@`-mention (`@claude` in a PR comment
  fires the repo's Claude workflow — the loop this rule bans).
- Its findings then process under rules 1–4 like any reviewer's
  (SHOULD-FIX reads as "medium / blocking" in rule 2's table, NIT as
  "nit"), and the substitute verdict counts as a round under rules 5/5a.
- **Merge stays gated on the owner's explicit word.** A clean substitute
  review lets the owner override the block early; it never satisfies an automerge
  "review passed" condition on its own.
- **Never re-trigger the failing check in a loop.** After the weekly reset
  (~Sun 02:00 ET) the dispatching session re-runs the failed claude-review
  job exactly once (`gh run rerun --failed`); if it walls again, the
  substitute verdict plus the owner's word is the ship path — with one substitute
  re-run on the new tip first if commits landed after the reviewed SHA.

### 1. Classify the edit shape first

Before applying any review suggestion, classify the concrete diff the agent would produce. Match against the whitelists in "Edit-shape whitelist" below.

- Matches a **trivial-shape** whitelist entry → eligible for auto-apply (continue to rule 2)
- Matches an **explicit non-trivial** entry → semantic → route by the second axis below (continue to rule 2 first; a decided item needs rule 2's no-conflict result)
- Matches neither → default to semantic-shape → route by the second axis below (continue to rule 2 first)

**Unclassifiable defaults to semantic.** The whitelist fails closed.

Line count is not a classifier. A one-line regex-flag change is semantic; a 20-line scope-local rename is trivial.

**Second axis — who owns the decision.** A semantic finding whose options differ only on engineering grounds is DECIDED by the agent: apply it under rule 3's test gate and report it under Auto-applied tagged `[semantic:decided]`, with the reasoning and the option not taken. **Asks** is reserved for findings with a product, user-visible, spend, data (a schema change counts as data), taste, or security dimension, plus the always-Ask and held cases below. Changing or deleting an EXISTING test assertion is always an Ask, never decided — it is a spec change, and seyag core.md § Safety forbids modifying a test, lint rule or guard just to get past it. An **external contract change** is always an Ask too (the other side of the contract is outside this diff). An **async boundary change** is decided only with a required second opinion: an ordering or race bug often has no test to break, so rule 3's gate cannot catch a wrong call. Add a test that pins the ordering where one can. Before applying the change, get one council opinion from another model family or one advisor call (seyag:advisor counts even when it shares the agent's model family: it is a fresh-context opinion on the strong lane), handing it the code and the finding rather than your preferred answer, and cite who was asked and the verdict in the item's `[semantic:decided]` entry. A second opinion that disagrees, or that names an owner dimension, makes it an Ask. When no second opinion is reachable, the change is not applied and the item follows the held route below. The other four shapes (regex, operator flip, null guard, default value) stay decide-eligible because each changes a value-level result that one input/output test pins, so a decided fix that adds that test puts it under rule 3's gate. This boundary fails closed: if a dimension might be present, it is an Ask. The round report still shows every decided item, so the owner can reverse any of them.

**The held route** (an async boundary change with no reachable second opinion):

- The item is held open, not deferred: it reports under Asks tagged `[held:second-opinion]`, naming the lanes tried, as a wait on a lane rather than a question for the owner (no Approve / Reject / Modify, no formal ask, except in the no-draft-skip case two bullets down; the lane's eventual reply is not user intervention under rule 5, an owner direction on the item is).
- Hold the PR from merging first, before any push of the round's other fixes. In every case where `gh pr view <N> --json autoMergeRequest` shows a request (rule 3's other automerge signal), record its `mergeMethod` in the item's entry (the `[held:second-opinion]` line, or the Ask in the no-draft-skip case; the wait can outlive the session) and cancel it with `gh pr merge <N> --disable-auto`; in an automerge repo whose merge job you have confirmed skips drafts, also convert the PR to a draft with `gh pr ready <N> --undo`. The cancel is deliberate belt-and-braces, so the hold does not depend on the draft conversion cancelling it.
- Where drafts are not skipped, the item is an Ask (a formal one) and the hold is withholding the round's push until the owner answers. That holds only while the current head's review has not passed: in `gh pr checks <N>`, read the row of the review check the repo's merge gates on (the check rule 3's automerge test identifies, or, where only a native auto-merge request signals automerge, the required review check in the branch's protection rules or rulesets; its name varies per repo), and when it passed, the merge job fires once the other pending checks go green, so withholding the push holds nothing; treat the item as merged before it could be held (the last bullet).
- Re-request the opinion when a lane reopens and route the item as above; once the resulting fix is pushed (after that push's review run exists, as seyag:versioning describes) or the item closes with no diff, mark the PR ready with `gh pr ready <N>`.
- Where the round's push was withheld instead, the item resolves when the owner answers: apply the answer and push the round's withheld fixes with it in one push (rule 3).
- On either path, once that push's review run exists (or at once when nothing needs a push: the item closed with no diff, or the owner's answer resolves the withheld path with nothing to push), re-arm a native auto-merge request the hold cancelled, with the merge method the item's entry recorded (`gh pr merge <N> --auto --<method>`, the method lowercased: `REBASE` re-arms with `--rebase`).
- A PR that merged before it could be held makes the item a Backlog candidate filed on the tracking surface, its entry naming the trigger that promotes it (a second-opinion lane reopening).

### 2. Check for signal conflict

Compare the reviewer's severity label against the edit shape from rule 1:

| Reviewer says                                                                                                 | Agent classifies | Result                                                                                                                                                                                               |
| ------------------------------------------------------------------------------------------------------------- | ---------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| "nit / minor / not blocking"                                                                                  | trivial          | **Continue** (aligned)                                                                                                                                                                               |
| "nit / minor / not blocking"                                                                                  | semantic         | **ASK** (disagreement)                                                                                                                                                                               |
| "medium / blocking / must fix"                                                                                | trivial          | **ASK** (disagreement)                                                                                                                                                                               |
| "medium / blocking / must fix"                                                                                | semantic         | **DECIDE, HOLD or ASK** (aligned on severity — rule 1's second axis routes it)                                                                                                                       |
| Self-dismisses ("actually fine")                                                                              | Agent agrees     | **DISMISS** (note in summary)                                                                                                                                                                        |
| Self-dismisses                                                                                                | Agent disagrees  | **ASK** (with dissenting analysis)                                                                                                                                                                   |
| Scopes a finding by origin ("pre-existing" / "not a regression" / "not introduced here")                      | Any              | **MERITS JUDGMENT** (origin ≠ verdict; see below)                                                                                                                                                    |
| Contradicts own round-(N-1) call on same item                                                                 | Any              | **DISMISS** (cite prior round's rationale)                                                                                                                                                           |
| Defers to future work in THIS file/diff ("next time you touch this")                                          | Any              | **DO IT NOW** (colocated and small by construction — filing costs more than fixing; see below)                                                                                                       |
| Defers to a named cross-file batch ("next X pass/sweep", "worth a follow-up PR")                              | Any              | **FILE THE BATCH** up the granularity ladder — track the pass, not a row awaiting it (see below)                                                                                                     |
| Defers action on a named OBSERVABLE ("monitor over time" / "if the retry count grows" / "when p95 exceeds X") | Any              | **BACKLOG CANDIDATE** (medium+; a low/nit carries instead — the lows-carry row below; an observable must be named; pure-aesthetic deferrals → Dismissed; tracked per the project's tracking surface) |

**Any disagreement between reviewer and agent defaults to ASK.** Neither side has special authority, and uncertainty is the honest state when signals conflict.

**Docs-only findings resolve to the agent.** When the edit shape is documentation-only (comment/docstring fix or documentation-only addition) and the subject carries none of the owner dimensions, a severity-label conflict is an engineering call, not an Ask: decide on the merits and report it in the round summary (apply → Auto-applied; decline → Dismissed, with the reason). Owner ruling: docs shapes have no owner dimension to protect, so the disagreement default does not apply to them.

**Origin-language is not a disposition.** "Pre-existing," "not a regression," "not introduced by this PR," and "consistent with existing code" are claims about where a behavior came from, not whether it is correct — a reviewer using them is scoping blame, not issuing a verdict, and such phrasing must not be pattern-matched to the self-dismissal rows above. A finding scoped by origin routes to a merits judgment landing on exactly one of: (a) **fix now** (ride-along or follow-up PR), (b) **backlog entry** with a promote-when trigger, or (c) **correct-as-is** with the technical argument stated in the round summary (e.g. "client-side abort can't interrupt the executor-thread inference, so cancellation buys nothing" — a real reason, where "it was already like that" is not). "Pre-existing" may never be the operative reason in any disposition (seyag core.md § Fix what you touch, file what you find — a known defect you are not fixing now always gets an entry, never a silent pass). Second-hand adoption counts as the same failure: laundering a dismissal through the reviewer's framing ("reviewer says it's not a regression") is identical to saying it yourself.

**Where a deferred finding goes** — decided by **what would have to happen for it to be picked up again**:

| The reviewer's deferral rests on...                                                                          | Disposition                                                                                                  |
| ------------------------------------------------------------------------------------------------------------ | ------------------------------------------------------------------------------------------------------------ |
| Future work in **this file or diff** ("next time you touch this")                                            | **Do it now**                                                                                                |
| A **named batch across files** ("next tooling-DRY pass", "next `.claude/rules` PR", "a follow-up sweep")     | **File the batch**                                                                                           |
| An observable outside our control (a user report, a metric threshold, a provider change, a feature arriving) | **Backlog candidate** (medium+; a low/nit carries instead — the lows-carry row below)                        |
| Nothing — taste, or a self-dismissal ("actually fine", "could be cleaner someday")                           | **Dismissed**                                                                                                |
| **A low or nit** left open after the rows above                                                              | **Rides the next same-area PR** — the lows-carry disposition (the ruling's still-filed cases file as before) |

**Lows and nits ride the next PR in their area — the lows-carry disposition** (owner ruling 2026-11-26, core.md § Fix what you touch). A low/nit this PR leaves open is never filed as a task (outside the ruling's still-filed cases): carry it as ONE line in the main checkout's carried-lows file (settings env `SYG_CARRIED_LOWS_FILE`, default `docs/local/next-pr-lows.md`) naming the source PR, mirror it under Carried lows in the round report, and list it in the fixing PR's body. The rows above keep their destinations at every severity — a low fixed now never carries, a named batch files its one entry with the low as a member, a low resting on nothing still dismisses; the carry replaces only the never-fixed destination. The next PR in the area folds easy carried lows in before it pushes (the pre-PR fold, seyag:pr-monitoring). Medium+ and the ruling's still-filed cases file as before.

**Do it now** is the disposition that defaults wrong without this rule. The finding is also, by construction, **small and colocated** — the reviewer named this PR's own code — so the file is already open and the fix is usually smaller than the row describing it. Fix it here.

Do-it-now sends the finding back through **rule 1**, not around it: a trivial-shape fix auto-applies under the test gate and reports under Auto-applied; a semantic-shape one routes by rule 1's second axis, decided or asked. This disposition changes the destination, never the safety rails.

**A rejected do-it-now does not evaporate — re-route it.** When the user rejects the fix (or a trivial-shape one fails its test gate and escalates to an Ask that's then rejected), the finding has been neither fixed nor tracked, and do-it-now filed nothing by design. That is the only path in this table that can end in _neither_, which is exactly the silent-loss this rule exists to prevent. On rejection, **default to backlog candidate** — a low/nit carries instead (the lows-carry disposition) — and report it under Backlog candidates (medium+) or Carried lows (low/nit) in the same round summary. Re-route to **file the batch** only when the rejection itself reveals the finding belongs to an already-named cross-file pass — the ordinary case cannot, because do-it-now's own classifying condition is _this file or diff_, and file-the-batch is for a pass rather than a place. The user rejecting _this fix, now_ is not a decision to forget the finding — only an explicit "don't track this either" is, and that reads as **Dismissed**.

**File the batch** is the one to reach for when the reviewer named a _pass_ rather than a _place_. "Next tooling-DRY pass" describes work across files this PR never opens — so "colocated and small" is false, and do-it-now would be wrong. But a row waiting to be noticed during that pass is equally wrong: nobody rediscovers it. **Track the pass itself** — one entry on the project's tracking surface (backlog/TODO file, tracker, role file, or dispatch ledger — core.md § Everything not done gets a disposition) that owns the whole batch — and let this finding be one of its members, at the granularity of the pass: one PR's worth of sweeping is a single tracking entry; a sweep that needs its own phased rollout gets its own theme entry. Same disposition for a finding that's simply too big for this PR (needs a migration, crosses a service boundary, would double the diff) — those were never follow-up rows.

**Grep for the batch before creating it.** Different PRs surface the same pass repeatedly ("next tooling-DRY pass" appears from whichever file the reviewer happened to be reading), so a rule that files a fresh entry each time reproduces the fragmentation it was written to fix, one rung higher. Search the project's tracking surfaces for the pass by name AND by the module it sweeps; if a batch entry already owns it, **add this finding as a member** and say which entry you joined. Only create a new one when the search is genuinely empty.

**Backlog candidate** is the honest deferral at medium+ — a low/nit rides the next same-area PR instead (the lows-carry disposition). File it on the project's tracking surface at the granularity-appropriate destination, capturing both the concern and the criterion. (A promote-when trigger is optional metadata on the item, never a filing gate — the disposition is honest because the criterion is written down, not because a date was promised.)

**On a process-work PR, a low-priority residue item is not filed as a task.** The residue of hook, skill, rule, tooling, and CI PRs (substance under `.claude/`, scripts, workflows, bookkeeping riding along, no runtime or test-infra file touched) can carry its disposition in the PR body instead — fixed here, declined with the technical reason, or filed only when it is one of the ruling's still-filed cases (core.md § Fix what you touch); a low/nit that is not still-filed carries instead. In the round summary it lands under Backlog candidates tagged `[residue]` with that disposition, so the routing stays checkable; the fails-closed owner-call boundary from core.md § Everything not done gets a disposition applies unchanged, and "if declining feels wrong, file it" is the signal to file for the ruling's still-filed cases only. This is the process-work face of the lows-carry disposition (above): the PR-body disposition covers review lows too, the carried-lows file line is its not-fixed-now case between PRs, and the fixing PR's body lists what it folded in. A process-work review low reports `[residue]` when this PR's body disposition closes it, `[carried #<N>]` when it stays open for the next PR in the area.

**Dismissed** closes the matter; note it in the summary and move on. A reviewer self-dismissal ("non-issue," "current is correct") that the agent agrees with has no trigger, and neither does a vague preference with no named event.

**Reviewer self-contradiction across rounds**: when round-N reviewer reverses its round-(N-1) stance on the same item (e.g., round 3 says "drop the `?? ''` as unreachable," round 4 says "add `?? ''` back for defensive typing"), the reviewer is not authoritative on its own prior disagreement. Dismiss and cite the earlier round's reasoning in the summary. Don't ping-pong. This is distinct from genuine new information surfacing — a round-N reviewer observation that _builds on_ round-(N-1) (adds context, corrects an error) is normal; a direct reversal on the same fact-pattern is noise.

**Falsify a reviewer's runnable claim before adopting it**: build the discriminating fixture or run the check; an assertion that costs nothing to test is still tested, not trusted.

### 2a. Sweep the finding's class

A finding names one site; the defect is usually a class (the same omission in sibling helpers, the same pattern at other call sites, the same stale sentence in other docs), so every finding that will be auto-applied, decided, asked or held is swept after rules 1 and 2 classify it and before it is applied or presented as an Ask: the sites the sweep finds are part of what the owner approves.

1. Write the class as ONE command (a `git grep` for the pattern, or a symbol or reference search) and run it.
2. Positive-control it: confirm the command matches the instance the reviewer reported (core.md § Negative existence and the grep rule, its "Positive-control a pattern before trusting its absence" bullet). If it does not, fix the pattern first.
3. Read each hit and mark it sound or defective. A hit is a site of the class, not a defect. When the defect is a missing element (a field absent from a stub), choose a pattern that matches the sound siblings and the defective one alike, and inspect each.
4. Record `command → N sites, M defective`.
5. Defective sites in files this PR already touches take the finding's own route: fixed with it when it is auto-applied or decided, or included in the Ask or held entry when it is asked or held (one entry, not one per site). A site whose own edit shape (rule 1) is harder than the finding's (a semantic change beside a trivial rename) routes by its own shape: it joins or becomes an Ask. Defective sites outside the PR's files go through rule 2's deferral table (usually **File the batch**: a class sweep is a named pass) and are never silently left.
6. In a dispatched round (rule 3a), the driver runs the sweep while writing the spec and puts the sweep command and its defective sites in it, then re-runs the same command against the worker's worktree before the push: every defective site is fixed or dispositioned.

**When a real sweep is required vs. `n/a`**: every rename, every semantic finding, and any finding that names a pattern ("also in X", "same as Y") needs a real command; a search showing a single caller counts as that command (`→ 1 site, 1 defective`). `sweep: n/a` is accepted only with a checkable reason: a one-token typo or a removal a named lint rule or tool already covers.

seyag core.md § "A changed premise sweeps its prose" already greps a corrected claim's tokens everywhere and treats a review finding as a sample of its class within the file; this step makes that sweep one recorded command per finding and widens the class from the file to the repository.

### 3. Apply with test-suite gating

For items that passed rules 1, 2 and 2a with no conflict (the sweep's defective sites ride with the fix) — trivial-shape, or semantic and `[semantic:decided]` under rule 1's second axis:

1. Apply the edit as a `git commit --fixup=<target-sha>` commit — in an automerge repo (see below), a plain, properly-messaged commit instead. `target-sha` is the original commit that introduced the code being changed.
2. Run the package-level test for the modified file.
3. Tests pass → keep the fix commit.
4. Tests fail → **escalate to ASK immediately**, with the test failure output attached. A trivial-shape edit that breaks tests is the signal that the whitelist mis-classified it, and a `[semantic:decided]` edit that breaks tests is the signal that the finding was not engineering-only; escalation preserves the safety net.

**Riders are caught at review, not at commit.** A fix that ADDS code rather than changing it gets systematically less scrutiny than planned work — "one clause" / "~10 lines" is exactly the size that skips the checks a planned change gets.

The three questions below are **review-side** — what a flagged rider is usually failing, not a ritual to recite before committing; at commit time the rider is already written and the cheap answer is "it's fine".

- (a) Does the addition need its own test? (New function/branch → yes by default; "it's small" is not an exemption.)
- (b) Does it stale a comment or doc elsewhere — including schema doc comments and files the fix doesn't touch?
- (c) Does moving code between files change what a coverage or mutation gate measures? (Extraction can drop a module below a per-file gate that the old file's average was hiding.)

Rule 3's test gate catches breakage; these catch absence.

**Removing a safety mechanism to satisfy a review finding gets the FULL
argument, written against the final diff.** When a fix removes a transaction,
lock, guard, or retry as "unnecessary", check the justifying argument against
the code that will actually run, line by line — not the code the argument
pictures — and write the justification AFTER reading the final diff, never
before. Pin the property the argument rests on with a test where one is
assertable.

**Fixup commits stay visible through review; they autosquash once, right
before merge (repos where a person or session controls the merge — an
automerge repo takes plain commits instead; see below).** Keep pushing them as-is between rounds — do not `rebase
--autosquash` and do not force-push per round. Fixup commits sitting on the
branch as `fixup! <target message>` are fine through review; reviewers and CI
can read them, and a force-push per round costs a full CI + review re-run
every cycle and drops reviewer inline-comment anchors. **Critical: `gh pr
merge --rebase` does NOT autosquash fixup commits.** It runs `git rebase`,
not `git rebase --autosquash` — fixups land on the base branch with their
`fixup!` titles intact and clutter `git log` permanently. The autosquash is one command: `GIT_EDITOR=true GIT_SEQUENCE_EDITOR=true git rebase -i --autosquash <base>` — both editors pinned, so it never opens an editor and folds plain `fixup!` commits without touching messages; an unpinned `git rebase -i` in an agent session is never acceptable, and on git < 2.44 the form without `-i` silently does nothing. One push per
round is still the rule; the exception is the final round, which folds the
round's fixups and the pre-merge autosquash into one force-push. Run that push as `fixup-push` (add `--onto-base` when the base moved; `--resolved` when you rebased by hand or folded cross-commit fixups with conflicts; `amend!` / `--fixup=reword` with a body and local reword/fold work too): it proves the rewrite before force-pushing the PR's own branch, refuses any rewrite it cannot prove, and reports local-only commits that ride along. A mid-PR
rebase is justified by exactly three things: the owner asks for it, a fixup
needs `--edit` (a message change), or commits need restructuring. Tidying
history is not one of them. Rebase-only merging is not
rebase-before-every-push.

**In repos where the merge fires automatically on review PASS, hold the
round's whole fix batch for one final gate and one push — and make them
plain commits, not `--fixup`.** An automerge repo is checkable: its
CLAUDE.md / repo rules or review workflow states that merges fire on the review
verdict (an automerge job gating on it), or the open PR carries an
auto-merge request (`gh pr view --json autoMergeRequest`). The merge
completes the moment a round's verdict lands, and in such a repo no round
is knowably final: any push can be the one that merges. A fix still in its
own test gate — or awaiting an
Ask — when the PASS arrives is stranded on the local branch; and a PASS
that carries low findings merges with the verdict, so those fixes go in a
follow-up PR by construction (with the review rounds that come with it).
Pushed `fixup!` commits land unfolded in the base branch's log, because
rebase merges preserve commits and `gh pr merge --rebase` never
autosquashes (see above). Plain commits have no final-round problem: every
push is merge-safe and the history is clean wherever the merge lands. The
fixup flow above stays for repos where a person or session controls the
merge moment. The per-fix gates of steps 2–4 still run — each fix is
gated when it is written; the single gate before the batch's one push is
an extra final check, and if it fails, bisect to the failing fix and
escalate that one. A PR sitting open while an Ask waits is cheap; a
stranded fix is not.

**A fix round re-reads what it touched**: the invariants and comments adjacent to the edited code, before push — the round-N fix that breaks the round-(N-1) fix is the self-fed signature.

For items escalated to ASK or held as `[held:second-opinion]`: do not apply. Skip to rule 4 (the item already carries its rule-2a sweep).

### 3a. Review-round fixes are a dispatch

seyag:delegation already owns this: a review round's fixes are batched into ONE worker dispatch, the worker applies and gates, the driver reads the diff, and the round cap there matches this skill's. Follow that skill; this skill adds one driver step to it, rule 2a's class sweep (the spec carries the sweep command and its defective sites, and the driver re-runs the command against the worker's worktree before the push). (Dedupe port: the source skill carried the dispatch section in-skill; the seyag version points at delegation, the single owner of the dispatch model.)

### 4. Batch-present at end of round

After processing all review items in a round, present one consolidated message to the user. The format is prescribed for scannability and to make the round-4 convergence check mechanical:

```
## Round N findings

### Auto-applied (M items, M fix commits)
  [trivial:rename]     parseInput → parseUserInput  (src/handler.ts:22)
                       sweep: git grep -n 'parseInput' → 3 sites (def + 2 callers), 3 defective, renamed here
  [trivial:import]     remove unused 'Buffer'       (src/utils.ts:3)
                       sweep: n/a, no-unused-imports lint rule covers it
  [trivial:comment]    fix typo in JSDoc            (src/types.ts:47)
                       sweep: n/a, one-token typo
  [do-it-now:trivial]  drop the dead `retries` param (src/queue.ts:88)
                       reviewer deferred to "next queue touch" — that's here
                       sweep: git grep -n 'retries' src/ → 1 site, 1 defective
  [semantic:decided]   guard the optional cache hit (src/cache.ts:40)
                       engineering-only; null guard over a non-null assertion — a miss falls through to the fetch
                       sweep: git grep -n 'cache.get(' src/ → 3 sites, 1 defective, guarded here

### Asks (K items)

#### 1. [semantic:control-flow] Replace early-return guard with if/else
   Reviewer: "This endpoint should reject unauthenticated requests early."
   sweep: git grep -n 'if (!auth)' src/routes/ → 4 sites, 2 defective, both in this proposal
   Agent analysis: Agree. Proposed diff:
     - if (!auth) return 401
     + if (auth) { ... } else { return 401 }
     - if (!auth) return 401   (src/routes/admin.ts:14)
     + if (auth) { ... } else { return 401 }
   Approve / Reject / Modify?

#### 2. [semantic:logic] Change `&&` to `||` in guard
   Reviewer (nit): "I think this should be ||"
   sweep: git grep -n 'isGuarded(' → 1 site, 1 defective
   Agent analysis: This is a truthiness flip — escalating per signal conflict.
   Approve / Reject / Modify?

### Dismissed
  [reviewer self-dismiss]  "Nit about naming — actually current is fine"

### Backlog candidates
  [future] Reviewer suggested follow-up for sort-stability invariant.
  [batch]  Duplicated retry preamble across ~6 tooling commands
           → joined the owning batch entry on the tracking surface, this finding is member 1

### Carried lows
  [carried #<N>]  backlog-lint: --store=-foo accepted, --store -foo refused
                  → one line in the repo's carried-lows file; rides the next backlog-lint PR
```

The five sections (Auto-applied / Asks / Dismissed / Backlog candidates / Carried lows) MUST appear even when empty, so the round structure is consistent and round count is visibly mechanical. The dispositions added by rules 1 and 2 report inside these sections, not beside them, and each is **tagged so the routing is checkable rather than asserted**:

- A **decided** item (rule 1's second axis) lands under Auto-applied tagged `[semantic:decided]`, with the reasoning and the option not taken, so the owner can reverse it. A decided async boundary change also cites its second opinion: who was asked and the verdict.
- A **held** async boundary change (no second opinion reachable) lands under Asks tagged `[held:second-opinion]`, naming the lanes tried; it waits on a lane, not on the owner, and the PR stays held from merging until it resolves. Where the repo's merge job does not skip drafts, it is a formal Ask instead and the round's push stays withheld until the owner answers (rule 1's held route). If the PR merged before it could be held, the item lands under Backlog candidates instead, with a second-opinion lane reopening as its trigger.
- A **do-it-now** item lands under Auto-applied or Asks depending on its shape, tagged `[do-it-now:trivial]` / `[do-it-now:semantic]` with the reviewer's deferral quoted — that pairing is the whole justification for fixing it here instead of filing it, so it belongs in the report.
- A **file-the-batch** item lands under Backlog candidates tagged `[batch]`, naming which batch entry now owns the pass.
- A **residue** item (process-work PR, low priority) lands under Backlog candidates tagged `[residue]` with its PR-body disposition — declined with the reason, or filed as a still-filed case.
- A **carried low** (the lows-carry disposition, rule 2) lands under Carried lows tagged `[carried #<N>]`, one line naming the source PR and the area — the same line the repo's carried-lows file carries.

Every Auto-applied and Asks item carries its `sweep:` line from rule 2a, as `command → N sites, M defective` or `n/a` with rule 2a's checkable reason.

**A correction EDITS the original sentence; it does not annotate it.** A round
that falsifies a claim usually produces two edits — the code fix, reported
above, and the claim itself, which is easy to leave behind. Appending "update:
actually…" under a wrong sentence in a PR body, a comment, or a doc leaves that
sentence leading the document, and the lead is what the next reader takes away.
Rewrite it. (General to any corrected claim; it sits here because the round
summary is where the falsification lands.)

**Never present a raw unified diff.** Categorization IS the presentation — it lets the user bulk-confirm the auto-applied group and focus attention on the semantic asks without having to visually separate them.

### 5. Step back at ~3 automated rounds

**This is a rule of thumb, not a hard stop** (owner call). Three rounds is where a loop usually stops being refinement — but a round-4 finding that is genuinely substantive (it makes a claim in the diff false, it names a real defect) gets FIXED, not deferred to a menu. Use judgement, and say in the round summary that the guideline was passed and why. Passing three rounds needs one written line per round naming the new class of finding it found; a round that cannot name its class is the step-back signal.

When a PR reaches **round 4 without user intervention** and the remaining items are nits rather than defects, stop and present consolidated status:

```
PR #N has completed 3 rounds of review-respond. Remaining unresolved items:

1. [semantic:control-flow] ... (raised round 2, still open)
2. [semantic:contract] ...     (raised round 3, new)

Each round's fixes have surfaced new findings. Options:
- Merge as-is (remaining items → dispositions per rule 2)
- Rewrite the PR to address remaining items differently
- Review the loop — maybe the PR scope is wrong
```

Long review loops are usually a convergence failure rather than genuine quality refinement, and the user is better positioned than the agent to decide whether to merge, rewrite, or abandon.

The cap resets on user intervention. **"User intervention" means the user explicitly answered an ASK, approved/rejected an auto-apply call, or directed the agent to take a specific action.** Merely reading a round summary without a response, acknowledging with a thumbs-up emoji, or a "continue" that doesn't address an open ASK does not count — those are light-touch signals the user is still present, but the decision-fatigue pressure the round cap exists to bound is about _active_ user engagement, not _passive_ presence. When in doubt: if the user said something that would differently route an item (answered an ASK, amended a fix, told the agent to do X), reset the counter; if they didn't, don't reset.

### 5a. Hard cap at ~6 rounds: hand off, don't keep iterating

The soft guideline above governs rounds where the residue is nits. **This cap
governs everything, substantive findings included**: when a PR reaches **round 7 without user intervention** (i.e., past ~6
automated rounds), stop iterating in the current context — even on a finding
that would otherwise be FIXED under rule 5. Instead, hand off:

- **Spawn a fresh-context implementer** with the open findings plus the round
  history as its spec (the branch state carries the code; the spec carries the
  intent), and review its diff as any worker's — the seyag:delegation
  dispatch; or
- **Escalate to the owner** with the round ledger when the loop's shape suggests
  the PR's scope is wrong rather than its execution.

Why a hard cap: past ~6 rounds the iterating context generates the defects it then fixes, because its checks inherit the assumptions accumulated across its own rounds. A fresh context is the countermeasure, not more care in the stale one. Same reset-on-user-intervention rule as the soft guideline.

## Edit-shape whitelist

The whitelist loads with this skill. Entries are evaluated in order. The user may extend either list as they develop priors about the agent's judgment.

### Trivial shapes (auto-apply eligible, subject to test gate)

- **Rename within scope** — variable or parameter rename with zero call-site changes outside the current file, no exported-symbol change, no file rename
- **Unused import removal** — remove an import statement where the imported symbol has zero references in the file (IDE-detectable)
- **Comment or docstring fix** — edits to `//`, `/* */`, JSDoc blocks, or Python docstrings that don't touch any code tokens
- **Type annotation addition** — adding `: T` to a variable, parameter, or return type; adding a type guard that only narrows for the compiler; **not** type changes that alter runtime control flow
- **Formatting per linter** — apply `prettier` or `eslint --fix` output verbatim; no manual edits
- **String literal typo fix** — text-content correction in a regular string literal; **not** inside regex patterns, SQL queries, shell commands, URL paths, or any other language-in-a-string context
- **Test-only addition covering this PR's own behavior** — adding `it()`/`describe()` blocks to a `*.test.ts` that exercise behavior THIS PR introduced or changed, with zero production-file edits. Safe because it cannot alter runtime behavior and the test gate proves the assertion holds. **Excludes**: changing or deleting an EXISTING assertion (that's a spec change — always ASK, never `[semantic:decided]`), adding a test that requires a production edit to pass (the production edit is the real change — classify THAT), and touching the project's pinned known-gaps/baseline files (widening those is never a trivial edit). Reviewers routinely flag missing coverage on new gating behavior; asking every time is pure decision fatigue.
- **Documentation-only addition** — adding content to backlog files, release notes, `CHANGELOG.md`, `README.md`, or any file under `docs/`. Includes new sections and new entries, not just fixes. **Excludes** edits to `.claude/rules/*.md` and `.claude/skills/*/SKILL.md`, which are load-bearing constraints/procedures — treat those as semantic-shape even though they're markdown. Adding to a documentation file that this PR didn't otherwise touch is still allowed under this shape; "scope expansion" only applies to CODE files (see below).

Implicit rule: "touches a file not in the PR's diff so far" is NOT a blocker for auto-apply as long as the edit is one of the trivial shapes above. The blast radius concern comes from the _shape_ of the change, not the _location_. A backlog-file addition to a file the PR hasn't touched is still a trivial-shape edit; a logic change in an untouched code file is still semantic-shape.

### Explicit non-trivial (always semantic regardless of surface simplicity — external contract changes always ASK; the rest route by rule 1's second axis, async boundary changes with a required second opinion)

Each of these is flagged because the shape seduces the reader into thinking "this is just a small change" when it alters runtime behavior.

- **Regex pattern or flag change** — including `/g`, `/i`, `/m`, `/s`, capture-group changes, alternation changes. A regex is a language, not a string.
- **Truthiness or comparison operator flip** — `&&` ↔ `||`, `==` ↔ `===`, `!=` ↔ `!==`, `!x` ↔ `!!x`, `x ?? y` ↔ `x || y`, any nullish-coalescing change
- **Null or undefined guard addition** — adding `if (x) return`, `if (!x) throw`, `x?.y` where none existed. Even when it looks defensive, it changes runtime behavior.
- **Async boundary change** — adding or removing `await`, `Promise.all`, `Promise.race`, `.catch`, any timing-sensitive construct
- **Default parameter value change** — flipping a boolean default, changing a numeric threshold, adding a required param
- **External contract change** — API endpoint shape, HTTP header, request/response schema, env var name, event payload, emitted log structure (log parsing counts as contract)

### Extending the whitelist

When the user observes the agent making a category of change it handles well, add it to **Trivial shapes** with format:

```markdown
- **[shape name]** — [precise definition, including explicit non-inclusions] — [why this shape is safe to auto-apply]
```

When the user observes a mis-classification the agent should have avoided, add the specific shape to **Explicit non-trivial** with the mis-classification incident noted.

Keep each entry self-contained so an observer can verify a candidate diff against one entry without reading the full file.

## Checklist for the agent

Before each round's consolidated message:

- [ ] If the claude-review check failed with the is_error quota-wall signature, the substitute review ran and its verdict comment is on the PR (rule 0) — before any findings processing
- [ ] Every review item classified against trivial / non-trivial / unknown (rule 1), and every semantic item routed by decision owner — `[semantic:decided]` only when no product, user-visible, spend, data, taste, or security dimension exists and no existing test assertion or external contract changes; an async boundary change is decided only with a cited second opinion; one without a reachable opinion is held open as `[held:second-opinion]` with the PR held from merging (an Ask with the round's push withheld if the repo's automerge job does not skip drafts), or filed as a Backlog candidate if the PR already merged
- [ ] Every auto-apply candidate checked against reviewer label for signal conflict (rule 2)
- [ ] Every "no action now" item routed by what would reopen it — Do it now (this file/diff) / File the batch (a named cross-file pass) / Backlog candidate (medium+, a named observable) / Dismissed (nothing) per rule 2's deferral rows; a Do-it-now item re-enters rule 1 and lands under Auto-applied or Asks; on a process-work PR a low-priority residue item becomes a `[residue]` line in the PR body instead of a task
- [ ] Every auto-applied, decided, asked or held finding swept per rule 2a before it was applied or asked: one recorded command, positive-controlled on the reported instance, its `N sites, M defective` listed in the round summary, every defective site fixed, asked, held or dispositioned per rule 2's deferral rows; in a dispatched round, re-run against the worker's worktree before the push (rule 2a)
- [ ] Every origin-scoped finding ("pre-existing" / "not a regression") given a merits disposition — never Dismissed on origin alone (rule 2's origin-language row)
- [ ] Every auto-applied fix commit has a green package-level test run (rule 3)
- [ ] Automerge repo: the round's fixes are plain commits, held for one final gate and one push (rule 3)
- [ ] Round-N message contains all five sections, even empty ones (rule 4)
- [ ] Every low/nit left open is carried: ONE line in the repo's carried-lows file naming the source PR, mirrored under Carried lows (rule 2's lows-carry row); the ruling's still-filed cases file as before (core.md § Fix what you touch)
- [ ] If this is round 4+, consolidated status menu presented instead of another iteration (rule 5)
- [ ] If this is round 7+, findings handed off to a fresh-context implementer or the owner instead of fixed directly (rule 5a)

## Relationship to the rules

- **The merge gate is the project's own ship flow.** This procedure governs iteration _before_ that gate; nothing here loosens it. The moment a push creates or updates a PR, arm its CI+review watcher (`pr-ci-wait <PR> --sha <head-sha>`, a seyag-shipped bin on PATH, under the Monitor/background pattern) — never a hand-rolled sleep/poll loop.
- **seyag core.md § Safety** ("Never modify a test, lint rule or guard just to get past it") remains in force. The test-suite gate in rule 3 fails closed — a trivial-shape edit that breaks tests is escalated, not covered up by modifying tests.
- **seyag core.md § Fix what you touch, file what you find / Everything not done gets a disposition** governs where every deferred, rejected or dismissed finding lands — this skill's dispositions route into that surface (Carried lows into the repo's carried-lows file, per the lows-carry disposition), and none of them may end in _neither_.
- **seyag:delegation** owns the dispatch of review-round fixes (rule 3a) and the fresh-context handoff at the hard cap (rule 5a).
- **The quota-wall substitute (rule 0) is the owner's standing ruling**: the substitute verdict substitutes the reviewer, never the merge gate.
