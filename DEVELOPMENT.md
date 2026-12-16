# Development Setup

## Prerequisites

- Docker & Docker Compose (v2+)
- Flutter SDK (stable channel, currently 3.44+)
- Dart SDK (bundled with Flutter)

## Quick Start

One-shot bootstrap — creates `.env` with a real dev JWT keypair, starts infra,
and applies Hasura metadata:

```bash
./scripts/dev-up.sh
```

Or step by step:

```bash
# 1. Create .env from the example (once), then write a real dev JWT keypair.
#    The .env.example keys are placeholders the server rejects under
#    ENVIRONMENT=dev/prod (Env._assertJwtKeys).
cp .env.example .env
./scripts/gen-dev-jwt.sh

# 2. Start infrastructure (Postgres, MeritRank, Hasura, MinIO, pgAdmin)
docker compose up -d

# 3. Apply Hasura metadata (else My Work / My people show
#    "field 'beacon' not found in type: 'query_root'")
./scripts/hasura_apply_metadata.sh

# 4. Start the Tentura API server (port 2080)
./scripts/run-server-local.sh

# 5. In a second terminal — start the Flutter web debug server (port 8888)
cd packages/client
bash ../../scripts/with_web_compiler_tmp.sh flutter run -d web-server --web-port=8888 \
  --dart-define=SERVER_NAME=http://localhost:8888 \
  --dart-define=WS_SERVER_NAME=http://localhost:2080 \
  --dart-define=IMAGE_SERVER=http://localhost:9000/tentura
```

Open <http://localhost:8888> in a browser.

To enable the guide link under **Sign-ins and access → Connected assistants**,
set the client Dart define `ASSISTANT_CONNECTION_HELP_URL` to the absolute
public URL published by the landing site. For the dev web deployment, include
it in `CLIENT_DART_DEFINES`; for local builds use `--dart-define`. If the guide
URL is not configured, users can still copy the connector URL.

## Architecture Overview

```
Browser :8888  ──proxy──▶  Tentura API :2080  ──▶  Postgres :5432  ◀──▶  MeritRank (internal)
                  │
                  └──proxy──▶  Hasura :8080  ──▶  Postgres :5432

MinIO :9000 (S3-compatible object storage, console at :9001)
pgAdmin (Postgres UI, host-networked)
```

The Flutter dev server on `:8888` reverse-proxies API requests to the
backend services (configured in `packages/client/web_dev_config.yaml`):

| Path prefix               | Target                      |
|----------------------------|-----------------------------|
| `/api/v2/graphql`          | Tentura API `:2080`         |
| `/api/v2/ws`               | Tentura API `:2080` (WS)    |
| `/api/v1/graphql`          | Hasura `:8080` → `/v1/graphql` |
| `/shared/`                 | Tentura API `:2080`         |
| `/firebase-messaging-sw.js`| Tentura API `:2080`        |

## Port Map

| Port  | Service               |
|-------|-----------------------|
| 2080  | Tentura API (Dart)    |
| 5432  | PostgreSQL            |
| 8080  | Hasura GraphQL Engine |
| 8888  | Flutter web dev server|
| 9000  | MinIO S3 API          |
| 9001  | MinIO Console         |

## Detailed Steps

### 1. Environment File

Copy `.env.example` to `.env`. The defaults work out of the box for local
development (test JWT keys, `NEED_INVITE=false`, debug mode on).

Optional HMAC env vars (see `.env.example` for full notes):

| Variable | Purpose |
|----------|---------|
| `UNSUBSCRIBE_SIGNING_SECRET` | Email notification one-click unsubscribe tokens |
| `GENEALOGY_NODE_KEY_SECRET` | Opaque `G…` ids for invite-genealogy graph nodes |
| `CONTACT_MATCH_HMAC_KEYS` | Versioned HMAC keys (`1:<secret>,2:<secret>`) for matching imported email contacts; required to import contacts with an email, keep every version stored rows reference |

Local dev can omit both (genealogy falls back to a dev default). Staging/production
should set dedicated values in `.env`; Docker prod passes them via `compose.prod.yaml`.

### 2. Docker Compose

```bash
docker compose up -d          # start all services
docker compose down            # stop all services
docker compose logs -f postgres  # tail a specific service
```

`compose.yaml` includes `compose.dev.yaml` which runs Postgres, MeritRank,
Hasura, MinIO, and pgAdmin. All services except MeritRank use
`network_mode: host` so they bind directly to `localhost`.

Wait for Postgres to become healthy before proceeding (Hasura depends on it):

```bash
docker compose ps   # STATE should show "healthy" for postgres
```

### 3. Tentura API Server

```bash
./scripts/run-server-local.sh
```

This script loads `.env`, checks that port 2080 is free, and runs
`dart run bin/tentura.dart` inside `packages/server`. It runs in the
**foreground** — Ctrl+C stops it.

Successful startup prints:

```
Worker #0 web server listen [0.0.0.0:2080]
```

### 4. Flutter Web Debug Server

```bash
cd packages/client
bash ../../scripts/with_web_compiler_tmp.sh flutter run -d web-server --web-port=8888 \
  --dart-define=SERVER_NAME=http://localhost:8888 \
  --dart-define=WS_SERVER_NAME=http://localhost:2080 \
  --dart-define=IMAGE_SERVER=http://localhost:9000/tentura
```

Key points:

- Uses the **web-server** device so it serves HTTP without launching a
  browser window.
- `SERVER_NAME=http://localhost:8888` makes the app send API requests to
  the dev server origin, which proxies them to the backend.
- `WS_SERVER_NAME=http://localhost:2080` tells the WebSocket client to
  connect directly to the API (the Flutter dev server cannot proxy WS).
- Hot reload is available via `r` in the terminal.
- The launcher locks its compiler scratch directory while Flutter runs and removes
  it on exit. Use the same wrapper for manual web builds and browser test runs.
- First compilation takes ~30 seconds; subsequent hot reloads are fast.

**Important:** Do not launch via `nohup` or `&` with stdio redirection —
this breaks the Dart Development Service WebSocket and causes the process
to crash.

### Alternative: Chrome Device

For full DevTools integration (breakpoints, inspector):

```bash
cd packages/client
bash ../../scripts/with_web_compiler_tmp.sh flutter run -d chrome --web-port=8888 \
  --dart-define=SERVER_NAME=http://localhost:8888 \
  --dart-define=WS_SERVER_NAME=http://localhost:2080 \
  --dart-define=IMAGE_SERVER=http://localhost:9000/tentura
```

## QA endpoints

When `QA_AUTH_ENABLED=true` and `QA_AUTH_TOKEN` is set (dev/staging only), the
Tentura API exposes secret-gated `/_qa/*` routes for automated testing:

- `GET /_qa/latest-email` — read captured magic-link payloads for QA email domains
- `POST /_qa/send-fcm` — send a one-shot FCM push by `userId` or device `token`

See [`docs/qa-push-testing.md`](docs/qa-push-testing.md) for FCM setup, curl
examples, and troubleshooting.

## Codegen

After modifying GraphQL queries, Freezed entities, Drift tables, Auto Route
screens, or Injectable annotations:

```bash
dart run build_runner build -d   # -d deletes conflicting outputs
```

For localization changes (`.arb` files in `l10n/`):

```bash
flutter gen-l10n
```

## Hasura

- Console: <http://localhost:8080/console> (admin secret: `password`)
- To fetch the GraphQL schema into the client:

  ```bash
  docker compose run --rm schema_fetcher
  ```

The app calls Hasura at `/api/v1/graphql`, which merges Postgres with the **Tentura remote schema** (`TENTURA_GRAPHQL_URL` → Tentura API on port 2080). Hasura caches that schema from introspection. If you add or change arguments on Tentura-only mutations (for example `beaconWithdraw`), validation errors such as `beaconWithdraw has no argument named 'message'` mean Hasura’s cache is stale.

**Fix:** Start or restart the Tentura server with the new code, then reload the remote schema:

- **Console:** Settings → Remote Schemas → `tentura` → **Reload**
- **CLI:**

  ```bash
  curl -sS -X POST http://localhost:8080/v1/metadata \
    -H "X-Hasura-Admin-Secret: password" \
    -H "Content-Type: application/json" \
    -d '{"type":"reload_remote_schema","args":{"name":"tentura"}}'
  ```

## MinIO

- Console: <http://localhost:9001> (user: `minioadmin`, password: `minioadmin`)
- S3 API: <http://localhost:9000>
- Bucket: `tentura`

The Tentura server uses the Dart `minio` client for uploads. Set these in `.env` (see `.env.example`):

| Variable | Purpose |
|----------|---------|
| `S3_ENDPOINT` | S3 host only, or `host:port` (e.g. `localhost:9000`). The server splits host and port for the client. |
| `S3_BUCKET` | Bucket name (e.g. `tentura`). |
| `S3_ACCESS_KEY` / `S3_SECRET_KEY` | MinIO credentials (default dev: `minioadmin` / `minioadmin`). |
| `S3_PATH_STYLE` | Set to `true` for MinIO and most self-hosted S3-compatible APIs; `false` for AWS-style virtual-hosted buckets. |
| `S3_USE_SSL` | Set to `true` when the S3 API is reached over HTTPS (e.g. production behind TLS). Set to `false` for local MinIO on plain HTTP (`http://localhost:9000`). If omitted, it defaults to `false`. |
| `IMAGE_SERVER` | Public base URL for image links in API responses (scheme + host + port + bucket path as clients resolve URLs), e.g. `http://localhost:9000/tentura`. |

## pgAdmin

- <http://localhost:5050> (email: `admin@local.host`, password: `password`)
- Server mode is disabled; connects to Postgres automatically.

## Restarting Everything

```bash
# Full restart
docker compose down && docker compose up -d

# Kill and restart the API server
pkill -f 'bin/tentura\.dart'
./scripts/run-server-local.sh

# Kill and restart the web dev server
fuser -k 8888/tcp
cd packages/client
bash ../../scripts/with_web_compiler_tmp.sh flutter run -d web-server --web-port=8888 \
  --dart-define=SERVER_NAME=http://localhost:8888 \
  --dart-define=WS_SERVER_NAME=http://localhost:2080 \
  --dart-define=IMAGE_SERVER=http://localhost:9000/tentura
```

## Cursor IDE / Agentic Development Notes

When using the Cursor IDE browser MCP to interact with the Flutter web app:

- **Buttons and navigation** work normally via `browser_click`.
- **Text input does not work** with CanvasKit (the default web renderer).
  Flutter renders on a `<canvas>` element; DOM-level `fill`/`type` calls
  update a hidden input but Flutter's framework never reads them. This is a
  known Flutter web limitation with all browser automation tools.
- For tasks that require text input (e.g., creating a user), use the
  API directly or a Dart test script.

## Monorepo Structure

**Documentation:** [`docs/README.md`](docs/README.md) (index) · [`AGENTS.md`](AGENTS.md) (agent entry) · [`DEV_GUIDELINES.md`](DEV_GUIDELINES.md).

```
tentura/
├── lib/                     # Shared domain (root package: tentura_root)
├── packages/
│   ├── client/              # Flutter app (mobile + web)
│   ├── server/              # Dart API server
│   └── tentura_lints/       # Custom analyzer plugin (architecture lints)
├── compose.yaml             # Default: includes compose.dev.yaml
├── compose.dev.yaml         # Local dev services
├── compose.prod.yaml        # Production (Tentura in Docker + Caddy)
├── hasura/                  # Hasura metadata (`metadata.json`); schema lives in server migrations
├── sql/                     # Legacy pre-squash trigger extract (`triggers.sql`); not applied by anything
├── l10n/                    # Localization .arb files
└── scripts/                 # Helper scripts
```
