#!/usr/bin/env bash
# Every check of the compiled server: search by meaning off, crashes of the
# encoder and a rollback of the model, then the mounted model and the runtime
# image. Needs Postgres, cc and, for the last two, Docker. Never publishes and
# has no limit on latency.
#
# Usage: runtime_ci.sh [--model-free]
#   --model-free  only the checks that need no model and no Docker
# Exit codes: 0 all checks passed, 1 a check failed, 3 unavailable.
set -euo pipefail
source "$(dirname "$0")/server_smoke.sh"

mode=${1:-mounted}
[[ $# -le 1 && $mode =~ ^(mounted|--model-free)$ ]] || fail 'usage: runtime_ci.sh [--model-free]'

if [[ $mode == mounted ]]; then
  require_encoder
  # Before anything can load the bundle.
  bash "$root/scripts/statement_search/model_manifest.sh" --verify-bundle --bundle "$encoder"
  digest=$(sha256sum < "$root/docs/plans/statement-search/model/manifest.json")
  echo "model_sha256=${digest%% *}"
fi

compile_server
compile_command
disabled_smoke
smoke crash_recovery_aot_smoke.dart
smoke model_rollback_aot_smoke.dart

if [[ $mode == mounted ]]; then
  build_encoder
  # Version 1 of native/statement_encoder/src/ffi.rs is what the server calls.
  abi=$(python3 -c 'import ctypes, sys
print(ctypes.CDLL(sys.argv[1]).statement_encoder_abi_version())' "$TENTURA_ENCODER_SMOKE_LIBRARY")
  [[ $abi == 1 ]] || fail "the encoder library has ABI version $abi instead of 1"
  enabled_smoke
  TENTURA_ENCODER_DIR=$encoder bash "$root/scripts/statement_search/runtime_image.sh"
fi
echo "$mode runtime checks: $executed tests executed, all passed"
