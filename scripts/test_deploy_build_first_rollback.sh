#!/usr/bin/env bash
# Run the VPS deploy entry point in a disposable directory with synthetic Docker and HTTP peers.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/tentura-deploy-rollback.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
SHA=0123456789abcdef0123456789abcdef01234567
IMAGE=ghcr.io/intersubjective/tentura
DIGEST="sha256:$(printf 'a%.0s' {1..64})"
OLD_IMAGE="$IMAGE@sha256:$(printf 'b%.0s' {1..64})"
VERSION=9.0.0-new-build
ENTRIES=(index.html flutter_bootstrap.js version.json manifest.json tentura-app-cache-sw.js)
mkdir "$WORK/bin" "$WORK/payload"
for pair in docker:deploy_docker_stub curl:deploy_http_stub; do
  printf '#!/bin/bash\nexec python3 -B %q "$@"\n' "$ROOT/scripts/test_support/${pair#*:}.py" > "$WORK/bin/${pair%:*}"
done
# Retry delay isn't under test. Keep injected HTTP rejections deterministic and fast.
printf '#!/bin/bash\nexit 0\n' > "$WORK/bin/sleep"
chmod +x "$WORK/bin/"*
PAYLOAD="$WORK/payload"
mkdir -p "$PAYLOAD/app-assets/$VERSION"
printf 'versioned binary\0bytes\n' > "$PAYLOAD/app-assets/$VERSION/main.dart.wasm"
printf '<!doctype html><script src="flutter_bootstrap.js?v=%s"></script>\n' "$VERSION" > "$PAYLOAD/index.html"
printf '_flutter.loader.load({config:{assetBase:"/app-assets/%s/"}});\n' "$VERSION" > "$PAYLOAD/flutter_bootstrap.js"
printf 'const CACHE_VERSION = "%s";\n' "$VERSION" > "$PAYLOAD/tentura-app-cache-sw.js"
printf '{"version":"%s"}\n' "$VERSION" > "$PAYLOAD/version.json"
printf '{"name":"Tentura","version":"%s"}\n' "$VERSION" > "$PAYLOAD/manifest.json"
tar -czf "$WORK/input.tar.gz" -C "$PAYLOAD" "${ENTRIES[@]}" app-assets
read -r ARCHIVE_HASH _ < <(sha256sum "$WORK/input.tar.gz")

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

not_timeout() {
  [[ "$1" -ne 124 && "$1" -ne 137 ]]
}

run_deploy() {
  local mode="$1"
  CASE="$2"
  shift 2
  local case_dir="$WORK/$CASE"
  DEPLOY="$case_dir/vps"
  OLD_WEB="$case_dir/previous-web"
  TRACE="$case_dir/trace"
  STATE="$case_dir/containers.json"
  mkdir -p "$DEPLOY/web/app-assets/previous" "$DEPLOY/hasura" "$DEPLOY/scripts" "$case_dir/tmp"
  cp "$ROOT/compose.prod.yaml" "$ROOT/Caddyfile" "$DEPLOY/"
  cp "$ROOT/scripts/hasura_apply_metadata.sh" "$DEPLOY/scripts/"
  printf 'services: {}\n' > "$DEPLOY/compose.override.yaml"
  printf '{"metadata":{}}\n' > "$DEPLOY/hasura/metadata.json"
  printf 'SERVER_NAME=fixture.invalid\nHASURA_GRAPHQL_ADMIN_SECRET=fixture-only\n' > "$DEPLOY/.env"
  for entry in "${ENTRIES[@]}"; do
    printf 'previous build: %s\n' "$entry" > "$DEPLOY/web/$entry"
  done
  printf '<script src="flutter_bootstrap.js?v=8.0.0-old-build"></script>\n' > "$DEPLOY/web/index.html"
  printf 'old data\0\n' > "$DEPLOY/web/app-assets/previous/main.dart.wasm"
  printf 'old root asset\n' > "$DEPLOY/web/icon.png"
  cp -a "$DEPLOY/web" "$OLD_WEB"
  cp "$WORK/input.tar.gz" "$case_dir/web.tar.gz"
  # Seed the existing VPS installation. Assertions identify it by its image,
  # not by its project or service name; the replacement can use any layout.
  printf '{"tentura/tentura":{"project":"tentura","service":"tentura","name":"tentura","image":"%s","status":"running"}}\n' \
    "$OLD_IMAGE" > "$STATE"
  printf 'previous deployment record\n' > "$DEPLOY/deploy.log"
  : > "$TRACE"
  status=0
  timeout -k 2s 25s env -u COMPOSE_PROJECT_NAME PATH="$WORK/bin:$PATH" TMPDIR="$case_dir/tmp" \
    DEPLOY_DIR="$DEPLOY" WEB_DIR='./web' LANDING_DIR='./landing' \
    LANDING_ARCHIVE="$case_dir/no-landing.tar.gz" SERVER_NAME=fixture.invalid \
    COMPOSE_FILE=compose.prod.yaml OVERRIDE_FILE=compose.override.yaml \
    TEST_MODE="$mode" EXPECTED_WEB="$PAYLOAD" OLD_WEB="$OLD_WEB" \
    TEST_IMAGE_DIGEST="$DIGEST" TEST_OLD_IMAGE="$OLD_IMAGE" DEPLOY_STATE="$STATE" \
    DEPLOY_TRACE="$TRACE" bash "$ROOT/deploy.sh" "$case_dir/web.tar.gz" "$@" \
    > "$case_dir/stdout" 2> "$case_dir/stderr" || status=$?
  STDERR="$case_dir/stderr"
  check 'deploy finishes within the fixture deadline' not_timeout "$status"
}

entries_unchanged() {
  local entry
  for entry in "${ENTRIES[@]}"; do
    if ! cmp -s "$OLD_WEB/$entry" "$DEPLOY/web/$entry"; then
      printf 'Changed or missing entry: %s\n' "$entry" >&2
      return 1
    fi
  done
}

# Read the container state that the Docker double updated from actual CLI calls.
stack_state() {
  python3 - "$STATE" "$OLD_IMAGE" "$1" "$SHA" "$DIGEST" <<'PY'
import json
from pathlib import Path
import sys

path, old_image, expected, sha, digest = sys.argv[1:]
stacks = json.loads(Path(path).read_text())
running = [s['image'] for s in stacks.values() if s['status'] == 'running']
if expected == 'old':
    # The candidate must be removed, not just stopped, after rollback.
    ok = running == [old_image] and len(stacks) == 1
else:
    # There must be no stopped old container left behind after cutover.
    ok = (len(stacks) == len(running) == 1 and running[0] != old_image and
          (sha in running[0] or running[0].endswith('@' + digest)))
if not ok:
    print('Observed container state:', stacks, file=sys.stderr)
sys.exit(not ok)
PY
}

no_lifecycle_calls() {
  ! grep -Eq '^(pull|up|down|stop|rm) ' "$TRACE"
}
no_retirement_calls() {
  ! grep -Eq '^(down|stop|rm) ' "$TRACE"
}

# Verify refs actually used for pull and up, not just a printed SHA.
pinned_images() {
  local operation="$1"
  grep -Eq "^$operation [^ ]+ $IMAGE(:[^ ]*$SHA[^ ]*|@$DIGEST)$" "$TRACE"
}
no_mutable_ref() {
  ! grep -Eq "(^|[[:space:]'\"=])$IMAGE(:latest)?([[:space:]'\";]|$)" "$TRACE"
}

for bad_sha in '' latest main abc123 "${SHA^^}" "${SHA}0"; do
  args=()
  [[ -z "$bad_sha" ]] || args=("$bad_sha")
  run_deploy success "invalid-sha-${bad_sha:-missing}" "${args[@]}"
  check 'rejects invalid or absent SHA' test "$status" -ne 0
  check 'explains SHA validation on stderr' grep -Eiq 'sha|commit' "$STDERR"
  check 'does not pull, start, or retire containers' no_lifecycle_calls
  check 'leaves the entire web tree unchanged' diff -qr "$OLD_WEB" "$DEPLOY/web"
done

run_deploy pull-failure pull-failure "$SHA"
check 'attempts to pull the requested server image' pinned_images pull
check 'reports failed pull with a failing exit status' test "$status" -ne 0
check 'never retires containers when pull fails' no_retirement_calls
check 'old stack remains running' stack_state old
check 'failed pull preserves all entry bytes' entries_unchanged

for mode in health-failure metadata-failure smoke-non200 smoke-created smoke-wrong-version; do
  run_deploy "$mode" "$mode" "$SHA"
  case "$mode" in
    health-failure) event='^health 503 '; message='/health';;
    metadata-failure) event='^metadata 400 '; message='metadata';;
    smoke-non200) event='^smoke 503 '; message='smoke';;
    smoke-created) event='^smoke 201 '; message='smoke';;
    smoke-wrong-version) event='^smoke 200 '; message='smoke';;
  esac
  check 'actually reaches the injected check after starting the candidate' awk -v event="$event" -v old="$OLD_IMAGE" '
    $1 == "up" && $3 != old { started = 1 }
    $0 ~ event && started { injected = 1 }
    END { exit !injected }
  ' "$TRACE"
  check 'reports a failure to the caller' test "$status" -ne 0
  check 'names the failed check on stderr' grep -Fiq "$message" "$STDERR"
  check 'old set is running and failed candidate is gone' stack_state old
  check 'rollback restores all five original entry files' entries_unchanged
done

healthy_before_retirement() {
  awk -v sha="$SHA" -v digest="$IMAGE@$DIGEST" '
    function pinned(ref) { return index(ref, sha) || ref == digest }
    $1 == "pull" && pinned($3) { pulled = 1 }
    $1 == "staged" { staged[$2] = 1 }
    $1 == "up" && pinned($3) && pulled && staged[$2] { started = 1 }
    $1 == "health" && $2 == 200 && started { health = 1 }
    $1 == "metadata" && $2 == 200 && started { metadata = 1 }
    $1 == "smoke" && $2 == 200 && started { smoke = 1 }
    $1 == "retired-old" {
      retired = 1
      if (!pulled || !started || !health || !metadata || !smoke) early = 1
    }
    END { exit (!retired || early) }
  ' "$TRACE"
}

audit_record() {
  local audit="$DEPLOY/deploy.log" line
  [[ "$(wc -l < "$audit")" -eq 2 ]] || return 1
  [[ "$(head -n 1 "$audit")" == 'previous deployment record' ]] || return 1
  line="$(tail -n 1 "$audit")"
  [[ "$line" == *"$SHA"* && "$line" == *"$DIGEST"* && "$line" == *"$ARCHIVE_HASH"* ]]
}

run_deploy success success "$SHA"
check 'successful deployment exits zero' test "$status" -eq 0
check 'no Docker call resolves a latest or untagged server image' no_mutable_ref
check 'pulls the pinned server image' pinned_images pull
check 'starts the pinned server image' pinned_images up
check 'stages the archive and starts and checks the candidate before retiring the old set' healthy_before_retirement
check 'retires the previously running set' grep -q '^retired-old ' "$TRACE"
check 'removes the old containers and leaves only the pinned candidate running' stack_state new
check 'the live index selects the fresh version' grep -Fq "flutter_bootstrap.js?v=$VERSION" "$DEPLOY/web/index.html"
check 'appends one audit line with SHA, image digest and archive checksum' audit_record
if [[ "$failures" -ne 0 ]]; then
  printf '\nSuccessful HTTP fixture trace:\n' >&2
  cat "$TRACE" >&2
  for stderr in "$WORK"/*/stderr; do
    if [[ -s "$stderr" ]]; then
      printf '\n%s:\n' "$(basename "$(dirname "$stderr")")" >&2
      cat "$stderr" >&2
    fi
  done
  exit 1
fi
