---
id: TASK-462
title: >-
  mcp-server skill: shared standard for MCP server development
status: In Progress
assignee:
  - seyag
created_date: '2026-12-17T23:16:00Z'
updated_date: '2026-12-17T23:42:00Z'
labels:
  - seyag
  - skills
dependencies: []
priority: high
ordinal: 462000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Add a language-neutral `mcp-server` skill defining the standard for MCP server development, with TypeScript and Python notes where the languages differ. The wording stays generic (public repo): no project names, no local paths, no machine-only tools.

Grounding premise: every normative claim about protocol behavior is probed against the live specification and vendor guidance at write time, not written from memory — the MCP specification (modelcontextprotocol.io, cite the version the skill reflects) and Anthropic's tool-design guidance for agents. Where a section states a default or a boundary, cite the page it was probed against.

Coverage:
1. Tool naming and descriptions
2. Input and output schemas
3. Tool-error results versus protocol exceptions
4. stdio versus streamable HTTP transport
5. Auth for hosted servers
6. Logging only to stderr (stdout is the transport)
7. Timeouts and cancellation
8. Pagination or size limits on large results
9. Versioning
10. Tests, including an in-process client round trip

Consumers (unnamed here by design): two MCP servers under development adopt it on landing — a TypeScript server whose release is held until this merges, and a Python stdio server that gets a conformance audit against it.

Related: TASK-345 (tool prefix knob) is the one existing MCP-adjacent task; check its state before writing.

Priority rationale: high — owner-ordered via relayed ruling 2026-12-17, and a consumer release is held on the merge; it is scheduled immediately after PR #781's in-flight review round lands, ahead of the TASK-438 batch's final PR.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 The `mcp-server` skill ships under `plugins/seyag/skills/mcp-server/` with SKILL.md frontmatter matching the sibling skills' conventions, and its wording is generic throughout
- [ ] #2 Every normative protocol claim cites the spec page it was probed against, and the skill names the spec version it reflects
- [ ] #3 All ten coverage sections are present, each either normative or carrying an explicit scoping note for why it is deferred
- [ ] #4 TypeScript and Python notes cover the language-specific differences without duplicating the shared body
- [ ] #5 Any runnable command block in the skill has been run once in the state it is written for (command blocks are code)
- [ ] #6 Standard ship flow: PR open, store lint and CI green, review round closed
<!-- AC:END -->
