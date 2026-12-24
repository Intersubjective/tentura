#!/usr/bin/env bash
# Run the VPS deploy entry point with staged archives and synthetic Docker/HTTP peers.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SUPPORT="$ROOT/scripts/test_support"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/tentura-deploy-privacy.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
SHA=0123456789abcdef0123456789abcdef01234567
DIGEST="sha256:$(printf 'a%.0s' {1..64})"
OLD_IMAGE="ghcr.io/intersubjective/tentura@sha256:$(printf 'b%.0s' {1..64})"
VERSION=9.0.0-new-build
WEB_ENTRIES=(index.html flutter_bootstrap.js version.json manifest.json tentura-app-cache-sw.js
  firebase-messaging-sw.js google_maps_config.js wasm-preload-manifest.json)
LANDING_ENTRIES=(index.html terms-ai.html assets/info.txt)
BUCKET_URL=https://bucket.fixture.invalid/private/cutover-object.jpg
CDN_URL=https://cdn.fixture.invalid/private/cutover-object.jpg
WEB="$WORK/web-payload"
LANDING="$WORK/landing-payload"
mkdir -p "$WORK/bin" "$WEB/app-assets/$VERSION" "$LANDING/assets"
for pair in docker:deploy_docker_stub curl:deploy_http_stub; do
  printf '#!/bin/bash\nexec python3 -B %q "$@"\n' "$SUPPORT/${pair#*:}.py" > "$WORK/bin/${pair%:*}"
done
# Retry delays are not under test; the HTTP fixture returns immediately.
printf '#!/bin/bash\nexit 0\n' > "$WORK/bin/sleep"
chmod +x "$WORK/bin/"*
printf 'versioned binary\0bytes\n' > "$WEB/app-assets/$VERSION/main.dart.wasm"
printf '<!doctype html><script src="flutter_bootstrap.js?v=%s"></script>\n' "$VERSION" > "$WEB/index.html"
printf '_flutter.loader.load({config:{assetBase:"/app-assets/%s/"}});\n' "$VERSION" > "$WEB/flutter_bootstrap.js"
printf 'const CACHE_VERSION = "%s";\n' "$VERSION" > "$WEB/tentura-app-cache-sw.js"
for entry in version.json manifest.json wasm-preload-manifest.json; do
  printf '{"version":"%s"}\n' "$VERSION" > "$WEB/$entry"
done
for entry in firebase-messaging-sw.js google_maps_config.js; do
  printf '// deployed build: %s (%s)\n' "$VERSION" "$entry" > "$WEB/$entry"
done
for entry in "${LANDING_ENTRIES[@]}" privacy.html; do
  printf 'new landing archive: %s\n' "$entry" > "$LANDING/$entry"
done
printf 'previously published privacy policy\n' > "$WORK/old-privacy.html"
tar -czf "$WORK/web-input.tar.gz" -C "$WEB" .
tar -czf "$WORK/landing-input.tar.gz" -C "$LANDING" .

failures=0
check() {
  local description="$1"
  shift
  if "$@"; then
    printf 'OK [%s]: %s\n' "$CASE" "$description"
  else
    printf 'FAIL [%s]: %s\n' "$CASE" "$description" >&2
    failures=$((failures + 1))
  fi
}

run_deploy() {
  CASE="$1"
  local bucket="$2" cdn="$3" previous_privacy="${4:-present}"
  local case_dir="$WORK/$CASE"
  DEPLOY="$case_dir/vps"
  TRACE="$case_dir/trace"
  STDERR="$case_dir/stderr"
  mkdir -p "$DEPLOY/"{web,landing,hasura,scripts} "$case_dir/tmp"
  cp "$ROOT/compose.prod.yaml" "$ROOT/Caddyfile" "$DEPLOY/"
  cp "$ROOT/scripts/hasura_apply_metadata.sh" "$DEPLOY/scripts/"
  printf 'services: {}\n' > "$DEPLOY/compose.override.yaml"
  printf '{"metadata":{}}\n' > "$DEPLOY/hasura/metadata.json"
  printf 'SERVER_NAME=fixture.invalid\nHASURA_GRAPHQL_ADMIN_SECRET=fixture-only\n' > "$DEPLOY/.env"
  for entry in "${WEB_ENTRIES[@]}"; do
    printf 'old web: %s\n' "$entry" > "$DEPLOY/web/$entry"
  done
  printf 'old landing index\n' > "$DEPLOY/landing/index.html"
  if [[ "$previous_privacy" == present ]]; then
    cp "$WORK/old-privacy.html" "$DEPLOY/landing/privacy.html"
  fi
  PYTHONPATH="$SUPPORT" python3 -B -c '
import json, sys
from deploy_http_stub import landing_snapshot
print(json.dumps(landing_snapshot(sys.argv[1])))
' "$DEPLOY/landing" > "$case_dir/landing-before.json"
  cp "$WORK/web-input.tar.gz" "$case_dir/web.tar.gz"
  cp "$WORK/landing-input.tar.gz" "$case_dir/landing.tar.gz"
  printf '{"tentura/tentura":{"project":"tentura","service":"tentura","name":"tentura-api","image":"%s","status":"running"}}\n' \
    "$OLD_IMAGE" > "$case_dir/containers.json"
  : > "$TRACE"
  local -a config=()
  [[ "$bucket" == unset ]] || config+=("STORAGE_CUTOVER_BUCKET_URL=$BUCKET_URL")
  [[ "$cdn" == unset ]] || config+=("STORAGE_CUTOVER_CDN_URL=$CDN_URL")
  status=0
  timeout -k 2s 25s env -u COMPOSE_PROJECT_NAME -u TRUSTED_PROXY_CIDRS -u DEPLOY_INFRA_PROJECT \
    -u STORAGE_CUTOVER_BUCKET_URL -u STORAGE_CUTOVER_CDN_URL \
    "${config[@]}" PATH="$WORK/bin:$PATH" TMPDIR="$case_dir/tmp" \
    DEPLOY_DIR="$DEPLOY" WEB_DIR='./web' LANDING_DIR='./landing' \
    LANDING_ARCHIVE="$case_dir/landing.tar.gz" SERVER_NAME=fixture.invalid \
    COMPOSE_FILE=compose.prod.yaml OVERRIDE_FILE=compose.override.yaml \
    TEST_MODE=success EXPECTED_WEB="$WEB" \
    TEST_BUCKET_RESULT="$bucket" TEST_CDN_RESULT="$cdn" TEST_LANDING_BEFORE="$case_dir/landing-before.json" \
    TEST_IMAGE_DIGEST="$DIGEST" TEST_OLD_IMAGE="$OLD_IMAGE" \
    DEPLOY_STATE="$case_dir/containers.json" DEPLOY_TRACE="$TRACE" \
    bash "$ROOT/deploy.sh" "$case_dir/web.tar.gz" "$SHA" \
    > "$case_dir/stdout" 2> "$STDERR" || status=$?
  if [[ "$status" -ne 0 ]]; then
    printf 'Fixture deployment exited %s:\n' "$status" >&2
    cat "$STDERR" "$TRACE" >&2
    if [[ "$status" -eq 124 || "$status" -eq 137 ]]; then exit "$status"; fi
  fi
}

inspect_probes() {
  python3 - "$TRACE" "$BUCKET_URL" "$CDN_URL" "$@" <<'PY'
import json
from pathlib import Path
import re
import sys
from urllib.parse import parse_qsl, urlsplit

path, bucket_url, cdn_url, bucket_result, cdn_result = sys.argv[1:]
trace = Path(path).read_text().splitlines()
probes = []
for index, line in enumerate(trace):
    if line.startswith('probe '):
        _, kind, status, payload = line.split(' ', 3)
        probes.append((index, kind, status, json.loads(payload)))


def require(condition, message):
    if not condition:
        sys.exit(message)


def require_anonymous(kind, payload):
    target = urlsplit(payload['url'])
    query_keys = {key.lower() for key, _ in parse_qsl(target.query, keep_blank_values=True)}
    require(target.username is None and not {'x-amz-signature', 'x-amz-credential'} & query_keys,
            f'{kind} URL contained credentials or a signed query')
    for arg in payload['argv']:
        require(not re.search(r'(?:^|[=\s]|^-H)(authorization|cookie)\s*:', arg, re.I),
                f'{kind} request included a credential header: {arg!r}')
        require(not re.match(r'^--(?:user|cookie|oauth2-bearer|aws-sigv4|netrc(?:-optional|-file)?)(?:=|$)', arg)
                and not re.match(r'^-[fsSLkiIqv]*[ubn]', arg),
                f'{kind} request included a credential option: {arg!r}')


checks = [next((i for i, line in enumerate(trace) if line.startswith(prefix)), -1)
          for prefix in ('health 200 ', 'metadata 200 ', 'smoke 200 ', 'route 200 ')]
stop = next((i for i, line in enumerate(trace) if line == 'stop tentura'), -1)
require(min(checks) >= 0 and stop > max(checks), 'Missing candidate checks or previous proxy stop')
for kind, expected_url, expected_result in [('bucket', bucket_url, bucket_result), ('cdn', cdn_url, cdn_result)]:
    requests = [(index, result, payload) for index, name, result, payload in probes if name == kind]
    if expected_result == 'unset':
        require(not requests, f'Unexpected {kind} probe with no configured URL')
        continue
    require(requests, f'Missing {kind} probe')
    for index, result, payload in requests:
        require(max(checks) < index < stop, f'{kind} probe was outside the pre-publication window')
        require(payload['landing_unchanged'], f'Landing files had already changed at the {kind} probe')
        require_anonymous(kind, payload)
        require((payload['method'], payload['url'], result) == ('GET', expected_url, expected_result),
                f'Wrong {kind} request: {payload!r} ({result})')
        if expected_result == '302':
            require(payload['initial_status'] == 302, f'{kind} did not receive the fixture redirect')
            if payload['effective_url'] == expected_url:
                require(payload['final_status'] == 302, f'{kind} direct response was not a redirect')
            else:
                require(payload['final_status'] == 403, f'{kind} redirect did not end at a blocked object')
PY
}

absent() { [[ ! -e "$1" && ! -L "$1" ]]; }

published_files_match() {
  local entry
  for entry in "${WEB_ENTRIES[@]}"; do
    cmp "$WEB/$entry" "$DEPLOY/web/$entry" || return 1
  done
  for entry in "${LANDING_ENTRIES[@]}"; do
    cmp "$LANDING/$entry" "$DEPLOY/landing/$entry" || return 1
  done
}

check_prepublication_probes() {
  check 'each configured URL gets an anonymous GET after candidate checks and before proxy stop or landing changes' \
    inspect_probes "$@"
}

check_remaining_deploy() {
  check 'deploy exits successfully despite the unverified privacy cutover' test "$status" -eq 0
  check 'the candidate becomes the active stack' grep -Fxq 'tentura-blue' "$DEPLOY/.deploy-active"
  check 'all web entries and non-privacy landing files match their archives' published_files_match
}

for cdn_code in 403 404; do
  run_deploy "verified-cdn-$cdn_code" 403 "$cdn_code"
  check 'deploy exits successfully' test "$status" -eq 0
  check_prepublication_probes 403 "$cdn_code"
  check 'publishes the archive privacy policy byte for byte' cmp "$LANDING/privacy.html" "$DEPLOY/landing/privacy.html"
done

for previous_privacy in present absent; do
  run_deploy "public-bucket-policy-$previous_privacy" 200 403 "$previous_privacy"
  check_remaining_deploy
  check_prepublication_probes 200 403
  if [[ "$previous_privacy" == present ]]; then
    check 'keeps the previous policy bytes' cmp "$WORK/old-privacy.html" "$DEPLOY/landing/privacy.html"
  else
    check 'does not introduce a privacy policy on a fresh landing' absent "$DEPLOY/landing/privacy.html"
  fi
  check 'warning identifies the withheld privacy policy' grep -Fiq 'privacy.html' "$STDERR"
  check 'warning explains the unverified cutover' grep -Eiq 'cutover.*(not verified|unverified)|(not verified|unverified).*cutover' "$STDERR"
  check 'warning explains the bucket did not return 403' grep -Eiq 'bucket.*403|403.*bucket' "$STDERR"
done

run_deploy cdn-serves-old-object 403 200
check_remaining_deploy
check_prepublication_probes 403 200
check 'keeps previous privacy bytes while the CDN serves the object' cmp "$WORK/old-privacy.html" "$DEPLOY/landing/privacy.html"
check 'warning identifies the withheld privacy policy' grep -Fiq 'privacy.html' "$STDERR"
check 'warning identifies the CDN check' grep -Eiq '(^|[^a-z])cdn([^a-z]|$)' "$STDERR"

warns_url_unset() {
  local endpoint="$1" reason='unset|missing|not[ _-]+(set|configured|provided|defined)|empty|required'
  grep -Eiq "($endpoint).*($reason)|($reason).*($endpoint)" "$STDERR"
}

check_policy_withheld() {
  check 'keeps previous privacy bytes when verification is unavailable' cmp "$WORK/old-privacy.html" "$DEPLOY/landing/privacy.html"
  check 'warning identifies the withheld privacy policy' grep -Fiq 'privacy.html' "$STDERR"
}

for endpoint in bucket cdn; do
  for result in unset curl-7 curl-28 500 302; do
    bucket=403 cdn=403
    if [[ "$endpoint" == bucket ]]; then bucket="$result"; else cdn="$result"; fi
    run_deploy "$endpoint-$result" "$bucket" "$cdn"
    check_remaining_deploy
    check_prepublication_probes "$bucket" "$cdn"
    if [[ "$result" == 302 ]]; then
      check 'redirect to a blocked object does not authorize privacy publication' \
        cmp "$WORK/old-privacy.html" "$DEPLOY/landing/privacy.html"
      check 'warning identifies the withheld privacy policy' grep -Fiq 'privacy.html' "$STDERR"
    else
      check_policy_withheld
    fi
    if [[ "$result" == unset ]]; then
      check "warning says the $endpoint probe URL is unset" warns_url_unset "$endpoint"
    fi
  done
done

run_deploy both-probe-urls-unset unset unset
check_remaining_deploy
check_prepublication_probes unset unset
check_policy_withheld
for endpoint in bucket cdn; do
  check "warning says the $endpoint probe URL is unset" warns_url_unset "$endpoint"
done

exit "$((failures != 0))"
