#!/usr/bin/env bash
# Build the server runtime image locally and check what ships in it: layers,
# symbols, and the server with search by meaning off, on, and on without a
# model. Brings its own disposable database. Never publishes anything.
# Exit codes: 0 all checks passed, 1 a check failed, 3 unavailable.
set -Eeuo pipefail
source "$(dirname "$0")/native_probe.sh"
if ! docker info >/dev/null 2>&1; then
  echo 'unavailable: a running Docker engine is required' >&2
  exit 3
fi

fail() { echo "failed: $*" >&2; exit 1; }
trap 'fail "$BASH_COMMAND (line $LINENO)"' ERR

name="tentura-runtime-check-$$"
cleanup() {
  # An early failure leaves some of these uncreated: remove the others anyway.
  trap - ERR
  set +e
  docker rm --force --volumes "$name-server" "$name-postgres" "$name-meritrank"
  docker network rm "$name"
  docker image rm "$name"
  rm -rf "$scratch"
} >/dev/null 2>&1
trap cleanup EXIT

# The same bundle as build-server in pipeline.yml.
(cd packages/server && dart build cli -t bin/tentura.dart -o "$scratch/cli")
bundle="$scratch/cli/bundle"
mkdir -p "$bundle/bin/assets"
cp -R packages/server/assets/agent_guide "$bundle/bin/assets/"
bash scripts/statement_search/native_library.sh "$bundle/lib"
docker build -f packages/server/Dockerfile.runtime -t "$name" "$bundle"

mkdir "$scratch/image"
docker save "$name" | tar -xf - -C "$scratch/image"
jq -r '.[].Layers[]' "$scratch/image/manifest.json" > "$scratch/layers"
while read -r layer; do
  tar -tf "$scratch/image/$layer"
done < "$scratch/layers" > "$scratch/files"
for file in tentura lib/libsqlite3.so lib/libstatement_encoder.so lib/libonnxruntime.so.1; do
  grep -qE "(^|/)$file\$" "$scratch/files" || fail "/$file is not in the image"
done
if grep -E '\.(onnx|onnx_data|safetensors)$|(^|/)tokenizer\.json$' "$scratch/files"; then
  fail 'a layer holds model weights'
fi
rm -r "$scratch/image"
echo 'ok: layers'

in_image() { docker run --rm --network none --entrypoint "$1" "$name" "${@:2}"; }
in_image cat /lib/libstatement_encoder.so > "$scratch/encoder.so"
readelf --wide --dyn-syms "$scratch/encoder.so" |
  awk '$5 != "LOCAL" && $7 ~ /^[0-9]+$/ {sub(/@.*/, "", $8); print $8}' > "$scratch/symbols"
for symbol in abi_version open enqueue collect cancel release live_results shutdown; do
  grep -qx "statement_encoder_$symbol" "$scratch/symbols" ||
    fail "the library does not export statement_encoder_$symbol"
done
if grep '^fixture_' "$scratch/symbols"; then fail 'the library exports test symbols'; fi
in_image ldd /lib/libstatement_encoder.so /lib/libonnxruntime.so.1 > "$scratch/linked"
if grep 'not found' "$scratch/linked"; then fail 'the base lacks a library'; fi
echo 'ok: symbols'

# A fresh installation on the images production runs: the server migrates it.
image_of() { awk -v image="$1" '$1 == "image:" && $2 ~ image {print $2; exit}' compose.prod.yaml; }
docker network create "$name" >/dev/null
docker run --detach --name "$name-meritrank" --network "$name" \
  --env MERITRANK_SERVER_ADDRESS=0.0.0.0 --env MERITRANK_SERVER_PORT=8080 \
  "$(image_of meritrank-service)" >/dev/null
docker run --detach --name "$name-postgres" --network "$name" \
  --tmpfs /var/lib/postgresql/data --env POSTGRES_PASSWORD=password \
  --env "MERITRANK_SERVICE_URL=tcp://$name-meritrank:8080" \
  "$(image_of postgres-tentura)" postgres -c fsync=off >/dev/null
# Over TCP: the server that initializes the cluster only has a socket.
for ((i = 0; ; i++)); do
  if docker exec "$name-postgres" pg_isready -q -h 127.0.0.1 -U postgres; then break; fi
  ((i < 120)) || fail 'PostgreSQL did not start'
  sleep 0.5
done

# start_server <state> [docker run arguments]: until /health reports <state>.
start_server() {
  local expected=$1 address body state; shift
  docker rm --force "$name-server" >/dev/null 2>&1 || true
  docker run --detach --name "$name-server" --network "$name" --publish 127.0.0.1::2080 \
    --env ENVIRONMENT=dev --env SERVER_NAME=http://127.0.0.1 --env IMAGE_SERVER=http://127.0.0.1 \
    --env WORKERS_COUNT=1 --env "POSTGRES_HOST=$name-postgres" --env POSTGRES_PASSWORD=password \
    "$@" "$name" >/dev/null
  address=$(docker port "$name-server" 2080/tcp)
  for ((i = 0; i < 600; i++)); do
    if body=$(curl --silent --fail --max-time 5 "http://$address/health"); then
      state=$(jq -r .semantic.state <<< "$body")
      if [[ $state == "$expected" ]]; then return; fi
      # The model is still loading.
      [[ $state == unavailable && $expected != disabled ]] || break
    elif [[ $(docker inspect -f '{{.State.Running}}' "$name-server") != true ]]; then
      break
    fi
    sleep 0.2
  done
  docker logs --tail 200 "$name-server" >&2
  fail "search by meaning is '${state:-not served}' instead of '$expected'"
}
in_server() { docker exec "$name-server" "$@"; }
expect_web_user() {
  in_server cat /proc/1/status > "$scratch/status"
  [[ $(grep -cE '^[UG]id:(\s+33){4}$' "$scratch/status") == 2 ]] ||
    fail 'the server does not run as UID 33 and GID 33'
}

start_server disabled
expect_web_user
in_server cat /proc/1/maps > "$scratch/maps"
grep -q '/tentura$' "$scratch/maps" || fail 'PID 1 is not the server'
if grep -E 'statement_encoder|onnxruntime' "$scratch/maps"; then
  fail 'the disabled server loads the native library'
fi
echo 'ok: disabled'

enabled=(--env SEMANTIC_SEARCH_ENABLED=true --env TENTURA_ENCODER_DIR=/models/encoder)
start_server ready "${enabled[@]}" --volume "$TENTURA_ENCODER_DIR:/models/encoder:ro"
expect_web_user
in_server cat /proc/1/maps > "$scratch/maps"
for library in libstatement_encoder.so libonnxruntime.so.1; do
  grep -qE " (/usr)?/lib/$library\$" "$scratch/maps" || fail "/lib/$library is not loaded"
done
in_server cat /proc/1/environ | tr '\0' '\n' > "$scratch/environ"
grep -qx 'ORT_DISABLE_TELEMETRY=1' "$scratch/environ" || fail 'runtime telemetry is not disabled'
if docker exec --user 0 "$name-server" touch /models/encoder/written 2>/dev/null; then
  fail 'the model mount is writable'
fi
start_server degraded "${enabled[@]}"
expect_web_user
echo 'ok: enabled'
