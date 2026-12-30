---
name: usage-audit
description: 'Measure Claude plan usage across every Claude Code session on this machine: weighted token spend per model and per project folder, delegation ratio, implied weekly capacity, and a machine-local drift ledger. Use near the weekly reset, after an unusually heavy day, or whenever the owner asks how much of the plan has been spent or whether the week will last.'
---

# Usage Audit

Turns the local session logs plus the live plan meter into four numbers: weighted spend per model, the share that ran in subagents rather than main loops, the implied weekly capacity, and whether that capacity has drifted since the last reading. Anthropic doesn't publish the plan limits, so the measurement has to be repeatable (same window, same weights, same aggregation), and every run leaves a ledger row so drift shows as a trend.

## Privacy boundary

The ledger is machine-local: `~/.claude/usage-ledger.md`. Never commit it, reference it from a tracked doc, or paste it into a PR, issue or commit message. Session logs carry session ids, and session ids are secrets. Aggregates ("~400M weighted this week") are fine in chat and, bare, in tracked docs.

The source project's older, source-project-only ledger is `~/.claude/projects/-home-user-Projects-example/usage-ledger.md`. Its weighted totals were computed before the dedupe fix below, so they are roughly 2x high and can't be compared with this ledger's rows. Its meter readings and dated facts (promotion end, cloud billing) still hold.

## Step 1: the window and the meter

```bash
claude-usage --json    # weekly_pct, weekly_resets_at (epoch), scoped (per-model cap, e.g. "Fable 27%")
```

The window normally opens at `weekly_resets_at - 7 days`, and that's the default `usage-sweep` uses. **An applied mid-week reset moves the window start without moving `weekly_resets_at`.** Check the ledger's latest rows and ask the owner if a reset might have been applied. If one was, pass its instant with `--since`. A wrong window start is the most common way the implied capacity comes out absurd.

## Step 2: the sweep

```bash
usage-sweep                          # every ~/.claude/projects folder, since the window start
usage-sweep --since 2026-09-24T01:15Z
usage-sweep --json                   # for the numbers you put in the ledger
```

### Per-model rates

```bash
usage-sweep --fit
usage-sweep --fit --probe START END --slug <folder>
```

Rates need dense readings, so run the poller recipe (`CLAUDE_USAGE_TTL=55 claude-usage --json >/dev/null` every 60 s) during a measurement.

It reads every main-loop session file and every `subagents/` file (subagent spend is real spend), skips `mined-corpus/`, and **counts each reply once, at its largest `output_tokens`**. Claude Code writes each content block of a reply (thinking, text, tool_use) as its own JSONL line, and each of those lines repeats the reply's usage. The input and cache fields are identical across the lines, while `output_tokens` grows as the reply streams. So summing lines overcounts about 2.2x (measured 2026-09-25 over this machine's logs: 1743M line-summed against 801M counted per reply), and keeping the first line undercounts output by about 30%. `--no-dedupe` reproduces the old line-summing method, only for comparing against old rows.

Folder names starting with `-tmp` embed a session id, so the sweep prints them as one `-tmp*` row.

Weights (fixed; don't re-derive them mid-audit): input 1x, output 5x, cache write 1.25x for the five-minute lifetime and 2x for the one-hour lifetime when the log carries the split, and cache read per model: 0.025x on fable-5-1/5-2 and mythos-5-1/5-2, 0.05x on opus-5-5/5-6 and sonnet-5-5/5-6, 0.1x on every other model. Ledger rows written before 0.3.339 weighted every cache read 0.1x, so compare totals across that line with care. Rows written before 0.3.365 counted those writes at 1.25x, so main-loop shares read lower there. Which token kind carries the bill changes with the models and the way sessions run, so read it from `usage-sweep --process` (§ What drives the bill) before naming a lever.

What the sweep can't see:
- **Cloud sessions** (`claude --cloud`, claude.ai/code) leave no local JSONL, and `claude --teleport` without a new turn doesn't write one either (probed 2026-09-25). How they bill has changed as credits came and went, so confirm the current billing with the owner rather than assuming. If they bill the plan, the meter counts them and the sweep doesn't: note cloud units in the row and treat the implied capacity as inflated.
- **Other devices** on the same plan.

An empty or tiny total indicts the invocation first: a wrong `--since`, or a wrong `--slug` (an unknown one is rejected). It doesn't show a quiet week.

### What drives the bill

```bash
usage-sweep --process --by-session
```

It covers Claude models only and reports the four token kinds, the context per call, cache starts and rewrites, and whether each compaction repaid its rebuilt cache. Read it in this order:

1. **The floor**: the context right after a compaction (the "new" median). Everything that loads on every start sits in it: rules, memory, tool lists, the summary, and each skill the session has invoked, which a compaction attaches again. When the floor is close to the compaction trigger, the session compacts again within a few calls and nothing is repaid. Two sessions measured in December 2026 started at about 170-195k tokens with the trigger near 217k: they compacted every 6-8 calls, and 1 of 289 compactions paid off. Lower the floor first: move rules to skills or path-scoped rules, and prefer `/clear` with a handoff over `/compact` when skills have piled up. Session start names such a streak once, when the last three compactions were each followed by fewer than 10 calls (component `compact-streak`).
2. **Break-even**: a compaction pays once the calls after it exceed (what the rebuild call read and wrote, minus what keeping the old context would have cost on that call) ÷ ((old context − new context) × the read weight). The medians measured in December 2026 were 31-50 calls, by model. Compact when the thread will run longer than that; `/clear` when the next unit does not need the thread. After an idle gap longer than the cache lifetime the old context would be written again anyway, so compacting there costs nothing extra. The context-size-reminder banner repeats the 30-50 calls range, so a new measurement updates both.
3. **The trigger**: the cheapest one is about new context + √(2 × rebuild cost × growth per call ÷ read weight), where the rebuild cost is the write median × its write weight. Use one model's own medians, and leave out sessions that compact every few calls, because they inflate the growth. December 2026 gave about 290k for claude-opus-5-6 (about 3.5k tokens of growth per call from a 121k start) and about 210k for claude-opus-5-5 and claude-sonnet-5-5 (1.2-1.6k).

The call that writes a compaction's summary is not in the logs, so the real break-even and the cheapest trigger are both somewhat higher.

**Guardrail check**: every cost cut you propose names the rule, hook or guard it would weaken. If there is one, drop the cut or take it to the owner.

**Per-tool attribution** (optional, for finding the lever inside one main loop): group the output tokens of one session file by tool name.

```bash
jq -r 'select(.type=="assistant") | .message.usage as $u
  | (.message.content[]? | select(.type=="tool_use") | .name) as $t | "\($t) \($u.output_tokens // 0)"' <session>.jsonl \
| awk '{s[$1]+=$2; n[$1]++} END {for (t in s) printf "%-24s out %9d  calls %5d\n", t, s[t], n[t]}' | sort -k5 -rn
```

It ranks where the calls are rather than partitioning the total: a reply's output is attributed to each tool it calls.

## Step 3: calibrate and act

`implied capacity = total weighted ÷ (weekly_pct / 100)` holds only when the sweep covers the whole meter window and no cloud or other-device spend hit the plan.

- Compare it with the prior rows in this ledger. Flag drift over ~15% as "limits may have moved" and say so, but never adopt a new capacity from one reading: a wrong window start looks identical.
- **Don't divide one model's spend by its scoped meter.** Anthropic's per-model weighting differs from ours, and per-model division has given inconsistent answers from same-day readings. For per-model questions (is Fable tight?), read the `scoped` percentage directly.
- **The meter is the instrument for pace.** Compare `weekly_pct` and the scoped percentage with pro-rata (days elapsed ÷ 7):
  - Ahead of pro-rata: name the project's lever, such as a cheaper driver model, lighter days or boundary compaction, and recommend it to the owner at the moment of the reading. That's the owner's call.
  - Comfortably under: say so and change nothing. The audit also licenses normal pace.

## Step 4: append the ledger row

```
| date | window | weighted total (deduped) | meter (all · scoped · 5h when present) | implied capacity | delegation | per-folder top 3 | notes |
```

Create the file with a header line (machine-local, never committed, weights, dedupe) if it doesn't exist. Notes carry the caveats: cloud units in the window, an applied reset, a model mix far from usual.

If a project stamps its audit cadence somewhere (the source project: `pnpm ops cadence:mark usage-audit` in its repo), stamp it there too, with the date only and no figures.

## Anti-patterns

| Don't | Why |
|---|---|
| Sum usage lines without deduping by message id | ~2.2x overcount |
| Sweep one project folder | The meter is shared by every session on the plan |
| Skip `subagents/` files | Understates delegated work and inverts the delegation ratio |
| Trust `weekly_resets_at - 7d` after an applied reset | The window start moved |
| Adopt a new capacity from one reading | A wrong window looks identical to moved limits |
| Commit the ledger or quote a session id | Machine-local by design; ids are secrets |
| Count output tokens only | Cache writes and reads were about three quarters of the weighted bill in December 2026; a low-output session can still be the expensive one |

## Related

- `session-mining`: the qualitative sibling. This skill counts tokens; that one counts friction and keepers.
- `claude-usage`: the live meter and the usage gate (`--ok`, `--wait`).
