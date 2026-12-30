#!/bin/bash
# Fixture check for promise-ledger-check.sh — run after ANY edit to the hook.
# Asserts the exit-code table over synthetic transcripts. A deferred-work
# promise blocks unless a same-turn ledger write happened — and a bare mention
# of a backlog FILENAME does not clear it (fixture `f`), because naming a file
# is topic correlation rather than evidence this commitment is tracked. Passing
# cases: a same-turn write, a process-action promise, a no-promise close, and
# the stop_hook_active re-stop.
#
# Ported from the source project's probe of the same name (every case kept), plus the
# plugin's generalization: the default ledger path set (TODO.md, role files)
# and the SYG_LEDGER_PATH_RE override.
#
# Usage: plugins/seyag/hooks/promise-ledger-check.probe.sh   (from anywhere)

set -uo pipefail

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
HOOK="$SCRIPT_DIR/promise-ledger-check.sh"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
# A fake project root for fixture paths; nothing is written under it.
PROJ="$TMP/proj"
# An inherited override would silently change what every default case tests.
unset SYG_LEDGER_PATH_RE

# Build a transcript: one user turn + optional Edit(file) + a final text block.
mktx() { # $1=out $2=text $3=edited_file(optional)
  : > "$1"
  echo '{"type":"user","isMeta":null,"message":{"content":"go"}}' >> "$1"
  [ -n "${3:-}" ] && printf '{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Edit","input":{"file_path":"%s"}}]}}\n' "$3" >> "$1"
  printf '{"type":"assistant","message":{"content":[{"type":"text","text":%s}]}}\n' "$(printf '%s' "$2" | python3 -c 'import json,sys; print(json.dumps(sys.stdin.read()))')" >> "$1"
}

# Same, but the write is a Bash tool_use (the tracker CLI filing path).
mktx_bash() { # $1=out $2=text $3=bash_command
  : > "$1"
  echo '{"type":"user","isMeta":null,"message":{"content":"go"}}' >> "$1"
  printf '{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Bash","input":{"command":%s}}]}}\n' "$(printf '%s' "$3" | python3 -c 'import json,sys; print(json.dumps(sys.stdin.read()))')" >> "$1"
  printf '{"type":"assistant","message":{"content":[{"type":"text","text":%s}]}}\n' "$(printf '%s' "$2" | python3 -c 'import json,sys; print(json.dumps(sys.stdin.read()))')" >> "$1"
}

# Same, but the write is an arbitrary file tool (Write, MultiEdit, ...).
mktx_tool() { # $1=out $2=text $3=tool_name $4=file_path
  : > "$1"
  echo '{"type":"user","isMeta":null,"message":{"content":"go"}}' >> "$1"
  printf '{"type":"assistant","message":{"content":[{"type":"tool_use","name":"%s","input":{"file_path":"%s"}}]}}\n' "$3" "$4" >> "$1"
  printf '{"type":"assistant","message":{"content":[{"type":"text","text":%s}]}}\n' "$(printf '%s' "$2" | python3 -c 'import json,sys; print(json.dumps(sys.stdin.read()))')" >> "$1"
}

fail=0
check() { # $1=expected_exit $2=label $3=transcript $4=stop_active
  echo "{\"stop_hook_active\":${4:-false},\"transcript_path\":\"$3\"}" | bash "$HOOK" >/dev/null 2>&1
  local got=$?
  if [ "$got" != "$1" ]; then echo "FAIL [$got≠$1]: $2"; fail=1; else echo "ok   [$got]: $2"; fi
}

# shellcheck source=tests/deep-line-row.sh
. "$SCRIPT_DIR/../../../tests/deep-line-row.sh" || { echo "FAIL: cannot source tests/deep-line-row.sh"; exit 1; }

mktx "$TMP/a.jsonl" "Filed the export nit. I'll add the sync gate later once the schema settles."
check 2 "promise + unrelated 'Filed' word, no write" "$TMP/a.jsonl"
deep_row "promise + no write: deep line between good lines still blocks" 2 "$TMP/a.jsonl" '{"stop_hook_active":false,"transcript_path":"TX"}'

mktx "$TMP/b.jsonl" "I'll add the sync gate later once the schema settles." "$PROJ/backlog/now.md"
check 0 "promise + same-turn backlog write" "$TMP/b.jsonl"

mktx "$TMP/b2.jsonl" "I'll add the sync gate later once the schema settles." "$PROJ/tracker/tasks/task-400 - sync-gate.md"
check 0 "promise + same-turn tracker task-file edit" "$TMP/b2.jsonl"

mktx_bash "$TMP/b3.jsonl" "I'll add the sync gate later once the schema settles." "pnpm tracker task create 'Sync gate for schema settle' -d 'Why: ...' --labels area:db"
check 0 "promise + same-turn tracker CLI create (Bash)" "$TMP/b3.jsonl"

mktx_bash "$TMP/b4.jsonl" "I'll add the sync gate later once the schema settles." "pnpm tracker task list --search sync --plain"
check 2 "promise + tracker CLI QUERY does not clear (list is not filing)" "$TMP/b4.jsonl"

# Tracker-filing detector (turn_scan.has_tracker_filing): filings in real
# command shapes credit; text that only mentions a filing does not.
TF_PROMISE="I'll add the sync gate later once the schema settles."
TF_CONT=$(cat <<'EOF'
backlog task create 'Guard' --notes 'follow-up to #801' \
  -l area:hooks
EOF
)
TF_ANSI=$(cat <<'EOF'
backlog task edit 1 --notes $'a\'b'
EOF
)
TF_HEREDOC=$(cat <<'EOF'
cat <<'NOTE'
run backlog task create to file it
NOTE
EOF
)
mktx_bash "$TMP/tf1.jsonl" "$TF_PROMISE" "pnpm -s backlog task create 'x'"
check 0 "filing credits: pnpm -s backlog task create" "$TMP/tf1.jsonl"
mktx_bash "$TMP/tf2.jsonl" "$TF_PROMISE" "node_modules/.bin/backlog task edit 1 -s Done"
check 0 "filing credits: node_modules/.bin/backlog task edit" "$TMP/tf2.jsonl"
mktx_bash "$TMP/tf3.jsonl" "$TF_PROMISE" "$TF_CONT"
check 0 "filing credits: #801 in notes plus a backslash-newline continuation" "$TMP/tf3.jsonl"
mktx_bash "$TMP/tf4.jsonl" "$TF_PROMISE" "$TF_ANSI"
check 0 "filing credits: ANSI-C quoted notes with an escaped quote" "$TMP/tf4.jsonl"
mktx_bash "$TMP/tf5.jsonl" "$TF_PROMISE" 'grep -rn "backlog task create" .'
check 2 "filing not credited: grep for the quoted command" "$TMP/tf5.jsonl"
mktx_bash "$TMP/tf6.jsonl" "$TF_PROMISE" 'git commit -m "docs: backlog task create usage"'
check 2 "filing not credited: commit message mentions the command" "$TMP/tf6.jsonl"
mktx_bash "$TMP/tf7.jsonl" "$TF_PROMISE" "$TF_HEREDOC"
check 2 "filing not credited: quoted-heredoc body mentions the command" "$TMP/tf7.jsonl"

mktx "$TMP/c.jsonl" "All merged. I'll merge #1732 once CI passes."
check 0 "process-action promise (merge once CI)" "$TMP/c.jsonl"

mktx "$TMP/n1.jsonl" "When both are green I'll commit the fix, fold it into the original commit, and push once."
check 0 "FP guard: work verb as a NOUN after an article ('the fix')" "$TMP/n1.jsonl"

mktx "$TMP/n2.jsonl" "Holding it. I'll push the update once CI passes."
check 0 "FP guard: 'the update' is a noun" "$TMP/n2.jsonl"

mktx "$TMP/n3.jsonl" "Holding it. I'll fix the flaky retry once CI is green."
check 2 "verb use right next to the noun shape still fires ('I'll fix the …')" "$TMP/n3.jsonl"

mktx "$TMP/d.jsonl" "Done — the fix is in and tests are green. Anything else?"
check 0 "no promise" "$TMP/d.jsonl"

mktx "$TMP/e.jsonl" "Good idea — let's not forget the ratchet trend work."
check 2 "let's-not-forget, no write" "$TMP/e.jsonl"

# SPEC CHANGE (deliberate, not a weakened assertion): the filename escape hatch
# is gone. Naming a backlog file no longer clears the turn — it is topic
# correlation, not proof this commitment is tracked, and it passed every promise
# made on a day whose work WAS the backlog. Expectation flips 0 → 2.
mktx "$TMP/f.jsonl" "I'll circle back to the browse retrofit after this PR. Tracked in follow-ups.md already."
check 2 "naming a backlog file no longer clears a promise (hatch removed)" "$TMP/f.jsonl"

# The queue-list shape — verbatim forms that slipped past the prose matcher.
# Each was a real untracked commitment: an enumeration under a label carries no
# future-tense verb and no deferral marker, so PROMISE cannot see it.
mktx "$TMP/q1.jsonl" "Done and merged.

**Still queued**: the two \`commands:audit\` findings, the orphan doc, and the monitor caveat."
check 2 "queue-list: bolded 'Still queued:' lead-in" "$TMP/q1.jsonl"

mktx "$TMP/q2.jsonl" "That's landed.

## Queue

- the commands:audit pair
- the 05-tooling caveat"
check 2 "queue-list: markdown heading" "$TMP/q2.jsonl"

mktx "$TMP/q3.jsonl" "All green. Remaining: the singleton sweep and the parity guard."
check 2 "queue-list: 'Remaining:' lead-in" "$TMP/q3.jsonl"

# False-positive guards — the queue words in ordinary prose, no label anchor.
mktx "$TMP/q4.jsonl" "The remaining budget is about 50k tokens, so we have room."
check 0 "FP guard: 'remaining' in prose, no colon anchor" "$TMP/q4.jsonl"

mktx "$TMP/q5.jsonl" "Two runs are still queued on GitHub's side; nothing for us to do."
check 0 "FP guard: 'still queued' describing CI, no label anchor" "$TMP/q5.jsonl"

# A queue-list WITH a same-turn backlog write still passes — filing is the fix.
mktx "$TMP/q6.jsonl" "**Still queued**: the audit pair and the caveat." "$PROJ/backlog/now.md"
check 0 "queue-list + same-turn backlog write" "$TMP/q6.jsonl"

# Anchor coverage. The plain ASCII hyphen is the one that matters most: voice
# transcription renders a spoken pause as "-", never as an em dash, so an anchor
# class without it misses the likeliest real form.
mktx "$TMP/q7.jsonl" "All green. Remaining - the singleton sweep and the parity guard."
check 2 "queue-list: plain ASCII hyphen lead-in (voice-dictated form)" "$TMP/q7.jsonl"

mktx "$TMP/q8.jsonl" "All green. Remaining – the singleton sweep."
check 2 "queue-list: en-dash lead-in" "$TMP/q8.jsonl"

# Heading vocabulary parity — these matched NEITHER pattern when the list and
# heading matchers kept separate word lists.
mktx "$TMP/q9.jsonl" "Merged.

## Still Open

- the parity guard"
check 2 "queue-heading: 'Still Open' (list-only vocabulary before the merge)" "$TMP/q9.jsonl"

mktx "$TMP/q10.jsonl" "Merged.

### Left To Do

- the singleton sweep"
check 2 "queue-heading: 'Left To Do' (list-only vocabulary before the merge)" "$TMP/q10.jsonl"

# A bare "queue" is heading-only. In any codebase with a job queue these are
# ordinary sentences, and a shared-vocabulary union would fire on both.
mktx "$TMP/q11.jsonl" "Traced it: the BullMQ queue: jobs are processed in order, so ordering is fine."
check 0 "FP guard: bare 'queue' + colon in prose (BullMQ discussion)" "$TMP/q11.jsonl"

mktx "$TMP/q12.jsonl" "Redis queue - the worker drains it every 30s, so the backlog clears itself."
check 0 "FP guard: bare 'queue' + hyphen in prose (Redis discussion)" "$TMP/q12.jsonl"

mktx "$TMP/q13.jsonl" "Done.

## Queue

- the audit pair"
check 2 "queue-heading: bare 'queue' IS allowed in heading position" "$TMP/q13.jsonl"

# ── Vocabulary coverage: every QUEUE_WORDS alternative, positive AND negative.
# Half the vocabulary previously had zero fixtures, so "all fixtures pass" said
# nothing about most of the words it claimed to verify.
mktx "$TMP/v1.jsonl"  "Outstanding: the parity guard and the sweep."
check 2 "vocab+: 'outstanding' as a line-leading label" "$TMP/v1.jsonl"
mktx "$TMP/v2.jsonl"  "Next up - the commands:audit pair."
check 2 "vocab+: 'next up' as a line-leading label" "$TMP/v2.jsonl"
mktx "$TMP/v3.jsonl"  "Queued up: the drain batches."
check 2 "vocab+: 'queued up' as a line-leading label" "$TMP/v3.jsonl"
mktx "$TMP/v4.jsonl"  "Queues behind it — the singleton sweep."
check 2 "vocab+: 'queues behind' as a line-leading label" "$TMP/v4.jsonl"
mktx "$TMP/v5.jsonl"  "Still to do: the receipt ritual."
check 2 "vocab+: 'still to do' as a line-leading label" "$TMP/v5.jsonl"
mktx "$TMP/v6.jsonl"  "Still to come — the question-receipt hook."
check 2 "vocab+: 'still to come' as a line-leading label" "$TMP/v6.jsonl"

# ── FP guards in an EM-DASH-HEAVY prose style. The earlier guards used a
# semicolon, a form the owner does not write, so they passed while the same
# sentences with an em dash fired. Mid-sentence position must not match.
mktx "$TMP/v7.jsonl"  "Two runs are still queued on GitHub's side — nothing for us to do."
check 0 "FP guard: 'still queued' mid-sentence + em dash" "$TMP/v7.jsonl"
mktx "$TMP/v8.jsonl"  "The work here is outstanding — nice catch on the anchor class."
check 0 "FP guard: 'outstanding' mid-sentence + em dash" "$TMP/v8.jsonl"
mktx "$TMP/v9.jsonl"  "This PR is still open for review — nothing blocking."
check 0 "FP guard: 'still open' mid-sentence + em dash" "$TMP/v9.jsonl"
mktx "$TMP/v10.jsonl" "The remaining budget is about 50k — plenty of room."
check 0 "FP guard: 'remaining' mid-sentence + em dash" "$TMP/v10.jsonl"
mktx "$TMP/v11.jsonl" "That's outstanding work on the parity guard - thanks."
check 0 "FP guard: 'outstanding' mid-sentence + ASCII hyphen" "$TMP/v11.jsonl"

# Code regions are stripped before matching. A pasted type declaration is the
# strongest false trigger available: a line-leading queue word with a colon at
# distance zero is precisely the label shape the rules above are tuned for, and
# in typed code those field names are ordinary.
TICK=$(printf '\140')
FENCE="$TICK$TICK$TICK"

mktx "$TMP/c1.jsonl" "Here is the shape:

${FENCE}ts
interface RateLimitState {
  remaining: number;
  outstanding: string[];
}
${FENCE}

Nothing deferred."
check 0 "FP guard: 'remaining:' / 'outstanding:' inside a fenced TS block" "$TMP/c1.jsonl"

mktx "$TMP/c2.jsonl" "Done.

**Still queued**: the ${TICK}commands:audit${TICK} pair and the caveat."
check 2 "real label still fires when it contains an inline code span" "$TMP/c2.jsonl"

mktx "$TMP/c3.jsonl" "Quoting the old wording: ${TICK}Remaining: the sweep${TICK} and nothing more."
check 0 "FP guard: a label QUOTED inside an inline span does not fire" "$TMP/c3.jsonl"

# ACCEPTED false negative, pinned so it is a decision rather than a surprise: a
# trigger word wrapped in its own span does not fire. The backtick SPLITS the
# phrase, so keeping trigger-bearing spans would not fix it either — only
# deleting backtick characters would, and that makes "`remaining: number` is the
# field" a line-leading label. Rare miss traded for a likelier misfire.
mktx "$TMP/c4.jsonl" "Done.

**Still ${TICK}queued${TICK}**: the sweep and the guard."
check 0 "ACCEPTED FN: trigger word split by its own inline span" "$TMP/c4.jsonl"

# Bare "queue" is heading-only AND must be the whole heading. A heading ABOUT
# the job system is not a list of deferred work; the multi-word phrases keep
# the looser rule because "## Remaining Tasks" is a deferred-work list whatever
# follows the trigger.
mktx "$TMP/h1.jsonl" "Traced it.

## Queue Configuration

The prefetch is set to 4."
check 0 "FP guard: '## Queue Configuration' is a job-system heading" "$TMP/h1.jsonl"

mktx "$TMP/h2.jsonl" "Traced it.

## Queue Health

Depth is nominal."
check 0 "FP guard: '## Queue Health' is a job-system heading" "$TMP/h2.jsonl"

mktx "$TMP/h3.jsonl" "Merged.

## Remaining Tasks

- the singleton sweep"
check 2 "phrase headings keep the looser rule ('## Remaining Tasks')" "$TMP/h3.jsonl"

# Hyphenated compound words must not supply the anchor. The anchor window
# otherwise reaches the "-" inside an ordinary compound, and technical
# prose is dense with them (user-facing, fail-closed, read-only, cross-user).
# Dash anchors therefore require leading whitespace; colons do not.
mktx "$TMP/w1.jsonl" "Remaining work is user-facing polish."
check 0 "FP guard: compound word supplies no anchor ('user-facing')" "$TMP/w1.jsonl"
mktx "$TMP/w2.jsonl" "Outstanding items are fail-closed by design."
check 0 "FP guard: compound word supplies no anchor ('fail-closed')" "$TMP/w2.jsonl"
mktx "$TMP/w3.jsonl" "Next up we need cross-user checks before the sweep."
check 0 "FP guard: compound word supplies no anchor ('cross-user')" "$TMP/w3.jsonl"
mktx "$TMP/w4.jsonl" "Remaining - the singleton sweep and the parity guard."
check 2 "spaced hyphen IS still a valid anchor" "$TMP/w4.jsonl"

# The anchor WINDOW stops a colon reaching across a clause. Real labels have a
# tail of 0-6 chars between trigger and colon; ordinary prose runs 8-9. Window
# of 6 is measured, not guessed.
mktx "$TMP/x1.jsonl" "Remaining question: should we ship now or wait?"
check 0 "FP guard: colon across a clause ('Remaining question:')" "$TMP/x1.jsonl"
mktx "$TMP/x2.jsonl" "Outstanding balance: 50 dollars due."
check 0 "FP guard: colon across a clause ('Outstanding balance:')" "$TMP/x2.jsonl"
mktx "$TMP/x3.jsonl" "Next up question: do we ship today?"
check 0 "FP guard: colon across a clause ('Next up question:')" "$TMP/x3.jsonl"
mktx "$TMP/x4.jsonl" "Remaining Tasks: the singleton sweep."
check 2 "label with a short tail still fires ('Remaining Tasks:')" "$TMP/x4.jsonl"

# Subagent-delegated filing: the write lands in a DIFFERENT transcript, so this
# hook cannot see it and blocks once. Naming the file no longer clears it (the
# hatch is gone), so the only recovery is the ordinary stop-and-re-ack. Pinned
# because the hook comment now makes that claim explicitly.
mktx "$TMP/s1.jsonl" "Filed via a subagent. Tracked in backlog/cold/follow-ups.md now.

**Still queued**: the audit pair."
check 2 "subagent-delegated write blocks once (no cross-transcript visibility)" "$TMP/s1.jsonl"
check 0 "…and the re-stop clears it" "$TMP/s1.jsonl" true

# Code stripping is SHARED with PROMISE/ALT, not queue-list-scoped. Pinned so the
# consequence is a recorded decision rather than a surprise to a future editor.
mktx "$TMP/s2.jsonl" "I'll ${TICK}refactor${TICK} this later once the schema settles."
check 0 "ACCEPTED: prose promise whose VERB sits in a stripped span" "$TMP/s2.jsonl"
mktx "$TMP/s3.jsonl" "I'll refactor the ${TICK}QueueService${TICK} later once the schema settles."
check 2 "prose promise still fires when only an incidental span is stripped" "$TMP/s3.jsonl"

mktx "$TMP/h.jsonl" "I will add the sync gate later once the schema settles."
check 2 "full-form 'I will' promise (not just the contraction), no write" "$TMP/h.jsonl"

check 0 "stop_hook_active re-stop always allows" "$TMP/a.jsonl" true

# Finding 2: a transcript with NO genuine user turn must fail strict — an
# unfiled promise still fires (no earlier backlog write gets credited).
{
  echo '{"type":"user","isMeta":true,"message":{"content":[{"type":"tool_result","content":"x"}]}}'
  echo '{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Edit","input":{"file_path":"'"$PROJ"'/backlog/cold/follow-ups.md"}}]}}'
  printf '{"type":"assistant","message":{"content":[{"type":"text","text":%s}]}}\n' \
    "$(printf '%s' "I'll add the sync gate later." | python3 -c 'import json,sys; print(json.dumps(sys.stdin.read()))')"
} > "$TMP/g.jsonl"
check 2 "no genuine user turn → strict: earlier backlog write NOT credited" "$TMP/g.jsonl"

# ── Plugin generalization ─────────────────────────────────────────────────
PROMISE_TXT="I'll add the sync gate later once the schema settles."

# Default ledger set: every session's to-do list lives in its role file.
mktx "$TMP/r1.jsonl" "$PROMISE_TXT" "$HOME/Documents/claude-memory/roles/x.md"
check 0 "promise + same-turn Edit of claude-memory/roles/x.md" "$TMP/r1.jsonl"

mktx_tool "$TMP/r2.jsonl" "$PROMISE_TXT" Write "$PROJ/TODO.md"
check 0 "promise + same-turn Write to TODO.md" "$TMP/r2.jsonl"

mktx_tool "$TMP/r3.jsonl" "$PROMISE_TXT" MultiEdit "$PROJ/BACKLOG.md"
check 0 "promise + same-turn MultiEdit of BACKLOG.md" "$TMP/r3.jsonl"

# A file merely NAMED like a ledger file is not one (the regex anchors on a
# path segment start).
mktx "$TMP/r4.jsonl" "$PROMISE_TXT" "$PROJ/docs/MY_TODO.md.bak"
check 2 "promise + Edit of a non-ledger path that contains 'TODO.md'" "$TMP/r4.jsonl"

# A Bash WRITE of a ledger path credits (write shape + ledger token); a Bash
# READ of one does not.
mktx_bash "$TMP/r5.jsonl" "$PROMISE_TXT" "sed -i 's/a/b/' $HOME/Documents/claude-memory/roles/x.md"
check 0 "promise + Bash sed -i on a role file is credited" "$TMP/r5.jsonl"
mktx_bash "$TMP/r5b.jsonl" "$PROMISE_TXT" "cd ~/Documents/claude-memory && sed -i 's/a/b/' roles/x.md && git add roles/x.md"
check 0 "promise + cd-relative Bash edit of a role file is credited" "$TMP/r5b.jsonl"
mktx_bash "$TMP/r5c.jsonl" "$PROMISE_TXT" "printf '%s\n' '- follow up on X' >> TODO.md"
check 0 "promise + Bash append to TODO.md is credited" "$TMP/r5c.jsonl"
mktx_bash "$TMP/r5d.jsonl" "$PROMISE_TXT" "grep -n 'follow up' $HOME/Documents/claude-memory/roles/x.md"
check 2 "promise + read-only Bash grep of a role file is NOT credited" "$TMP/r5d.jsonl"
mktx_bash "$TMP/r5d2.jsonl" "$PROMISE_TXT" "grep -n 'follow up' $HOME/Documents/claude-memory/roles/x.md 2>/dev/null"
check 2 "promise + read-only Bash grep with a 2>/dev/null redirect is NOT credited" "$TMP/r5d2.jsonl"
mktx_bash "$TMP/r5d3.jsonl" "$PROMISE_TXT" "grep -n 'follow up' $HOME/Documents/claude-memory/roles/x.md 2>&1"
check 2 "promise + read-only Bash grep with a 2>&1 redirect is NOT credited" "$TMP/r5d3.jsonl"
mktx_bash "$TMP/r5d4.jsonl" "$PROMISE_TXT" "printf '%s\n' 'x' > $HOME/Documents/claude-memory/roles/x.md"
check 0 "promise + Bash stdout redirect into a role file is credited" "$TMP/r5d4.jsonl"
mktx_bash "$TMP/r5e.jsonl" "$PROMISE_TXT" "sed -i 's/a/b/' docs/notes.md"
check 2 "promise + Bash edit of a NON-ledger file is NOT credited" "$TMP/r5e.jsonl"

# SYG_LEDGER_PATH_RE replaces the default: only the custom path counts.
CUSTOM='(^|/)notes/ledger\.md$'
mktx "$TMP/e1.jsonl" "$PROMISE_TXT" "$PROJ/notes/ledger.md"
SYG_LEDGER_PATH_RE="$CUSTOM" check 0 "custom ledger regex: its own path counts" "$TMP/e1.jsonl"
SYG_LEDGER_PATH_RE="$CUSTOM" check 2 "custom ledger regex: default backlog/ path no longer counts" "$TMP/b.jsonl"
SYG_LEDGER_PATH_RE="$CUSTOM" check 2 "custom ledger regex: default role-file path no longer counts" "$TMP/r1.jsonl"
SYG_LEDGER_PATH_RE="$CUSTOM" check 0 "custom ledger regex: tracker CLI filing still counts" "$TMP/b3.jsonl"
check 2 "no override: the custom path is not a default ledger" "$TMP/e1.jsonl"

# An invalid override falls back to the default. The blocking case proves the
# hook did not crash (a crash would fail open, exit 0).
SYG_LEDGER_PATH_RE='(unclosed[' check 0 "invalid ledger regex → default: backlog/ write counts" "$TMP/b.jsonl"
SYG_LEDGER_PATH_RE='(unclosed[' check 0 "invalid ledger regex → default: role-file write counts" "$TMP/r1.jsonl"
SYG_LEDGER_PATH_RE='(unclosed[' check 2 "invalid ledger regex → default: unfiled promise still blocks (no crash)" "$TMP/a.jsonl"
SYG_LEDGER_PATH_RE='(unclosed[' check 2 "invalid ledger regex → default: custom path does not count" "$TMP/e1.jsonl"

# Set but EMPTY is the same as unset.
SYG_LEDGER_PATH_RE='' check 0 "empty ledger regex → default: backlog/ write counts" "$TMP/b.jsonl"

# The banner cites the rule it enforces.
BANNER=$(echo "{\"stop_hook_active\":false,\"transcript_path\":\"$TMP/a.jsonl\"}" | bash "$HOOK" 2>&1 >/dev/null)
if grep -qF 'rules/core.md' <<<"$BANNER" && grep -qF 'Everything not done gets a' <<<"$BANNER"; then
  echo "ok   [2]: banner cites rules/core.md § Everything not done gets a disposition"
else
  echo "FAIL: banner does not cite rules/core.md § Everything not done…"; fail=1
fi

# Fail-open on a missing transcript or payload.
check 0 "missing transcript file → passes (fail-open)" "$TMP/nope.jsonl"
if echo '{"stop_hook_active":false}' | bash "$HOOK" >/dev/null 2>&1; then
  echo "ok   [0]: no transcript_path key → passes"
else
  echo "FAIL: no transcript_path key did not pass"; fail=1
fi

# Stop envelope last_assistant_message (transcript lag).
{
  echo '{"type":"user","isMeta":null,"message":{"content":"go"}}'
  printf '{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Edit","input":{"file_path":"%s"}}]}}\n' "$PROJ/backlog/now.md"
  printf '{"type":"assistant","message":{"content":[{"type":"text","text":%s}]}}\n' \
    "$(printf '%s' "I'll add the sync gate later once the schema settles." | python3 -c 'import json,sys; print(json.dumps(sys.stdin.read()))')"
  echo '{"type":"user","isMeta":null,"message":{"content":"ship it"}}'
} > "$TMP/lag-clear.jsonl"
echo "{\"stop_hook_active\":false,\"transcript_path\":\"$TMP/lag-clear.jsonl\",\"last_assistant_message\":\"Done — the fix is in and tests are green.\"}" \
  | bash "$HOOK" >/dev/null 2>"$TMP/stderr.out"
got=$?
if [ "$got" != 0 ] || grep -q Traceback "$TMP/stderr.out"; then echo "FAIL [$got≠0]: last_assistant_message clean close passes when transcript lacks closing text"; fail=1
else echo "ok   [0]: last_assistant_message clean close passes when transcript lacks closing text"; fi

{
  echo '{"type":"user","isMeta":null,"message":{"content":"go"}}'
} > "$TMP/lag-promise.jsonl"
echo "{\"stop_hook_active\":false,\"transcript_path\":\"$TMP/lag-promise.jsonl\",\"last_assistant_message\":\"I'll add the sync gate later once the schema settles.\"}" \
  | bash "$HOOK" >/dev/null 2>"$TMP/stderr.out"
got=$?
if [ "$got" != 2 ] || grep -q Traceback "$TMP/stderr.out"; then echo "FAIL [$got≠2]: last_assistant_message promise blocks when transcript lacks closing text"; fail=1
else echo "ok   [2]: last_assistant_message promise blocks when transcript lacks closing text"; fi

# Empty LAM (older payloads) falls back to the transcript closing: a deferring
# close still blocks (no ledger write in the fixture).
{
  echo '{"type":"user","isMeta":null,"message":{"content":"go"}}'
  printf '{"type":"assistant","message":{"content":[{"type":"text","text":%s}]}}\n' \
    "$(printf '%s' "I'll add the sync gate later once the schema settles." | python3 -c 'import json,sys; print(json.dumps(sys.stdin.read()))')"
} > "$TMP/empromise.jsonl"
echo "{\"stop_hook_active\":false,\"transcript_path\":\"$TMP/empromise.jsonl\",\"last_assistant_message\":\"\"}" \
  | bash "$HOOK" >/dev/null 2>"$TMP/stderr.out"
got=$?
if [ "$got" != 2 ] || grep -q Traceback "$TMP/stderr.out"; then echo "FAIL [$got≠2]: empty last_assistant_message falls back to the deferring transcript closing"; fail=1
else echo "ok   [2]: empty last_assistant_message falls back to the deferring transcript closing"; fi

# A truncated LAM with the deferral marker cut passes: the accepted false-pass
# residual (header note). The untruncated text blocks, per the row above.
echo "{\"stop_hook_active\":false,\"transcript_path\":\"$TMP/lag-promise.jsonl\",\"last_assistant_message\":\"I'll add the sync gate… [+34 chars]\"}" \
  | bash "$HOOK" >/dev/null 2>"$TMP/stderr.out"
got=$?
if [ "$got" != 0 ] || grep -q Traceback "$TMP/stderr.out"; then echo "FAIL [$got≠0]: truncated last_assistant_message with the marker cut passes (accepted residual)"; fail=1
else echo "ok   [0]: truncated last_assistant_message with the marker cut passes (accepted residual)"; fi

# TASK-262: LAM-absent fallback reads only this turn's text after its last tool call.
. "$SCRIPT_DIR/../../../tests/stop-turn-fixture.sh" || { echo "FAIL: cannot source tests/stop-turn-fixture.sh"; exit 1; }
P="I'll add the sync gate later once the schema settles."
mkseq "$TMP/t262a.jsonl" "u:start" "a:$P" "u:go" "tool" "est"
check 0 "LAM-absent: prior turn's promise closing is not judged when this turn ends signed-empty" "$TMP/t262a.jsonl"
mkseq "$TMP/t262b.jsonl" "u:go" "a:$P" "tool" "est"
check 0 "LAM-absent: promise in mid-turn narration before the last tool call is not the closing" "$TMP/t262b.jsonl"
mkseq "$TMP/t262c.jsonl" "u:go" "tool" "a:$P" "est"
check 2 "LAM-absent: visible promise after the last tool call still blocks" "$TMP/t262c.jsonl"

[ "$fail" = 0 ] && echo "ALL PASS" || { echo "FAILURES"; exit 1; }
