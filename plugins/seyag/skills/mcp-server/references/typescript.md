# TypeScript notes for the mcp-server standard

What differs when implementing the mcp-server standard (SKILL.md, grounded in
MCP spec revision 2026-07-28) in TypeScript. Each area splits cleanly: what
the spec requires (cited) and what is recommended practice (uncited). SDK
mentions stay generic — the official TypeScript SDK is named for what it
covers, never by class or function name; verify whatever SDK version you use
targets revision 2026-07-28 before trusting it. Its README names stdio and
Streamable HTTP among the server transports it implements (observed
2026-12-17); SDK coverage beyond the transports — schema validation, test
utilities — is not probed here: check the SDK's docs before relying on it.

## Process model (stdio)

The spec requires (spec 2026-07-28, basic/transports/stdio): one process
reading newline-delimited UTF-8 JSON-RPC from stdin and writing responses to
stdout, no embedded newlines in a message, nothing non-MCP on stdout, logs on
stderr, and prompt exit when stdin reaches EOF.

Recommended practice: a single Node-style event-loop process is a natural fit —
the whole protocol is "read a line, dispatch, write a line", so no worker pool
is needed to keep framing correct. Bind every log sink to stderr at
initialization (a stdout-bound default logger silently corrupts the transport),
and treat stdin's end-of-stream event as the graceful-shutdown trigger rather
than waiting for a signal. The official TypeScript SDK implements this
transport (see the opening note); adopting it removes the two easiest ways
to break the framing (embedded newlines and stray stdout writes).

## Header construction (streamable HTTP)

The spec requires (spec 2026-07-28, basic/transports/streamable-http):
`MCP-Protocol-Version` on every POST matching the `_meta` protocol version,
`Mcp-Method` on every POST, `Mcp-Name` on `tools/call`, `resources/read`, and
`prompts/get`, with non-header-safe values sent in the `=?base64?{b64}?=`
sentinel form, and server-side validation that headers match the body.

Recommended practice: build one helper that derives the full header set from
the outgoing message object, so header↔body match holds by construction in a
single place instead of at every call site — this is also the function to unit
test against the sentinel cases. HTTP header values are ASCII-restricted,
which is exactly why the sentinel form exists: any `Mcp-Name` value that is
not header-safe — for example a non-ASCII tool or resource name — uses it.
An SDK implementing this
transport necessarily builds these headers — they are part of the transport
— so reuse its construction when proxying or hand-rolling (e.g. behind a
framework route) rather than reconstructing headers ad hoc.

## JSON Schema handling

The spec requires (spec 2026-07-28, server/tools): `inputSchema` is a valid
JSON Schema object defaulting to draft 2020-12; when `outputSchema` is
present, `structuredContent` MUST conform to it.

Recommended practice: keep schemas as plain serializable objects in source
when exact emitted output matters; schema-builder libraries can generate them
but may not emit draft 2020-12 by default — check the emitted `$schema` once,
not per build. Validate `structuredContent` against `outputSchema` before
returning, in code, on every response; a conformance bug otherwise surfaces as
a client-side validation failure you cannot see. If your SDK validates
`structuredContent` against `outputSchema` (check its docs — this note is
not probed), lean on it; hand-rolled servers need the validation added
explicitly.

## Testing hooks

The base tier SKILL.md § 11 calls for is an in-process round trip: if your
SDK ships an in-memory client/server transport pair (check its docs — not
probed here), use it; otherwise connect a real client over the real
transport inside one test process. Either way, layer the transport
conformance checks (framing on stdio, required headers on streamable HTTP)
as separate tests. For the stdio tier, drive the server as a real
subprocess in at least one test — stdout-purity bugs (a logger or
console.log writing to stdout) only show up across a real process boundary.
