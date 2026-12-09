# Review-response reference: the quota-wall substitute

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
