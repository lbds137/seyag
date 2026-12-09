# Review-response reference: the round N message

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
