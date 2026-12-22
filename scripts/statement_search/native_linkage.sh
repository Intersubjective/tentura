#!/usr/bin/env bash
# Exercise the release artifacts on the server base, not the build host.
set -euo pipefail
source "$(dirname "$0")/native_probe.sh"

base=$(awk '$1 == "FROM" {print $2; exit}' packages/server/Dockerfile.runtime)
if ! docker image inspect "$base" >/dev/null 2>&1; then
  echo "unavailable: docker engine and local image $base are required" >&2
  exit 3
fi
echo "Target base: $base"
contract=docs/plans/statement-search
for file in bundle.json tokenizer.json; do
  if [[ ! -f $TENTURA_ENCODER_DIR/$file ]]; then
    echo "failed: missing $file" >&2
    exit 1
  fi
done

# Link the test harness against the target libc. On newer build hosts even
# optional Rust std functions can otherwise acquire newer GLIBC versions.
container=$(docker create --pull=never --network none "$base") || exit 1
trap 'docker rm "$container" >/dev/null; rm -rf "$scratch"' EXIT
docker cp -L "$container:/lib/x86_64-linux-gnu/libc.so.6" "$scratch/libc.so" || exit 1

# The Rust fixture uses the rlib. Also make the cdylib a required loader
# dependency: unlike LD_PRELOAD, a failed load must prevent the test running.
cargo build "${build_flags[@]}" --lib || exit 1
probe=$(cargo rustc "${build_flags[@]}" --test reference_probe \
  --message-format=json-render-diagnostics -- -L "native=$scratch" \
  -C link-arg=-Wl,--no-as-needed,-l:libstatement_encoder.so |
  jq -er 'select(.target.name == "reference_probe" and .executable) | .executable') || exit 1
release=$(dirname "$(dirname "$probe")")

# Stage only runtime files and synthetic inputs. Keep expected vectors on
# the host, separate from the container's fresh output directory.
inputs="$scratch/inputs"
mkdir -p "$inputs/deps" "$inputs/model" "$scratch/output"
cp "$probe" "$inputs/deps/reference_probe"
cp "$release/libstatement_encoder.so" "$release/libonnxruntime.so.1" "$inputs/"
cp "$contract/policy.json" "$inputs/"
cp "$contract/model/"{manifest,background}.json "$inputs/model/"
jq 'del(.queries[].vector, .passages[].vector, .passages[].mean)' \
  "$contract/model/reference.json" > "$inputs/model/reference.json"

run_probe docker run --rm --pull=never --network none --read-only \
  --user "$(id -u):$(id -g)" \
  -v "$TENTURA_ENCODER_DIR:/model:ro" -v "$inputs:/probe:ro" -v "$scratch/output:/output" \
  -e ORT_DISABLE_TELEMETRY=1 -e LD_BIND_NOW=1 -e TENTURA_ENCODER_DIR=/model \
  -e TEST_ENCODER_INPUT_DIR=/probe/model -e TENTURA_OBSERVED_JSON=/output/observed.json \
  "$base" /probe/deps/reference_probe "${probe_flags[@]}"
bash scripts/statement_search/model_manifest.sh --compare "$scratch/output/observed.json"
