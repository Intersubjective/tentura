#!/usr/bin/env bash
# Offline scorecard of the real encoder and the production ranking on the
# synthetic reference examples. Parity, ranking and rejection of a bad vector
# decide the result. Memory, latency and queue figures are only reported.
set -euo pipefail
source "$(dirname "$0")/native_probe.sh"
export TENTURA_MEASURED_JSON="$scratch/measured.json"

run_probe cargo test "${build_flags[@]}" --test scorecard_probe -- "${probe_flags[@]}"
if [[ -n ${TEST_ENCODER_EVIDENCE_DIR:-} ]]; then
  cp "$TENTURA_OBSERVED_JSON" "$TEST_ENCODER_EVIDENCE_DIR/observed.json"
fi

compare() {
  bash scripts/statement_search/model_manifest.sh --compare "$1"
}
compare "$TENTURA_OBSERVED_JSON"

# The guard must also reject: flip one sign, which leaves the norm unchanged.
jq '(.queries[] | select(.id == "query-nl") | .vector[0]) |= -.' \
  "$TENTURA_OBSERVED_JSON" > "$scratch/bad.json"
if compare "$scratch/bad.json" > "$scratch/bad.log" 2>&1; then
  echo 'bad vector: query-nl accepted'
  echo 'failed: the parity guard accepts a bad vector' >&2
  exit 1
elif ! grep -q '^failed: outside CPU tolerance: query-nl:' "$scratch/bad.log"; then
  cat "$scratch/bad.log" >&2
  exit 1
fi
echo 'bad vector: query-nl rejected'

(cd packages/server && dart tool/reference_scorecard.dart \
  "$TENTURA_OBSERVED_JSON" "$TENTURA_MEASURED_JSON") || exit 1
echo 'scorecard: passed'
