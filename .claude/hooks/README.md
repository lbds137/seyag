# Cloud hooks

Both scripts here are vendored byte-identical from the canonical upstream. Re-vendor by re-copying, never edit them here.
Task IDs inside the vendored files point at the upstream tracker, not this repo's backlog.
They are registered in `../settings.json`: the gate on SessionStart, and the guard on SessionStart, UserPromptSubmit and PreToolUse (`*`).
Every registration is a no-op unless `CLAUDE_CODE_REMOTE=true`.
A cloud session booted on a tree (or base branch) whose settings.json lacks the guard registrations runs unguarded; `cloud-guard.sh --status` exits 1 there.
Each probe pins its vendored copy.
