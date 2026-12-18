---
name: mcp-server
description: 'Development standard for MCP servers, grounded in spec revision 2026-07-28 (per-claim citations): tool design, schemas, the two error channels, stdio and streamable HTTP transports, hosted-server auth, logging, timeouts, pagination, versioning, testing. Use when building, reviewing or auditing an MCP server.'
---

A language-neutral development standard for MCP servers, grounded in the Model
Context Protocol specification revision **2026-07-28**. Every normative claim
(MUST/SHOULD/MAY) cites the spec page it comes from, in the compact form
`(spec 2026-07-28, <page>)`; a claim carrying no citation is recommended
practice, not a spec requirement. Language-specific notes — what changes when
implementing this standard in TypeScript or in Python — live in
[references/typescript.md](references/typescript.md) and
[references/python.md](references/python.md). Older-revision mechanics appear
only as compatibility notes and are never the current answer.

## 1. Tool design and naming

**Spec norms** (spec 2026-07-28, server/tools):

- A server that supports tools MUST declare the `tools` capability; whether it
  sets `listChanged` is the server's choice — claim it only if the server emits
  notifications when the tool list changes, so a server whose tool set never
  changes at runtime should not claim it. One valid form:
  `{"tools": {"listChanged": true}}`. The tool set MUST NOT vary per-connection
  (it MAY vary by authorization), and list ordering SHOULD be deterministic.
- Tool names are unique per server and SHOULD be 1–128 characters drawn from
  `[A-Za-z0-9_.-]`, case-sensitive. An optional `title` field carries the
  human-readable name.
- Tool *annotations* (hints such as read-only or destructive) are untrusted
  metadata: clients MUST treat them as untrusted unless they come from a
  trusted server. The server-side duties are not negotiable: validate inputs,
  enforce access controls, rate-limit, and sanitize outputs.

**Design guidance** (Anthropic, Writing tools for agents): choose a few
high-impact tools over thin API-endpoint wrappers; namespace tool names with
one consistent prefix; return high-signal fields with semantic names rather
than raw IDs; consolidate chained workflows into a single tool; write
descriptions like onboarding a new teammate, making implicit knowledge
explicit; and make error messages actionable — include a correctly formatted
example so the model can self-correct. For servers that need state across
calls, the stateful-handle pattern applies: a creation tool returns an opaque
handle, states the handle's bounded lifetime in its description, and surfaces
expiry as a tool execution error (§ 3), not a protocol error (spec 2026-07-28, server/tools, non-normative).

## 2. Input and output schemas

- `inputSchema` MUST be a valid JSON Schema object — never null — and defaults
  to JSON Schema draft 2020-12 (spec 2026-07-28, server/tools). A tool with no
  parameters SHOULD declare `{"type": "object", "additionalProperties": false}`
  rather than omitting the schema.
- `outputSchema` is optional. When present, the server MUST conform its
  `structuredContent` to it, and clients SHOULD validate. For backward
  compatibility a server SHOULD also return the structured content serialized
  as JSON inside ordinary text content (spec 2026-07-28, server/tools).
- JSON Schema handling differs by language — see the notes:
  [references/typescript.md](references/typescript.md),
  [references/python.md](references/python.md).

## 3. Errors: the two channels

MCP has two distinct error channels, and picking the wrong one breaks client
behavior (spec 2026-07-28, server/tools):

- **Protocol errors** are JSON-RPC error responses: unknown tool, malformed
  arguments (e.g. code `-32602`), server failures. They describe a failure of
  the RPC itself, not of the tool's work.
- **Tool execution errors** are *successful responses* with `isError: true` and
  actionable text in the content. Clients SHOULD surface execution errors to
  the model, and MAY surface protocol errors — which is exactly why the split
  matters: the model can recover from an execution error, but may never see a
  protocol error.

An execution-error response is inert JSON, shaped like:

```json
{
  "content": [
    {
      "type": "text",
      "text": "Invalid customer_id: expected ^cus_[0-9]+$ (e.g. cus_12345), got: abc"
    }
  ],
  "isError": true
}
```

## 4. Transports: stdio

The client launches the server as a subprocess and speaks newline-delimited
UTF-8 JSON-RPC over its stdin and stdout; messages MUST NOT contain embedded
newlines (spec 2026-07-28, basic/transports/stdio).

- stdout carries MCP messages and nothing else: the server MUST NOT write
  anything non-MCP to stdout, and MUST NOT write JSON-RPC *requests* to stdout
  — in this revision a server never originates a JSON-RPC request at all
  (server-to-client interactions are embedded in results), so conforming
  stdout carries only responses and notifications (spec 2026-07-28, basic/transports).
  The client, symmetrically, MUST NOT write non-MCP data or JSON-RPC responses
  to the server's stdin.
- Logging goes to **stderr** as UTF-8 (§ 7).
- Shutdown: the client closes stdin, waits, then escalates to
  SIGTERM→SIGKILL on POSIX or TerminateProcess on Windows. The server SHOULD
  exit promptly on stdin EOF — that is the portable graceful-shutdown signal.
  If the server exits unexpectedly, the client SHOULD restart it; in-flight
  requests are lost and retryable.

## 5. Transports: streamable HTTP

The 2026-07-28 streamable HTTP transport is a single MCP endpoint answering
POST only (spec 2026-07-28, basic/transports/streamable-http):

- Every message is its own POST, with `Accept: application/json,
  text/event-stream` REQUIRED. A request gets either a JSON body or a
  request-scoped SSE stream; a notification-only POST gets `202 Accepted`.
- **No sessions in this revision.** The GET stream, `Mcp-Session-Id`, DELETE,
  and `Last-Event-ID` resumability of older revisions are removed. A server
  speaking only this revision responds 405 to GET and DELETE and ignores
  session headers; a dual-era server keeps the legacy GET stream and session
  handling (compatibility guidance — the legacy shape is defined by the older
  revision, not by this one).
- **Required headers on every POST**: `MCP-Protocol-Version`, which MUST match
  the protocol version in the request `_meta` (mismatch → 400 with code
  `-32020`, `HeaderMismatch`); `Mcp-Method`, naming the RPC method; and
  `Mcp-Name` on `tools/call`, `resources/read`, and `prompts/get`. Values that
  are not header-safe (or that collide with the sentinel) are sent in the
  `=?base64?{b64}?=` sentinel form. Servers MUST validate that headers match
  the body.
- **Cancellation** closes the SSE response stream: the server MUST treat a
  client disconnect as cancellation, and this transport has no
  `notifications/cancelled` (§ 8).
- **Security**: the server MUST validate `Origin` (invalid → 403), SHOULD bind
  to localhost only, and SHOULD implement authorization (§ 6). Behind a proxy,
  set `X-Accel-Buffering: no` so SSE is not buffered, and emit keep-alive SSE
  comment lines on long-idle streams (guidance, not a spec claim).

Header construction differs by language — see the notes:
[references/typescript.md](references/typescript.md),
[references/python.md](references/python.md).

## 6. Authorization for hosted servers

- Authorization is OPTIONAL in MCP. HTTP-based servers SHOULD conform to the
  authorization spec; **stdio servers SHOULD NOT** — they take credentials
  from the environment instead (spec 2026-07-28, basic/authorization).
- The standard is OAuth 2.1, and the MCP server is the OAuth *resource server*.
  It MUST implement OAuth 2.0 Protected Resource Metadata (RFC 9728); clients
  MUST use it for authorization-server discovery; and the authorization server
  MUST offer RFC 8414 metadata or OIDC discovery.
- Clients MUST include the RFC 8707 `resource` parameter in both authorization
  and token requests, identifying the MCP server's canonical URI.
- Bearer tokens travel in the `Authorization` header on every request and MUST
  NOT appear in URI query strings. The server MUST validate tokens — audience:
  issued specifically for it; invalid or expired → 401. Insufficient scope →
  403 with `WWW-Authenticate: Bearer error="insufficient_scope", scope="…"`,
  listing *all* scopes the operation needs in one challenge. Step-up flow: the
  client requests the union of previously granted and challenged scopes and
  retries a bounded number of times.
- Scope minimization: a challenge's scopes are authoritative for the current
  operation; `scopes_supported` is the minimal base set. Servers SHOULD support
  client registration via Client ID Metadata Documents; Dynamic Client
  Registration is deprecated (MAY, kept for compatibility). Servers MUST NOT
  accept or transit tokens issued for other resources.

## 7. Logging

On stdio the spec pins the channel: logs go to stderr as UTF-8, and clients
SHOULD NOT treat stderr output as an error signal (spec 2026-07-28, basic/transports/stdio).
For the HTTP transports the spec pins no logging
channel — use the server framework's ordinary logging facility; this sentence
is guidance, not a spec citation.

## 8. Timeouts and cancellation

- The cancellation message is `notifications/cancelled` with `requestId` and an
  optional `reason` — in practice a stdio mechanism (guidance, not a spec
  claim); on streamable HTTP the client cancels by closing the stream (§ 5).
  A server MUST send `notifications/cancelled` only to tear down a
  `subscriptions/listen` stream (the 2026-07-28 change-notification request,
  whose response stream stays open until torn down)
  (spec 2026-07-28, basic/patterns/cancellation).
- A receiver SHOULD stop processing and free resources; it MUST NOT respond to
  the cancelled request; it MAY ignore cancellations that are unknown, already
  completed, or uncancellable. Clients SHOULD ignore late responses to
  cancelled requests, and both sides MUST handle cancellation races gracefully
  (spec 2026-07-28, basic/patterns/cancellation).
- Timeouts: implementations SHOULD set per-request timeouts (SDKs SHOULD make
  them configurable), cancel on expiry, MAY reset the clock on progress
  notifications, but SHOULD always enforce a maximum (spec 2026-07-28, basic/patterns/cancellation).

## 9. Pagination and response size

- Cursors are opaque tokens: clients MUST treat them as opaque. The empty
  string is a valid cursor and MUST NOT be treated as end-of-list; a missing
  `nextCursor` SHOULD be treated as the end (spec 2026-07-28, server/utilities/pagination).
- Page size is the server's decision — clients MUST NOT assume a size. An
  invalid cursor is a protocol error: `-32602`. Pagination applies to
  `resources/list`, `resources/templates/list`, `prompts/list`, and
  `tools/list` (spec 2026-07-28, server/utilities/pagination).
- Response size is a design duty as much as a protocol one: paginate, filter,
  and trim to high-signal fields before returning a large result (Anthropic,
  Writing tools for agents).

## 10. Versioning and compatibility

- **Modern era (2026-07-28 and later): no handshake.** Every request carries
  its protocol version in `_meta.io.modelcontextprotocol/protocolVersion`,
  alongside `clientInfo` and `clientCapabilities`; the server accepts or
  rejects each request independently (spec 2026-07-28, basic/versioning).
- An unsupported version gets error code `-32022`,
  `UnsupportedProtocolVersionError`, whose `data.supported` lists the versions
  the server accepts; the client SHOULD retry with a mutually supported
  version (spec 2026-07-28, basic/versioning).
- Servers MUST implement `server/discover`; clients MAY probe it first. The
  stdio dual-era probe: `server/discover` returning a modern result or `-32022`
  means a modern server; any other error or a timeout means fall back to the
  legacy `initialize` handshake — never key the fallback on one specific error
  code. Era is a server property: cache it per process (stdio) or per origin
  (HTTP) (spec 2026-07-28, basic/versioning).
- **Legacy revisions (2025-11-25 and earlier) used the `initialize` handshake.**
  Treat legacy mechanics strictly as compatibility targets for talking to older
  peers; they are not the current protocol.
- Extensions are negotiated through the `extensions` map in capabilities, with
  `_meta` key-naming rules; when a peer lacks an extension, revert to core
  behavior or reject the request (spec 2026-07-28, basic/versioning).

## 11. Testing

Guidance section. The only spec behaviors it pins are the era probe (spec 2026-07-28, basic/versioning) and the cancelled-request receiver rules (spec 2026-07-28, basic/patterns/cancellation); the per-transport split is § 8's guidance.

- Base tier: an in-process client round trip — client and server in one
  process — exercising every tool. This is the tier every change should clear
  before anything heavier runs.
- Transport conformance checks: newline framing on stdio (no embedded newlines
  in a message, nothing non-MCP on stdout, prompt exit at stdin EOF); the
  required headers on streamable HTTP (`MCP-Protocol-Version` matching
  `_meta`, `Mcp-Method` on every POST, `Mcp-Name` on the three named methods,
  sentinel-encoded values where needed).
- The era-probe fallback test: modern result or `-32022` selects the modern
  path; any other error or timeout selects the legacy `initialize` fallback.
- Tests for the two error channels' distinct shapes (§ 3): a protocol error is
  a JSON-RPC error response; an execution error is a success response with
  `isError: true`.
- Cancelled requests: a receiver MUST NOT send a response for the cancelled
  `requestId` and SHOULD stop the work and free resources (spec 2026-07-28, basic/patterns/cancellation);
  per transport — `notifications/cancelled` on stdio, client disconnect on
  streamable HTTP — is guidance (§ 8).
- Eval, beyond unit shape: realistic multi-step tasks with verifiable outcomes;
  track tool-call counts and tokens, not just accuracy (Anthropic, Writing
  tools for agents).
