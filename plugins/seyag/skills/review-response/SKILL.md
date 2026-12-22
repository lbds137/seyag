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

When the PR's claude-review check quota-walls (fast `is_error` failures) or no reviewer can run, read `quota-wall.md` and run its substitute before anything else.

### 1. Classify the edit shape first

Before applying any review suggestion, classify the concrete diff the agent would produce. Match against the whitelists in `edit-shapes.md`.

- Matches a **trivial-shape** whitelist entry → eligible for auto-apply (continue to rule 2)
- Matches an **explicit non-trivial** entry → semantic → route by the second axis below (continue to rule 2 first; a decided item needs rule 2's no-conflict result)
- Matches neither → default to semantic-shape → route by the second axis below (continue to rule 2 first)

**Unclassifiable defaults to semantic.** The whitelist fails closed.

Line count is not a classifier. A one-line regex-flag change is semantic; a 20-line scope-local rename is trivial.

**Second axis — who owns the decision.** A semantic finding whose options differ only on engineering grounds is DECIDED by the agent: apply it under rule 3's test gate and report it under Auto-applied tagged `[semantic:decided]`, with the reasoning and the option not taken. **Asks** is reserved for findings with a product, user-visible, spend, data (a schema change counts as data), taste, or security dimension, plus the always-Ask and held cases below. Changing or deleting an EXISTING test assertion is always an Ask, never decided — it is a spec change, and seyag core.md § Safety forbids modifying a test, lint rule or guard just to get past it. An **external contract change** is always an Ask too (the other side of the contract is outside this diff). An **async boundary change** is decided only with a required second opinion: an ordering or race bug often has no test to break, so rule 3's gate cannot catch a wrong call. Add a test that pins the ordering where one can. Before applying the change, get one council opinion from another model family or one advisor call (seyag:advisor counts even when it shares the agent's model family: it is a fresh-context opinion on the strong lane), handing it the code and the finding rather than your preferred answer, and cite who was asked and the verdict in the item's `[semantic:decided]` entry. A second opinion that disagrees, or that names an owner dimension, makes it an Ask. When no second opinion is reachable, the change is not applied and the item follows the held route below. The other four shapes (regex, operator flip, null guard, default value) stay decide-eligible because each changes a value-level result that one input/output test pins, so a decided fix that adds that test puts it under rule 3's gate. This boundary fails closed: if a dimension might be present, it is an Ask. The round report still shows every decided item, so the owner can reverse any of them.

**The held route** (an async boundary change with no reachable second opinion):

- The item is held open, not deferred: it reports under Asks tagged `[held:second-opinion]`, naming the lanes tried, as a wait on a lane rather than a question for the owner (no Approve / Reject / Modify, no formal ask, except in the no-draft-skip case two bullets down; the lane's eventual reply is not user intervention under rule 5, an owner direction on the item is).
- Hold the PR from merging first, before any push of the round's other fixes. In every case where `gh pr view <N> --json autoMergeRequest` shows a request (rule 3's other automerge signal), record its `mergeMethod` in the item's entry (the `[held:second-opinion]` line, or the Ask in the no-draft-skip case; the wait can outlive the session) and cancel it with `gh pr merge <N> --disable-auto`; in an automerge repo whose merge job you have confirmed skips drafts, also convert the PR to a draft with `gh pr ready <N> --undo`. The cancel is deliberate belt-and-braces, so the hold does not depend on the draft conversion cancelling it.
- Where drafts are not skipped, the item is an Ask (a formal one) and the hold is withholding the round's push until the owner answers. That holds only while the current head's review has not passed: in `gh pr checks <N>`, read the row of the review check the repo's merge gates on (the check rule 3's automerge test identifies, or, where only a native auto-merge request signals automerge, the required review check in the branch's protection rules or rulesets; its name varies per repo), and when it passed, the merge job fires once the other pending checks go green (unless it holds that PR, as it can for one that edits the review workflow), so withholding the push holds nothing; treat the item as merged before it could be held (the last bullet).
- Re-request the opinion when a lane reopens and route the item as above; once the resulting fix is pushed (after that push's review run exists, as seyag:versioning describes) or the item closes with no diff, mark the PR ready with `gh pr ready <N>`.
- Where the round's push was withheld instead, the item resolves when the owner answers: apply the answer and push the round's withheld fixes with it in one push (rule 3).
- On either path, once that push's review run exists (or at once when nothing needs a push: the item closed with no diff, or the owner's answer resolves the withheld path with nothing to push), re-arm a native auto-merge request the hold cancelled, with the merge method the item's entry recorded (`gh pr merge <N> --auto --<method>`, the method lowercased: `REBASE` re-arms with `--rebase`).
- A PR that merged before it could be held makes the item a Backlog candidate filed on the tracking surface, its entry naming the trigger that promotes it (a second-opinion lane reopening).

### 2. Check for signal conflict

Before acting on any finding, compare the reviewer's severity label against rule 1's edit shape with the table and procedure in `signal-conflict.md` (in this skill's folder).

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

After processing all review items in a round, present one consolidated message to the user. The format is prescribed for scannability and to make the round-4 convergence check mechanical.

Use the format in `round-template.md` (auto-applied, asks, dismissed, backlog candidates, carried lows). Never present a raw unified diff.

### 5. Step back at ~3 automated rounds

At round 3, read `step-back.md`: three rounds is where a loop usually stops being refinement (a rule of thumb, not a hard stop).

### 5a. Hard cap at ~6 rounds: hand off, don't keep iterating

Past ~6 rounds, hand the open findings off instead of iterating; `step-back.md` § 5a has the handoff.

## Edit-shape whitelist

Rule 1 classifies each finding against `edit-shapes.md`: the trivial shapes (auto-apply eligible, subject to the test gate), the explicit non-trivial list, and how to extend the whitelist.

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
