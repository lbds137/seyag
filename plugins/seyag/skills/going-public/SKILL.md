---
name: going-public
description: Checklist before flipping a repo public, publishing a gist, or making an artifact public. Use when asked to make something public, rename-with-publish, audit publish readiness, or apply the public-docs writing standard.
---

# Going public

The blocking gates below run in order; a fail in any one stops the flip until it has a disposition. The checks are generic on purpose — per-repo specifics live in the audit that runs this skill, not here.

## Blocking gates

1. **Secrets, full history.** Secret-scan the full history — `gitleaks git <repo>` — never the working tree alone. The scanner is installed on this machine via `mise`; if it is absent, that is a stop, not a step to skip. A Claude session link (`claude.ai/code/session_<id>`) in any commit message or file is a finding. Report findings redacted; the raw findings file stays local.
2. **Personal data.** Author names and emails via `git log --format='%an <%ae>' | sort -u` — noreply addresses preferred, a real address is a finding. Also match private terms and former names via `private-term-guard` / `SYG_PRIVATE_TERMS_FILE` (never grep or write literals into public files), third parties' real names, chat or user IDs, tailnet hostnames, and home-directory paths naming the user. In file contents, LICENSE lines and git authors alike, the owner's names other than the permitted public name → flag for the owner's call.
3. **Local-only material.** Files living only in gitignored paths, `.git/info/exclude` entries, and `docs/local/`-style folders: nothing public-bound references them, and nothing load-bearing exists ONLY unpushed.
4. **LICENSE and attribution.** LICENSE present and matching upstream — AGPL forks stay AGPL; upstream and donor attribution kept and visible.
5. **Naming.** A fork of a project that refuses AI contributions does not go public under that project's name — rename first, attribution kept. Also, in the repo name, description, topics and README title: the owner's names other than the permitted public name → flag for the owner's call.
6. **Workflows.** No hardcoded secrets (secret NAMES are fine); note the scope of `permissions:` blocks. A workflow file carrying personal paths or private-repo provenance comments is a finding; the owner's names other than the permitted public name in one → flag for the owner's call.
7. **Description and metadata.** Repo description, homepage, topics — no personal references.
8. **AI-assisted disclosure.** The README carries an "AI-assisted development" section that states development is AI-assisted and, where true for the repo, that several AI models from multiple providers are used; it names the repo's real quality gate (pull request, independent review, tests, CI — whichever the repo actually runs, bookkeeping exceptions included) and says the maintainer decides product and design questions. Plain statement: no defensiveness, no jabs at critics, no model or vendor enumeration, no per-provider callouts. It must be true for the repo — never paste a process the repo doesn't run.

The permitted public name (ask the owner which one; never put it in the private terms file, which blocks every term it lists) is fine in public and never justifies a scrub or a history rewrite. The deadname is always a finding. Any other name of the owner's is flagged for the owner's call, never scrubbed on the checker's own judgment. Naming clearance is a privacy decision, not a voice exception — a permitted name does not license narrating the person's private routine.

## Advisory checks

Repo settings (issues, wiki), stale branch names, pinned issues. Advisory by default; flip-blocking only if the owner rules them so for that repo. Repo settings preset: `bin/repo-preset apply <owner/repo>` — rebase-only by default (`SYG_REPO_PRESET_MERGE_METHODS`), wiki off, minimal protection.

**Issues and PRs in other people's projects.** Read the project's contributing guide, its AI policy and how it treated recent AI-assisted posts, and cite what you found. Receptive or neutral: the owner still decides, with that evidence. Hostile or banned: don't post, and record "ruled out: upstream does not take AI contributions". A security finding goes through private disclosure whatever the stance.

## The writing standard

Public docs in a repo are written for a general audience — a stranger who finds the repo. Nothing in them assumes the reader knows the maintainer, the machine, or the private workflow; every rule below follows from that.

- **Voice.** Docs address the reader and describe the project. The maintainer is never narrated in third person: no gendered pronouns for the maintainer, no narration of the maintainer's habits, routines or machines. Where an authority role is needed, write "the owner" (a role, not a narration) or address the reader.
- **Scope.** Docs cover what the project does and how to install, configure and use it. The maintainer's personal workflow, private rulings, hardware, model lanes and fleet details stay out of public docs; what a reader needs moves into the doc itself, the rest into private notes.
- **Portability.** Wording stays hardware- and vendor-agnostic wherever the project itself is portable: describe interfaces, not one machine's setup.
- **Redirect.** Stripped detail is never deleted into silence: the public doc points at the capability; the detail lives on a private surface the doc does not leak.
- **Check.** Before a flip and on periodic hygiene passes, run the mechanical narration check (`doc-lint`) over tracked `*.md`, `*.sh`, and extensionless `#!` scripts — built-in excludes: changelogs, task trackers, `CLAUDE.md`, generated files, test fixtures (`tests/**`, `*.probe.sh`), and `doc-lint` itself; `SYG_DOC_LINT_EXCLUDES` extends them; `SYG_DOC_LINT=0` turns the check off. The check is mechanical and partial — it does not clear the whole standard; review voice and scope beyond it by hand.

## Record the verdict

Findings go to the owner as a list with severities. Before the flip, each blocking finding has a disposition: fixed, ruled out with reason, or accepted for flip by the owner. Mechanical gates elsewhere may key on `SYG_PUBLISH_CHECKED=<repo>`, set only after this checklist passes (it is read from the session's environment at start: the owner restarts the session with it exported, or runs the command themselves — with `!` where the harness supports shell-escape, or in a separate terminal).

After the flip, mark every local clone public with `git config seyag.publicRepo true`: it arms `private-term-guard`, which blocks the owner's listed private terms from that repo's outbound text. A repo flipped back to private gets `git config --unset seyag.publicRepo`.

Then run `seyag-git-hooks status` in the clone: the pre-push enforcement (the private-term and session-link scan of what a push sends) is active only under the global install (`seyag-git-hooks install --global`) and without a repo-local `core.hooksPath`. Setting `SYG_PRE_PUSH_SECRET_SCAN=1` (environment or user `config.toml`; needs gitleaks installed) makes that same hook also scan every push for secrets.

## Rename is not publish

A repo may rename while private; publishing is its own gate and its own decision.
