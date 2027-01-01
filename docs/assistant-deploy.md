# Telegram assistant on Tentura: dev 30 Dec, prod 1 Jan

Run **one** polling container per bot, outside Tentura's application slots.
Use different Telegram tokens, databases, state keys and public names on the two
hosts. If moving the same bot, stop the old poller **first**; users must connect
again. Do not copy dev credentials or grants to prod. Rehearse the last section
before the 2 Jan demo.

## Without a second hostname

The main site already routes `/oauth/client.json` and `/oauth/callback` to
`assistant:8081`. To use it, set `PUBLIC_ORIGIN` in `assistant.env` to the
Tentura origin itself (for dev `https://dev.tentura.io`), leave
`ASSISTANT_HOST` unset and skip the DNS record and the separate-host route
below. Create the assistant bridge before deploying Tentura: `deploy.sh` joins
the slot proxy to it when it exists. `/healthz` is then checked inside the
Docker network only. Until the assistant runs, the two paths answer 502.

## Inputs to collect first

* Per host: control of DNS for the app and bot, operator SSH access, a dedicated
  @BotFather polling token, and a Chat Completions endpoint, API key and model
  with strict function calling. Confirm that the published image includes the
  photo tools. If private, obtain GHCR read access.
* For Telegram **login**, also obtain the OIDC pair and configure the allowed
  URLs below. For voice only: Cloudflare Workers AI credentials. For semantic
  search only: permission and a private copy of the exact bundle below.
* Fresh prod: VPS, ACME contact, production SSH/Actions access and S3 storage
  (endpoint, bucket, credentials, public image base and private-object probes).
  The commands generate the database passwords, signing keys and `STATE_KEY`
  locally; these are not inputs to send by chat.

## What survives a release

* `pipeline.yml` (dev, `main`, when deploy is selected) and `pipeline-prod.yml`
  (GitHub environment `prod`, push to **`release`** or manual dispatch on that
  ref) use `.github/actions/deploy-web-archive`. They copy `deploy.sh`,
  `compose.prod.yaml` (old copy `.prev`, diff in CI logs!), `Caddyfile`, Hasura
  metadata/apply script and `encoder-manifest.json` into `/opt/tentura`, plus
  archives into `/tmp`. Do not patch those files or put secrets there. `deploy.sh`
  publishes web/landing, regenerates `.deploy-slots/*.yaml`, pulls the Tentura
  image by commit and switches `.deploy-active`. It does **not** deploy the bot.
* `.env`, `compose.override.yaml`, `compose.assistant.yaml`, `/etc/tentura/assistant.env`,
  `pg_data` and the shared Caddy volumes survive. Deploy retains the active and
  previous model bundles in `models/` when search is enabled. Preserve the existing
  dev override, including proxy settings and database tuning. Never run a bare
  `compose.prod.yaml up` over the slots. Do not merge the bot repo's single-stack
  overlay unchanged: `tentura_frontend` isn't the serving proxy's network.
* `compose.assistant.yaml` uses persistent `tentura_backend` (internal, `postgres`)
  and `tentura_assistant_edge` (egress + proxy). Of the slot services, only the proxy joins
  the latter; the preview site is disabled. Neither 8081 nor 5432 is published.
  On a custom infrastructure project substitute its name for `tentura` in both
  network names. Export `DEPLOY_INFRA_PROJECT` to both `deploy.sh` and bot
  Compose (the script does not read that setting from `.env`). `ASSISTANT_HOST` in
  `/opt/tentura/.env` is a **bare DNS name**, no scheme, port or path. Omit or
  empty it for no separate site. Hosts without a bot need neither the setting
  nor the bridge. No edits to DNS per slot.
* Give the bot its own A (AAAA only with working IPv6), direct to the VPS,
  ports 80/443 to Caddy. No CDN caching, redirects, request logging, analytics
  or query capture on this host. Caddy forwards the original URI to
  `assistant:8081`, sends `no-store` on OAuth, has no site access log and
  handles upstream errors without logging the callback URL. Never debug with a
  real callback URL in tickets, history or logs. `/oauth/client.json` must be
  reachable from Tentura, `/oauth/callback` from the user's browser.

## Dev today

Use the reviewed checkout **before** triggering the Tentura deployment. Commands
below assume Bash, a verified SSH host key and a Docker-enabled `deploy` account.

```bash
VPS=dev.tentura.io
scp compose.assistant.yaml deploy@"$VPS":/opt/tentura/
ssh -t deploy@"$VPS"
```

On dev (replace the example bot name with the DNS record you control):

```bash
export APP=dev.tentura.io BOT=assistant.dev.tentura.io
cd /opt/tentura
cat .deploy-active
docker network inspect tentura_backend >/dev/null
```

As inspected on 30 Dec, the API had `AGENT_API_ENABLED=true`, no Telegram
Login pair and no semantic search. Go to **Both hosts** below. Use the existing
login method or enable Telegram Login as below. Deploy `main` containing **both**
the media tools and proxy changes. For an env-only change dispatch the dev
pipeline on `main`; verify that the deploy job actually ran. A rebuild
of the landing is needed for its Telegram flag. Do not run prod bootstrap on dev.
If the existing override pins the API environment, its values take precedence
over `.env`; keep the proxy hostname and the API's **full HTTPS origin** intact.

## New production host (before the first release)

1. Provision an x86-64 Linux VPS with backups, outbound HTTPS (including Telegram,
   GHCR, LLM and Tentura itself), inbound SSH restricted to admins/CI, public
   80/443 only for web. Point the app and assistant names to it. Example for a
   new Ubuntu 24.04 host, as root; place the verified **public** keys of the
   operator and CI in `/root/deploy.pub`, one per line:

```bash
set -eu
apt-get update
apt-get install -y docker.io docker-compose-v2 curl ca-certificates openssl python3 util-linux rsync
systemctl enable --now docker
useradd -m -s /bin/bash -G docker deploy
install -d -o deploy -g deploy -m 700 /home/deploy/.ssh /etc/tentura
install -o deploy -g deploy -m 600 /root/deploy.pub /home/deploy/.ssh/authorized_keys
install -d -o deploy -g deploy -m 755 /opt/tentura
```

2. In GitHub **prod** set secrets `VPS_HOST` (hostname only) and `VPS_SSH_KEY`
   (matching unencrypted private key, multiline). Variables `CLIENT_SERVER_NAME`
   (`https://APP`), `IMAGE_SERVER` (public absolute image base URL, same as
   server); `LANDING_TELEGRAM_ENABLED=true` only with the login setup below.
   Optional `CLIENT_DART_DEFINES` secret (multiline Firebase FB_*), `CLIENT_SENTRY_DSN`
   and `LANDING_SENTRY_DSN` variables. Allow Actions packages write and access
   to `ghcr.io/intersubjective/tentura-builder` (`latest` for tests **and** the tag
   from `hashFiles('Dockerfile.builder', '.dockerignore', 'scripts/flutter_patches/**')`
   for web). Both pulls must work anonymously on runners; the login in
   `build-server` only applies to that job. This workflow builds
   `tentura`, **not** `tentura-assistant`. Check the assistant image has been
   published with the photo support. CI registry login doesn't log in the VPS.

3. From the release checkout, then as `deploy` on the host:

```bash
read -rp 'Production SSH hostname: ' VPS
scp compose.assistant.yaml scripts/gen-dev-jwt.sh deploy@"$VPS":/opt/tentura/
ssh -t deploy@"$VPS"
```

```bash
set -eu
umask 077
cd /opt/tentura
docker compose version
docker info >/dev/null
# If images are private: use a read:packages credential at the hidden prompt.
# docker login ghcr.io -u YOUR_GITHUB_LOGIN
read -rp 'App DNS name: ' APP
read -rp 'Bot DNS name: ' BOT
read -rp 'ACME email: ' MAIL
read -rp 'Public image base URL (HTTPS): ' IMAGES
read -rp 'S3 endpoint (host only): ' S3HOST
read -rp 'S3 bucket: ' BUCKET
read -rsp 'S3 access key: ' ACCESS; echo
read -rsp 'S3 secret: ' SECRET; echo
export APP BOT
test ! -e .env
cat > .env <<VARS
SERVER_NAME=https://$APP
ACME_EMAIL=$MAIL
ENVIRONMENT=prod
CORS=https://$APP
LOG_LEVEL=WARNING
WORKERS_COUNT=4
NEED_INVITE=false
SESSION_EXPIRES_IN=2592000
HASURA_GRAPHQL_CORS_DOMAIN=https://$APP
HASURA_GRAPHQL_ADMIN_SECRET=$(openssl rand -hex 32)
POSTGRES_HOST=postgres
POSTGRES_PORT=5432
POSTGRES_DBNAME=postgres
POSTGRES_USERNAME=postgres
POSTGRES_PASSWORD=$(openssl rand -hex 32)
UNSUBSCRIBE_SIGNING_SECRET=$(openssl rand -base64 32)
GENEALOGY_NODE_KEY_SECRET=$(openssl rand -base64 32)
CONTACT_MATCH_HMAC_KEYS=1:$(openssl rand -base64 32)
IMAGE_SERVER=$IMAGES
S3_ENDPOINT=$S3HOST
S3_BUCKET=$BUCKET
S3_USE_SSL=true
S3_PATH_STYLE=false
S3_ACCESS_KEY='$ACCESS'
S3_SECRET_KEY='$SECRET'
SEMANTIC_SEARCH_ENABLED=false
SEMANTIC_HEALTH_TOKEN=$(openssl rand -hex 32)
VARS
unset ACCESS SECRET
# Generates real Ed25519 keys locally, not the sample JWT. Never rerun on upgrade.
ENV_FILE=$PWD/.env bash gen-dev-jwt.sh
chmod 600 .env
```

Keep private uploads private; configure CORS and adjust `S3_PATH_STYLE` and
`S3_OBJECT_ACL` for the provider. To publish `privacy.html` on first deploy,
provide unsigned URLs to the **same private test object**. Without these,
`deploy.sh` withholds the page even if the deploy is green:

```bash
read -rp 'Private object bucket URL (anonymous GET 403): ' BUCKET_URL
read -rp 'Private object CDN URL (anonymous GET 403 or 404): ' CDN_URL
printf 'STORAGE_CUTOVER_BUCKET_URL=%s\nSTORAGE_CUTOVER_CDN_URL=%s\n' "$BUCKET_URL" "$CDN_URL" >> .env
```

Decide invite policy before opening signup. Configure another login provider (e.g. Google or Resend) if not
using Telegram; see [production setup](production-deploy.md) for mail, storage
privacy probes, alerts and backups. Without a working login new users cannot
authorize. Never set dev MCP tokens or QA switches on production.

### Statement search model

CI copies the [manifest](plans/statement-search/model/manifest.json), **not the
weights**. The media tools and OAuth don't require semantic search. Leave it
false for a first deployment without authorized weights. For semantic search,
obtain approval for this host and the exact `gemma-mini20-int8a4-v1` bundle;
`distributionApproved` is false. Do not fetch from the license attribution or
publish it. With an approved private HTTPS base serving the manifest's three
relative `files[].path` URLs (`onnx/model_quantized_acc4.onnx`,
`onnx/model_quantized.onnx_data`, `tokenizer.json`; no credentials in URL),
before deploying:

```bash
cd /opt/tentura
read -rp 'Authorized HTTPS bundle directory: ' SOURCE
[[ "$SOURCE" == https://* ]]
sed -i '/^ENCODER_SOURCE_URL=/d; /^SEMANTIC_SEARCH_ENABLED=/d' .env
printf 'ENCODER_SOURCE_URL=%s\nSEMANTIC_SEARCH_ENABLED=true\n' "${SOURCE%/}" >> .env
```

Alternatively pre-stage the authorized files on the VPS under
`models/$(sha256sum < encoder-manifest.json | cut -d' ' -f1)/` preserving `onnx/`
(use the exact release manifest; allow UID 33 to traverse and read the files). `deploy.sh` verifies sizes and SHA-256, mounts
at `/models/encoder` read-only and refuses missing/bad bytes when enabled.
The image supplies the runtime. Allow disk for staging and previous bundles.

## Both hosts — enable the route, deploy Tentura, then start the bot

Run as `deploy` with `APP` and `BOT` set above. On an existing host without
`/etc/tentura`, have root run this once:

```bash
install -d -o deploy -g deploy -m 700 /etc/tentura
```

Do not replace an existing `.env` or `compose.override.yaml`.
On a private GHCR repository, log in as `deploy` with a read-only packages
token (`docker login ghcr.io -u YOUR_GITHUB_LOGIN`) on **each** host.

```bash
set -eu
umask 077
cd /opt/tentura
[[ -n "$BOT" && -n "$APP" && "$BOT" != "$APP" ]]
docker network inspect tentura_assistant_edge >/dev/null 2>&1 || docker network create tentura_assistant_edge
chmod 600 .env
cp -p .env .env.before-assistant
sed -i '/^ASSISTANT_HOST=/d; /^AGENT_API_ENABLED=/d' .env
printf '\nASSISTANT_HOST=%s\nAGENT_API_ENABLED=true\n' "$BOT" >> .env
```

**Telegram sign-in is separate from the polling token.** In @BotFather →
Login Widget for the login bot, allow `https://APP` and exactly
`https://APP/api/auth/telegram/callback` (replace APP; RS256). This is **not**
the assistant's OAuth callback. Set the GitHub environment variable
`LANDING_TELEGRAM_ENABLED=true` **before building**; supply both OIDC values
or neither. Skip this block for an already configured login:

```bash
read -rp 'Telegram Login client ID: ' LOGIN_ID
read -rsp 'Telegram Login client secret: ' LOGIN_SECRET; echo
[[ -n "$LOGIN_ID" && -n "$LOGIN_SECRET" ]]
sed -i '/^TELEGRAM_LOGIN_CLIENT_ID=/d; /^TELEGRAM_LOGIN_CLIENT_SECRET=/d' .env
printf 'TELEGRAM_LOGIN_CLIENT_ID=%s\nTELEGRAM_LOGIN_CLIENT_SECRET=%s\n' "$LOGIN_ID" "$LOGIN_SECRET" >> .env
unset LOGIN_SECRET
```

**Now run the appropriate GitHub pipeline** after the reviewed changes are on
its target branch. In Actions choose **Pipeline → Run workflow → main** for dev
(`deploy-dev`) or **Pipeline Prod → Run workflow → release** for prod
(`deploy-prod`). Do not start a second run if the push already triggered it. For changed
build variables use a new release commit: prod restores `web-build-prod-<sha>`
(including the landing), and re-running the same SHA can reuse the old cache.
Wait for the deploy job, not just the build. It starts Postgres/MeritRank on a
fresh host. Caddy can issue the certificate before the assistant exists; 502 on
the bot site is expected until the container starts. If SSH was disconnected,
restore `APP`, `BOT` and `cd /opt/tentura` first. The stock configuration uses
`SERVER_NAME=https://APP` for both Caddy and the API; no override is needed.

```bash
set -eu
umask 077
cd /opt/tentura
slot=$(cat .deploy-active)
docker exec "$slot-api" sh -ec 'test "$AGENT_API_ENABLED" = true'
# If enabled, check semantic.state is healthy (not degraded).
docker exec "$slot-api" curl -fsS http://127.0.0.1:2080/health
curl -fsS "https://$APP/.well-known/oauth-authorization-server" >/dev/null
docker network inspect tentura_backend tentura_assistant_edge >/dev/null
bot() { docker compose -p tentura-assistant -f compose.assistant.yaml "$@"; }
```

### Once per host, not on updates

Create a dedicated database and non-admin login. No permissions on Tentura,
no password in history, SQL literals or process arguments. On the stock local
Postgres container restrict this role to its own DB over TCP **before** enabling
login (other DBs often grant CONNECT to PUBLIC). On managed/custom clusters
have the DBA apply equivalent rules instead. Save the original HBA first.

```bash
test ! -e /etc/tentura/assistant.env
pg() { docker exec -i postgres psql -X -v ON_ERROR_STOP=1 -U postgres -d postgres "$@"; }
pg <<'SQL'
CREATE ROLE tentura_assistant NOLOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION;
CREATE DATABASE tentura_assistant OWNER tentura_assistant;
REVOKE ALL ON DATABASE tentura_assistant FROM PUBLIC;
SQL
docker exec -i -u postgres postgres sh -eu <<'SH'
hba=$(psql -XAt -d postgres -c 'SHOW hba_file')
cp -p "$hba" "$hba.before-assistant"
umask 077
{
  echo 'host tentura_assistant tentura_assistant all scram-sha-256'
  echo 'host all tentura_assistant all reject'
  echo 'local all tentura_assistant reject'
  cat "$hba"
} > "$hba.new"
mv "$hba.new" "$hba"
SH
test "$(pg -Atc 'SELECT count(*) FROM pg_hba_file_rules WHERE error IS NOT NULL' </dev/null)" = 0
test "$(pg -Atc 'SELECT pg_reload_conf()' </dev/null)" = t
DBPASS=$(openssl rand -hex 32)
printf '%s\n%s\n' "$DBPASS" "$DBPASS" | pg -c "SET password_encryption = 'scram-sha-256'" -c '\password tentura_assistant'
read -rsp 'Telegram polling token: ' TOKEN; echo
read -rp 'Chat Completions base URL incl. /v1: ' BASE
read -rp 'Model supporting strict function calls: ' MODEL
read -rsp 'LLM API key: ' KEY; echo
[[ -n "$TOKEN" && -n "$MODEL" && -n "$KEY" && "$BASE" == https://* ]]
cat > /etc/tentura/assistant.env <<VARS
TELEGRAM_TOKEN='$TOKEN'
PUBLIC_ORIGIN=https://$BOT
TENTURA_ORIGIN=https://$APP
LLM_BASE_URL=$BASE
LLM_MODEL=$MODEL
LLM_API_KEY='$KEY'
STATE_KEY=$(openssl rand -base64 32)
DATABASE_URL=postgres://tentura_assistant:$DBPASS@postgres:5432/tentura_assistant?sslmode=disable
VARS
chmod 600 /etc/tentura/assistant.env
unset KEY DBPASS
pg -c 'ALTER ROLE tentura_assistant LOGIN' </dev/null
# Remove a previous webhook for THIS dedicated token only. No token in argv.
printf 'url = "https://api.telegram.org/bot%s/deleteWebhook"\n' "$TOKEN" | curl -fsS -K - -X POST | python3 -c 'import json,sys; assert json.load(sys.stdin)["ok"]'
unset TOKEN
```

Text and photos need no further provider. For **optional voice notes** put both
`CLOUDFLARE_ACCOUNT_ID` and `CLOUDFLARE_API_TOKEN` (Workers AI, account scoped)
in `/etc/tentura/assistant.env` before starting. The bot migrates its database
on startup.

**Error details in the log** are off by default. To turn them on, set
`LOG_ERROR_DETAILS=true` in `/etc/tentura/assistant.env` and run `bot up -d`
(see below); the same image is used, no rebuild. The causes can quote chat
content, so set it back to `false` after debugging. A plain `restart` does not
re-read the env file.

Back up `tentura_assistant` and separately escrow `STATE_KEY` and the private
env files. Do not regenerate the key on restart. Do not use `docker compose
config` without `-q`, dump container environments, or publish logs with secrets.

### Start, update, verify, roll back

```bash
cd /opt/tentura
bot() { docker compose -p tentura-assistant -f compose.assistant.yaml "$@"; }
bot config -q
bot pull assistant
bot up -d --no-deps assistant
bot ps
curl -fsS --retry 8 --retry-all-errors "https://$BOT/healthz"
curl -fsS "https://$BOT/oauth/client.json" | python3 -c 'import json,sys; c=json.load(sys.stdin); assert c["client_id"]==sys.argv[1]+"/oauth/client.json" and sys.argv[1]+"/oauth/callback" in c["redirect_uris"]' "https://$BOT"
docker image inspect "$(bot images -q assistant)" --format '{{index .RepoDigests 0}}'
```

Record the working digest. For a repeatable demo, set `ASSISTANT_IMAGE=` to
that full `ghcr.io/...@sha256:...` in `/opt/tentura/.env` and run `bot up -d`
again. To upgrade/roll back choose a compatible digest, then repeat pull/up and
the checks; `latest` is mutable. To stop: `bot stop assistant`. To remove the
separate site, also delete `ASSISTANT_HOST` from `.env` and redeploy Tentura;
the proxy still joins the existing bridge for same-host OAuth. A rollback to a
Tentura revision before this site was added will not serve the bot.

`/healthz` is liveness only. The server release must include
`tentura_request_cover`, `tentura_request_media_append` and the author flag
`media.canAppendPhotos` in `tentura_request_state`. From Telegram send `/start`, sign in to the correct
Tentura host, approve the grant and use the browser button to return to the
**same Telegram account**. Search for a visible Request with a photo,
then send two JPEGs for a Request you own and confirm the append. Check the
cover and existing photos survived and both new images appear once. Check
`/disconnect`. Repeat liveness, client metadata and login after the next slot
switch. Telegram 409 means another poller/webhook; for 502 check `bot ps` and
membership of both `assistant` and the active proxy in `tentura_assistant_edge`.
