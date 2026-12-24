#!/usr/bin/env bash
# Exercise the real shadow suite with a launcher that can start the outer test
# run but is not an SDK executable that the test itself can use.
set -euo pipefail
cd "$(dirname "$0")/.."
export SHADOW_TEST_REAL_FLUTTER="$(type -P flutter)"
shim_dir="$(mktemp -d)"
trap 'rm -rf "$shim_dir"' EXIT
cat > "$shim_dir/flutter" <<'SHIM'
#!/usr/bin/env bash
if [[ ${SHADOW_TEST_INSIDE_FLUTTER:-0} == 1 ]]; then
  echo 'The floating shadow test tried to launch Flutter via the PATH shim' >&2
  exit 78
fi
export SHADOW_TEST_INSIDE_FLUTTER=1
exec "$SHADOW_TEST_REAL_FLUTTER" "$@"
SHIM
chmod +x "$shim_dir/flutter"
PATH="$shim_dir:$PATH" scripts/run_tests.sh client-files test/design_system/tentura_shadows_test.dart
