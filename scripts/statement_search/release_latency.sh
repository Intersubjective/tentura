#!/usr/bin/env bash
# Report the latency of Field search on the AOT server with the mounted model.
# Release evidence for an idle machine, without a limit: no gate runs it.
# Needs Postgres. Exit codes: 0 measured, 1 failed, 3 unavailable.
set -euo pipefail
source "$(dirname "$0")/server_smoke.sh"

require_encoder
compile_server
build_encoder
# The cleanup wrapper leaves out tests tagged `timing` unless told otherwise.
TENTURA_TEST_TIMING_SWEEP=1 TENTURA_ENCODER_DIR=$encoder \
  smoke field_search_latency_release.dart
