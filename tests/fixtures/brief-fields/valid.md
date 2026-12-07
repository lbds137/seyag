# Unit: add a greeting flag to the demo tool

A short brief for the invented `demo-tool` project; the block below is the machine-readable part.

## Verification gates
- Acceptance criteria: the demo probe prints the named rows.

~~~brief-fields
schema: 1
# comment lines and blank lines inside the block are ignored

allowed_paths:
- src/demo tool.sh
- docs/notes with "quotes".md
- lib/odd`name.txt
proof_commands:
- bash tests/demo.probe.sh --verbose "two words"
- echo 'it'"'"'s `fine` \ done'
red_rows:
- ok:   greeting flag: prints "hello" for a `name` argument
- PASS  exit code is 0 when the flag is absent
~~~

## Report
Deviations and gate tails.
