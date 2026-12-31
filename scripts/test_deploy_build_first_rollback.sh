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
  local case_dir="$WORK/$CASE" previous=tentura
  CANDIDATE_PROJECT=tentura-blue
  if [[ "${ACTIVE_SLOT:-}" == tentura-blue ]]; then
    previous=tentura-blue
    CANDIDATE_PROJECT=tentura-green
  fi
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
  if [[ "$mode" == assistant-same-host ]]; then
    printf '{"tentura_assistant_edge":["assistant"]}\n' > "$case_dir/networks.json"
  fi
  if [[ "$mode" == trusted-cidr-* ]]; then
    printf 'ASSISTANT_HOST=chat.fixture.invalid\n' >> "$DEPLOY/.env"
  fi
  if [[ "$mode" == trusted-cidr-blue ]]; then
    printf 'services:\n  pgadmin:\n    image: fixture-pgadmin\n' > "$DEPLOY/compose.override.yaml"
    printf 'TRUSTED_PROXY_CIDRS=10.8.0.0/16\n' >> "$DEPLOY/.env"
  fi
  if [[ "$previous" != tentura ]]; then
    printf '%s\n' "$previous" > "$DEPLOY/.deploy-active"
    # An existing active slot has its saved Compose overlay.
    mkdir -p "$DEPLOY/.deploy-slots"
    printf 'services: {}\n' > "$DEPLOY/.deploy-slots/$previous.yaml"
  fi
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
  printf '{"%s/tentura":{"project":"%s","service":"tentura","name":"%s-api","image":"%s","status":"running"}}\n' \
    "$previous" "$previous" "$previous" "$OLD_IMAGE" > "$STATE"
  printf 'previous deployment record\n' > "$DEPLOY/deploy.log"
  : > "$TRACE"
  status=0
  timeout -k 2s 25s env -u ASSISTANT_HOST -u COMPOSE_PROJECT_NAME -u TRUSTED_PROXY_CIDRS -u DEPLOY_INFRA_PROJECT PATH="$WORK/bin:$PATH" TMPDIR="$case_dir/tmp" \
    DEPLOY_DIR="$DEPLOY" WEB_DIR='./web' LANDING_DIR='./landing' \
    LANDING_ARCHIVE="$case_dir/no-landing.tar.gz" SERVER_NAME=fixture.invalid \
    COMPOSE_FILE=compose.prod.yaml OVERRIDE_FILE=compose.override.yaml \
    TEST_MODE="$mode" EXPECTED_WEB="$PAYLOAD" OLD_WEB="$OLD_WEB" \
    TEST_BLUE_SUBNET="${BLUE_SUBNET:-172.23.0.0/16}" TEST_GREEN_SUBNET="${GREEN_SUBNET:-172.24.0.0/16}" \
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
    proxy_state = Path(path).with_name('proxies.json')
    proxies = json.loads(proxy_state.read_text()) if proxy_state.exists() else {}
    if proxies:
        print('Candidate proxies left after rollback:', proxies, file=sys.stderr)
    ok = running == [old_image] and len(stacks) == 1 and not proxies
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

# Read the container setting at candidate up, not a value merely mentioned in
# .env or in the output of deploy. Compare whole entries, not substrings.
api_received_cidrs() {
  python3 - "$TRACE" "$@" <<'PYTEST'
import json
from pathlib import Path
import sys

path, project, subnet, *expectations = sys.argv[1:]
service = f'{project}/tentura'
trace = Path(path).read_text().splitlines()
starts = [i for i, line in enumerate(trace) if line.startswith(f'up {service} ')]
values = [json.loads(line.split(' ', 2)[2]) for line in trace
          if line.startswith(f'api-cidrs {service} ')]
if not starts or not values:
    sys.exit(f'{service} was not started with a recorded environment')
missing = []
if f'network-inspect {project}_frontend {subnet}' not in trace[:starts[0]]:
    missing.append(f'{project}_frontend did not report {subnet} before the API started')
for value in values:
    entries = {entry.strip() for entry in value.split(',')}
    for expectation in [subnet, *expectations]:
        forbidden = expectation.startswith('!')
        if (expectation.lstrip('!') in entries) == forbidden:
            missing.append(f'{service} received TRUSTED_PROXY_CIDRS={value!r}; expected {expectation}')
if missing:
    sys.exit('\n'.join(missing))
PYTEST
}

no_old_retirement() {
  ! grep -q '^retired-old ' "$TRACE"
}

trusted_proxy_before_retirement() {
  awk -v service="$CANDIDATE_PROJECT/tentura" -v project="$CANDIDATE_PROJECT" -v old="$OLD_IMAGE" '
    $1 == "up" && $2 == service && $3 != old && !started { started = NR }
    $1 == "proxy-trust" && $2 == "trusted" && $3 == project && started && !trusted { trusted = NR }
    $1 == "retired-old" && !retired { retired = NR }
    END { exit !(started && trusted > started && retired > trusted) }
  ' "$TRACE"
}

assistant_bridge() {
  local slot="$DEPLOY/.deploy-slots/$CANDIDATE_PROJECT.yaml"
  sed -n '/^  proxy:/,/^  tentura:/p' "$slot" | grep -q '^      assistant_edge: {}' &&
    grep -A2 '^  assistant_edge:' "$slot" | grep -q 'name: tentura_assistant_edge'
}

run_deploy trusted-cidr-blue trusted-cidr-blue "$SHA"
check 'look up pgAdmin when the local override supplies it' grep -Fq 'ps -q pgadmin' "$TRACE"
check 'blue proxy joins the persistent assistant bridge' assistant_bridge
check 'the initial deployment to blue succeeds' test "$status" -eq 0
check 'the blue API trusts its own bridge and preserves the operator CIDR' \
  api_received_cidrs "$CANDIDATE_PROJECT" 172.23.0.0/16 10.8.0.0/16

ACTIVE_SLOT=tentura-blue run_deploy trusted-cidr-green trusted-cidr-green "$SHA"
check 'do not query a missing pgAdmin service' test "$(grep -c 'ps -q pgadmin' "$TRACE")" = 0
check 'green proxy joins the same assistant bridge' assistant_bridge
check 'deployment from blue to green succeeds with no configured CIDR' test "$status" -eq 0
check 'the green API trusts the green bridge, not the blue bridge' \
  api_received_cidrs "$CANDIDATE_PROJECT" 172.24.0.0/16 '!172.23.0.0/16'
check 'checks that Caddy is trusted after the candidate API starts and before retirement' trusted_proxy_before_retirement

# A deploy must use Docker's answer even when a bridge uses a different range.
BLUE_SUBNET=172.29.8.0/24 run_deploy trusted-cidr-blue trusted-cidr-blue-alternate-subnet "$SHA"
check 'deployment to blue succeeds with a different bridge subnet' test "$status" -eq 0
check 'the blue API receives the discovered subnet, not the fixture default' \
  api_received_cidrs "$CANDIDATE_PROJECT" 172.29.8.0/24 10.8.0.0/16 '!172.23.0.0/16'

ACTIVE_SLOT=tentura-blue GREEN_SUBNET=172.30.9.0/24 run_deploy trusted-cidr-green trusted-cidr-green-alternate-subnet "$SHA"
check 'deployment to green succeeds with a different bridge subnet' test "$status" -eq 0
check 'the green API receives the discovered subnet, not either slot default' \
  api_received_cidrs "$CANDIDATE_PROJECT" 172.30.9.0/24 '!172.23.0.0/16' '!172.24.0.0/16'

for active in legacy blue; do
  previous_slot=
  [[ "$active" != blue ]] || previous_slot=tentura-blue
  for mode in bridge-subnet-missing bridge-ipv6-only; do
    ACTIVE_SLOT="$previous_slot" run_deploy "$mode" "$mode-from-$active" "$SHA"
    check 'inspects the selected candidate bridge' grep -Fq "network-inspect ${CANDIDATE_PROJECT}_frontend " "$TRACE"
    check 'refuses deployment without the candidate IPv4 bridge subnet' test "$status" -ne 0
    check 'names the candidate bridge on stderr' grep -Fq "${CANDIDATE_PROJECT}_frontend" "$STDERR"
    check 'does not retire the old stack over a missing subnet' no_old_retirement
    check 'only the old stack remains running' stack_state old
    check 'leaves all five original entry files byte-identical' entries_unchanged
  done
done

for mode in health-failure metadata-failure smoke-non200 smoke-created smoke-wrong-version route-misrouted proxy-untrusted; do
  run_deploy "$mode" "$mode" "$SHA"
  case "$mode" in
    health-failure) event='^health 503 '; message='/health';;
    metadata-failure) event='^metadata 400 '; message='metadata';;
    smoke-non200) event='^smoke 503 '; message='smoke';;
    smoke-created) event='^smoke 201 '; message='smoke';;
    smoke-wrong-version) event='^smoke 200 '; message='smoke';;
    route-misrouted) event='^route 404 '; message='route';;
    proxy-untrusted) event='^proxy-trust untrusted tentura-blue 172[.]25[.]0[.]5$'; message='TRUSTED_PROXY_CIDRS';;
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
  if [[ "$mode" == proxy-untrusted ]]; then
    check 'does not retire the old stack when the Caddy peer is untrusted' no_old_retirement
  fi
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
    $1 == "route" && $2 == 200 && started { route = 1 }
    $1 == "retired-old" {
      retired = 1
      if (!pulled || !started || !health || !metadata || !smoke || !route) early = 1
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

run_deploy assistant-same-host assistant-same-host "$SHA"
check 'same-host deployment succeeds without ASSISTANT_HOST' test "$status" -eq 0
check 'same-host proxy joins the existing assistant bridge' assistant_bridge

run_deploy success success "$SHA"
check 'without a hostname or bridge the slot needs no assistant network' \
  test "$(grep -c assistant_edge "$DEPLOY/.deploy-slots/$CANDIDATE_PROJECT.yaml")" = 0
check 'successful deployment exits zero' test "$status" -eq 0
check 'no Docker call resolves a latest or untagged server image' no_mutable_ref
check 'pulls the pinned server image' pinned_images pull
check 'starts the pinned server image' pinned_images up
check 'stages the archive and starts and checks the candidate before retiring the old set' healthy_before_retirement
check 'checks that Caddy is trusted after the candidate API starts and before retirement' trusted_proxy_before_retirement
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
