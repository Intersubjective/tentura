#!/usr/bin/env bash
# Build the locked encoder library and stage it with its CPU runtime:
#   native_library.sh [--fetch-runtime] <directory>
# --fetch-runtime installs the pinned ONNX Runtime from PyPI (needs pip).
# Without it build.rs finds the provisioned one. No model files are involved.
set -euo pipefail
fetch=
if [[ ${1:-} == --fetch-runtime ]]; then fetch=1; shift; fi
into=$(realpath "${1:?target directory}")
cd "$(dirname "$0")/../.."

if [[ -n $fetch ]]; then
  version=$(python3 -c 'import json, sys; print(json.load(open(sys.argv[1]))["runtimeVersion"])' \
    docs/plans/statement-search/model/manifest.json)
  runtime=$(mktemp -d)
  trap 'rm -rf "$runtime"' EXIT
  python3 -m pip install --quiet --only-binary=:all: --no-deps \
    --target "$runtime" "onnxruntime==$version"
  export ORT_DYLIB_PATH="$runtime/onnxruntime/capi/libonnxruntime.so.$version"
fi

cargo build --locked --release --lib --manifest-path native/statement_encoder/Cargo.toml
release=${CARGO_TARGET_DIR:-native/statement_encoder/target}/release
cp "$release/libstatement_encoder.so" "$release/libonnxruntime.so.1" "$into/"
