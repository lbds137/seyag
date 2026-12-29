# PR monitoring rationale

The `--sha $(git rev-parse ...)` substitution resolves when the Monitor
executes, not when the push ran, eliminating hand-transcription errors (which
pass format checks and require `git cat-file -e` to reject). A bare `HEAD` can
drift if the checkout hops branches between push and arm or if the shell cwd
sits in a different checkout than the worktree holding the branch; pinning
`'refs/heads/<branch>'` from a surviving checkout that holds the branch closes
both hazards. `pr-ci-wait` also compares `--sha` against GitHub's PR head (with
one re-read for replication lag) and refuses a mismatch so drift costs a
re-arm rather than a mis-watch (fail-open if GitHub is unreachable, so arming
promptly still matters), and refuses an empty `--sha` as a substitution
misfire rather than defaulting to the previous head before GitHub indexes the
push. Finally, `sleep` and hand-rolled poll loops were measured emitting
premature `CI_COMPLETE`, and an "anything in flight?" check alone releases
before a not-yet-created review workflow dispatches — so `pr-ci-wait` requires
both CI settlement and positive existence/completion of the review workflow
run.
