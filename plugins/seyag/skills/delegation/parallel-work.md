# Delegation reference: parallel work

## Parallel work: three tiers

A driver with more ready units than one worker slot can widen in three ways, and the unit's shape picks the tier.

| Tier | Fits | Machine cost | Can reach | Driver cost |
|---|---|---|---|---|
| **1. Local workers** (worktree on this machine) | Any unit, design-heavy ones included | Memory and the one gate slot | Secrets, live services, local-only tools | One driver reads every diff |
| **2. Cloud units** (a VM cloning the pushed repo) | A spec-precise unit with mechanical gates | None locally (no gate slot), bills the same weekly quota | Only the repo and what the setup script installs, no secrets or live services | Launch, ledger and diff read per unit |
| **3. Parallel local drivers** (several sessions, each with its own workers) | A queue spanning disjoint areas of the repo | Shares the one gate slot per machine | Everything tier 1 can | One driver context per area, each paying its own reads and reviews |

- **Route by shape, not label.** A spec-precise sweep goes to a cloud unit even inside a design-heavy theme; a unit that needs owner rulings mid-build, a deploy or smoke sitting, live-service logs, or a migration applied to a shared environment stays local.
- **Tier 3 keeps the review gate.** Each driver still reads its own workers' full diffs, satisfies the review gate (core rules § Subagents by default) and waits for CI; several drivers multiply driver spend, so open one only when the queue really spans disjoint areas.
- **Tier 3 contract:**
  - Each driver works in its own clone, never in a worktree of a checkout another session runs or installs from.
  - Owned paths are disjoint and written down in one authoritative place; a shared file (a changelog-like list, an index) is edited only in the driver's own rows, and the later PR rebases.
  - One driver owns releases (version bump, release notes); the others never touch them and report each merge to it.
  - Each driver uses its own name prefix for worktrees, branches, jobs and specs, and cleans only its own prefix.
  - A need inside another driver's area goes to that driver as a message, never as an edit, unless that driver is parked: no session running for it (checked live, as the session listing shows) and its handoff names no return before the need would be met. The area split prevents live collisions; it does not reserve work. While the sibling is parked, the running driver takes the items in the sibling's area that it is blocked on and that wait only on the parked driver (not on the owner or an outside dependency). It records the swap in the authoritative ownership record and in the sibling's handoff (or in its own handoff, when the sibling's file can't take it). Before the area goes back, it finishes the units it opened there under its own prefix, or hands them off in the sibling's handoff; it never leaves one open in silence. When the sibling resumes, the area returns to it.
