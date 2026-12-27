#!/usr/bin/env bash
# Shared setup for the checks of the compiled server: source it. It works in
# packages/server, needs Postgres, and keeps the model directory in $encoder,
# not in the environment, until a check asks for it.
encoder=${TENTURA_ENCODER_DIR:-}
[[ ! -d $encoder ]] || encoder=$(realpath "$encoder")
unset TENTURA_ENCODER_DIR
root=$(realpath "$(dirname "${BASH_SOURCE[0]}")/../..")
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
export TENTURA_PG_TESTS_REQUIRED=1
cd "$root/packages/server"

fail() { echo "failed: $*" >&2; exit 1; }

require_encoder() {
  if [[ -z $encoder ]]; then
    echo 'unavailable: set TENTURA_ENCODER_DIR to the mounted model directory' >&2
    exit 3
  elif [[ ! -d $encoder ]]; then
    echo "unavailable: TENTURA_ENCODER_DIR is not a directory: $encoder" >&2
    exit 3
  fi
}

compile_server() {
  dart compile exe test/statement_search/encoder_server_probe.dart -o "$scratch/server"
  export TENTURA_ENCODER_SMOKE_SERVER="$scratch/server" TENTURA_CRASH_SMOKE_SERVER="$scratch/server"
}

# The operator command of the shipped executable, built as Dockerfile_build does.
compile_command() {
  dart build cli -t bin/tentura.dart -o "$scratch/cli"
  export TENTURA_CRASH_SMOKE_COMMAND="$scratch/cli/bundle/bin/tentura"
}

build_encoder() {
  cargo build --offline --locked --release --lib \
    --manifest-path "$root/native/statement_encoder/Cargo.toml"
  export TENTURA_ENCODER_SMOKE_LIBRARY="${CARGO_TARGET_DIR:-$root/native/statement_encoder/target}/release/libstatement_encoder.so"
}

# smoke <file> [dart test arguments]: adds the tests that ran to $executed.
executed=0
smoke() {
  local file=$1 count; shift
  dart test --reporter expanded --file-reporter "json:$scratch/report.json" -j 1 "$@" \
    "test/statement_search/$file" || fail "$file $*"
  count=$(jq -s 'map(select(.type == "testDone" and (.hidden or .skipped | not))) | length' \
    "$scratch/report.json")
  ((count > 0)) || fail "$file $*: no test ran"
  executed=$((executed + count))
}

disabled_smoke() { smoke encoder_aot_smoke.dart --plain-name 'Disabled AOT server'; }
enabled_smoke() {
  TENTURA_ENCODER_DIR=$encoder smoke encoder_aot_smoke.dart --plain-name 'Enabled AOT server'
}
