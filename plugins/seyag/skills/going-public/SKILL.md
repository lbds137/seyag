---
name: going-public
description: Checklist before flipping a repo public, publishing a gist, or making an artifact public. Use when asked to make something public, rename-with-publish, or audit publish readiness.
---

# Going public

The blocking gates below run in order; a fail in any one stops the flip until it has a disposition. The checks are generic on purpose — per-repo specifics live in the audit that runs this skill, not here.

## Blocking gates

1. **Secrets, full history.** Secret-scan the full history — `gitleaks git <repo>` — never the working tree alone. The scanner is installed on this machine via `mise`; if it is absent, that is a stop, not a step to skip. A Claude session link (`claude.ai/code/session_<id>`) in any commit message or file is a finding. Report findings redacted; the raw findings file stays local.
2. **Personal data.** Author names and emails via `git log --format='%an <%ae>' | sort -u` — noreply addresses preferred, a real address is a finding. Also match the owner's deadname (by rule, against the shared memory note — never grep the literal), third parties' real names, chat or user IDs, tailnet hostnames, and home-directory paths naming the user. In file contents, LICENSE lines and git authors alike, the owner's names other than "Lila" → flag for her call.
3. **Local-only material.** Files living only in gitignored paths, `.git/info/exclude` entries, and `docs/local/`-style folders: nothing public-bound references them, and nothing load-bearing exists ONLY unpushed.
4. **LICENSE and attribution.** LICENSE present and matching upstream — AGPL forks stay AGPL; upstream and donor attribution kept and visible.
5. **Naming.** A fork of a project that refuses AI contributions does not go public under that project's name — rename first, attribution kept. Also, in the repo name, description, topics and README title: the owner's names other than "Lila" → flag for her call.
6. **Workflows.** No hardcoded secrets (secret NAMES are fine); note the scope of `permissions:` blocks. A workflow file carrying personal paths or private-repo provenance comments is a finding; the owner's names other than "Lila" in one → flag for her call.
7. **Description and metadata.** Repo description, homepage, topics — no personal references.

"Lila" is fine in public and never justifies a scrub or a history rewrite. The deadname is always a finding. Any other name of the owner's is flagged for her call, never scrubbed on the checker's own judgment.

## Advisory checks

Repo settings (issues, wiki), stale branch names, pinned issues. Advisory by default; flip-blocking only if the owner rules them so for that repo. Repo settings preset: `bin/repo-preset apply <owner/repo>` — rebase-only, wiki off, minimal protection; adopted from Tzurot's live settings.

## Record the verdict

Findings go to the owner as a list with severities. Before the flip, each blocking finding has a disposition: fixed, ruled out with reason, or accepted for flip by the owner. Mechanical gates elsewhere may key on `SYG_PUBLISH_CHECKED=<repo>`, set only after this checklist passes (it is read from the session's environment at start: the owner restarts the session with it exported, or runs the command herself — with `!` where the harness supports shell-escape, or in a separate terminal).

After the flip, mark every local clone public with `git config seyag.publicRepo true`: it arms `private-term-guard`, which blocks the owner's listed private terms from that repo's outbound text. A repo flipped back to private gets `git config --unset seyag.publicRepo`.

Then run `seyag-git-hooks status` in the clone: the pre-push enforcement (the private-term and session-link scan of what a push sends) is active only under the global install (`seyag-git-hooks install --global`) and without a repo-local `core.hooksPath`.

## Rename is not publish

A repo may rename while private; publishing is its own gate and its own decision.
