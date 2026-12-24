#!/usr/bin/env bash
# Opt-in offline model checks. Run under the repository cleanup wrapper.
set -euo pipefail
source "$(dirname "$0")/native_probe.sh"

run_target() {
  run_probe cargo test "${build_flags[@]}" --test "$1" -- "${probe_flags[@]}"
}

run_target reference_probe
bash scripts/statement_search/model_manifest.sh --compare "$TENTURA_OBSERVED_JSON"
run_target real_model
run_target resource_limits
