# Tentura Production Deploy — Step by Step

For the Telegram assistant on a blue/green host, including first-time setup,
use [the assistant runbook](assistant-deploy.md). Do not start a second public
proxy or a polling container in each slot.

## Prerequisites (on the DO droplet)

```bash
# Install Docker + Compose v2
curl -fsSL https://get.docker.com | sh
sudo usermod -aG docker $USER   # log out and back in
docker compose version          # must say v2+
```

---

## 1. Create deployment directory and copy config files

```bash
sudo mkdir -p /opt/tentura
sudo chown $USER:$USER /opt/tentura
cd /opt/tentura
```

Copy these files from your local repo to the server:

```bash
scp compose.prod.yaml Caddyfile deploy.sh root@YOUR_SERVER:/opt/tentura/
scp hasura/metadata.json root@YOUR_SERVER:/opt/tentura/hasura/metadata.json
scp scripts/hasura_apply_metadata.sh root@YOUR_SERVER:/opt/tentura/scripts/hasura_apply_metadata.sh
ssh root@YOUR_SERVER "chmod +x /opt/tentura/deploy.sh"
```

Create `hasura/` and `scripts/` on the server first if needed (`mkdir -p /opt/tentura/hasura /opt/tentura/scripts`). CI copies the metadata files on every deploy; bootstrap still needs them before the first CI run.

---

## 2. Generate JWT Ed25519 key pair

```bash
openssl genpkey -algorithm ed25519 -out jwt_private.pem
openssl pkey -in jwt_private.pem -pubout -out jwt_public.pem
```

Format them as single-line with `\n` escapes (required by `.env`):

```bash
awk 'NR==1{printf "%s",$0} NR>1{printf "\\n%s",$0} END{print ""}' jwt_private.pem
awk 'NR==1{printf "%s",$0} NR>1{printf "\\n%s",$0} END{print ""}' jwt_public.pem
```

---

## 3. Set up external services (once)

| Service | What for | Key vars |
|---|---|---|
| **DigitalOcean Spaces** (or any S3) | Image/file storage | `S3_ENDPOINT`, `S3_ACCESS_KEY`, `S3_SECRET_KEY`, `S3_BUCKET` |
| **Resend** | Email magic-link auth | `RESEND_API_KEY`, `RESEND_FROM_EMAIL` |
| **Google Cloud** | OAuth login | `GOOGLE_CLIENT_ID`, `GOOGLE_CLIENT_SECRET` |
| **Telegram** (optional) | OAuth login | `TELEGRAM_LOGIN_CLIENT_ID`, `TELEGRAM_LOGIN_CLIENT_SECRET` |
| **Firebase** | Push notifications (FCM) | `FB_PROJECT_ID`, `FB_CLIENT_EMAIL`, `FB_PRIVATE_KEY`, etc. |
| **Sentry** | Error monitoring (server + client + landing) | Three projects: `server`, `client`, `landing` |

- **DO Spaces**: create a Space, generate an access key pair under API → Spaces Keys. Endpoint is `<region>.digitaloceanspaces.com`. Use `S3_PATH_STYLE=false` and `S3_USE_SSL=true` (unlike local MinIO defaults).
- **Google OAuth**: in Google Cloud Console, create an OAuth 2.0 **Web application** client. Add `https://YOUR_DOMAIN/api/auth/google/callback` as an authorized redirect URI. The resulting **Web Client ID** (`xxxx.apps.googleusercontent.com`) is used in two places: the VPS `.env` (server-side token validation) and `CLIENT_DART_DEFINES` (client-side OAuth init) — same value both places.
- **Firebase**: you need two separate credential sets from the same Firebase project:
  - **Admin SDK** (server push notifications) — create a service account, download the JSON, extract `project_id`, `client_email`, and `private_key`. These go in VPS `.env` only.
  - **Web SDK** (client FCM + app config) — from Firebase Console → Project Settings → Your apps → Web app SDK config snippet. These go in `CLIENT_DART_DEFINES` only. Also grab the VAPID key from Cloud Messaging → Web Push certificates.
- **Sentry**: create three projects — `server` (Dart/Other), `client` (Flutter), `landing` (Browser JS). Copy the DSN from each project's Settings → Client Keys. The server DSN goes in VPS `.env` only; the client and landing DSNs are public values compiled into the web build and go in GH Environment variables. `SENTRY_RELEASE` and `SENTRY_DIST` are baked in by CI automatically.

### Telegram sign-in (optional)

Telegram sign-in uses Telegram's [OpenID Connect login](https://core.telegram.org/bots/telegram-login). Set up the bot in Telegram:

1. In [@BotFather](https://t.me/BotFather), create the bot with `/newbot`.
2. Give the bot a name and a picture that match Tentura.
3. Open the bot's **Login Widget** settings and add both of these to **Allowed URLs**:
   - `https://YOUR_DOMAIN`
   - `https://YOUR_DOMAIN/api/auth/telegram/callback`
4. Copy the **Client ID** and the **Client Secret**. Leave the signing algorithm at `RS256`.

Where the settings go:

- `TELEGRAM_LOGIN_CLIENT_ID` and `TELEGRAM_LOGIN_CLIENT_SECRET` go in the server `.env`. Set both together: the server refuses to start with only one of them.
- `LANDING_TELEGRAM_ENABLED` is a GitHub Environment variable (see step 10). `true` turns the landing button on; unset means off.

```bash
# server .env
TELEGRAM_LOGIN_CLIENT_ID=<client id from BotFather>
TELEGRAM_LOGIN_CLIENT_SECRET=<client secret from BotFather>
```

#### Turn-on order

1. Set `TELEGRAM_LOGIN_CLIENT_ID` and `TELEGRAM_LOGIN_CLIENT_SECRET` in the server `.env`, then restart the server: `docker compose -f compose.prod.yaml up -d --force-recreate tentura`.
2. Set `LANDING_TELEGRAM_ENABLED=true` and redeploy the landing.

#### Turn it off

1. Unset `LANDING_TELEGRAM_ENABLED` (or set it to `false`) and redeploy the landing.
2. Remove `TELEGRAM_LOGIN_CLIENT_ID` and `TELEGRAM_LOGIN_CLIENT_SECRET` from the server `.env`, then restart the server.

#### Rotate the secret

1. Get a new Client Secret in @BotFather.
2. Replace `TELEGRAM_LOGIN_CLIENT_SECRET` in the server `.env`.
3. Restart the server: `docker compose -f compose.prod.yaml up -d --force-recreate tentura`.

The Client ID and `LANDING_TELEGRAM_ENABLED` stay as they are.

---

## 4. Create `.env` on the server

```bash
cd /opt/tentura
cat > .env << 'EOF'
# === POSTGRES ===
POSTGRES_PASSWORD=<strong-random-password>
POSTGRES_HOST=postgres
POSTGRES_PORT=5432
POSTGRES_DBNAME=postgres
POSTGRES_USERNAME=postgres
POSTGRES_MAXCONN=20
# Note: tentura-server forces Drift pool maxConnectionCount=1 regardless
# (statement transactions; see packages/server/WORKAROUNDS.md §4).
# Per-statement limit for request connections, in ms (default 30000; 0 = off).
# Migrations and the task worker are always unbounded; a legitimately long
# request-path query must run `SET LOCAL statement_timeout = ...` itself.
POSTGRES_STATEMENT_TIMEOUT_MS=30000

# === JWT (Ed25519 PEM — use \n line escapes from step 2) ===
JWT_PUBLIC_PEM=-----BEGIN PUBLIC KEY-----\nMC...==\n-----END PUBLIC KEY-----\n
JWT_PRIVATE_PEM=-----BEGIN PRIVATE KEY-----\nMC...==\n-----END PRIVATE KEY-----\n
JWT_EXPIRES_IN=86400

# === CADDY / proxy ===
SERVER_NAME=dev.tentura.io          # no scheme, just hostname
APP_ROOT=/srv/web
LANDING_ROOT=/srv/landing
ACME_EMAIL=cert@yourdomain.com
CLIENT_MAX_BODY_SIZE=20MB
CORS=https://dev.tentura.io

# === HASURA ===
HASURA_GRAPHQL_ADMIN_SECRET=<strong-random-secret>
HASURA_GRAPHQL_CORS_DOMAIN=https://dev.tentura.io

# === TENTURA server ===
ENVIRONMENT=production
LOG_LEVEL=warn
WORKERS_COUNT=4
NEED_INVITE=false
DEBUG_MODE=false
IMAGE_SERVER=https://YOUR_SPACE.fra1.digitaloceanspaces.com/tentura
SESSION_EXPIRES_IN=2592000
REALTIME_ACTOR_ECHO_ENABLED=true
# MIN_CLIENT_VERSION is optional — the server image ships a baked default
# (packages/server/lib/env.dart). Uncomment only to override that release:
# MIN_CLIENT_VERSION=5.0.0

# === S3 (DO Spaces) ===
S3_ENDPOINT=fra1.digitaloceanspaces.com   # host only, no scheme
S3_BUCKET=tentura
S3_ACCESS_KEY=<spaces-access-key>
S3_SECRET_KEY=<spaces-secret-key>
S3_PATH_STYLE=false
S3_USE_SSL=true
# S3_OBJECT_ACL=omit   # only if privacy is enforced by bucket policy

# === EMAIL (Resend) ===
RESEND_API_KEY=re_...
RESEND_FROM_EMAIL=Tentura <auth@yourdomain.com>
# HMAC secrets (email unsubscribe links; invite-genealogy opaque node keys).
# Use dedicated random values; keep GENEALOGY_NODE_KEY_SECRET stable after first deploy.
UNSUBSCRIBE_SIGNING_SECRET=<openssl rand -base64 32>
GENEALOGY_NODE_KEY_SECRET=<openssl rand -base64 32>
# Contact import (#781): `version:secret` pairs. Never drop or change a version that stored rows reference.
CONTACT_MATCH_HMAC_KEYS=1:<openssl rand -base64 32>

# === GOOGLE OAUTH ===
GOOGLE_CLIENT_ID=xxxx.apps.googleusercontent.com
GOOGLE_CLIENT_SECRET=GOCSPX-...
OAUTH_PRELOAD_ENABLED=true

# === REVERSE PROXY ===
# Caddy reaches Tentura over the compose `frontend` network. Without this the
# server rate-limits per proxy address, so every email sign-in on the host shares
# one bucket. Use the actual subnet: `docker network inspect tentura_frontend`.
TRUSTED_PROXY_CIDRS=172.19.0.0/16
# Behind Cloudflare (proxied DNS) also list its ranges (https://www.cloudflare.com/ips/)
# in TRUSTED_PROXY_CIDRS (comma separated) and here (space separated, quoted),
# or every visitor shares the rate limits of a few Cloudflare addresses.
# CADDY_TRUSTED_PROXIES="173.245.48.0/20 103.21.244.0/22 ..."

# === AGENT API (MCP + OAuth, off by default) ===
# Both reach the container through compose.prod.yaml. When on, /mcp and the
# OAuth routes are registered (404 when off). On startup the server registers
# its own /mcp resource using the origin of SERVER_NAME, with the canonical
# scopes unless that resource already has scopes configured.
# AGENT_API_ENABLED=true
# AGENT_TERMS_VERSION=1

# === FIREBASE FCM (server Admin SDK — push notifications only) ===
# These are server-side credentials from the service account JSON.
# Client-side Web SDK values (FB_API_KEY, FB_APP_ID, etc.) go in CLIENT_DART_DEFINES, not here.
FB_PROJECT_ID=your-firebase-project
FB_CLIENT_EMAIL=firebase-adminsdk-xxx@your-firebase-project.iam.gserviceaccount.com
FB_PRIVATE_KEY=-----BEGIN PRIVATE KEY-----\n...\n-----END PRIVATE KEY-----\n

# === SENTRY (server) ===
# DSN from the "server" Sentry project → Settings → Client Keys.
# Client and landing DSNs are public values — they go in GH Environment variables, not here.
# When unset, Sentry is fully disabled — no overhead.
# SENTRY_RELEASE and SENTRY_DIST are baked into the image by CI; do not set them here.
SERVER_SENTRY_DSN=https://xxx@oyyy.ingest.sentry.io/zzz
SENTRY_TRACES_SAMPLE_RATE=0.1   # optional; default for new traces
EOF

chmod 600 .env
```

Any bucket policy granting anonymous `s3:GetObject` must limit that grant to
`images/placeholder/avatar.jpg` and `images/placeholder/beacon.jpg`. Uploaded
images are served through the app’s authenticated route. For existing objects
and CDN caches, follow the cutover in [ADR 0015](adr/0015-private-image-urls.md).

---

## 5. (Optional) Create `compose.override.yaml`

For per-host structural overrides. Copy the example and edit:

> **CI deploys overwrite `compose.prod.yaml`** with the repo's copy (the old
> file is kept as `compose.prod.yaml.prev` and the diff is printed in the
> deploy log). Anything specific to one host — env tuning, extra services,
> resource limits — must live in `compose.override.yaml`, which deploys never
> touch. Compose merges `environment` by variable name, so an override entry
> replaces the same variable from `compose.prod.yaml`.

```bash
# from local dev machine
scp examples/compose.override.example.yaml root@YOUR_SERVER:/opt/tentura/compose.override.yaml
```

Minimum useful production override:

```yaml
# /opt/tentura/compose.override.yaml
services:
  proxy:
    environment:
      - "SERVER_NAME=dev.tentura.io"
      - "APP_ROOT=/srv/web"
      - "LANDING_ROOT=/srv/landing"
      - ACME_EMAIL

  postgres:
    command: >-
      postgres
      -c max_connections=200
      -c shared_buffers=256MB

  tentura:
    image: ghcr.io/intersubjective/tentura:latest
    environment:
      - "SERVER_NAME=https://dev.tentura.io"   # full URL with scheme for the Tentura container
      - NEED_INVITE
      - POSTGRES_MAXCONN
```

---

### MeritRank memory budget and monitoring

MeritRank 0.12.0 serves reverse scores for absent or evicted peers from
snapshots, so the walks cache must cover active readers rather than every
peer in a reader's visible set.

- The walks cache must be at least the number of active readers, with headroom;
  never lower `MERITRANK_WALKS_CACHE_SIZE=300` below that population (202 at
  rollout).
- At 10k walks, the walks cache costs about 1 MB per cached frame; account for
  both buffer copies, graph storage and runtime overhead when sizing the host.
- `MERITRANK_SNAPSHOTS_MB` defaults to 256 MiB, a process-wide reverse-score
  snapshot budget shared by both buffer copies; 0 disables snapshots.
- Compose also ships `MERITRANK_ON_DEMAND_NUM_WALKS=10000` and
  `MERITRANK_SNAPSHOT_STALENESS=2`; the latter is a heuristic tolerance, not
  a strict freshness guarantee.

Put host-specific tuning in `compose.override.yaml`. Mirror the effective
`MERITRANK_WALKS_CACHE_SIZE` and `MERITRANK_SNAPSHOTS_MB` settings in the
`tentura` service environment so its health report uses the same limits.

`GET /health` remains a liveness probe (HTTP 200, `status: "ok"`). Its
`meritrank` object reports `walksCacheSize`, `activeReaders` (presence within
the last 24 hours), `walksCacheOverCapacity`, `snapshotBytes`,
`snapshotBudgetBytes` and `snapshotPressure`. Over-capacity means active
readers exceed a bounded cache; snapshot pressure means measured usage is at
or above the snapshot budget. A status read that fails or takes longer than
1 s reports `available: false`, so the probe never waits on a busy DB
connection.
The current pgmer2 interface does not expose service snapshot usage, so the
production repository reports `snapshotBytes: null` and
`snapshotPressure: null` rather than claiming spare capacity. `available`
describes the status read, not an independent probe of the MR service.
Check the MeritRank container's memory and logs alongside this signal:

```bash
docker stats --no-stream meritrank
docker compose -f compose.prod.yaml -f compose.override.yaml logs --tail=100 meritrank
```

### Semantic search: model files

The model is not in the image. With `SEMANTIC_SEARCH_ENABLED=true` for the
`tentura` service (in `.env`, `compose.override.yaml` or the deploy environment)
`deploy.sh` provides it before it touches the running release:

- `ENCODER_MANIFEST` pins the files, their sizes and SHA-256. It defaults to
  `/opt/tentura/encoder-manifest.json`, which CI copies from
  `docs/plans/statement-search/model/manifest.json`.
- `ENCODER_SOURCE_URL` is the base URL of the files: each is fetched from
  `<base>/<path in the manifest>`. Set it in `.env`. The manifest names no
  location, and distribution of the model needs separate approval.
- Checked files go to `/opt/tentura/models/<SHA-256 of the manifest>/`, mounted
  read-only at `/models/encoder`. An intact copy is used again without a
  download. A failed download or check stops the deploy; the old release stays.
- `deploy.log` records the digest as `model_sha256`. The models of the active
  and the previous release are kept. To go back, deploy with the previous
  manifest: that needs no download.

With the flag unset or `false` none of this is needed or created.

### Semantic search: health, crashes and recovery

With `SEMANTIC_SEARCH_ENABLED=true` the server loads a native encoder, which
can end the whole process. Compose then restarts it (`unless-stopped`):

- A text that was being indexed at the time is quarantined and not tried again.
  So is a text that the encoder failed on three times. Editing it queues the new
  revision.
- After two crashes within ten minutes the server starts in safe mode: the
  encoder is not loaded, whatever the number of restarts. `/health` reports
  `semantic.state: "degraded"`; everything else, keyword search included, works.

`GET /health` shows only `semantic.state`. For the operator, set
`SEMANTIC_HEALTH_TOKEN` in the `tentura` service environment (without it the
route does not exist):

```bash
docker compose -f compose.prod.yaml exec tentura sh -c \
  'curl -fsS -H "Authorization: Bearer $SEMANTIC_HEALTH_TOKEN" http://127.0.0.1:2080/health/semantic'
# {"state":"ready","safeMode":false,"queuedJobs":0,"quarantinedRevisions":1,"recentCrashes":1}
```

To end safe mode and forget the counted crashes, then load the encoder again:

```bash
docker compose -f compose.prod.yaml exec tentura /tentura semantic_recovery
docker compose -f compose.prod.yaml restart tentura
```

To also give a quarantined text another chance, name its source as
`statement:<id>`, `request:<id>` or `post:<id>`. A new crash quarantines it
again. A quarantined text also holds up the switch to a new model, until it is
edited, withdrawn or released.

```sql
SELECT source_type, source_id FROM search_index_job WHERE state = 'quarantined';
```

```bash
docker compose -f compose.prod.yaml exec tentura \
  /tentura semantic_recovery --release statement:<id>
```

While the encoder is loaded the server writes no core files and discards its
stderr, because both could contain what people wrote. Its log is on stdout.

### Query observability with pg_stat_statements

The prod `postgres` service preloads `pg_stat_statements` and `auto_explain`
(`compose.prod.yaml`): all statements are tracked with I/O timing, statements
slower than 1 s are logged, and `auto_explain` logs the plan (with `ANALYZE`
and buffers) of statements slower than 2 s. The extension itself is created by
a schema migration, so it exists after the first deploy that runs it.

Open a psql shell:

```bash
docker compose -f compose.prod.yaml exec postgres psql -U postgres
```

Top queries by total time, worst single call, and call count:

```sql
SELECT calls, round(total_exec_time::numeric, 1) AS total_ms,
       round(mean_exec_time::numeric, 2) AS mean_ms,
       round(max_exec_time::numeric, 1) AS max_ms, left(query, 120) AS query
FROM pg_stat_statements ORDER BY total_exec_time DESC LIMIT 20;

SELECT calls, round(max_exec_time::numeric, 1) AS max_ms, left(query, 120) AS query
FROM pg_stat_statements ORDER BY max_exec_time DESC LIMIT 20;

SELECT calls, round(total_exec_time::numeric, 1) AS total_ms, left(query, 120) AS query
FROM pg_stat_statements ORDER BY calls DESC LIMIT 20;
```

`auto_explain` plans and slow-statement lines go to the postgres container log,
which the compose file ships to journald:

```bash
journalctl CONTAINER_NAME=postgres --since "1 hour ago" | grep -A40 'duration:'
```

Changing these settings needs a postgres restart (`shared_preload_libraries`).

#### Postgres statistics report

**Never reset stats on dev.** `pg_stat_statements_reset()` clears shared
history. Instead, from the repo root, measure an interval with two read-only
snapshots of the `postgres` database:

```bash
scripts/pg_stat_top.sh dev report
scripts/pg_stat_top.sh dev snapshot a
# Run the workload once, e.g. load the same set of scores.
scripts/pg_stat_top.sh dev snapshot b
scripts/pg_stat_top.sh dev diff a b
```

Repeat with names `c` and `d` after the change. Compare `mr_*` calls and
milliseconds for the same workload in `diff a b` and `diff c d`. Example
from dev (excerpt):

```text
       calls     total_ms  [focus]
           2         1.15  mr_*
           2         1.62  beacon_can_read_content
```

The diff mean is interval milliseconds / interval calls; the ratio compares
it with the first snapshot's cumulative mean. New IDs have no baseline;
disappeared IDs may have been evicted. If counters fall or reset timestamps
change, take a fresh pair. On quiet runs the sampler's own `SELECT
json_build_object(...)` and `pg_stat_statements` function may lead the list.

`report` and `diff` accept `--limit N` (default 15) and `--json`. Snapshots
stay in `${TMPDIR:-/tmp}/pg_stat_top/<target>/<name>.json`; diff is offline.
`dev` needs SSH access. Use `local` for the running Docker stack with
`pg_stat_statements` preloaded (PG 17); function counts need `track_functions`.
The script does not start or reconfigure Postgres.

## Statements release and migration

This coordinated client/server release will remove private capability labels, help-tag evidence and projections, routing mutes, capability forward reasons, and need slugs and help-type slugs. It preserves accounts, trust, personal tags, notes, Requests, Posts, offers, evaluations and discussions. Old labels are never converted into statements. Everyone starts with zero statements at cutover, whether their account is new or existing.

Restrict access to the pre-release database backup to operators responsible for recovery. The backup expires under the backup retention period in the [privacy policy](legal/privacy.md#retention-periods). Rehearse on an isolated database before scheduling the production cutover; follow the [cutover plan](plans/capability-statement-search.md#application-cutover).

## 6. First deploy — start the stack

```bash
cd /opt/tentura
mkdir -p web landing pg_data

docker compose -f compose.prod.yaml -f compose.override.yaml pull
docker compose -f compose.prod.yaml -f compose.override.yaml up -d

# Watch logs until stable
docker compose -f compose.prod.yaml logs -f
```

Wait until Postgres logs `database system is ready to accept connections` and Tentura logs `Worker #0 web server listen`.

The Tentura server applies pending SQL migrations on startup. The history was squashed on 2026-09-20: `m0193` is a generated schema baseline that creates the full schema, all triggers and all functions in one migration, and anything added since follows it. **Do not apply `sql/triggers.sql` manually** — everything in it is already inside the migrations.

> **Before deploying a squash.** migrant picks the next migration by comparing against `MAX(schema_version.version)`, so a database at or past the baseline's version skips it entirely — but a database *below* it would be handed the baseline and would create objects over live ones. Check the target first:
>
> ```bash
> docker compose -f compose.prod.yaml exec postgres \
>   psql -U postgres -tAc 'SELECT max(version) FROM public.schema_version'
> ```
>
> It must be at or above the baseline version (`0193`). Regenerate a baseline with `dart run tool/squash_baseline.dart` in `packages/server`; see `docs/plans/migration-squash-plan.md`.

---

## 7. Hasura metadata (automatic on deploy)

**CI** copies `hasura/metadata.json` and the apply script to `/opt/tentura` before invoking `deploy.sh`. **Bootstrap** must seed those files once (see §1).

`replace_metadata` is a **full replace** — git `hasura/metadata.json` is the source of truth. Console-only edits (common when staging override enables the Hasura console) are wiped on the next deploy.

### Deploy order and mixed-version window

1. `deploy.sh` takes a web archive and a validated commit SHA. It stages the
   archive, pulls `tentura:sha-<SHA>`, and resolves the image digest.
2. The inactive app slot starts alongside the serving slot. It must pass the
   server `/health`, Hasura metadata apply and consistency, and private Caddy
   smoke checks before the public proxy is stopped or live files are changed.
3. The script publishes the web files, starts the candidate public proxy, and
   removes the old app containers. Successful deploys record the commit, server
   image digest, archive checksum and, with semantic search on, model digest in
   `/opt/tentura/deploy.log`.

Before publishing a staged `privacy.html`, deploy makes anonymous GETs to
`STORAGE_CUTOVER_BUCKET_URL` and `STORAGE_CUTOVER_CDN_URL`. Set these to the
unsigned bucket and CDN URLs for the same private object in `/opt/tentura/.env`
(or the deploy environment). Only a direct bucket 403 and a direct CDN 403 or
404 allow the policy to go live. Missing URLs or failed checks leave the
previous policy in place and do not block the rest of the deploy.

Postgres and MeritRank stay in the original `tentura` Compose project. The app
projects alternate between `tentura-blue` and `tentura-green`; each uses a
private bridge to the shared database. If you recreate the Postgres container
manually, reattach it to the active slot's `<project>_data` network with the
`postgres` alias. Use `.deploy-active` to find the serving slot after a deploy.

On an unsuccessful cutover the script removes the candidate and restores the
previous proxy and web files. This is not a database rollback: both slots use
one database and Hasura metadata catalog. Migrations and metadata changes must
be compatible with the previous app during the overlap and after a rollback.

If the metadata apply fails or is skipped after migration, rerun
`bash /opt/tentura/scripts/hasura_apply_metadata.sh` from a container that can
reach the internal Metadata API. On the VPS, export
`HASURA_GRAPHQL_ADMIN_SECRET` and run:

```bash
docker run --rm --network container:hasura \
  -e HASURA_GRAPHQL_ADMIN_SECRET \
  -v /opt/tentura/hasura:/opt/tentura/hasura:ro \
  -v /opt/tentura/scripts/hasura_apply_metadata.sh:/opt/tentura/scripts/hasura_apply_metadata.sh:ro \
  badouralix/curl-jq:ubuntu bash /opt/tentura/scripts/hasura_apply_metadata.sh
```

After recovery and after every deploy that includes a migration, run
`scripts/hasura_check_metadata.sh`. From your checkout with the target host's
`HASURA_GRAPHQL_ADMIN_SECRET` exported, use its Metadata API base URL:

```bash
HASURA_URL=https://dev.tentura.io/api bash scripts/hasura_check_metadata.sh
```

---

## 9. Deploy the Flutter web client (first time / manual)

Build locally, then upload:

```bash
# Get the client semver for SENTRY_RELEASE
CLIENT_VERSION=$(grep '^version:' packages/client/pubspec.yaml | sed 's/version:[[:space:]]*//' | sed 's/+.*//')
GIT_SHA=$(git rev-parse HEAD)

cd packages/client
bash ../../scripts/with_web_compiler_tmp.sh flutter build web --wasm \
  --dart-define=SERVER_NAME=https://tentura.io \
  --dart-define=IMAGE_SERVER=https://YOUR_SPACE.fra1.digitaloceanspaces.com/tentura \
  --dart-define=FB_APP_ID=1:123456789:web:abc... \
  --dart-define=FB_API_KEY=AIza... \
  --dart-define=FB_SENDER_ID=123456789 \
  --dart-define=FB_PROJECT_ID=your-firebase-project \
  --dart-define=FB_AUTH_DOMAIN=your-firebase-project.firebaseapp.com \
  --dart-define=FB_STORAGE_BUCKET=your-firebase-project.appspot.com \
  --dart-define=FB_VAPID_KEY=<your-vapid-key> \
  --dart-define=GOOGLE_CLIENT_ID=xxxx.apps.googleusercontent.com \
  --dart-define=SENTRY_DSN=https://xxx@oyyy.ingest.sentry.io/zzz \
  --dart-define=SENTRY_ENVIRONMENT=prod \
  --dart-define="SENTRY_RELEASE=tentura@${CLIENT_VERSION}" \
  --dart-define="SENTRY_DIST=${GIT_SHA}"
# Omit the SENTRY_DSN line entirely to disable client Sentry (not an empty string — omit it).

cd ../..
tar -czf /tmp/web-$(date +%Y%m%d).tar.gz -C packages/client/build/web .
scp /tmp/web-*.tar.gz root@YOUR_SERVER:/tmp/
```

Then on the server:

```bash
cd /opt/tentura
# The matching server image must already be published as tentura:sha-<SHA>.
OVERRIDE_FILE=compose.override.yaml ./deploy.sh /tmp/web-YYYYMMDD.tar.gz "$VALIDATED_SHA"
```

---

## 10. Wire up GitHub Actions CI/CD

Under **Settings → Environments** in your GitHub repo, create two environments — `dev` (triggered by pushes to `main`) and `prod` (triggered by pushes to `release`) — each with:

| Secret / Variable | Value |
|---|---|
| Secret `VPS_HOST` | server IP or hostname |
| Secret `VPS_SSH_KEY` | private SSH key for the deploy user |
| Secret `CLIENT_DART_DEFINES` | Firebase-only `KEY=VALUE` blob — see format below |
| Variable `CLIENT_SERVER_NAME` | `https://dev.tentura.io` (dev) / `https://tentura.io` (prod) |
| Variable `IMAGE_SERVER` | `https://YOUR_SPACE.fra1.digitaloceanspaces.com/tentura` |
| Variable `CLIENT_SENTRY_DSN` | DSN from the **client** Sentry project; omit to disable client Sentry |
| Variable `LANDING_SENTRY_DSN` | DSN from the **landing** Sentry project; omit to disable landing Sentry |
| Variable `LANDING_GOOGLE_ENABLED` | `true` or `false` |
| Variable `LANDING_TELEGRAM_ENABLED` | `true` shows Telegram sign-in on the landing; unset means off — see [Telegram sign-in](#telegram-sign-in-optional) |

All Sentry DSNs are public values — they end up compiled into client-side WASM/JS that any user can inspect, so plain variables (not secrets) are correct.

CI also passes `SENTRY_ENVIRONMENT` (`dev` or `prod`), `SENTRY_RELEASE=tentura@<semver>`, and `SENTRY_DIST=<git-sha>` automatically on every build. The server's `SERVER_SENTRY_DSN` is set in the VPS `.env` and is not a CI secret.

### `CLIENT_DART_DEFINES` format

This secret contains **only Firebase (`FB_*`) keys**. Do not put `SERVER_NAME`, `IMAGE_SERVER`, or Sentry values here — those are injected separately by the pipeline via individual `--dart-define` flags and would conflict.

Paste a plain multiline `KEY=VALUE` block into the secret textarea — one key per line, no quotes, no trailing spaces:

```
FB_APP_ID=1:123456789:web:abcdef123456
FB_API_KEY=AIzaSy...
FB_PROJECT_ID=your-firebase-project
FB_AUTH_DOMAIN=your-firebase-project.firebaseapp.com
FB_STORAGE_BUCKET=your-firebase-project.appspot.com
FB_SENDER_ID=123456789
FB_VAPID_KEY=BNmB...
GOOGLE_CLIENT_ID=xxxx.apps.googleusercontent.com
```

All Firebase values come from Firebase Console → Project Settings → Your apps → Web app SDK config snippet:
- **`FB_APP_ID`** — Web App ID (`1:…:web:…`). This is **not** the API key. Wrong value causes `firebaseinstallations` HTTP 400 in the browser.
- **`FB_VAPID_KEY`** — Web Push certificate key from Cloud Messaging → Web Push certificates.
- **`GOOGLE_CLIENT_ID`** — the OAuth 2.0 Web Client ID from Google Cloud Console (same value as in VPS `.env`). Used by the client to initiate Google sign-in.

GitHub preserves newlines in multiline secrets, so paste the block as-is. CI writes it to a file and passes it to `flutter build web --dart-define-from-file`.

Push to `main` → deploys to `dev`. Push to `release` → deploys to `prod`.

---

## 11. Verify

```bash
# Persistent services and the serving proxy/API/Hasura after an automated deploy.
docker compose -f compose.prod.yaml ps
slot=$(cat .deploy-active)
DEPLOY_WEB_ROOT="$PWD/web" DEPLOY_LANDING_ROOT="$PWD/landing" \
  docker compose -p "$slot" -f compose.prod.yaml -f ".deploy-slots/$slot.yaml" ps

# TLS cert provisioned (give Caddy ~60s on first start)
curl -I https://dev.tentura.io

# Hasura health
curl https://dev.tentura.io/api/v1/graphql \
  -H "Content-Type: application/json" -d '{"query":"{__typename}"}'

# Tentura API health
curl https://dev.tentura.io/api/v2/graphql \
  -H "Content-Type: application/json" -d '{"query":"{__typename}"}'
```

---

## Common pitfalls

- **`SERVER_NAME` is used twice with different values.** Caddy gets the bare hostname (`dev.tentura.io`); the Tentura container gets the full URL with scheme (`https://dev.tentura.io`). Both must be set correctly.
- **`FB_APP_ID` must be the Firebase Web App ID** (`1:xxx:web:yyy` from Project settings → Your apps), not the API key (`AIza...`). Wrong value causes `firebaseinstallations` HTTP 400 in the browser.
- **`S3_PATH_STYLE=false` + `S3_USE_SSL=true`** for DO Spaces — opposite of local MinIO defaults.
- **Postgres data** lives in `./pg_data`. Back it up before any major upgrade.
- **Do not enable synchronous replication** (`synchronous_standby_names`) without migrating realtime off LISTEN/NOTIFY first. NOTIFY holds a cluster-global lock across each notifying commit's WAL flush; with a synchronous standby that hold grows to the replication RTT and serializes practically all writes (nearly every write transaction fires realtime triggers). Adopt the transactional-outbox fallback (`docs/archive/plans/issue-73-full-interactivity-plan.md`, section 16 item 7) before adding a synchronous standby. Async replicas are unaffected.
- **Caddy TLS** auto-provisions via ACME on first start. Port 80 must be open for the HTTP-01 challenge.
- **After `.env` changes**, recreate only the affected container: `docker compose -f compose.prod.yaml up -d --force-recreate tentura`.
- **Hasura metadata deploy**: `deploy.sh` fails if `hasura/metadata.json` or the apply script are missing, if `docker compose up --wait` times out (migrations/crashloop), or if metadata is inconsistent with Postgres (migration/metadata mismatch). Keep healthchecks and `depends_on: service_healthy` in `compose.prod.yaml`; overrides should be additive only — do not drop healthy dependencies.
- **Hasura console edits** on staging (override enables console) are overwritten every deploy — edit `hasura/metadata.json` in git instead.
- **Hasura remote schema cache**: deploy applies metadata (including `reload_remote_schema` for `tentura`). For ad-hoc reload without a full deploy: `curl -X POST http://hasura:8080/v1/metadata -H "X-Hasura-Admin-Secret: $SECRET" -d '{"type":"reload_remote_schema","args":{"name":"tentura"}}'` (from a container on the `backend` network).
