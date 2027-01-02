# Session-mining reference: anti-patterns

## Anti-patterns

| Don't | Do instead |
|---|---|
| Re-mine a range through a lens already applied | Step 0 ledger check, per lens |
| Paraphrase and present it as a quote | Verbatim only; `[via summary]` when compaction-recovered |
| Fix a violated-rule finding with another rule | A hook, a decision-point trigger, or a workflow change |
| Land findings as "try harder" memory notes | A structural fix, or an explicit accepted-risk disposition |
| Commit or reference corpus or report content | Only operationalized outcomes enter a repo |
| Rank severity-first from one dramatic session | Recurrence across corpora is the key |
| Mine friction only | Harvest GOOD-MOVE and RATIFIED with recurrence counts |
| Keep a guard because it exists | Count trips; zero over three runs goes to the owner |
| Read the agent extract linearly | Marker-first |
| Hand-write jq to answer a question about past sessions | session-log list or grep |
| Mine procedures per session | One procedure miner over the whole window's stubs |
| Treat a shipped row as permanently closed when the PR merges | Record `recheck_after` (+7d) and `signal`, then re-count in Step 0 (`closure-recheck.md`) |
