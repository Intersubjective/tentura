#!/usr/bin/env bash
# Offline comparison of keyword search, search by meaning and their fusion, on
# the synthetic fixtures or on a consented corpus. See "Evaluate relevance" in
# docs/plans/statement-search/README.md.
#
# Usage: relevance.sh [--corpus FILE [--judgments FILE] [--result FILE]] [--out DIR]
# Exit codes: 0 passed, 1 mismatch or bad data, 3 unavailable prerequisite.
set -euo pipefail

usage() {
  echo 'usage: relevance.sh [--corpus FILE [--judgments FILE] [--result FILE]] [--out DIR]' >&2
  exit 1
}
corpus= judgments= result= out=
while (($#)); do
  [[ $1 =~ ^--(corpus|judgments|result|out)$ && -n ${2:-} ]] || usage
  # The shared setup below changes the directory.
  printf -v "${1#--}" %s "$(realpath -m -- "$2")"
  shift 2
done
[[ -n $corpus || -z $judgments$result ]] || usage
source "$(dirname "$0")/native_probe.sh"
export TENTURA_EVALUATION_JSON="$scratch/evaluation.json"

# The files hold texts of the corpus, so they are for this user only.
relevance() (
  umask 077
  cd packages/server
  dart tool/relevance.dart "$@"
)

relevance prepare "$corpus" "$result" "$out" "$TENTURA_EVALUATION_JSON" || exit 1
bash scripts/statement_search/model_manifest.sh --verify-bundle
run_probe cargo test --quiet "${build_flags[@]}" --test relevance_probe -- "${probe_flags[@]}"
relevance evaluate "$corpus" "$judgments" "$out" "$TENTURA_OBSERVED_JSON" || exit 1
