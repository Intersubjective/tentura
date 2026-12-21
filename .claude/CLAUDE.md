# CLAUDE.md — Tentura

Follow [`AGENTS.md`](../AGENTS.md) (always-on index + invariants) and the scoped rules under [`.cursor/rules/`](../.cursor/rules/). This file holds only Claude-specific notes.

## Search & exploration

Use the token-minimizing ladder in [`.cursor/rules/search-tools.mdc`](../.cursor/rules/search-tools.mdc): known path → `Read`; then Grep/Glob (Serena MCP is switched off since 2026-12-20, nobody used it).

## Architecture work

Layer/DI work (domain, data, ui layers, use cases, repositories, cubits, ports, Injectable) goes through the `clean-architecture` skill (`.claude/skills/clean-architecture/SKILL.md`) — a condensed contract over [`.cursor/rules/architecture.mdc`](../.cursor/rules/architecture.mdc).

## UI work

Client UI must go through the Material 3 design system — invoke the `material-3-flutter` skill (`.claude/skills/material-3-flutter/SKILL.md`) and see [`.cursor/rules/tentura-design-system.mdc`](../.cursor/rules/tentura-design-system.mdc). The design-system invariants and lints are listed in `AGENTS.md`.

**Terminology:** users see **Request** / **Chat**; code paths stay `beacon_view`, `beacon_room`, etc. See [`.cursor/rules/terminology.mdc`](../.cursor/rules/terminology.mdc).

## Local tests

Wrap every `flutter test` / `dart test` / `check-custom-lints.sh` with
[`scripts/run_with_test_cleanup.sh`](../scripts/run_with_test_cleanup.sh).
Bare test processes survive Claude Code SIGKILL and leave RAM-backed
`/tmp/flutter_tools.*` tails. Copy-paste commands: `AGENTS.md` § Verify.
Do not wrap `flutter run` or `scripts/run_client_integration_web_local.sh`
(the wrapper points the server at `postgres-test` while Hasura reads the dev DB,
so the app never sees fresh rows). CI stays unwrapped.

## Claude-specific tooling

- **Serena MCP:** off since 2026-12-20 (`serena-tentura.service` stopped and disabled, no MCP entries). Durable notes live in `.serena/memories/` files; read them directly.
