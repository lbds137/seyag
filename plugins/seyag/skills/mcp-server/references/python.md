# Python notes for the mcp-server standard

What differs when implementing the mcp-server standard (SKILL.md, grounded in
MCP spec revision 2026-07-28) in Python. Each area splits cleanly: what the
spec requires (cited) and what is recommended practice (uncited). SDK mentions
stay generic — the official Python SDK is named for what it covers, never by
class or function name; verify whatever SDK version you use targets revision
2026-07-28 before trusting it. Its README names stdio and Streamable HTTP
among the transports it speaks (observed 2026-12-17); SDK coverage beyond
the transports — schema validation, test utilities — is not probed here:
check the SDK's docs before relying on it.

## Process model (stdio)

The spec requires (spec 2026-07-28, basic/transports/stdio): one process
reading newline-delimited UTF-8 JSON-RPC from stdin and writing responses to
stdout, no embedded newlines in a message, nothing non-MCP on stdout, logs on
stderr, and prompt exit when stdin reaches EOF.

Recommended practice: an asyncio event loop reading stdin line-wise maps
directly onto the transport — one task per request; writes serialized — one
complete line at a time, never interleaved (JSON-RPC matches responses by
`id`, so response order is free). Python-specific stdout hazards are the real
risk here: libraries that `print()` diagnostics, logging handlers bound to
`sys.stdout`, and buffered stdout at EOF all corrupt the transport.
Reconfigure stdout/stderr to UTF-8 with line buffering at startup, and make
sure no logging handler is bound to stdout — the stdlib default is stderr
(`logging.basicConfig()` and the `lastResort` handler both write there), but
libraries and copied snippets often configure `StreamHandler(sys.stdout)`, and
`print()` is the commonest culprit. Wire stdin's
end-of-stream to prompt process exit; do not wait for SIGTERM, which the
client only sends after a grace period. The official Python SDK implements
this transport (see the opening note); adopting it removes the
printed-diagnostic class of stdout corruption entirely.

## Header construction (streamable HTTP)

The spec requires (spec 2026-07-28, basic/transports/streamable-http):
`MCP-Protocol-Version` on every POST matching the `_meta` protocol version,
`Mcp-Method` on every POST, `Mcp-Name` on `tools/call`, `resources/read`, and
`prompts/get`, with non-header-safe values sent in the `=?base64?{b64}?=`
sentinel form, and server-side validation that headers match the body.

Recommended practice: derive the header set from the outgoing message object
in one helper, so header↔body match is enforced once; the same helper is the
unit-test surface for the sentinel cases. Python HTTP stacks differ in how
strictly they validate header values — a client that silently encodes or
truncates a non-ASCII `Mcp-Name` will produce a server-side mismatch, so test
the sentinel path end to end rather than trusting the client library. An SDK implementing this
transport necessarily builds these headers — they are part of the transport
— so hand-rolled transports (e.g. a framework route) should reuse its
construction instead of setting headers per call site.

## JSON Schema handling

The spec requires (spec 2026-07-28, server/tools): `inputSchema` is a valid
JSON Schema object defaulting to draft 2020-12; when `outputSchema` is
present, `structuredContent` MUST conform to it.

Recommended practice: model classes can generate input schemas, but generated
schemas are only as correct as their JSON Schema dialect — Python
model-to-schema converters have historically emitted older drafts, so check
the emitted `$schema` and any draft-2020-12-only keywords (e.g.
`prefixItems`) once. For validation, use a JSON Schema validator library with
explicit draft 2020-12 support and run it over `structuredContent` on every
response; treat validation failure as a server bug, never a swallowed log
line. If your SDK validates `structuredContent` against
`outputSchema` (check its docs — this note is not probed), lean on it;
hand-rolled servers need the validation added explicitly.

## Testing hooks

The base tier SKILL.md § 11 calls for is an in-process round trip: if your
SDK ships an in-memory client/server transport pair (check its docs — not
probed here), use it; otherwise connect a real client over the real
transport inside one test process. Either way, layer the transport
conformance checks (framing on stdio, required headers on streamable HTTP)
as separate tests. For the stdio tier, drive the server as a real
subprocess in at least one test — the stdout-purity hazards above only
reproduce against a real process boundary.
