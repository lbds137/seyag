---
id: TASK-518
title: >-
  api-credit: today's spend from the Admin hourly usage report (tokens priced by
  price-table)
status: Done
assignee: []
created_date: '2026-12-20T08:24:49Z'
updated_date: '2026-12-21T12:12:00Z'
labels:
  - seyag
  - bin
dependencies: []
priority: medium
type: enhancement
ordinal: 518000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Lila's ruling 2026-12-16 22:56 (via the Deck C Handoff): today's API spend comes from Anthropic's hourly usage report — `GET /v1/organizations/usage_report/messages`, `bucket_width=1h`, `group_by[]=model`, same Admin key (`ANTHROPIC_ADMIN_API_KEY` / `SYG_CREDIT_ADMIN_KEY_CMD`). The report returns TOKENS, not USD, so the dollar figure is computed locally from the sibling price-table (the same `rates_for`/`request_cost` machinery the hook uses). `cost_report` stays the closed-day source. Org-wide (every key, machine and service account of the org) — accepted by the ruling. Hub surfacing is DP's follow-up, out of scope here.

Live-verified shape (2026-12-20, Deck C, key from `keys get`): top level `{data, has_more, next_page}`; `data[]` buckets `{starting_at, ending_at, results[]}`; `results[]` rows `{uncached_input_tokens, cache_creation:{ephemeral_5m_input_tokens, ephemeral_1h_input_tokens}, cache_read_input_tokens, output_tokens, server_tool_use:{web_search_requests}, model, api_key_id, workspace_id, account_id, service_account_id, service_tier, context_window, inference_geo, speed}`. `anthropic-version: 2023-06-01` is accepted (same header the bin already sends for cost_report). Today's window fits one page at `limit=24` (1h granularity: default 24, max 168 buckets; `limit` counts buckets). A bucket appears only after its hour ends, with about 30 minutes of lag.

Token mapping (1:1 onto the ledger's `request_cost` inputs): `uncached_input_tokens`->input_tokens, `output_tokens`->output_tokens, `cache_read_input_tokens`->cache_read_input_tokens, `ephemeral_5m_input_tokens`->cache_write_5m_tokens, `ephemeral_1h_input_tokens`->cache_write_1h_tokens (priced at 2x input — the existing assumption). Per-model rows price through `rates_for` (exact / bracket / date / `anthropic/`-prefix normalization) + `request_cost` (long card applied). Models with no table row: tokens recorded, no cost added, listed — mirrors the hook's unpriced_models. Not priced: the fast-mode premium, server-tool requests, batch discounts — the same list the hook's pricing docstring already carries, so the usage path and the ledger path price alike.

Behavior decisions:
- `balance`, `statusline` and `balance --month` take the current UTC day's spend from the usage report when an Admin key source is set and a live grant exists; closed UTC days stay on `cost_report`. `daily` and `hook` never fetch — unchanged.
- The usage figure replaces today's ledger figure literally (the ruling names the source); its ~30-minute lag and the missing current-hour bucket are accepted properties of that source. Any fetch failure (no key, HTTP >= 400, timeout, bad shape, repeated next_page, more pages than MAX_PAGES) falls back to today's ledger figure; the command never fails; the failure is cached with the same TTL semantics (LIVE_TTL; KEY_CMD_FAIL_TTL for a key-command failure).
- Cache: a second cache file beside `api-credit-live.json` (`api-credit-live-usage.json`), same TTL/failure/validation discipline; a separate file so the two fetch families cannot evict each other's entries. The cache key's window end is stable within the UTC day.
- The estimate flag is unchanged by the usage figure: today's figure plays the same role today's ledger figure plays now (the provider path's estimate conditions — clamp, subday, settle-window — stay as they are), so the statusline's `est` appearance does not change.
- No new knob: the fail-open fallback to the ledger is the escape hatch; the flip-back is reverting the PR.
- Folded low: task-459 L162.1 — `settled_days` gets a cent-level tolerance (the `pre_anchor_material` rounds-to-a-cent rule) so ordinary rounding noise stops marking nearly every provider balance unsettled/unrecorded; the task-459 row is ticked citing this PR.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 With an Admin key source set, `balance`/`statusline`/`balance --month` take today's (current UTC day) spend from usage_report/messages — hourly buckets grouped by model, priced per model through the sibling price-table — while closed days stay on cost_report; the basis line and `--json` name today's source and figure (new fields `today_spend_usd`, `today_source`); probe rows drive the endpoint through the loopback mock (SYG_CREDIT_ADMIN_URL) and fail before the fix
- [x] #2 Any usage-report fetch failure leaves today's figure on the ledger; the command never fails; the failure is cached (no re-fetch within TTL) and the basis line names the ledger for today; probe rows cover HTTP error, bad shape and repeated next_page
- [x] #3 An unpriced model in the usage report adds no cost, records its tokens, and is listed (mirrors the hook's unpriced_models); the estimate labeling stays honest
- [x] #4 settled_days takes a cent-level tolerance (task-459 L162.1): sub-cent rounding noise no longer counts as unsettled/unrecorded; a probe row is red before the fix
- [x] #5 README row, module docstring, CHANGELOG and the completing PR's release notes carry the new source; version bumps per the versioning skill
- [x] #6 Probe shards green on cloud-test (recorded from the worktree cwd), PR -> claude-review -> automerge; never gh pr merge
<!-- AC:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
Renumbered from TASK-478 on 2026-12-21: main already tracked a different task-478 (api-credit-text-output-does-not-show-that-a-provider-sum-is-stale), so this branch renumbers its own file to TASK-518 (ordinal 518000) per the backlog skill's ID-collision rule.

2026-12-21 shipped 0.3.359 (PR citation lands post-merge): balance/statusline/balance --month take today's UTC-day spend from GET /v1/organizations/usage_report/messages (bucket_width=1h, group_by[]=model) when an Admin key source is set and a live grant exists, priced per model through the sibling price-table; closed days stay on cost_report. New --json fields today_spend_usd/today_source; the basis line names today's source. Any fetch failure falls open to today's ledger figure, cached with the same TTL discipline in a separate cache file (api-credit-live-usage.json) so the two fetch families cannot evict each other. Unpriced models record tokens, add no cost, and are listed. Folded low: task-459 L162.1 (settled_days cent-level tolerance, both directions). Probe evidence: tests/api-credit.probe.sh canary3 183 ok / 0 FAIL (2026-12-21, local single-file canary; cloud-test record on the pushed tree per AC#6).
<!-- SECTION:NOTES:END -->
