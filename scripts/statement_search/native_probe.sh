#!/usr/bin/env bash
# Shared setup for the offline host and target probes. Source from either CLI.
if [[ -z ${TENTURA_ENCODER_DIR:-} || ! -d $TENTURA_ENCODER_DIR ]]; then
  echo 'unavailable: set TENTURA_ENCODER_DIR to the mounted model directory' >&2
  exit 3
fi
# Cargo runs integration tests in the package directory.
TENTURA_ENCODER_DIR=$(realpath "$TENTURA_ENCODER_DIR")
export TENTURA_ENCODER_DIR
cd "$(dirname "$0")/../.."
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
export TENTURA_OBSERVED_JSON="$scratch/observed.json"

build_flags=(--offline --locked --release --manifest-path native/statement_encoder/Cargo.toml)
probe_flags=(--ignored --test-threads=1 --show-output)

run_probe() {
  "$@" | tee "$scratch/result" || exit 1
  grep -Eq '^test result: ok\. [1-9][0-9]* passed;' "$scratch/result" || {
    echo 'No passing native tests' >&2
    exit 1
  }
}
