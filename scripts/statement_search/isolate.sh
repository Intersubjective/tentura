#!/usr/bin/env bash
# Run the AOT server with search by meaning off and nothing installed, then on
# with the mounted model. Needs Postgres.
set -euo pipefail

encoder=${TENTURA_ENCODER_DIR:-}
[[ ! -d $encoder ]] || encoder=$(realpath "$encoder")
unset TENTURA_ENCODER_DIR
root=$(realpath "$(dirname "$0")/../..")
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT

cd "$root/packages/server"
dart compile exe test/statement_search/encoder_server_probe.dart -o "$scratch/server"
export TENTURA_ENCODER_SMOKE_SERVER="$scratch/server" TENTURA_PG_TESTS_REQUIRED=1
smoke() {
  dart test --reporter expanded -j 1 --plain-name "$1" \
    test/statement_search/encoder_aot_smoke.dart
}

smoke 'Disabled AOT server'
if [[ -z $encoder ]]; then
  echo 'unavailable: set TENTURA_ENCODER_DIR to the mounted model directory' >&2
  exit 3
elif [[ ! -d $encoder ]]; then
  echo "unavailable: TENTURA_ENCODER_DIR is not a directory: $encoder" >&2
  exit 3
fi

cargo build --offline --locked --release --lib \
  --manifest-path "$root/native/statement_encoder/Cargo.toml"
export TENTURA_ENCODER_DIR=$encoder
export TENTURA_ENCODER_SMOKE_LIBRARY="${CARGO_TARGET_DIR:-$root/native/statement_encoder/target}/release/libstatement_encoder.so"
smoke 'Enabled AOT server'
