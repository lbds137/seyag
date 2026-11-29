# Test tiers and test kinds

Reference for [SKILL.md](../SKILL.md) §6. A project maps these onto its own runner and file names.

## 1. Tiers

Toby Clemson's microservice testing taxonomy (https://martinfowler.com/articles/microservice-testing/). Five tiers, most isolated first. `test-tiers check --doc FILE` reads column 1 of the table between the markers and fails when it and the tier list (`SYG_TEST_TIERS_LIST`, default these five) drift, so keep the markers on their own lines; tests/test-tiers.probe.sh runs it against this file.

<!-- test-tiers:start -->
| Tier | Scope | Real vs faked |
|---|---|---|
| Unit | One class or small group; business logic | Collaborators mocked (solitary) or real and observed (sociable) |
| Component | One whole service in isolation | Its datastore is part of the unit (an in-process DB); external services stubbed |
| Integration | One module against ONE real external dependency | The dependency is real (or a faithful double; say which, since a double proves the request side, not compatibility); verifies the communication path: protocol, serialization, error handling |
| Contract | Agreement between two parties on one interface, consumer-driven | Neither full service booted |
| E2E | The deployed system as a black box, run as user journeys | Everything real |
<!-- test-tiers:end -->

## 2. Which tier for which logic

- Business or domain logic: unit.
- Cross-boundary and application logic: contract and component, plus integration against live dependencies.
- Don't over-mock cross-boundary logic. Mocks there are brittle and test the mock, not the boundary.

## 3. "Contract" means two parties

A schema test (which inputs one schema accepts and rejects) is unit-tier: one type's own rules. Reserve "contract test" for two parties agreeing. A payload-shape check on one side only is still a schema check.

## 4. Golden-fixture contract pattern

For parties that can't import each other (separate services, or a boundary rule forbids it). Two halves share one committed JSON fixture:

- **Producer half** (`InvoiceEnvelope.producer.test`): drives the REAL producer with external deps faked and snapshots its output to the fixture, in a stable serialization (sorted keys, fixed IDs and timestamps). Unit-tier when it drives only the producer with fakes; label it by its scope otherwise.
- **Consumer half** (`InvoiceEnvelope.contract.test`): reads the SAME committed fixture and validates it against the consumer's real schemas and code. Contract-tier.

A legitimate producer change fails the strict compare. Regenerate the fixture on purpose (the runner's snapshot-update flag, on the producer test only) and commit the diff, so the change is reviewed on both sides. One fixture proves one example: add fixtures for variants that drift (omitted optional fields, versions, error envelopes), and run both halves when a fixture changes.

## 5. Decision flowchart

Pick by the test's primary guarantee, in order; the first match wins:

```text
1. E2E          a user journey against the deployed system
2. Contract     two parties agree on one interface
3. Integration  one adapter against one dependency, real or doubled (say which)
4. Component    one service's assembled behaviour in isolation
5. Unit         focused logic, one class or small group
```

Name and place a test by its primary guarantee.

## 6. Naming tiers in files

A project can name each tier by a file suffix (e.g. `.component.test`, `.integration.test`, `.contract.test`, plain `.test` for unit) so a pure suffix check classifies every file. The project owns the map. `test-tiers classify` and `test-tiers report` apply such a map (`SYG_TEST_TIERS_MAP`, opt-in, longest suffix wins; prefix names like `test_x.py` are out of scope); a path no suffix matches classifies as `-`, and `report` prints the per-package tier distribution of matched paths only, report-only.

## 7. Other test kinds (orthogonal to tier)

- **Property-based:** generate inputs from arbitraries over real wire shapes at a boundary, and real domain types inside it, never toy types. Shrink a failure to a minimal case and commit it as an example test beside the property, not instead of it.
- **Mutation testing:** see [SKILL.md](../SKILL.md) §4 (coverage vs mutation bullet).
- **Snapshot:** good for large stable structures (a generated command tree, a serialized envelope). It misleads when snapshots are updated in bulk without reading the diff, or when they capture volatile fields. Keep them small and stable-serialized, and review every snapshot diff like code.
- **Smoke:** a few fast checks that the deployed thing starts and its main path answers. Not a substitute for the tiers above.
- **Human verification, last resort:** only for what no test can reach (real-device rendering, feel, a third-party UI's truth). First check whether logs already prove it.
  - Each ask is self-contained: exact repro path, the invariant under test (so an equivalent action counts), masking state that could make it pass falsely and how to reset it, the expected observable (checked against the code), how to report.
  - Each item carries a confidence tier: high (ships without a manual round) or needs-check (with the one-line reason).
  - Only needs-check items reach the human, batched into one pass, written to a durable file not chat, and closed with runtime evidence (logs) when the visible outcome can't prove the new path ran.

## 8. Per-tier triggers

A tier outside the default run needs a named trigger, or it doesn't run. Each row names a runnable command or CI job and when it runs (before merge, nightly). The project fills a table like this:

| After a change of kind | Run (command or CI job) | When |
|---|---|---|
| the command or route table | the component tier job | before merge |
| a schema shared with another service | the contract tier job | before merge |
| a DB migration or query | the integration tier job | nightly |

## 9. Definition of done per new file kind

A checklist the project fills, framed as behaviour, not file counts. Example rows:

| New kind of change | Done when |
|---|---|
| service behaviour | covered at the narrowest tier that can prove it (component for assembled behaviour) |
| schema | its accept and reject rules are pinned by a unit (schema) test |
| cross-service payload | a golden-fixture producer + consumer pair exists |
| mode | the mode contract table, the real-chain test, and the recorded mutation ([SKILL.md](../SKILL.md) §5) |
