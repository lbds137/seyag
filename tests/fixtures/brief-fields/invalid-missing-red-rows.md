# Unit: add a greeting flag to the demo tool

A brief whose block lacks the red_rows field, so brief-fields must reject it.

~~~brief-fields
schema: 1
allowed_paths:
- src/demo.sh
proof_commands:
- bash tests/demo.probe.sh
~~~
