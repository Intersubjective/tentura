#!/usr/bin/env bash
# Opt-in offline model checks. Run under the repository cleanup wrapper.
set -euo pipefail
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

run_target() {
  cargo test --offline --locked --release --manifest-path native/statement_encoder/Cargo.toml \
    --test "$1" -- --ignored --test-threads=1 --show-output | tee "$scratch/result" || exit 1
  grep -Eq '^test result: ok\. [1-9][0-9]* passed;' "$scratch/result" || {
    echo "No passing tests in $1" >&2
    exit 1
  }
}

run_target reference_probe
bash scripts/statement_search/model_manifest.sh --compare "$TENTURA_OBSERVED_JSON"
run_target real_model
run_target resource_limits
