#!/usr/bin/env bash
# Run the real check first, then prove it rejects invalid upgrade trees.
set -euo pipefail
cd "$(dirname "$0")/.."
check=scripts/check_access_plan_migration_scope.sh
bash "$check"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cp packages/server/lib/data/database/migration/*.dart "$tmp/"

reject() {
  local message
  if message=$(bash "$check" "$tmp" 2>&1) || [[ $message != *"$1"* ]]; then
    echo "Expected rejection for $1, got: $message" >&2
    exit 1
  fi
}

echo '// changed after release' >> "$tmp/m0408.dart"
reject 'Published migration history changed'
cp packages/server/lib/data/database/migration/m0408.dart "$tmp/"
cp "$(grep -l 'CREATE TABLE public.statement_reservation (' "$tmp"/m*.dart)" "$tmp/m9999.dart"
reject 'Migration registry does not match'
sed -i '/^\];$/i\  m9999,' "$tmp/_migrations.dart"
reject 'Expected one new migration'
