#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/../../../../.."

client=packages/client
test_file=test/ui/utils/share_link_outcomes_test.dart
source_file="$client/lib/ui/util/share_link.dart"
scratch=$(mktemp -d)
trap 'rm -rf -- "$scratch"' EXIT

# Before the new APIs exist, bind those cases to the real legacy calls so
# the tests can observe their platform effects and missing return values.
# Normal Flutter discovery uses the direct public bindings in the test file.
if ! rg -q '\bshareLinkWithOutcome\s*\(' "$source_file" ||
   ! rg -q '\bcopyShareLinkWithOutcome\s*\(' "$source_file"; then
  python3 - "$source_file" "$client/$test_file" "$scratch/share_link_outcomes_test.dart" <<'PY'
import re
import sys
from pathlib import Path

source, tests, target = map(Path, sys.argv[1:])
implementation = source.read_text()
suite = tests.read_text()
for legacy in ("shareLink", "copyShareLink"):
    variant = f"{legacy}WithOutcome"
    if not re.search(rf"\b{variant}\s*\(", implementation):
        binding = f"links.{variant},"
        if suite.count(binding) != 1:
            raise SystemExit(f"Expected exactly one test binding for {variant}")
        suite = suite.replace(
            binding,
            f"(context, {{required link, text}}) async {{\n"
            f"  await links.{legacy}(context, link: link, text: text);\n"
            "  return null;\n"
            "},",
        )
target.write_text(suite)
PY
  test_file="$scratch/share_link_outcomes_test.dart"
fi

scripts/run_tests.sh client-files "$test_file" \
  test/features/phantoms/add_person_sheet_lifecycle_test.dart \
  test/l10n/add_person_invitation_catalog_test.dart \
  --no-pub --reporter=expanded \
  --name='^(Share delivery |Invite delivery )'
