# Superconnector MCP client matrix (2026-12-12; dev.tentura.io and a local stack)

Source: owner session on dev (S1+S2, AGENT_API_ENABLED=true) + dev server log and agent_grant rows.

| Client | Registration | Result | Evidence |
|---|---|---|---|
| Claude Code | CIMD (https://claude.ai/oauth/claude-code-client-metadata) | PASS: discovery, consent, token, 5+ tool calls | log 15:58: 401 /mcp -> protected-resource -> authorization-server -> /oauth/authorize -> decision 302 -> /oauth/token 200 -> /mcp 200; agent_grant row, verified=t, kind=cimd |
| claude.ai (web) | CIMD (https://claude.ai/oauth/mcp-oauth-client-metadata) | PASS: same round trip, /mcp 200 | agent_grant row 15:58, verified=t |
| ChatGPT (web) | CIMD (https://chatgpt.com/oauth/client.json); declares `private_key_jwt`, also supports `none` | fixed, awaiting owner retest | Owner saw `invalid_request` on dev with redirect URI `https://chatgpt.com/connector_platform_oauth_redirect`. Dev advertises resource `https://dev.tentura.io/mcp`; the original request’s `resource` and requested scopes were not available in the capture for this fix. |
| Claude Desktop | not tested | - | - |
| Claude mobile | not tested | - | - |
| grokbot | DCR (/oauth/register, client kind=dcr, verified=f) | PASS: register 201 -> consent -> token -> ~60 /mcp calls | dev log 16:08-16:09; two register calls, one client_id orphaned |
| DCR path | exercised by grokbot | PASS | see above |
| grokbot (later run) | CIMD (owner reported 2026-12-15) | PASS per owner confirmation 2026-12-16 (SD.0 probe, SD.8 smoke) | owner statement; the 2026-12-12 dev log rows above remain the recorded evidence |
| /_qa/mcp (developer mode) | bearer DEV_MCP_TOKEN | ENABLED on dev 2026-12-15 23:03 UTC; tools/list returned 52 tools incl. dev_user_create, dev_users_list, dev_login_link, dev_email_latest, dev_notifications_rendered | manager check with the real token; wrong/no token 401, route 404 before the switch |

## ChatGPT public-client token policy

Tentura treats this client as public: S256 PKCE, exact registered redirect URI,
and an unverified consent label. It does not fetch the advertised JWKS or
implement `private_key_jwt`.

For supported token grants, the endpoint ignores `client_assertion` and
`client_assertion_type` when `client_id` is present. Neither field is a
credential or a source of client identity (see [RFC 7523 §3](https://www.rfc-editor.org/rfc/rfc7523.html#section-3)).
The normal code and refresh-token bindings still apply; without `client_id`
the request gets `invalid_request`. The JWT bearer grant itself remains
unsupported (`unsupported_grant_type`).

## Claude Code protocol facts (recorded 2026-12-12, claude-code 2.1.345, local stack, AGENT_API_ENABLED=true)

Fixture: `packages/server/test/agent/dev/fixtures/claude_code_capture.json` (server/discover, tools/list, tools/call tentura_guide; Authorization redacted).

| Field | Value |
|---|---|
| Revision negotiated | 2026-07-28 (stateless); the server lists 2026-07-28 and 2025-11-25 |
| First request | `server/discover` (no `initialize`); every request carries `Mcp-Method` and `MCP-Protocol-Version: 2026-07-28`, `tools/call` also `Mcp-Name` |
| Session id | none sent |
| Auth | `Authorization: Bearer` from the config header; with that header set there is no OAuth fallback |
| Tools | 10 read-only tools; `tools/list` response about 4 KB |
| Model fills | tool arguments only (`tentura_guide` topic) |

The `grokbot` row stays open: its protocol revision, elicitation, schema limit and header-token behaviour need the owner probe (7hjc.84, manual, end of the queue).

Protocol revision (older rows): not recorded. The server logs only method/path/status, and `initialize` params are not logged. To fill the column: log the `protocolVersion` of `initialize` and the `MCP-Protocol-Version` header (small server change), then reconnect each client.
Confirmation path (S0b / 7hjc.67): not yet recorded (needs a write tool call per client).
