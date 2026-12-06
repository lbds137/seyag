---
name: driver-choice
description: 'Which model should drive a session: classify the next unit of work (big-picture or drain) and recommend the big-picture lane only when the cheaper lane would do the unit clearly worse, at a clean boundary with the handoff on disk. Use at session start, when a new theme begins, when the work class changes (design to drain or back), when the weekly meter crosses its wind-down threshold, or when the owner asks which model should drive.'
---

# Driver choice

The strongest model burns the shared week fastest, so it is spent only where it clearly earns it. Best tool first, then the cheapest that does the job: a unit goes to the big-picture lane only when the orchestrator lane would do it clearly worse, never to fill the big-picture model's own cap. The session's job is to notice when the next unit belongs in the other lane and to say so at a moment when switching costs nothing.

## Lanes

Name lanes, not model versions. Inline default split: the strongest reasoning tier handles judgment and big-picture orchestration, the mid/orchestrator tier drives drains and routine orchestration (and work where cheap fails), and cheap workers + verification gates handle bounded tasks. Machine-local model roles and spend posture come from `SYG_POSTURE_CMD` when SessionStart names one, and week thresholds come from the meter's configuration, not this skill's.

| Lane | Work class | Examples |
|---|---|---|
| **Big-picture** (strongest reasoning) | Judgment that the diff can't be checked against: the shape of a thing, or a ruling, and only where the drain lane would do it clearly worse | Design and architecture; audits and session mining; process policy (rules, skills, hooks); a new subsystem; plans of record; reviews of a design |
| **Drain** (orchestrator, cheaper) | Work whose target is already settled and the job is to reach it | Ports, sweeps, backlog drains, filing, applying review rounds, routine fixes, bookkeeping, babysitting CI |

Inside any session, mechanical work still goes to workers (the `delegation` skill). The lane question is about the DRIVER's own reasoning on the unit, not the unit's total line count: a big-picture driver that specs and dispatches a drain is fine; a drain driver ruling on a design is the miss.

Ambiguous class → the lane you are already in. Half design, half drain → split it: design on the current driver, the drain dispatched.

## The meter

The plan meter (`claude-usage` on Claude lanes, or the meter named in `SYG_POSTURE_CMD`'s output) prints the weekly usage. Read it before the recommendation; never quote an old reading. The posture check (`claude-usage --posture` on Claude lanes, or `SYG_POSTURE_CMD`) prints the configured wind-down and stop thresholds beside the week's usage; quote them from it, never from memory. Default LARGE-unit hold: at or past wind-down, hold LARGE multi-hour/multi-PR units for a fresh week unless the owner opts in or the posture `SYG_POSTURE_CMD` prints gives a different threshold.

1. **Drain units** always go to the orchestrator lane (recommend a switch if you are the big-picture driver).
2. **A big-picture unit** goes to the big-picture lane only when the orchestrator lane would do it clearly worse, and the recommendation names why. Otherwise it goes to the orchestrator.
3. **At or past the weekly wind-down threshold** (`--posture`), everything goes to the orchestrator lane, and LARGE units are held (per the default above or `SYG_POSTURE_CMD`). This rule does not hold a role whose role file sets `week-exempt: true` (toggled per role via `claude-role --set`): its gates run it to the week's hard stop instead, heavy work still going to workers (the `delegation` skill).

For "will the next units fit the week" questions, run usage-sweep --since <session start> --points for this project's meter points, instead of eyeballing from the live percentage.

## When to say it

Only at a clean boundary: gates green, no agent or worktree in flight, and the handoff (the role file's Handoff and Next, or the project's status file) written to disk and said to be written. A switch starts from fresh context (never a summary/compact): the new driver must start from the disk handoff. Where the harness supports in-session switching (Claude Code), the owner uses `/clear` then `/model` (at session start, `/model` alone); otherwise they start a fresh session on the target model.

The recommendation is one line with its numbers, and it ends the turn as a blocking question (`AskUserQuestion`; agy: `ask_question`; plain text if the harness has no ask tool; two options: switch now, or stay):

> Next unit "<name>" is <class>; <why the cheaper lane would be clearly worse, or suffices>. Meter: week <N>% (wind-down <threshold>). Recommend switching to `<lane's model>` in fresh context (`/clear` then `/model` where supported); handoff written.

Then stop. The owner switches the model or session; a session never switches itself. If the owner declines, that is session state: don't re-raise it in this session unless the unit class changes or the meter crosses the wind-down threshold.

## After a switch

Where the harness has a status line and `/effort` setting, a switch can leave the old effort behind; name the mismatch flag if it shows and don't suggest a setting.

## Boundary

This skill picks the driver's lane. Which worker tier a dispatch gets is the `delegation` skill's call, and how much of the week has been spent is the `usage-audit` skill's.
