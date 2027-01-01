---
name: versioning
description: 'Release mechanics for a versioned project: the PR that completes the batch carries the version bump and the release notes. Use when a merge is about to land in a project that versions, when asked to bump, cut a release or write the changelog/release notes, or when a version-scheme or notes-format question comes up.'
---

# Versioning

In a project that versions, the session driving a merge bumps the version and lands the release notes in the PR that completes the batch (core rules § Driving the work). This skill is the how. For a multi-PR batch, one bump per batch, never per PR or per build: the completing PR — or a dedicated release PR — carries both.

## Defer to the project

The project's CLAUDE.md names its version file (`plugin.json`, `package.json`, `manifest.json`, ...) and where notes land (`CHANGELOG.md` or the release PR body); it may also pin the version scheme. A scheme recorded for the project outside this skill — in its CLAUDE.md or the project's versioning notes — wins over the defaults below the same way, including a record that the project does not version at all: a project with no version field and no consumer of one takes no bump and no notes, and adopts the defaults here when a consumer appears. Unnamed → ask the owner; do not guess. If the notes file already carries a format preamble, the preamble wins over everything below.

## Version scheme

- Start at 0.1.0. 1.0.0 ships when real users rely on the project; that is the owner's call, so ask when it looks true.
- Before and after 1.0: a batch with a new feature or changed behavior → minor; anything else → patch.
- Major only when something people already use breaks, and only with the owner's yes. Before 1.0 a breaking change is a minor.
- No open-ended prerelease counter: a `-beta.N` suffix names the release it leads to and the condition that ends it. A project already on one stays on it until the owner decides. A project at a number this scheme would not have given keeps that number and follows the scheme from its next bump.

## Notes format

One `## <version> - <YYYY-MM-DD>` section per release, newest first; the date is the day the version lands — the merge day, not the day the notes were drafted. Under it, `###` categories in this fixed order, empty ones omitted: Breaking Changes, Features, Bug Fixes, Improvements, Chores, Tests. Items are `- **scope:** description (#PR)`. Add a compare link when the forge has one.

## Citing the PR number

- The notes item cites `(#PR)`, but the release commit is written before the PR exists. Issues and PRs share one counter, so predict the number as the newest one + 1:
  ```bash
  echo $(( $(gh api 'repos/{owner}/{repo}/issues?state=all&per_page=1&sort=created&direction=desc' -q '.[0].number') + 1 ))
  ```
  Re-run it right before opening; if it moved, amend the cite first. Open the PR non-draft; check the real number; on a mismatch push a fix commit (safe on a non-draft PR: no ready flip to race).
- A PR that must open as a draft and get the cite afterwards: push the cite, wait until that push's review run exists (`gh api "repos/{owner}/{repo}/actions/runs?head_sha=$(git rev-parse HEAD)" -q '.workflow_runs[].name' | grep -Fx '<review workflow name>'`), only then `gh pr ready` (if none appears within ~2 minutes, the workflow does not run on that push, so flip ready anyway — the ready event dispatches its own run). A ready flip seconds after a push can leave the surviving review run on the push's draft payload, so an automerge job skips; `pr-ci-wait` reports `CI_GATE_AUTOMERGE_SKIPPED`, and close plus reopen re-triggers.

## Source of truth

Write items from the batch's commit subjects, never from memory — the range is `<prev-release-base>..HEAD` on the PR branch, written before the merge lands (the bump-and-notes commit itself is not an item):

```bash
git log --format='%s' <prev-release-base>..HEAD
```

Collapse review-round fixups into their parent item: one notes item per user-facing change.

## Two-theme cut

Notes spanning more than two themes read as a grab-bag: propose splitting the batch instead of writing one.

## Floor checklist

A bump that changes a compatibility field — a minimum host version, `engines`, permissions — is a compatibility-floor claim: it cites the probe that verified the floor (core rules § Evidence and claims). No probe, no floor bump.
