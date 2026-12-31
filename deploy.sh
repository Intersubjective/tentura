#!/bin/bash
# Deployment script for VPS server
# Usage: ./deploy.sh <archive-path> <40-character lowercase commit SHA>
#
# Environment variables:
#   DEPLOY_DIR      - deployment directory (default: /opt/tentura)
#   COMPOSE_FILE    - primary compose file (default: compose.prod.yaml)
#   OVERRIDE_FILE   - override compose file; auto-detected if not set
#                     (non-secret per-host deltas only — secrets go in .env)
#   WEB_DIR         - web assets directory (default: ./web)
#   LANDING_DIR     - static landing directory (default: ./landing)
#   LANDING_ARCHIVE - explicit path to landing tarball (CI sets this; avoids
#                     picking a stale /tmp/landing-*.tar.gz from manual uploads)
#   STORAGE_CUTOVER_BUCKET_URL, STORAGE_CUTOVER_CDN_URL
#                   - unsigned URLs for the same private object (env or .env)
#   ENCODER_MANIFEST - manifest of the search model (env or .env; default:
#                      $DEPLOY_DIR/encoder-manifest.json)
#   ENCODER_SOURCE_URL - base URL of the files it lists (env or .env)
#                      Both are used only if Compose resolves
#                      SEMANTIC_SEARCH_ENABLED=true for the tentura service.
#   HASURA_APPLY_IMAGE - image with bash+curl+jq for metadata apply
#                        (default: badouralix/curl-jq:ubuntu)
#
# The database and MeritRank stay in the original project. Alternate app
# projects so the candidate can be checked before the public proxy is switched.
# Requires python3 (standard library only) for Docker JSON and CIDR validation.

set -euo pipefail

if [[ $# -ne 2 || ! "$2" =~ ^[0-9a-f]{40}$ ]]; then
  echo 'Error: usage: deploy.sh <web-archive> <40-character lowercase git commit SHA>' >&2
  exit 1
fi
ARCHIVE_PATH="$(realpath -m -- "$1")"
DEPLOY_SHA="$2"
SERVER_IMAGE="ghcr.io/intersubjective/tentura:sha-$DEPLOY_SHA"

# Best-effort /tmp cleanup — never fail deploy if another user's file is left behind.
cleanup_tmp_archive() {
  local path="$1"
  if [[ "$path" != /tmp/* ]]; then
    return 0
  fi
  if rm -f "$path" 2>/dev/null; then
    echo "Cleaned up archive from /tmp: $path"
  else
    echo "Warning: could not remove $path (non-fatal; check permissions)" >&2
  fi
}

# Bound storage use while keeping recent cached builds and the live build,
# even when the current archive carries an older directory timestamp.
# Run only after publishing entries so the bootstrap selects the new build.
prune_app_assets() {
  local assets_dir="$WEB_DIR/app-assets"
  local keep="${APP_ASSETS_KEEP:-20}"
  local current old
  [[ -d "$assets_dir" ]] || return 0
  current="$(grep -ho 'app-assets/[A-Za-z0-9._-]*' "$WEB_DIR/flutter_bootstrap.js" "$WEB_DIR/index.html" 2>/dev/null | sort -u | cut -d/ -f2 || true)"
  if [[ -z "$current" || "$current" == *$'\n'* || ! -d "$assets_dir/$current" ]]; then
    echo "Warning: cannot tell the live build from the bootstrap; skipping app-assets prune" >&2
    return 0
  fi
  old="$(ls -t "$assets_dir" | tail -n "+$((keep + 1))" | grep -vx "$current" || true)"
  [[ -n "$old" ]] || return 0
  echo "Pruning $(echo "$old" | wc -l) old web builds from $assets_dir (keeping $keep + live $current)"
  (cd "$assets_dir" && echo "$old" | xargs -r rm -rf --) \
    || echo "Warning: app-assets prune failed (non-fatal)" >&2
}

read_hasura_admin_secret() {
  local line
  line="$(grep -E '^HASURA_GRAPHQL_ADMIN_SECRET=' .env 2>/dev/null | head -1 || true)"
  if [[ -z "$line" ]]; then
    echo "Error: HASURA_GRAPHQL_ADMIN_SECRET not found in .env" >&2
    exit 1
  fi
  HASURA_GRAPHQL_ADMIN_SECRET="${line#HASURA_GRAPHQL_ADMIN_SECRET=}"
  HASURA_GRAPHQL_ADMIN_SECRET="${HASURA_GRAPHQL_ADMIN_SECRET#\"}"
  HASURA_GRAPHQL_ADMIN_SECRET="${HASURA_GRAPHQL_ADMIN_SECRET%\"}"
  HASURA_GRAPHQL_ADMIN_SECRET="${HASURA_GRAPHQL_ADMIN_SECRET#\'}"
  HASURA_GRAPHQL_ADMIN_SECRET="${HASURA_GRAPHQL_ADMIN_SECRET%\'}"
}

# A setting of this script, from the environment or else from .env.
read_setting() {
  local setting="$1" value
  if [[ -v "$setting" ]]; then
    value="${!setting}"
  else
    # Read just this setting; do not execute the host's Compose .env file.
    value="$(grep -m1 "^$setting=" .env 2>/dev/null || true)"
    value="${value#*=}"
    case "$value" in
      \"*\"|\'*\') value="${value:1:-1}" ;;
    esac
  fi
  printf '%s\n' "$value"
}

probe_storage_cutover() {
  local endpoint="$1" setting="STORAGE_CUTOVER_${1^^}_URL" url code expected='403'
  url="$(read_setting "$setting")"
  local warning="Warning: withholding privacy.html: storage cutover not verified ($endpoint check)"
  if [[ -z "$url" ]]; then
    echo "$warning: $setting is unset" >&2
    return 1
  fi
  if ! python3 - "$url" <<'PYURL'
import sys
from urllib.parse import parse_qsl, urlsplit

try:
    url = urlsplit(sys.argv[1])
    keys = {key.lower() for key, _ in parse_qsl(url.query, keep_blank_values=True)}
    valid = (url.scheme in ('http', 'https') and url.hostname and url.username is None
             and not keys.intersection({'x-amz-credential', 'x-amz-signature'}))
except ValueError:
    valid = False
sys.exit(not valid)
PYURL
  then
    echo "$warning: $setting must be an unsigned HTTP(S) URL without credentials" >&2
    return 1
  fi
  # Ignore curlrc and do not follow redirects: only the configured URL's
  # own response can verify the cutover. Discard any object bytes.
  if ! code="$(curl --disable --globoff --disallow-username-in-url --proto '=http,https' \
    --silent --connect-timeout 4 --max-time 10 --output /dev/null --write-out '%{http_code}' "$url")"; then
    echo "$warning: anonymous GET could not be completed" >&2
    return 1
  fi
  if [[ "$code" == 403 || ( "$endpoint" == cdn && "$code" == 404 ) ]]; then
    return 0
  fi
  [[ "$endpoint" != cdn ]] || expected='403 or 404'
  echo "$warning: anonymous URL did not return $expected (HTTP $code)" >&2
  return 1
}

apply_hasura_metadata() {
  local metadata_file="$PWD/hasura/metadata.json"
  local apply_script="$PWD/scripts/hasura_apply_metadata.sh"
  local attempt output exit_code

  mkdir -p hasura scripts

  if [[ ! -f "$metadata_file" ]]; then
    echo "Error: Hasura metadata file not found: $metadata_file" >&2
    echo "CI should scp hasura/metadata.json before deploy, or copy it during bootstrap." >&2
    exit 1
  fi
  if [[ ! -f "$apply_script" ]]; then
    echo "Error: Hasura apply script not found: $apply_script" >&2
    exit 1
  fi

  read_hasura_admin_secret

  # Right after `docker compose up` recreates the backend network from
  # scratch, Hasura's own outbound DNS resolution of sibling container names
  # (needed to validate the `tentura` remote schema as part of applying this
  # metadata) can lag Docker's embedded DNS server by more than the old 3x5s
  # budget — seen failing 3/3 in CI with a `getAddrInfo`/"Temporary failure in
  # name resolution" transport error even though every container's own
  # healthcheck had already reported healthy. Give it more time to settle.
  local max_attempts=8
  local retry_delay=8
  echo "Applying Hasura metadata via network ${CANDIDATE}_backend..."
  for attempt in $(seq 1 "$max_attempts"); do
    set +e
    output="$(docker run --rm \
      --network "${CANDIDATE}_backend" \
      -v "$metadata_file:/data/metadata.json:ro" \
      -v "$apply_script:/apply.sh:ro" \
      -e "HASURA_URL=http://${CANDIDATE}-hasura:8080" \
      -e "HASURA_GRAPHQL_ADMIN_SECRET=${HASURA_GRAPHQL_ADMIN_SECRET}" \
      -e "METADATA_FILE=/data/metadata.json" \
      "$CHECK_IMAGE" \
      bash /apply.sh 2>&1)"
    exit_code=$?
    set -e

    if [[ "$exit_code" -eq 0 ]]; then
      echo "$output"
      echo "Hasura metadata apply succeeded."
      return 0
    fi

    echo "$output" >&2

    if echo "$output" | grep -qiE 'is_consistent|metadata API reported failure|metadata is inconsistent'; then
      echo "Error: Hasura metadata apply failed with a consistency/API error (not retrying)." >&2
      exit 1
    fi

    if [[ "$attempt" -lt "$max_attempts" ]]; then
      echo "Hasura metadata apply attempt $attempt/$max_attempts failed (transport); retrying in ${retry_delay}s..." >&2
      sleep "$retry_delay"
    fi
  done

  echo "Error: Hasura metadata apply failed after $max_attempts attempts." >&2
  exit 1
}

# Configuration
DEPLOY_DIR="$(realpath -m -- "${DEPLOY_DIR:-/opt/tentura}")"
COMPOSE_FILE="${COMPOSE_FILE:-compose.prod.yaml}"
OVERRIDE_FILE="${OVERRIDE_FILE:-compose.override.yaml}"
WEB_DIR="${WEB_DIR:-./web}"
LANDING_DIR="${LANDING_DIR:-./landing}"

# Change to deployment directory
cd "$DEPLOY_DIR" || {
  echo "Error: Cannot access deployment directory $DEPLOY_DIR" >&2
  exit 1
}

# Serialize concurrent deploys (CI + manual).
exec 9>"$DEPLOY_DIR/.deploy.lock"
if ! flock -w 1800 9; then
  echo "Error: timed out waiting for deploy lock ($DEPLOY_DIR/.deploy.lock)" >&2
  exit 1
fi

publish_web() {
  # Keep the bind-mounted web directory in place. Root synchronization must
  # not remove app-assets; retention runs separately after entry publication.
  # Landing fonts are installed before stale root assets disappear. Entry
  # files become visible only after all payloads are ready.
  mkdir -p "$WEB_DIR/app-assets"
  for version_dir in "$WEB_STAGE"/app-assets/*; do
    [[ -d "$version_dir" ]] || continue
    version_target="$WEB_DIR/app-assets/${version_dir##*/}"
    if [[ -d "$version_target" ]]; then
      cp -a --remove-destination "$version_dir/." "$version_target/"
    else
      mv "$version_dir" "$version_target"
    fi
  done
  WEB_ENTRY_FILES=(flutter_bootstrap.js tentura-app-cache-sw.js firebase-messaging-sw.js
    google_maps_config.js manifest.json wasm-preload-manifest.json version.json index.html)
  WEB_EXCLUDES=(-path "$WEB_DIR/app-assets")
  STAGE_EXCLUDES=(-name app-assets)
  for entry in "${WEB_ENTRY_FILES[@]}"; do
    WEB_EXCLUDES+=(-o -path "$WEB_DIR/$entry")
    STAGE_EXCLUDES+=(-o -name "$entry")
  done
  # Finish discovery before deleting directories, so find never traverses a
  # directory while we remove it. Excluded version trees are not traversed.
  mapfile -d '' -t WEB_ROOT_PATHS < <(
    find "$WEB_DIR" -mindepth 1 \( "${WEB_EXCLUDES[@]}" \) -prune -o -print0
  )
  for root_path in "${WEB_ROOT_PATHS[@]}"; do
    relative_path="${root_path#"$WEB_DIR/"}"
    if [[ ! -e "$WEB_STAGE/$relative_path" && ! -L "$WEB_STAGE/$relative_path" ]]; then
      rm -rf -- "$root_path"
    fi
  done
  while IFS= read -r -d '' staged_path; do
    cp -a --remove-destination "$staged_path" "$WEB_DIR/"
  done < <(find "$WEB_STAGE" -mindepth 1 -maxdepth 1 \( "${STAGE_EXCLUDES[@]}" \) -prune -o -print0)
  for entry in "${WEB_ENTRY_FILES[@]}"; do
    if [[ -f "$WEB_STAGE/$entry" ]]; then
      mv -f "$WEB_STAGE/$entry" "$WEB_DIR/$entry"
    else
      rm -f "$WEB_DIR/$entry"
    fi
  done
  echo 'Web archive published successfully'

}

# Keep the persistent services where they are, including on the first deploy
# from the original single Compose project. Override DEPLOY_INFRA_PROJECT
# on hosts that bootstrapped Compose under a different project name.
INFRA_PROJECT="${DEPLOY_INFRA_PROJECT:-tentura}"
CHECK_IMAGE="${HASURA_APPLY_IMAGE:-badouralix/curl-jq:ubuntu}"
SLOTS="$DEPLOY_DIR/.deploy-slots"
ACTIVE_FILE="$DEPLOY_DIR/.deploy-active"
TX="$DEPLOY_DIR/.deploy-pending"
COMPOSE_ARGS=(-f "$COMPOSE_FILE")
if [[ -f "$OVERRIDE_FILE" ]]; then
  COMPOSE_ARGS+=(-f "$OVERRIDE_FILE")
fi
WEB_DIR="$(realpath -m -- "$WEB_DIR")"
LANDING_DIR="$(realpath -m -- "$LANDING_DIR")"
export DEPLOY_WEB_ROOT="$WEB_DIR" DEPLOY_LANDING_ROOT="$LANDING_DIR"

compose_project() {
  local project="$1"
  shift
  local args=("${COMPOSE_ARGS[@]}")
  if [[ "$project" != "$INFRA_PROJECT" ]]; then
    args+=(-f "$SLOTS/$project.yaml")
  fi
  docker compose -p "$project" "${args[@]}" "$@"
}

active_project() {
  if [[ -f "$ACTIVE_FILE" ]]; then cat "$ACTIVE_FILE"; else printf '%s\n' "$INFRA_PROJECT"; fi
}

# Use hard links for the snapshot: publication replaces files rather than
# writing through existing inodes. Keep the directory itself for bind mounts.
restore_tree() {
  local snapshot="$1" target="$2"
  mkdir -p "$target" &&
    find "$target" -mindepth 1 -maxdepth 1 -exec rm -rf -- {} + &&
    cp -al "$snapshot/." "$target/"
}

recover_deploy() {
  [[ -d "$TX" ]] || return 0
  if [[ ! -f "$TX/candidate" ]]; then
    rm -rf -- "$TX"
    return
  fi
  local candidate previous proxy
  read -r candidate previous < "$TX/candidate" || return
  if [[ "$(active_project)" == "$candidate" ]]; then
    # The switch was committed. Finish retirement rather than roll it back.
    compose_project "$previous" rm --stop --force proxy hasura tentura || return
    if [[ -f "$TX/deploy.log" ]]; then
      mv -f "$TX/deploy.log" "$DEPLOY_DIR/deploy.log" || return
    fi
  else
    if [[ -f "$TX/started" ]]; then
      if [[ -n "$(docker inspect --format '{{.Name}}' "$candidate-preview" 2>/dev/null)" ]]; then
        docker rm -f "$candidate-preview" >/dev/null || return
      fi
      compose_project "$candidate" down || return
    fi
    if [[ -f "$TX/switch" ]]; then
      restore_tree "$TX/web-before" "$WEB_DIR" || return
      restore_tree "$TX/landing-before" "$LANDING_DIR" || return
      proxy="$(compose_project "$previous" ps -a -q proxy)" || return
      if [[ -n "$proxy" ]]; then
        compose_project "$previous" start proxy || return
      fi
    fi
  fi
  # Removing the marker first makes an interrupted cleanup safe to retry.
  rm -f -- "$TX/candidate" && rm -rf -- "$TX"
}

finish_deploy() {
  local status=$?
  if ! recover_deploy; then
    echo 'Error: could not finish deploy recovery; rerun deploy to retry recovery' >&2
    exit 1
  fi
  exit "$status"
}

if [[ ! -f "$ARCHIVE_PATH" ]]; then
  echo "Error: Archive not found: $ARCHIVE_PATH" >&2
  exit 1
fi
recover_deploy
PREVIOUS="$(active_project)"
case "$PREVIOUS" in
  "$INFRA_PROJECT"|"$INFRA_PROJECT-green") CANDIDATE="$INFRA_PROJECT-blue" ;;
  "$INFRA_PROJECT-blue") CANDIDATE="$INFRA_PROJECT-green" ;;
  *) echo "Error: unrecognized active deployment project: $PREVIOUS" >&2; exit 1 ;;
esac
mkdir -p "$SLOTS" "$TX"
printf '%s %s\n' "$CANDIDATE" "$PREVIOUS" > "$TX/candidate.tmp"
mv "$TX/candidate.tmp" "$TX/candidate"
trap finish_deploy EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

WEB_STAGE="$TX/web-stage"
LANDING_STAGE="$TX/landing-stage"
mkdir -p "$WEB_STAGE" "$LANDING_STAGE"
ARCHIVE_HASH="$(sha256sum < "$ARCHIVE_PATH")"
ARCHIVE_HASH="${ARCHIVE_HASH%% *}"
tar -xzf "$ARCHIVE_PATH" -C "$WEB_STAGE"
if [[ ! -d "$WEB_STAGE/app-assets" || ! -f "$WEB_STAGE/index.html" || ! -f "$WEB_STAGE/flutter_bootstrap.js" ]]; then
  echo 'Error: web archive is missing versioned assets or entry files' >&2
  exit 1
fi
if [[ -z "${LANDING_ARCHIVE:-}" ]]; then
  LANDING_ARCHIVE="$(ls /tmp/landing-dev.tar.gz /tmp/landing-*.tar.gz 2>/dev/null | head -1 || true)"
fi
if [[ -n "$LANDING_ARCHIVE" && -f "$LANDING_ARCHIVE" ]]; then
  tar -xzf "$LANDING_ARCHIVE" -C "$LANDING_STAGE"
fi

FRONTEND_NETWORK="${CANDIDATE}_frontend"
MODEL_DIGEST=

# The final overlay wins over local tags and container names. The database
# network adds only DB access; the app uses slot-specific names for its peers.
# Only the slot proxy joins the persistent assistant bridge. Never start a
# second Telegram poller when switching slots. See docs/assistant-deploy.md.
assistant_peer= assistant_bridge=
# Same-host OAuth uses the same bridge but has no ASSISTANT_HOST.
if [[ -n "$(read_setting ASSISTANT_HOST)" ]] ||
   docker network inspect "${INFRA_PROJECT}_assistant_edge" >/dev/null 2>&1; then
  assistant_peer='      assistant_edge: {}'
  assistant_bridge="  assistant_edge:
    name: ${INFRA_PROJECT}_assistant_edge
    external: true"
fi

write_slot() {
  local api_environment=
  if [[ -n "${2:-}" ]]; then
    api_environment=$'    environment:\n'"      TRUSTED_PROXY_CIDRS: $2"
    if [[ -n "$MODEL_DIGEST" ]]; then
      api_environment+="
      SEMANTIC_SEARCH_ENABLED: 'true'
      TENTURA_ENCODER_DIR: /models/encoder
    volumes:
      - type: bind
        source: $DEPLOY_DIR/models/$MODEL_DIGEST
        target: /models/encoder
        read_only: true
        bind:
          create_host_path: false"
    fi
  fi
  cat > "$SLOTS/$CANDIDATE.yaml.tmp" <<EOF
services:
  proxy:
    container_name: $CANDIDATE-proxy
    environment:
      TENTURA_UPSTREAM: $CANDIDATE-api-frontend:2080
      HASURA_UPSTREAM: $CANDIDATE-hasura:8080
      APP_ROOT: /srv/web
      LANDING_ROOT: /srv/landing
    networks:
      database: {}
$assistant_peer
    healthcheck:
      test: [CMD, wget, -q, --spider, 'http://127.0.0.1:8082/']
      interval: 2s
      timeout: 2s
      retries: 5
    volumes:
      - \${DEPLOY_WEB_ROOT}:/srv/web:ro
      - \${DEPLOY_LANDING_ROOT}:/srv/landing:ro
  tentura:
    container_name: $CANDIDATE-api
    image: $1
$api_environment
    networks:
      frontend:
        aliases: [$CANDIDATE-api-frontend]
      database: {}
  hasura:
    container_name: $CANDIDATE-hasura
    environment:
      TENTURA_GRAPHQL_URL: http://$CANDIDATE-api:2080/api/v2/graphql
    networks:
      database: {}
networks:
$assistant_bridge
  backend:
    name: ${CANDIDATE}_backend
  frontend:
    name: $FRONTEND_NETWORK
  database:
    name: ${CANDIDATE}_data
    external: true
volumes:
  caddy_data:
    name: ${INFRA_PROJECT}_caddy_data
  caddy_config:
    name: ${INFRA_PROJECT}_caddy_config
EOF
  mv -f "$SLOTS/$CANDIDATE.yaml.tmp" "$SLOTS/$CANDIDATE.yaml"
}

# A variable of the API as Compose sees it, with .env and any overrides.
api_variable() {
  compose_project "$CANDIDATE" config --format json | python3 -c '
import json, sys
api = json.load(sys.stdin)["services"]["tentura"]
print((api.get("environment", {}).get(sys.argv[1]) or "").strip())
' "$1"
}

# read_model <manifest>: print "<size> <path>" of every file it lists.
# read_model <manifest> <directory>: check the files in the directory instead.
read_model() {
  python3 - "$@" <<'PY'
import hashlib, json, os, re, sys

def fail(message):
    sys.exit(f'Error: search model: {message}')

try:
    with open(sys.argv[1], 'rb') as file:
        files = [(entry['path'], entry['size'], entry['sha256']) for entry in json.load(file)['files']]
    valid = files and len({path for path, _, _ in files}) == len(files) and all(
        # Relative, without . or .. segments, and usable in a URL as it is.
        re.fullmatch(r'(?!\.)[\w.-]+(/(?!\.)[\w.-]+)*', path, re.ASCII)
        and type(size) is int and size > 0 and re.fullmatch('[0-9a-f]{64}', digest)
        for path, size, digest in files)
except (ValueError, KeyError, TypeError):
    valid = False
if not valid:
    fail('ENCODER_MANIFEST is not a valid manifest')
for path, size, digest in files:
    if len(sys.argv) == 2:
        print(size, path)
        continue
    try:
        with open(os.path.join(sys.argv[2], path), 'rb') as file:
            actual_size = os.fstat(file.fileno()).st_size
            if actual_size != size:
                fail(f'{path} has {actual_size} bytes instead of {size}')
            actual = hashlib.sha256()
            while chunk := file.read(1 << 20):
                actual.update(chunk)
    except OSError as error:
        fail(f'cannot read {path}: {error.strerror}')
    if actual.hexdigest() != digest:
        fail(f'{path} has another SHA-256 than the manifest')
PY
}

# Put the bundle of the pinned manifest in models/<manifest digest>, unless an
# intact copy is there, and set MODEL_DIGEST. The files are fetched and checked
# below $TX, which recovery removes, and published by a rename.
stage_model() {
  local manifest source_url files digest size path stage="$TX/model"
  manifest="$(read_setting ENCODER_MANIFEST)"
  manifest="${manifest:-$DEPLOY_DIR/encoder-manifest.json}"
  # Work on a copy: CI may replace the manifest during a deploy.
  if ! cp -- "$manifest" "$TX/encoder-manifest.json"; then
    echo "Error: search model: cannot read the manifest $manifest (ENCODER_MANIFEST)" >&2
    return 1
  fi
  manifest="$TX/encoder-manifest.json"
  files="$(read_model "$manifest")" || return
  digest="$(sha256sum < "$manifest")"
  digest="${digest%% *}"
  if [[ ! -d "models/$digest" ]] || ! read_model "$manifest" "models/$digest"; then
    source_url="$(read_setting ENCODER_SOURCE_URL)"
    if [[ -z "$source_url" ]]; then
      echo 'Error: search model: ENCODER_SOURCE_URL is unset and there is no intact copy' >&2
      return 1
    fi
    echo "Fetching search model $digest..."
    while read -r size path; do
      mkdir -p "$(dirname "$stage/$path")" || return
      if ! curl --disable --globoff --proto '=http,https' --location --fail --silent --show-error \
        --connect-timeout 10 --speed-limit 1024 --speed-time 60 --retry 3 \
        --max-filesize "$size" --output "$stage/$path" "${source_url%/}/$path"; then
        echo "Error: search model: could not fetch $path from ENCODER_SOURCE_URL" >&2
        return 1
      fi
    done <<< "$files"
    read_model "$manifest" "$stage" || return
    # The server reads the bundle as UID 33, whatever the umask here.
    chmod -R u=rwX,go=rX "$stage" && mkdir -p models || return
    if [[ -d "models/$digest" ]]; then
      mv -T "models/$digest" "$TX/damaged-model" || return
    fi
    mv -T "$stage" "models/$digest" || return
  fi
  MODEL_DIGEST="$digest"
}

# Keep the bundles of the new release and of the one it replaced, which is the
# one to roll back to. Their slot overlays name them.
prune_models() {
  local directory
  for directory in models/*/; do
    directory="${directory%/}"
    grep -Fqs "$DEPLOY_DIR/$directory" "$SLOTS/$CANDIDATE.yaml" "$SLOTS/$PREVIOUS.yaml" ||
      rm -rf -- "$directory" ||
      echo "Warning: could not remove the unused search model $directory (non-fatal)" >&2
  done
}

write_slot "$SERVER_IMAGE"
semantic_search="$(api_variable SEMANTIC_SEARCH_ENABLED)"
if [[ "$semantic_search" == true ]]; then
  stage_model
fi
compose_project "$CANDIDATE" pull proxy hasura tentura
docker pull "$CHECK_IMAGE"
REPO_DIGEST="$(docker image inspect --format '{{index .RepoDigests 0}}' "$SERVER_IMAGE")"
if [[ ! "$REPO_DIGEST" =~ ^ghcr\.io/intersubjective/tentura@(sha256:[0-9a-f]{64})$ ]]; then
  echo 'Error: could not resolve the pulled server image digest' >&2
  exit 1
fi
SERVER_DIGEST="${BASH_REMATCH[1]}"

# Bootstrap only if needed. Do not recreate Postgres or MeritRank during an
# app deploy. Candidate Hasura and Tentura use the same persistent database.
compose_project "$INFRA_PROJECT" up -d --wait --wait-timeout 300 --no-recreate postgres
# Do not join the original backend: Compose would advertise the candidate's
# `tentura` and `hasura` aliases to the still-serving legacy proxy. Give each
# slot its own DB bridge and attach only the shared infrastructure services.
DATA_NETWORK="${CANDIDATE}_data"
if ! docker network inspect "$DATA_NETWORK" >/dev/null 2>&1; then
  docker network create --internal "$DATA_NETWORK" >/dev/null
fi
attach_infra() {
  local service="$1" cid peers
  cid="$(compose_project "$INFRA_PROJECT" ps -q "$service")"
  if [[ -z "$cid" ]]; then
    if [[ "$service" == postgres ]]; then
      echo 'Error: could not locate the running Postgres container' >&2
      return 1
    fi
    return 0
  fi
  peers="$(docker network inspect --format '{{range $id, $_ := .Containers}}{{println $id}}{{end}}' "$DATA_NETWORK")"
  if ! grep -Fq "$cid" <<< "$peers"; then
    docker network connect --alias "$service" "$DATA_NETWORK" "$cid"
  fi
}
attach_infra postgres
# pgAdmin is an optional host override. Compose ps fails on an unknown service.
infra_services="$(compose_project "$INFRA_PROJECT" config --services)"
if grep -Fxq pgadmin <<< "$infra_services"; then
  attach_infra pgadmin
fi
touch "$TX/started"

# Let Compose provision the slot bridges with its configured IPAM, without
# starting the API or binding the public ports. The preview uses the same
# frontend-only upstream alias and can serve the later browser smoke check.
PREVIEW="$CANDIDATE-preview"
compose_project "$CANDIDATE" run --detach --no-deps --name "$PREVIEW" \
  -e SERVER_NAME=http://:8081 -e TENTURA_CADDY_TLS=tentura_preview -e 'ASSISTANT_HOST=(assistant_disabled)' \
  -v "$WEB_STAGE:/srv/web:ro" -v "$LANDING_STAGE:/srv/landing:ro" proxy >/dev/null
if ! ipam="$(docker network inspect --format '{{json .IPAM.Config}}' "$FRONTEND_NETWORK")" ||
   ! frontend_cidr="$(python3 -c '
import ipaddress, json, sys
for entry in json.load(sys.stdin) or []:
    if entry.get("Subnet"):
        network = ipaddress.ip_network(entry["Subnet"])
        if network.version == 4:
            print(network)
            break
else:
    sys.exit(1)
' <<< "$ipam")"; then
  echo "Error: could not determine the IPv4 subnet of $FRONTEND_NETWORK" >&2
  exit 1
fi

# Save the computed value in the slot overlay so restarts use the same trust
# configuration.
proxy_cidrs="$(api_variable TRUSTED_PROXY_CIDRS | python3 -c '
import json, sys
print(json.dumps(",".join(filter(None, (sys.argv[1], sys.stdin.read().strip())))))
' "$frontend_cidr")"
write_slot "$REPO_DIGEST" "$proxy_cidrs"
if ! compose_project "$CANDIDATE" up -d --wait --wait-timeout 300 --no-deps tentura hasura; then
  echo 'Error: candidate startup failed (check server /health and Hasura readiness)' >&2
  exit 1
fi

# Check the private Caddy peer before touching the public deployment. The
# public proxy uses the same frontend bridge and frontend-only API alias.
if ! peer="$(docker inspect --format "{{with index .NetworkSettings.Networks \"$FRONTEND_NETWORK\"}}{{.IPAddress}}{{end}}" "$PREVIEW")" ||
   ! python3 - "$peer" "$proxy_cidrs" <<'PY'
import ipaddress, json, sys

def network(entry):
    cidr = ipaddress.ip_network(entry.strip(), strict=False)
    if cidr.version == 6 and cidr.prefixlen >= 96 and cidr.network_address.ipv4_mapped:
        return ipaddress.IPv4Network((cidr.network_address.ipv4_mapped, cidr.prefixlen - 96))
    return cidr

try:
    peer = ipaddress.IPv4Address(sys.argv[1])
    networks = [network(entry) for entry in json.loads(sys.argv[2]).split(",")]
except ValueError:
    sys.exit(1)
sys.exit(not any(peer in cidr for cidr in networks))
PY
then
  echo "Error: candidate Caddy peer on $FRONTEND_NETWORK is not trusted by TRUSTED_PROXY_CIDRS" >&2
  exit 1
fi

# Check the candidate directly, not the healthy server already behind the
# public proxy. The temporary smoke proxy publishes no host ports.
http_check() {
  docker run --rm --network "${CANDIDATE}_backend" "$CHECK_IMAGE" curl \
    --silent --show-error --max-time 10 --retry 5 --retry-connrefused --retry-delay 1 \
    --output "$2" --write-out '%{http_code}' "$1"
}
if ! code="$(http_check "http://$CANDIDATE-api:2080/health" /dev/null)" || [[ "$code" != 200 ]]; then
  echo 'Error: candidate server /health check failed' >&2
  exit 1
fi
apply_hasura_metadata

# The archive's bootstrap query parameter is the build ID served to browsers.
bootstrap_refs() {
  grep -oE 'flutter_bootstrap\.js\?v=[A-Za-z0-9._-]+'
}
BOOTSTRAP_REF="$(bootstrap_refs < "$WEB_STAGE/index.html" | sed -n '1p')" || true
if ! response="$(http_check "http://$PREVIEW:8081/index.html" -)" ||
   [[ "${response: -3}" != 200 || -z "$BOOTSTRAP_REF" ]] ||
   ! grep -Fxq "$BOOTSTRAP_REF" < <(bootstrap_refs <<< "${response:0:-3}"); then
  echo 'Error: browser smoke check failed (expected HTTP 200 and the new build version)' >&2
  exit 1
fi

# Route smoke through the same private proxy: the Tentura-owned /api/v2/* routes
# must reach the API, not the Hasura /api/* catch-all (a Caddy upgrade once
# reordered the routes and sent every v2 request to Hasura, which answers 404).
# An unauthenticated {__typename} query is answered by the Tentura GraphQL
# endpoint only.
http_post_check() {
  docker run --rm --network "${CANDIDATE}_backend" "$CHECK_IMAGE" curl \
    --silent --show-error --max-time 10 --retry 5 --retry-connrefused --retry-delay 1 \
    --request POST --header 'content-type: application/json' --data "$2" \
    --output - --write-out '%{http_code}' "$1"
}
if ! response="$(http_post_check "http://$PREVIEW:8081/api/v2/graphql" '{"query":"{__typename}"}')" ||
   [[ "${response: -3}" != 200 ]] ||
   ! grep -Fq '"__typename":"Query"' <<< "${response:0:-3}"; then
  echo 'Error: API route smoke check failed (POST /api/v2/graphql must reach Tentura, not Hasura)' >&2
  exit 1
fi
docker rm -f "$PREVIEW" >/dev/null

# Only gate the staged policy. The existing landing copy remains untouched
# if either probe fails, and the rest of the archive can still go live.
if [[ -e "$LANDING_STAGE/privacy.html" || -L "$LANDING_STAGE/privacy.html" ]]; then
  privacy_verified=true
  probe_storage_cutover bucket || privacy_verified=false
  probe_storage_cutover cdn || privacy_verified=false
  if [[ "$privacy_verified" == false ]]; then
    rm -f -- "$LANDING_STAGE/privacy.html"
  fi
fi

# Prepare recovery and the audit record before making any public changes.
mkdir -p "$WEB_DIR" "$LANDING_DIR" "$TX/web-before" "$TX/landing-before"
cp -al "$WEB_DIR/." "$TX/web-before/"
cp -al "$LANDING_DIR/." "$TX/landing-before/"
if [[ -f deploy.log ]]; then cp deploy.log "$TX/deploy.log"; fi
printf 'commit=%s image=%s web_sha256=%s%s\n' "$DEPLOY_SHA" "$SERVER_DIGEST" "$ARCHIVE_HASH" \
  "${MODEL_DIGEST:+ model_sha256=$MODEL_DIGEST}" >> "$TX/deploy.log"
touch "$TX/switch"
if [[ -n "$(compose_project "$PREVIOUS" ps -a -q proxy)" ]]; then
  compose_project "$PREVIOUS" stop proxy
fi
cp -a --remove-destination "$LANDING_STAGE/." "$LANDING_DIR/"
if [[ -z "$(find "$LANDING_DIR" -mindepth 1 -maxdepth 1 -print -quit)" ]]; then
  cat > "$LANDING_DIR/index.html" <<'EOF'
<!DOCTYPE html>
<html lang="en"><head><meta charset="UTF-8"><title>Tentura</title></head>
<body><p>Landing is being deployed. Please try again shortly.</p></body></html>
EOF
fi
publish_web
compose_project "$CANDIDATE" up -d --wait --wait-timeout 300 --no-deps proxy

# Atomically select the serving slot. Recovery now finishes retirement, even
# if the deploy is interrupted before removing the old app containers.
printf '%s\n' "$CANDIDATE" > "$TX/active"
mv -f "$TX/active" "$ACTIVE_FILE"
recover_deploy
prune_app_assets
if [[ -n "$MODEL_DIGEST" ]]; then prune_models; fi
cleanup_tmp_archive "$ARCHIVE_PATH"
if [[ -n "$LANDING_ARCHIVE" && -f "$LANDING_ARCHIVE" ]]; then
  cleanup_tmp_archive "$LANDING_ARCHIVE"
fi
docker image prune -f >/dev/null || echo 'Warning: docker image prune failed (non-fatal)' >&2
echo 'Deployment complete. Container status:'
compose_project "$CANDIDATE" ps
