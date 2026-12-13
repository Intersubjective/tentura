#!/usr/bin/env bash
# Rebuild the web artifacts that embed the patched engine implementation.
set -euo pipefail

cache=$(realpath "$1")
web="$cache/flutter_web_sdk"
sdk="$cache/dart-sdk"
patch="$(dirname "$(realpath "$0")")/flutter-web-semantics-detachment.patch"
if ! git -C "$web" apply --no-index --reverse --check "$patch" 2>/dev/null; then
  git -C "$web" apply --no-index "$patch"
fi

libraries=(--multi-root-scheme org-dartlang-sdk
  --multi-root "file://$web" --multi-root "file://$cache"
  --libraries-file org-dartlang-sdk:///libraries.json)
compile() {
  local compiler="$1"
  shift
  "$sdk/bin/dartaotruntime" "$sdk/bin/snapshots/${compiler}_aot.dart.snapshot" \
    "${libraries[@]}" "$@"
}

# Match the pinned engine's web_sdk/BUILD.gn. The public API did not change,
# so the DDC outline can stay as shipped; only implementations need rebuilding.
for modules in amd ddc; do
  bundle=amd
  flags=()
  if [[ "$modules" == ddc ]]; then
    bundle=ddcLibraryBundle
    flags=(--canary)
  fi
  compile dartdevc --compile-sdk dart:core dart:ui dart:ui_web dart:_engine \
    dart:_skwasm_stub dart:_web_locale_keymap --no-summarize \
    --multi-root-output-path "$cache/" --inline-source-map -DFLUTTER_WEB_USE_SKIA=true \
    --modules "$modules" "${flags[@]}" -o "$web/kernel/$bundle-canvaskit/dart_sdk.js"
done

for target in dart2js dart2wasm; do
  skwasm=_skwasm_stub
  if [[ "$target" == dart2wasm ]]; then skwasm=_skwasm_impl; fi
  compile kernel_worker --no-summary-only --null-environment --target "$target" \
    --output "$web/kernel/${target}_platform.dill" --source dart:core \
    --source dart:ui --source dart:ui_web --source dart:_engine \
    --source "dart:$skwasm" --source dart:_web_locale_keymap
done
