#!/usr/bin/env bash
# Exercise the real deploy entry point with synthetic Docker and HTTP peers.
# A kernel-event observer checks the live publication order without sleeps.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CASE="${1:-dev}"
MODE="${2:-all}"
SHA=0123456789abcdef0123456789abcdef01234567
# An artifact produced by the client build tests can replace the canned payload.
# The expected version is supplied independently, from that test's pubspec.
ARTIFACT_DIR="${3:-}"
[[ -z "$ARTIFACT_DIR" || -n "${4:-}" ]] || { echo 'Artifact input needs its expected version' >&2; exit 2; }
[[ "$CASE" == dev || "$CASE" == prod ]] || { echo 'Expected dev or prod' >&2; exit 2; }
[[ "$MODE" == all || "$MODE" == order-only || "$MODE" == metadata-failure ]] || {
  echo 'Expected all, order-only, or metadata-failure' >&2
  exit 2
}
WORK="$(mktemp -d "${TMPDIR:-/tmp}/tentura-web-publication.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
DEPLOY="$WORK/$CASE deployment"
WEB="$DEPLOY/web"
PAYLOAD="$WORK/payload"
mkdir -p "$WORK/bin" "$WEB/assets/packages" "$WEB/canvaskit" \
  "$DEPLOY/hasura" "$DEPLOY/scripts" "$DEPLOY/landing" "$PAYLOAD"

cat > "$WORK/bin/docker" <<'DOCKER'
#!/usr/bin/env bash
set -euo pipefail

expect_candidate_web_entries() {
  local index root entry complete
  # Check the candidate bytes, without requiring the public bind mount to
  # switch before the candidate has passed its startup and metadata checks.
  while IFS= read -r -d '' index; do
    root="${index%/*}"
    complete=1
    for entry in index.html flutter_bootstrap.js tentura-app-cache-sw.js version.json manifest.json; do
      if ! cmp -s "$root/$entry" "$EXPECTED_WEB/$entry"; then
        complete=0
        break
      fi
    done
    if [[ "$complete" -eq 1 ]]; then return 0; fi
  done < <(find "$DEPLOY_DIR" "$TMPDIR" -type f -name index.html -print0)
  echo "FAIL: candidate web entry files were unavailable at $1" >&2
  return 1
}

case "$1" in
  inspect)
    case " $* " in
      *'.IPAddress'*) echo '172.23.0.5' ;;
      *) echo 'fixture_backend' ;;
    esac ;;
  network)
    if [[ "$2" == inspect && "${@: -1}" == *_frontend ]]; then
      echo '[{"Subnet":"172.23.0.0/16"}]'
    fi ;;
  compose)
    case " $* " in
      *' config --format json '*) echo '{"services":{"tentura":{"environment":{}}}}' ;;
      *' ps -q hasura '*) echo 'fixture-hasura' ;;
      *' ps -q postgres '*) echo 'fixture-postgres' ;;
      *' exec '*|*' run '*)
        while [[ $# -gt 0 && "$1" != curl ]]; do shift; done
        if [[ $# -gt 0 ]]; then exec "$@"; fi ;;
      *' up '*)
        [[ " $* " == *' --wait '* ]]
        expect_candidate_web_entries 'Compose startup'
        touch "$DEPLOY_EVENTS/compose-ready" ;;
    esac ;;
  image)
    if [[ "$2" == inspect ]]; then
      printf 'ghcr.io/intersubjective/tentura@sha256:%s\n' "$(printf 'a%.0s' {1..64})"
    fi ;;
  run|exec)
    for arg in "$@"; do
      if [[ "$arg" == curl ]]; then
        while [[ "$1" != curl ]]; do shift; done
        exec "$@"
      fi
    done
    if [[ ! -f "$DEPLOY_EVENTS/compose-ready" ]] ||
       ! expect_candidate_web_entries 'Hasura metadata apply'; then
      echo 'metadata API reported failure: deployment readiness order' >&2
      exit 1
    fi
    if [[ "$TEST_MODE" == metadata-failure ]]; then
      echo 'metadata API reported failure: fixture rejection' >&2
      exit 1
    fi
    touch "$DEPLOY_EVENTS/metadata-applied" ;;
esac
DOCKER
# Deploy hosts do not provide rsync. Fail even on a developer machine where
# a system installation would otherwise hide that dependency.
cat > "$WORK/bin/rsync" <<'RSYNC'
#!/bin/sh
echo 'rsync is unavailable on the deploy host' >&2
exit 127
RSYNC
printf '#!/bin/bash\nexec python3 -B %q "$@"\n' "$ROOT/scripts/test_support/deploy_http_stub.py" > "$WORK/bin/curl"
chmod +x "$WORK/bin/docker" "$WORK/bin/rsync" "$WORK/bin/curl"
printf '%s\n' 'HASURA_GRAPHQL_ADMIN_SECRET=fixture-only' > "$DEPLOY/.env"
printf '{}\n' > "$DEPLOY/hasura/metadata.json"
printf '# fixture consumed by the Docker stub\n' > "$DEPLOY/scripts/hasura_apply_metadata.sh"
printf '<p>Existing landing</p>\n' > "$DEPLOY/landing/index.html"
printf 'services: {}\n' > "$DEPLOY/compose.prod.yaml"
if [[ "$CASE" == dev ]]; then
  printf 'services: {}\n' > "$DEPLOY/compose.override.yaml"
fi

printf 'stale sqlite\n' > "$WEB/assets/packages/sqlite3.wasm"
printf 'stale worker\n' > "$WEB/assets/packages/drift_worker.js"
printf 'stale renderer\n' > "$WEB/canvaskit/canvaskit.wasm"
printf 'obsolete root file\n' > "$WEB/obsolete.js"
# More than the default retention window, with deterministic directory ages.
# Root synchronization must preserve these; only the later retention step
# may remove versions older than the window.
for number in $(seq 0 21); do
  mkdir -p "$WEB/app-assets/previous-$number/assets/packages"
  printf 'old build %s\n' "$number" > "$WEB/app-assets/previous-$number/assets/packages/sqlite3.wasm"
  touch -m -t "202001010000.$(printf '%02d' "$number")" "$WEB/app-assets/previous-$number"
done

VERSION="${4:-9.0.0-new-build}"
mkdir -p "$PAYLOAD/app-assets/$VERSION/assets/packages" "$PAYLOAD/app-assets/$VERSION/canvaskit"
printf 'new sqlite\n' > "$PAYLOAD/app-assets/$VERSION/assets/packages/sqlite3.wasm"
printf 'new worker\n' > "$PAYLOAD/app-assets/$VERSION/assets/packages/drift_worker.js"
printf 'new renderer\n' > "$PAYLOAD/app-assets/$VERSION/canvaskit/canvaskit.wasm"
# A restored/cached archive can carry old directory timestamps. The version
# selected by the NEW bootstrap must survive even outside the newest twenty.
touch -m -t 201901010000 "$PAYLOAD/app-assets/$VERSION"
for entry in index.html flutter_bootstrap.js tentura-app-cache-sw.js version.json manifest.json; do
  printf 'old entry\n' > "$WEB/$entry"
done
printf '_flutter.loader.load({config:{assetBase:"/app-assets/previous-0/"}});\n' > "$WEB/flutter_bootstrap.js"
printf '<!doctype html><script src="flutter_bootstrap.js?v=%s"></script>\n' "$VERSION" > "$PAYLOAD/index.html"
printf '_flutter.loader.load({config:{assetBase:"/app-assets/%s/"}});\n' "$VERSION" > "$PAYLOAD/flutter_bootstrap.js"
printf 'const CACHE_VERSION = "%s";\n' "$VERSION" > "$PAYLOAD/tentura-app-cache-sw.js"
printf '{"version":"%s"}\n' "$VERSION" > "$PAYLOAD/version.json"
printf '{"name":"Tentura","version":"%s"}\n' "$VERSION" > "$PAYLOAD/manifest.json"
printf 'root PWA icon\n' > "$PAYLOAD/tentura-icon-192.png"
if [[ -n "$ARTIFACT_DIR" ]]; then
  rm -rf "$PAYLOAD"
  mkdir -p "$PAYLOAD"
  cp -a "$ARTIFACT_DIR/." "$PAYLOAD/"
  touch -m -t 201901010000 "$PAYLOAD/app-assets/$VERSION"
fi

OLD_WEB="$WORK/previous-entries"
mkdir "$OLD_WEB"
ENTRIES=(index.html flutter_bootstrap.js tentura-app-cache-sw.js version.json manifest.json)
for entry in "${ENTRIES[@]}"; do
  cp "$WEB/$entry" "$OLD_WEB/$entry"
done

failures=0
check() {
  local description="$1"
  shift
  if "$@"; then
    printf 'OK: %s\n' "$description"
  else
    printf 'FAIL: %s\n' "$description" >&2
    failures=$((failures + 1))
  fi
}

attempts=(1 2)
if [[ "$MODE" == metadata-failure ]]; then
  attempts=(1)
fi
for attempt in "${attempts[@]}"; do
  ARCHIVE="$WORK/web-$CASE-$attempt.tar.gz"
  DEPLOY_EVENTS="$WORK/events-$attempt"
  mkdir "$DEPLOY_EVENTS" "$DEPLOY_EVENTS/tmp"
  # Archive enumeration must not decide which build an open tab can load.
  # Put entry files first to expose an unsafe direct extraction into live web.
  tar -czf "$ARCHIVE" -C "$PAYLOAD" index.html flutter_bootstrap.js \
    tentura-app-cache-sw.js version.json manifest.json tentura-icon-192.png app-assets
  observe=()
  if [[ "$attempt" -eq 1 ]]; then
    check "$CASE new version starts absent" test ! -e "$WEB/app-assets/$VERSION"
    if [[ "$MODE" != metadata-failure ]]; then
      observe=(python3 "$ROOT/scripts/test_support/observe_web_publication.py"
        "$WEB" "$PAYLOAD" "$WORK/deploy.log" --)
    fi
  fi
  # Explicitly set every deployment path: never touch the live web or Docker.
  status=0
  if "${observe[@]}" \
    timeout -k 2s 25s env TMPDIR="$DEPLOY_EVENTS/tmp" SERVER_NAME=fixture.invalid PATH="$WORK/bin:$PATH" DEPLOY_DIR="$DEPLOY" WEB_DIR='./web' \
    LANDING_DIR='./landing' LANDING_ARCHIVE="$WORK/no-landing.tar.gz" \
    COMPOSE_FILE='compose.prod.yaml' OVERRIDE_FILE='compose.override.yaml' \
    APP_ASSETS_KEEP=20 DEPLOY_EVENTS="$DEPLOY_EVENTS" EXPECTED_WEB="$PAYLOAD" OLD_WEB="$OLD_WEB" TEST_MODE="$MODE" \
    bash "$ROOT/deploy.sh" "$ARCHIVE" "$SHA" > "$WORK/observation.log" 2>&1; then
    cat "$WORK/observation.log"
  else
    status=$?
    cat "$WORK/observation.log" >&2
  fi
  if [[ "$MODE" == metadata-failure ]]; then
    check "$CASE metadata rejection fails deployment" test "$status" -ne 0
    check "$CASE reaches the simulated Hasura rejection after Compose startup" \
      grep -Fq 'metadata API reported failure: fixture rejection' "$WORK/observation.log"
    for entry in "${ENTRIES[@]}"; do
      check "$CASE failed metadata apply restores $entry" cmp -s "$OLD_WEB/$entry" "$WEB/$entry"
    done
    continue
  fi
  if [[ "$status" -ne 0 ]]; then
    if [[ "$status" -eq 86 ]]; then
      failures=$((failures + 1))
    else
      echo 'FAIL: deploy entry point or publication observer did not finish' >&2
      exit 1
    fi
  fi
  check "$CASE deployment $attempt applies Hasura metadata" \
    test -f "$DEPLOY_EVENTS/metadata-applied"
  [[ "$MODE" == all ]] || continue
  check "$CASE deployment $attempt serves the expected bootstrap version" \
    grep -Fq "flutter_bootstrap.js?v=$VERSION\"" "$WEB/index.html"
  check "$CASE deployment $attempt never serves the source placeholder" \
    test "$(grep -Fc 'flutter_bootstrap.js?v=0.0.0-dev' "$WEB/index.html" || true)" -eq 0
  check "$CASE deployment $attempt removes stale root assets" test ! -e "$WEB/assets"
  check "$CASE deployment $attempt removes stale root canvaskit" test ! -e "$WEB/canvaskit"
  check "$CASE deployment $attempt removes obsolete root files" test ! -e "$WEB/obsolete.js"
  for number in $(seq 2 21); do
    check "$CASE deployment $attempt preserves retained previous-$number bytes" \
      grep -qx "old build $number" "$WEB/app-assets/previous-$number/assets/packages/sqlite3.wasm"
  done
  for number in 0 1; do
    check "$CASE deployment $attempt prunes expired previous-$number" \
      test ! -e "$WEB/app-assets/previous-$number"
  done
  for asset in assets/packages/sqlite3.wasm assets/packages/drift_worker.js canvaskit/canvaskit.wasm; do
    check "$CASE deployment $attempt publishes $asset" \
      cmp -s "$PAYLOAD/app-assets/$VERSION/$asset" "$WEB/app-assets/$VERSION/$asset"
  done
  for entry in index.html flutter_bootstrap.js tentura-app-cache-sw.js version.json manifest.json tentura-icon-192.png; do
    check "$CASE deployment $attempt updates $entry" cmp -s "$PAYLOAD/$entry" "$WEB/$entry"
  done
done
[[ "$failures" -eq 0 ]]
