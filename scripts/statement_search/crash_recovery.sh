#!/usr/bin/env bash
# Crash the AOT server through its native encoder, and recover it with the
# operator command of the shipped executable. Needs Postgres and cc, no model.
set -euo pipefail

root=$(realpath "$(dirname "$0")/../..")
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT

cd "$root/packages/server"
dart compile exe test/statement_search/encoder_server_probe.dart -o "$scratch/server"
# As Dockerfile_build does.
dart build cli -t bin/tentura.dart -o "$scratch/cli"
export TENTURA_CRASH_SMOKE_SERVER="$scratch/server"
export TENTURA_CRASH_SMOKE_COMMAND="$scratch/cli/bundle/bin/tentura"
export TENTURA_PG_TESTS_REQUIRED=1
dart test --reporter expanded -j 1 test/statement_search/crash_recovery_aot_smoke.dart
