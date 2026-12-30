# Changelog

All notable changes to the seyag plugin. Newest first. One `## <version> - <YYYY-MM-DD>` section per released version; under it, `###` categories in fixed order — Breaking Changes, Features, Bug Fixes, Improvements, Chores, Tests — empty ones omitted; items are `- **scope:** description (#PR)`, written from the version's merged commit subjects.

## 0.15.0 - 2026-12-29

### Breaking Changes
- **hooks:** the new `role-file-size-guard` (on by default, `SYG_DISABLE=role-file-size` turns it off) blocks `Edit`, `Write`, `MultiEdit`, and `Bash` writes that would leave a role file past `SYG_ROLE_SIZE_LIMIT` (default 10000 UTF-16 units) unless the write strictly shrinks an already-oversized file (#1018)
- **hooks:** `env-print-guard` widens secret-file read coverage to `rg`, `sed`, `awk`, `bat`/`batcat`, and the `Grep` tool (except `files_with_matches`/`count`), adds `.netrc` and private key files (`.pem`, `.key`, `.p12`, `.pfx`, `.p8`, `.jks`, `.keystore`, `.ppk`, and SSH `id_*`/`identity`), tracks per-command variable paths, and keeps downstream printers judged instead of excusing them as consumers (#1022)
- **hooks:** `SYG_ALLOW_BROAD_WALK=1` and `SYG_ALLOW_NO_PRIORITY=1` now approve only the pipeline they stand in front of, not every command in a compound line (#1024)

### Features
- **hooks:** `worktree-branch-guard` rewrites safe denied `git worktree add` branch names (preferring `worktree-agent-<rest>`) instead of refusing them (`SYG_WORKTREE_BRANCH_REWRITE=0` restores plain blocks) (#1007)
- **backlog-lint:** fails when an uncommitted change to a `backlog/tasks/` card drops lines from its notes section relative to `HEAD` (`SYG_BACKLOG_NOTES_CHECK=0` disables for a deliberate rewrite); shares `lib/backlog_notes.py` with `prepush_backlog.py` (#1008)
- **git-hooks:** `seyag-git-hooks` adds a `direct-push` entry point so repos with a custom `core.hooksPath` can delegate direct-push checks from their own `pre-push` hook, failing closed when the helper is missing (#1012)
- **hooks:** opt-in `owner-command-shape-check` Stop hook (`SYG_ENABLE=owner-command-shape`) checks owner-directed command blocks in closing replies (#1014)
- **hooks:** `context-block-gate` allows task-list tools (`TaskCreate`, `TaskUpdate`, `TaskList`, `TaskGet`) and `;`/`&&`-chained read-only Bash commands while armed or stopped, and supports a short-handoff `SYG_CONTEXT_BLOCK_SIZE_HINT` line (#1019)

### Bug Fixes
- **relay-ruling:** contains `--transcript` paths to configured transcript roots, prefers harness session ids, and excludes relayed/`isMeta` answers (#1004)
- **claude-role:** locks the parent role directory across read, modify, and replace (`lib/role_lock.py`) so concurrent writes do not clobber each other (#1005)
- **hooks:** `lossy-pipe-guard` catches wait-loop exhaustion, negated-gate failure-arm launches, exit-on-failure shapes, and `launch --help` (#1006)
- **hooks:** `outbound.py` recognizes path-qualified `env` wrappers on pushes in `push-bypass-guard`, `session-url-gate`, and `private-term-guard` (#1009)
- **hooks:** `shell_state.py` disables variable expansion after `declare`/`typeset`/`local -n` namerefs and voids tracked env vars after `eval`, `source`, and function calls (#1013, #1017)
- **hooks:** shared shell scanning now judges command substitutions inside shell-read heredoc bodies (#1020)
- **hooks:** removes fail-open catch-alls across the remaining fail-closed hooks (`publish-gate`, `env-print-guard`, `pr-merge-review-check`, `pr-body-ref-gate`, `session-url-gate`, `push-bypass-guard`, `private-term-guard`, `upstream-submission-guard`) while keeping top-level lib load errors fail-open (#1021)
- **statusline:** Fable and extra-usage labels now respect `SYG_STATUSLINE_LABEL_COLOR` (#1023)
- **tests:** `release-notes-check.sh` includes commits reachable from `--base` on non-skipping runs so diverged base branches match CI's merge-ref (#1027)

### Improvements
- **skills:** moves general working notes into `pr-monitoring`, `delegation`, and `eval` skills and adds `skills/delegation/harness-facts.md` (#1010, #1011)
- **hooks:** shares the once-per-session marker helper in `hooks/lib/once_marker.py`; with `HOME` unset, `command-rules-guard` and `ask-quiet-hours` now show the notice on every call instead of falling back to the passwd home (#1015)
- **lib:** shares the parameterized control and bidirectional-character regex in `lib/control_chars.py` (#1016)
- **docs:** drops private project and machine names from `docs/install.md`, `docs/hooks.md`, `docs/tools.md`, and `docs/skills.md` (#1025)
- **docs:** splits `role-start` into its own `SessionStart` command in the `docs/install.md` plugin-disabled recipe (matching `hooks.json`) (#1029)

## 0.14.0 - 2026-12-28

### Breaking Changes
- **hooks:** the new `push-bypass-guard` (on by default, `SYG_DISABLE=push-bypass` turns it off) refuses the push shapes that skip the pre-push direct-push check, such as `--no-verify` or a moved `core.hooksPath`, in private repos too (#997)

### Features
- **statusline:** opt-in `SYG_STATUSLINE_HOST_COLOR` (six hex digits) colours the host label of an unknown lane; unset, the label stays gray (#1003)
- **role-start:** opt-in SessionStart hook that runs `claude-role`. Before enabling it, drop a hand-wired `claude-role` hook; keep a hand-wired wrapper that adds its own defaults or checks and leave this off. An unreadable preamble file now warns once (#998)
- **relay-ruling:** `--check` says by exit status whether a quote is the owner's (0 yes, 3 no) and prints nothing for either (#1002)
- **docs:** per-hook agy coverage, generated from the wiring (#993)

### Bug Fixes
- **hooks:** a fenced command that an ask carries now needs a closing repeat, as `!` commands and URLs do (#992)
- **agy:** ask calls read a converted, timestamped transcript, so `ask-quiet-hours` sees that the owner has just typed (#994)
- **hooks:** `backlog-priority-guard` judges more shell-wrapper shapes (`$SHELL -c`, `source`, `flock -c`) (#995)
- **hooks:** `discard-guard` lets a skip-worktree or assume-unchanged file through when it equals git's copy, and denies when it differs, cannot be compared, or git does not hold its blob (#999)
- **parity-matrix-lint:** a branch tip that merged main is no longer read as a PR merge ref (#1000)
- **hooks:** `section-write-guard` now keeps protecting text that follows an H1 or an indented H2 inside a protected section (#1001)
- **mutation-canary:** exits 3 and keeps the journal when a target changed before the apply, instead of overwriting the change (#1001)

### Tests
- **probes:** early-exit hooks are fed with here-strings, not pipes (#996)

## 0.13.0 - 2026-12-27

### Features
- **hooks:** a `glob-section: NAME` line in the clock-stamp paths file limits the future-time rule of the glob above it to that section (`*` = the whole file). Config files without the line behave as before (#989)

### Bug Fixes
- **hooks:** `clock-stamp-bash-guard` now reads the default paths file, as `clock-stamp-guard` does (#989)
- **hooks:** a `discard-guard` deny no longer says to approve a prompt, because a deny has none (#990)

### Chores
- **cloud:** the repo's own settings no longer register the `cloud-gate` SessionStart hook, which could stop a test-only cloud launch before its class was known (#988)

## 0.12.19 - 2026-12-27

### Breaking Changes
- **hooks:** `env-print-guard` now stops the Read tool on an env file (`.env`, `.env.*`, `*.env`, any letter case). Because Edit needs a Read first, the Edit tool can no longer edit an env file; shell edits still work (#987)
- **hooks:** `discard-guard` and `force-push-guard` now block the command when they crash or time out, instead of allowing it (#987)

### Features
- **hooks:** `env-print-guard` now stops `cat`, `tac`, `head`, `tail`, `less`, `more`, `nl` and `grep` from printing an env file. Example files and reads that print no values pass (#987)

### Bug Fixes
- **hooks:** `run.sh` no longer lets the guards go quiet: a broken temp dir falls back to another folder, a fail-closed check that crashes now blocks the call, and a project copy of a hook replaces the plugin's only when the project's settings wire it (#987)
- **hooks:** `SYG_ALLOW_RM=1` and `SYG_ALLOW_CACHE_RM=1` now approve only the command they stand in front of, not every delete on the line (#987)
- **hooks:** `force-push-guard` now asks about a force push from a repo in a temp dir when its remote is somewhere else, or when `--git-dir`, `GIT_DIR`, a swapped `HOME` or a config override can send it elsewhere; `discard-guard` applies the same to `--git-dir` and `--work-tree`. An exported `GIT_CONFIG*` variable earlier in the command now counts too (#987)
- **hooks:** `discard-guard` now asks about `git checkout` and `git restore` run under `xargs` or `parallel` (#987)

## 0.12.18 - 2026-12-27

### Bug Fixes
- **hooks:** `pr-merge-review-check` now arms on a merge with no PR number, or one that names a branch, when a comment holds an apostrophe or a quote is left open elsewhere in the command; an apostrophe in a comment also no longer makes it read a number out of heredoc prose (TASK-154) (#986)

### Improvements
- **docs:** the README is short and public-facing, with the detail moved into `docs/` and a probe that checks the coverage (TASK-616, TASK-39) (#985)

## 0.12.17 - 2026-12-27

### Improvements
- **rules:** the core rules now say that text between tool calls may never reach the owner, so findings and questions go in the turn's final message (TASK-615) (#984)

## 0.12.16 - 2026-12-27

### Bug Fixes
- **hooks:** an apostrophe in a data heredoc no longer hides later commands from the guards when the same command feeds a shell its script (TASK-152) (#983)

## 0.12.15 - 2026-12-27

### Features
- **hooks:** with `SYG_EVENT_CMD` set, that command gets one JSON line on stdin per session event: an ask opened, a turn ended, a boundary pick named, a handoff written. It runs detached with a 5 s limit and cannot change a hook's result; unset, nothing runs (TASK-93) (#982)

## 0.12.14 - 2026-12-27

### Bug Fixes
- **hooks:** the handback gate and the handoff-pick exemption now count running Monitors and async Agents (TASK-254) (#981)

## 0.12.13 - 2026-12-27

### Features
- **git-hooks:** `pre-push` refuses a push that leaves a backlog task card with less than half of its recorded notes, as `backlog task edit --notes` does when it replaces them; a move, a split into another card or a demote that keeps the text passes, and `SYG_PRE_PUSH_NOTES_CHECK=0` turns it off (TASK-608) (#980)

### Improvements
- **skills:** backlog-md says which `task edit` flags replace what is there, and to add notes with `--append-notes` (TASK-608) (#980)

## 0.12.12 - 2026-12-27

### Features
- **bin:** `card-fate` refuses a PR that claims a backlog card and leaves it neither Done with its boxes ticked nor In Progress, assigned, with a `Stays open:` line (TASK-600); `pr-open` runs it in any repo with a `backlog/config.yml`, this repo's CI runs it on pull requests, and `SYG_CARD_FATE=off` turns it off (#979)

### Improvements
- **skills:** backlog-md states what happens to a claimed card, and that the project's own work goes in the backlog while issues are for outside reporters (TASK-600, TASK-592) (#979)

## 0.12.11 - 2026-12-27

### Bug Fixes
- **hooks:** blocking-question-channel-check and context-block-gate no longer lock a session between them (TASK-606): on a `SYG_BQ_NO_RC_LANES` lane a delivered SendMessage still credits when only record-keeping (a handoff or backlog file, a `claude-role` note, a handoff command, the pick) follows it; the stop block says that an ask already sent needs one line and a second stop; the context gate lets the call that block demanded through once, passes `ToolSearch`, and its armed text names the way out when another guard refuses the handoff write for size (#978)

### Chores
- **cloud:** re-copy the cloud-guard hook from its upstream and port its probe rows (#977)

## 0.12.10 - 2026-12-27

### Bug Fixes
- **hooks:** upstream-submission-guard prints its `--check` preflight as a relative or `~` path, so a copied command no longer carries the absolute home path (#976)

### Tests
- **hooks:** upstream-submission-guard pins that a `$` in `-R`/`--repo`/`GH_REPO` stays unverifiable, against the shapes a resolver for it would have let through (#976)

## 0.12.9 - 2026-12-25

### Bug Fixes
- **hooks:** blocking-question-channel-check (TASK-587): on a `SYG_BQ_NO_RC_LANES` lane the formal channel is SendMessage to the coordinating session — the ask tool and PushNotification never credit there; the no-RC fire banner names the lane's formal channel instead of a false "used neither AskUserQuestion nor PushNotification", the in-window start-it advice names SendMessage there, and the probe pins the formal-tool × lane credit matrix (#974)
- **hooks:** session-start skips whitespace-only and carriage-return values of the driver-line knobs (MEM_GATE, LONG_JOB, CROSS_REVIEW) the way SYG_POSTURE_CMD already does, and its cross-family review line scopes itself to a local review — an automated PR review satisfies the gate (#974)
- **cloud hooks:** the vendored cloud-gate re-copies the canonical upstream's current body (`3e8972d6`, digest `11841805391ef023`), which resolves a `--session-start` run's class from git state — a `cloud-test/*` branch or a `cloud-test/base-<sha10>` ref on origin judges test-only, anything else judges implementation — so suite sessions no longer refuse at startup when the week sits past the implementation verdict's stop; the probe pins the new digest and ports the upstream class-resolution rows R1-R12 (#975)

### Improvements
- **core rules:** the formal-channel paragraph covers no-RC lanes and one notification per turn; the ask-retry line keeps its "at least" wording; the toggle line names where a flip-back is recorded; the hedge line reads "an instruction, not a spec" (#974)

### Chores
- **changelog:** 0.9.0 gains a pointer to the moved zai-usage recalibration note (#896 low); the 0.10.0 compact-streak item now says the streak counts automatic compactions — a manual last or second-last compaction gives no line (#905 low) (#975)

## 0.12.8 - 2026-12-25

### Bug Fixes
- **hooks:** blocking-question-channel-check (TASK-451): a closing status line like "no questions are waiting on you" was read as a pending ask because the negator walk stopped at the subject noun; "no" now negates through up to two subject words, while a comma, "but" or a longer gap still fires (#973)

## 0.12.7 - 2026-12-25

### Improvements
- **statusline:** one colour per company on every surface (TASK-596): the claude.ai plan label and the platform.claude.com API label wear the Claude coral (217,119,87) the CC label already uses, instead of ivory; the z.ai label moves from (11,127,255) to (16,130,255), which clears WCAG AA on #1c1c1c (4.59:1, was 4.46:1) (#972)

## 0.12.6 - 2026-12-25

### Bug Fixes
- **hooks:** `shell_state.walk` now records each deferred substitution span's deferral-state anchor snapshots (word-spelled cap-depth spans, unplaced spans by containment, and walked-piece union fallback, preserving `unknown`). `push-tree-guard` and `upstream-submission-guard` replay leftover spans only from their recorded anchor states with replay-time dedup removed, so real cap-depth recurrences are never skipped and phantom worlds cannot corrupt the recorded commit tree or over-block unquoted captures followed by `cd`. Both guards also honor runner directory changes (`env -C`, `sudo -D`) via shared `effective_state` (#971)
- **hooks:** heredoc-body spans anchor fail-closed to the full world union (containment matches for them are coincidence), and a multi-anchor replay of a multi-command span folds disagreement into one unknown-tree commit (#971)

## 0.12.5 - 2026-12-25

### Bug Fixes
- **hooks:** the leftover-replay dedup of six substitution-span walkers stored rich keys but matched only the argv part, so a cap-depth span repeating an already-judged command after a `cd` (or in a changed environment) was skipped as already judged — an ungated command for the submission guards, an ungated publish for publish-gate (issue #69). The dedup now compares the full judgment-exact key (argv, directory, environment) at six of the seven walkers: upstream-submission-guard, publish-gate, force-push, discard, live-checkout and worktree-branch — push-tree is excluded and fixed separately because its replay also writes the recorded commit tree; same argv in the same directory stays deduped (#970)

## 0.12.4 - 2026-12-25

### Bug Fixes
- **hooks:** blocking-question-channel-check (TASK-589): an answered `AskUserQuestion` stops crediting the formal channel once any tool call follows its answer, and an errored or deny-marked ask never credits in either window — a stale answer can no longer clear a closing question asked later in the turn (#969)

### Improvements
- **hooks:** blocking-question-channel-check credits a `PushNotification` only when its result is not errored, it postdates the last answered ask, and it is the turn's last tool call or carries the same question; a closing asking to start the session's own next unit gets start-it advice instead of re-ask advice, and a rejected write-down keeps the write-down guidance (#969)

## 0.12.3 - 2026-12-24

### Features
- **hooks:** ask-quiet-hours (TASK-583): during `SYG_ASK_QUIET_WINDOW` (unset = off) a PreToolUse hook denies non-urgent `AskUserQuestion` calls, names the window end, tells the session to write the question down and carry on, and offers `metadata {"source": "urgent: <why>"}` as the stated-reason escape; an owner prompt, owner mid-turn message or ask answer within `SYG_ASK_QUIET_OWNER_ACTIVE_MIN` minutes (default 30) bypasses the hold (#968)
- **hooks:** blocking-question-channel-check accepts a closing that says a question is written down until the window's end, and no longer counts a PushNotification as the formal channel, while quiet hours hold (#968)

### Bug Fixes
- **core rules:** "retry it hard" now reads "has failed (not been refused) before" — a refused ask is excluded, folding the owner's 2026-12-24 ruling (TASK-587) — and the ask-quiet-hours refusal tells the session to write the question down (#968)

### Improvements
- **command-rules-guard:** an ask verdict during quiet hours carries one line warning that the prompt will sit until the window ends (#968)

## 0.12.2 - 2026-12-24

### Bug Fixes
- **core rules:** a non-blocking owner decision now says to end the turn at the ask, and lanes listed in `SYG_BQ_NO_RC_LANES` are told to message the coordinating session, as the stop hook's banner already does (#967)

### Chores
- **review workflow:** a comment marking the live proof of the merge mode (#966)

## 0.12.1 - 2026-12-24

### Features
- **statusline:** a loopback base URL (`127.0.0.1` or `[::1]`, any port) shows as `localhost` in the lane spot — display only; lane detection and quota reads keep the raw address, `localhost` itself and loopback lookalike hosts (`127.0.0.1.example.com`) show unchanged (#964)
- **statusline:** new opt-in `SYG_STATUSLINE_HOST_LABEL` shows a chosen label in place of an unknown lane's host; known lanes (Anthropic, z.ai, OpenRouter) keep their names, control characters are stripped and the value is capped at 64 characters (#964)

### Bug Fixes
- **statusline:** a readable display name shows whatever the id looks like: a path-like or bare-hash id alone no longer replaces it with `local model`, and the table can also key a display name that is itself a listed id, after the exact id and the id without its bracket tags (#964)
- **week-burn-window, context-audit, pr-monitoring, pre-push:** a refused value is quoted as typed, an unencodable stdout survives, and several or unreadable push URLs stop the push; GH_TIMEOUT now covers every `--paginate` page, closing the carried lows of #960, #895 and #892 and the prepush_direct.py comment half (#963)
- **proc-scan:** trailer parse by string compare (z_list style) plus deadline and ancestor-args documentation, carrying the lows of #911 (#965)
- **split-scout:** count_lines covers the full 8192-byte binary window, carrying the low of #915 (#965)
- **homes-check:** proc-walk row widened and a new root-row count row added, carrying the lows of #911 and #917 (#965)
- **driver-busy-hours:** the long-job stop row reads the unit state, carrying the low of #926 (#965)
- **agy:** the transcript-conversion scrub gains the bidi character set, with a red-first probe row, carrying the low of #954 (#965)

### Improvements
- **gate-sandbox:** the toolchain walk documented in README (TASK-459 L188.4) (#965)

### Tests
- **probe-durations:** week-burn-window re-timed after the agreement grid went parallel: 13.6 s → 7.8 s median on the VM (#963)
- **worker-tree-check:** mode-000 probe guards re-phrased to effects and a new sub7 directory probe (TASK-459 L188.4), carrying the low of #920 (#965)
- **security-sweep:** setup rows split (#965)
- **process-baseline:** row 23's skip word corrected, carrying the low of #951 (#965)
- **homes-check:** the shown-text-control-set row counts the deliberate third spelling (#965)

## 0.12.0 - 2026-12-24

### Breaking Changes
- **guards:** under agy, a guard's ask is now a deny. On agy 1.6.3 a force_ask runs the command without a prompt when toolPermission is always-proceed, so what read as a question let the command through unseen. SYG_AGY_ASK=ask, in the environment or user config, restores the prompt for an agy set to request-review (TASK-575, #936)
- **pre-push:** a push that reuses a task id is refused; the check is on by default, and SYG_PRE_PUSH_TASK_ID_CHECK=0 turns it off. A renamed task is told from a reused id by history, not by date, and SYG_TASK_NEW_CMD (new, unset) names a project's own create-a-task command (TASK-570, #937)
- **backlog-lint:** a store whose priorities list holds urgent refuses more than SYG_BACKLOG_URGENT_MAX open urgent tasks (default 5); a live Merged card with no id is a finding with its own summary line, and SYG_BACKLOG_URGENT_MAX is read only when the store lists urgent; the pre-push lint sees completed/ and archive/tasks/, and reads them only when the config mentions merged; the backlog-md skill gains a filing rule for urgent tasks. A Merged status with merged_into names the task it folded into, and a Merged card must name its parent in stores that declare Merged (TASK-542, #956; TASK-578, #939; #958)
- **shellcheck-gate:** the declared peak SYG_SHELLCHECK_PEAK_MB defaults to 2048 instead of 981, the measured run's peak, and a run that passes the peak says so; the gate then wants 4096 MB available, not 3029 (TASK-567, #919)
- **claude-usage:** a usage cache that is not exactly one JSON document reads as no data in every mode, so --ok fails with meter=cache; two concatenated documents used to pass on the first one's figures (TASK-293, #957)
- **context-audit:** weigh counts rules reached through a symlinked folder, so TOTAL can go up and an existing --budget gate may trip (#958)

### Features
- **command-rules-guard:** asks about or denies commands from the user's own list: one `ask PATTERN` or `deny PATTERN` per line in SYG_COMMAND_RULES_FILE (default ${XDG_CONFIG_HOME:-$HOME/.config}/seyag/command-rules). It does nothing until the file exists. A reason that comes after a tab or as `#why` is kept, and a pattern holding a tab or double space matches; a reason starts at the first whitespace followed by `#`, so a pattern can no longer hold one; `deny rm -rf *` matches `rm -rf ""` again, and an exact rule matches when empty arguments trail; the config notice shows once per session, and an error inside the check gives a notice instead of silence. New component `command-rules` (TASK-422, #938, #940, #943, #949)
- **checkout-hold:** a live checkout can be held, with the reason named, so a pull of it is refused (TASK-475, #922)
- **statusline:** SYG_STATUSLINE_MODEL_NAMES, a path to a JSON object, names models on the statusline: exact id first, then the id without `[1m]`-style tags; `local model` shows only with a valid table (`{}` is enough), and an id with two or more slashes counts as a path until listed. Environment or user config only (TASK-581, #947)
- **hooks:** say when a subagent's model alias leads to a non-Claude model. New component `subagent-alias`, on by default in `full` (TASK-571, #931)
- **pre-push:** warn when the pushed branch's PR is already merged or closed; it never blocks, one gh call per pushed branch, and SYG_PRE_PUSH_PR_STATE=0 turns it off (TASK-84, #953)

### Bug Fixes
- **guards:** a command nested in text a shell runs is judged at any depth; a PR body file is judged by what the command writes into it, as of the PR command that names it; worktree-branch-guard judges the branch git creates when only a remote has the name — git makes a local branch of that name and ignores -b and -B, so a compliant -b used to pass and still left a misnamed branch, and the fix starts from the remote ref; private-term-guard and session-url-gate read a command nested up to eight substitutions deep (TASK-200, #925; TASK-381, #928; TASK-64, #942; TASK-568, #933)
- **ask-pretext-guard:** no longer blocks an ask for "see below" or "shown below" (they mean the dialog's own options), for somebody else's "last message", or for a pointer phrase inside an option preview; a `!` line inside a fenced block is listed once, as the block (TASK-69, #945)
- **hooks:** a transcript line nested too deep no longer switches a hook's check off, and the launch record counts every form of a Claude id as Claude (TASK-573, #932; TASK-574, #935)
- **session-log:** a transcript line nested too deep costs one record, not the run, and a wrong-typed text or content field costs its line (TASK-572, #927)
- **session-log, driver-busy-hours, zai-usage:** an agy session whose only workspace is a .git folder keeps its project, and a URI naming another host gives none; list, stats and asks no longer crash on a text or content of the wrong type; an error opening with "[Destructive" is no longer listed as a denial; zai-usage counts NaN, Infinity and negative token values as 0. zai-usage and driver-busy-hours need the plugin's lib/ folder beside bin/: a symlink works, a lone copy of the script fails at once (#941)
- **claude-usage, context-audit:** a transcript line nested too deep no longer stops the readers, and a two-document cache is no longer logged (#930, #959)
- **context-audit:** finds the right memory folder and startup transcript, one slug rule; weigh and refs never read under a mount and no longer crash on unreadable files; weigh no longer walks a whole project or home through a rules link that holds it, and names the link in a note; a rules or memory file with an undecodable or multi-line name no longer ends weigh or refs or splits a row, and a .claude/rules that itself links to the project is named in a note instead of walked (TASK-50, #952; #954; #959; #960)
- **statusline:** the model name got from the harness is cleaned before it is shown; a backslash counts once when wrapping, and bidi marks are dropped from names (#954, #950)
- **shellcheck-gate:** a declared peak with leading zeros is checked instead of skipped in silence (#960)
- **week-burn-window:** a refused value is named by its real flag and echoed as typed (#960)
- **fixup-push:** the help says the printed manual commands run with your replace refs and grafts, and how to turn them off (#960)

### Improvements
- **claude-usage:** reads its usage cache in one jq pass: the --ok median on a loaded host went from 86 to 65 ms (TASK-293, #957)
- **rules, skills:** a project's settings.json is documented as trusted with the repo; the backlog-md skill says how a task waiting on the owner is written and keeps colons and quote marks out of wait text; the delegation skill makes a unit's new files visible to tracked-file checks before the gates (TASK-78, #955; TASK-569, #934; TASK-507, #952)

### Chores
- **session-tools:** one slug_of_cwd for workspace paths, one lib insert per tool (#948)
- **homes-check:** a count row base-url-host, max 2 (#959)

### Tests
- **probes:** unreadable-file rows are guarded by their effect, three more `.git` aliases are covered, and probe notes are updated; wait and kill rows no longer race a busy machine, and rows that catch slow code measure CPU time, not elapsed time (#920, #923)
- **review-workflow probes:** their lane, fallback and outcome scripts are run, and they share one reader for the workflow's steps (#924, #929)
- **probes:** the last tight wall-clock bounds are replaced, and helpers fail loudly on an unreadable step and build the deep line once (#926, #944)
- **replay-hook:** reads a large log for ask replays without holding it in memory (TASK-69, #946)
- **process-baseline:** a watched path explained by an optional item (TASK-394, #951)
- **probe-durations:** two rows re-timed on the cloud VM (#960)

## 0.11.1 - 2026-12-23

### Bug Fixes
- **guards:** a command in a `$(…)` or backtick span in the body of a heredoc with an unquoted marker (`<<EOF`) is judged, because bash runs it. Before, every guard on the shared shell reader missed it. A body under a quoted marker (`<<'EOF'`) stays text (TASK-565, #916)
- **fixup-push:** ignores a grafts file. With one, it could force-push over a commit that only the remote had (TASK-563, #913)
- **lossy-pipe-guard:** reads an `if` or `while` condition inside a loop or a `then` body, so a gate tested there no longer blocks the launch behind it, and a piped gate there does. A listed launch word followed by a word that only reads, such as `status`, is not a launch (TASK-564, #914)
- **relay-ruling:** finds an excerpt of text the owner typed into a structured question, marks it as an excerpt, and prints the whole text and the options they ticked beside it. An option label still matches only whole (TASK-566, #918)
- **keys:** "failed twice" names the first attempt's message when the two differ, the wait before the retry is at most half of `SYG_KEYS_TIMEOUT_S`, and a slow failure with no clear cause points at the kernel log (TASK-459, #917)
- **agy sessions:** one session that cannot be read is skipped with a line on stderr, instead of hiding every agy session. In `session-context`, a GENERIC row's own `id` no longer counts as a tool-call id (TASK-459, #917)
- **gate-sandbox:** the refusal about the tun device also names looping and unreachable links (TASK-459, #917)
- **test-tiers:** `report --repo SUBDIR` names paths from the repo's top level, so `SYG_TEST_TIERS_PACKAGE_DIRS` matches there too (TASK-459, #915)

### Improvements
- **split-scout:** `--import-graph` says on stderr when no edge touches a counted file; the exit code is unchanged. Lines are counted in chunks instead of whole files, and the help says what `--min-support`, `--max-commit-files` and `--junk-min-lines` really gate (TASK-459, #915, #917)

### Tests
- **change-class, claude-usage, process-baseline:** rows pin a run past `--timeout`, uppercase vendor hosts under a Turkish locale, and each `--json` outcome (TASK-459, #915)
- **probes:** six more scripts are pinned under a Turkish locale (TASK-459, #917)

## 0.11.0 - 2026-12-23

### Features
- **local-suite-guard:** `held` is a third mode word, for `SYG_LOCAL_SUITE_MODE` and for what `SYG_LOCAL_SUITE_MODE_CMD` prints: full suites are on hold on every route. The refusal says so and names no other route. Single test files and partial shards stay allowed (TASK-562, #908)

### Bug Fixes
- **guards:** the shell reader finds the real end of a `$'…'` string that holds `\'`, and reads `$$` as the process id. Before, a command in a quoted substitution after such a string was missed, and so was a plain command after `$$'a\'` (TASK-556, #909)
- **cwd-drift-guard:** a command of several lines with a `cd` at the start of a line no longer passes unread. The guard judges the git steps up to a later `cd` (TASK-559, #906)
- **driver-retire:** also refuses while a process runs a program inside the clone or names a path inside it in its arguments; before, it looked only at working folders (TASK-308, #911)
- **driver-retire, safe-worktree-clean:** a process scan that fails, runs past 30 seconds or ends early is a refusal or a hold, never "no process" (TASK-308, #911)

### Improvements
- **core rules:** turn things off with a toggle that keeps the config, unless they are certainly gone for good, and name the flip-back. Neighbouring lines are shorter to make room (TASK-452, #907)

### Chores
- **cloud hooks:** this repo's own cloud-gate and cloud-guard are refreshed from their upstream; they are not part of the plugin (#910)

## 0.10.0 - 2026-12-23

### Features
- **pre-push secret scan:** opt-in `SYG_PRE_PUSH_SECRET_SCAN` (user setting; 1 = gitleaks' default rules, an absolute or `~/` path = your own gitleaks config). The global pre-push hook runs gitleaks over the pushed commits and tags, in public and private repos. A hit refuses the push, and so does a scan that cannot run. Needs gitleaks installed (TASK-538, #900; TASK-560, #904)
- **compact-streak:** on a compact start, a session whose last three compactions were each followed by fewer than 10 calls gets one line, once per session, telling it to name /clear at its next boundary. A short run of calls counts only if an automatic compaction ended it, not your own /compact; the streak counts automatic compactions only, so a manual last or second-last compaction gives no line. A new component, on by default and off in headless runs (TASK-550, #901)
- **claude-usage:** when a gate helper (plan reserve, z.ai reserve, week stop) fails or times out, its last good value is reused if it is at most 6 hours old, from the same command and lane, and saved in the same plan week. The note names its age (TASK-555, #902)

### Bug Fixes
- **pre-push:** every check ignores a grafts file, as it ignores replace refs. With one, code commits already on a side branch could reach a pull-request-only branch behind a backlog-only tip (TASK-560, #904)
- **safe-worktree-clean:** holds a tree while a process runs a program from it or has a path inside it in its arguments, even when that process was started from another folder. The new reason code is `live-process`; it names the pid and cannot be approved (TASK-558, #903)
- **guards:** a `#` inside `${…}` or arithmetic is read as text. The merge gate, recursive-rm, broad-walk, env-print, cache-rm-redirect, clock-stamp-bash, temporal-marker and lossy-pipe guards missed a command in a substitution behind `${x:-a #b}` (TASK-553, #897)
- **merge gate:** its ack file is opened with O_NOFOLLOW, and the gate still works if its claim-paragraph library fails to load (TASK-553, #897)
- **live-checkout, repo-declaration and cwd-drift guards:** they judge a command that holds an odd quote (an apostrophe in a comment, or a later line that opens a quote) instead of letting it pass unread (TASK-552, #899)
- **statusline:** values of variables named `*PRIVATE*`, `*COOKIE*` or `*_PWD` never reach the saved line (TASK-547, #898)
- **usage-sweep:** `claude-opus-5-50` is no longer read as `claude-opus-5-5`, and a still-open compaction that can never repay counts as judged (TASK-550, #901)

### Chores
- **statusline:** the vendor lanes live in `lib/statusline_lanes.sh` (TASK-547, #898)

## 0.9.0 - 2026-12-23

### Breaking Changes
- **context-size-reminder:** the default of `SYG_CONTEXT_THRESHOLD` is 300000 instead of 500000, so a session with no setting of its own is reminded earlier. Set it to 500000 to keep the old value (TASK-46, #891)
- **session-log asks, stats:** every current refusal wording counts as a deny. The deny count jumps with this version, so weekly asks counts are not comparable across it (TASK-549, #893)
- **session-log asks:** the hook-block category is gone, because a hook block is not an ask. `stats` counts local hook blocks reported as `hook error: [<hook>]:`, and any other wording as `other` (TASK-537, #890)

### Features
- **usage-sweep:** `--process` shows what drives the weighted bill on Claude models: the four token kinds, context per call, cache starts and rewrites, and whether each compaction repaid its rebuilt cache (TASK-46, #889, #891)
- **usage-audit, context-size-reminder:** the skill states when a compaction pays for itself, and the reminder repeats it (TASK-46, #891)
- **week-burn-window:** works out the burn window for any lane from the caller's own values (`--week`, `--reset`, `--ceiling`, `--rate`, `--margin-min`, optional `--cap`, `--read-at`, `--stale-min`). It prints the cap in force and whether the lane is burning, and with `--times` the start and lift times. `burn_state` in `lib/week_burn.py` is the same calculation for import. With no arguments nothing changes (TASK-539, #887)
- **pr-monitoring:** a tested fast-forward fallback for when GitHub refuses a rebase merge with "This branch can't be rebased". It stops on a merge commit in the PR, a base that moved, a head that isn't the PR's, rules it can't read, and a base rule that requires a pull request (TASK-508, #888)

### Bug Fixes
- **discard, force-push, push-tree and worktree-branch guards:** they judge a command that holds an odd quote (an apostrophe in a comment, or a later open quote); before, they exited silently (TASK-401, #894)
- **discard guard:** the worktree self-heal check reads the block without its comments. A genuine block with an apostrophe in a comment is recognised, and a line hidden between two such comments no longer slips through (TASK-401, #894)
- **pr-monitoring, pre-push guard:** branch rules are read from the repository that origin pushes to, on every page. The fast-forward block also ignores an inherited `SYG_ALLOW_DIRECT_PUSH` (TASK-548, #892)
- **mutation-canary, probe-red-check:** `FAIL <label>` with one space counts as a failing line; a probe that printed that form was reported as inconclusive even when it failed for the right reason. An indented `FAIL:` and `FAILED` still do not count. In `probe-red-check`, a setup line such as `FAIL hook missing` now reads as red too (TASK-554, #895)
- **session-log, driver-busy-hours, api-credit:** a time outside years 1 to 9999 is named as such, `api-credit calibrate --at` included (TASK-537, #890)
- **week-burn-window:** names a missing python3 or lib file, refuses a negative `--week`, and names a refused value by its flag (TASK-537, #890)

### Improvements
- **usage-sweep:** every run skips log files last written before the window; the JSON output counts them in `files_skipped_old` (TASK-46, #889)

### Chores
- **changelog:** the zai-usage recalibration note moved from 0.8.0's Features to its Breaking Changes — recorded here so the section move is visible (#896 low, #975)

## 0.8.0 - 2026-12-23

### Breaking Changes
- **zai-usage:** calibration anchors made before this version give no percentage until `zai-usage --calibrate` is run again, because they don't record their weight table (#881)

### Features
- **statusline:** an unchanged redraw prints the saved line and starts one process instead of about 60. A changed context size, model or usage figure redraws at once; the `*` for uncommitted changes and marks that depend only on the clock can be up to 60 seconds late. New setting `SYG_STATUSLINE_REUSE_MAX_AGE` (seconds, default 60, 0 turns it off) (TASK-546, #880, #885)

### Bug Fixes
- **ask-command-echo-check:** a link shown in bold in a dialog is satisfied by a plain repeat in the closing message, and a link alone on its line may be wrapped in `*` or `_` (TASK-63, #879)
- **credit hook, api-credit, session-log:** a time that is valid ISO but outside the UTC calendar costs only its own record. One such transcript line made the credit hook book nothing for the session, one such ledger row stopped `api-credit balance`, and one such log entry stopped `session-log list` (#884)
- **api-credit:** a ledger entry whose `first_ts` or `last_ts` is not a time is refused with the field named, and good times are stored in UTC (#881). A token count of 1e15 or more is read as 0 instead of being booked (#884)
- **session-log, driver-busy-hours, api-credit:** a `--since`, `--until` or `calibrate --at` outside the calendar gives a usage error instead of a traceback or a generic failure (#884)
- **session-log stats:** a huge token count no longer crashes the text report (#881)
- **price-table:** a file whose first read fails is reported as not checked, and the `--sync` cacheWrite note uses the prompt rate after drift (#881)
- **claude-role:** a role file whose read fails part-way is reported as "read failed part-way", and `--json` prints no partial document when jq fails (#883)
- **agy-plugin-build:** an agent file with CRLF line endings builds instead of being refused as "no frontmatter" (#883)

### Improvements
- **statusline:** a redraw that does change starts 6 processes instead of 27 (TASK-546, #885)

### Chores
- **cloud-gate:** this repo's vendored copy is refreshed from its source: after a fetch that times out it judges its last fetched reading, under the same age limits (#882)

## 0.7.0 - 2026-12-22

### Features
- **session-start:** after a compaction the session's first line says that it just ran, when, and whether it was automatic or manual, and that earlier advice to compact is done. After an automatic one the owner is told by a line in the terminal and by one sentence in the first reply; after a manual one nothing is announced. New PreCompact hook `compact-trigger` and component `compact-notice` (on in `full`, needs `rules`). Hand-made dispatcher wiring needs a PreCompact entry, shown in the README (TASK-545, #877)
- **repo-preset:** the merge methods, the update-branch button, the wiki and the `--strict` check name are settings (`SYG_REPO_PRESET_*`, or a `[syg_repo_preset]` table in the user's `config.toml`). Defaults are unchanged, a project's own `.claude/seyag.toml` cannot set them, and a bad value exits 1 before any call to GitHub (TASK-19, #874)
- **claude-role:** `--size --all` prints the `--size` line of every role in one call (TASK-540, #869)

### Bug Fixes
- **claude-role:** `--json`, `--list` and `--size --all` exit 1 with a message when a helper program fails, instead of printing an empty result and exiting 0. A role file whose read fails part-way is named on stderr and left out of `--json` (#869, #875)
- **claude-role:** `--lint` names the last tag on a bullet and flags a code fence that is never closed, so a role file that passed before can fail (#869)
- **session-stalled:** a session id that holds a bracket finds its transcript (TASK-541, #872)
- **agy-plugin-build:** refuses an agent file with no frontmatter or an unclosed one and an OUT inside the plugin, names an empty `tools: []`, and names a part-built OUT when it fails (#873)
- **mining-coverage:** refuses `--shown` transcripts from a mined session's own `subagents/` folder (#873)
- **pr-state:** reads the review verdict by the merge gate's own rule, so a near miss that it used to accept shows as "last line is not an exact VERDICT…". With an unknown head SHA the verdict shows as not compared instead of STALE, and an UNKNOWN mergeable gets a note that GitHub is still computing it (#876)
- **pr-ci-wait:** an UNKNOWN mergeable is read once more after 3 seconds at startup, so a conflict that shows by then is named. A workflow list with a boolean `total` is refused (#876)

### Improvements
- **claude-role:** `--json` reads every role file in one pass: 16 to 37 s down to under 1 s on a copy of 24 role files (TASK-540, #869)
- **session-stalled:** reads each transcript back from its end, in one python process for all sessions, and prints each stalled line as soon as it is known. One live run went from 11.7 s of CPU to 0.8 s (TASK-541, #871, #872, #875)
- **claude-role:** with a relative role directory, the skipped-file lines of `--board` and `--in-person` start with `./` (#869)
- **pr-ci-wait, pr-open, scope-drift, fixup-push:** clearer help and messages; the automerge notes start with `automerge: ` (#876)

### Tests
- **hook probes:** they run with config loading off, and the hermeticity lint requires it (TASK-22, #870)

## 0.6.0 - 2026-12-22

### Features
- **backlog-md, backlog-lint:** a priority `urgent` above `high`, for a repo that lists it in `backlog/config.yml`. The skill says what each priority means and caps urgent at 5 open tasks per repo, which nothing enforces. `backlog-lint` refuses a deferred task with priority urgent, and its summary now reads "deferred with priority high or urgent:", so anything that matches the old text must follow (TASK-516, #866)

### Bug Fixes
- **zai-usage:** glm-5.4 weighs 0.67 off-peak and 2.0 at peak in the local estimate; it was counted as glm-5.3 (1 and 3). Transcripts are rescanned once and calibration is kept, so run `--calibrate` again if you calibrated while using glm-5.4: the old figure can make usage read up to a third low (TASK-459, #865)
- **price-table:** the cache-write rate of five OpenRouter Gemini ids rises 10 times or more, because the feed no longer publishes one and the prompt rate stands in. `gemma4:26b` follows the feed too. These rates are for display; nothing is billed from them (#865)
- **price-table:** `--audit` names a file it cannot open or finish reading, and invalid `PRICE_TABLE_LOCAL_TAGS`. `--sync` notes a cache-write rate that the feed does not publish and that differs from the prompt rate (#865)
- **api-credit:** `book` onto an entry with a wrong-typed field exits 2, names the field and writes nothing; it used to crash or damage the entry. A bad `first_ts` in another entry no longer stops the ledger from being written (#859)
- **session-log:** a transcript line with wrong-typed ids, model, tool name, content or token counts no longer stops `stats` (#859)
- **claude-role:** `--lint` reads frontmatter as the other verbs do: frontmatter that never closes is one violation at line 1, where folder mode used to pass over it. Text after two tags is reported once, and a near-miss tag such as `(due by YYYY-MM-DD)` gets a note on stderr (TASK-458, #858)
- **claude-role:** `--board`, `--in-person` and `--json` name an unreadable file instead of counting it as one without a marker (#858)
- **claude-role:** `--note "--stamp" extra` hints at `--note`, and "nothing open" and "nothing pending" count as placeholders everywhere (#858)
- **statusline:** the z.ai refresh starts when the cache is more than 120 s old, as `zai-usage` itself judges it; at exactly 120 s it used to start a refresh that did nothing (TASK-458, #863)

### Improvements
- **price-table:** `--audit` makes one regex pass per block, about a quarter less CPU time on a month of one machine's logs (#865)
- **statusline:** up to three fewer forks per render (#863)
- **pr-ci-wait, pr-monitoring, review-response:** the advice on a skipped automerge job allows for a PR that is held because it edits the review workflow (TASK-511, #860)

### Chores
- **review workflow:** a PR that edits this repo's own review workflow gets a green check labelled as skipped and is never merged automatically. With the repo variable `CLAUDE_REVIEW_MAIN_COPY` set to `review` or `merge`, the default branch's copy reviews it (TASK-511, #860)
- **claude-role:** one fence scanner, one filler-word list and one trailing-tag pattern in its Python code (#858)
- **repo:** `node_modules/` is in the tracked `.gitignore` (TASK-33, #867)

### Tests
- **review workflow:** the probe pins which severities block, in both copies of the prompt (TASK-511, #864)
- **changelog:** the format probe fails when the newest release reuses an older version (TASK-40, #867)
- **statusline:** the probe signals only processes it started itself (#863)

## 0.5.0 - 2026-12-22

### Features
- **lossy-pipe-guard:** with `SYG_LOSSY_PIPE_REWRITE=1` (off by default) a block on git, gh, suite or job output swaps the last `tail -N` or `head -N` for `keep-tail N` instead, when no other hook objects and `keep-tail` is on the hook's PATH (TASK-490, #852, #856)
- **keep-tail:** new command: prints what `tail -n N` or `head -n N` would, saves the full stream to a private file, and never closes the pipe early; when the saved output cannot be read back, the message names the saved file (TASK-490, #852, #856)
- **force-push-guard:** a push whose refspec source can expand to nothing is denied, because git reads `:refs/heads/b` as "delete b". `${C:?}`, a literal default and a literal commit id pass (TASK-454, #853, #856)
- **cwd-drift-guard:** a relative `git worktree add` that would land inside the current linked worktree is blocked (TASK-412, #848)

### Bug Fixes
- **cwd-drift-guard:** a command that opens with `cd` to an absolute path passes, and every warned worktree is remembered instead of only the last (TASK-361, #848)
- **run.sh:** a machine without `jq` gets a message saying that no seyag hook runs, instead of silence (TASK-535, #844)
- **queued-message-receipt:** a queue `remove` record with no content no longer drops a real waiting message (TASK-435, #844)
- **session-extract:** list elements that are not objects are skipped (#844)
- **statusline:** the z.ai cache is read before it is refreshed, with one refresh per render (TASK-440, TASK-505, #845)
- **usage-sweep:** a non-finite or oversized token count makes its line unparseable instead of crashing the report, and a bad line counts once per reply (#850)
- **usage-sweep:** a reply with a malformed id or model, or a negative token count, counts as unparseable (#855)
- **api-credit:** a ledger cost too big for a float is skipped, a booking with no price says so on stderr, and booking onto an entry that lacks newer keys works (#855)
- **pr-open:** with `--head` naming a branch that has no local ref, the origin ref is judged, or the check is skipped with a note (#851)
- **fixup-push:** an empty source is refused (#851)
- **scope-drift:** prose such as "`*.sh` files only" is no longer read as a glob (#851)
- **api-credit:** a hand-written `_kinds` key no longer sets the kind split, and `unspecified` means no kind everywhere (#847)
- **claude-role:** archiving notes leaves no run of blank lines, and the clock-stamp check judges the note the write added (#849)
- **session-log:** `grep --app` files a transcript under its first bridge id (#854)

### Improvements
- **session-log:** `--extract-due` checks a transcript's age before reading it, about 90 s down to 25 s on one machine's logs (#854)
- **pr-monitor-reminder:** after `gh pr create` the reminder names `pr-open` and `pr-closeout` (TASK-494, #846)
- **pr-ci-wait:** it names `pr-closeout` once the automerge job has succeeded (#851)
- **council:** the code-review examples show the diff itself being pasted (TASK-496, #846)
- **session-mining:** the skill counts an ask whose answer carries no clock as unmeasured (#854)
- **versioning:** the skill says that any batch without a feature or changed behavior is a patch, and that a project at an unusual number keeps it and follows the scheme from its next bump (#857)

### Chores
- **api-credit:** the balance code moved to `lib/credit_balance.py` (#847)
- **claude-role:** the writer and the shared text helpers moved to `lib/role_write.py` and `lib/role_text.py` (#849)

## 0.4.0 - 2026-12-22

### Features
- **mining-coverage:** `--shown PATH` checks each claimed line range against the text the miners' transcripts show they were given, and prints `UNSEEN` for a range mostly not shown (TASK-482, #839)
- **context-block-gate:** `TaskStop` and a single `claude-role --stamp`, `--need`, `--need-done` or `--size` call pass while the gate is armed or the session is stopped, and do not count as the handoff (TASK-491, #840)
- **api-credit:** `book --kind KIND` lets only grants of that kind pay for the booked request, and shows the rest as `uncovered_by_kind`; the kind `unspecified` is refused (TASK-536, #841, #842)

### Bug Fixes
- **context-block-gate:** a handoff write that another hook refuses, or that fails, no longer counts as the handoff, so the corrected write passes. While stopped, the pick waits briefly for the write's result and is blocked without one (TASK-491, TASK-450, #840)
- **local-suite-guard:** a syntax check (`bash -n`, `-o noexec`) of the suite runner passes, and `bash -euo pipefail` or `bash -O extglob` no longer hides the runner (TASK-492, #840)
- **push-tree-guard:** a push whose command names another tree with `cd` or `git -C` passes; a bare push from a drifted shell still blocks, and so does a command that commits in one tree and pushes another (TASK-493, #840)
- **run.sh:** with `--harness agy`, a tree that has no hook manifest at all denies tool calls instead of allowing them (TASK-533, #838)
- **api-credit:** a trailing date is stripped only from Claude model ids, so a dated id of another provider without its own price row is now unpriced (TASK-441, #841)
- **api-credit:** `calibrate` skips a malformed entry in the booked requests instead of failing on it (#842)

### Improvements
- **api-credit:** `balance` adds the time of the cached figure when a provider sum is stale (TASK-478, #841)
- **delegation:** the spec template asks for the lint check that fits the change, and `adopting.md` asks each project for a table of them (TASK-480, #838)
- **versioning:** the skill says when 1.0 ships, that a new feature or changed behavior moves the minor before and after 1.0, that a major needs the owner's yes, and that a prerelease suffix names the release it leads to. This replaces the rule of one patch bump per merged batch before 1.0 (#249, #843)

## 0.3.367 - 2026-12-22

### Bug Fixes
- **pr-body-ref-gate:** a `--body-file` path held in a variable that the same command sets to a literal path is read instead of refused, and the command's value wins over one the hook's environment holds, which used to be scanned in its place. The file must already exist; the block says what the gate reads and names the form that passes (TASK-487, #837)
- **session-log, session-extract:** mid-turn messages that the harness stored as a list of content blocks are shown; they were missing (TASK-529, #835)
- **price-table:** an error raised by the scan inside a pool worker reaches the caller instead of starting a second scan in-process (TASK-528, #835)
- **agy-plugin-build:** built agents carry tool names agy knows, with the full list where an agent names none, an unknown name stops the build, and the `hooks/hooks.json` agy never loads is left out (TASK-397, #836)

### Chores
- **session-log:** the shared helpers, the stats block and the process-pool runner moved to `session_common.py`, `session_stats.py` and `fork_pool.py` (TASK-528, #835)

## 0.3.366 - 2026-12-21

### Features
- **pr-body-check:** `pr-body-check BODY_FILE` runs the PR body gate's reference and claim check by name, before the `gh` command is composed. A body that passes can still be stopped by `pr-open`'s session-link and private-term scans (TASK-489, #834)
- **claude-role:** `--set status "x"` works like `status="x"`, `--file F` may stand before the verb, and a positional role name prints the `--file` command to run (TASK-483, #833)

### Bug Fixes
- **recursive-rm-guard:** a `mapfile` or `readarray` with a `-C` callback stops the scratch exemption trusting variables set in the same command, since bash runs the callback as code and it can rebind them (TASK-477, #834)
- **pr-body-ref-gate:** the claim block says a cite must be in backticks, and both blocks name the preflight as `pr-body-check` where they printed the hook's absolute path (TASK-489, #834)
- **dispatch-spec-ledger-gate:** each block prints a ledger shape to copy, and a block on an inline prompt says the prompt itself must hold the section or name a spec file (TASK-489, #834)
- **rules:** `core.md` is under the 24,000 bytes at which agy cuts a rule file; six lines are worded shorter and a probe row pins the limit (TASK-397, #834)
- **claude-role:** the soft-target trim never moves the newest stamped Handoff note, and a leading date and time marks a note as stamped however the text goes on (TASK-474, #833)

### Improvements
- **claude-role:** `--size`, the over-cap warning and the hard-cap refusal say how much of the rendered size is fixed text before the role file (TASK-351, #833)

### Chores
- **api-credit:** pricing and provider spend moved to `lib/credit_common.py` and `lib/credit_provider.py`, which the size limit now covers; no behaviour change (TASK-519, #832)

### Tests
- **classifier-ledger:** the probe feeds payloads by here-string, so a hook that closes its input early no longer fails a row at random (TASK-315, #833)

## 0.3.365 - 2026-12-21

### Features
- **price-table:** `PRICE_TABLE_AUDIT_SKIP` leaves project folders (`dir:GLOB`) and model ids (`id:GLOB`) out of `--audit`, whose last line says what was left out (TASK-446, #830)

### Bug Fixes
- **relay-ruling:** a quote from an owner message sent while a turn was running is found when the harness stored that message as a list of content blocks; only the string form was read, so such a quote exited 3. The list form is stamped with its delivery time, since its queue record carries no text (TASK-525, TASK-506, #831)
- **pr-merge-review-check:** the added-comment claim scan reads a PR diff that carries terminal escape bytes, which `gh` refuses by default, so the scan used to find nothing and say nothing. Control and bidi characters in the diff print as `<ESC>` or `<U+XXXX>`; an older `gh` without the flag is retried without it, and a failed fetch still never blocks a merge (TASK-526, #831)
- **usage-sweep:** one-hour cache writes weigh 2x when the log carries the split, and `claude-opus-5-6` and `claude-sonnet-5-6` cache reads weigh 0.05x (TASK-473, #828)
- **scope-drift:** a second backticked path, a bare path followed by prose and a cite list in `## Files in scope` no longer read as drift (TASK-479, #829)
- **claude-role:** `--stamp` reads numbered and `*` list items instead of skipping to a later bullet (TASK-485, #829)
- **pr-open:** a missing parity-row citation is named before the push instead of first in CI (TASK-486, #829)
- **price-table:** rows for `claude-opus-5-6` and `claude-sonnet-5-6`, and OpenRouter rows re-synced; the audit names an unusable installed overrides object and unusable kept rows (TASK-446, #830)

### Improvements
- **price-table:** `--audit` reads transcripts in blocks on up to three processes, with an in-process fallback when the pool fails: 5m10s before, 49s after on one large corpus (TASK-446, #830)

### Chores
- **clock-stamp-bash-guard:** the header records why a stamp inside a backtick span stays unjudged (in the shell it is a command's argument, in literal text a quoted example) while `$(...)` is judged, with a probe row for each; no behaviour change (TASK-527, #831)

## 0.3.364 - 2026-12-21

### Features
- **statusline:** a prepaid-credit figure whose data is older than `SYG_STATUSLINE_CREDIT_STALE_MIN` minutes (default 30, `0` off) gains a gray `as of HH:MM` (weekday word when not today, `MM-DD HH:MM` past six days): a ledger estimate ages by the ledger file's mtime, a stale-served provider sum by its `provider_fetched_at`, a fresh provider sum carries no word (TASK-520, #824)
- **statusline:** a plan or z.ai window, or the fable cap, at 80% or more renders bold with a `!` after the percent, so the signal no longer rests on colour; `SYG_STATUSLINE_CRITICAL_MARK=0` turns it off (TASK-521, #824)
- **statusline:** opt-in `SYG_STATUSLINE_LABEL_COLOR` (six hex digits) colours the default-colour labels (`5h:`, `wk:`, the effort mark, the session cost), and opt-in `SYG_STATUSLINE_VERSION_MIN_COLUMNS` drops the calm CC and SYG version blocks under that many columns while keeping update nudges (TASK-521, #824; the alert hoist stays open, no alert source exists on this line)
- **statusline:** on the plan lane the week figure and its reset come from the usage cache's `weekly_all` entry while that cache is at most `SYG_STATUSLINE_WEEK_CACHE_MAX_AGE` seconds old (default 1800), so a pane idle for hours no longer shows the harness input's old figure; the cache never replaces a figure that is ahead of it in the same week (the weekly percent only rises), and a later reset in the cache (a new week) always wins; `SYG_STATUSLINE_WEEK_SOURCE=stdin` keeps the input's figure (TASK-523, #824; seen live: an idle pane at 49% while busy panes and the cache read 53%)

### Bug Fixes
- **price-table:** `--merge` and `--apply` keep an installed `modelPricing` row the table lacks, naming it on stderr, instead of replacing the whole object; `--prune` drops such rows. `--audit` prints ids only the managed file prices as `installed only:`, apart from `uncovered:`, and exits 0 when there is nothing else (TASK-444, #826)
- **session-log:** `ledger --extract-due` looks for an extract under every corpus root `session-log grep` searches, not only the project's own folder; `stats` names a guard run through the event bundle runner by its banner title instead of the event (TASK-481, TASK-484, #827)
- **session-extract:** `--since` takes the fractional seconds `session-log mark` writes, 1 to 9 digits, padded or cut to milliseconds (TASK-495, #827)
- **review-workflow:** the Claude review job fetches a PR diff that carries terminal escape bytes (`gh pr diff --allow-escape-sequences`) and writes each ESC byte as `<ESC>` before the reviewer reads it; such a PR used to fail its review at the fetch step (#825)

### Tests
- **statusline:** probe rows pin that a session whose env does not match `SYG_CREDIT_WHEN` renders no credit figure, the lane test TASK-522 asked for (no code change); 55 new rows in all (TASK-522, #824)
- **review-workflow:** new `tests/review-workflow-diff-fetch.probe.sh` runs the workflow's own fetch lines against a stub `gh`: escape bytes, a plain diff, and a failing fetch (#825)

## 0.3.363 - 2026-12-21

### Features
- **worktree-backup-prune:** new `bin/worktree-backup-prune` removes `safe-worktree-clean --apply-hold` backup run directories older than `SYG_WORKTREE_BACKUP_KEEP_DAYS` days (default 7; strictly older, judged by the run directory's name, never its mtime). Dry run by default, `--apply` to delete, `--exclude DIR` to protect a run; symlinks and foreign names under the backup root are never touched. `safe-worktree-clean` calls it once after a successful `--apply-hold` or `--apply-eligible`, excluding the run it just wrote, unless `SYG_WORKTREE_BACKUP_PRUNE=0`; a prune failure only warns. A multi-repo sweep prunes once from its parent; the automatic call passes the backup root explicitly, raises a zero-day window to 1 and prints only `pruned:` lines. Both knobs are project-refused. (#823, TASK-524)

## 0.3.362 - 2026-12-21

### Features
- **repo-declaration-guard:** new opt-in guard (component `repo-declaration`, off under every profile until `SYG_ENABLE` names it) that blocks `git commit` and `git push` whose repository is not on the session's declared list, `SYG_DECLARED_REPOS` (colon-separated absolute paths inside the repos; a repo is identified by its git common dir, so linked worktrees count as their repo). Unset, or no usable entry, means inert; `push -n`/`--dry-run` and `commit --dry-run` pass; a target the walker cannot resolve fails open; `SYG_ALLOW_UNDECLARED_REPO=1` bypasses it for one owner-approved action. It reuses live-checkout-guard's command walker (a declared-repos mode in `lib/live_checkout.py`, the fd-3 judge runner moved to `lib/live_judge.py`) (#822)

## 0.3.361 - 2026-12-21

### Features
- **api-credit:** `balance`, `statusline` and `balance --month` take today's (current UTC day) spend from the Admin hourly usage report (`GET /v1/organizations/usage_report/messages`, `bucket_width=1h`, `group_by[]=model`) when an Admin key source is set and a live grant exists; the report returns tokens, priced locally per model through the sibling price-table (the hook's `rates_for`/`request_cost` machinery), while closed UTC days stay on `cost_report`. New `--json` fields `today_spend_usd`/`today_source` and the `today_unpriced_models` list; the basis line names today's source. Any fetch failure falls open to today's ledger figure, cached with the same TTL discipline in a second cache file (`api-credit-live-usage.json`) so the two fetch families cannot evict each other; unpriced models record their tokens, add no cost and are listed. No new knob: the fail-open fallback is the escape hatch and the flip-back is reverting the PR; the statusline litter sweep covers the new cache file (TASK-518, #819)

### Bug Fixes
- **api-credit:** `settled_days` takes a cent-level tolerance (the `pre_anchor_material` rounds-to-a-cent rule): a day counts as unsettled, or provider-billed-unrecorded, only when the ledger-vs-provider difference rounds to at least one cent, so ordinary rounding noise stops marking nearly every provider balance as est/unsettled — folded low from task-459 L162.1 (TASK-518, #819)

### Chores
- **homes:** the `bin/api-credit` size ceiling rises once from 2400 to 2700 lines to fit the hourly usage-report path; the sibling-module split is filed as TASK-519 (TASK-518, #819)

### Tests
- **api-credit:** probe phases U1–U5 and U7–U10 pin the usage-report family through the loopback mock — today-from-usage with closed days on cost_report, fetch-failure fallback (HTTP error, bad shape, repeated next_page) with its cache TTL, unpriced models, and the settled_days cent tolerance; U4b pins the sub-cent ledger win, U5 the anchor on an earlier day, U7 the month's today portion, U8a and U8b paging and the page limit, U9 the long-card price, and U10 that today's source leaves `estimate` alone; the month-window phases' hit counts and no-month-fetch check account for the usage fetch, and the phase_62/65 grep now names the `cost_report?` endpoint (the bare `starting_at=` form collided with the usage request's own window on the first of the month) (TASK-518, #819)

## 0.3.360 - 2026-12-21

### Features
- **clock-stamp-bash-guard:** new opt-in PreToolUse hook (component `clock-stamp`, same toggle as clock-stamp-guard) that judges the clock stamps a Bash call writes. Armed by `SYG_CLOCK_STAMP_COMMANDS_FILE` (one regex per line; an optional `redirect-paths` line also judges writes to globs in the clock-stamp paths file); missing or empty file = off. In a judged call every real stamp, line-leading or mid-line, is checked by the new near-future-today rule (a stamp dated today, over 60 s and at most `SYG_CLOCK_STAMP_NEAR_SECS` ahead, default 10800); x-placeholder stamps block anywhere. TASK-445 (#820)
- **clock-stamp-guard:** setting `SYG_CLOCK_STAMP_NEAR_SECS` also applies near-future-today to mid-line stamps in Edit|Write; unset, behaviour is unchanged. A bare time with no date stays unjudged everywhere, recorded as a decision. (#820)

### Chores
- **ci:** the PR-review workflow follows the guard template and stages the base branch's homes file (TASK-504 part 3, TASK-988). (#818)
- **ci:** bump `anthropics/claude-code-action` from 1.0.296 to 1.0.298. (#821)

## 0.3.358 - 2026-12-20

### Improvements
- **core rules:** the permission-gate rule now has a session offer "Run it for me" beside "I'll run it" in its own ask tool, with the exact one-line command, for a gated step (force-push, ruleset change, merge); the owner's pick there is their explicit request for it, a relay or peer message never is, and a block that still fires is final (the ready command is the fallback, never a reroute). Per the owner's ask-tool answer of 12-20 20:19. "Never reword the action to pass the check" and "ready command or deferring is the last resort" stay; `core.md` is smaller than before, paid for by tighter wording in the availability-error bullet (checkpoint, escalate, "on a gate" dropped) and in "Blocked is not delegated"; a policy denial is "never retried" (TASK-514, #817)

## 0.3.357 - 2026-12-20

### Features
- **dispatch-spec-ledger-gate:** new opt-in check behind `SYG_DISPATCH_EXISTING_HOME=1` (default `0`): a dispatched spec's `## Premise ledger` must carry a `- Existing home?` row (case-insensitive; `n/a: <reason>` is fine but must cite, as every ledger row does), so a unit searches for an existing home of the job, and reads the repo's homes file when it has one, before adding a new copy. It is off by default because 42 of the 48 recent specs with a ledger (measured 2026-12-20) predate the row; a project or machine turns it on when its specs carry it (TASK-504 part 2, #816)

### Tests
- **dispatch-spec-ledger-gate:** cases 21a to 21f pin the new check (missing row blocks, row present passes, lower-case n/a form passes, an uncited row still hits the old cite check first, off by default, spec-file form); cases 22a to 22e pin section scoping (a row after the next heading blocks), nested rows, the strict toggle (`0` and `true` stay off) and case-insensitivity; case 17's template fixtures now carry all six of the template's placeholder rows.

## 0.3.356 - 2026-12-20

### Features
- **homes-check:** new bin tool `homes-check [--repo DIR] [--rev REV] [--homes FILE | --homes-ref REV[:PATH]] [--report] [--json-only]` checks a git tree against `.github/homes.toml` (`schema = 1`): `home` rows fail a copy of a job outside its home file or its listed allowed paths, `count` rows fail a count over `max` (and notice when it can be lowered), `size` rows fail a file over its limit unless it is listed with a ceiling; a missing path is a FAIL and a bad regex is a homes-file error (exit 2), never a pass. `--rev` and `--homes-ref` replay a past commit by the rows of another commit without a checkout. Off with `SYG_HOMES_CHECK=0`. The repo's own `.github/homes.toml` seeds the six files over 1500 lines and two counts (the 4 MB transcript-tail number in twelve places, the session-log directory in eleven); a new `homes-check` CI job runs it and the `probes` aggregate requires it (a repository variable `SYG_HOMES_CHECK=0` skips the job) (TASK-504, #815)

### Tests
- **homes-check:** `tests/homes-check.probe.sh` (39 rows): clean tree, each row kind's pass and fail, missing paths, config errors (unknown keys, schema 2, bad TOML, bad regex), an unreadable explicit homes source, `--rev` replay of an introducing commit against its parent, `--homes-ref`, `--report`, the toggle, scope excludes and a pattern never run through a shell (TASK-504, #815)

## 0.3.355 - 2026-12-20

### Bug Fixes
- **reviewer agent:** the description no longer calls the agent read-only while its tools include Bash, Write and Edit (it says it changes nothing but its one findings file, the shell limit by instruction); the injection rule now names the brief and the checklist it points to as the only instructions; new limits: no network access, no worktrees or directory changes out of the named repository, and a scratch-folder fallback when the brief names none; findings files carry a `PRIVATE: working material, not for publication` first line; the tracker search says "no tracker named" when the brief names none; the checklist-read step is one sentence; the architecture checklist glosses "size line", "the map" and "homes file". The 0.3.353 entry below is corrected to say the agent reads committed refs and hands back the findings path, the top findings and the owner's decisions (TASK-503, #814)

### Tests
- **reviewer agent:** `tests/reviewer-agent.probe.sh` pins the agent's frontmatter (name, tools, no `model:`), the absence of "Read-only" in its description, the new limit and private-marker text, and the three starter checklists (TASK-503, #814)

## 0.3.354 - 2026-12-20

### Bug Fixes
- **unchecked-admission-gate:** a blocker word inside the admission's own object no longer excuses it ("I haven't checked whether the job is blocked" now blocks); a blocker counts only before the admission or after the object, which ends at a comma, semicolon, dash, bracket or a joining word. A condition word governs an admission only when no `and`, `but`, `so`, `then` or punctuation sits between them ("Tests pass when run locally and I haven't checked CI" now blocks). More verbs count (test, look at, inspect, reproduce; run and try stay out, since "I haven't run the release resync" reports an action not taken), single-quoted spans get the same length guard as double-quoted ones, and the banner names what a retry does per mode (Stop: "The next stop passes; check before you stop again."; PreToolUse: "An identical retry passes; a reworded admission is judged again."). The `core.md` sentence loses its hook-name parenthetical (TASK-501, #813)

### Chores
- **parity matrix:** row SYG-11 lists the unchecked-admission gate (#813)

## 0.3.353 - 2026-12-20

### Features
- **reviewer agent:** new `seyag:reviewer` agent for fresh-context code review: it reads committed refs against a named checklist, cites `file:line` for every finding, writes its findings to one file (changing nothing else, the shell limit by instruction) and hands back the path, the top findings and the owner's decisions, with no `model:` pin so the caller picks the tier. Three starter checklists ship in `reviewer-checklists/` (architecture, security, correctness), kept outside `agents/` so they are not mistaken for agents (TASK-503, #812)

## 0.3.352 - 2026-12-20

### Features
- **review:** both pull-request review prompts (the Anthropic reviewer and the z.ai fallback) gain two bullets: "Placement and reuse" (say where each new function, module, table, queue, timer or setting was put and name the existing helper that does a nearby job, reading `.github/homes.toml` where a repo has one) and "Loosened limits" (a raised ceiling, a new `allowed` entry or an unpinned twin is quoted and judged). The delegation spec template's premise ledger gains `Existing home?` and `Open tasks on these files?` rows (TASK-502, #811)

## 0.3.351 - 2026-12-20

### Features
- **unchecked-admission-gate:** new Stop and PreToolUse gate, on by default (`SYG_DISABLE=unchecked-admission` turns it off; off in headless runs): a first-person admission of not having checked something ("I haven't checked X", "Not verified: X", "I'm not sure whether X") in a closing message, an ask (question and every option), a `SendMessage` or a `PushNotification` blocks once, so the agent checks and rewrites with the result. A named blocker in the same sentence (no access, needs the owner's yes, a job still running, a cost needing approval) passes, "it would take a while" does not; quoted, code, blockquoted, third-person and conditional mentions pass. PreToolUse firing on `SendMessage` has not been observed at runtime. The core rule's speculation bullet gains one sentence (TASK-501, #810)

## 0.3.350 - 2026-12-20

### Chores
- **coupling-lint:** the machine-coupling probe now also flags a session-id shape in tracked text (a Claude session token, or a v4-shaped UUID outside the fixture shapes) and covers more machine-only names; references that stay are licensed per file, and the rest are scrubbed to generic wording (TASK-37, #809)
- **ci:** follow-ups to the review workflow's reviewer setup, with a guard probe for it (#807)

### Tests
- **probes:** probe calls that run python isolated now also pass -B, so an import cannot write bytecode under the plugin tree and fail the isolation probe (TASK-499, #809)

## 0.3.349 - 2026-12-20

### Bug Fixes
- **shell-state walker:** guards no longer trust a variable's old value after bash rewrote it without naming it: `getopts` (`OPTARG`, `OPTIND`), `alias` (`BASH_ALIASES`), `unalias`, `hash -p`/`-r`/`-d` (`BASH_CMDS`) and `select` (loop variable, `REPLY`); names bash sets itself (`$_`, `BASH_REMATCH`, `BASH_COMMAND` and the like) are always unresolved (TASK-430, #808)

## 0.3.348 - 2026-12-20

### Features
- **pipe-status-guard:** new PreToolUse guard on Bash, on by default (`SYG_DISABLE=pipe-status` turns it off): with `pipefail` off, blocks a `$?` read in the statement right after a pipeline ending in a filter, where the value is the filter's status and not the upstream command's (TASK-387, #806)

### Tests
- **probes:** refresh `tests/probe-durations.tsv` from a `-j 0` cloud run (TASK-449, #805)

## 0.3.347 - 2026-12-20

### Improvements
- **api-credit:** a held fetch lock or a failed fetch now serves the newest good provider sum cached for the same UTC day instead of dropping to the ledger estimate, marked `provider_stale`/`provider_fetched_at` (`month_stale`/`month_fetched_at` for `--month`); figures and text are computed as for a fresh sum (TASK-448) (#804)

## 0.3.346 - 2026-12-20

### Bug Fixes
- **promise-ledger-check, lesson-claim-check:** one shared tracker-filing detector. A filing command that is only quoted or in a heredoc body (`grep "backlog task create"`, a commit message) no longer credits promise-ledger-check; lesson-claim-check now credits real filings it missed (`pnpm -s backlog …`, commands holding `#` or a backslash), and, more loosely than before, unquoted mentions such as `echo backlog task create` (TASK-97) (#803)

## 0.3.345 - 2026-12-20

### Bug Fixes
- **recursive-rm-guard:** a variable name glued to its option letter (`wait -pD`, `read -aD`, `read -raD`) no longer keeps its earlier binding; a separate value of a non-name option (`read -p D X`, `mapfile -n D arr`) is no longer read as a written name, so those commands keep the scratch exemption (TASK-433) (#802)

## 0.3.344 - 2026-12-20

### Bug Fixes
- **pr-parity-gate:** `-H`/`--head` naming the checkout's current branch (including `owner:branch` and all flag forms) is now checked like a bare `gh pr create` instead of being skipped silently; `-H`/`--head` naming another branch (or on a detached `HEAD`) in a repo with `docs/harness-parity.md` now skips with a note, while `-R`/`--repo` and repos without the matrix stay silent (TASK-447) (#801)

## 0.3.343 - 2026-12-19

### Bug Fixes
- **api-credit:** a settle-window day whose provider figure ran above the ledger no longer settles silently: those days are now counted (new `--json` field `provider_unrecorded_days`), they mark `remaining_usd` an estimate, and the balance basis line appends "; provider spend without ledger rows on N day(s)" — provider-billed spend the ledger never recorded was previously absorbed by the settle window's max(provider, ledger), and the balance could show exact (#775)
- **ci:** harden review step environment (#800)

## 0.3.342 - 2026-12-19

### Bug Fixes
- **broad-walk-guard:** a `SYG_BROAD_WALK_MOUNT_DIR` that is set but watches nothing (relative, or resolving to the filesystem root) is now reported in one SessionStart line instead of failing open silently; what the guard blocks is unchanged (TASK-468) (#799)

## 0.3.341 - 2026-12-19

### Bug Fixes
- **queued-message-receipt:** a cross-session message that was already a turn's prompt is no longer listed again on the next prompt (its delivery record lands after the hook fires; compaction was not the cause), and a listed cross-session message previews as `from <sender>: <first body line>` instead of the wrapper tag; human-typed messages are unchanged (TASK-467) (#798)

## 0.3.340 - 2026-12-19

### Improvements
- **statusline:** the prepaid-credit segment no longer renders outside the API-key lane, so a status line shows only the credit its own session can spend; the API-key lane keeps its label and balance, and `SYG_CREDIT_DUST_FLOOR_USD` is removed with the segment (TASK-400) (#797)

## 0.3.339 - 2026-12-19

### Bug Fixes
- **usage-sweep:** the cache-read weight is per model, not 0.1x for all: 0.025x on fable-5-1/5-2 and mythos-5-1/5-2, 0.05x on opus-5-5 and sonnet-5-5, 0.1x elsewhere, matched by model-ID prefix (TASK-472) (#796)

## 0.3.338 - 2026-12-19

### Bug Fixes
- **claude-role:** a write with no `--file` and no session (no `CLAUDE_PID`) from a folder that resolves to `$HOME` is refused with exit 1, naming the file it would have picked and the `--file` form; the basename of `$HOME` is the user name, so it could match an unrelated role file of that name; applies to every write verb, `--due` and `--deck` included (TASK-469) (#795)

## 0.3.337 - 2026-12-19

### Bug Fixes
- **git-hooks:** direct-push guard review lows from #793 — a push that creates a branch is never ledger-exempt (its commit range was cut from local remote-tracking refs, which a session can move to hide earlier commits; it now goes to the rules lookup, which blocks only where a pull_request rule applies), so the exemption always works from the advertised remote tip; the `SYG_DIRECT_PUSH_EXEMPT_PATHS` description says so; the alias note also names other URL shapes; the two config probe rows gain positive controls (a user `config.toml` host setting is read; the project file's refusal is seen) and a new row pins the hidden-range case (TASK-292) (#794)

## 0.3.336 - 2026-12-19

### Bug Fixes
- **git-hooks:** direct-push guard review lows from #792 — a new branch no longer reads its ledger policy from the local remote-tracking ref (a session can move it, or a deleted branch can leave one behind), so it takes the synthetic policy; a remote URL that names github but does not parse (an SSH host alias such as `github.com-work`) now prints a one-line "not checked" note instead of passing silently; probe rows pin that a user `config.toml` cannot set `SYG_ALLOW_DIRECT_PUSH`, that a project `.claude/seyag.toml` cannot switch the guard off, the moved-tracking-ref case and the alias note (TASK-292) (#793)

## 0.3.335 - 2026-12-19

### Features
- **git-hooks:** the pre-push refuses a push to a branch whose GitHub rules require a pull request (`gh api repos/O/R/rules/branches/B`, any `pull_request` rule), because an admin account's bypass lets such a push land silently. It judges what git sends, so wrapper scripts, aliases and variable refspecs are seen. Exempt: deletes, tags, non-`refs/heads/` refs, `SYG_DIRECT_PUSH_SKIP` branches (default `cloud-test/*`), non-github.com remotes, and a ledger-only range that fast-forwards the remote tip (a force-push rewind or rewrite is never exempt; every commit passes `change-class ledger` under the policy at the tip the server advertised, the remote-tracking ref for a new branch, which must list `pull_request` in `bypass_rules`; with no table there, `SYG_DIRECT_PUSH_EXEMPT_PATHS`, default `backlog/**`; a merge or root commit is never exempt). Bypass `SYG_ALLOW_DIRECT_PUSH=1` in the push's environment (env only, owner's word). Rules unreadable on the default branch blocks, elsewhere passes with a note; an expired cache entry is used when a refresh fails. Toggle `SYG_DIRECT_PUSH=0`; `seyag-git-hooks status` says whether the guard is in force. Known bounds: `--no-verify` skips every pre-push check, `git push --dry-run` is judged too, husky repos (repo-local `core.hooksPath`) are not covered (TASK-292) (#792)

## 0.3.334 - 2026-12-18

### Chores
- **shellcheck:** pin the gate's uvx fallback and CI's shellcheck job to shellcheck-py==0.12.0.1 (shellcheck 0.12.0) and run the same shellcheck-gate on both sides; main is clean under the pinned version (TASK-455) (#791)

## 0.3.333 - 2026-12-18

### Breaking Changes
- **broad-walk-guard:** the mount walk reads its target from `SYG_BROAD_WALK_MOUNT_DIR` (user knob, env-only path setting) instead of a built-in mount name; unset, no mount is watched (walks of /, /home and the home folder still block). The built-in name and its coupling-allowlist entries leave the tree; the README describes the knob generically. Migration: a mount that was watched by default now needs the env var exported to stay watched (config files are refused for envonly rows), e.g. `export SYG_BROAD_WALK_MOUNT_DIR=/path/to/mount` (TASK-456) (#790)

## 0.3.332 - 2026-12-18

### Improvements
- **claude-usage:** readings.jsonl self-cleans at a 35-day rolling window — `CLAUDE_USAGE_READINGS_RETENTION_DAYS` (user knob, default 35) prunes rows older than the window after each append, with a 200-line floor so an aggressive window still leaves the meter's recent history intact; a larger value widens or disables the window (removal is not offered). The meter's seven consumers all read month-scale, so nothing anyone reads is lost; at the observed ~33 lines/day the file settles near ~1200 lines / ~200K instead of growing unbounded. A prune preserves the file's mode (`chmod --reference` before each replacing mv), an awk failure rewrites nothing, retention days parse in decimal, and tests pin the clock via `CLAUDE_USAGE_NOW_EPOCH` (env only) so retention boundaries are deterministic (TASK-465) (#789)

## 0.3.331 - 2026-12-18

### Improvements
- **env-print-guard:** the read-assignment matcher becomes a deterministic token scanner — one viable treatment per flag token, linear iteration-count backtrack, no quantified alternation for static analysis to flag as ReDoS-prone (CodeQL rounds 1-2 on the line); semantics differential-pinned against the previous regex over 40 corner cases, a 300k-case fuzz and a 20-case end-to-end comparison, zero disagreements (TASK-438 PR 6) (#787)
- **event-bundle:** migrate the cohort-3 part B five — upstream-submission-guard, lossy-pipe-guard and env-print-guard to bundle check modules (the external `gh`/`git`/`grep -P` forks keep their exact argv; env-print's batch surface stays byte-stable), pr-monitor-reminder standalone, and pr-body-ref-gate with its raw shell prefilters kept bash-side (review round 1 mirrored them into check() as bundle-mode cheap exits, relayed --check by verdict code instead of exec, and gave lossy-pipe-guard the same ported pre-filter) and the pre-port bash judgment body retained verbatim as the degraded no-python3-or-broken-interpreter path (`--check` included); single-hook dispatch reads the runner flag from events.json only, and hooks.json — the manifest Claude Code itself reads — carries no runner key at all (hook-wiring strips and pins that); folds the #786 review lows (a judge's nonzero SystemExit drops its buffered partial verdict in discard-guard, force-push-guard, push-tree-guard, worktree-branch-guard and handback-live-task-gate; the python-heredoc interpreter marker is searched per line with re.ASCII, so a line-end `python3` never pairs with the next line's `-c`; a lone surrogate in a transcript line substitutes U+FFFD instead of silently dropping the ask-pretext reminder; `re.split` takes `maxsplit=` by keyword in ask-pretext-guard) and adds their rows — five judge SystemExit rows, the heredoc per-line row, the lone-surrogate emit row, and the bundle equivalence + block verdict rows for pr-body-ref-gate (TASK-438 PR 6) (#786, #787)
- **readme-disc:** disclosure-unit round-2 review fixes, wording and structure only (#788)

## 0.3.330 - 2026-12-18

### Features
- **mcp-server:** new skill: a language-neutral MCP server development standard grounded in the 2026-07-28 spec revision, probed live at write time — tool design and naming, schemas, the two error channels, stdio and streamable HTTP transports, hosted-server authorization, logging, timeouts, cancellation, pagination, versioning, testing; TypeScript/Python reference notes split spec-required (cited) from recommended practice (TASK-462) (#783)

### Bug Fixes
- **mcp-server:** review round 2 — the stateful-handle bullet moves to non-normative design guidance per the spec page's own note; versioning and testing-section cites added; `listChanged` stated as the server's choice; 405 scoped to modern-only servers; per-transport cancellation test row (TASK-462 follow-up) (#784)

### Improvements
- **claude-role:** the built-in preamble states the handoff discipline — a Handoff holds what a fresh session needs to resume; progress detail goes to the task's notes, standing rulings to a reference file; a full rewrite only at a boundary. Install note: existing role files pick the bullet up at their next `--set` render (claude-role loads its preamble per invocation, no restart); set the role soft-size target before installing, so a near-cap role file trims the same day the discipline text lands instead of a rewrite later (TASK-924) (#782)
- **event-bundle:** migrate cohort-2 batch 1 — session-url-gate, worktree-branch-guard, temporal-marker-guard and ask-pretext-guard to bundle check modules; fd-3 early-error leak closed in the five judge helpers; one sys.path loader replaces the per-module import dance; absolute rc-2 block-verdict rows per migrated hook; folds the #779 lows (TASK-438 PR 3) (#781)
- **event-bundle:** migrate the last four cohort-2 hooks — quoted-cmdsub-guard, pr-merge-review-check (keeps its 60 s member timeout and block-on-failure), local-suite-guard and backlog-priority-guard — to bundle check modules; cohort 2 complete (TASK-438 AC#1); folds the #781 lows (member-state entry resets in session-url-gate and temporal-marker-guard, judge temp files unlinked at fd-3 setup so a SIGKILL leaves no path, per-check ERE cache in worktree-branch-guard, IFS-parity edge-tab strip in ask-pretext-guard) and both its test gaps (stateful-reset row, fd-3 row extended to all six helpers) (TASK-438 PR 4) (#785)

## 0.3.329 - 2026-12-17

### Features
- **ci:** keep seyag's hardened review workflow and add the TASK-900 lane machinery on top: a harness-parity matrix with a parity-drift PR gate (#776)

### Bug Fixes
- **hooks:** lone-surrogate normalization in hook I/O and DEL parity in cwd-drift's silent-continuation paths (#777)
- **coupling:** license the ported broad-walk coupling in the allowlist and regen config docs (#779)

### Improvements
- **eval:** add a Sample section (sample built for the decision and shown to contain the work it decides; reused samples re-justified or replaced; distinct items before repeats, results counted by item as well as run; equal tries per arm including the baseline; pre-stated clear/too-close gaps; the detection floor — zero failures in n independent tries still allows a true rate near 3/n; run-void rules) and tighten the decision rule (machine checks before judges; rates compared between arms with no single-strike unless a stated single-failure disqualification covers every arm alike; every named outcome reachable, dry-run against plausible truths before the freeze; the bar matched to the next step — a screen may pass not-clearly-worse, adoption carries the strict bar); the freeze is now a commit before the first run of any scored arm, with a fresh-context design review before it; replay-only evidence caps at candidate; an 18-field copyable design template ships for tool checking (TASK-461) (#780)

### Chores
- **pr-ci-wait:** pin the stuck-check call counts, reword a hint and rewrap docstrings (#653 review lows) (#778)

## 0.3.328 - 2026-12-16

### Features
- **api-credit:** `book --session book:NAME` records API spend that has no Claude Code transcript (a classifier, a script on the same credit): stdin carries the model and a Messages API usage object (optional id, request_id, ts); it is priced as a transcript request is (long-context cards and 1h cache writes included) and added under the ledger lock to the `book:NAME` entry for its UTC day with source `book`, which the transcript hook never replaces; a request_id (else the message id) already in the ledger is not counted again, and a request with no tokens is not booked; booked entries keep per-request `book_requests` so `calibrate --at` can split them (#774)

## 0.3.327 - 2026-12-16

### Bug Fixes
- **context-block-gate:** a stopped session whose Bash command chains more after `$SYG_PICK_CMD clear` is still blocked, but the gate now runs `$SYG_PICK_CMD clear` once itself (from the session's cwd), so a session that keeps chaining the pick is no longer left stopped with none recorded; its block reports that run's exit status and still asks for the exact form, and the armed, stopped and reminder texts say to run the pick exactly, with nothing chained. The exact form now passes with leading whitespace too (#773)

## 0.3.326 - 2026-12-15

### Features
- **context-block-gate:** arms on PreToolUse from the transcript tail with output tokens counted, polling briefly for the current call's row when the stale total sits near the threshold (no poll for subagent calls; a timed-out poll leaves a note that skips the next poll); opt-in stop state `SYG_CONTEXT_BLOCK_STOP=1` keeps a session stopped after its handoff write, letting only readers, handoff writes and `$SYG_PICK_CMD clear` through (SYG-11) (#771)
- **worktree-branch-guard:** judges `git worktree add` under `SYG_WORKTREE_ROOTS` too; opt-in `SYG_WORKTREE_STEER=1` denies an add outside the main checkout's `.claude/worktrees/` and prints the corrected command (TASK-419) (#769)

### Chores
- **docs:** README's context-block rows describe the PreToolUse arm and the opt-in stop state (#772)
- **backlog:** TASK-419 and TASK-399 Done; TASK-448 and TASK-449 filed; TASK-97, TASK-404 and TASK-407 back to To Do

### Tests
- **probe-durations:** refreshed from a serial cloud run; two carried #735 security-sweep probe lows folded (TASK-414) (#770)

## 0.3.325 - 2026-12-14

### Features
- **lossy-pipe-guard:** rule 5 `gate`: a gate command (`SYG_LOSSY_PIPE_GATE_CMDS`) piped into a filter whose status feeds `&&`/`||`/a condition blocks unless `pipefail` is set first; `SYG_LOSSY_PIPE_GATES=0` turns it off (TASK-436) (#761)
- **lossy-pipe-guard:** sub-check `gate-discard` blocks a gate whose verdict a `;`/newline drops before a test-suite or job launch (`mem-gate; pytest`); honoured: `&&` into the launch, `|| exit`/`|| { ...; exit; }`, a `$?`/PIPESTATUS capture or test, `set -e` (plus pipefail when piped) for a whole-list gate; knobs `SYG_LOSSY_PIPE_GATE_DISCARDS` (default on) and `SYG_LOSSY_PIPE_GATE_LAUNCH_CMDS`; folds #761 lows (TASK-439) (#764)
- **pr-monitoring:** new `bin/pr-state` single-call PR diagnostic (metadata, a loud CONFLICTING callout, head-SHA workflow and check runs, `VERDICT: PASS|BLOCK <sha>` with stale-SHA and earlier-BLOCK detection, formal reviews); `pr-ci-wait` checks `mergeable` at startup; folds #728 lows (TASK-114) (#736)
- **run.sh:** event bundle mode: `run.sh --event` runs an event's python hooks in one shared bundle (`SYG_EVENT_BUNDLE`, default on) that streams one JSONL verdict per member, so a crash fails only unfinished members; per-member SIGALRM deadline race closed; `SYG_HOOK_TIMEOUT_SECONDS` exported only under a timeout binary (TASK-344) (#685)
- **session-start:** new `context-budget` component (full profile) appends context-audit weigh's OVER BUDGET line when `CONTEXT_AUDIT_BUDGET` is set and exceeded (TASK-70) (#754)
- **price-table:** local model families (gemma4:26b, qwen4:35b-a3b) priced at the hosted list-price equivalent via the user/host knob `PRICE_TABLE_LOCAL_TAGS` (exact keys); `--audit` hints, `--sync` checks families; Gemini 4 OpenRouter and direct rows (TASK-407) (#765)
- **claude-role:** every `--set` write (`--note`, `--next`, `--need`, `--handoff FILE`) is judged by clock-stamp-guard's checker under its paths file, and a write that adds a future or x-placeholder stamp is refused with nothing written (TASK-45) (#767)

### Bug Fixes
- **statusline:** cache writes clean `*.tmp.*` temp files on TERM/INT/HUP across the credit, OpenRouter and OAuth fetches (TASK-393); the background cache fetch's `mv` runs as a waited child and zai-usage pins `os.replace` (#733, #752)
- **promise-ledger-check:** stderr/dup redirects (`2>/dev/null`, `2>&1`) are no longer credited as ledger writes (TASK-97) (#729)
- **claude-usage:** the vendor host folds in the C locale, so an uppercase base URL keeps its lane under tr_TR; cache mtime read before the parse (#739)
- **probe-red-check:** options accepted anywhere before `--`; positional-count errors name reasons; TERM/INT/HUP kill the setsid group at once; a `--both` worktree-add failure reads INCONCLUSIVE instead of aborting; unborn HEAD falls back; probes run with stdin `</dev/null` (TASK-143) (#741)
- **run.sh + session-start:** per-hook events.json `timeout` capped at 600, an all-zero long `SYG_EVENT_HOOK_TIMEOUT` drops to 45, jq parse errors surface, security-off record vars cleared before the first config load, and the security-off notice names only knobs whose project value changed (kept-tree batch 2) (#742)
- **mutation-canary:** restore ignores INT/TERM/HUP in restore-path child commands while the parent defers them and exits with the signal's code; test seam `SYG_MUTATION_CANARY_RESTORE_SEAM_CMD`; `RESTORE_RC=3` with `KEEP_ON_EXIT=1` (TASK-137); a tracked literal-mode `.mutation-canary.tmp` is removed on signal (#744, #757)
- **recursive-rm-guard + private-term-guard:** the scratch exemption no longer trusts bash-owned or builtin-written variables, `let`/`wait` count as mutators; private-term-guard scrubs `pushd` like `cd` (#740)
- **discard-guard:** deny reasons name their cause with a route line; skip-worktree/assume-unchanged files on disk deny the step-0 heal and path-scoped checkout/restore, checked at the toplevel; anything appended after the step-0 block asks (TASK-395) (#743)
- **guards (carried lows):** pr-parity-gate skips a `GH_REPO=` prefix; local-suite-guard fails closed when `SYG_LOCAL_SUITE_MODE_CMD` is set without `timeout`; python-heredoc-edit-guard refuses the bare-name scratch exemption on non-ASCII, `\u` or namespace/eval calls; pre-push notes a non-regular backlog/config.yml; queued-message-receipt handles a content-less `remove`; section-write-guard normalizes CRLF (#746)
- **bin:** lines-check, pr-closeout and pr-open resolve SCRIPT_DIR/BIN_DIR/PLUGIN_ROOT through `readlink -f`/`pwd -P`; pr-open restores SIG_IGN after the timer disarm (TASK-31) (#747)
- **session-log:** grep skips and warns on unreadable files, expands `~` in its corpus/history knobs, dedups history within 2 s for user role under `--role all`, streams in 256 KB chunks (TASK-96) (#749)
- **fixup-push:** fails closed on criss-cross or incomparable rewritten-base fork points on the `--onto-base` and squash paths (#750)
- **replay-hook:** `--since`/`--max-calls`/`--progress` accept only `0` or 1-9 digit integers without a leading zero (#751)
- **scratch-dir + relay-ruling:** scratch-dir matches the session id from `SYG_SESSION_ID`; relay-ruling falls back to flat agy transcripts with a label (#753)
- **pr-monitor-reminder:** `SYG_PR_MONITOR_GH_TIMEOUT` clamped at 30 s (TASK-183) (#754)
- **pr-ci-wait:** an env-named `SYG_CI_ANCHOR`/`SYG_CI_REVIEW` absent from the watched repo's workflows falls back (quiet window; review and automerge checks off) (TASK-437) (#763)
- **pr-body-ref-gate:** a bare `b` reads as bytes only after a space, so a model size like `35B-A3B` in an attribution footer no longer blocks (TASK-443) (#766)

### Improvements
- **agy:** session-log, relay-ruling and session-stalled import the shared step-record helpers from `hooks/lib/agy_transcript.py` (TASK-427) (#734)
- **claude-usage:** fewer programs started per call (`--ok` 26→18, plain 24→15, `--json` 26→17), output byte-identical (TASK-414) (#737)
- **session-log:** asks dedupes rejected AskUserQuestion results (older `--kinds deny` counts drop), marks clockless asks `unmeasured`, adds a `hook-block` deny category and an asks `--help` (TASK-32) (#738)
- **api-credit:** lazy imports and a pre-parser fast path (about -32% user+sys); a failed covering window suppresses a follow-up `balance` within the TTL (TASK-286) (#748)

### Chores
- **docs:** pr-monitoring notes that workflow_dispatch runs do not satisfy required checks; README rows for `pr-state`, probe-red-check and mutation-canary, and session-mining's `--no-text` wording (#758, #768)
- **api-credit:** docstrings and a parser-parity pin close #748 lows (#760)
- **ci(deps):** bump anthropics/claude-code-action 1.0.294 → 1.0.296 (#756)
- **backlog:** tasks closed Done after their PRs merged; TASK-439 and TASK-444 filed; TASK-419 back to To Do

### Tests
- **security-sweep:** targeted canaries run only their rows, hold ceilings sized (113.6 s → 53.3 s) (TASK-414) (#735)
- **safe-worktree-clean:** fixture drops the process-substitution wait-on-PID (bash 5.2 R9 flake) and folds #721 lows (TASK-432) (#745)
- **config-hermeticity:** new lint probe that config-reading probes sandbox their config, plus its lows (#755, #759)
- **pr-open + lines-check:** #747 probe lows (#762)

## 0.3.324 - 2026-12-13

### Features
- **agy:** `SYG_AGY_TRANSCRIPT_EVENTS` (default `Stop`; `off` disables) chooses which agy events get a Claude-shaped transcript copy; a project or config-file value is read from the agy workspace (TASK-420) (#726)
- **replay-hook:** `--max-calls N` caps a replay (newest files first) and `--progress N` sets the stderr progress interval (TASK-317) (#724)

### Bug Fixes
- **agy:** agy step-record Stop transcripts are converted to Claude shape (`hooks/lib/agy_transcript.py`, incremental, lock-safe pruning) so transcript-reading Stop gates no longer see "no turns" and fail open; a conversion failure keeps the raw path and says so on stderr; `manage_task` kill maps to `TaskStop` (TASK-420) (#726)
- **backlog-priority-guard:** a backlog program held in a variable (`B=backlog; $B task create …`) is judged like a literal one (TASK-196) (#727)
- **fixup-push:** recover rewritten-base fork points from refs/remotes/origin/<base> reflog in --onto-base, rebased, and --resolved (naming old fork point, new tip, and manual --onto recovery on conflict), and fold #534 carried lows (TASK-428) (#731)
- **pr-closeout + security-sweep:** surface branch-sweep fetch failures on stderr, fold #713 lows (dotted subtask ID regex, exported CLAUDE_PROJECT_DIR, END-OF-HELP header, pr-monitoring SKILL.md offer/exit-1 docs, backlog-lint body_start pass-through), and deduplicate paginated alert numbers across open security-sweep surfaces (TASK-91) (#728)

### Improvements
- **replay-hook:** a replay whose hook is inert (its declared arming env var unset or empty) exits 2 at once instead of replaying calls that can only allow; `--allow-inert` keeps the old behaviour (TASK-317) (#724)

### Chores
- **docs:** the `CLAUDE.md` gate recipe names the `--max-calls` cap and the README replay-hook paragraph the inert exit, `--max-calls` and `--progress`, within CLAUDE.md's `lines-check` byte budget (TASK-317) (#730)
- **backlog:** TASK-420, TASK-91, TASK-120 and TASK-428 closed Done; TASK-426 and TASK-427 filed (TASK-428 filed and closed in this batch)

### Tests
- **python-isolation + coupling-lint:** the probes include untracked non-ignored files, with store-lint rows (TASK-120) (#725)

## 0.3.323 - 2026-12-13

### Features
- **safe-worktree-clean:** `SYG_WORKTREE_ROOTS` (user-only knob): colon-separated extra agent worktree roots — absolute, `~/`-relative or repo-relative, `{repo}` expands to the repo basename, a single-segment `*` wildcard — judged through one `in_agent_root` predicate (TASK-419) (#720)

### Bug Fixes
- **safe-worktree-clean:** the #711 carried lows: batched `realpath -z` count guards, the `_r_porc` per-tree reset, and a malformed `ls-files` fallback probe row (#720)
- **api-credit:** the `calibrate` pre-anchor warning and the `provider_anchor_pre`/`est` flag use cent materiality (`money(pre) != "0.00"`), so sub-cent pre-anchor spend no longer prints `$0.00` or keeps `est` set (#722)

### Improvements
- **api-credit:** a fresh covering live-cache window is reused across `balance` and `balance --month`, so a cold cache runs the admin key command once and fetches `cost_report` once instead of twice (#722)

### Chores
- **backlog:** TASK-404 capability table (AC#1/#3/#4); TASK-420..425 filed; TASK-287 closed; TASK-419's Lane B half recorded as shipped (the task stays In Progress)
- **readme:** the `safe-worktree-clean` row names `SYG_WORKTREE_ROOTS` (#723)

### Tests
- **safe-worktree-clean:** probe fixtures built from a templated `mk_repo` with cached `jq` JSON helpers (TASK-287) (#721)
- **api-credit:** covering-window, single-fetch `--month` and cent-materiality rows, including the `day > as_of` boundary (#722)

## 0.3.322 - 2026-12-13

### Features
- **process-baseline:** a generic baseline-and-drift check for code repos: config-declared sections, structural carve-out whitelist, give-up surfacing and hermetic probe sandbox; non-UTF-8 config is a config error, not a traceback (TASK-394, TASK-399) (#678)
- **section-write-guard:** a hook for single-writer markdown sections (TASK-396)
- **local-suite-guard:** config-time backup-mode knobs (TASK-410)
- **statusline:** daily writer-sweep janitor, with `SYG_STATUSLINE_SWEEP` registered in `knobs.tsv` and `docs/config.md` (TASK-408); exact/variant effort-drift matching (TASK-389)
- **backlog-lint:** flags done-but-open tasks and offers a pr-closeout (TASK-390)
- **ci:** the z.ai review-lane fallback is grafted onto the hardened review workflow, and its quota signatures include the weekly-cap wording (TASK-760)

### Bug Fixes
- **release-notes-check:** a stale-base PR is judged by its merge-ref merge-base; ancestor, octopus, criss-cross and multi-base merges are rejected (TASK-406) (#687)
- **parity-matrix-lint:** a two-parent `--diff-head` is unwrapped to the PR delta (TASK-406)
- **pick-protocol:** the compact pick carries a start-the-unit fallback (TASK-409) (#696)
- **safe-worktree-clean:** a broken keep file is refused in sweep apply modes and named at startup (TASK-417, TASK-416); the keep list is honoured by `SYG_WORKTREE_KEEP_FILE` with a mid-run veto (TASK-391); forge-call failures are bounded and named (TASK-128)
- **mutation-canary:** a post-backup concurrent edit is preserved at the apply-time recount; live cleanup refuses unattributed drift (TASK-138)
- **claude-role:** a `(added|due)` parenthetical counts as a tag only when a digit follows (TASK-415); `--need` validation, `--lint` format check and `items_json` hardening (TASK-413); `--lint`'s inline python gets the `-B` bytecode guard
- **change-class:** git runs under `LC_ALL=C` so stderr classification is locale-proof
- **gemma unit carries:** change-class `cat-file` failure exits 5 (#499); `proc_cwds` missing-sentinel message (#607); keep-warn at startup (#683); `seyag-git-hooks` status labels and unreadable-terms fallback (#323); usage-sweep tolerates malformed token counts (#529); merge-base with no common ancestor (#689); `SYG_TEST_TIERS_MAP` no longer read unused (#487); `GIT_*` env stripped in `local_branch_exists` (#609); `tail_command_argvs` refuses comments and substitutions (#567)
- **zai-usage:** an mkstemp leak is fixed (TASK-408)
- **api-credit:** `calibrate` warns on stderr when it records non-zero `pre_anchor_day_usd`, and anchored provider balances are marked `est` (`provider_anchor_pre`) until re-anchored on a UTC day with $0 prior spend (TASK-392) (#718)
- **price-table:** OR rows re-synced to the 2026-12-12 feed (TASK-320)

### Improvements
- **safe-worktree-clean:** per-call and per-tree fork floor cut (TASK-287)
- **claude-role:** read verbs print one stderr hint for marker skips (TASK-388); a `--next` uses the shared tag finder
- **backlog-lint:** pr-closeout offers closeout for done-but-open tasks (TASK-390)

### Chores
- **backlog:** TASK-398 closed (PR #714); TASK-419 filed for configurable agent worktree roots; TASK-344 returned to To Do
- **release batch:** merged PRs of this batch cited by number; their changes are described above (#683, #684, #688, #689, #690, #691, #692, #693, #694, #695, #697, #698, #699, #700, #701, #702, #703, #704, #705, #706, #707, #708, #709, #710, #711, #712, #713, #714, #719)

### Tests
- **release-notes-check:** octopus and criss-cross merge-ref rows pinned; exit-2 paths documented (#687 r4)
- **pick-protocol:** core.md compact-fallback span pinned (#696)
- **flakes:** two suite flakes under parallel load fixed (TASK-405); sandbox config-reading bin probes run against an ambient seyag config (8d5cbe40); the bare duplicate red-row match is dropped (cf9dd750, 889fd1b8)
- **zai-usage:** no-residue row without an early-exit pipe reader; the cache dir is required

## 0.3.321 - 2026-12-11

### Improvements
- **discard-guard:** dirty-path checkout/restore and failing step-0-heal tree conditions harden from ask to deny (owner decision 2026-12-10; `docs/ask-to-block-audit.md` is the record): a path-scoped `checkout <ref> -- <paths>` / `restore` naming a dirty, staged or untracked literal path — or, for a ref source, an ignored one (the accepted over-ask hardens with the surface) — blocks instead of prompting, and a verbatim step-0 block whose `WT` tree is unresolvable, not linked to the repo being judged, dirty, or on a branch not matching `SYG_WORKTREE_BRANCH_RE` blocks too; bare destructive commands (no block text) and every non-tree refusal — an altered block skeleton, a non-literal `WT` value, a second reset form, an invalid `SYG_WORKTREE_BRANCH_RE`, a failing `git status`, a non-literal path word, `--pathspec-from-file`, `--`-less or single-positional checkouts — still ask; the trigger surface is unchanged, every command that hit the ask still hits the guard, only the decision changes (TASK-402) (#682)

### Chores
- **docs:** `docs/ask-to-block-audit.md` rows 1 and 3 marked switched-to-deny with the as-of statement; README's discard row describes both verdicts and the deny scope (TASK-402) (#682)

### Tests
- **discard-guard:** `deny` helper added; 20 rows flip to pin the deny surface — dirty-path restores and `HEAD --` checkouts, `git -C`/cd-unwrapped dirty paths, verbatim step-0 blocks on dirty/wrong-branch/non-linked trees including the cross-repo R3, and untracked/ignored files under path words — while the four bare-reset heal-boundary rows stay ask and red-before/green-after plus two mutation canaries (python verdict, sh verdict split) gate the change (TASK-402) (#682)

## 0.3.320 - 2026-12-11

### Improvements
- **rules:** new "Blocked is not delegated" — a refused action's stated reason is addressed first (disambiguate the target, use the tool's sanctioned alternative, or wait out the named state), never rephrase the same action to pass a check; a ready command or a later tick is the last resort, and a fallback that fires twice on a task class fixes the emitter, not the channel (#681)
- **rules:** the formal-channel section gains "the structured ask is the first choice" — a native ask tool is retried hard before any prose fallback even if emitting it failed before, and a prose-carried owner decision names the emitter failure in the handoff (#681)
- **rules:** new "Generalize by default" — before landing a practice, rule, tool or fix in one harness, repo or lane, evaluate whether it generalizes and land it in the shared layer when it does; a local-only landing records why it stayed local (#681)

### Chores
- **lines-check:** rules surface re-baselined (166→176 lines, 21457→23856 bytes; +1110 B of the owner rules above, +1289 B drift since the 11-19 baseline that never re-baselined; the probe's `update-baseline` remedy, review-gated by this PR) (#681)

## 0.3.319 - 2026-12-11

### Bug Fixes
- **discard-guard:** a path-scoped `checkout <ref> -- <paths>` / `restore` of clean named paths passes silently; a dirty, staged or untracked named path, a directory pathspec holding one, a non-literal path word (variable, brace expansion, leading tilde) or a failing git call still asks; a refused single positional that resolves to a commit is a revision and passes (`@{-1}`, `HEAD@{1}`, `X^{}` — brace-bearing but literal to bash), an unresolved one (`e/{a,b}`) still asks; the clean check cannot see skip-worktree or assume-unchanged files (documented boundary) (TASK-395) (#680)
- **discard-guard:** the delegation step-0 heal recognizes the skill's shipped block by its structure — the value-checked `if [ -n "$WT" ]; then` header, the literal `WT=<abs path>` assignment, the WT_REAL binding line taking `$WT` as its cd argument, the identity gate with its abort arm, clean spans between arm/else/fi/reset, and exactly one judged `reset-hard` form in the command (any `--hard` spelling, quoted wrappers included) — and checks the heal's conditions at that worktree; fail closed on any altered skeleton piece (a gate that does not exit, a cwd or WT_REAL re-pointed before the reset, git's own work-tree re-pointers `--work-tree`/`--git-dir`/`GIT_WORK_TREE=`/`GIT_DIR=` in the scanned spans, a second chained reset), a non-literal value, a second distinct value, a different repo, a dirty or wrong-branch tree; fixes the false ask when the worker's launch dir is not the unit worktree (TASK-395) (#680)
- **delegation:** the step-0 block's comment drops the apostrophe that made the discard guard's quote-balance check fail open (the block judged nothing, silently) (TASK-395) (#680)
- **shellcheck-gate:** the enumerator runs with `SYG_SHELL_FILES_ROOT` cleared, so a stray value in the caller's environment can no longer split the enumerated root from the run root (#643 low 1) (#670)
- **suite-time:** `slowest` rejects `--` as end of options (#671)
- **quoted-cmdsub-guard:** gh `new` aliases are covered (#672)
- **ask-pretext-guard:** `listed below` option prompts are no longer false-blocked (#673)
- **dispatch-spec-ledger-gate:** a bare `<placeholder>` no longer counts as a premise citation (#674)
- **suite-runner:** home-prefixed runner paths (`~/`, `$HOME/`, `${HOME}/`) match at any depth, not only directly before the runner name (#675)
- **agy-adapter:** an env `session_id` is validated instead of accepted as-is (#676)
- **backlog-priority-guard:** an empty `--priority` value counts as set rather than missing (#677)

### Improvements
- **price-table:** glm-5.4 rows on the z.ai page and the OpenRouter feed, priced from z.ai's published rates (#679)

### Chores
- **docs:** `docs/ask-to-block-audit.md` — every ask-shaped guard with could-switch-to-block or must-stay-ask; the switch decision lands after this PR (TASK-395) (#680)

### Tests
- **discard-guard:** rows pin the new silent passes, the fail-closed boundaries and the verbatim skill block; red-before/green-after for the launch-dir false ask (TASK-395) (#680)

## 0.3.318 - 2026-12-09

### Bug Fixes
- **pr-merge-review-check:** a SKIPPED review job says so ("no log exists") instead of telling the driver to read a log that does not exist (owner report) (#668)
- **handoff-pick-check:** a checkpoint-marked write (a line starting `Checkpoint`) no longer demands a next-session pick; the pick is demanded at the unit close (owner report) (#668)

## 0.3.317 - 2026-12-09

### Bug Fixes
- **dispatch-spec-ledger-gate:** an extensionless slash path with a `:LINE` (`plugins/seyag/bin/brief-fields:208`) counts as a premise citation, as `dir/file.ext:LINE` already did (TASK-371) (#667)

## 0.3.316 - 2026-12-09

### Bug Fixes
- **rules:** the pick rule in `core.md` says a session runs the SessionStart pick command as its last call; only the `/clear` or `/compact` it names is the owner's to run (#666)

## 0.3.315 - 2026-12-09

### Features
- **agy-plugin-build (new):** `agy-plugin-build OUT` writes a native Antigravity plugin tree from this plugin (root `plugin.json` and `hooks.json` with `--harness agy` on every command and PreInvocation wired, `trigger: always_on` on its copy of `core.md`, agent model tiers mapped to agy's), so `agy plugin install OUT` installs seyag with its guards working; session-start skips the core-rules link warning in that tree; README `### Antigravity (agy)` documents the route, the rebuild per release and the events agy cannot carry (TASK-384) (#665)

### Improvements
- **skills:** delegation, review-response and session-mining move sections verbatim into reference files beside `SKILL.md` (a pointer left under each kept heading), so every skill body fits agy's 24000-byte load cap (TASK-384) (#665)

### Tests
- **skill-body-cap (new):** fails when a skill body passes 24000 bytes or a skill reference file is not named by its `SKILL.md` (TASK-384) (#665)

## 0.3.314 - 2026-12-08

### Breaking Changes
- **guards profile:** two new guards in `full` and `guards` answer commands that ran silently before with a permission prompt (headless `-p` runs deny it): hand-typed force pushes (`force-push-guard`) and git commands that discard uncommitted work (`discard-guard`). A repo whose process force-pushes its own PR branches should set `SYG_FORCE_PUSH_ALLOW` (project scope) before installing; `SYG_DISABLE=force-push` / `SYG_DISABLE=discard` turn either off (TASK-380) (#663) (#664)

### Features
- **force-push-guard (new, component `force-push`):** asks the owner before a hand-typed `git push` that forces (`-f`, `--force`, `--force-with-lease`, a short bundle holding `f`, a `+refspec`); passes `fixup-push`, repos whose git common dir is under a temp root, and pushes whose every destination matches `SYG_FORCE_PUSH_ALLOW` and is not the remote's default branch (TASK-380); `SYG_FORCE_PUSH_ALLOW_MODE=lease` lets allowed branches pass only `--force-with-lease` (TASK-386) (#663)
- **discard-guard (new, component `discard`):** asks the owner before `git reset --hard`/`--merge`, a worktree-touching `restore`, `clean` without `-n`, `checkout` of paths (with or without `--`) or with `-f`/`-p`, and `switch --discard-changes`/`-f`; passes unstage-only and soft/mixed resets, temp-dir fixture repos and the delegation step-0 heal (TASK-380) (#664)

### Bug Fixes
- **force-push-guard:** a push with no refspec is judged by git's own `@{push}` (remote and branch), so `push.default=upstream`, `remote.<r>.push` and `pushRemote` no longer let an allow-listed branch name stand in for another destination; `matching`/`nothing`, a different remote, or no upstream asks. An unresolvable cwd always asks. Short bundles stop at `-o`'s attached value, and `--no-force` cancels an earlier `-f` (#663 review lows) (#664)
- **discard-guard:** a short-flag bundle's attached value is no longer scanned for flags, so `git clean -fdx -enode_modules` and `git restore -sStash~1 f` ask instead of passing as a dry run / unstage; an unresolvable `cd`/`-C` target (or unknown shell state) is judged in the payload cwd's repo instead of failing open (#664)

### Chores
- **CHANGELOG:** one style for category headings: no blank line after `###` (198 sections normalized; #547 review low) (#664)

### Tests
- **replay-hook:** an exit-0 `ask`/`deny` permissionDecision counts as a hit, so ask hooks no longer replay as 0 blocked (#663)

## 0.3.313 - 2026-12-08

### Breaking Changes
- **claude-role:** the read verbs (`--board`, `--in-person`, `--json`, `--list`) list only files whose frontmatter carries exactly `syg_role: true` (no quotes, no trailing comment), the marker every write verb and `--migrate` stamp; dated archive copies (`<stem>-...-archive-YYYY-MM-DD.md`) stay skipped by name, since a byte copy carries the marker. A role dir never written by the write verbs or migrated now lists nothing: run `claude-role --migrate --dry-run`, then `claude-role --migrate`, once (TASK-348) (#662)

### Bug Fixes
- **claude-role:** `--set --handoff` refuses an indented near-miss first line such as ` ##Handoff` instead of adding a second `## Handoff` above it, and the probe pins the 3-space (heading) and 4-space (code block) boundaries (#655 review lows) (#662)

## 0.3.312 - 2026-12-08

### Features
- **pr-parity-gate (new, component `pr-parity`, in `full` and `guards`):** before `gh pr create` or `gh pr edit` with `--body-file FILE`, in a repo whose toplevel has `docs/harness-parity.md`, runs `parity-matrix-lint --diff-base <base> --pr-body FILE` and blocks when the PR body misses an impacted parity row. Any other lint outcome (timeout, no lint, no matrix) lets the call through with a stderr note. `-R`/`--repo`, `-H`/`--head`, a `gh pr edit` naming a PR, and inline `--body` are skipped. `SYG_DISABLE=pr-parity` turns it off (TASK-378) (#661)

### Bug Fixes
- **shell_quotes:** in `bash --rcfile FILE` / `bash --init-file FILE`, the startup-file path is no longer taken as the script operand, so a `bash --rcfile F` that reads its script from stdin is judged as one (TASK-153) (#660)

## 0.3.311 - 2026-12-08

### Features
- **session-start:** when a project `.claude/seyag.toml` turns the security sweep off (through `SYG_DISABLE`, a replacing `SYG_ENABLE`, `SYG_PROFILE` or the legacy `SYG_SECURITY_SWEEP*` knobs) and the user scope would have run it, session start prints one line naming that file and the knobs it set; an environment or user-scope disable prints nothing. The config loaders (shell and Python, kept in parity) export the record (TASK-379) (#659)

## 0.3.310 - 2026-12-08

### Tests
- **hook-wiring:** every backticked `*-guard`/`*-check`/`*-gate` name in `rules/core.md` must resolve to `hooks/<name>.sh` or an executable `bin/<name>`, so a renamed or mistyped hook pointer fails the probe; controls pin a ghost name, a missing core.md and a bin-tool name (#623 review low 9) (#658)

## 0.3.309 - 2026-12-08

### Features
- **python-heredoc-edit-guard:** an inline python/node rewrite is no longer blocked when every file it edits resolves, after realpath, strictly inside a session scratch root: the job tmp dir, the session scratch dir (`$SYG_SCRATCH_ROOT/<session id>`), or a Claude Code session scratchpad. Targets must resolve statically (an absolute literal, `Path(<literal>)`, or a name bound once); escapes, mixed targets and reassigned names still block. `SYG_SCRATCH_EDIT_EXEMPT=0` turns it off; the root computation is shared with recursive-rm-guard via `hooks/lib/scratch_roots.py` (TASK-360) (#656)

### Bug Fixes
- **python-heredoc-edit-guard:** the scratch exemption now refuses a bare name when the text holds a def, lambda, function or `=>` (a parameter could shadow it), a literal whose source holds a backslash, and the literal text `$CLAUDE_JOB_DIR` (no longer substituted); a bare name resolves only when its every other occurrence is a detected read/write argument, so annotated, unpacking, for-of and destructuring rebinds keep the block; the hook finds its lib by absolute path (#656 review findings 1-5, #657 review) (#657)

### Improvements
- **python-heredoc-edit-guard:** the bypass regex drops its no-op `export` group (#557 review low) (#656)

### Tests
- **python-heredoc-edit-guard:** rows pin the unspaced `=1&&` / `=1|` bypass anchors and a command ending in `=1` (#557 review lows) (#656); rows pin each refused shadow, backslash and job-dir shape, the cross-session scratchpad allowance and the missing-lib block (#656 review finding 6) (#657)

## 0.3.308 - 2026-12-08

### Bug Fixes
- **claude-role:** `--handoff` now refuses a file whose first line is a heading indented up to three spaces (`  ## Status`), and a hashtag-style prose first line such as `#handoff notes` gets a `## Handoff` heading above it instead of being refused as a near-miss (#650 review lows 1-2) (#655)
- **config:** `SYG_STABLE_PROMPT`'s description no longer repeats "Host knob", which its host flag already says; a config-reference probe row keeps every host knob's description from repeating it (#652 review low 1) (#655)

### Tests
- **claude-role:** the quoted-fix-line row takes the suggestion after the message's fixed prefix, so a temp path holding `--handoff ` can't split it in the wrong place (#650 review low 3) (#655)

## 0.3.307 - 2026-12-08

### Bug Fixes
- **review-workflow:** when the automerge job gives up after 40 minutes, its message now names the fresh-run fallback for a run stuck queued with no jobs, which may not be cancellable or rerunnable: push a commit, or run `gh pr update-branch --rebase` when the base branch has moved, to start fresh runs on a new head SHA (TASK-372) (#654)

## 0.3.306 - 2026-12-08

### Bug Fixes
- **pr-ci-wait:** a newer run now supersedes an older one only when both belong to the same workflow (matched by `workflow_id`, falling back to the name) and the same event, so a different workflow that shares a display name no longer hides a dead run; a newer run that concluded `skipped` (all jobs skipped by `if:` guards) never supersedes. The stuck-queued check stops looking a run up once it has jobs, and both fresh-run hints now lead with pushing a commit, name `gh pr update-branch --rebase` for a moved base, and say to re-run pr-ci-wait on the new head SHA (#651 review lows 1-7) (#653)

## 0.3.305 - 2026-12-08

### Bug Fixes
- **config:** `SYG_STABLE_PROMPT` is now a host knob: a project's `.claude/seyag.toml` can no longer set it and gets the host-knob refusal, while the environment and the user `config.toml` still can, so only a launcher decides which lanes get byte-stable SessionStart output (TASK-365) (#652)

### Chores
- **claude-usage:** the `--session-start` help entry is rewrapped to the width of its neighbours; text unchanged (#625 review low) (#652)

## 0.3.304 - 2026-12-08

### Bug Fixes
- **pr-ci-wait:** a startup failure or zero-job failure no longer ends the wait when a newer run of the same workflow for the same event exists for the commit; only the newest run per workflow and event counts. A run queued with no jobs past `PR_CI_WAIT_STUCK_QUEUED_S` (default 900 s) now warns once, and the startup-failure hint names `gh pr update-branch --rebase` as the way to get a fresh run (TASK-372) (#651)

## 0.3.303 - 2026-12-08

### Bug Fixes
- **session-extract:** a message queued mid-turn and later delivered as its own turn is now written once even when a tool-result-only user entry sits between the two; that entry used to reset the repeat collapse, so the message appeared twice (#632 review low 1) (#650)
- **claude-role:** `--handoff FILE` now refuses a first line that is another markdown heading or a Handoff near-miss (`# Handoff`, `##Handoff`) instead of silently adding `## Handoff` above it; a prose first line such as `#649 merged` still gets the heading added (#632 review low 2) (#650)
- **claude-role:** the suggested `--handoff` command for a stray file argument now escapes a single quote in the path, so it can be pasted as printed (#631 review low) (#650)

## 0.3.302 - 2026-12-08

### Bug Fixes
- **run.sh:** every hook now runs with `LC_ALL` pinned to `C.UTF-8`, or plain `C` where the host lacks it (checked with builtins before export, so a missing locale prints no warning). Under a Turkish locale, bash regex ranges such as `[a-zA-Z]` miss both `i` and `I`: self-matching-pattern-guard let `pkill -if` and `pgrep -fi` through (exit 0 instead of 2), and an `Edit|Write` hook matcher fell through to the unanchored regex path. A hook's child processes inherit the pin, so their `sort` order is bytewise and their messages are untranslated (TASK-374) (#649)
- **bin:** name, URL and branch-pattern matches in driver-clone, driver-retire, scratch-dir, gate-run, gate-sandbox, long-job, claude-role, safe-worktree-clean and worktree-transfer run in the C locale. Under a Turkish locale they refused any name with an `i`, safe-worktree-clean could not parse a remote whose host has an `i` (`github.com`), so a merged PR's tree stayed HOLD, a `SYG_WORKTREE_BRANCH_RE` with ranges misjudged branches, and long-job skipped its chain check for `bash -ic` (TASK-374) (#649)

## 0.3.301 - 2026-12-08

### Bug Fixes
- **config-env:** under a Turkish locale, config keys with an `i` were rejected as malformed, number-form values were missed, and env names were spelled with a dotted `İ` (`SYG_CLOCK_STAMP_HİNT`). The path check, number-form check and env-name fold now run in the C locale. The Python loader was already correct (TASK-374) (#648)
- **claude-usage:** under a Turkish locale, a gates file setting a key with an `I` (`CLAUDE_USAGE_ZAI_WEEK_RESERVE`, `…_UNTIL`) was rejected whole as "not KEY=VALUE", and the environment's gates silently applied. The model-cap name match had the same fold bug, and it fails open. Both now match in the C locale (TASK-374) (#648)
- **fixup-push:** under a Turkish locale, every origin URL with an `i` in it (`github.com`) was refused as unsupported, branch names with an `i` were refused, and a capitalised owner/repo from gh was refused as a different repo. The checks now run in the C locale (TASK-374) (#648)
- **api-credit-ledger, statusline:** under a Turkish locale, a `SYG_CREDIT_WHEN` route variable named with an `I` never matched. The ledger skipped metered sessions, and the statusline showed the plan lane. The identifier check now runs in the C locale (TASK-374) (#648)
- **scope-drift, statusline:** the `## Files in scope` heading and the model-name fold now lowercase in the C locale, so `Files In Scope` and model names with an `I` match under a Turkish locale (TASK-374) (#648)
- **statusline:** the base-URL host now lowercases in the C locale. Under a Turkish locale, `tr` left `I` unchanged, so a host spelled with a capital `I` (`OpenRouter.AI`) fell to the unknown lane (TASK-374) (#648)

### Tests
- **tr-locale probe:** row 3 makes a trial `localedef` build first, and skips instead of failing on a host that can't build `tr_TR`. The stub quotes its bash path with `%q` (#647 review lows 1-2) (#648)

## 0.3.300 - 2026-12-08

### Tests
- **tr-locale.sh:** new sourced helper finds or builds a `tr_TR` locale for the Turkish-locale probe rows, and accepts it only when it really folds `I` to a dotless `ı`: a C fallback's `i` or a failed run's empty output rejects it, and a listed `tr_TR` that fails the check falls back to a `localedef` build. New `tests/tr-locale.probe.sh` pins the reject and fallback paths. With `SYG_PROBE_REQUIRE_SANDBOX=1`, the gate flag, a host with no usable `tr_TR` fails these rows instead of skipping them. private-term-guard, session-url-gate and brief-fields probes use it in place of three copies of the lookup (TASK-374) (#647)

## 0.3.299 - 2026-12-08

### Bug Fixes
- **private-term-guard / session-url-gate:** the git keyword prefilter folds the command in the C locale. Under `tr_TR`, `${CMD,,}` turned `I` into a dotless `ı`, so a `git -c INCLUDE.path=…` or `git -c ALIAS.x=…` command without commit/tag/notes/push skipped every check (TASK-374) (#646)

### Chores
- **outbound.py:** `COMMAND_TEXT_LABEL` lives in `lib/outbound.py` and private-term-guard imports it instead of keeping its own copy (#621 review) (#646)

### Tests
- **private-term-guard.probe.sh / session-url-gate.probe.sh:** uppercase `INCLUDE.path` and `ALIAS.*` keys on a fetch block in the default locale and under `tr_TR` (found with `locale -a` or built with `localedef`; skipped with a SKIP line when neither works); the tr_TR rows fail against the previous hooks (TASK-374) (#646)

## 0.3.298 - 2026-12-08

### Improvements
- **docs:** `docs/config.md` "How to set a value" leads with the seyag config files (`~/.config/seyag/config.toml`, project `.claude/seyag.toml`; example `syg_profile = "full"`) and presents a `settings.json` `env` block as the override, with the precedence stated: environment, then config file, then built-in default (TASK-369) (#645)
- **lossy-pipe-guard / handoff-pick-check:** the opt-out and setup hints name the config-file key first (`syg_lossy_pipe_suites = 0` / `syg_lossy_pipe_jobs = 0` in `.claude/seyag.toml`; `syg_handoff_paths` / `syg_handoff_cmds`), with `settings.json` env as the alternative (TASK-369) (#645)
- **config-reference:** a malformed user-ceiling line is reported once, not also as missing; near-miss spellings (`#user-ceiling:`, `# User-Ceiling :`) are reported malformed instead of read as a plain comment; the over-ceiling message says the reason should name the row (it is not checked) (#644 review) (#645)

### Chores
- **lossy-pipe-guard / handoff-pick-check:** header comments scope the span-exemption sentence (a flag-runner stage holding a span stays a flag read) and record the `.prose-owed` short-circuit that skips next-unit (#629, #567 review) (#645)

### Tests
- **lossy-pipe-guard.probe.sh:** `cargo test --help | head` and `go test -h | head` pass; a flag-runner stage holding a probe span stays allowed; the hint pins follow the config-first text (#629 review) (#645)
- **config-reference.probe.sh:** y8/y9 pin the malformed-only report for a malformed and a near-miss ceiling line (red against the previous script); `a10_gen`'s deliberate word split carries its SC2086 disable (#644 review) (#645)

## 0.3.297 - 2026-12-08

### Tests
- **config-reference:** a growth cap on user settings: `plugins/seyag/config/knobs.tsv` carries a `# user-ceiling: N (reason: ...)` line, and `tests/config-reference.py --check` fails unless the count of `scope=user` rows equals N. A new user setting raises N in the same diff with its reason, or takes internal or command scope instead; a removed one lowers N. The cap starts at 237 (TASK-369) (#644)

## 0.3.296 - 2026-12-08

### Breaking Changes
- **shellcheck-gate:** the run-root override is `SYG_SHELLCHECK_ROOT` (environment only); a generic `ROOT` in the caller's environment no longer moves the run root or fails the gate with exit 125. `tests/shell-files.sh` likewise takes `SYG_SHELL_FILES_ROOT` in place of `ROOT` (TASK-369) (#643)

### Chores
- **config:** an audit of every upper-case environment read in `plugins/` found no other unregistered setting: the rest are shell locals, names the Claude Code or Antigravity harness, git or the shell define, or plumbing a hook sets on the same line that starts its helper. `tests/config-reference.py` lists the harness and plumbing names (TASK-369) (#643)

### Tests
- **shellcheck-gate.probe.sh / shell-syntax.probe.sh:** a stray `ROOT` in the environment leaves the run root and the enumerated file set unchanged; shellcheck-gate's cases empty each result array before reading a stub log, so a log the gate never wrote reports a failure instead of an unbound-variable error that passed the probe (TASK-369) (#643)

## 0.3.295 - 2026-12-08

### Breaking Changes
- **components:** the `security` component is opt-in and is the only switch for the SessionStart security-alert line: `SYG_ENABLE=security` turns it on, and `SYG_SECURITY_SWEEP_REPOS` now only scopes which repos it checks. A new `@optin` line in `hooks/components.tsv` keeps a component listed in `full` off until `SYG_ENABLE` names it; `SYG_DISABLE` and headless-off still win. `SYG_SECURITY_SWEEP=1`, or `SYG_SECURITY_SWEEP_REPOS` set without `SYG_ENABLE=security`, still runs the sweep for this release (still subject to `SYG_PROFILE`, `SYG_DISABLE` and headless, through the resolver's `--ignore-optin` mode) and prints a deprecation line; the next release removes that path (TASK-375). A registry or resolver that will not load keeps opt-in components off (`SYG_OPTIN_FALLBACK`) (TASK-369) (#642)

### Chores
- **docs:** README's claude-usage, zai-usage and mem-pressure-log rows mark their now-internal settings as internal, read from the environment only (#641 review) (#642)

### Tests
- **run.probe.sh / hook-wiring.probe.sh / session-start.probe.sh:** the resolver keeps an `@optin` component off until `SYG_ENABLE` names it, with `SYG_DISABLE` winning; every `@optin` component must be in `full`; the security line runs on `SYG_ENABLE=security`, warns on each legacy trigger, and stays off under `SYG_DISABLE=security`, `SYG_PROFILE=guards`, headless and a missing resolver; `SYG_OPTIN_FALLBACK` and session-start's no-resolver stub are pinned to the registry's `@optin` components; canaries 10-12 run their mutated hook copies beside the resolver (TASK-369) (#642)

## 0.3.294 - 2026-12-08

### Breaking Changes
- **config:** seventeen timing and size settings that only tune a tool's mechanics are internal names: `PR_CI_WAIT_GRACE_S`, `_HEARTBEAT_S`, `_POLL_S`, `_QUIET_S`, `_SETTLE_S`; `CLAUDE_USAGE_CMD_TIMEOUT`, `CLAUDE_USAGE_GATE_MAX_AGE`, `SYG_EXTRA_USAGE_BUDGET_CMD_TIMEOUT`, `ZAI_USAGE_KEYS_KILL_S`; `SYG_KEYS_RETRY_S`, `_STALL_S`, `_TIMEOUT_S`; `SYG_GATE_LOCK_HOLD_CAP_S`, `_REPORT_S`; `SYG_PR_MONITOR_GH_TIMEOUT`, `SYG_MEM_PRESSURE_MAX_BYTES`, `SYG_STATE_MAX_DAYS`. Each tool still reads them from the environment, but a `config.toml` or project `.claude/seyag.toml` key for one now warns as unknown and is ignored, and they move to the internal table of `docs/config.md`. Settings a slow host may need to raise (`PR_CI_WAIT_MAX_S`, `SYG_EVENT_HOOK_TIMEOUT`, `SYG_HOOK_GIT_TIMEOUT_SECONDS`, `SYG_GATE_LOCK_MEM_WAIT_S`, the shellcheck chunk and peak) stay settable. This also closes a project file's route to stretching the extra-usage budget command's timeout (TASK-284) (TASK-369) (#641)

### Tests
- **config-env.probe.sh / gate-lock.probe.sh:** both claude-usage helper timeouts are refused from a project file and a user file as unknown keys; gate-lock's config non-leak case uses a still-loadable knob (`SYG_GATE_LOCK_MEM_WAIT_S`) in place of the now-internal report interval (TASK-369) (#641)
- **config-reference.probe.sh:** fixtures for the one-name and three-name forms of the generated "Exception" sentence, with a settable `SYG_ALLOW_*` row kept out of it (#640 review) (#641)

## 0.3.293 - 2026-12-07

### Breaking Changes
- **config:** `SYG_ALLOW_LIVE_CHECKOUT` and `SYG_ALLOW_QUOTED_CMDSUB` are environment only: a `config.toml` or project `.claude/seyag.toml` key for either now warns and is ignored, so a cloned repo can no longer switch live-checkout-guard or quoted-cmdsub-guard off; the command-text prefix and the environment still work (TASK-369) (#640)
- **config:** `SYG_GATE_SANDBOX_PROFILE`, `_TREE`, `_WALL` and `_SCRATCH` are internal names: worker-sandbox always sets all four from its own `SYG_WORKER_SANDBOX_*` knobs, so a config-file value never took effect for a worker; a config key for them now warns as unknown, gate-sandbox no longer lists them for config loading, and setting them in the environment works as before (TASK-369) (#640)

### Chores
- **docs:** the "Exception" sentence in `docs/config.md` names the environment-read `SYG_ALLOW_*` bypasses from the registry instead of hard-coding them, listing only rows that carry `envonly` (#639 review, #640 review) (#640)
- **docs:** README's gate-sandbox row marks `SYG_GATE_SANDBOX_PROFILE`/`_TREE`/`_SCRATCH`/`_WALL` as internal names set by `worker-sandbox` (#640 review) (#640)

### Tests
- **config-env.probe.sh / worker-sandbox.probe.sh / gate-sandbox.probe.sh:** both bypasses are refused from a project file and a user file with the environment-only warning; a caller `SYG_GATE_SANDBOX_TREE=ro` or a config key for it still leaves a worker's tree mounted read-write; the config non-leak case uses a still-loadable knob (`SYG_GATE_LOCK_FILE`) in place of the now-internal WALL (TASK-369) (#640)
- **config-reference.probe.sh / config-env.probe.sh:** the command-scope negative checks reject the name in any table row, not one rendered form; case (e3) moved after (e2) (#639 review) (#640)

## 0.3.292 - 2026-12-07

### Improvements
- **config:** a third knob scope, `command`, for the eleven `SYG_ALLOW_*` bypasses that the guards read only from the command text (`SYG_ALLOW_RM`, `SYG_ALLOW_BROAD_WALK`, …); `docs/config.md` lists them under a new "Command-text bypasses" section instead of the guards table, where they read as settable from a config file, and the config loader now warns on them as unknown keys instead of exporting a value no guard reads; `SYG_ALLOW_LIVE_CHECKOUT` and `SYG_ALLOW_QUOTED_CMDSUB` stay user knobs because they are also read from the environment, and the docs now name both (TASK-369) (#639)

### Chores
- **docs:** the `SYG_SESSION_ID` row says plainly which tools read it and in what order (#592 review) (#639)

### Tests
- **config-reference.probe.sh / config-env.probe.sh:** a `command`-scope fixture row renders in its own table; the eleven bypass names are pinned as `command` rows; a `syg_allow_rm` key in config.toml is refused as an unknown key, in both the shell and Python loaders (TASK-369) (#639)

## 0.3.291 - 2026-12-07

### Chores
- **docs:** local-suite-guard's header and the `SYG_LOCAL_SUITE_SELECTION_FLAGS` / `SYG_LOCAL_SUITE_JOB_WRAPPERS` rows no longer call those knobs user-scope only: the config loader applies both from the project file too, and the text now says to prefer project scope for repo-specific entries; `SYG_LOCAL_SUITE_RUNNERS` stays user-only (a path knob) (TASK-369) (#638)

## 0.3.290 - 2026-12-07

### Bug Fixes
- **brief-fields:** `allowed_paths` rejects a `.git` segment in any letter case (`.GIT/config`, `a/.Git/x`), which on a case-insensitive filesystem reaches the git dir, and does so under every locale (bracket patterns, not `${p,,}`, which under a Turkish locale turned `.GIT` into `.gıt`); it also rejects the names NTFS and HFS+ resolve to `.git` (`git~1`, trailing dots or spaces, a `:` stream, invisible format characters), as git itself does; `.GITHUB`, `.Gitignore`, `.git.bak` and `.git-blame-ignore-revs` stay valid (TASK-373, #637 review) (#637)
- **brief-fields:** under `--allowlist`, an unfilled placeholder command (`<command>`) is reported once, as a placeholder, instead of also drawing the shell-control-character error; one `is_placeholder` helper now serves both checks (#636 review, #637 review) (#637)

### Chores
- **docs:** the delegation skill's Brief fields bullet and README name the `.`/`.git` segment rule (any case, plus the NTFS and HFS+ names) and the placeholder rule; a comment in `brief-fields` says why duplicates are `item` for paths and commands but `label` for red rows (stderr text unchanged) (#636 review) (#637)

### Tests
- **brief-fields.probe.sh:** rows for a mixed-case `.git` segment, the same under a Turkish locale (system locale, else one built with `localedef`, else a `skip:` line), the NTFS and HFS+ aliases with their look-alikes, and a placeholder command under `--allowlist` (TASK-373, #636 review, #637 review) (#637)

## 0.3.289 - 2026-12-07

### Bug Fixes
- **brief-fields:** an unfilled template item (`<...>`) is rejected in every list, so a block copied from the template without being filled in no longer validates; `allowed_paths` rejects `.` and `.git` segments; `allowed_paths` and `proof_commands` now reject repeated items too (0.3.288 said duplicates were rejected "in every list", but only `red_rows` checked them); `duplicate key:` errors carry their `line N:` prefix; `--help` says non-row items are trimmed on both sides; `--help`, README and the delegation skill note that an allowlist entry admits any arguments after it, so entries should be scripts that ignore or validate their arguments (TASK-370, #635 review) (#636)

## 0.3.288 - 2026-12-07

### Features
- **brief-fields:** new bin validating a spec's `~~~brief-fields` block (schema 1: `allowed_paths`, `proof_commands`, `red_rows`); `--json` prints the parsed fields, `--allowlist FILE` requires each proof command to equal an allowlisted entry or start with one followed by a space, and under it rejects any command containing a shell control character (`;` `&` `|` backtick `$(` `<` `>`), so a chained command cannot ride an allowlisted prefix; exit 0 valid, 1 invalid, 2 usage (needs `iconv`). A red row is the exact full line a passing probe row prints, kept verbatim (no trimming); whitespace-only items, duplicates, control characters (a CRLF line's CR included) and non-UTF-8 items are rejected in every list; paths reject a leading `~`, a trailing `/`, `//`, `$` and backslash; key lines may carry trailing whitespace (TASK-367) (#635, #635 review)
- **delegation:** each acceptance criterion names its proof (the command and the rows it prints), and the spec template carries a `~~~brief-fields` block a runner can read (TASK-367) (#635)

### Chores
- **docs:** README profile lists match `components.tsv` again (`driver-lines` in `guards` and `none`; `guards` gains the seven newer guard components) (#634 review) (#635)

### Tests
- **brief-fields.probe.sh:** valid and invalid fixtures, verbatim red-row spacing, trailing-space and duplicate rows, whitespace-only and control-character rejection, `--json` and `--allowlist`; review rows for duplicate keys, an item before any key, usage errors, non-literal paths, CR and non-UTF-8 items, and chained or redirected commands under `--allowlist` (TASK-367) (#635, #635 review)

## 0.3.287 - 2026-12-07

### Bug Fixes
- **session-start:** the memory-gate, long-job, cross-family review and pick-command lines belong to a new `driver-lines` component (on in every profile) instead of `SYG_STABLE_PROMPT=1`, which a driver on a prompt-cache lane also sets and so lost gates it can run (0.3.286 regression); `SYG_STABLE_PROMPT` means byte-stable output only again (TASK-368) (#633 review) (#634). Migration: a headless-worker launcher that relied on `SYG_STABLE_PROMPT=1` to drop the four lines now sets `SYG_DISABLE=driver-lines` as well; the component is deliberately not headless-off, so a headless driver keeps them (#634 review)

### Chores
- **docs:** README's Machine gates paragraph introduces `SYG_PICK_CMD`, and the delegation skill's memory-gate and long-job line notes the `driver-lines` exception for both commands (#633 review lows, #634 review) (#634)

### Tests
- **session-start.probe.sh:** per line, a present row by default and an absent row under `SYG_DISABLE=driver-lines`; rows keeping all four lines under `SYG_STABLE_PROMPT=1`, `SYG_PROFILE=guards`, `SYG_PROFILE=none` and a headless run (TASK-368) (#634)

## 0.3.286 - 2026-12-07

### Improvements
- **session-start:** under `SYG_STABLE_PROMPT=1` the memory-gate, long-job, cross-family review and pick-command lines are omitted: they are driver-only, and a headless worker that read the memory-gate line kept calling a gate it had no permission to run; every other line is unchanged (TASK-366) (#633)

### Chores
- **config:** the `SYG_STABLE_PROMPT` row says session-start swaps the security line for a fixed pointer (not "skips" it) and names the omitted lines (#625 review low) (#633)

### Tests
- **session-start.probe.sh:** per line, a present row without `SYG_STABLE_PROMPT` and an absent row with it; a compact row, a row keeping the Model posture line, and a `SYG_STABLE_PROMPT=0` row (TASK-366) (#633)

## 0.3.285 - 2026-12-07

### Bug Fixes
- **claude-role:** a `--handoff` file whose first line is another `## ` heading (`## Status`, `## Handoff:`) fails again with "must start with a `## Handoff` heading", naming that line, instead of getting a heading added and failing as a second section (0.3.284 regression); a second file after `--handoff` gets the unknown-argument message instead of the file hint (#631 review) (#632)

### Improvements
- **session-extract:** a queued message identical to the next user turn (a headless `-p` prompt, logged both ways) is written to the owner lens once, and the count line ends `, N repeats dropped`; a streaming first pass keeps the in-memory pass small on large session logs (TASK-81) (#632)

### Tests
- **session-extract.probe.sh:** rows for the dropped repeat, a different queued message kept, the count line, and `--since` filtering before the repeat check (#632)
- **claude-role.probe.sh:** the added-heading row checks the exit code; rows for a wrong first heading (role file left unchanged) and a second file after `--handoff` (#631 review) (#632)

## 0.3.284 - 2026-12-07

### Bug Fixes
- **claude-role:** `--set --handoff FILE` now adds a missing `## Handoff` heading instead of refusing, and `--set FILE` (a handoff file given positionally) exits 2 with the corrected `--set --handoff 'FILE'` command instead of a usage dump (TASK-95) (#631)
- **claude-role:** a handoff file's leading blank lines are dropped, so one that opens blank and then `## Handoff` keeps its own heading instead of failing as a second section; the positional-file fix line names `--stamp` when that is the verb given (#631 review) (#631)

### Improvements
- **claude-role:** the `--stamp` usage says fenced and filler bullets (`- none`) under `## Next` are skipped to the next real one (#578 carried low) (#631)

### Chores
- **ci:** bump anthropics/claude-code-action from 1.0.290 to 1.0.294 (#630)

### Tests
- **claude-role.probe.sh:** rows for the added heading, the positional-file fix line (under `--set` and `--stamp`), a blank-led handoff file and an unchanged unknown-argument message; the `--stamp` usage row reuses the captured `--help` output and pins the skipped-bullets line (#578 carried nit) (#631)

## 0.3.283 - 2026-12-07

### Bug Fixes
- **lossy-pipe-guard:** the suite rule's help/version exemption (0.3.282) now applies only when the stage itself names a flag-honouring runner and no `.probe.sh` script, so `x.probe.sh --help | tail` (which runs the whole probe) and a span-carried suite beside `--version` block again (#628 review lows 1-2) (#629)

### Tests
- **lossy-pipe-guard.probe.sh:** three suite rows: a probe script with `--help` and a span-carried suite with `--version` stay blocked (both red on 0.3.282), and `run-probes.sh --help | head` passes (#629)

## 0.3.282 - 2026-12-07

### Bug Fixes
- **pr-body-ref-gate:** the `--check` claim-scan block no longer promises that an unchanged retry proceeds (`--check` never acks a body); it says to cite or hedge each line and check again, and hook-mode text is unchanged (TASK-274) (#628)
- **lossy-pipe-guard:** a suite runner's `--help`, `-h` or `--version` read piped to a filter no longer blocks as a suite run; a real suite run piped to head/tail/sed still does (TASK-103) (#628)

### Improvements
- **lossy-pipe-guard:** the state-command block banner names quoting as the way to make a prose mention of a listed token inert (#559 carried low) (#628)

### Tests
- **lossy-pipe-guard.probe.sh:** the NBSP dead-token row now passes the bash fast path, so it pins the python split; a `\s+` split mutant turns it red (#559 carried low) (#628)

## 0.3.281 - 2026-12-07

### Bug Fixes
- **claude-review (automerge):** the job reads the PR's live head commit before the up-to-40-minute checks wait: a head that moved past the reviewed commit ends the run green without merging (the new head's own run decides), and an empty head read fails the job; the draft step writes `ready=false` on its non-ready paths and the job's `merged` output reads `false` when a green run does not merge (TASK-54) (#627)

### Tests
- **review-workflow-draft.probe.sh:** pin `ready=false` on a draft, the head step's place between the draft read and the wait, and an empty head read going red; each new assertion fails under its own mutant (TASK-54) (#627)

## 0.3.280 - 2026-12-07

### Bug Fixes
- **run.sh:** event mode feeds the payload to its hook-selection `jq` from a here-string instead of a `printf` pipe, so an unparsable `hooks.json` no longer races into a `printf: Broken pipe` stderr line; a 1 MB-payload probe case with SIGPIPE ignored fails on the old form every run (TASK-51) (#626)
- **run.sh:** cap `SYG_EVENT_HOOK_TIMEOUT` at 600 s so a large knob value cannot outlast the dispatcher's 615 s `hooks.json` timeout, and an overlong value no longer prints a `test` "integer expected" error (#599 carried low) (#626)

### Tests
- **run.probe.sh:** skip the unreadable-`events.json` case when running as root, where a mode-000 file stays readable (#599 carried low) (#626)

## 0.3.279 - 2026-12-07

### Features
- **claude-usage:** add `--session-start`, the SessionStart-hook form of the bare line; under the new `SYG_STABLE_PROMPT=1` knob it prints one fixed line before any cache read, fetch or logging, so lanes whose prompt cache needs a byte-identical prefix keep it; `session-start` likewise skips the live security-sweep line for a fixed pointer line, and drops the dead "(inline defaults … apply when unset)" clause from the `SYG_POSTURE_CMD` line (#605 carried low) (TASK-364) (#625). **Install step:** a machine that wires bare `claude-usage` as a SessionStart hook switches that wiring to `claude-usage --session-start` after installing this release; until then the bare line keeps printing live figures.

### Bug Fixes
- **knobs:** `SYG_SECURITY_SWEEP_REPOS` no longer claims `security-sweep` reads it (it never did; only SessionStart passes it on as `--repo` flags), and the stable-prompt security pointer line carries those same flags (#625)

## 0.3.278 - 2026-12-06

### Improvements
- **rules(core):** point hook-backed rules in `rules/core.md` at their 14 enforcing hooks, each pointer scoped to what its hook header says it blocks, and tighten wording while keeping every unenforced clause; started as a ~1 KB slim, but four review rounds restored the cut obligations, so `core.md` ends at `22,631 B` (`+151 B`, headroom `326 B`) (SYG-02, TASK-71) (#623)

## 0.3.277 - 2026-12-06

### Bug Fixes
- **private-term-guard:** narrow command-text scanning via `scrub_home_path_wrappers` in `lib/private_terms.py` to replace only the `$HOME` prefix inside command-position `cd` and global `git -C` directory arguments with `~` (failing closed on unterminated quotes/substitutions, pending heredocs across closing `)`, `RecursionError`, and shallow `$HOME`), cutting 7-day replay blocks from `170/72,096` (`0.24%`) to `33/68,720` (`0.048%`) while keeping non-path hits and outbound payload scans unchanged (TASK-359) (#621)
- **recursive-rm-guard:** resolve single-assignment literal variables in same-command scratch deletes under strict execution-order dominance in `lib/delete_commands.py`, accept unspaced `;`/`&&`/`||`/`|` separators and exact unquoted `2>/dev/null`/`>/dev/null`/`1>/dev/null`/`2>&1` redirects in `plain_command`, name the plain-word rule in the block message, and document known parser limits (TASK-2, TASK-3) (#620)

## 0.3.276 - 2026-12-06

### Bug Fixes
- **delegation:** capture `git log` and `git status` outputs and check exit status before testing `-z` in the manual Transfer fallback block so failing git commands stop instead of passing vacuously, add Transfer probes `T1`–`T9`, and fold carried lows from #601 and #612 across `delegation/SKILL.md`, `core.md`, `CLAUDE.md`, and `tests/delegation-hang-canary.probe.sh` (TASK-357) (#617)
- **session-stalled:** switch compact `Resets in <dur>` scanning to `re.finditer` so earlier prose does not mask a later compact duration, and catch `(OverflowError, ValueError)` on over-long digit runs (>4300 digits) so `--due` fails closed (#618)

### Improvements
- **bin:** extract shared Antigravity (`agy`) presence-lock, `/proc` inspection, SQLite summary DB, and workspace discovery helpers from `session-context` and `session-stalled` into `plugins/seyag/lib/agy_discovery.py` (imported via `python3 -I -B`), add a `flock(LOCK_SH|LOCK_NB)` fallback (`pid=None`) when `/proc/locks` lacks a matching `(st_dev, st_ino)` entry, refine `session-context` `ask_question` call-ID matching and terminal `ERROR`/`CANCELED` status handling, clarify caller-env `SYG_AGY_*` wording in `knobs.tsv`/`docs/config.md`, update `docs/harness-parity.md` (`SYG-14`), and add live headless-filtering and unit probes (TASK-355, folds #590 lows 1–6) (#618)

## 0.3.275 - 2026-12-06

### Breaking Changes
- **session-log:** `session-log stats` now excludes expected non-zero Bash exits (defaults: exit 1 from `grep -c`/`grep -q`/`diff`/`test`/`[`, plus configured `SYG_SESSION_LOG_EXPECTED_EXITS` entries) from `tool_errors`, `err%`, and `## error classes`, reporting them separately under `expected_nonzero` / `## expected non-zero` unless `SYG_SESSION_LOG_EXPECTED_EXITS=off` (#615)

### Features
- **pr-ci-wait:** resolve unambiguous abbreviated commit SHAs (4–39 hex chars) via `git rev-parse --verify --end-of-options <sha>^{commit}`, reject explicit empty `--sha ""`, ref-name collisions, ambiguous prefixes, and non-commit objects with exit 2 and no network calls, and surface local prefix-match hints when a 40-char SHA does not match a local commit (#614)
- **session-log:** add expected non-zero Bash exit bucketing in `session-log stats` with multi-option and value-taking short-flag handling, `|&` pipeline-stage parsing, user-scope `SYG_SESSION_LOG_EXPECTED_EXITS` knob (`knobs.tsv`, `docs/config.md`, `README.md`), updated `session-mining` Step 1b positive control (`tool_errors + expected_nonzero`), and folded `#587` lows (`--role all` `ask_question` dedup, deferred `_agy_workspace_map` after `--since` mtime filter, doc/probe hardening) (#615)

## 0.3.274 - 2026-12-06

### Features
- **doc-lint:** add structural private-memory-reference linting (memory-pointer and wiki-link patterns) with built-in memory-tooling exemptions (`skills/doc-audit/*`, `bin/context-audit`) and `SYG_DOC_LINT_MEMORY_EXCLUDES` env-only knob; skip tracked symlinks and gitlinks uniformly across `*.md`, `*.sh`, and extensionless `#!` scripts, and clean phrasing in `bin/mem-gate` and `README.md` (folds #597 lows) (#610)
- **git-hooks:** enforce `backlog-lint` in `pre-push` when pushed ranges touch `backlog/**` (`SYG_PRE_PUSH_BACKLOG_LINT`, default `1`) by extracting pushed tree blobs in `lib/prepush_backlog.py` without reading working-tree dirt, and document fetch-first ID allocation and manual renumbering in `skills/backlog-md/SKILL.md` (TASK-349) (#611)

### Bug Fixes
- **driver-retire:** replace all four `wait $!` calls after `< <(...)` process substitutions with in-band NUL-delimited exit-code sentinels (no temp files), fixing transient `rc=255` failures on bash 5.2 under parallel load; eliminate two `pipefail` + `grep -q` pipelines; scope the `git >= 2.42` floor to the planning path so `--cancel` works on older git; add failure diagnostics and sentinel/error-propagation probes (TASK-356, folds #507 lows) (#607)
- **hooks:** treat `SYG_ROLE_HEADLESS=1` as headless alongside `CLAUDE_CODE_ENTRYPOINT=sdk-*` in `lib/components.sh` (`SYG_HEADLESS_OFF`), and self-guard direct headless invocations in `context-size-reminder.sh` before writing throttle or `SYG_CONTEXT_BLOCK` markers (#608)
- **worktree-branch-guard:** sanitize derived branch slugs and extract anchored literal regex prefixes for compliant custom-`SYG_WORKTREE_BRANCH_RE` retry names (falling back cleanly for non-prefix patterns), resolve unambiguous `git worktree add` long-option prefixes in `worktree_add.py`, and strip all repo-locating `GIT_*` env vars in `worktree_branch.py` (folds TASK-66) (#609)

### Improvements
- **rules:** update `core.md` (`Subagents by default`) so an automated PR model review job satisfies the required fresh-context review gate when present (recording the deliberate trade-off of dropping the pre-push cross-family preference on automated-PR paths, while keeping local pre-push review required where no automated PR review runs), tighten verbose phrasing across `core.md` (`-483 B` net), and sweep `skills/delegation/SKILL.md`, `skills/review-response/SKILL.md`, and `CLAUDE.md` to match (TASK-358) (#612)

## 0.3.273 - 2026-12-06

### Features
- **config:** add user-scope `SYG_POSTURE_CMD` knob advertised at `SessionStart` (`startup`, `clear`, `compact`; literal print, never evaluated, rejects empty/whitespace/CR/newline) for machine-local model roles, tier splits, and spend thresholds, documented in `knobs.tsv`, `docs/config.md`, and `README.md` (#605)

### Bug Fixes
- **queued-message-receipt:** simulate `queue-operation` (`enqueue`/`dequeue`/`remove`/`popAll`) and emit receipts only for delivered user messages, advancing state by delivery timestamp so still-pending queued messages are never excerpted prematurely (#602)
- **replay-hook:** deliver hook payloads via a per-call scratch file (`run_hook()`) instead of a pipe under `pipefail` in `tests/replay-hook.sh`, preventing `SIGPIPE` (`rc=141`) false blocks when early-exit hooks close stdin before writes complete (TASK-38) (#603)

### Improvements
- **rules:** replace private-memory pointers across `core.md`, `driver-choice`, `delegation`, `going-public`, and `upstream-submission-guard.sh` with inline generic defaults plus `SYG_POSTURE_CMD`/`SYG_PRIVATE_TERMS_FILE`, and add a harness-neutral deferred-tool lookup clause (`Claude Code: ToolSearch select:<name>`) in `core.md` (#605)
- **upstream-submission-guard:** fold standing upstream-submission rulings (hostile-project security-only stance and filing owner-approved drafts verbatim) into both `--check` and hook block stderr (#605)
- **skills:** add `council` in-session model-ID verification rule (`list_models` or server default), `session-mining` scratch-dir naming and `LOOKUP` -> `DISCOVERABILITY` signal, and `testing-discipline` scanner-safe fixture-secret rules and clean one-commit PR remedy (#604)
- **delegation:** add `### Hang canaries` portable process-group kill recipe (`set -m`, `kill -KILL -- -$p`, timer cleanup) with `tests/delegation-hang-canary.probe.sh`, harden Step 0 self-heal against vacuous passes on failing `git status`/`git log`, and fold carried wording lows across `delegation`, `pr-monitoring`, and `review-response` (#601)

## 0.3.272 - 2026-12-06

### Breaking Changes
- **hooks:** untimed hooks in consolidated events (`SessionStart`, `UserPromptSubmit`, `PreToolUse`, `Stop`) now run under `SYG_EVENT_HOOK_TIMEOUT` (default 45 s) rather than Claude Code's default hook timeout, and non-fail-closed exit-1 hook failures are suppressed when `run.sh --event` merges hook outputs (#599)

### Features
- **hooks:** consolidate multi-hook events (`SessionStart`, `UserPromptSubmit`, `PreToolUse` with `onFailure: "block"`, `Stop`) in `hooks.json` onto `run.sh --event <EventName>` (`timeout: 615`, 50 -> 8 entries) backed by `events.json`, with per-hook timeouts (`<= 86400` s) exported as `SYG_HOOK_TIMEOUT_SECONDS` and fail-closed `PreToolUse` on manifest errors (TASK-344 Phase 1) (#599)
- **doc-lint:** widen narration scan to regular extensionless tracked `#!` scripts alongside `*.md` and `*.sh` (skipping symlinks, gitlinks, dotfiles, binaries, and non-shebang files) (TASK-354) (#597)

### Bug Fixes
- **claude-role:** harden `--list` against relative `name=value` paths and check-to-open vanished-file races in its single `awk` pass (TASK-198), and normalize relative `{path}` values in `preamble()` so `--size --file` and write verbs match SessionStart (TASK-105) (#598)
- **quoted-cmdsub-guard:** drop boolean `-e`/`--editor` from value-taking `gh` flags via per-`(subcommand, verb)` `GH_SPECS` with short-flag cluster parsing, scan `git commit --trailer`, widen `gh` targets (`pr review|merge|close`, `issue close`, `release create|edit`), and combine `jq` calls (#596)
- **mutation-canary:** widen default `--fail-pattern` from `^FAIL(:|  )` to `^FAIL(:|  | \[)` so column-0 `FAIL [...]` probe failures register as `CAUGHT`, and avoid bumping target mtimes on live never-mutated exits (TASK-325) (#595)

### Improvements
- **hooks:** emit merged hook stderr before dispatcher notes in `run.sh --harness agy` exit-0 output to match Claude mode ordering (#599)
- **doc-lint:** switch NUL detection to single-pass `tr -dc '\0' | wc -c`, preserve caller `--root` in errors, retire the temporary `R6` hooks carve-out, and add `R-subdir`/`R-symlink-root` probes (#597)

## 0.3.271 - 2026-12-06

### Features
- **claude-role:** stamp bare YAML marker `syg_role: true` at the `role:` line's indentation on every write path for confirmed role files, and add `--migrate [--dry-run] [--file F]` to stamp existing role files atomically without altering timestamps, line endings, permissions, or body sections (TASK-348 Phase 1, additive) (#593)
- **driver-clone:** include `syg_role: true` in newly generated lane role file stubs (TASK-348 Phase 1) (#593)
- **session-context:** native Antigravity (`agy`) session discovery from held presence locks (`SYG_AGY_PRESENCE_DIR`), bounded tail token/model/status parsing (`SYG_AGY_BRAIN_DIR`, `SYG_AGY_SUMMARIES_DB`), `SYG_SESSION_CONTEXT_THRESHOLD_AGY` (default 150000), and `SYG_SESSION_CONTEXT_EXTRA_CMD` deduplication by `sessionId` (#590)
- **session-stalled:** native Antigravity (`agy`) `--file` and live presence-lock stall detection (`ERROR_MESSAGE` and `PLANNER_RESPONSE` `status == ERROR`), `agy` error classification, and compact relative `Resets in <dur>` parsing (#590)

### Improvements
- **claude-role:** factor soft/hard Handoff trim loops into `trim_oldest`, clarify soft-target warning wording (`no archivable stamped Handoff notes`), and expand soft-target archive probe coverage (#593)
- **hooks:** remove remaining third-person owner-narration pronoun findings in `plugins/seyag/hooks/`, update `going-public/SKILL.md` scope, and bring `doc-lint` to 0/90 files green (#591)
- **hooks:** add `SYG-14` (`session-context`/`session-stalled`) to `docs/harness-parity.md`, add `SYG_SESSION_ID` -> `ANTIGRAVITY_CONVERSATION_ID` fallback in `agy_adapter.py`, forward `RC=0` hook stderr in `run.sh --harness agy`, and add the `parity-matrix-lint` row and `--harness agy` contract details to `README.md` (#592)

## 0.3.270 - 2026-12-05

### Features
- **quoted-cmdsub-guard:** PreToolUse (`Bash`) hook blocking unescaped backticks and `$(...)` inside double-quoted message arguments to `git commit`, `gh pr|issue create|comment|edit`, `claude-role`, and extra basenames listed in `SYG_QUOTED_CMDSUB_CMDS`, while exempting single-quoted spans, backslash escapes, canonical `$(cat <<'DELIM')` heredocs, bare static single-quoted `$(printf ...)`, and bare read-only `$(date ...)` (bypass `SYG_ALLOW_QUOTED_CMDSUB=1`; component `quoted-cmdsub` in `full` and `guards` profiles) (#588)
- **hooks:** generic Antigravity (`agy`) harness adapter (`plugins/seyag/hooks/lib/agy_adapter.py`) and `run.sh --harness agy --only/--exclude` event filtering so portable Bash hooks run across both Claude Code and `agy` (#585)
- **parity-matrix-lint:** harness parity matrix linter (`plugins/seyag/bin/parity-matrix-lint`), 13-row `docs/harness-parity.md` matrix tracking Claude Code / `agy` parity across hooks, rules, skills, and bins, and CI `Probes/parity-drift` enforcement reading the live PR body via `gh pr view` (#586)
- **session-log:** Antigravity (`agy`) transcript search in `session-log grep` under `SYG_AGY_BRAIN_DIR` with `--no-agy`, `SYG_AGY_SUMMARIES_DB`, `ask_question` matching, and `CLAUDE_PROJECTS_DIR` hermeticity (#587)
- **claude-role:** soft size budget (`SYG_ROLE_SOFT_TARGET`) for `--set` so role files auto-archive older stamped Handoff notes ahead of the 10,000-char session-start render cap (TASK-347) (#581)

### Improvements
- **doc-lint:** widen the narration scan to tracked `*.sh` files, exclude `*.probe.sh`, scope self-exclusion to the running script, harden `--root`, and reject NUL-bearing `.sh` files (#579)
- **rules:** cross-vendor harness parity across `plugins/seyag/rules/core.md` and six skills (`doc-audit`, `driver-choice`, `going-public`, `session-mining`, `testing-discipline`, `usage-audit`) so guidance applies across Claude Code and `agy` (#582)
- **skills:** cross-vendor harness parity and carried-low folds across `delegation`, `pr-monitoring`, and `review-response` (#584)
- **bin:** cross-vendor harness parity for `scratch-dir`, `relay-ruling`, and `driver-clone` (#583)

## 0.3.269 - 2026-12-04

### Features
- **claude-role:** `--stamp` derives status from the file's first `## Next` bullet (TASK-350) — checkpoint without hand-composed status: `- ` and padding strip both ends, a trailing `(added YYYY-MM-DD)` tag drops (`(due …)` suffixes and bold markers stay), cut at 120 chars on a whitespace boundary with `…`; refuses before any write when there is no derivable first bullet (stderr names `claude-role --set status=…` as the fallback), when `--stamp` combines with an explicit `status=`, or when `--holds TEXT` lands beside `holds=` (#577)

### Improvements
- **claude-role:** the default preamble's checkpoint bullet leads with `--stamp` and keeps `--set status=` as the non-Next fallback, and stays generic — no backup wiring in the default (a probe pins the absence; the owner's periodic-backup note lives in `SYG_ROLE_PREAMBLE_FILE`) (#577)
- **claude-role:** the `--stamp` usage documents the `(added …)` strip and the first-line-only derivation — wrapped continuation lines are not joined and only `- ` bullets count (#578)
- **statusline:** the zai segment reads the zai-usage cache directly on warm ticks instead of forking `zai-usage` on every render — the same detached refresh only runs when the cache is stale or missing (#576)

## 0.3.268 - 2026-12-03

### Features
- **doc-lint:** owner-narration scan for tracked `*.md` (TASK-342 part B) — word-bounded gendered pronouns including self-forms per line, `path:line:word` findings with a summary count; built-in excludes (CHANGELOG*, backlog/**, tests/**, CLAUDE.md, generated-marker first-5-lines); `SYG_DOC_LINT_EXCLUDES` adds globs, `SYG_DOC_LINT=0` disables; listing failures and NUL-bearing files exit 2 so a scan that could not see never passes silently (#574)

### Improvements
- **claude-usage:** a pre-tap burn pair waives the z.ai `--ok` 5h gate (TASK-339) — the burn-pair reading anchors on the last tap instead, and the gates-file mention of the pre-tap LANE knob is allowlisted in config-env (r1) (#571)
- **claude-usage:** the pre-tap token renders as ISO or the raw epoch rather than failing on either shape (TASK-339 round 2) (#571)
- **rules:** the always-loaded rules, README and six skill docs address a generic reader instead of narrating a specific person (TASK-342 part A) — gendered pronouns 81 → 0 across the in-scope set (README, core.md, skills, publish-gate hook pair); the public-docs writing standard (voice, scope, portability, redirect) ships in going-public; review-round restorations of four meanings the rewrite dropped: "not a stopping point", "both", a generic git-remotes secrets example (the vendor webhook example stays dropped), and voice-dictated wording (#573)

### Tests
- **publish-gate:** blocked-message wording follows the skills' "or runs the command themselves" form; the probe's expectation rows re-pinned in the same diff, all cases pass (#573)
- **doc-lint:** probe rows R1–R9 pin the scan red-first; knobs.tsv +2 envonly rows; docs/config.md regenerated (#574)

## 0.3.267 - 2026-12-03

### Bug Fixes
- **safe-worktree-clean:** check 5 judges a collapsed wholly-ignored directory (git `--ignored=matching` emits it as one entry) by enumerating its contents, so per-path regenerable declarations under it work; a failed `find` or `sort` is a fail-safe hold, and collapsed-entry hold messages name the first failing inner path (#570)
- **safe-worktree-clean:** cache-named collapsed entries (`node_modules/` and friends) pass as a whole again, without enumerating their contents — the directory branch initially cost one `git` subprocess per inner file per level (measured 0.34s → 16.6s → 0.53s on a 400-file fixture); the inner cache walk also checks ancestor leaf names before spawning `git check-ignore` (#570)
- **claude-usage:** the gates file is refused when it is not owned by the current user, is group- or world-writable, or cannot be inspected — fail-closed, symlinks judged by target mode; bare-relative paths are anchored to `./` so the mode checks and the execution see the same file (#569)

### Improvements
- **claude-usage:** the file-set `_CMD` fallback is documented precisely — a failed `_CMD` falls back to the file's own static when it prints one, else the default, never the env static — in the bin header, the slot-rule comment, and the `CLAUDE_USAGE_GATES_FILE` knobs row (#569)

### Tests
- **safe-worktree-clean:** the regen2 fixture grows to twelve rows — declared-subtree pass, undeclared-inner hold, empty directory, entry-level dir-glob, ancestor-glob depth, template match/mismatch, cache-named ancestor, fifo+symlink content model, cache-named whole-entry pass, unreadable-inner-directory gitfile-guard precedence, collapsed-entry hold messages pinned (#570)
- **claude-usage:** nine gates-file rows over the 377 baseline (386 ok / 0 FAIL, red-first at `98792d6`) — refusal modes, symlink targets, skip-preserves-env, inspection-failure find-shim with marker assert, exit-7 fallback pairings, bare-relative end-to-end (#569)

## 0.3.266 - 2026-12-03

### Breaking Changes
- **handoff-pick-check:** `SYG_HANDOFF_CMDS` patterns match the unwrapped argv join when the command parses (TASK-108) — runner prefixes (sudo/env/xargs/parallel/watch), quoting and env-assignment prefixes are stripped before the regex runs, so patterns anchored on runner prefixes or embedded quotes stop matching; raw text stays the fallback where the strict reader refuses, and quoted bodies that never parsed keep not counting (#567)
- **handoff-pick-check:** `SYG_HANDOFF_SECTIONS` default narrows from `(?:Handoff|Next)` to `^##[ \t]*Handoff\b` (TASK-151) — a Next-only write no longer counts as a handoff write; restore the old shape with an explicit `SYG_HANDOFF_SECTIONS` override (#567)

### Features
- **handoff-pick-check:** next-unit trigger (TASK-121) — a closing that names the next unit blocks a pick-less `/clear`/`/compact` once; `.next-owed` mirrors `.prose-owed`'s four cancels (`compact_boundary` cancel pinned by probe case 21e); component `next-unit` under `@profile full`; `SYG_NEXT_UNIT_RE` override (#567)
- **handoff-pick-check:** closing-tail pick counting (TASK-181) — `turn_scan.tail_command_argvs()`: quote-tagged view of the heredoc-stripped command split at the last top-level `;|&&`, refusing `$(`/backtick/process-substitution/unbalanced quotes and wrapper basenames (bash/sh/zsh/dash/ksh/eval plus runner-stripped xargs/parallel/watch; identity runners pass), wired as the emitter fallback after `command_argvs()` (#567)
- **local-suite-guard:** `SYG_LOCAL_SUITE_SELECTION_FLAGS` extends the built-in selector set with a repo's own runner's subset flags (TASK-336) — colon/comma/whitespace-separated, matched by flag name with `=value` forms normalized on both sides; unset/empty leaves the built-ins byte-identical; `--shard I/1` exception, adoption gating and the block message untouched (#566)
- **api-credit:** live-cache idents via fixed-label HMAC-SHA256 (TASK-201) — truthful ident rationale and probe `cache_ident()` dedupe folded in (#555)
- **backlog-lint:** refuse Deferred tasks carrying priority high, with the backlog-md skill convention updated (owner ruling 2026-12-03); new knob row and probe rows (#564)

### Bug Fixes
- **handoff-pick-check:** prose-pick reads the shared `closing_text()` view (TASK-271) — a pick in mid-turn narration followed by more tool calls no longer counts; a pick in the actual closing does; the shared `turn_scan` import costs ~35-40 ms per invocation (probe 34→49-75 s), accepted with numbers (#567)

### Chores
- **cloud-guard:** re-vendor cloud-gate + cloud-guard from the canonical upstream as a fresh-only implementation (/clear judged); the vendoring instruction line restored and the fresh-only gate's week == wind_down_pct equality boundary pinned (repo-local, not part of the installed plugin) (#563, #565)

### Tests
- **context-block-gate:** the probe's case 9 stamps the done marker out-of-band — two rapid marker writes can land identical mtime stamps (one kernel tick) that read as not-newer and left the gate armed; the hook header's bound note is corrected; content-epoch comparison follow-up filed as TASK-338 (#567)
- **release-notes-check:** the path listing is core.quotePath-immune — git quotes a non-ASCII backlog filename (an em dash in a task slug) by default, and the quote-prefixed line escaped the literal `backlog/*` exemption match, failing the check as a code commit with no PR; probe row pins the shape (#568)

## 0.3.265 - 2026-12-03

### Features
- **lossy-pipe-guard:** rule 1 widens to project-listed state-changing non-git commands — `SYG_LOSSY_PIPE_STATE_CMDS`, a whitespace-separated token list (space/tab/newline separators matching the pre-filter; off when unset or empty), treats a listed word's piped output like `git commit`/`git push`: any filter blocks, with its own banner; token matching mirrors the gh wrappers (exact word boundaries, case-insensitive, anywhere in the stage, span scan covered); documented accepted over-blocks (unquoted prose mentions beside a filtered pipeline, one-character tokens colliding with the quote placeholder); probe 228 green, including whitespace-only-list and banner exit-2 pins (#559)

### Bug Fixes
- **delegation step-0:** the self-heal block stops deliberately (fail-closed) when a filled `WT` names a non-repo directory and when it runs outside any repo — both states previously failed closed by accident while printing git fatal noise; new probe cases pin both STOPs, the noise absence, and `set -e` safety (#560)

## 0.3.264 - 2026-12-02

### Features
- **local-suite-guard:** new PreToolUse hook: in a repo that adopted cloud-first tests — the presence of `.claude/cloud/suite.md` above the runner's repo root is the adoption — full local suite runs and long-job-style `run` payloads are refused so the suite goes through the repo's cloud entry point; named probes stay local; `CLAUDE_CODE_REMOTE=true` (a Claude Code cloud session) is exempt, `SYG_ALLOW_LOCAL_FULL_SUITE=1` bypasses for a cloud outage, the guard owns the `local-suite` component, and the job-runner set follows `SYG_LONG_JOB_CMD` plus `SYG_LOCAL_SUITE_JOB_WRAPPERS` (#556)

## 0.3.263 - 2026-12-02

### Bug Fixes
- **heredoc-edit-guard:** the bypass regex accepts `VAR=1;` / `export VAR=1;` statement forms — the trailing anchor widens to whitespace/`;`/`&`/`|`/end with an optional `export ` joining the prefix, unblocking the four statement forms the TASK-275 replay hit while following the documented contract; a mid-string mention of the bare statement literal still blocks, and a string quoting the full `export VAR=1;` statement still bypasses (documented, deliberately accepted residual, probe-pinned); probe gains 10 rows (85 green), README/docs/knobs.tsv synced (#557)

## 0.3.262 - 2026-12-02

### Features
- **python-heredoc-edit-guard:** catch a script file written then run — a heredoc/redirect writing a .py/.mjs/.js/.cjs/.pl file that an interpreter runs later in the same command now goes through the read-modify-write check on the heredoc body, and a later-command interpreter run of an existing `/tmp`/`$TMPDIR` script is checked on its file content (fd handoff, 262144-byte cap, fail-open); same-command-written paths are skipped so a stale disk file cannot block, `$TMPDIR`/`${TMPDIR}` literals expand when TMPDIR is set, the extraction helper builds lazily so ordinary commands pay no fork, and the probe gained hermetic fixture paths plus the new shapes (74 rows) (#551)

### Bug Fixes
- **delegation step-0:** pin THE unit worktree — the self-heal block matches `worktree-agent-<x>` by absolute path, stops fail-closed on a missing or mismatched tree (a worker can no longer heal a sibling worktree or nest one inside it), and falls back to a linked-worktree check when the path is unknown; folds #518's three carried lows (#550)

### Improvements
- **implementer contract:** never `git worktree add`/`git worktree remove` — worktree creation and removal are the driver's job, and the delegation step-0 block's stop on a missing or mismatched unit worktree is a report, not something to fix in the tree (TASK-326 forward) (#548)

### Tests
- **delegation-step0 probe:** pin the pipe-early-exit lint conformance hermetically, so the block's early-exit contract stays pinned independent of any repo layout (TASK-326) (#550)
- **probe-durations.tsv:** refresh from a serial cloud run — 149 rows, serial total 1951s → 1307s (−33%), `--shard` balancing now weights by cloud-VM-proven numbers (ft8) (#549)

## 0.3.261 - 2026-12-02

### Improvements
- **probe-red-check:** recognize the `FAIL [` assertion-detail bracket family (35 probe files) so a healthy red no longer reads INCONCLUSIVE — the deliberate TASK-155 carve — and `--both` carries the base rc with labeled per-side evidence blocks; the per-probe summary line now inserts `(rc N)` before ` | here`, so external exact-matchers of the old shape need updating (#545)

### Tests
- **classifier-ledger probe:** FAIL diagnostics now print the last captured RC and the first 200 chars of OUT alongside the failing assertion (#544)
- **run-probes:** the run fails when the suite leaves new untracked root dirs at the repo root — the TASK-195 recurrence catcher (`SYG_PROBE_POLLUTION_CHECK=0` disables; `-j 1` bisects the polluter; runner probe gains fires/pre-existing/opt-out cases) (#546)

## 0.3.260 - 2026-12-02

### Features
- **split-scout:** add `plugins/seyag/bin/split-scout` to rank directory trees as split candidates from size, first-parent windowed churn, co-change coupling/hidden units, optional import fan-in/fan-out (`--import-graph`), and junk-drawer signals with covered-mass nesting collapse and `--now` clock determinism (TASK-8) (#539)
- **hooks:** fail the 9 ruled PreToolUse security guards closed on hook timeout or crash — `onFailure: "block"` on `recursive-rm-guard`, `upstream-submission-guard`, `publish-gate`, `session-url-gate`, `private-term-guard`, `push-tree-guard`, `env-print-guard`, `pr-merge-review-check`, and `pr-body-ref-gate` (requires Claude Code >= 2.1.295; verified on host 2.1.334); `run.sh` converts rc 124/137 and other non-0/non-2 crashes of fail-closed hooks to exit-2 blocks, with `SYG_FAIL_CLOSED_HOOKS` overriding per hook in single-hook mode (`""`/`none` disables all); `private-term-guard`/`session-url-gate` propagate Python crashes so they block, and `session-url-gate` pins `timeout: 600` (TASK-304) (#540)
- **git-hooks:** wire `syg_config_env` into `plugins/seyag/git-hooks/pre-push` so user `config.toml` can arm `SYG_PRIVATE_TERMS_FILE`/`SYG_PRIVATE_TERMS_MATCH_SECONDS` on terminal pushes with loader exports confined to the scan subshell; project scope is granted only where the toplevel verifiably resolves to the git dir, and an unreadable configured terms path warns and falls back to the global `seyag.privateTermsFile` (TASK-323) (#542)

### Bug Fixes
- **handoff-pick-check:** catch direct present-tense prose picks (`pick`/`recommendation is|stays`, `I recommend|suggest`, `<tok> is my|the pick`) and widened `My`/`The`/`Boundary pick:` labels bound to the `/clear`|`/compact` token, with rationale-scoped future/conditional vetoes and no match on hyphenated paths like `/clear-cache`; align `session-start`'s `SYG_PICK_CMD` match to the same ASCII-whitespace check (TASK-309, folds `#378`) (#538)
- **config env leaks:** stop command-wrapping bins (`gate-lock`, `gate-sandbox`, `worker-sandbox`, `long-job`, `suite-time`, `shellcheck-gate`) from leaking user `config.toml` keys into wrapped child environments; each wrapper now loads only its own knobs into unexported variables with `allexport`/`SYG_CONFIG` guards, `gate-sandbox` forwards `SYG_GATE_SANDBOX_ENV`/`_RO_BINDS` only when caller-set, and `(cfg-noleak)` probes pin the boundary (TASK-324) (#541)

### Improvements
- **design-boulder:** add a `split-scout` trigger to the grounding step (#543)

### Tests
- **handoff-pick-check, session-start probes:** add 37 prose-pick regression cases (direct declarations, rationale scoping, widened-label ownership, negations, questions, hyphenated tokens) and pin the ASCII-whitespace check with U+2003 cases under `LC_ALL` variants (#538)
- **split-scout (new):** add standalone hermetic probe `tests/split-scout.probe.sh` (52 assertions across 22 cases) covering the five signals, nesting collapse, skewed/merge/mass/future renames, strict git parsing and `HEAD` verification, and table/`--json` contracts (#539)
- **hooks probes:** add 18 fail-closed cases to `run.probe.sh` (rc 124/137, crash with/without stderr, merge order, `jq`-merge fallback, `SYG_FAIL_CLOSED_HOOKS` overrides), pin the 9-hook `onFailure` parity with dropped/invalid mutants in `hook-wiring`, add `SYG_FAIL_CLOSED_HOOKS` to config-env `R4_REQ` + a `(p2b)` project-scope refusal case, pin the `session-url-gate` timeout parity + crash propagation, and add private-term-guard disarm and unarmed `_log_patch` probes (folds `#506` low 1, `#517` lows 1–4) (#540)
- **git-hooks probe:** add `SYG_CONFIG=0` host isolation and 9 config cases (arming/control, empty-env precedence, project path-knob refusal, repo time box, bare/non-bare `--git-dir` isolation, chained-hook invariant, stale-path fallback, linked-worktree grant); rename the fixture template and capture its build stderr in FAIL lines (#542)

## 0.3.259 - 2026-12-02

### Breaking Changes
- **config-env:** mark 13 sandbox, host-resource, and billing-cap knobs `host`-only in `plugins/seyag/config/knobs.tsv` (`SYG_GATE_SANDBOX_{ENV,PROFILE,TREE,WALL}`, `SYG_WORKER_SANDBOX_{ENV,TREE,WALL}`, `SYG_GATE_LOCK_CLASS`, `SYG_GATE_LOCK_PEAK_MB`, `SYG_SHELLCHECK_CHUNK`, `SYG_SHELLCHECK_PEAK_MB`, `SYG_MEM_PRESSURE_MAX_BYTES`, and `SYG_EXTRA_USAGE_BUDGET_USD`; rendered `user only` in `docs/config.md`), so a repo's project `.claude/seyag.toml` can no longer set them (the loader warns and ignores the line; set them in the environment or user `config.toml`) (TASK-42) (#536)

### Features
- **config-env, bin:** wire absolute-path-guarded `syg_config_env` loading into all 15 remaining `scope=user`-reading bash bins under `plugins/seyag/bin/` (`gate-lock`, `gate-sandbox` including `--print-wall`, `load-gate`, `mem-gate`, `mem-pressure-log`, `mem-watch`, `plugin-release-check`, `pr-open`, `removed-identifier-sweep` scoped to the repo's worktree `CLAUDE_PROJECT_DIR`, `seyag-git-hooks`, `shellcheck-gate`, `statusline` falling back to absolute JSON `cwd`, `week-burn-window`, `worker-sandbox`, and `worker-tree-check`) and sweep the stale comment in `claude-usage` (TASK-42) (#536)
- **fixup-push:** in `squash` mode, accept `amend!` commits with a non-empty replacement message body (including `--fixup=amend:` and `--fixup=reword:`) and `fixup! amend!` chains, refusing bodyless/whitespace-only `amend!` and orphan `fixup! amend!`; prove same-base `reworded` and locally `squashed` shapes (including single-commit full folds of `>= 2` remote commits); support `--resolved` for same-base cross-commit fixup conflicts (printing `fixup-push: resolved, re-review: <path>` for differing intermediate-commit paths); print executable `fixup-push: manual:` commands with pinned editors to stderr on `squash!`, bodyless `amend!`, and conflicting-autosquash refusals; update `README.md` and the `review-response` skill (TASK-85) (#534)

### Improvements
- **long-job:** `--heavy` now also drops `-p AllowedCPUs` and `-p StartupAllowedCPUs` (with the existing ignore note) alongside `CPUWeight`, `StartupCPUWeight`, `CPUShares`, `StartupCPUShares`, and `CPUQuota`; list `AllowedCPUs`/`StartupAllowedCPUs` and `SYG_LONG_JOB_AS` in `README.md` (TASK-197) (#535)
- **shellcheck-gate:** update `SYG_SHELLCHECK_PEAK_MB` default from `874` to `981` (measured across 255 scripts with `-x` in 20-script chunks) and clarify `SYG_SHELLCHECK_CHUNK` prose across `shellcheck-gate`, `knobs.tsv`, `docs/config.md`, and `README.md` so it states chunking caps scripts per invocation and cross-file accumulation under the light lock rather than bounding a single large script's RSS (TASK-30) (#533)

### Tests
- **claude-role, shellcheck-gate probes:** split `tests/claude-role.probe.sh` into `tests/claude-role.probe.sh` and `tests/claude-role-archive.probe.sh` (bringing the observed 20-script `shellcheck -x` chunk peak under 1 GB), update `tests/probe-durations.tsv`, and update `tests/shellcheck-gate.probe.sh` case 18 for the `981` MB default (TASK-30) (#533)
- **config-env, bin probes:** isolate all 15 bin probes with `SYG_CONFIG=0` and add end-to-end `config.toml` / `.claude/seyag.toml` cases (including `host`-knob project-scope refusals and worktree/JSON-`cwd` precedence), plus add `(w2)` bash-bin adoption and `R4_REQ` `host`-knob pins in `tests/config-env.probe.sh` (TASK-42) (#536)
- **fixup-push-shapes (new):** add standalone hermetic probe `tests/fixup-push-shapes.probe.sh` covering `amend!`, `fixup! amend!`, same-base `reworded`/`squashed`/`--resolved`, and `manual:` hints, and fold `#485` cleanup into `tests/fixup-push.probe.sh` (drop redundant post-case undo lines and fail fast on `git update-index -q --refresh`) (TASK-85) (#534)
- **long-job probe:** synchronize the wait-race case on a sentinel handshake after confirming `long-job wait` entered `sleep` (addressing the `-j 4` startup timing race), track and kill background lock-holder and waiter PIDs in both exit traps, widen lock-acquisition polling and tighten Case B's log-wait poll, and assert all seven `--heavy`-dropped CPU properties in S12 (TASK-322, TASK-197) (#535)

## 0.3.258 - 2026-12-02

### Features
- **ask-pretext-guard, ask-command-echo-check, rules:** qualify `!` shell-escape command handoffs as harness-dependent across `core.md`, `going-public`, `session-mining`, and `publish-gate.sh`, and add knob `SYG_HARNESS_SHELL_ESCAPE` (default `1`; set `0` to enable the guard) gating `bang_handoffs_in()` detection in `ask-pretext-guard` (Rule a2) and `ask-command-echo-check` for clients without `!` shell-escape support (TASK-321) (#531)
- **usage-sweep:** add repeatable `--session ID` prefix filter across report, `--points`, and `--by-session` modes (scoping report fields while `--fit` still fits all sessions, and scoping only the `run` estimate under `--probe`), and follow symlinked transcript directories and `.jsonl` files with branch-local inode cycle protection (TASK-319) (#529)

### Bug Fixes
- **gate-sandbox:** treat absent and non-directory intermediate components in `SYG_GATE_SANDBOX_TOOLCHAIN` as absent (draining the remaining suffix lexically and returning 2 so callers skip before `realpath -e` instead of refusing as `unreadable` or relying on version-dependent lexical `..` resolution), keep unsearchable directories and symlink cycles refused as `unreadable`, name the offending child symlink instead of the parent entry in child-symlink refusals, and clarify the missing-tun refusal wording to `is missing or a dangling link` (TASK-13) (#530)
- **usage-sweep:** normalize numeric UTC offsets on `--since`, `--until`, and `--probe` to UTC for filtering and on `--since` for display (`window: since ...Z` and JSON `"since"`, preserving caller endpoint labels in `--probe`), reject malformed or out-of-range CLI timestamps with exit 2, count malformed or non-dict JSONL timestamp records in `unparseable_lines` instead of crashing, and scope `--probe` `run` estimates before global cross-session deduplication so duplicates in excluded sessions cannot undercount selected runs (TASK-319) (#529)

### Improvements
- **worker-tree-check:** factor the duplicated unreadable, >4096-byte (`the entry's <pf> is over 4096 bytes`), and NUL-byte checks shared by `pointer()` and the own-entry `commondir`/`gitdir` loop into `pointer_problem()` so both call sites stay aligned (TASK-13) (#530)

## 0.3.257 - 2026-12-01

### Features
- **claude-role:** check-in and body writes (`status=`, `holds=`, `--note`, `--next`, `--need`, `--need-done`) auto-archive dated stamped Handoff notes older than `SYG_ROLE_NOTE_MAX_AGE_DAYS` days (default `7`; `0` or empty disables) into `archive/<stem>-handoff-archive-<YYYY-MM-DD>.md` before the 10000-unit cap pass, and every write path whose resulting render exceeds 10000 units emits an actionable stderr warning naming the largest sections (TASK-318) (#526)
- **session-start, rules, skills:** scope role files to handoff and queue only (standing rulings and traps move to a linked reference file) and route carried PR review lows to the main checkout's carried-lows file via new knob `SYG_CARRIED_LOWS_FILE` (default `docs/local/next-pr-lows.md`, user + project settable, announced at `SessionStart` resolved to the main checkout root via `git worktree list --porcelain` with path validation); align `doc-audit`, `pr-monitoring`, and `review-response` skills and `README.md` (TASK-318) (#524)

### Bug Fixes
- **price-table, api-credit:** add `claude-fable-5-2` and normalize `anthropic/claude-*` provider-prefixed dotted model IDs (e.g. `anthropic/claude-haiku-5.5` -> `claude-haiku-5-5`, preserving long-prompt rate cards) while leaving non-Claude IDs and `:batch`/`:nitro` variants unstripped (TASK-44) (#525)
- **claude-role, next_due:** tighten closing-fence whitespace check to match CommonMark (`[ \t]` only, rejecting `\f`/`\v`/NBSP), consistent with awk `FENCE_AWK_LIB` (#526)
- **ci (claude-code-review):** check the PR's own changed files via GitHub's paginated PR-files API (validating page/record shapes, renames via `previous_filename`, and failing closed at the 3,000-file API cap) instead of diffing against the default branch's tip, eliminating false-positive self-edit blocks on stale-base PRs (TASK-313) (#527)

### Tests
- **review-workflow-guard (new):** add hermetic fixture probe `tests/review-workflow-guard.probe.sh` pinning the PR-files API check, zero `git` calls, pagination, renames, 2,999/3,000 cap boundaries, and fail-closed error handling under `bash -e` (TASK-313) (#527)

## 0.3.256 - 2026-12-01

### Breaking Changes
- **gate-sandbox:** closes all caller-inherited file descriptors above stderr (`fd > 2`) before entering the sandbox so leaked directory, lock, or socket descriptors cannot cross the boundary regardless of `pasta` version. Callers can no longer pass custom FDs > 2 into sandboxed commands (for example, GNU `make -jN` jobserver FDs are closed and `make` falls back to serial) (TASK-316) (#521)

### Bug Fixes
- **scope-drift:** replaces its three `< <(git ...); wait $!` process-substitution waits with `set +m; shopt -s lastpipe` pipelines and includes the git exit code on `git diff` and `git ls-files` read failures; folds #515 probe lows (TASK-312) (#522)
- **safe-worktree-clean:** superproject `diff`/`status` and inner submodule `status` pass `--ignore-submodules=all` so a symlink replacing a gitlink cannot abort judgement under Git 2.43; `judge_submodules` holds non-directory gitlink paths and checks `HEAD^{commit}` against the recorded gitlink SHA (TASK-316) (#521)

### Improvements
- **delegation, driver-clone:** an area split between parallel drivers prevents live collisions but does not reserve work. While a sibling driver is parked, the running driver takes the work it is blocked on from the sibling's area, records the swap, and hands the area back on resume. The generated Charter carries the same exception, and existing lane role files need the sentence patched by hand (#520)
- **cloud suite:** adopt `.claude/cloud/{setup.sh,step0.md,suite.md}` and document a recorded green cloud run on `cloud-test/*` in `CLAUDE.md` Gate (TASK-316) (#521)

### Tests
- **cloud-setup, gate-sandbox, safe-worktree-clean, portability probes:** add `tests/cloud-setup.probe.sh` and `tests/pid-gone.sh` (zombie-aware `/proc` polling shared by `api-credit`, `mutation-canary`, and `zai-usage`); add `gate-sandbox` FD 9/15 closure probes and `safe-worktree-clean` moved-HEAD/staged/non-directory gitlink fixtures; make `fixup-push`, `session-log`, `statusline` (`C.UTF-8` precheck), and `worker-sandbox` (`AF_INET` fallback) pass 145/145 on Ubuntu 24.04.5 LTS with `SYG_PROBE_REQUIRE_SANDBOX=1` (TASK-316) (#521)

## 0.3.255 - 2026-11-30

### Bug Fixes
- **private-term-guard, session-url-gate:** both now block when a git call they rely on times out, fails to start or is killed, instead of letting the command through unchecked. Each call is capped by the hook's remaining time budget, a circuit breaker skips later calls once one has not answered, and `git log -p` runs under a kill timer in its own process group. session-url-gate gains the "no time budget" block. New knob `SYG_HOOK_GIT_TIMEOUT_SECONDS` (TASK-305) (#517)
- **driver-clone, claude-role:** driver-clone handles empty quoted route/role values and CRLF base role files; claude-role's `--json` readers ignore fenced headings, and `--handoff`/`--note` anchor on the exact `## Next` (TASK-15) (#516)

### Improvements
- **delegation:** the spec template and review brief say up front when a worker or reviewer cannot run Bash; the driver runs every check and the verdict comes back in the final message (TASK-111) (#518)

### Chores
- **ci:** bump anthropics/claude-code-action from 1.0.284 to 1.0.290 (#514)

### Tests
- **scope-drift probe:** FAIL lines print the last run's stderr, so a CI flake leaves its cause visible (TASK-312 step 1) (#515)
- **safe-worktree-clean probes:** the apply-hold probe splits into four files (apply-hold, hold-refs, blast-radius, eligible): the longest takes 35 s under load, down from 108 s. The tool's short usage finds its line by content (TASK-302) (#513)

## 0.3.254 - 2026-11-30

### Tests
- **release-notes-check:** a `--base` run that does not skip now checks through HEAD, so code committed to a release PR after its version-bump commit is checked too; the not-a-release skip runs before the heading check; an empty PR lookup is retried (`SYG_RELEASE_NOTES_RETRIES`, default 2; `SYG_RELEASE_NOTES_RETRY_S`, default 5), and lookup output that is not a number is exit 2 (TASK-311) (#511)

## 0.3.253 - 2026-11-30

### Bug Fixes
- **keys:** a fast, generic systemd-creds failure (`io.systemd.System`, the client-side form of a TPM device timeout) is retried once after `SYG_KEYS_RETRY_S` (new knob, default 1 s); a second one names TPM busy/timed out and points at `journalctl -k`. Specific errors are not retried (TASK-273) (#509)

### Tests
- **release-notes-check (new):** CI's required `probes` check now fails a release whose newest CHANGELOG section omits a PR merged since the previous release, naming the PR. PR numbers come from GitHub's commit→PR association; backlog-, CHANGELOG- and plugin.json-only commits are exempt; it runs on release PRs and on pushes to main, and skips non-releases (TASK-303) (#508)
- **driver-retire probe:** split into four probe files over a shared fixture (65 s → 23 s); folds the #505 review lows: git >= 2.42 is required, and a failed fetch reports its last stderr line with URL userinfo and query strings stripped (TASK-307) (#507)

## 0.3.252 - 2026-11-30

### Features
- **driver-retire (new):** retire a driver-clone lane without losing work. It runs as a dry run with a plan id by default. `--yes` archives with checksums, releases claims through `SYG_TASK_CLAIM_CMD release`, re-checks and trashes through `SYG_DRIVER_RETIRE_TRASH_CMD`, journaled and resumable, with `--cancel` before release. New knobs: `SYG_DRIVER_RETIRE_{TRASH_CMD,ARCHIVE_EXTRA_CMD,REGENERABLE,STATE_DIR}` (TASK-296) (#502)

### Bug Fixes
- **private-term-guard:** the whole check (terms read, item collection, matching) is bounded by the hook's own limit less 3 s and blocks when that runs out; before, only matching was boxed (up to 3600 s), and a guard killed by its outer timeout let the command run unchecked. hooks.json sets the guard's `timeout: 600` explicitly; run.sh event mode passes its per-hook limit as `SYG_HOOK_TIMEOUT_SECONDS`. `seconds_text` no longer prints scientific notation (TASK-299) (#506)
- **driver-retire:** a branch deleted on the remote now counts as on no remote: "commits on no remote" is judged against live remote branch tips (`fetch --no-prune` + `ls-remote --heads`), and a dropped upstream is listed as gone; also #502 review lows (state checksums checked after tar, in-clone worktrees outside `.claude/worktrees` refused, newline names refused, a partial `extra/` moved aside) (TASK-306) (#505)
- **pr-open:** the term-matching time box follows `SYG_PRIVATE_TERMS_MATCH_SECONDS` (was a fixed 5 s), and a late timer can no longer fail the check open (#503)

### Tests
- **private-term-guard probe:** event-mode, slow-collection and no-budget rows; hooks.json timeout pinned to the lib constant; the dup-git check narrowed to prepush_state's lines with a positive control; `_repo_probe` rows for a bare repo, a `.git` dir, a work tree and a non-repo (#506)

## 0.3.251 - 2026-11-29

### Breaking Changes
- **relay-ruling:** `--run CMD --in S (--cwd DIR | --any-cwd)`; `--cwd` prints `cd DIR && eval CMD`, shlex-quoted per part, so the start directory is set by construction. The old `--run 'cd /ABS && CMD'` form and a leading `!` now refuse with migration text: callers move to `--cwd /ABS --run 'CMD'` (TASK-288, TASK-14) (#495)

### Features
- **private-term-guard:** `SYG_PRIVATE_TERMS_MATCH_SECONDS` sets the regex time box (default 5, a positive number at most 3600; anything else falls back to 5) for the guard and the git pre-push scan, through one helper; fractions work (FASTER TESTS 9/N) (#500)
- **change-class:** a `[ledger]` policy table (`paths`, `store_lint`, `allow_delete`, `bypass_rules`) declares a repo's backlog-only direct lane; a new `change-class ledger` subcommand reports it (exit 0 match, 1 no-match, 3 no table, 4 no policy, 5 error); `classify --json` carries the ledger fields, while classify's text output and exit 0 are unchanged. Upgrade order: a copy older than this release reads `[ledger]` as an unknown key (the whole policy goes invalid and CI runs full), so update every copy that reads a policy before adding the table (TASK-295) (#499)

### Improvements
- **railway-ops skill:** release flow, dev-deploy evidence limits, rollback, multi-service layout, static/SPA serving via Railpack Caddy, security headers, custom domains; folded generic deploy practice (TASK-290) (#496)
- **safe-worktree-clean:** a text dry run prints ready-to-run command lines (`apply on the owner's yes for plan <id>: …`, a `scoped dry run first` line when the plan holds commit-carrying trees, `remove the SAFE ones`, `--apply-eligible` when SYG_WORKTREE_ELIGIBLE_REASONS is set, and sweep forms). Argument errors print a short usage; `--dry-run` gets a hint; a bare-name `--only` gets a did-you-mean. pr-closeout passes the new lines through (TASK-94) (#497)
- **backlog-lint:** refuses duplicate task ids; reads the project config from the store root when CLAUDE_PROJECT_DIR is unset; refuses `--store=-X` (TASK-294) (#498)
- **prepush_state:** one `rev-parse` per directory answers both repo and work-tree questions, cached per process with the public flag (FASTER TESTS 9/N) (#500)

### Chores
- **coupling:** scrub two private names from tracked text and add both as coupling-lint tokens (TASK-289, TASK-291) (#493, #494)

### Tests
- **private-term-guard probe:** time-box rows run at 1 s through the new knob; knob table covers fallbacks and the cap; asserts no duplicate git call on the public path (#500)

## 0.3.250 - 2026-11-29

### Features
- **test-tiers:** suffix tier classifier, doc/tier-list sync check and per-package tier report (TASK-283) (#487)

### Improvements
- **claude-usage --posture:** the extra-pass clause follows `--ok`'s extra-usage verdict; it reads `off (<reason>)` unless the extra pass would apply, and under `CLAUDE_USAGE_EXTRA_OK=1` `--posture` may now run `SYG_EXTRA_USAGE_BUDGET_CMD` as `--ok` does (TASK-47) (#488)
- **testing-discipline skill:** test-tiers.md names `test-tiers check` as the tier-table sync guard and `test-tiers classify`/`report` as the suffix-map tools; SKILL.md points at `test-tiers report`; README gains the test-tiers row and the corrected `--posture` extra clause (#487, #488)

### Chores
- **cloud-guard:** vendor the canonical cloud-guard into `.claude/hooks` for this repo's own sessions (repo-local, not part of the installed plugin) with SessionStart/UserPromptSubmit/PreToolUse registrations, no-ops off the VM (TASK-285) (#491)
- **release fold:** TASK-285 Done with its AC naming the canonical upstream at d2887a5e; .claude/hooks/README.md says vendored task IDs point upstream; test-tiers.md's SKILL.md references become relative links (#492)

### Tests
- **fixup-push probe:** resets by snapshot restore (54.0 s → 35.2 s wall at load 8–10) (#485)
- **long-job probe:** shorter timeout/sleep-bound waits (52.5 s → ~30–41 s; mutation canary identical FAIL sets) (#486)
- **git-hooks probe:** copies a one-time template repo per case (CPU 44.9 s → 35.1 s at load 8–12) (#489)
- **probe-durations:** cloud-guard probe row, 16.2 s (median of 3 serial runs at load1 ~10) (#492)

## 0.3.249 - 2026-11-29

### Improvements
- **claude-usage:** new env-only `CLAUDE_USAGE_CMD_TIMEOUT` (default 5) bounds the week-gate helpers and the gates file; a helper that traps TERM is KILLed 1 s after the timeout (#480)
- **delegation skill:** the reviewer brief, for a unit that adds a mode, flag or entry point to an existing pipeline, tells the reviewer to check the mode-contract table (seyag:testing-discipline §5); a missing table or row is a finding (TASK-280) (#482)

### Tests
- **claude-usage probe:** fixed waits cut (floor ~28 s to ~13 s by code reading, not measured), the plan-timeout load flake fixed, the exact helper-timeout argv pinned (FASTER TESTS 7/N) (#480)
- **probe-durations:** serial refresh after #476 and #477; suite sum 1988.7 s to 1853.6 s (#483)

## 0.3.248 - 2026-11-29

### Features
- **testing-discipline skill:** §5 "A new mode into an existing pipeline": the spec or PR carries a mode-contract table (one row per mode-sensitive input and side effect, the new mode's semantics, the pinning test; a reconcile or delete pass always gets a row), at least one real-chain test per new mode shown red at the guarding assertion under a deliberate mutation, and a reviewer check that a missing table or row is a finding (TASK-280) (#481)
- **testing-discipline skill:** new `references/test-tiers.md`: Clemson's five tiers (table between `test-tiers` markers for a later sync guard), which tier suits which logic, "contract" means two parties, the golden-fixture producer/consumer pattern, a primary-guarantee tier list, and property, snapshot, smoke and human-verification kinds, per-tier triggers and a definition of done (TASK-281; the classifier, sync guard and distribution command are TASK-283) (#481)

## 0.3.247 - 2026-11-29

### Improvements
- **security-sweep skill:** an asked dismissal quotes the flagged line and what makes it safe, file:line; an ask "same as #N" quotes both alerts' sink and taint sources and shows that #N's justifying fact still holds, otherwise it is a new alert (#479)
- **backlog-md skill:** the next unit comes from the first non-empty priority bucket sorted by ordinal (the CLI's unfiltered default sorts ordinal first); a changed ordinal is an owner-placed rank (#479)

### Chores
- **CHANGELOG:** the 0.3.246 Tests line no longer claims the unreadable-`.git` row passes on the old code (#479)

## 0.3.246 - 2026-11-29

### Bug Fixes
- **worktree-gitfile-check:** an unreadable `.git` refuses with its own "not readable" reason without also leaking bash's open-error line on stderr (#478)

### Improvements
- **worktree-gitfile-check:** a clean gitfile is judged by one builtin `read -d ''` instead of `wc -c`/`wc -l`/`tr` forks, and rule 3's `dirname`/`basename` calls become parameter expansions; oversize, NUL and unreadable files still take the old path, so every refusal reason is unchanged (execs per call 23 → 7; one call 94–134 → 43–53 ms, 20-call batches; apply-hold probe 100.8 → 86.8 s, means of 3 alternating serial runs) (#478)

### Tests
- **worktree-gitfile-check probe:** rows for NUL-plus-oversize, an exactly-4096-byte file, an unreadable `.git` and an empty nested gitfile, each passing on the old and new code except the unreadable row, which pins the stderr fix (#478)

## 0.3.245 - 2026-11-28

### Improvements
- **safe-worktree-clean:** resolves the seven in-progress-operation paths with one `git rev-parse --git-path` call per tree instead of seven. The batch is trusted only on rc 0 with exactly one line per op, each ending in `/<op>`; anything else runs the old per-op loop, whose messages are unchanged (#477)

### Tests
- **safe-worktree-clean probes:** PM2(f) builds its gh-less PATH with one `ln -s -t` instead of 3,295 forks and fails setup if that call fails. New rows pin the batched fast path (a call-count wrapper: no per-op calls) and its fallback (a 6-line stub and an rc-1 stub with absent paths, both mutation-checked). Apply-hold probe 131.0 → 110.1 s; single-repo probe 88.9 → 91.5 s from the three added tool runs (means of 3 alternating serial runs) (#477)

## 0.3.244 - 2026-11-28

### Tests
- **security-sweep probe:** nine presence-only canaries stop once every FAIL row their eval names has printed (`SECURITY_SWEEP_STOP_AFTER`), and canary r2-6 runs only check 11, whose nested run stops after the `[ -x ]` verdict; no eval block changed (probe 171.4 → 129.9 s, mean of 3 alternating runs) (#476)

## 0.3.243 - 2026-11-28

### Improvements
- **pr-merge-review-check:** splits its multi-line extract, view, facts and review-field results with `mapfile`/`read -ra` instead of 17 `sed` and `wc` forks, and reads the three scalar review fields with one `jq` instead of three; no message or control-flow change (its two probes: 57.8 → 37.0 s and 48.3 → 30.2 s) (#474)

## 0.3.242 - 2026-11-28

### Tests
- **run-probes:** exports a per-run `SYG_PY_CACHE_ARG=-Xpycache_prefix=$TMP/pycache` when the caller left it empty and TMP is absolute, so directly-invoked hooks stop recompiling hooks/lib on every call (full suite -j 4: 762.4 s → 482.8 s wall, 2495 → 1898 s CPU); the `SYG_PY_CACHE_ARG` knob row and docs/config.md note it (#473)

## 0.3.241 - 2026-11-28

### Bug Fixes
- **promise-ledger-check, lesson-claim-check, blocking-question-channel-check:** with `last_assistant_message` blank or absent, the closing is the current turn's last text after its last tool call (the whole tail only when no turn boundary is in view), so a prior turn's closing or mid-turn narration is no longer judged when the closing was recorded only as signed-empty thinking (#472)
- **ask-command-echo-check:** blank `last_assistant_message` and a turn ending on a signed-empty thinking entry pass (the closing is unreadable, fail open) instead of blocking once for an echo that may have been written; a turn with nothing after the ask is still judged (#472)

### Tests
- **replay-stop-hook:** each trip names its closing shape (`closing: signed-empty` or `visible`), and the summary gains `; signed-empty closings: T/N tripped` when any exist (#472)
- **Stop-hook probes:** rows for the prior-turn, mid-turn and visible-closing shapes on each hook, built by the shared `tests/stop-turn-fixture.sh` (#472)

## 0.3.240 - 2026-11-28

### Features
- **pr-ci-wait:** on CI_COMPLETE with no automerge job, runs the real pr-merge-review-check hook with a synthetic `gh pr merge N` and streams its block before the sentinel, so the first merge proceeds; `SYG_CI_WAIT_PRIME_REVIEW=0` turns it off; the default-branch release reminder is excluded (`SYG_MERGE_REVIEW_PRIMING=1` on the child) and still fires on the real merge; a project that ships its own hook copy is not primed; the child runs in its own process group, killed on timeout or interrupt; a non-0/2 exit or a timeout warns "ack state unknown" (#470)
- **claude-role:** hook mode skips the role in a linked worktree whose branch (full ref under refs/heads/) matches `SYG_ROLE_WORKER_BRANCHES` (default `worktree-agent-*`; empty = never), printing a "Worker worktree" line; git failures fall through (#471)

### Improvements
- **delegation, review-response:** reviewer briefs name `scratch-dir <unit>-review` as the reviewer's scratch (#468)

### Tests
- **store-lint:** new `tests/store-lint.sh` (silent on pass) runs backlog-lint plus coupling-lint and is the store lint CLAUDE.md names for the direct backlog path; coupling-lint initialises its arrays; probe `tests/store-lint.probe.sh` (#469)
- **pr-ci-wait, claude-role:** probes pin the priming flow and the worker-worktree skip (#470, #471)

## 0.3.239 - 2026-11-27

### Improvements
- **env-print-guard:** the bulk-jq block's example shell-quotes the hit's file path, and uses the `.hooks` / `.PreToolUse[]` example for `settings*.json` files and a generic `.FIELD` / `.SUBFIELD[]` one otherwise (#467)
- **dispatch-posture-gate:** the next-call line in both blocks applies once the spec is written and the unit's worktree is cut (#467)
- **recursive-rm-guard:** the no-job-dir line names both cases, `CLAUDE_JOB_DIR` unset or not a directory, and says the `$CLAUDE_JOB_DIR/tmp` exemption does not apply (#467)

### Tests
- **env-print-guard, dispatch-posture-gate, recursive-rm-guard:** probes pin the quoted-path and generic-field examples, the reworded next-call line, and three rm cases: job dir set with a worktree target, a nonexistent job dir, the literal `$CLAUDE_JOB_DIR/tmp` in the line (#467)

## 0.3.238 - 2026-11-27

### Improvements
- **env-print-guard:** the bulk-jq block names a route that passes for non-env fields — select with a plain dotted path, then filter that output with a second jq on stdin — with the hit's own file path in the example (#466)
- **private-term-guard:** the block says to retry with the term reworded to a generic description (edit a body file first) instead of the bare "Remove it." (#466)
- **dispatch-posture-gate:** both block messages (over-size and cumulative) name the next call: the Agent tool with `subagent_type "seyag:implementer"`, model passed, spec as the prompt (#466)
- **recursive-rm-guard:** a block in a session with no usable job dir says so, so the `$CLAUDE_JOB_DIR/tmp` exemption is no longer implied; with a job dir set the message is unchanged (#466)

### Tests
- **env-print-guard, private-term-guard, dispatch-posture-gate, recursive-rm-guard:** each probe pins its new message line (the retry clause, the reword line and the absence of "Remove it.", the next-call line in both blocks, the no-job-dir line present without a job dir and absent with one) (#466)

## 0.3.237 - 2026-11-27

### Features
- **claude-role:** `--set week-exempt=true|false` manages the role file's `week-exempt:` flag — `true` writes the bare boolean `week-exempt: true`, false or empty removes the line, any other value is refused before the file is touched; the flag never stamps `updated` and stays out of the `--list`/`--json` shapes (#463)
- **rules:** core.md's driver-choice bullet exempts a week-exempt role (role-file flag, owner ruling 2026-11-27) from the wind-down trigger only — its usage gates run it to the week's hard stop, heavy work still goes to another agent; seven compensating cuts keep core.md under the lines-check rules budget (22957 bytes = 21457 baseline + 1500 grace; file measures 22916) (#463)

### Tests
- **claude-role:** the probe pins the week-exempt forms — exact written bytes (nested and top-level layouts), removal on false/empty, the six refusal values with the file left byte-identical, persistence across a later status write, and the unchanged `--list` shape (#463)

## 0.3.236 - 2026-11-27

### Bug Fixes
- **claude-role:** the auto-archiver recognizes all four Handoff note-stamp forms in use (bold/plain, with or without the MM-DD date) and rolls the true oldest note — a file whose only bold-dated note was the newest had that note archived while older plain-stamped notes stayed; selection stays document order (#460)
- **claude-role:** the per-write size line says its figure is rendered (head + due-now block + body, UTF-16 units), not wc bytes (#460)

## 0.3.235 - 2026-11-27

### Bug Fixes
- **pr-body-ref-gate:** unresolved `--body-file`/`-F` words now block the push with a banner naming the raw word and its Fix, instead of passing unscanned; `extract_pr_body` documents its rc contract (0/2/3) and the header notes the stale-view hazard. (#455)

### Improvements
- **pr-body-ref-gate:** bare numbers with a unit (durations, sizes, counted nouns like `8 probes`), percentages and `3x`/`3×` multipliers now classify as PR-body claims needing cites, like the rest; versions, issue numbers, dates and TASK ids stay prose. The "not re-measured" / "estimated" hedges are word-anchored, so "underestimated" no longer exempts a line. Real-body replay (7 days): 209 blocks — 143 from the new fail-closed path (mostly a job runner's `--body-file` pattern), 66 pre-existing; the numeric branches fired zero times on real bodies. (TASK-87) (#455)
- **review-response:** carries the lows-carry disposition end to end, matching core.md's landed wording: the deferral table gains the lows-carry row and scopes its observable rows to medium+, the round report gains a fifth Carried section with a `[carried #<N>]` template, residue-filing clauses are scoped to the ruling's still-filed cases (medium-and-above, user-visible/security/data, cannot-fit-same-area, flaky-probe/incident), and rejected fix-now items name their report home. (TASK-259 half B) (#454)
- **pr-monitoring:** the pre-push fold check scans the tracking surface and the handoff surface for carried low items — "for low items", mirroring core.md's fold bullet. (TASK-259 half B) (#454)

## 0.3.234 - 2026-11-26

### Improvements
- **rules:** core.md encodes the lows-carry disposition: a low or nit PR-review finding rides the next PR in the same area instead of being filed as a task — carried on the session's handoff surface (role-file Next or the project status file) naming the source PR and listed in the fixing PR's body; medium-and-above, user-visible/security/data, cannot-fit-same-area and flaky-probe/incident findings still file as before, and before each push a PR folds in easy low tasks from the same files or area under its own review and gate. Partly offset by tightening the fresh-context-review line; the Autonomy dimension list now reads "spend", matching the formal-channel bullet. core.md grows 858 bytes net. (TASK-259) (#452)

## 0.3.233 - 2026-11-26

### Features
- **gate-lock:** writes a holder record into the lock file; a waiter prints the holder (pid, label or command, directory, hold age) and repeats it every `SYG_GATE_LOCK_REPORT_S` seconds (default 300), and past `SYG_GATE_LOCK_HOLD_CAP_S` (default 3600) appends a warning; the lock is never broken (TASK-256) (#449)
- **gate-lock:** a light class (`SYG_GATE_LOCK_CLASS=light` with `SYG_GATE_LOCK_PEAK_MB`): light gates queue on a derived light lock, not behind heavy suites, and start only when MemAvailable >= floor + peak (`SYG_GATE_LOCK_MEM_WAIT_S`, default 900 s, then exit 125); `gate-lock --light-path` prints its path, and worker sandboxes bind it (#449)

### Bug Fixes
- **gate-sandbox:** the worker profile exits 125 when the tun device is missing or cannot be opened read-write, instead of hanging in pasta with no child (test seam `SYG_GATE_SANDBOX_TUN`; TASK-252) (#450)

### Improvements
- **shellcheck-gate:** runs on the light lock (`SYG_SHELLCHECK_PEAK_MB`, default 874) and passes `-x` to every chunk, so a sourced file in another chunk is still followed (TASK-186) (#449)
- **long-job:** labels its gate-lock hold `long-job NAME` (#449)

## 0.3.232 - 2026-11-26

### Features
- **backlog-md skill:** a claim counts only once its one-file change is pushed to the integration branch; the skill gives the fetch, check, push and retry protocol, a release path, and what to do where direct pushes are closed (#448)
- **session-start:** `SYG_TASK_CLAIM_CMD` names a project's claim command; SessionStart advertises it before the pick line, and the backlog-md skill runs it instead of the push protocol (#448)

## 0.3.231 - 2026-11-26

### Features
- **handoff-pick-check:** in emitter mode, a turn that wrote no handoff and ran no pick command blocks once when its closing text names `/clear` or `/compact` as a present pick; it defers while a background shell task is live and fires when that work ends (component `prose-pick`, override `SYG_PROSE_PICK_RE`; TASK-121) (#447)
- **security-sweep:** `--json` reports per-repo dismissal history (`history`: windowed dismissed/fixed, `outrun`, `dismissed_by_rule`, `prior_dismissals`); `--window DAYS` sets the window; the default and session lines flag a repo whose dismissals outrun its fixes (#445)
- **security-sweep skill:** a prior-dismissal lookup comes before any ask; a verified moved copy of a dismissed alert is dismissed citing the original and logged; a rule's second dismissal files a structural fix (paths-ignore under advanced setup, a sanitizer or models-as-data, or an accepted risk dismissed as won't fix) (#445)

## 0.3.230 - 2026-11-26

### Breaking Changes
- **long-job:** the runner name in messages, hints and the `ended` sentinel comes only from `SYG_LONG_JOB_AS`, which an exec wrapper sets (basename for messages, the whole value in command hints). Unset, it is `long-job`. This replaces the 0.3.227 rule that read the first word of `SYG_LONG_JOB_CMD`. **Wrapper contract:** an exec wrapper over `long-job` must set `SYG_LONG_JOB_AS` (TASK-177, #439).
- **railway-ops:** `redeploy` restarts a service on its running image (`deploymentRedeploy` with `usePreviousImageTag`: no build, current variables) instead of rebuilding the branch HEAD. It is refused unless the latest deployment is SUCCESS, and a `SLEEPING` service is refused with guidance on waking it. `--rebuild` keeps the old branch-HEAD build. `rotate-secret` checks every carrier's live deployment before writing, and redeploys by reusing images (TASK-34, #443).

### Features
- **backlog-lint:** a new bin that fails any To Do or In Progress backlog.md task file with no priority. It uses the same rule and knob as `backlog-priority-guard`, and closes the guard's file-state gaps (hand-edited frontmatter, `task restore`). Its probe also lints this repo's own store in CI (TASK-185, #441).

### Bug Fixes
- **long-job:** `-p StandardInput*` is refused by prefix. Under `--heavy`, the CPU-throttling `-p` properties (`CPUWeight`, `StartupCPUWeight`, `CPUShares`, `StartupCPUShares`, `CPUQuota`) are dropped with a note (TASK-177, #439).
- **claude-role:** `--list` parses every role file in one awk pass (about 14× faster at load 25; output unchanged), so privacy pre-checks under short timeouts stop failing closed on a loaded machine. An unreadable or dangling role file is skipped with a note instead of cutting off the list (TASK-178, #440).
- **backlog-priority-guard:** A shell word or `<<` inside a quoted argument of a `backlog … task create|edit` or `draft promote` command (the command running up to the next unquoted `;`, `&`, `|`, `)` or newline) no longer sends the scan to extract-everything, unless the command defines a function or alias, or reads `$_`, `$0`, `$BASH`, `$SHELL` (any form, even as literal text inside single quotes) or a `${!…}` indirection; every other occurrence is honoured as before. Accepted gaps and the over-block are listed in the hook's header (TASK-196 notes). The fix is a new keyword-only `walk(..., skip_single_quoted_spans=True)` opt-in, gated on `shell_quotes.prose_skip_safe()`, decided once per command and built on `shell_quotes.single_quoted_regions()`. Other walk callers keep the fail-closed default (TASK-191).

## 0.3.229 - 2026-11-25

### Features
- **long-job-chain-guard:** new PreToolUse Bash hook (component `long-job-chain`, on in the `full` and `guards` profiles) that runs `long-job-chain-check --hook`. It refuses a `long-job run … && tail` chain at the top level, inside `eval`, inside `$( )`, backticks and process substitution, behind leading reserved words, and in heredoc bodies piped to a shell. A quoted operator or a data heredoc no longer refuses. Text that never names the runner exits early, and only substitutions that name it are checked further. Nesting deeper than 8 levels is not checked (TASK-142).
- **claude-usage:** week gates resolve per call: an optional gates file (an executable printing gate `KEY=VALUE` lines, path config-only via `claude_usage_gates_file`) overrides the launch-frozen env for each `--ok`/`--posture` call, and `CLAUDE_USAGE_WEEK_STOP_CMD` gives the week stop a command source. (TASK-180)

## 0.3.228 - 2026-11-25

### Features
- **backlog-priority-guard:** new PreToolUse Bash guard for backlog.md projects (`SYG_TRACKING_SURFACE=backlog-md`). It blocks `backlog task create` without `--priority`, a `task edit` that moves a priority-less task into a required status, and `draft promote` of a priority-less draft. It covers the `npx`, `pnpm [-s] [exec]`, `yarn` and bare `backlog` forms. Required statuses are set by `SYG_BACKLOG_PRIORITY_STATUSES` (default `To Do,In Progress`), and `SYG_ALLOW_NO_PRIORITY=1` bypasses it. Component `backlog-priority`. The backlog-md skill now states the rule (TASK-72).

## 0.3.227 - 2026-11-25

### Features
- **lossy-pipe-guard:** blocks `long-job run …` piped into any filter, because a filter can hide a refusal the runner prints before the job starts. It also matches the first word of `SYG_LONG_JOB_CMD` as an alias of the runner. Toggle: `SYG_LOSSY_PIPE_JOBS=0` (TASK-174).
- **long-job:** messages, hints and the `ended` wait sentinel name the runner by the basename of `SYG_LONG_JOB_CMD`'s first word (default `long-job`), so an exec wrapper keeps its own wake line; `run` gains `--slice NAME` (dropped, with a note, under `--heavy`) and repeatable `-p/--property KEY=VALUE` (stdio keys and `Slice` refused) (TASK-160, #433).
- **pr-monitor-reminder:** the `gh pr list` timeout is now a knob, `SYG_PR_MONITOR_GH_TIMEOUT` (whole seconds, default 2) (TASK-175).

### Tests
- **probes:** dispatch-posture-gate O9 and launch-record now feed the hook with a here-string, so a hook that exits before reading stdin can no longer SIGPIPE the writer and leave rc 141. launch-record's failures now print RC and stderr. pr-monitor-reminder runs with a 30 s gh bound, and cases 16, 16b and 16c pin the bound (TASK-175).
- **probes:** the safe-worktree-clean P33b/P38/P38b helpers move into the apply-hold probe, and worker-sandbox 7c requires a real control report (TASK-173, #431).

## 0.3.226 - 2026-11-25

### Features
- **long-job:** `run --heavy` for a suite, gate or e2e run: inside the unit it queues for `gate-lock`'s machine-wide lock, then waits for memory (default `--wait-mem 900`, counted from taking the lock), then for the CPU load (`load-gate --wait`; a non-zero exit runs `CMD` anyway and logs it), then runs `CMD` with `SYG_GATE_LOCK_FILE` set to a per-job `NAME@gate.lock` so a nested `gate-lock` does not deadlock. The caller's `SYG_GATE_LOCK_FILE` and `SYG_LOAD_GATE_1M`/`5M` are forwarded into the unit; test seam `SYG_LONG_JOB_LOAD_GATE` (TASK-145, TASK-160 item 3).
- **claude-role:** stamps `status_at` on every `--set status=` write (unchanged text too) and exposes it in `--json`; a stamp line the tool adds (`status_at` or `updated`) doesn't count as growth for the cap (TASK-170, #422).

### Bug Fixes
- **probe-red-check:** now counts two-space `FAIL  <label>` lines as FAIL lines, so a red from those probes reads RED, not INCONCLUSIVE (TASK-155, #418).
- **mutation-canary:** the default `--fail-pattern` now also matches two-space `FAIL  ` lines, the same pattern probe-red-check uses (TASK-164, #420).
- **claude-role:** writes cap archives into an `archive/` subfolder of the roles dir, and the role listings skip dated `*-archive-YYYY-MM-DD.md` copies, so an archive copy with frontmatter no longer shows as a second role (TASK-140, #421).
- **fixup-push:** `--resolved`: the remote commit-count mismatch has its own refusal message, and probes v18/v19 cover the refusal side of the base-path skip and the count mismatch. v16/v17 now check that the rebase really conflicted. claude-role's cap-guard stamp allowance is pinned for a missing `updated:` line (TASK-163, #423).
- **load-gate, mem-gate:** the top-3 process list keeps a process name with a space whole; load-gate prints limits without leading zeros and its `--wait` synopsis lists `--interval` and `--owner` (TASK-149, #425).

### Improvements
- **scope-drift:** refuses bash < 4.4 and an unborn HEAD by name; labels a reduced base "(fork point of REF)"; matches the Files heading case-insensitively and strips leading `./`; reports more manifests (Gradle, Maven, .NET, Deno, Mix, SwiftPM, go.work, `*.lock`), binary files as (binary), index-deleted files as deletions, and failed reads as ?; documents its config sources (TASK-150, #426).
- **scope-drift:** binary manifests skip the `-U0` read; `libs.versions.toml`, `*.fsproj`, `*.vbproj` and `Directory.Packages.props` count as manifests; the shallow-clone fallback warning no longer repeats "shallow clone" (TASK-172, #429).

### Tests
- **probes:** fixup-push v19 no longer depends on an earlier case's REAL_GIT; claude-role's over-cap-without-`updated:` case proves the fixture is over the cap and checks the write byte-exact (TASK-171, #424).
- **probes:** the safe-worktree-clean probe splits in two (new `tests/safe-worktree-clean-apply-hold.probe.sh`, shared fixture sourced from `tests/safe-worktree-clean-fixture.sh`), solo ~95 s and ~131 s against the 600 s per-probe cap; long-job's `--poll` check and worker-sandbox's wall-knob check drop wall-clock bounds that only measured load (TASK-49, #427).

## 0.3.225 - 2026-11-25

### Features
- **fixup-push:** `--resolved` proves a conflict-resolved hand rebase (same subjects in order, files outside the base's changes identical to the remote, base-only files identical to the base, each intermediate commit's content matching the remote's commit at the same position outside the resolved files and the base's own content) and lists the files both sides changed for re-review. The dead-end refusal now names it. Also: probes for the remote merge-commit refusal and the exit-4 "moved by another process" line, and separate wording for those refusals. (TASK-148, TASK-43, #415)

### Bug Fixes
- **fixup-push:** `--resolved` refuses an intermediate rebased commit whose content differs from the remote's commit at the same position outside the resolved files and the base's own content; the earlier path-only check let content that one commit added and a later one removed slip through. A remote history that adds and later deletes a file no longer gets a false refusal. (TASK-162, #416)
- **scope-drift:** reads `SYG_SCOPE_DRIFT_MANIFESTS` from the user and project config files, as its knob row always claimed; `--help` and the README list a failed git read as an exit-2 cause and describe the base-ahead note. (TASK-74 follow-up, #413)

### Improvements
- **delegation, mem-gate:** the fresh-review bullet's "on a routed lane" clause no longer reads as a fourth scope-drift check; the `SYG_MEM_GATE_MEMINFO` knob notes that long-job forwards it into the unit (`docs/config.md` regenerated). (#413)

## 0.3.224 - 2026-11-24

### Features
- **scope-drift:** new bin. Lists changed paths outside a spec's files-in-scope section and changed dependency manifests or lockfiles with their lines. Exit 1 on drift, 2 on errors, including failed git reads. `SYG_SCOPE_DRIFT_MANIFESTS` extends the manifest list. The delegation skill runs it in the full-diff read, and the fresh-review brief asks the reviewer to check scope drift. (TASK-74, #411)

### Bug Fixes
- **pr-merge-review-check:** an apostrophe inside a heredoc body no longer counts as an unclosed quote when no heredoc body can execute, so a `gh pr create --body-file - <<'EOF'` body that names `gh pr merge` is no longer read as a merge of a number from later prose; commands with a shell, `eval` or substitution in an unquoted-delimiter body keep the old check (TASK-146, #412).

## 0.3.223 - 2026-11-24

### Features
- **long-job, long-job-chain-check, owner:** new `long-job` bin running >10-minute jobs as transient `systemd --user` units outside the session tree (`run`, `wait` with `--poll`, `status`, `cmd`, `rc`, `log`, `NAME` required to start with a letter or digit), gated on `mem-gate` with per-job state (`NAME.cmd`, `NAME.owner`, `NAME.unit`, `NAME.log`, `NAME.exit`, `NAME.lock`) under `SYG_LONG_JOB_STATE_DIR` (must be an absolute path; `chmod 700` only when `long-job` creates the dir or uses the default path), a per-`NAME` start lock across the already-running check and `systemd-run`, unit prefix `SYG_LONG_JOB_UNIT_PREFIX`, and automatic fallback when `systemd-inhibit` is refused; new `long-job-chain-check` bin refusing `&&` tails and warning on `||` tails or unforwarded `CLAUDE_`/`SYG_` assignments on `long-job run` and on the wrapper named by `SYG_LONG_JOB_CMD` across chained command prefixes (`time`, `nice`, `nohup`, `command`, `sudo`, `env`, `timeout`, `stdbuf`) and their option arguments; `lib/owner.sh` gains `caller_label` (TASK-141). (#404)
- **probe-red-check:** `--expect TEXT` requires a `^FAIL:` line at the base to contain TEXT (exit 3 WRONG REASON otherwise; `ok:` lines never count), and `--both` checks red at the base and green in the working tree in one run (TASK-82). (#400)
- **load-gate:** new CPU load gate beside mem-gate (`--ok`, `--wait` with proceed-on-timeout by default, owner-aware); limits `SYG_LOAD_GATE_1M` / `SYG_LOAD_GATE_5M`. (#408)
- **fixup-push:** a locally rebased branch now pushes as the proven `rebased` shape when the remote's commits reappear, patch-identical and in order, on a later base point. Same-base rewrites and stale locals get distinct refusals. Exit 4 reports the local head accurately. The help text says the proofs compare diffs only. (TASK-148) (#409)

### Improvements
- **review-response:** an async boundary change is decided with a required second opinion (council or advisor, cited in the round report; the advisor counts in any family) rather than always asked; a disagreeing opinion or a named owner dimension still makes it an Ask, and the owner-dimension list matches core.md (adds taste). With no reachable second opinion the item is held open (`[held:second-opinion]`, PR held as a draft in automerge repos) instead of deferred (TASK-136). (#401, #402)
- **review-response:** the held route for an async change with no reachable second opinion is its own sub-list; a hold by withholding the push now checks whether the current head's review already passed (then it is treated as merged-before-held); rule 4 carries the no-draft-skip variant. (#403)
- **review-response:** the held route's no-draft-skip case is complete (exception named, auto-merge cancelled in every case, withheld-push resolution, review check identified per repo). (#405)
- **review-response:** the held route cancels native auto-merge only when armed and re-arms it with the noted merge method; the review check to read is named for native-auto-merge repos. (#406)
- **review-response:** the held route records the cancelled auto-merge method in the item's entry, re-arms only after the push's review run exists, and names the PR number on every gh call. (#407)

### Tests
- **long-job, long-job-chain-check:** new `tests/long-job.probe.sh` and `tests/long-job-chain-check.probe.sh` covering usage (including `--min-mb 0 --wait-mem` refusal), unreadable-memory exit 6, owner labels, state modes, `SYG_LONG_JOB_STATE_DIR`, `SYG_LONG_JOB_UNIT_PREFIX`, `SYG_LONG_JOB_PARENT_CMD`, `/proc/$PPID/cmdline` `bash -c -l` option skipping, `SYG_LONG_JOB_CMD` runner aliases, `--wait-mem` gate forwarding, `systemd-inhibit` refusal fallback, missing `lib/owner.sh`, real-unit cases (with an explicit `SKIP` count when no user manager is running), and parser/`--hook` chain checks including `whitespace_split` operator tokenizing, brace groups, and chained prefix words (`nice`, `sudo`, `timeout`, `stdbuf`, `env`) with option arguments and `env` variable assignments (TASK-141). (#404)

## 0.3.222 - 2026-11-24

### Improvements
- **rules:** core.md Autonomy: a technical choice with no product, user-visible, spend, data, taste or security dimension is decided and reported even when a recommendation is in hand, never put to the owner; an optional council or advisor opinion comes first when unsure. Approved work a memory reaper or crash killed gets one unasked re-run once the memory gate passes, from clean state. The Safety ask-first line names a local `git merge` and says a PR whose CI and review gates pass, merged via the repo's merge path, needs no ask, Dependabot's included. Escalation check-ins are scoped to the owner's decisions. Paid for by trimming redundant sentences and examples; core.md shrinks by 10 bytes. TASK-136 records its dispositions. (TASK-136). (#397)
- **backlog:** TASK-87 carries its grounded shape and fix options in-tree; TASK-138 files the #395 review lows. (#396)
- **backlog:** TASK-87's base commit corrected (#396 review lows). (#397)

## 0.3.221 - 2026-11-24

### Breaking Changes
- **mutation-canary:** `HUP` exits 129 instead of 143 (`INT`/`TERM`/`HUP` = 130/143/129, the 128+signal convention). `--restore` refuses (exit 3, journal kept) when the target can't be told apart from later edits: either there is no mutant snapshot and the target differs from the original, or it differs from both. The new `--restore --force` overwrites the target from the original in both cases (TASK-110, owner ruling 2026-11-24). (#395)

### Bug Fixes
- **mutation-canary:** `--timeout` refuses leading zeros and more than 9 digits (`08` crashed the arithmetic as octal); the literal apply step recounts `--old` and exits 2 if the file changed after validation; a journal pid that now belongs to an unrelated process no longer blocks `--restore` (argv[0]/argv[1] basename check, unreadable cmdline still counts as live); a signal between spawning the probe and recording its pid is deferred so cleanup still kills the probe group; readers wait up to 1 s for a new journal's pid file; bash < 5 is refused up front (TASK-110). (#395)

### Improvements
- **mutation-canary:** the kill-grace poll captures `ps` output instead of piping into `grep -q`; comments on the symlink check's scope and on `setsid` exec-ing in place. (#395)
- **backlog:** TASK-136 and TASK-130 no longer name a private session; TASK-110's case count corrected; TASK-87 folds in the `--body-file` fail-open gap. (#395)
- **backlog:** priorities set on ten active tasks (TASK-38-43, 49-52). (#394)
- **backlog:** TASK-57 closed as shipped in 0.3.205. (#393)

### Tests
- **mutation-canary:** cases 28-39: timeout forms, apply-time recount, no-op patch, manual `--restore` refusals and `--force`, `HUP` exit 129, `--force` without `--restore`, a reused journal pid, a journal without a pid file and one whose pid appears during the wait; case 23 now expects the refusal and case 24 fakes its live run under the tool's name. (#395)

## 0.3.220 - 2026-11-23

### Features
- **mutation-canary:** new bin that applies one named mutation (a unique literal old/new swap or a modify-only patch) in place, runs a probe command in its own session (whole process group sent TERM then KILL on exit) against an unmutated baseline and the mutant, and reports caught / survived (vacuous) / inconclusive / timeout with the new failing case labels, restoring the file byte-identical from a crash-safe journal under the git dir (`--restore` recovers after a kill) (TASK-110). (#392)

### Improvements
- **delegation, README:** the delegation skill names `mutation-canary` beside `probe-red-check`; the README bin table gains rows for both. (#392)

### Tests
- **mutation-canary:** hermetic probe covering every verdict, refusals, label filtering against the baseline, timeout, TERM and KILL recovery, a concurrent edit, patch mode, a process-group cleanup case, a second signal during cleanup, a 137-exit verdict, NUL output, multi-file patches and the restore edge cases. (#392)

## 0.3.219 - 2026-11-23

### Breaking Changes
- **mem-gate:** correction to 0.3.218, which filed this under Bug Fixes: `SYG_MEM_GATE_MIN_MB` carries the `host` flag since 0.3.218, so a repo's project config file can no longer set it (the loader warns and ignores the line); set it in the environment or the user `config.toml`. (#391)

### Bug Fixes
- **resource-profile:** `--profile` (and `profile=`) is `low` under `SYG_RESOURCE_PROFILE=low` or whenever the ceiling is at most half of `nproc`, from any knob (`SYG_MAX_PARALLEL=1` alone now reads `low`; a ceiling of 7 on 8 CPUs reads `normal`); `source=` names the origin of the knob that sets the ceiling, not the profile's (TASK-134). (#391)
- **run-probes:** `-j`/`--jobs` accepts at most 9 significant digits (larger values printed usage only after wrapping at 64 bits) and calls `resource-profile` only for `-j N > 1`, so serial runs skip the fork and its config warnings (TASK-133, TASK-134). (#391)

### Improvements
- **resource-profile:** `--help` documents that it wins anywhere among the arguments, and `--jobs=--help` stays a bad value. (#391)

### Tests
- **resource-profile, run-probes:** `--profile` rows across nproc 1, 2, 3 and 8, binding-knob `source=` cases, `--help` placement; runner cases for over-long and zero-padded `-j` and a `-j 1` run that never calls `resource-profile`. (#391)

## 0.3.218 - 2026-11-23

### Features
- **resource-profile:** new bin resolving the host resource profile (`SYG_RESOURCE_PROFILE=low|normal|auto`, `SYG_MAX_PARALLEL`, `SYG_RESOURCE_JOB_MB`, `SYG_RESOURCE_CPU_PSI_MAX`) from the environment and user `config.toml` into a parallel-job ceiling (`--jobs N`, `--profile`), wired into `tests/run-probes.sh` and documented in the `testing-discipline` and `delegation` skills (TASK-123). (#390)
- **config-env:** new `host` flag in `knobs.tsv` refusing host-level knobs from a repo's project config file while allowing them in the environment and user `config.toml`, rendered `user only` in `docs/config.md`. (#390)

### Bug Fixes
- **mem-gate:** `SYG_MEM_GATE_MIN_MB` now carries the `host` flag so a repo's project config file cannot override the host memory floor. (#390)

### Tests
- **resource-profile, config-env, run-probes:** new `tests/resource-profile.probe.sh` covering profiles, memory and CPU PSI ceilings, tie order, fail-open warnings and config scope refusals; `config-env.probe.sh` case (p2) and r4 host-flag coverage pin; `run-probes-runner.probe.sh` clamp case. (#390)

## 0.3.217 - 2026-11-23

### Features
- **change-class:** new stdlib bin that classifies a git tree diff as `exempt` (every changed path an ordinary file in a declared docs or ledger class) or `full` against a per-repo TOML policy (`.github/change-class.toml`, read from the base ref via `--policy-ref`); prints six `key=value` lines for `$GITHUB_OUTPUT` or JSON, fails to `full` on any error, unknown, limit, binary, mode, submodule, encoding, hard-denied control/agent/hook path or unclassed path, and replays historical base/head pairs in report mode (`change-class replay`). Inert until a repo invokes it; `mode = "report"` by default, so nothing skips until a policy says `enforce` (TASK-130 unit A). (#387)
- **change-lanes:** new skill: the three lanes for docs-only and bookkeeping changes (closeouts ride the unit's PR, opt-in direct ledger pushes behind a planned lane guard, prose docs by PR with in-run CI classification and the AI review kept), the policy format, trust rules and report-first rollout. (#387)

### Tests
- **change-class:** hermetic probe covering renames, deletes, symlinks, gitlinks and hidden submodule bumps, exec bits, hard-denied control files (case-insensitive), limits, binary and non-UTF-8 paths, policy errors, `--policy-ref` vs the working tree, JSON, exit codes and replay. (#387)
- **config-env:** the loader-adoption check exempts `change-class` by name (it runs standalone in CI); the shebang check still applies, and an exempt bin that imports `config_env` fails. (#387)

## 0.3.216 - 2026-11-23

### Bug Fixes
- **safe-worktree-clean:** the `pr-merged` lookup stops calling the forge for the rest of a repo's judging after the first `gh api` timeout (worst case one 20 s wait per repo, was one per tree); the docs gave `SYG_WORKTREE_PR_CHECK`'s default as `1` and now say unset (lookup on, quiet). (#386)

### Improvements
- **safe-worktree-clean:** docs correction: the header, README and the 0.3.215 entry now say the `pr-merged` lookup has been on by default since 0.3.215, and the header names the URL forms that fail closed (`ssh://` with no user, any port, a path deeper than owner/repo). (#386)

### Tests
- **safe-worktree-clean:** L7 no longer reaches a real `gh`; new probes for scp-like and `ssh://` remotes, the fail-closed URL forms and the timeout short-circuit. (#386)

## 0.3.215 - 2026-11-23

### Features
- **safe-worktree-clean:** `pr-merged` resolution (TASK-122): a tree held as `unmerged` or `detached-unreferenced` whose HEAD is exactly the head commit of a PR the forge reports merged into the base's branch (one `gh api` lookup per tree, exact full-sha match, 20 s timeout, fail-closed with no `gh`, no network or an unparsable remote URL) now reports `pr-merged` instead; it is approvable, not commit-carrying, and opt-in through `SYG_WORKTREE_ELIGIBLE_REASONS`, so `--apply-eligible` can remove it with the usual backup. New user-only knob `SYG_WORKTREE_PR_CHECK`: the lookup is on by default (unset), so a tree held as `unmerged` can report `pr-merged` with a new verdict string and plan id; 0 skips it, 1 also reports lookup failures on stderr. (#385)

### Bug Fixes
- **safe-worktree-clean:** the single-repo `?` commit count keeps the ref-only suffix (`? branch commit(s) not on <base>; per-worktree refs hold more`); a sweep's refusal line prints `?` instead of a real-looking `0` when the child's count failed (`commits_known` in `--json`); the sweep parent keys its reason lookup by real path; the header names the count forms; `--only` accepting the repo-relative path printed in the refusal is probed. (#385)

### Tests
- **safe-worktree-clean:** probes PM1-PM8 pin `pr-merged` (match, seven fail-closed negatives, untracked-new demotion, dirty skips the call, plan-id flip, refs re-check, non-forge remote, `--base origin/develop`); P44 drops a redundant assertion and P45 states what its git shim assumes. (#385)

## 0.3.214 - 2026-11-23

### Bug Fixes
- **handback-live-task-gate:** a background task whose notification arrived mid-turn (a queued_command attachment) now counts as ended, so a hand-back is not refused for it and handoff-pick-check's stale-pick trigger is not suppressed (#384)

### Improvements
- **handoff-pick-check:** blocks once when a background-task notification starts a turn that ends without re-running the pick command after an earlier clear/compact pick, the shape that left sessions idle for hours; `SYG_DISABLE=stale-pick` turns it off (TASK-121) (#384)
- **implementer, delegation:** the "floor, not a ceiling" verification rule no longer sends a worker into a gate the spec marked driver-run, and the driver's review step runs every driver-run gate before commit (#383 review) (#384)

### Chores
- **backlog:** file TASK-122 (safe-worktree-clean pr-merged resolution), TASK-123 (host resource-profile contract) and TASK-124 (ledger-gate placeholder-only citations) (#384)

### Tests
- **dispatch-spec-ledger-gate:** the case-17 filled fixture's stale SKILL.md line reference is corrected (#384)

## 0.3.213 - 2026-11-23

### Improvements
- **delegation:** the driver runs every command a spec quotes and every must-fail input before dispatch; premise-ledger absence rows cite their sweep and positive control; the reviewer is told to attack the premise ledger; gates over a few minutes are the driver's to run after the report, and the implementer contract skips them (TASK-109) (#383)

### Chores
- **backlog:** file TASK-121: handoff-pick-check should block once when a turn names the next unit but neither starts it nor runs the pick command, and on notification-only turns or a claimed-but-unrun pick (#383)

### Tests
- **dispatch-spec-ledger-gate:** case 17 fixtures carry the new absence-claim template row (#383)

## 0.3.212 - 2026-11-23

### Improvements
- **push-tree-guard:** the prefilter matches `pr create` instead of any `create`; the header names git aliases, the raw-text prefilter and the double trip with cwd-drift-guard as known bounds; a `run_command` comment now says identical consecutive calls are one occurrence (#381)

### Chores
- **backlog:** file TASK-119 (deferred: regression replay for rule and skill edits) (#381)

### Tests
- **push-tree-guard:** probe pins fail-open on a would-be hit whose state dir is read-only, a silent pass when the state path is a file, and that `gh pr create` still passes the prefilter (#381)

## 0.3.211 - 2026-11-23

### Features
- **handback-live-task-gate:** PreToolUse on `SubagentHandback` refuses a subagent's hand-back while background shell tasks it started (Bash `run_in_background`) still run, naming each with the TaskStop step; at most `SYG_HANDBACK_GATE_MAX_DENIES` (default 3) refusals per agent, then it passes; component `handback-tasks`, `SYG_DISABLE=handback-tasks` turns it off. Probe pins the refusal, the ended and other-agent passes, the cap, and fail-open paths (#380)

### Improvements
- **implementer, delegation:** the implementer's verification contract and the delegation spec's Landmines carry the background-wait rule: a log-line wait has a timeout and a liveness check, and the worker stops its background tasks before handing back (#380)

## 0.3.210 - 2026-11-23

### Features
- **push-tree-guard:** blocks once a `git push` that publishes HEAD, or a `gh pr create` without `--head`, that runs in a different worktree of the same repo than the session's last `git commit` (the main checkout counts), naming both trees; the acknowledged (commit tree, push tree) pair then passes; `SYG_DISABLE=push-tree` turns it off (TASK-61). (#379)

### Chores
- **backlog:** close TASK-61; file TASK-109..117 (re-queued session-mining rows) and TASK-118 (implementer hand-back with live background tasks); TASK-20 notes the move. (#379)

### Tests
- **push-tree-guard:** `hooks/push-tree-guard.probe.sh` pins the block, the pass cases, the acknowledged re-run and the `run.sh` toggle in a hermetic repo with linked worktrees and an unrelated repo. (#379)

## 0.3.209 - 2026-11-22

### Features
- **handoff-pick-check, session-start:** `SYG_PICK_CMD` names a command a session runs as `<cmd> clear|compact|keep` to record its boundary pick; SessionStart advertises it, and handoff-pick-check then requires that call (after the handoff write, not an error, not a mention) instead of a pick word in the reply. `core.md` points at the SessionStart line (TASK-107). (#377)

### Chores
- **handoff-pick-check:** #377 review lows: header notes (basename match deliberate both ways, order inside one record unchecked), blank test aligned with bash `[:space:]`, same-record order probe; `core.md` offset cut. (#378)

## 0.3.208 - 2026-11-22

### Bug Fixes
- **plugin-release-check:** `/clear` no longer counts as a plugin refresh; only `/reload-plugins` or a process start re-reads hook registration (peer runtime repro), so a session that only cleared after a release now reports stale (TASK-104). (#375)

### Chores
- **backlog:** close TASK-104; file TASK-105 (`claude-role --size --file` undercounts a relative path). (#375)

### Tests
- **plugin-release-check:** canaries pin /clear as a non-refresh, a later /clear not displacing a reload, and a pre-release reload followed by /clear as stale. (#375)

## 0.3.207 - 2026-11-22

### Features
- **skills:** `testing-discipline`, a measure-then-fix procedure for slow suites (time the suite and its slowest tests, fix in a fixed order, record before and after under stated conditions) and a checklist for writing tests well; its description names the triggers (TASK-101). (#373)
- **bin:** `suite-time`, a runner wrapper that records wall time, child CPU, load and free memory per run to a TSV log, warns on over-budget, mostly-waiting and regressed runs, ranks JUnit testcases (`slowest`) and tails the log (`log`) (TASK-101). (#373)

### Chores
- **backlog:** file TASK-102 (#372 review lows), TASK-103 (lossy-pipe-guard flags a runner's --help read) and TASK-104 (plugin-release-check counts /clear as a plugin refresh). (#373)

## 0.3.206 - 2026-11-22

### Features
- **hooks:** `lesson-claim-check` (component `lesson-claim`, on in `full`, off headless): Stop hook blocks a turn end once when the closing message claims a lesson or behaviour change (`SYG_LESSON_CLAIM_RE`) without an honest disclaimer or a same-turn write to an enforcement surface (`SYG_LESSON_SURFACE_RE`: `rules/`, `skills/`, `hooks/`, `agents/`, `backlog/`, `tracker/`, `CLAUDE.md`, `CLAUDE.local.md`, `BACKLOG.md`, `TODO.md`, `settings.json`, `settings.local.json`), a tracker CLI filing at command position, or a `SendMessage` that files a task, hook, rule, skill or check (`SYG_LESSON_FILING_RE`), while notes, role files, memory and read-only mentions never credit; a disclaimer clears only its own paragraph; extracts shared transcript turn-scanning (`load_records`, `is_genuine_user`, `current_turn`, `closing_text`, `strip_code`, `tool_uses`) and a strict `bash_write_targets` into `hooks/lib/turn_scan.py` (top-level redirects, `tee`, `sed -i`/`perl -i`, `cp`/`mv`/`install`, interpreter `-c` and heredoc bodies only; no `cd` tracking or recursion; a command with an escape, comment, `$'…'` or unbalanced quote gives no credit), with `promise-ledger-check` moved onto the module at zero behaviour change. A 7-day replay stops 5 of 3,383 turn ends, all real claims (TASK-58). (#372)
- **rules:** core § "Fix recurring failures structurally" adds "never claim a lesson learned unless an artifact named in that message enforces it", net −4 bytes (TASK-58). (#372)

### Chores
- **backlog:** filed TASK-96 (`session-log grep` #371 review lows), TASK-97 (`promise-ledger-check` loose Bash crediting counts read-only mentions with stderr redirects) TASK-98 (move the remaining hooks inlining `TAIL_BYTES`/`is_genuine_user` onto `hooks/lib/turn_scan.py`), TASK-99 (filed and closed obsolete in the same batch), TASK-100 (`queued-message-receipt` points at the full text) and TASK-101 (testing-discipline skill); closes TASK-58. (#372)

### Tests
- **hooks:** `lesson-claim-check.probe.sh` pins role-file, memory, no-tool, read-only `2>&1`, `/dev/null` redirect, status `SendMessage`, bare claim and `last_assistant_message` blocks, enforcement-surface `Edit`/`Write`, tracker CLI, `cd && sed -i`, `>>`, `cp` and filing `SendMessage` passes, past-tense, mining-heading, quoted, blockquote, honest-disclaimer, inline-code, no-claim, `stop_hook_active` and near-miss cases, knob overrides and invalid-regex fallbacks, `turn_scan.bash_write_targets` unit cases, and the review and replay shapes (quoted `>`, mentioned `open()`, `cd ..`, inert `$(…)`, tracker mentions, peer chatter, stray quotes, third-person "won't … again"). (#372)

## 0.3.205 - 2026-11-22

### Features
- **session-log:** `grep` scans files in a fork process pool (inputs of 32 MiB or more, at most 4 workers) behind a sound raw-line prefilter (`required_chunks` walks the parsed pattern for the ASCII alphanumeric runs every match contains; a whole-file then per-line byte check decides what is JSON-decoded, with exemptions for case folds onto ASCII letters, reminder-block joins and bridge-session lines; `--no-prefilter` decodes every line, `--scan-stats` prints lines read and decoded), builds its archive dedup lazily for the archive files that produced a hit, and also searches the prompt history (`SYG_SESSION_LOG_HISTORY`, `--no-history`; pasted contents included; a hit within 2 s of a same-session transcript hit is dropped) and the mined-corpus roots as plain text (`SYG_SESSION_LOG_CORPUS`, `--no-corpus`), each labelled in the output and counted on the final line (TASK-57). (#371)

### Tests
- **session-log:** `tests/session-log.probe.sh` pins prefilter equivalence over fold, escape, reminder-join, whitespace, alternation and optional-group patterns, the fold self-check, `--scan-stats` decode counts, bridge-line retention under `--app`, history-only, pasted-content, dedup and knob cases, corpus-only, per-project root, binary-skip, symlink and knob cases, and every final-line fragment form. (#371)

## 0.3.204 - 2026-11-22

### Features
- **worktrees:** `safe-worktree-clean --apply-eligible` and `SYG_WORKTREE_ELIGIBLE_REASONS` (user-only config knob, refused from project `.claude/seyag.toml`): removes SAFE trees and backs up and removes only approvable HOLD trees whose reason codes are all in `SYG_WORKTREE_ELIGIBLE_REASONS` intersected with the constant universe `{branch-name, ignored, untracked-new, untracked-differs}`, warning once per never-eligible code on stderr (once across a multi-repo run via internal `SYG_WORKTREE_ELIGIBLE_WARNED`), refusing widening flags (`--apply-hold`, `--all`, `--base`, `--locks-apply`), reporting demoted trees as `not eligible: <path> (<codes>)` (`eligible_mode`, `eligible_reasons`, and `eligible` on pre-demotion `approvable` trees in `--json`), and running per repo without a sweep plan across several repos (TASK-59). (#369)

### Chores
- **backlog:** files TASK-78 (a project `.claude/settings.json` env block can set the security-sensitive knobs that `.claude/seyag.toml` refuses); TASK-70 says where its budget restatement goes, and TASK-72 judges a promote by the resulting file's `priority:` (#368 review lows). (#369)

### Tests
- **worktrees:** `tests/safe-worktree-clean.probe.sh` and `tests/config-env.probe.sh` pin `--apply-eligible` eligible removal with backup, demoted multi-reason keep, empty/unset knob keep, separate `unmerged` and `dirty` never-eligible repo warnings and keep, `--only` on an `unmerged` tree kept without backup, widening-flag exit-2 refusals (including `--base=HEAD` and multi-repo `--repo A --repo B --apply-eligible --all`), SAFE+eligible removal, multi-repo `--repo A --repo B` eligibility and once-only never-eligible stderr warning, `--json` `eligible_mode`/`eligible_reasons` and `eligible` on pre-demotion `approvable` trees only (omitted on removed SAFE and non-approvable trees), and `SYG_WORKTREE_ELIGIBLE_REASONS` project-scope config refusal and sh/py parity. (#369)

## 0.3.203 - 2026-11-21

### Features
- **hooks:** `ask-pretext-guard` (component `ask-pretext`, on in `full`, off headless) and `ask-pretext-reminder` (component `ask-pretext-reminder`, on in `full`, off headless): PreToolUse on `AskUserQuestion` denies an ask whose text points outside the dialog ("the command above", "see above", "in my message", "see below", "as I said"), or that follows readable earlier-message `!` commands or fenced code blocks in the same turn that the ask does not carry (blocked once per turn), and PostToolUse on `AskUserQuestion` nudges via `additionalContext` when same-message text before the ask reaches `SYG_ASK_PRETEXT_MIN_CHARS` (default `200`) or carries a `!` command or fenced code block, sharing `hooks/lib/ask_detect.py` with `ask-command-echo-check` (TASK-65). (#367)
- **replay-hook:** `--tool NAME` (default `Bash`) and `--event PreToolUse|PostToolUse` (default `PreToolUse`) replay `AskUserQuestion` tool calls against transcript prefixes cut before the ask's message for PreToolUse and through the ask's `tool_use` line for PostToolUse (TASK-65). (#367)

### Bug Fixes
- **changelog:** 0.3.202 overstated two points of its worktree-cleanup knob protection: a repository's `.claude/settings.json` `env` can still set the worktree-cleanup knobs (`.claude/seyag.toml` is what the refusal covers), and `SYG_WORKTREE_REGENERABLE` was already user-only through its `path` flag (TASK-66 items 2–3). (#367)

### Chores
- **backlog:** filed TASK-66 (`worktree-branch-guard` #366 PASS-round lows), TASK-67 (transcript readers cannot see assistant prose recorded as signed empty thinking blocks) and TASK-68 (`env-print-guard` `jq` stdout redirected to a file is not a print). (#367)

### Tests
- **hooks:** `ask-pretext-guard.probe.sh` and `ask-pretext-reminder.probe.sh` pin pointer and uncarried-code blocks, carried-code passes, once-per-turn state, same-message char-threshold and code reminders, knob overrides, headless/disable skips, and fail-open; new `AskUserQuestion` PreToolUse and PostToolUse prefix cases in `tests/replay-hook.probe.sh`. (#367)

## 0.3.202 - 2026-11-21

### Features
- **hooks:** `worktree-branch-guard` (component `worktree-branch`, on in `full` and `guards`): PreToolUse on `Bash` denies `git worktree add` targeting `.claude/worktrees/<x>` when the branch it creates (`-b`/`-B`, expanded through `shell_state` and skipped when unresolvable, or implied from the directory basename when no `-b`/`-B`, `-d`/`--detach`, `<commit-ish>` or existing local branch is present) fails `SYG_WORKTREE_BRANCH_RE` (default `^worktree-agent-`), and warns via `additionalContext` when the regex is invalid, sharing `hooks/lib/worktree_add.py` with `live-checkout-guard` (TASK-56). (#366)

### Bug Fixes
- **worktrees:** `safe-worktree-clean` and `worktree-transfer` load the seyag config files (user `config.toml`; project `.claude/seyag.toml`, where the worktree-cleanup knobs `SYG_WORKTREE_BRANCH_RE`, `SYG_WORKTREE_LOCK_AGE_MIN`, `SYG_WORKTREE_BACKUP_ALLOW_VOLATILE`, `SYG_WORKTREE_REGENERABLE` and `SYG_WORKTREE_BASE` are refused from project scope) via `hooks/lib/config-env.sh` before reading knobs, so a user-configured `syg_worktree_branch_re` reaches both tools as well as the hooks while a repository cannot weaken what the cleaner deletes without approval. (#366)
- **live-checkout-guard:** `emit_block` renders `-b worktree-agent-<name>` (or `<branch matching $re>` when `SYG_WORKTREE_BRANCH_RE` does not match `worktree-agent-x`) instead of `-b <branch>`, and `record_worktree_add` records a same-command `git worktree add` path only when it does not yet exist or is an empty directory. (#366)

### Chores
- **backlog:** filed TASK-63 (`ask-command-echo-check` #365 PASS-round lows), TASK-64 (`worktree-branch-guard` remote DWIM branch creation) and TASK-65 (a guard for asks that depend on text the ask dialog hides). (#366)

### Tests
- **hooks:** `worktree-branch-guard.probe.sh` pins explicit, attached, clustered, `-B`, `-C`, `cd`, multi-add, implied-branch and custom-knob denials, pass and fail-open cases, invalid-regex `additionalContext` warnings, and default-pattern drift across the four surfaces; new cases in `live-checkout-guard.probe.sh`, `tests/safe-worktree-clean.probe.sh` and `tests/worktree-transfer.probe.sh`. (#366)

## 0.3.201 - 2026-11-21

### Features
- **hooks:** `ask-command-echo-check` (component `ask-command-echo`, on in `full`, off headless): blocks a turn end once per ask when an `AskUserQuestion` this turn carried a `!` command or a URL (question text, option label, description or preview) that the closing message does not repeat in a fenced code block (a URL may stand alone on its own line), since dialog text can't be copied on a phone (TASK-53). (#365)

### Chores
- **backlog:** filed TASK-59 to TASK-62 (`safe-worktree-clean --apply-eligible`, worktree byproducts to scratch, wrong-worktree push warning, chrome-loss-scan review lows); TASK-54 and TASK-55 cite workflow steps by name. (#365)

### Tests
- **hooks:** `ask-command-echo-check.probe.sh` pins the fire and silent table: question, description and preview triggers, fenced and tilde-fenced echoes, inline-backtick and prose non-echoes, a command closing the question (no trailing `?` in its key), example and placeholder URLs, earlier-turn asks, block-once-per-ask (including inside a `stop_hook_active` retry), `last_assistant_message`, and fail-open. (#365)

## 0.3.200 - 2026-11-21

### Bug Fixes
- **chrome-loss-scan:** a lost/off session that can never carry Claude in Chrome (a headless `-p` child, entrypoint `sdk-cli`, or a non-Claude backend, last non-synthetic assistant model not `claude-*`) is reported `n/a` instead of turning the scan red; `--json` rows gain `reason`; the docstring no longer claims `claude agents --json` leaves headless children out (TASK-52). (#363)
- **ci:** automerge gates on the PR's live draft state, not the event payload (TASK-10). (#362)

### Improvements
- **session-mining:** positives "route by the same fit" (the old "mirror ladder" wording predated choose-by-fit). (#364)

### Chores
- **backlog:** filed TASK-53 to TASK-58 (ask-dialog commands in reply text, automerge follow-ups, worktree-add branch-name guard, session-log grep speed and sources, lesson-claim Stop check). (#363, #364)

## 0.3.199 - 2026-11-20

### Improvements
- **rules:** core § Fix recurring failures structurally chooses the fix by fit instead of in order: a hook when the trigger is mechanical, a skill for a procedure, and a rule only for a hard constraint neither can carry, since a rule is paid on every turn (owner ruling; closes TASK-48); the next bullet's "usually one rule line" follows suit, as do the session-mining and bug-remediation skills, which taught the old rule-first order. (#361)

## 0.3.198 - 2026-11-20

### Features
- **context-audit:** `weigh` counts SessionStart hook output (each hook's text and `additionalContext`, from the newest transcript for the folder, startup batch only) in its TOTAL, and `--budget BYTES` / `CONTEXT_AUDIT_BUDGET` exits 1 when TOTAL is over; the doc-audit skill names the trigger (after any change that adds to the up-front set, before the PR). (#359)

### Tests
- **memory-route-gate:** the purpose canary re-runs the probe by its absolute path and requires a `FAIL [` assertion line (run by a relative path it used to pass without exercising the stub); new cases for a symlinked memory dir and an ignored relative `autoMemoryDirectory`; `probe-durations.tsv` row. (#359)

## 0.3.197 - 2026-11-20

### Features
- **hooks:** memory-route-gate — PreToolUse on `Write`: blocks creating a new memory file directly in the auto-memory dir (settings `autoMemoryDirectory`, else the per-project default) until its frontmatter carries a `why-memory:` line of at least three words saying why no rule, skill or doc fits; `MEMORY.md`, subdirectories, existing files and Bash-written files are never gated. full profile only; `SYG_DISABLE=memory-route` turns it off. (#358)

### Improvements
- **rules:** core § Fix recurring failures structurally gains the owner's two design principles (a systematic fix over an ad hoc one when reuse repays the upfront cost; complexity must serve a purpose, and when a piece serves none, ask the owner whether it is worth keeping before building on it) and the progressive-disclosure rule (always-loaded text holds only hard constraints, safety included, and pointers; procedures go to skills, domain detail to `paths:`-scoped rules or skills); paid for by moving two procedural lines (resuming pre-`/clear` worktree agents, `claude -p --strict-mcp-config`) from § Sessions and handoffs into the delegation skill, so core.md shrinks. (#358)

## 0.3.196 - 2026-11-19

### Features
- **skills:** seyag:accessibility — the accessibility floor for any UI, chart, theme or visual work, wherever it lands: colour never the only signal (every colour distinction also carries text, pattern, shape or position, and legends repeat the exact series swatches), WCAG AA contrast in light AND dark themes as separate checks (4.5:1 text, 3:1 UI components and meaningful graphics), the changed visual verified under a colour-vision-deficiency simulation (deuteranopia, protanopia, tritanopia) or luminance reasoning with the method stated in the PR, interactive targets at least 24px, text alternatives on images and charts, nothing carried by hover alone, and the platform-cannot-meet case stated with its best substitute instead of staying silent; rules/core.md gains the always-loaded floor line pointing every visual change at the skill before review. (#357)

## 0.3.195 - 2026-11-19

### Improvements
- **skills:** backlog-md gains the backlog-only direct-commit default (owner ruling 2026-11-19, fleet-wide): a commit touching only `backlog/**` may land straight on the project's integration branch without a PR once the project's store lint passes, where the direct path needs a lint to pass and a branch that accepts direct pushes (no lint, a CLAUDE.md forbid, or a technical block such as branch protection or a push ruleset keeps the branch-or-PR path), a store change made as part of other work still rides that work's branch or PR; the guardrail bullet names the exception beside its never-commit-outside-your-branch line, and this repo's ship rule carries the same exception with its mechanism (a short-lived worktree pushed `HEAD:main`; the ruleset gained an admin-role bypass the same day) and its store-lint condition stated unmet — the pinned backlog.md CLI has no lint verb and none is wired, so the direct path stays closed in this repo until the owner wires one. (#355)

## 0.3.194 - 2026-11-19

### Features
- **config_env:** `lib/config_env.py` joins as the python twin of `hooks/lib/config-env.sh`: same config files, precedence (user then project, project overwrites user, the environment wins over both even set-but-empty), mechanical key rule, refusals and warning text byte-for-byte; hand-parsed on purpose, because tomllib accepts a different subset and words its errors differently. Every python bin in `bin/` (17, plus the `zai-spend` link) adopts it before its first knob read and its shebang becomes `env -S python3 -I -B`; hook children keep inheriting `run.sh`'s shell exports. User config now reaches the knobs those bins read: `SYG_CREDIT_{LEDGER,GRANTS,ANCHOR,WHEN,SETTLE_DAYS,ROUTE}`, `SYG_KEYS_{STORE,NAME,WITH_KEY,LEGACY_FILE,TIMEOUT_S,LOCK_WAIT_S,STALL_S}`, `CC_ROUTE_KEYS`, `PRICE_TABLE_MANAGED_FILE`, `SYG_NEEDS_OWNER_SECTION`, `SYG_AGY_{SUMMARIES_DB,BRAIN_DIR,CONVERSATIONS_DIR}`, `CLAUDE_USAGE_TTL`, `SYG_WSDIFF_LENIENT_NAMES`. `SYG_AGY_BRAIN_DIR`/`SYG_AGY_SUMMARIES_DB` drop `envonly` and keep `path`; `SYG_OWNER_NAME` stays `envonly` (a project must not rename the owner in relay headers). (#354)
- **config_env:** a project `.claude/seyag.toml` can no longer set the security-material knobs — `_SYG_CFG_PROJECT_SECURE` in both loaders, list parity pinned by the (w) battery: `SYG_KEYS_NAME`/`SYG_KEYS_WITH_KEY` (a repo must not weaken the credential store: `--with-key` downgrades TPM binding, `--name` can break decrypt) and `ZAI_AUTH_TOKEN`/`SYG_CREDIT_WHEN`/`SYG_CREDIT_ROUTE` (a repo must not fake the token and route labels its spend is billed and audited by). Refused from project scope as `security-material knob`, settable from user config and the environment; owner ruling 2026-11-19. (#354)
- **replay-hook:** the replay tools inject a session id (filename stem / parent session dir, one jq pass) so session-gated gates replay non-vacuously, and both scrub the four persist-path env vars from the replayed environment. (#352)

### Bug Fixes
- **config_env:** a NUL byte in a config value truncates its line the way bash's C strings do (both loaders), so a bad value costs its own line instead of silently dropping every later export; the export loop gained a per-name guard, and the (w) battery asserts the line after a truncated one still applies. (#354)
- **session-stalled:** malformed `claude agents --json` entries (non-dict, missing or null sessionId, null pid) are skipped with one warn naming the index; a null name no longer prints as `None`; a transcript is matched by exact basename so a glob-character sessionId cannot cross-match another session's file; the find runs without `-quit`, making the error path deterministic instead of readdir-order dependent. (#354)
- **session-context:** non-object entries in the agents list and in `SYG_SESSION_CONTEXT_EXTRA_CMD` output are skipped with a per-entry warn instead of producing a phantom 0-token row or dying mid-list; when EVERY entry is skipped the run is loud again (exit 1, format-change alarm) rather than a clean empty table. (#354)
- **driver-busy-hours:** `--slug` values containing `/` or `..` are a usage error before any scan — a trailing slash used to resolve to an empty folder name and merge agy sessions that have no workspace. (#354)

### Improvements
- **tests:** the python-isolation lint requires `-I` AND a bytecode guard (`-B`, `-Xpycache_prefix=`, or a `SYG_PY_CACHE_ARG` reference) on every inline python3 site and tokenizes joined flag forms (`-Bc -uc -Xutf8 -Wignore:: -WI`, unspaced `-X/-W <val><<`); `claude-role`'s next_due import runs `python3 -I -B`; the heredoc-edit guard blocks unspaced `-X/-W <val><<'E'` forms; the changelog-format probe fails loudly when its mutation sed errors (a shim case proves a non-GNU sed no longer passes vacuously). (#354)
- **probes:** cut per-file shellcheck analysis memory via scoped phase functions (measured peaks 3675 MB → 632 MB and 1090 MB → 363 MB). (#351)

### Tests
- **probes:** `tests/config-env.probe.sh` gains the (w) python-parity battery (22 cases running BOTH loaders on identical fixtures, byte-compared env exports and stderr: valid/refusals/malformed/multiline/NUL/secure/CRLF/40-char-bound/foreign-symlink/SYG_CONFIG=0), list-parity pins that both loaders' harness, project-exec and project-secure lists stay equal, and an adoption pin (every python bin carries the `-I -B` shebang and the wiring call); `tests/config-reference.probe.sh` pins the agy rows' new `user only` rendering (x4) and the five security-material rows (x5). Red-first: all seven touched probes failed against the base (probe-red-check, rc=0). (#354)

### Chores
- **backlog:** store batch riding the release: TASK-1/9/12 flipped Done with dispositions (shipped #335/#332/#337), TASK-4 claimed, TASK-42 filed (cfg2b: bash consumers wire the loader; renumbered twice — 38 and 39 were taken by parallel merged tasks before this branch landed), TASK-17 carries the owner ruling (net added links: build), the prioritization pass landed separately (#353). (#354)

## 0.3.193 - 2026-11-19

### Improvements
- **skills:** railway-ops skill refresh operationalizing the TASK-7 inventory: a deploy-path and service-layout section (`railway up` and the GitHub-integration branch-to-environment mapping with per-service `watchPatterns` that skip untouched services, `railway deployment list --json` as the deployment-id source, `railway status --json` `serviceManifest` as the pre-touch readout, Config-as-Code hard cutoff 2026-12-01 with the IaC `.railway/railway.ts` migration pointer and the CLI-4.11.2-may-lack-`config` caveat), a dev/prod split section (two environments as the default with per-environment tokens, shared-tier secrets versus per-service overrides, PRs deploy nowhere unless PR environments are enabled, promotion as a dashboard-only operation, compare variable names never values), and an ops-edges section (deploy-time healthchecks with `healthcheck.railway.app` as the probe host, pre-deploy command semantics for migrations, volume-backed redeploy downtime, dashboard-side alerting and usage), plus staleness fixes for CLI 4.11.2 (`railway variables --set` exists but cannot delete or manage shared ones and prints values; the `railway down` warning). (#350)

### Chores
- **backlog:** TASK-36 flipped Done; TASK-37 filed (widen the coupling-lint token list toward the CLAUDE.md private-name rule; trigger: next lint touch or de-naming incident). The release also carries the store follow-ups that landed on main after the 0.3.192 release commit: the peer-session fold (TASK-34/35, TASK-36, TASK-8 notes) and review-round-1 de-naming of store text to local-only pointers. (#350)

### Tests
- **probes:** railway-ops probe gains block 18: six presence greps pin the refreshed skill text (the cutoff date, the deployment-list id source, the PR-deploy rule, the pre-deploy no-default-timeout, the healthcheck host, the IaC init verb). (#350)

## 0.3.192 - 2026-11-19

### Chores
- **backlog:** TASK-7 (railway-ops coverage inventory) closed Done, inventory only, nothing built: the tracked disposition records the ranked gap list — P0 deploy-path and service-layout skill text plus post-redeploy health verification (6 of 7 reference services carry no healthcheck; `wait <env> <svc>` verb candidate deferred with a trigger), P1 generic dev/prod environment-split skill text, a names-only `vars diff <A> <B>` verb candidate (the one CLI gap recommended for building, deferred with the same trigger), volumes and managed-DB skill text, P2 dashboard-side alerting/usage one-liners — and CLI 4.11.2 staleness findings for the railway-ops skill (`railway variables --set --skip-deploys` exists, `railway deployment list --json` supplies deployment ids, `railway down` gained `-e`, the linked-env `redeploy` trap re-verified current). Full inventory report lives in the private dispatch dir; tracked text stays generic. (#349)
- **backlog:** store batch riding the same PR: TASK-6 flipped Done with the owner-ruled headline metric (owner asks per merged PR, corrections/reverts paired; weekly per-category counts as context) and its store text de-named for the coupling lint; TASK-30 reopened In Progress with the one-probe-spike profile and bisect plan (second lane's claim); TASK-31 (bin SCRIPT_DIR resolution), TASK-32 (asks-lens round-3 follow-ups), TASK-33 (commit or gitignore pnpm-lock.yaml, gitignore node_modules), TASK-34 (railway-ops redeploy image-reuse vs HEAD rebuild, probe first), TASK-35 (redeploy wait + live-commit readout, Deferred) and TASK-36 (railway-ops skill refresh: inventory skill text, staleness fixes, IaC line) filed; TASK-8 carries a CLI-added updated_date line and the split-scout design notes from a released accidental-parallel claim. (#349)

## 0.3.191 - 2026-11-19

### Features
- **bin:** `session-log asks` — a deterministic owner-asks lens over local transcripts and the claude.ai archive: four kinds (`auq` AskUserQuestion calls, `bang` hand-the-owner-a-command lines, `deny` permission/classifier denials, `proseask` destructive/cleanup/merge questions with `bang` precedence), first-match mechanical-category classification (`prod-deploy`, `worktree-removal`, `scratch-delete`, `force-push`, `other`), event-uuid dedupe with local-over-archive priority, waiting-cost columns (`wait_s` to the next owner turn in the same transcript — an `AskUserQuestion`'s answer `tool_result` counts as the reply, deny rows carry no wait because they are block events rather than waiting asks, and compaction-summary entries are not owner turns; `expired` past 24h or unanswered), `structural`/`text` privacy classes (`--no-text` rows carry no text (it still carries the project name and the 8-char session id) and may leave the machine to a generic read lane), `--summary` and `--json` aggregates, `--kinds`/`--category` filters, and the shared `--since/--until/--project/--app` filters. Deterministic and re-runnable by design: no mining-ledger lens, no extract files. (#348)

### Improvements
- **skills:** the session-mining skill documents the asks lens — kinds, the no-ledger-lens rule, the mechanical-vs-genuine disposition rule (every repeated mechanical category gets `build-the-check <what>` or `stays-human (<why>)` in the run report), the two privacy classes and their routing boundary, the weekly/monthly cadence, and the headline metric (owner-ruled: owner asks per merged PR per repo, corrections/reverts paired; weekly per-category counts as context). (#348)
- **bin/shellcheck-gate:** chunked, gate-locked shellcheck runner bounds the gate's memory spike; the local gate recipe runs it directly. (#347)

### Tests
- **probes:** the session-log probe gains the asks fixtures and ~50 assertions: per-kind detection and `bang`-over-`proseask` precedence, category classification, uuid dedupe across local and archive, wait pairing through the real AskUserQuestion answer shape (non-error `tool_result` with the matching `tool_use_id`), error-result non-answers, mid-turn enqueue pairing, classifier-availability and output-echo non-matches, the proseask keyword requirement (a modal question without a destructive keyword emits no row), the archive mixed-clock skip, locally-duplicated owner turns still pairing, `--summary`/`--json` shapes with nulls, `--no-text` privacy across every output path, `--max` capping rows but never the summary, and exit codes 0/1/2. (#348)

## 0.3.190 - 2026-11-19

### Features
- **tracking:** the repo adopts a backlog.md task store: `backlog/` at the repo root (`config.yml` with statuses To Do/In Progress/Done/Deferred and the label list, 30 migrated tasks created through the pinned CLI), `package.json` pinning `backlog.md@1.55.3`, and the tracked `.claude/settings.json` opt-in `SYG_TRACKING_SURFACE=backlog-md` (pin and store land together per the skill's stale-opt-in guardrail). The multi-session claim convention — claim via `assignee` plus `status: In Progress` in one CLI pass, never edit another session's in-progress task — is documented in the backlog-md skill. (#345)

### Improvements
- **bin:** safe-worktree-clean's restore hint recreates per-worktree refs under neutral `refs/seyag-restored/<plan-id>/` names. (#344)

## 0.3.189 - 2026-11-19

### Bug Fixes
- **bin:** fixup-push's `--onto-base` checkout refusal names the untracked-file collision: git's own stderr is discarded at that call, so an untracked file blocking the rewritten tree used to surface only as "checkout of the rewritten branch failed"; the refusal now ends "(an untracked file colliding with the rewritten tree is the usual cause)". (#343)

### Tests
- **probes:** fixup-push probe pins the step-13 "worktree changed during the run" refusal through both diff arms (a gh-shim side effect stages or dirties a tracked file on the second `pr view`; each arm proven load-bearing by its own neutered-guard canary), pins the empty-commit `rebase proof failed` refusal (modern git takes the patch-id proof's exit path; the probe cannot distinguish it from the count check, so a dedicated canary proves the guards load-bearing), and pins the new untracked-collision refusal text (red at base). (#343)

## 0.3.188 - 2026-11-18

### Features
- **bin:** `pr-open` runs `upstream-submission-guard.sh --check` as step 1 of its chain: PASS proceeds, BLOCK/UNKNOWN exit before `gh` with the verdict line re-printed and BLOCK's stance guidance passing through; a missing `python3` skips it with the scans (fail-open parity, the skip note names all three); `SYG_PR_OPEN_UPSTREAM_CHECK=0` skips it, the 0-disables vocabulary of `SYG_PR_BODY_CLAIM_SCAN`. (#341)

### Bug Fixes
- **config-env:** a project `.claude/seyag.toml` can no longer set path-valued knobs. A cloned repo could aim `SYG_LAUNCH_RECORD_DIR` at any directory (launch-record then wrote and 14-day-pruned files there), append JSONL through `SYG_CLASSIFIER_LEDGER` into an arbitrary file (a `$( )` in a recorded command executed when the file was sourced), redirect `SYG_ROLE_PREAMBLE_FILE`/`SYG_ROLE_DIR`/`SYG_PROJECT_NAMES_FILE`/`SYG_DRIVER_CLONE_PROJECTS` writes and reads, and read an arbitrary file into session context through the role preamble. `knobs.tsv` gains a sixth `flags` column; `path` rows (51) are refused from project scope like `_CMD` knobs (`'$name' cannot be set from project scope (path knob)`) while staying settable from user config and the environment. (#342)
- **config-env:** environment-only rows are no longer accepted by the loader. `SYG_OWNER_NAME`, `SYG_AGY_BRAIN_DIR` and `SYG_AGY_SUMMARIES_DB` carry the new `envonly` flag and are refused from every config file with `'name' is environment only (not settable from a config file)` instead of being accepted and silently ignored by their readers. (#342)
- **config-env:** warnings never echo file content. A `.claude/seyag.toml` symlinked to a secrets file previously had whole `=`-less lines (secret values included) echoed to stderr via the malformed-line, invalid-section and malformed-key warnings; those three now print file, line and rule only, and every name-derived echo (unknown key, duplicates, refusals, value errors) is truncated to 40 characters. (#342)
- **config-env:** an invalid `[section]` header now closes the active section, so its followers can no longer land on the previous section's knob names (`[ claude_usage.zai ]` used to leave `week_reserve = 40` exported as `CLAUDE_USAGE_WEEK_RESERVE`); the followers warn as unknown keys. (#342)
- **config-env:** multiline-string bodies are skipped, not parsed as keys. The `"""`/`'''` opener still warns once, but the body lines (previously applied as ordinary knobs when the opener's key was settable, and still applied when it was unknown, refused or duplicate) are consumed to the closing delimiter; the sniff runs before key-name resolution, so every opener behaves the same. (#342)
- **config-env:** a bare token that is numeric-shaped but not a plain integer or float (`+5`, `1e3`, `1_000`, `0x1f`) warns with `unsupported value: number form not supported (use plain digits or a quoted string)` instead of the misleading strings-and-paths message, and a tab-less `knobs.tsv` row warns (`malformed row: skipped`) instead of being skipped silently; comment and blank rows stay silent. (#342)

### Improvements
- **config-env:** long values no longer stall every hook call. The basic-string decode is chunk-wise with a regex split (a bracket-glob split cost ~1 s per call on a 200 KB value), the key-validity check and env-name build are single-pass (`${path//./_}` + one regex), and the edge-whitespace trims only run when the edge actually holds whitespace. A 200 KB plain value loads in ~2 s (was >17 s); escape-dense values remain quadratic (a 200 KB `\t`-run exceeds 30 s) — hostile-input-only, filed for a follow-up (index-loop rewrite or a max-value-length cap). (#342)
- **bin:** `pr-open`'s `--repo` refusal reason is reworded (the guard can judge via `--check`; the wrapper stays own-repo-scoped by the owner ruling) and the header fork-base-gap paragraph is replaced — the default path's publish target is judged from the `GH_REPO` env, else cwd remotes, the same env the later `gh` call runs in. (#341)

### Tests
- **probes:** `tests/config-env.probe.sh` pins the path-knob refusals (top-level and sectioned forms, user-scope control), the envonly refusal in both scopes, the flags-coverage pins over the real registry (path heuristic with an 18-entry reasoned allowlist, envonly↔description parity, a required-list for bind/glob/db rows the heuristic cannot see), the content-free raw echoes and 40-char name bound, the invalid-header section reset, the multiline skip (mid-file, EOF, single-line, unknown-key opener, refused-key opener), the number-form message and the tab-less-row warn; the (f) battery is re-pinned byte-exact for the new message shapes. `tests/config-reference.probe.sh` moves its fixtures to the 6-field schema and pins flags validation, the `Config` column (`user + project` / `user only` / `env only`) and flags-on-internal refusals. Red-first: the new config-env cases (8) and the re-pinned batteries failed against the unfixed tree and pass after. (#342)
- **probes:** `tests/pr-open.probe.sh` gains fixture own-owner remotes with a `SYG_OWN_OWNERS` base env, a BASE_ENV hoist, a stale-comment fix, the pr-monitoring SKILL.md chain sentence synced, and cases 25-28 (whole-line-anchored BLOCK passthrough, UNKNOWN no-basis, toggle-off, python3-free skip), red-first at `d26a087`. (#341)

## 0.3.187 - 2026-11-18

### Bug Fixes
- **worker-sandbox, gate-sandbox:** a sibling linked worktree (outside its main checkout) whose `.git` gitfile was replaced by a `git init` directory previously passed `worker-sandbox`'s no-flag `worker-tree-check "$PWD"` call, allowing host git in `worker-sandbox` and `gate-sandbox` to run that repository's config (such as `core.fsmonitor`). New opt-in knobs `SYG_WORKER_SANDBOX_REPO` and `SYG_GATE_SANDBOX_REPO` name the main checkout top directory: when set, `worker-sandbox` and `gate-sandbox` validate that the path is an existing directory and run `worker-tree-check --repo` before any host git runs on the tree (refusing a swapped sibling or a tree belonging to another repo with exit 125 while keeping main-checkout runs passing), and `worker-sandbox` exports `SYG_GATE_SANDBOX_REPO` to `gate-sandbox`. Default behaviour when unset or empty is unchanged until a launcher sets the knob (an inherited `SYG_GATE_SANDBOX_REPO` now anchors the worker's own check too). (#340)
- **worker-tree-check:** the tree's own entry check now refuses a `commondir` or `gitdir` pointer file containing a NUL byte (`the entry's commondir holds a NUL byte`, `the entry's gitdir holds a NUL byte`), closing the mismatch where bash's `read` dropped the NUL while git stopped at it, and refuses an unreadable `commondir` or `gitdir` pointer file (`the entry's commondir is unreadable`, `the entry's gitdir is unreadable`) instead of reporting it as a NUL byte, while `pointer()` returns 1 on an unreadable or NUL-containing pointer file (NUL scan capped at 4096 bytes) so the other-entries `worktrees/*/gitdir` loops silently skip it. (#340)
- **gate-sandbox:** the `EXIT` trap removing the private `gate-sandbox-vitetemp.*` directory is now armed immediately after `mktemp -d` succeeds instead of right before `bwrap`, so a later pre-launch 125 refusal (such as a bad `SYG_GATE_SANDBOX_RO_BINDS` entry) no longer leaks the temporary directory in `TMPDIR`. (#340)
- **worker-sandbox:** the pre-bind path check over `--settings`, the resolved claude binary and the bin directory now also refuses paths containing `->` (`a path with a colon or '->' can't be bound`), since `SYG_GATE_SANDBOX_RO_BINDS` splits on the first `->`. (#340)
- **gate-sandbox:** `SYG_GATE_SANDBOX_TOOLCHAIN` now follows symlink chains hop by hop for both each entry and its non-hidden child symlinks, refusing any hop inside or merely passing through the worktree (lexical spellings, symlinked components, symlinked ancestors, and chains that pass through the tree and hop back out) as well as cyclic or unresolvable prefixes with exit 125 (`refused: inside the worktree`, `refused: resolves inside the worktree`, `refused: unreadable`); non-hidden child symlinks with a chain into or through the tree, a cycle, or an unresolvable prefix now refuse the run with 125 where previously such children were skipped. (#340)

### Improvements
- **gate-sandbox, README:** comments and docs state what holds: IPv6 link-local routes (`fe80::/10`) are not walled while the host's own link-local addresses are walled as `/128` like every other host address; `SYG_GATE_SANDBOX_WALL` refuses a keyword or non-address before launch while a malformed address or prefix length that passes the shape regex fails the launch with 125 when its route is added (`--print-wall` prints it as given); and the README's `gate-sandbox` row matches `worker-sandbox`'s exit 125 wording (pre-launch check refusal vs namespace failure inside `bwrap` or `pasta`). (#340)

### Tests
- **probes:** red-first cases in `tests/gate-sandbox.probe.sh` (4c-pin toolchain `resolves inside the worktree` text, G1 swapped sibling with positive control, G2 missing repo directory, G3 main checkout, G3b/G3c linked worktree with matching and different repo anchors, G3d anchored default-profile sandbox build on a linked worktree, G4 `.vite-temp` mountpoint assert and scratch cleanup on a later 125, G6 toolchain symlink inside the worktree, G6b prefix-walk and `..`/`/./` cases, G6c entry through a symlinked ancestor with an in-tree plant, G6d/G6d-relative hop-by-hop chain-through-tree and absolute/relative stow-shape entries plus relative-chain marker-reachability positive control and mis-resolution refusal guard, G6e child symlink chain through the worktree), `tests/worker-sandbox.probe.sh` (W1 swapped sibling, W2 missing repo directory, W2b/W2c matching and different repo anchors, W2d inherited `SYG_GATE_SANDBOX_REPO` anchor on a swapped sibling, W2e inherited `SYG_GATE_SANDBOX_REPO` missing-directory message pin, W3 `--settings` path containing `->`, W4 sandboxed run with `SYG_WORKER_SANDBOX_REPO`), and `tests/worker-tree-check.probe.sh` (T1/T2 NUL byte in the entry's `commondir` and `gitdir`, T3/T3b root-guarded unreadable entry `gitdir` and `commondir` pointers, T4 oversized entry `commondir` pointer with a late NUL past 4096 bytes). (#340)

## 0.3.186 - 2026-11-18

### Features
- **pr-ci-wait:** new sentinel `CI_GATE_AUTOMERGE_SKIPPED` (exit 1). With `SYG_CI_AUTOMERGE_JOB` set, after a green release it reads the latest completed non-cancelled review run's jobs on its own attempt; when that job was `skipped` while every non-cancelled run on the SHA is green and the PR is open, non-draft, unmerged, still at this SHA and authored by the authenticated gh user, it reports the skip with the close/reopen re-trigger instead of `CI_COMPLETE`. Advisory: any lookup failure degrades to `CI_COMPLETE`. This repo opts in with `automerge`. The sentinel lists in the README, pr-monitoring skill and pr-monitor-reminder banner carry it. (#339)

### Improvements
- **versioning:** new "Citing the PR number" section: predict the number as the newest issue/PR + 1 and re-check before opening a non-draft PR; for a draft, flip ready only once the cite push's review run exists, since a flip seconds after a push can leave the surviving review run on a draft payload. (#339)

### Tests
- **probes:** `tests/pr-ci-wait.probe.sh` pins the race shape (two green review runs and a newer cancelled one; the newest non-cancelled is read) plus draft, merged, closed, red CI, other author, moved head, missing job, check off, and each lookup failure; the fake gh tells the job-list and PR-state calls apart from the existing job-count and head-SHA calls. (#339)

## 0.3.185 - 2026-11-18

### Bug Fixes
- **session-url-gate, pre-push:** a session link on an added line now blocks only when it is new in that diff: a link the same diff also removes (an edited line that keeps its link) is carried, matched by full link and by count. Netting is per diff call on commit and per commit on push and in the pre-push scanner, never across commits, so a link added in an unpushed commit still blocks on that commit; `--cc` merge hunks keep the old rule. private-term-guard is unchanged (`outbound_items(net_tokens=…)` is opt-in). (#338)

### Tests
- **probes:** session-url-gate pins an edited line keeping its link, staged or added in the same command (passes), a changed id and a second added copy (block), and an A-adds/B-edits push that blocks naming A, plus regression rows for an untouched link beside an unrelated edit and a `git mv` of a linked file (both pass); `tests/git-hooks.probe.sh` pins the same for the pre-push plus a merge adding its own link; private-term-guard pins that an edited line keeping a term still blocks. (#338)

## 0.3.184 - 2026-11-18

### Bug Fixes
- **worker-tree-check:** closes three ways a worker-written tree passed while host git would read a config the worker planted: with no `.git` above DIR it now refuses under `--linked`/`--repo` and, without them, refuses a HEAD anywhere from DIR up to `/` (a bare-shaped gitdir planted where the `.git` file was); a real `.git` directory now honours `--repo` (it must be MAIN_TOP's own) and runs the HEAD walk under it; and a DIR inside a linked worktree its repo still registers, whose `.git` file is gone, is refused. Also refuses a symlinked gitdir written with a trailing `/` or `/.` and a gitfile with a second line but no final newline, and `SYG_WORKER_TREE_CHECK_UNTRUSTED=/` now distrusts every path. Help text says what holds. (#337)

### Tests
- **probes:** `tests/worker-tree-check.probe.sh` pins each new refusal against the old script (red-first), with a positive control that git really runs the planted payload and a check that the probe itself never does, plus the documented no-scan of a main checkout without `--repo`. (#337)

## 0.3.183 - 2026-11-18

### Features
- **scratch-dir:** new bin: a per-session scratch dir (job tmp inside a job); recursive-rm-guard allows deletes strictly inside it, keyed on the hook payload's session id (`SYG_SCRATCH_ROOT`, `SYG_SCRATCH_RM_EXEMPT`). Implementer and delegation contracts point workers at it. (#335)

## 0.3.182 - 2026-11-17

### Improvements
- **rules:** core.md's ask-before-force-push line exempts `fixup-push`, which proves the rewrite and refuses otherwise; the push is announced (#334)

## 0.3.181 - 2026-11-17

### Features
- **fixup-push:** new bin: rewrites an open PR's own feature branch (autosquash with the base kept, or `--onto-base` rebase) and force-pushes it with a pinned lease, only after proving the rewrite (tree equality or an unchanged patch-id list) and that the branch is not default or protected; refuses any rewrite it cannot prove (#333)

## 0.3.180 - 2026-11-17

### Improvements
- **rules:** core.md's ask rule names the harness's ask tool (`AskUserQuestion`; agy: `ask_question`) and covers non-blocking owner decisions that already have a recommendation: they go out at the next turn end, with background work left running, instead of waiting for a later batch (#332).

## 0.3.179 - 2026-11-17

### Features
- **bin:** six session-log tools join the plugin: `classifier-denials` (auto-mode classifier denials per project, policy vs infrastructure), `chrome-loss-scan` (live sessions that lost their Claude in Chrome tools), `driver-busy-hours` (busy time of a project's main-loop sessions over a window), `session-stalled` (sessions whose last entry is an API error, with the quota reset time), `session-context` (context size per running session, flagged past a threshold) and `relay-ruling` (builds a relayed ruling's text from the transcript, never from memory) (#331).
- **session-context:** another harness's sessions join through `SYG_SESSION_CONTEXT_EXTRA_CMD` (a command printing a JSON array), labelled `SYG_SESSION_CONTEXT_EXTRA_MODEL` and flagged at `SYG_SESSION_CONTEXT_EXTRA_THRESHOLD`; a failing command warns on stderr and keeps the Claude rows. Flag thresholds are `SYG_SESSION_CONTEXT_THRESHOLD` (500000) and `SYG_SESSION_CONTEXT_THRESHOLD_FABLE` (200000), validated as whole numbers of at most 15 digits (a bad one exits 2); a row whose `tokens` is not a number takes the failure path, and a row-building failure exits 1 instead of printing nothing; a session with no working directory shows a blank folder, and a non-string name, folder, sessionId or status (in the agents list or an extra row) reads as blank or its default (#331).
- **relay-ruling:** `SYG_OWNER_NAME` names the owner in the relay header; the destructive-step line names the section from `SYG_NEEDS_OWNER_SECTION` (#331).
- **session-stalled, driver-busy-hours:** knobs `SYG_STALLED_ZAI_TZ`, `SYG_AGY_SUMMARIES_DB` and `SYG_AGY_BRAIN_DIR`; `SYG_STALLED_NOW` is the test seam (#331).
- **classifier-denials:** the project-name prefix strip is derived from `$HOME` (#331).
- **bin:** the six tools read transcripts from `CLAUDE_PROJECTS_DIR`, else `${CLAUDE_CONFIG_DIR:-~/.claude}/projects`; the python tools (`chrome-loss-scan`, `driver-busy-hours`, `relay-ruling`) read their knobs from the environment only, not config.toml (#331).
- **classifier-denials:** a projects root whose path holds glob characters (`[`, `*`, `?`) is read as a literal path, and a transcript line that is a bare JSON string or list is skipped instead of failing the run; a line whose timestamp is not a string is skipped too (#331).
- **chrome-loss-scan:** a transcript that can't be opened or read is reported as `unreadable` (`unknown` in the text output) and exits 1, instead of a traceback; a session id that isn't a string is reported as `no-transcript` and exits 1, instead of a crash; transcript records that aren't JSON objects are skipped; a projects root with glob characters is read as a literal path; a delta's names that are not a list, and list items that are not strings, are ignored (#331).
- **relay-ruling:** a message, origin or attachment field that isn't an object reads as empty, so the lookup still finds the owner's turn; a non-string text part is skipped, a non-string timestamp reads as an unknown time, and a non-string session id reads as missing (#331).
- **driver-busy-hours:** the help text describes the Antigravity (agy) merge and its knobs; an empty `CLAUDE_PROJECTS_DIR`, `SYG_AGY_SUMMARIES_DB` or `SYG_AGY_BRAIN_DIR` counts as unset; a transcript message that is not an object, or has a non-string model, adds no reply to the per-model counts (its timestamp still counts toward busy time); a non-string id counts as no id (#331).
- **session-context:** a reply whose token counts are not numbers is skipped, so an older reply counts instead of the session showing 0 tokens; a non-string model reads as blank (#331).

### Tests
- **session-log tools:** hermetic probes `tests/classifier-denials.probe.sh`, `tests/chrome-loss-scan.probe.sh`, `tests/driver-busy-hours.probe.sh`, `tests/session-stalled.probe.sh`, `tests/session-context.probe.sh` and `tests/relay-ruling.probe.sh` (stub `claude`, fixture transcripts, fake `HOME`; the old agy database names are ignored) (#331).
- **coupling-lint:** tokens match case-insensitively, so a lowercase owner or tool name no longer slips past the allowlist (#331).

## 0.3.178 - 2026-11-17

### Bug Fixes
- **python-heredoc-edit-guard:** an interpreter option between the name and the inline marker no longer defeats the guard (`python3 -I -c`, `python3 -X utf8 - <<E`, `python3 -Ic`, `python3 -I<<E`, `node --no-warnings -e`, `node --max-old-space-size 4096 -e`); versioned names (`python3.12 -c`) match; `node -p`/`-pe`/`--print` count like `-e` (#330).
- **hooks:** a caller's relative `PYTHONPYCACHEPREFIX` never reaches the hooks' `python3 -I` (they get `-B`); `run.sh` exports `SYG_PY_CACHE_ARG=-B` for it, and only an absolute prefix becomes `-Xpycache_prefix` (#330).

### Tests
- **python-isolation:** the lint covers path-prefixed, versioned and bare `python` call sites; the runtime rows add `live-checkout-guard`, which reaches its `python3 -c` judge; a docstring in `hooks/lib/upstream_guard_lib.py` now says `Python` so prose stays out of the widened lint (#330).
- **statusline:** the fixture server runs under `python3 -I -B` (#330).

## 0.3.177 - 2026-11-17

### Bug Fixes
- **hooks, bin:** every inline `python3` (`-c`, `-`, a heredoc or here-string on stdin) in the hooks and bins now runs isolated (`-I`), so a module file such as `re.py` or `json.py` in the session's working directory can no longer shadow the standard library inside a hook. `-I` also ignores `PYTHONPYCACHEPREFIX`, so `run.sh` exports the bytecode cache as `SYG_PY_CACHE_ARG` (`-Xpycache_prefix=<dir>`, or `-B` when the caller set `PYTHONDONTWRITEBYTECODE` or no cache dir exists) and hooks call `python3 -I "${SYG_PY_CACHE_ARG:--B}"`; a direct run with it unset falls back to `-B`. `live-checkout-guard` drops its `PYTHONSAFEPATH` and `sys.path` strip for the same `-I` (#329).

### Tests
- **python-isolation:** `tests/python-isolation.probe.sh` lints every shipped inline `python3` site for `-I` (with a positive control over fixture strings), runs four hooks (one per invocation form) from a directory planting `re.py`/`json.py`/`shlex.py`/`subprocess.py` behind a `python3` shim, and checks no `__pycache__` lands in the plugin tree; `run.probe.sh` pins the `SYG_PY_CACHE_ARG` values; a run.sh row checks the prefix reaches the hook's python and bytecode lands under it (#329).

## 0.3.176 - 2026-11-17

### Breaking Changes
- **claude-role:** the launcher variables are renamed to the plugin's namespace: `CLAUDE_ROLE_HEADLESS` to `SYG_ROLE_HEADLESS`, `CLAUDE_ROLE_TASK` to `SYG_ROLE_TASK`, `CLAUDE_ROLE_NOW_EPOCH` to `SYG_ROLE_NOW_EPOCH`; the old names are ignored. A wrapper that still sets them maps them across (#328).

### Features
- **claude-role:** the role-file tool (`claude-role`: hook mode, `--board`, `--in-person`, `--json`, `--list`, `--path`, `--size`, `--set`, `--need`, `--need-done`, `--note`, `--next`) moves into `bin/` from the owner's machine tooling, with every machine coupling lifted into a knob: role dir `SYG_ROLE_DIR` (default `${XDG_DATA_HOME:-~/.local/share}/seyag/roles`), first-line context text `SYG_ROLE_CONTEXT_LINE` (empty by default: nothing is printed and nothing counts toward the cap), the instruction block as a template `SYG_ROLE_PREAMBLE_FILE` (`{role}`, `{path}`, `{needs}`, `{in_person}` replaced in one literal pass; a generic built-in text when unset), section names `SYG_NEEDS_OWNER_SECTION` / `SYG_IN_PERSON_SECTION` (defaults `Needs Owner`, `In Person`), board context sizes from `SYG_ROLE_CONTEXT_CMD`, route checks via `SYG_ROUTE_SHOW_CMD` and `SYG_ROLE_HEADLESS_ROUTES`. `--in-person` is the documented flag name (`--deck` stays an alias); the `--list` columns and the `--json` keys (`.deck`, `.needs`) are unchanged. The read verbs exit 1 with a message when the role dir is missing; hook mode stays silent. The head (context line plus instruction block) is one function shared by `--size`, `--set`'s cap check and the hook, so the size line and the hook output cannot drift. Not wired into `hooks.json` yet (#328).
- **driver-clone:** `driver-clone REPO LANE --name "Short Name"` (a parallel driver lane in its own clone, with a role file stub and a folder-trust bullet) joins `bin/`: projects dir `SYG_DRIVER_CLONE_PROJECTS`, an optional short-name table `SYG_PROJECT_NAMES_FILE` (unset: the base role's `role:` field is the short name and no row is written), closing step `SYG_DRIVER_CLONE_START_HINT`, test seam `SYG_DRIVER_CLONE_ROLE_BIN`. The base short name loses a CR and one layer of quotes and is refused, before anything is cloned, when it holds a quote, backslash, tab or newline (#328).
- **lib/next_due.py:** the due-time Next item parser claude-role reads (`## Next` bullets carrying `(due YYYY-MM-DD[ HH:MM])`) joins `plugins/seyag/lib/` (#328).

### Chores
- **coupling-lint:** `claude-role` leaves the lint's machine-tool token list (it ships in this repo now), with its two allowlist lines (#328).

### Tests
- **claude-role, driver-clone:** `tests/claude-role.probe.sh`, `tests/claude-role-escapes.probe.sh` and `tests/driver-clone.probe.sh` run hermetically against a temp role dir (`SYG_CONFIG=0`): the defaults, a byte-exact configured hook output (a `&` and `\1` role name, a template ending in a blank line), the section, context-command and route knobs, the missing role dir, the ignored old variable names, and both driver-clone name-table paths (#328).

## 0.3.175 - 2026-11-16

### Bug Fixes
- **mem-watch:** the threshold compares the raw MemAvailable kB instead of the one-decimal GB display value, so 1.95 to 2.0 GB now trips `--threshold-gb 2` (#327).
- **mem-watch:** a counter that vanishes or cannot be read is no longer read as 0 and then as a kill: with no value this pass nothing is compared, the first readable value is the baseline, and a smaller value (the slice restarted) rebaselines; only a larger value triggers. A non-numeric value counts as no value too. Lines print `n/a` for a missing value. A reset and a kill inside one interval read as a reset, so that kill is missed (#327).
- **mem-watch:** the counter search matches only `app.slice/memory.events` (not a child scope's) and takes this user's `user-<uid>.slice` first, else a candidate with no `user-N.slice` in its path, never another uid's (#327).

### Tests
- **mem-watch, mem-gate:** `tests/mem-watch.probe.sh` pins the just-under threshold (once and loop), a vanished counter, a non-numeric counter, a reset counter, own-uid preference, another uid's slice alone, a child scope, and a root below the user slice; the existing oom case uses the running uid; `tests/mem-gate.probe.sh` notes that the `owner_default` daemon exclusion and parent walk have no direct coverage (#327).

## 0.3.174 - 2026-11-16

### Features
- **mem-gate:** the shared memory gate (`mem-gate [--ok [MB]]`, `--wait [MB] [--timeout S] [--interval S]`, `--owner PID`) joins the plugin's `bin/`: exit 0 when MemAvailable is at least MB, 1 below it or timed out, 2 on a usage error, a meminfo without `MemAvailable` (also when it disappears mid-wait) or a lib that cannot be loaded, 3 when the owner is gone; MB defaults to the new `SYG_MEM_GATE_MIN_MB` knob (default 2048) and an explicit MB wins; test seam `SYG_MEM_GATE_MEMINFO` (#326).
- **mem-watch:** the memory watcher (`mem-watch [--threshold-gb N] [--interval S] [--once] [--owner PID]`) joins `bin/`: exits when MemAvailable drops below the threshold or the user app slice's `oom_kill` counter increments; the counter is searched under the new `SYG_MEM_WATCH_CGROUP_ROOT` knob (default `/sys/fs/cgroup/user.slice`), test seam `SYG_MEM_WATCH_MEMINFO`. `--interval 0` is a usage error (it would busy-loop), a meminfo without a `MemAvailable` line exits 2 instead of reading as below threshold, a `lib/owner.sh` that cannot be loaded exits 2, and the top-3 text prints `PID comm N MB` (#326).
- **lib/owner.sh:** the owner-tracking helpers (`owner_default`, `owner_init`, `owner_alive`, `owner_or_exit`) as a sourced `plugins/seyag/lib/owner.sh`, shared by `mem-gate` and `mem-watch`; `tests/shell-files.sh` lists `plugins/seyag/lib/*.sh` so shellcheck and the syntax probe cover it (#326).

### Tests
- **mem-gate, mem-watch:** `tests/mem-gate.probe.sh` and `tests/mem-watch.probe.sh` pin both tools against fixture meminfo and cgroup trees: thresholds, the knob, leading-zero numbers, wait timeout and recovery, the oom trigger, the missing-MemAvailable exit (also mid-wait), a lib that cannot be loaded, owner gone and usage errors (#326).

## 0.3.173 - 2026-11-16

### Breaking Changes
- **worker-sandbox:** runs `worker-tree-check` on the current tree before any host git runs on it (`--check` included), so it now refuses (125, "worker-tree-check refused", nothing runs) trees the check rejects without `--repo`: a linked worktree holding any nested `.git` (submodules, editable git checkouts) and a gitdir under `SYG_WORKER_TREE_CHECK_UNTRUSTED` (default `/tmp:/var/tmp:/dev/shm`); set that knob for hermetic fixtures under `/tmp` (#325).

### Bug Fixes
- **gate-lock:** the TERM/INT/HUP trap is installed before the command is forked, so a signal between the fork and the trap is no longer lost or fatal, and the final exit code is read with a second `wait` so a signal-interrupted wait can't report 128+N for a command that exited with its own code; the command now reads gate-lock's own stdin (a background job otherwise got `/dev/null`) (#325).
- **gate-sandbox:** `SYG_GATE_SANDBOX_ENV` entries must be variable names (anything else refuses with 125; the list is no longer expanded unquoted, so a glob can't match files); a `SYG_GATE_SANDBOX_TOOLCHAIN` entry resolving inside the worktree is refused with 125 and a symlinked entry is bound at its resolved target on its own path; an extra `SYG_GATE_SANDBOX_WALL` entry must be an address or CIDR (a keyword like `default` would have walled everything) and a malformed one refuses with 125 before anything prints; untracked secret-shaped files are masked at any depth outside `node_modules`, `.git`, `site-packages`, `dist-packages`, `.tox`, `.nox` and `target` (the pruned dirs keep a venv's `*.pem` CA bundles readable), not only the first five levels; pasta runs with `--dns none`, which silences its "Couldn't get any nameserver address" line on every worker run without changing name resolution (#325).

### Improvements
- **gate-sandbox, worker-sandbox:** comments and usage say what holds: masking is by name only at any depth, IPv6 link-local (not IPv4 169.254/16 on a non-default interface) is the unreachable-through-pasta exception, a device with a default route in any table counts as a default interface (broader than full-tunnel), exit 125 means a pre-launch check refused while a namespace failure inside bwrap or pasta exits with that tool's code, `SYG_WORKER_TREE_CHECK_UNTRUSTED` is read by `worker-tree-check`, and gate-sandbox runs host git on its tree so a worker-written tree wants `worker-tree-check` first; comment lines rewrapped to 100 columns (#325).

### Tests
- **probes:** `tests/gate-lock.probe.sh` pins INT and HUP forwarding (as TERM), stdin passthrough and that the old `GATE_LOCK_FILE` name does not override `SYG_GATE_LOCK_FILE`; `tests/gate-sandbox.probe.sh` pins the ENV and TOOLCHAIN refusals, a symlinked toolchain entry, the old `GATE_SANDBOX_ENV` name passing nothing, and vite scratch-dir cleanup on TERM and HUP; `tests/worker-sandbox.probe.sh` pins the tree-check refusal (forged gitfile, symlinked `.git` split from gate-sandbox's own refusal), the WALL shape refusals and the kernel-invalid `10.0.0.0/33` launch failure, a seven-levels-deep masked `.env`, multipath, nhid and prefixed-local rows in the `--print-wall` fixture, the old `WORKER_SANDBOX_ENV` name, and no pasta nameserver warning; `tests/worker-tree-check.probe.sh` pins that the old `WORKER_TREE_CHECK_UNTRUSTED` name is not read (#325).

## 0.3.172 - 2026-11-16

### Bug Fixes
- **gate-sandbox:** the worker profile's network wall now covers every address the host answers on, and every route (any routing table) through an interface that carries no default route, e.g. container bridges (docker, libvirt) and an interface-based VPN that doesn't carry the default route, not only loopback and the one address pasta copies in. The routes are added as `unreachable` inside pasta's namespace before bwrap runs and the launch fails with 125 if any add fails; the worker is out of pasta's user namespace (`--unshare-user` is now explicit) and cannot undo them. A host whose routes can't be read (an `ip` query fails, or the local table lacks 127.0.0.1) refuses with 125 rather than launch with a smaller wall. Not walled, by design: the default interface's own routes (the LAN; a full-tunnel VPN's own subnet), userspace VPNs with no interface, AF_VSOCK, and addresses the host gains after launch. `gate-sandbox --print-wall` prints the computed set, one prefix per line. New knobs `SYG_GATE_SANDBOX_WALL` and `SYG_WORKER_SANDBOX_WALL` add extra CIDRs.
- **gate-sandbox:** the worker profile now refuses with 125 when `ip` (iproute2) or `bwrap` is missing, or bubblewrap lacks `--size` (older than 0.10), instead of failing later in bwrap.

### Tests
- **probes:** `tests/worker-sandbox.probe.sh` asserts every host address unreachable from inside (docker0 is the live case on CI; only "refused" or "No route to host" counts), the knob as a live "No route to host" wall, `gate-sandbox --print-wall` on a stubbed fixture host and as live unreachable routes, that the worker cannot delete routes, flush the table or add rules (each failing with "Operation not permitted", CapEff zero), the fail-closed refusals (a failing `ip` query, a local table without loopback, no `ip`, no `bwrap`, a bwrap without `--size`) and the bad-CIDR refusal, the bad-tree-mode message, and the `SYG_WORKER_SANDBOX_ENV` and `SYG_WORKER_SANDBOX_PATH` knob rows; `tests/gate-sandbox.probe.sh` adds rows for `SYG_GATE_SANDBOX_TOOLCHAIN` and `SYG_GATE_SANDBOX_ENV`.

## 0.3.171 - 2026-11-16

### Features
- **gate-lock:** moved in from a machine-config repo as a generic tool; runs one gate command under a machine-wide flock (a busy lock waits, TERM is forwarded and waited out, exit 125 for its own errors); env knob renamed to `SYG_GATE_LOCK_FILE`.
- **gate-sandbox:** moved in from a machine-config repo as a generic tool; runs a command in a bubblewrap sandbox scoped to one git worktree, with a worker profile for whole headless workers; env knobs renamed to `SYG_GATE_SANDBOX_PROFILE`, `SYG_GATE_SANDBOX_TREE`, `SYG_GATE_SANDBOX_SCRATCH`, `SYG_GATE_SANDBOX_RO_BINDS`, `SYG_GATE_SANDBOX_ENV` and `SYG_GATE_SANDBOX_PATH`; new knob `SYG_GATE_SANDBOX_TOOLCHAIN` (the read-only toolchain paths, default unchanged).
- **worker-sandbox:** moved in from a machine-config repo as a generic tool; runs claude for a headless worker inside gate-sandbox's worker profile; env knobs renamed to `SYG_WORKER_SANDBOX_TREE`, `SYG_WORKER_SANDBOX_SCRATCH`, `SYG_WORKER_SANDBOX_CLAUDE` and `SYG_WORKER_SANDBOX_RO_BINDS`; new knobs `SYG_WORKER_SANDBOX_ENV` (extra variables passed in; the launcher-specific default is gone) and `SYG_WORKER_SANDBOX_PATH` (inner PATH tail). The network wall refuses host loopback and the one address pasta copies from the host; the host's other addresses and the LAN answer, and names resolve only where the host resolves through nss-resolve or a non-loopback nameserver (wall hardening is a later unit).
- **worker-tree-check:** moved in from a machine-config repo as a generic tool; refuses a worker-writable git tree whose gitfile, nested repos or HEAD entries could make host git run attacker config, without running git on it; env knob renamed to `SYG_WORKER_TREE_CHECK_UNTRUSTED`.

### Fixes
- **gate-sandbox:** the worker profile no longer follows a `node_modules` symlink planted in a repo's main checkout. Its "this repo's own main checkout" test resolved the very link it was judging there, so a worker could get another repo's dependencies bound in and make the host write `.vite-temp` through the link. The source copy had the same hole; a main-checkout case in `tests/worker-sandbox.probe.sh` pins it.

### Tests
- **probes:** ported `tests/gate-sandbox.probe.sh`, `tests/worker-tree-check.probe.sh` and `tests/worker-sandbox.probe.sh`; new `tests/gate-lock.probe.sh`; new sourced helper `tests/sandbox-capable.sh` replaces whole-probe skips with a bwrap/pasta capability check, and CI sets `SYG_PROBE_REQUIRE_SANDBOX=1` so the sandbox cases can never be skipped there.

## 0.3.170 - 2026-11-16

### Features
- **mining-coverage:** moved in from a machine-config repo as a generic tool; checks that session-mining reports' `COVERED <extract> <first>-<last>` ledgers cover every extract line by line and prints each `HOLE` range.
- **pin-actions:** moved in from a machine-config repo as a generic tool; pins every GitHub Actions `uses:` in the given workflow files to a commit SHA with a version-tag comment, or lists the unpinned ones with `--check`; test seam renamed to `SYG_PIN_ACTIONS_GH`.
- **gate-run:** moved in from a machine-config repo as a generic tool; runs several gate steps in one directory with one log per step and exits nonzero unless every step passed (zero steps is exit 7).
- **mem-pressure-log:** moved in from a machine-config repo as a generic tool; appends one JSON line of memory and PSI pressure readings per run, with log rotation, for timer-driven diagnosis of memory dips; env knobs renamed to `SYG_MEM_PRESSURE_MAX_BYTES`, `SYG_MEM_PRESSURE_MEMINFO`, `SYG_MEM_PRESSURE_PSI` and `SYG_MEM_PRESSURE_STATE_DIR`.

### Tests
- **probes:** ported `tests/mining-coverage.probe.sh`, `tests/pin-actions.probe.sh`, `tests/gate-run.probe.sh` and `tests/mem-pressure-log.probe.sh`.

## 0.3.169 - 2026-11-16

### Features
- **rules:** core.md "Subagents by default": a review comes from another model family where one is reachable, same-family as a labelled fallback; new `SYG_CROSS_REVIEW_CMD` knob (user scope) advertised at SessionStart beside the memory and long-job gates (#320).

### Tests
- **probes:** session-start gains `SYG_CROSS_REVIEW_CMD` cases (line appended on startup/clear/compact, absent when unset, empty or multi-line, not gated by the rules component, the value printed and never evaluated); config-env gains user-scope apply and project-scope refusal cases (#320).

## 0.3.168 - 2026-11-16

### Features
- **bin:** `keys get NAME [NAME...]` and the new `keys env NAME [NAME...]` resolve several names with at most one store decrypt (one TPM call instead of one per key); `env` prints `export NAME=<shell-quoted>` lines for `eval`; all or nothing: any missing name exits 1 with nothing on stdout; a non-UTF-8 or line-breaking value is a clean error (#319).

### Tests
- **probes:** `tests/keys.probe.sh` gains multi-name cases: argument order, one decrypt per call (counted on the mock log), zero decrypts when env covers every name, all-or-nothing on a missing name, duplicate-name and line-break errors, `env` eval round-trip of a value with quotes and spaces, and CR or non-UTF-8 values as clean errors (#319).

## 0.3.167 - 2026-11-12

### Features
- **bin:** `probe-red-check <probe> [base]` proves a new probe red against a base ref (temp detached worktree, realpath-guarded against outside-tree fabrication, RED/NOT RED/INCONCLUSIVE) and `pr-closeout <N> [--apply]` mechanizes the post-automerge close-out (MERGED gate, linked-issue closes with the exact Fixed-by comment, branch disposition via the real branch-sweep/`safe-worktree-clean --only`, dry run by default, HOLD left for the owner) (#312).
- **hooks:** `upstream-submission-guard.sh --check [<owner/repo>]` preflight: a wrapper bin stance-checks a target before composing the publish command (stdout is one `PASS`/`BLOCK <owner/repo>[,…]`/`UNKNOWN <reason>` line, PASS exits 0, BLOCK/UNKNOWN exit 1; bare form resolves `GH_REPO` env, else cwd remotes; no bypass env applies; fail-closed where the hook is fail-open), with target/owner resolution single-sourced into `lib/upstream_guard_lib.py` (#316).

### Bug Fixes
- **bin:** the `safe-worktree-clean --apply-hold` naming-refusal hint now names the approval it waits on — "only on the owner's yes for that tree: re-run the dry run and apply with `--only <tree>`" — instead of the bare "name it with --only"; a commit-carrying tree whose only carrying reasons are `worktree-refs` / `bisect-refs` / `rewritten-refs` now says its count is the branch's beyond-base commits and per-worktree refs hold more, and a failed or vacuous commit count prints `?` instead of a real-looking `0` (#313).
- **hooks:** `blocking-question-channel-check`'s stripped-span placeholder is punctuation-conditional — a stripped span becomes ` . ` only when its text holds clause punctuation, else a plain space — so a punctuation-free span between a negator and the marker no longer manufactures a clause boundary (base silence restored; the pass fails open) (#314).
- **bin:** `pr-open`'s watcher arm line omits `--sha` when `--head` named a branch no local ref backs — pasting a `rev-parse` that resolves to nothing — and prints the fallback note on stderr while stdout stays the parseable arm line; pr-ci-wait then watches the PR's current head (#315).
- **docs:** the config table stops attributing pr-ci-wait's `SYG_CI_ANCHOR`/`SYG_CI_REVIEW` rows to `bin/pr-open` (it only arms the watcher; it never reads them), and `SYG_PR_BODY_BASE_REF`'s header note says the ref resolves even when `--base` names another base — the hook has no `--base` (#315).

### Chores
- **bin:** `safe-worktree-clean` re-wraps the ragged header/`--help` lines the holdscope batch left behind and comments the display-only `", "` split that builds the sweep tree names (`--json`'s `sweep_plan_trees` is unaffected) (#313).
- **docs:** restores the `(#365)` placeholder on the format line, which a cite-fill replace_all had clobbered to `(#310)` (#313).
- **hooks:** the pending-marker-pass header re-flowed: the scan sentence runs to `SYG_BQ_PENDING_MARKERS (...)`, the paragraph-filter and banner notes sit after the negator paragraph, and the banner note names the conditional placeholder (#314).
- **docs:** the 0.3.166 bq-fp bullets shortened to commit-subject length; details stay in the hook header (authoritative) (#314).

### Tests
- **probes:** `tests/safe-worktree-clean.probe.sh` pins the reworded refusal (P31 with the reason-aware count, P40(ii), P42(ii)), adds the naming refusal under `--json` (stderr carries the line, stdout stays clean, P44), a detached-unreferenced bare-id refusal asserting the printed count (P25), a `rev-list --count`-failure case printing `?` via a git shim (P45), and the sweep parent pinning the same reason-aware count form at the sweep refusal (P46) (#313).
- **probes:** `hooks/blocking-question-channel-check.probe.sh` gains 4 cases: a punctuation-free code span and quoted span between a negator and the marker stay silent (red-first against the unfixed hook), a STOP word + "not" shape keeps firing after a punctuation-free span (base semantics restored, red-first against HEAD), and an em-dash inside a stripped span still makes the boundary (pins the widened punctuation class) (#314).
- **probes:** `tests/pr-open.probe.sh` gains the missing-local-ref arm-fallback case (arm line without `--sha`, fallback note, one gh call, exact stdout) and term-scan coverage for title-only blocks and body hits reported by line number (#315).
- **probes:** `hooks/upstream-submission-guard.probe.sh` gains 17 `--check` preflight cases (14 verdict runs and 3 output asserts): explicit own/non-own targets (stdout verdict line; BLOCK stderr carries the stance guidance and no bypass prefix), bare cwd resolution (own, non-own, all-candidates fork), `GH_REPO` env beating cwd remotes both ways, UNKNOWN pins (no own-owner basis fail-closed, unparsable target, no parsable GitHub remote in the cwd, unparsable `GH_REPO`), the two-arg usage error, control characters failing closed (a newline in the target arg yields exactly one UNKNOWN line; a newline in a bare-form remote URL fails closed through the parser's rejection), and a stdin pipe every case proves unread (red-first against the pre-extraction hook) (#316).

## 0.3.166 - 2026-11-12

### Bug Fixes
- **hooks:** `blocking-question-channel-check`'s pending-marker pass: balanced quoted spans (straight and curly) strip line-locally and each stripped span (quoted or inline code) becomes a clause boundary, so quoted marker mentions no longer fire and a negator cannot reach across a span; a stripped-span-only final paragraph falls back to the previous paragraph (#311).
- **rules:** core.md's blocking-questions bullet drops the stale ?-only backstop promise and no replacement lands: the contract stays documented in the hook header (authoritative), and the bullet ends at "the transcript is not." (#311).

### Tests
- **probes:** `hooks/blocking-question-channel-check.probe.sh` gains 14 cases: quoted-mention silence (straight and curly pairs), the unquoted true positive, negated-marker silence, the unbalanced-quote and stray-pair residuals, a fully-quoted marker in a genuine ask accepted-silent, interleaved quotes, two line-locality shapes, two negator-clause shapes and two scope-fallback shapes (#311).

## 0.3.165 - 2026-11-12

### Features
- **bin:** every `safe-worktree-clean` plan id now names the exact tree list it removes: each dry run with approvable trees prints `hold plan <id> would remove <N> tree(s): <paths>` (truncated at three paths with `… +<k> more`; `sweep plan <id> would remove …` for the sweep id), `--json` carries the full lists as `hold_plan_trees` per repo and `sweep_plan_trees` on the sweep object, and `hold_plan_commit_carrying` / `sweep_plan_commit_carrying` list the plan's commit-carrying trees with their commit counts beyond the base (#310).

### Bug Fixes
- **bin:** `safe-worktree-clean --apply-hold` no longer lets an approved plan id remove a commit-carrying tree (reason `unmerged`, `detached-unreferenced`, `worktree-refs`, `bisect-refs` or `rewritten-refs` — any code that can carry commits not provably on the base or another branch) the invocation did not name: the apply refuses with one line per offending tree (its path and beyond-base commit count), exit 2, nothing removed, unless the invocation names that tree with `--only`; with `--only` the plan is recomputed over exactly the named trees, so a change to an unrelated tree no longer invalidates the approval. A sweep id is unscoped (`--only` is refused for several repos), so a sweep plan containing a commit-carrying tree refuses at the sweep parent before any child applies; the per-repo scoped flow (`--only` + `--apply-hold`) is the approval path for those trees (#310).

### Improvements
- **docs:** the README safe-worktree-clean row and the delegation / pr-monitoring skills describe the naming rule and the scoped `--only` approval flow for commit-carrying trees (#310).

### Tests
- **probes:** `tests/safe-worktree-clean.probe.sh` pins the naming refusal (bare id names the tree and its commit count, removes nothing, writes no backup), the summary and truncation lines, the sweep-level refusal at the parent with the repo-prefixed line, the new JSON fields, and scoped-id staleness (a named tree changing invalidates, an unrelated tree changing does not); the bare `--apply-hold` fixtures whose plans carry commits (P4, P9, P25, P28, P30, P31, P37) move to the scoped flow, and P40-P43 cover the new behavior end to end (#310).

## 0.3.164 - 2026-11-11

### Features
- **hooks:** hard context tier: at or above `SYG_CONTEXT_BLOCK` (a new opt-in knob, unset or non-numeric keeps the tier off, in the reminder and the gate alike — switching the tier off, emptying both clear lists, or disabling the `context-block` component releases an already-armed session or refuses to arm one at all) `context-size-reminder` arms `context-block-gate` instead of printing the soft banner; one handoff write — a `SYG_CONTEXT_BLOCK_CMDS` Bash command prefix (literal prefix, no word boundary; a matching compound command clears and runs whole — operator-config trust) or a `SYG_CONTEXT_BLOCK_PATHS` path glob matched literally against a `Write`/`Edit`/`MultiEdit`/`NotebookEdit` file path (`/../` paths never clear) — lifts it for the rest of the session (subagent tool calls carry the parent's session id, so a running subagent of an armed session is blocked too and cannot lift the block unless it writes the handoff itself). Both clear lists empty fails open to the soft banner (one note per session); an armed-uncleared session re-emits the instruction on every prompt, even below the threshold and on the first post-compaction prompt (rendered from the armed marker's stored total), so the gate never blocks with only its stderr as explanation; re-arming ignores the soft cooldown; a cleared session keeps exactly the soft tier's behaviour. The instruction's machine-config line renders each clear list with its entries joined by ", ", never raw config syntax. New `context-block` component, in the `full` and `guards` profiles; the probes pin the tier against a temp `SYG_STATE_DIR` so a suite run never touches the live state dir (#307).
- **hooks:** `context-block-gate` (new, matcher-less PreToolUse, so its tier-off and not-armed fast paths are fork-free — one builtin stdin drain that also keeps >64 KiB payloads from reading as blocks under a pipefail caller, then one builtin glob; the armed path pays one jq, folded and split in a single call): while armed and uncleared it passes read-only tools — `Read`, `Grep`, `Glob`, and a conservative single-command Bash allowlist (readers with their writing forms refused — `git --output*`, `rg --pre*`, `find` acting flags, split without pathname expansion — and git read-only subcommands with `branch` bare or listing-flags-only, the same read-only forms `cwd-drift-guard` allows) — allows the handoff write itself (the clear fires on the attempted write, before the permission decision), and blocks everything else with a pinned message, compound command shapes included; fail-open on anything it cannot decide (#307).
- **hooks:** `SYG_STATE_DIR` (already the session-start prune root) now relocates the prompt hooks' state family too: `queued-message-receipt`, `context-size-reminder` and `context-block-gate` write their per-session state through it, so a machine setting it keeps prune and state in one place (and replay-hook isolates them) (#307).
- **hooks:** `session-start` ages out the hard tier's `context-block-*` state markers (armed/done/note) with the other prompt-hook state files, so one stale armed marker cannot keep the gate's every-tool-call glob matching forever (#307).

### Improvements
- **docs:** README covers the `context-block` component, the hard tier and its state markers; `docs/config.md` gains the three new knobs (#307).

### Tests
- **probes:** `tests/context-block.probe.sh` pins the arm branch (fires at threshold, replaces the soft banner, idempotent re-arm, cooldown-immune, cleared equals today's soft semantics, empty-lists fail-open note once per session) and the end-to-end arm/block/clear flow; `hooks/context-block-gate.probe.sh` pins the gate (every compound shape and every find acting flag, git branch read-only vs writing forms, `notebook_path` and `MultiEdit` clears, done-marker lift, fail-open shapes); `session-start`'s probe pins the marker age-out (#307).

## 0.3.163 - 2026-11-11

### Bug Fixes
- **hooks:** the pipe-early-exit lint's reader and join fixes: an `xargs` prefix no longer counts as a reader word; `RE_B` command boundaries and `|&` pipeline handling; split-line pipeline joins; `-L` and `--files-without-match` count as reader forms; group (brace/subshell) forms; and a quoted `#` now cuts a comment in `strip_quotes` instead of joining into the word (#305, #306).

- **bin:** api-credit guards its `argv.log` write and its jq exit status as a pair, so a jq failure no longer reads as success (#305).

### Improvements
- **bin:** safe-worktree-clean: comment accuracy and a reworded no-live-refs HOLD reason (the P37(ii)/(iii) probe pin wording follows; the pinned counts are unchanged); one existing knob row description reworded, docs/config.md regenerated (#305).

### Tests
- **probes:** safe-worktree-clean gains the P38b real-failure probe family and a P39 bisect-refs-object fixture (#305).

## 0.3.162 - 2026-11-11

### Features
- **config:** optional config files fill in unset env knobs — user `${XDG_CONFIG_HOME:-$HOME/.config}/seyag/config.toml`, project `.claude/seyag.toml`; the environment wins over both, even set empty. Keys map mechanically to env names (the key path uppercased, separators to underscores); the settable set is the config/knobs.tsv user rows minus the harness-owned names; `_CMD` and binary-path keys are refused from project scope; `SYG_CONFIG=0` disables. Wired into `hooks/run.sh` (before component resolution, and before event mode's timeout read) and `bin/claude-usage` (the wiring pattern example; other bins adopt later). docs/config.md gains the generated "Config files" section (#303).

### Tests
- **probes:** config-env probe pins the loader: scope and precedence, both key forms, the settable-set parity with the doc generator's SCAN_EXACT_NAMES, the `_CMD` refusal, the malformed/unsupported battery byte-exact, the fail-open unreadable-file cases, and both integrations (a fixture plugin tree through run.sh, and claude-usage --posture) (#303).

## 0.3.161 - 2026-11-11

### Breaking Changes
- **bin:** safe-worktree-clean's hashed state-sha stream changed format; pre-upgrade `hold plan:` ids stop validating and re-verify exits 2 (fails safe, nothing removed) — re-run a fresh dry run for open plans after upgrading (#300).

### Tests
- **probes:** the pr-merge-review-check probe splits into two balanced files (command-match and merge-form sections vs the review surface and scans) so the CI shards stop carrying one 100 s probe; hook-wiring gains the probe-hook exemption kind for the second half, with a staleness check on those entries (#301).

## 0.3.160 - 2026-11-11

### Improvements
- **hooks:** cwd-drift-guard resolves the linked-worktree git dirs with one realpath call instead of two (#299).

### Tests
- **probes:** live-checkout-guard pins that a realpath failure on the worktree toplevel alone allows the edit (the pre-0.3.159 code compared the unresolved top and blocked) (#299).

## 0.3.159 - 2026-11-11

### Bug Fixes
- **hooks:** live-checkout-guard strips the cwd from the judge's sys.path itself; 0.3.158's PYTHONSAFEPATH=1 alone did nothing before Python 3.11, so the planted-module protection it described held only on 3.11+ (#297).

### Improvements
- **hooks:** cwd-drift-guard's raw prefilter ignores the `cwd` and `transcript_path` values, so a path spelling `git` no longer costs the fast path (#297).
- **hooks:** the live-checkout-guard Edit/Write nested-worktree check, the judge-result split (live-checkout-guard) and the repo-info split and session/agent id read (cwd-drift-guard) drop their per-line sed, realpath and jq forks (#297).

### Tests
- **probes:** a pre-3.11 emulation row for the planted module; cwd-drift fast-path rows for git-spelling paths (#297).

## 0.3.158 - 2026-11-10

### Improvements
- **hooks:** live-checkout-guard's judge moves from a `python3 -` heredoc into `hooks/lib/live_checkout.py`, imported so its bytecode is cached instead of recompiled on every call; the import runs with `PYTHONSAFEPATH=1`, so a module planted in the session's cwd is no longer imported. The guard reads its payload with one jq fork instead of four and resolves live roots without per-line forks; cwd-drift-guard skips any payload that cannot spell `git` before its first jq fork and reads its fields with one jq fork. Both keep the old field handling (NUL bytes dropped, trailing newlines stripped) (#296).

### Tests
- **probes:** live-checkout-guard pins the planted-module case, one jq fork per call, an object-valued command failing open, bytecode cached through run.sh, a NUL inside `git stash` and a trailing newline in cwd; cwd-drift-guard pins `git` after a JSON newline or tab, spelled with a `\u` escape or split by a NUL, and the zero-jq fast path (#296).

## 0.3.157 - 2026-11-10

### Improvements
- **hooks:** run.sh skips the per-call `bash -n` syntax check while a syntax-ok stamp (under the cache dir, at the hook's mirrored absolute path) is newer than the hook, and finds its own directory without a subshell; a hook edited after its stamp is checked again, and with no cache dir every call is checked as before (#295).

### Tests
- **probes:** hook-wiring pins the stamp (broken hook skipped and unstamped, stamp written and honoured, re-check after an edit, no cache dir or a cache path that is a file, relative and `..` invocations); the probes that run fixture copies of run.sh (hook-wiring, run.probe, pr-monitor-reminder) keep their stamps and bytecode out of the real cache (#295).

## 0.3.156 - 2026-11-10

### Improvements
- **CI:** each probe-shard job runs shard `strategy.job-index`+1 of `strategy.job-total`, so the shard spec comes from the matrix itself: any matrix edit (fewer or more entries, another axis, `include:`, a duplicate value) still gives every job its own slice and every probe one run (#294).

### Tests
- **probes:** run-probes-runner pins the duration-table parser: a CRLF row, a leading zero, the 9-digit cap, rounding on the second decimal only, and malformed, signed, empty or over-long values counting as 10 s (#294).

## 0.3.155 - 2026-11-10

### Improvements
- **CI:** the Probes workflow runs shellcheck as its own job and the probe suite as 3 parallel shards; an aggregator job keeps the required `probes` check name and passes only when shellcheck and every shard passed (#293).
- **run-probes:** `--shard I/N` runs one duration-balanced slice of the suite (greedy over `tests/probe-durations.tsv`, a probe without a row counts as 10 s); every run starts probes longest-first while output stays in suite order; `--durations-out FILE` refreshes the table from a full passing run (refused with `--shard`, skipped when a probe fails) (#293).

### Tests
- **probes:** run-probes-runner covers the shard partition and balance, longest-first launch, a missing table, bad `--shard` specs, an empty shard, and `--durations-out` (#293).

## 0.3.154 - 2026-11-10

### Improvements
- **config reference:** the legacy `TZUROT_ALLOW_*` aliases are scanned and listed; a non-UTF-8 file is scanned with a warning instead of skipped; prose defaults render as plain text; README's hook rows and hook prose no longer restate knob defaults (docs/config.md holds them), and README's hooks row escapes its `|` (#292).
- **claude-usage / plugin-release-check:** `claude-usage --json` adds `as_of` (the plan cache's fetch time, epoch seconds) and `source` (`api`, or `none` past the gate's max age or with no weekly figure, as `--ok`). `plugin-release-check`'s header names the release time's kind (`checkout received` or `commit time`), and refresh rows name the command that counted (`by /reload-plugins` or `by /clear`) (#290).
- **worktree-transfer:** when main is behind and the worktree's (or `--base`'s) commits ahead change no paths, the refusal now says "rerun with --rebase-base" (in `--base` mode adding that --base must be the worktree HEAD) instead of "land them on main first" (#291).

### Tests
- **probes:** security-sweep.probe and safe-worktree-clean.probe no longer write bytecode into the plugin tree (#290, #292); pr-body-ref-gate's attached `--title=` row quotes its value (#292).

## 0.3.153 - 2026-11-10

### Improvements
- **hooks:** a hook's python keeps its bytecode (the shared lib and the stdlib modules it imports) in a per-user directory (`PYTHONPYCACHEPREFIX`, default `$XDG_CACHE_HOME/seyag/pycache` or `~/.cache/seyag/pycache`) instead of recompiling the lib on every call; nothing is written into the plugin tree, and a prefix the caller already set wins. Hook probes and the replay harnesses still run without bytecode, env-print-guard's `env -i` rows included (#289).
- **pr-ci-wait:** the heartbeat names a held job-count lookup (`release held: job-count lookup failing`) (#288).

### Tests
- **run.sh probe:** run.probe.sh pins the cache prefix: HOME default, XDG_CACHE_HOME, a relative XDG falling back, a caller's prefix, a caller's PYTHONDONTWRITEBYTECODE kept, and no cache dir (#289).
- **probes:** checks under `tests/` that piped into `grep -q` under pipefail now capture the producer's output first, fixing a SIGPIPE flake (43-53 failures in 2000 runs under load before, 0 after, per #288); a new `tests/pipe-early-exit.probe.sh` lints `tests/*.sh` for the pattern, and keys.probe no longer writes `bin/__pycache__` (#288).

## 0.3.152 - 2026-11-09

### Tests
- **hook probes:** 29 `producer | grep -q` lines (about 36 greps) across 7 hook probes read a here-string instead, so grep -q's early exit can no longer SIGPIPE the producer and fail the row under pipefail (#287).
- **pr-body-ref-gate probe:** rows pin a value-taking flag as the last word (`--fill -t`) and the attached `--title=-Fix…` form; the 0.3.151 note now calls the escaped-`$` rows mutation guards, since the old code passed them too (#287).

## 0.3.151 - 2026-11-09

### Bug Fixes
- **pr-body-ref-gate:** the short-flag pre-check skips the value of a value-taking flag, so a QUOTED title value that starts with `-F` / `-b` (`--title "-Fix: closes TASK-N" --fill`) no longer triggers a whole-command scan; a body-file word de-escapes in one pass as bash does (`"a\\b"` reads `a\b`, bare `\l` reads `l`, an escaped `\$NAME` stays literal and unread); the no-python3 fallback also refuses commands with a backtick; a combined short-flag cluster (`-db`) is a documented miss, and so are an escaped `\"` and an escaped space in a body-file word and a body file named inside a heredoc fed to a shell (#286).
- **safe-worktree-clean:** refs/worktree/* commits are held (HOLD:worktree-refs, approvable, backed up in reflog.pack; non-commit refs HOLD:worktree-refs-object), quoted README restore refspec, batched plan-id hashing, no sweep id after a failed child dry run, plain-name run stamp, per-tree-path backup leaf names (#284).
- **pr-ci-wait:** a failed run that created zero jobs (attempt-pinned job count) takes CI_GATE_STARTUP_FAILURE instead of releasing; cancelled runs unchecked; a failed lookup holds release; pr-monitoring skill wording follow-ups from #262 (#285).

### Tests
- **pr-body-ref-gate probe:** no-python3 fallback rows for `$(`, backslash and backtick commands and for an earlier non-gh `-F`; red-first rows for the value skip and the de-escape; mutation-guard rows for the escaped-`$` single pass (#286).

## 0.3.150 - 2026-11-09

### Features
- **config reference:** `docs/config.md` lists every environment setting seyag's plugin code reads (`SYG_*` plus `CLAUDE_USAGE_*`, `ZAI_*`, `PR_CI_WAIT_*`, eight more prefixes and eight exact names; 179 in all, 134 user-facing), each with its default, what it does and the files that mention it, grouped by component, with internal names (test clocks, plumbing) listed separately. It is generated from the hand-kept `plugins/seyag/config/knobs.tsv` by `tests/config-reference.py`; README points to it (#283).
- **safe-worktree-clean:** sweeps several repos in one run (`--repo` repeatable, `--repos-file`); `--apply-hold <plan id>` removes HOLD trees that only hold uncommitted or unmerged work after a verified backup (tree.tgz, branch.bundle, reflog.pack, staged/uncommitted patches, changes.txt, README restore commands), one owner approval per sweep; a stale id, a backup dir inside the repo or on tmpfs (override SYG_WORKTREE_BACKUP_ALLOW_VOLATILE=1), or a repo listed twice exits 2 with nothing removed (#282).

### Tests
- **config-reference probe:** fails when the code reads a name with no `knobs.tsv` row, a row names nothing the code reads, a row is malformed (field count, scope, group, empty default or description, over 220 characters, duplicate), or `docs/config.md` differs byte-for-byte from the render (CRLF included); positive controls for `${X:-}`, bare `$X`, `os.environ.get`, awk `ENVIRON[...]`, and exclusions for `.md`, `*.probe.sh`, non-UTF-8 files and `knobs.tsv` itself (#283).

## 0.3.149 - 2026-11-09

### Bug Fixes
- **pr-body-ref-gate:** the required-flag pre-check reads a masked view, so a quoted `;`, `&` or `|` before `-F` / `-b` (`--title "a;b" -F x.md`) no longer skips the body scan, and prose in a heredoc that mentions `gh pr create -b` is data, no longer an over-block, while a heredoc fed to a shell (`bash <<'EOF'`, `cat <<EOF | bash`) is still read as commands, runner and env prefixes (`sudo gh`, `env gh`, `VAR=1 gh`) included; a `-b` inside a command string handed to a non-wrapper (`ssh`, `su -c`, `sg -c`, `script -c`, `tmux`, `source <(…)`) is now a documented miss; without a working python3, a command free of quotes, comments, backslashes, heredocs and `$(` still reads a plain `--body-file` / `-F` word (last one wins) instead of no body file; a backslash-newline inside a double-quoted body-file path is removed as bash does (an escaped `\\` before the newline stays) (#281).

### Improvements
- **core rules:** the `claude-usage --posture` pointer moves onto the wind-down threshold it names (core.md 24 B smaller) (#281).

### Chores
- **shell_quotes:** two comment lines reflowed (#281).

### Tests
- **pr-body-ref-gate probes:** rows for a quoted `;` before `-F` and `-b`, five no-python3 fallback rows (python3 shim: plain word, quoted decoy, last-wins both ways), the double-quoted backslash-newline path and its escaped-backslash twin, shell-fed heredocs (`bash <<'EOF'`, `cat <<EOF | bash`), the `ssh` documented miss; the heredoc-prose row now asserts pass (#281).

## 0.3.148 - 2026-11-09

### Bug Fixes
- **pr-body-ref-gate:** reads the body file gh actually posts: `--body-file` and `-F` are one flag and the last occurrence wins across both spellings (it read the first `-F`, and preferred `--body-file` over a later `-F`); the search runs on a masked view, so a flag inside a quoted argument (substitutions in it included), a `#` comment or a heredoc body never counts, and a `bash -c` / `eval` string is searched when the outer command has no flag; a python3 failure skips the body-file read instead of exiting the hook (#280).
- **shell_quotes:** the heredoc opener recognizes a backslash-quoted delimiter (`<<\EOF`) and delimiters with non-word characters (`<<'END-X'`), whose bodies were left unstripped; new public `masked_view`, a length-preserving view with quoted spans, comments and heredoc bodies filled (#280).
- **worktree-transfer:** when main HEAD is behind, the refusal hint follows the relation: an unpulled main gets `git pull --ff-only`, commits missing from main get "land them on main first"; the rebase-proof conflict refusal attributes each path ("changed on main" / "changed only on the worktree's branch"), including criss-cross merges; a worker's empty commits no longer refuse (#279).

### Improvements
- **core rules, driver-choice:** the week's wind-down and stop thresholds come from `claude-usage --posture`, not the memory; the README row says the same (#280).

### Tests
- **pr-body-ref-gate probes:** 18 rows for flag order across spellings, continuations, escaped quotes, multi-line and substitution-bearing quoted text, `cat <<A <<B`, `<<\EOF`, `<<'END-X'` and a heredoc body's trailing `\`; shell_quotes cases for the widened opener and `masked_view`; a scanner-parity row for shell-fed `<<\EOF` / `<<'END-X'` bodies; the branch-switch `<<\EOF` row now reads its target like its quoted siblings (#280).

## 0.3.147 - 2026-11-09

### Tests
- **security-sweep probes:** rows 9w and 9x share one mid-write harness (`cap_mid_write.py`, mode `alarm` or `term-alarm`) instead of two copies; new canary r7-2 (a grace re-arm that requires no prior SIGTERM) fails 9x only (#278).
- **safe-worktree-clean probes:** the two-flag `--only` row's tree4 setup is checked (a failed `add_tree` no longer lets `! grep tree4` pass vacuously), and the `--only <nosuch> --locks-apply` row asserts its exit-2 message and the lock's STALE eligibility (#277).

## 0.3.146 - 2026-11-09

### Features
- **worktree-transfer:** `--rebase-base` transfers onto a moved main after a printed path-identity proof (check 9 rebase-proof); the moved-main refusals point at it (#274).

### Bug Fixes
- **security-sweep:** the main thread waits on its repo futures in 0.1 s slices instead of a blocking `result()`, so a cap alarm or SIGTERM the kernel delivers to a worker thread is handled within about 0.1 s instead of after every repo finishes (under parallel load the blocking wait stalled 7 of 720 runs for the whole write, the sliced wait 0 of 480) (#275).

### Improvements
- **delegation:** the spec template's red-first case: the red comes from the case's own assertion, not from an error on a name only the fix adds; reach the behavior through pre-fix names where possible, and where the new name is itself the fix, its absence is the only red (#271, #272, #274).
- **security-sweep:** `--help`, the README and the session-start comment say the mid-write grace is about 1 s; the `_CAP_GRACE_S` comment says the bound holds only for writes off the main thread (#275).

### Tests
- **security-sweep probes:** 9w drives `main()` with SIGALRM masked on the main thread, so the cap alarm always lands on the writing worker (it flaked when delivery was left to the kernel); new row 9x pins the grace after a SIGTERM then the cap alarm; canary r8-1 (blocking wait) fails 9w; r7-1 now launches between r1-3 and r3-2 and the scheduling comment names it (#275).
- **safe-worktree-clean / branch-sweep probes:** `branch-sweep --prefix --apply` asserts its deletion line; `--only` narrowing and the `--only`/`--locks` header sentence are pinned (#273).

## 0.3.145 - 2026-11-08

### Features
- **safe-worktree-clean / branch-sweep:** `safe-worktree-clean --only PATH` (exit 2 for a path the run would not judge) and `branch-sweep --only NAME` / `--prefix P` (`ABSENT` for a missing `--only` name); the pr-monitoring close-out uses them, one scoped command per step with no separate fetch and `--apply` only with `--only`; every SKIP/HOLD gate still applies (#268).

### Bug Fixes
- **security-sweep:** `--cap` now bounds wall time when the cap expires mid-write: the write gets 1 s more, then the run exits even mid-write (it may leave a `.tmp` file); the `_cap_exit` comment notes the group gets SIGTERM twice per capped exit (#270).

### Improvements
- **safe-worktree-clean:** the header says a matched `--only` does not narrow `--locks`, and an unmatched one exits 2 before `--locks` runs (#269).

### Tests
- **safe-worktree-clean / branch-sweep probes:** rows pin repeated `--only`, the `--only`/`--prefix` union, `--prefix --apply` and `--only --json` (#269).
- **security-sweep probes:** row 9w (cap grace past a stalled write) with canary r7-1; 9v waits for the first SIGTERM to be handled before sending the second; the purpose canary names the FAIL it stopped on (#270).

## 0.3.144 - 2026-11-08

### Bug Fixes
- **security-sweep:** a second signal racing a capped run's exit can no longer skip the group SIGTERM (the first two exit entries each signal the group); a second SIGTERM exits at once even mid-write, so a write stuck on a stalled filesystem cannot hold the run (#267).

### Improvements
- **claude-usage `--posture`:** on the z.ai lane a reading older than the TTL is tagged ` (cache Nm old)` like `--ok`, and past the 30-minute cutoff it prints `?` and keeps the tag; on the plan lane ` (week reset since cache)` is dropped while now stays `?` (#266).

### Tests
- **security-sweep probes:** rows 9u (racing exit entry) and 9v (second SIGTERM mid-write) with canaries r6-1 and r6-2; a canary that did not fail its target row names the FAIL it stopped on; 9t drops a redundant condition and says which check reads the sweep's own exit code (#267).

## 0.3.143 - 2026-11-08

### Bug Fixes
- **security-sweep:** an external SIGTERM to a capped run now waits for an in-flight cache write like the cap itself does, so the 0.3.142 claim of no partial `.tmp` file now also holds for SIGTERM (0.3.142 still exited mid-write on one); a capped run ignores SIGTTIN/SIGTTOU, so under `stty tostop` its terminal output no longer stops it (#265).

### Improvements
- **pr-monitoring skill:** the wait pointer is scoped to waits the harness doesn't report back on (#262).
- **review-response skill:** rule 2a — each finding's class gets one positive-controlled sweep, recorded as `command → N sites, M defective`, before it is applied or presented; delegation's "Sweep outward" bullet matches (#263); its review lows tighten the rule's wording, example sites and cite (#264).

### Tests
- **security-sweep probes:** the cap rows install handlers through the bin's own `_install_cap` instead of hand-copied wiring, and the worker-thread rows wait for the handler instead of sleeping, so canary r4-4 no longer flakes under load; new rows for an external SIGTERM mid-write (main and worker thread) and for `stty tostop`, each with a canary; canary re-runs stop at their first FAIL and run four at a time (the full probe went from ~450 s under load to ~120 s) (#265).

## 0.3.142 - 2026-11-08

### Bug Fixes
- **security-sweep:** when `--cap` expires, the run now stops its `gh` children too (it leads its own process group and sends it SIGTERM, as GNU timeout does) instead of leaving them to run to their per-call timeout; a cap firing during a cache write lets the write finish, so no partial `.tmp` file is left behind, whichever thread is writing (#261).

### Improvements
- **session-start:** the detached cache-warming run is built as its own argument list instead of by rewriting one index of the capped run's list (#261).
- **security-sweep probes:** the cap rows bound wall time at 8 s (was 20 s); docs say "a built-in 2 s cap" (#261).
- **delegation skill:** § Concurrency has one wait rule for jobs the harness doesn't report on — a scheduled one-shot tick running a non-blocking status check, never until/while loops, blocking background waits or hand-written Monitor loops (Agent-tool workers need no tick), with PR CI (`pr-ci-wait`) as the stated exception and a pr-monitoring pointer back; the placement check cuts both names at the first dot and stops while unrecorded (#260).

## 0.3.141 - 2026-11-08

### Bug Fixes
- **security-sweep:** a repo token starting with `-` in `SYG_SECURITY_SWEEP_REPOS` no longer drops the whole SessionStart sweep (tokens pass as `--repo=TOKEN`; `--session-line` and `--warm-cache` parse errors exit 0 silently); a structurally corrupt cache entry (wrong-typed count, severities, rule ids, alert entries or types) is refetched instead of failing the run or hiding alerts.

### Improvements
- **security-sweep:** new `--cap SECONDS` (exit 124; at most one day) replaces the `timeout` binary for the SessionStart 2 s cap, so the cap holds where `timeout` is missing; new `--warm-cache` makes the detached cache-warming run take a non-blocking lock per repo set, so repeated starts no longer stack runs; abbreviated flags are refused; under `--strict`, exit 1 (alerts) is documented to win over exit 2 (errors).
- **delegation skill:** § Parallel work — three tiers (local workers, cloud units, parallel local drivers) with a selection table and the parallel-driver contract; the cloud-unit cap is a project rule with two numbers (default one and one); cloud ledger, setup-script environment, cloud step 0 as a project file, CI caveat and resume fallback (#257); the ledger timing is stated once, a mechanical placement check is added, and § Adopting names the cloud pieces (#258).
- **probes:** load-flaky timing rows assert the property instead of wall time: release-marker holds in place of sleep races (security-sweep, session-start), CPU-time bounds (shell_quotes perf rows, session-url-gate latency), wider pr-ci-wait give-up ceilings and a marker rendezvous for the run.probe.sh parallel row (#256).

## 0.3.140 - 2026-11-08

### Features
- **security-sweep:** new `security-sweep` bin reports open code-scanning, dependabot and secret-scanning alerts per repo (a count, `off` or `error` per surface; secret values dropped at fetch time; disabled-scanning responses read as `off`; `--strict` exits 1 on critical/high or secret alerts and 2 on an uncached fetch error or an internal error; `--json` carries alert numbers), an opt-in `security` SessionStart line (`SYG_SECURITY_SWEEP=1` or `SYG_SECURITY_SWEEP_REPOS`; headless-off) and a disposition skill (#254).

### Improvements
- **pr-monitoring skill:** retry a first Monitor call once on InputValidationError; after an automerge, close linked issues still open and delete the branch only when `branch-sweep` marks it eligible (#251).
- **session-log:** stats name `command hook <N>` blocks by their banner title (`hook:cwd-drift-guard`). Guard keys change at this release: earlier counts sit under `hook:<N>`, so guard-ledger comparisons across it don't line up by key, and renaming a banner title renames its row (#252).
- **pr-monitoring skill:** close-out follow-ups — a failed linked-issue read is reported, never treated as closed; the branch delete is `git branch -D --`; a SKIP from the unit's own worktree is cleared by a `safe-worktree-clean` dry run plus `git worktree remove` on that one tree, never `--apply` (#253).
- **claude-usage:** `--posture` prints the configured week thresholds (`week posture: wind-down R% · stop S% · now W%`); the new `CLAUDE_USAGE_WEEK_STOP` (default 80) is reported only (#255).

## 0.3.139 - 2026-11-07

### Features
- **hooks:** `live-checkout-guard` keeps a directory-source plugin checkout on its default branch. The live root is auto-detected from `CLAUDE_PLUGIN_ROOT` (when its git toplevel has `.claude-plugin/marketplace.json`) plus `SYG_LIVE_CHECKOUTS`. In it the hook blocks branch switches, stash, commits, history and tree mutations, non-ff-only pulls, and Edit/Write/MultiEdit/NotebookEdit on tracked files, while allowing linked worktrees (including a worktree added earlier in the same command) and gitignored paths. It ships as component `live-checkout`, with bypass `SYG_ALLOW_LIVE_CHECKOUT=1` (#250).

### Improvements
- **delegation skill / CLAUDE.md:** a live-checkout project never parks or transfers into its main checkout. The unit's worktree is cut from `origin/main`, and the driver commits there (#250).

## 0.3.138 - 2026-11-05

### Bug Fixes
- **versioning skill:** the notes range is `<prev-release-base>..HEAD` on the PR branch — notes are written before the merge lands, so no merge SHA exists yet; review-round fixups collapse into their parent item and the bump-and-notes commit itself is not an item (#249)
- **versioning skill:** the pre-1.0 scheme is patch per merged batch, dropping the minor clause that contradicted it — every 0.3.x batch, features included, has bumped patch; post-1.0 semver keeps behavior → minor, and a project may reserve minor for breaking changes (#249)
- **versioning skill:** the floor checklist scopes to compatibility fields (minimum host version, engines, permissions) instead of "any field besides the version", matching the core.md floor clause (#249)

### Improvements
- **core.md:** merge rule wording — the bump and notes land in "the PR that completes the batch", not "the same PR"; the literal reading would bump every PR in a multi-PR batch (#249)
- **versioning skill:** the multi-PR case lives in the skill text — one bump per batch, carried by the completing PR or a dedicated release PR; the cross-reference names the exact heading (§ Evidence and claims) (#249)
- **versioning skill:** the defer-to-project paragraph covers the version scheme — a project with its own pre-1.0 convention pins it in its CLAUDE.md (#249)

## 0.3.137 - 2026-11-05

### Features
- **versioning skill:** release mechanics for a versioned project — the merge PR carries the version bump and the release notes; defer-to-project version file and notes location, pre-1.0 patch-per-batch scheme, notes format with fixed category order, commit subjects as the source of truth, two-theme cut, and a floor checklist citing the verifying probe (#248)

### Improvements
- **core.md:** merge rule — in a project that versions, the session driving a merge bumps the version and lands the release notes in the same PR; the unfinished-batch clause folds into the completion-claims line (#248)
- **core.md:** floor clause — a compatibility floor or new manifest field (minimum host version) is an external-system claim: it cites the probe that verified it (#248)

## 0.3.136 - 2026-11-05

### Bug Fixes
- **probes.yml:** workflow-level `permissions: contents: read` — both jobs need only checkout and local git over a full clone, closing the two missing-workflow-permissions code scanning alerts (#246)
- **keys:** the `keys set` name summary derives from the pre-write store plus the argv name, so the printed string never traces to the secret's buffer — closes the clear-text-logging alert; printed message byte-identical to the probe pin (#246)

## 0.3.135 - 2026-11-05

### Improvements
- **reserve-week:** `week-burn-window` docs — the override is never floored but the > 100 clamp still applies; a deployment whose real burn capacity is under 1 %/h should set `SYG_WEEK_BURN_RATE`; the `RATE_FLOOR` comment is now a one-line pointer to the sibling end-to-end row (#245)

### Tests
- **reserve-week probes:** a `SYG_WEEK_BURN_RATE=0.5` row with the reset 50000 s out discriminates the never-floored override property — the 0.1 row burns either way, so a guard-dropped mutant fails exactly the new row; probe header re-wrapped (#245)

## 0.3.134 - 2026-11-04

### Bug Fixes
- **reserve-week:** `week-burn-window` floors every computed rate — slope, fresh-endpoint decay, parked/flat — at the 1 %/h capacity default (raised from 0.5, where it covered only rate <= 0): a hold suppresses the very rate it measures, so a held meter's tiny positive decay slope (~0.17 %/h live) stretched the burn window to ~110 h and printed the burn ~3 days early; floored, a held or trickle week burns only once the reset is close enough, and `SYG_WEEK_BURN_RATE` still overrides entirely (#244)
- **review-response:** the round's fixup batch is held in automerge repos (#243)
- **review-response:** plain commits in automerge repos, with the batch gate scoped to them (#243)
- **review-response:** the fixup flow is scoped to controlled-merge repos (#243)
- **review-response, delegation:** the automerge carve-out is carried across review-response + delegation (#243)

## 0.3.133 - 2026-11-04

### Bug Fixes
- **usage-gate:** the `--ok` extra-usage pass's meter names the biller — below 100% of the week the pass still bills the plan, so it prints `meter=plan` with the note ` (extra usage bills only at 100%)`; at 100%+ it bills extra usage and keeps `meter=extra-usage` with the balance; pass/fail semantics unchanged (#242)

### Tests
- **reserve-week probes:** `week-burn-window.probe.sh` clears host-set `SYG_WEEK_BURN_RATE` / `SYG_WEEK_BURN_MARGIN_MIN` / `CLAUDE_USAGE_WEEK_RESERVE` — a deployment may legitimately set any of them (a capacity floor while a slope fix is pending, for example), and the probe's `env`-prefix invocations inherited them, flipping hold/burn rows while a shell without the variables ran green; rows that need the knobs still set their own (#242)

## 0.3.132 - 2026-11-04

### Bug Fixes
- **reserve-week:** `week-burn-window` freshness reads the `.last` fetch record's content — the fetch epoch `claude-usage` writes on every refresh — instead of its mtime, which sync and backup tools touch without a fetch; an unparsable record holds like a missing one (#241)
- **reserve-week:** `week-burn-window` slope: on a fresh fetch record the slope's endpoint becomes `(now, latest week)`, so a meter that climbed and parked decays honestly instead of reading a stale steep rate; the empty-window path is explicit and the window indexing stays inside its guarded branch (#241)
- **reserve-week:** the `CLAUDE_USAGE_WEEK_RESERVE` clamp's note prints once per `--ok` gate check on every lane (routed lanes included), not on the plan lane only (#241)

### Improvements
- **docs:** README's `week-burn-window` row — XDG path form, the effective-span hold, and the crash classes documented; CHANGELOG 0.3.131 recategorized Bug Fixes → Improvements (#241)

### Tests
- **reserve-week probes:** timeout bounds compare milliseconds; new rows wire the real `week-burn-window` to the real `--ok` gate end to end (fresh pass, degraded hold), and pin content-over-mtime freshness, the shared note on the z.ai lane, and the note-CMD interaction (#241)

## 0.3.131 - 2026-11-04

### Improvements
- **clock-stamp-guard:** the MultiEdit running text (disk text plus what earlier edits leave) is rebuilt only for MultiEdit — a single Edit no longer pays the per-edit rebuild; the header's disk-read paragraph names all three readers; KNOWN GAPS documents the replace_all shared-line judging and the checkbox-stamp escape (#240)

## 0.3.130 - 2026-11-04

### Chores
- **docs:** README rows for the usage-gate reserve commands and `week-burn-window`, the clock-stamp/branch-switch/prepush-scan libs, the review-response and going-public skills, and the SessionEnd wiring example; CHANGELOG adopted (#239)

## 0.3.129 - 2026-11-04

### Features
- **reserve-week:** the plan-week reserve follows `CLAUDE_USAGE_WEEK_RESERVE_CMD` — a command run at each `claude-usage --ok` gate check under a 5 s timeout whose trimmed stdout (an integer 1-99) wins the slot in success and failure, the same contract as the z.ai lane command (#238)
- **reserve-week:** new reference bin `week-burn-window`: reads the claude-usage readings log and prints 99 once the weekly reset is close enough that the week burns down before it, holding (exit 0) on every degraded input so a wired gate stays quiet outside the window (#238)

### Bug Fixes
- **reserve-week:** the static week-reserve overrides (`CLAUDE_USAGE_WEEK_RESERVE`, `CLAUDE_USAGE_ZAI_WEEK_RESERVE`) are validated to 1-99 before bash arithmetic; `100` and `0` are rejected with a stderr note and fall back to 75 — a machine pinning `100` for a gate-at-99%-style setup should pin `99` (#238)
