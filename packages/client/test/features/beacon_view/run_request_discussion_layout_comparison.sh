#!/usr/bin/env bash
# Manual before/after evidence for the 375x667 Request. Keep the tests and
# generated workspace dependencies identical; only swap the client library.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/../../../../.."
root=$PWD
before=52456be74c38736fd400bc15f3ab20c769b6701e # parent of the initial phone header change
entry=test/features/beacon_view/request_discussion_phone_test.dart
scratch=$(mktemp -d)
trap 'rm -rf -- "$scratch"' EXIT

# No checkout or codegen: use the prepared workspace without changing it.
git archive "$before" packages/client/lib | tar -xf - -C "$scratch"
mkdir "$scratch/.dart_tool"
cp .dart_tool/{package_config.json,package_graph.json,version} "$scratch/.dart_tool/"
ln -s "$root"/{pubspec.yaml,pubspec.lock,analysis_options.yaml,lib} "$scratch/"
for package in "$root"/packages/*; do
  [[ $package == "$root/packages/client" ]] || ln -s "$package" "$scratch/packages/"
done
(
  cd packages/client
  git ls-files --others --ignored --exclude-standard -z lib |
    tar --null -T - -cf - | tar -C "$scratch/packages/client" -xf -
  ln -s "$PWD"/{assets,env,fonts,hook,images,l10n.yaml,pubspec.yaml,analysis_options.yaml,test} "$scratch/packages/client/"
)

echo "Original Request layout: $before"
if (
  cd "$scratch/packages/client"
  "$root/scripts/run_with_test_cleanup.sh" --timeout 5m -- flutter test --no-pub \
    --dart-define=ENV=test --dart-define-from-file=env/test.env \
    --plain-name='photo Discussion gives messages' "$entry"
) 2>&1 | tee "$scratch/before.log"; then
  echo 'The viewport regression did not reproduce on the original layout.' >&2
  exit 1
fi
# A build error, missing fixture or unrelated failure is not a reproduction.
for language in ru en; do
  grep -F "Request $language Size(375.0, 667.0) viewport=" "$scratch/before.log" >/dev/null
done
[[ $(grep -Fc 'The visible message list alone occupies 70%' "$scratch/before.log") == 2 ]]
echo 'Both original message lists failed the height requirement. Testing the current layout:'
scripts/run_tests.sh client-files "$entry"
