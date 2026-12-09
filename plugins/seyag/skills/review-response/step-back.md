# Review-response reference: step back and hand off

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
