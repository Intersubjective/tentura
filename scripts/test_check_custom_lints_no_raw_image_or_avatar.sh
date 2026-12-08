#!/usr/bin/env bash
# Analyze a scratch Flutter client with the real Tentura plugin and lint gate.
set -euo pipefail

repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
root="$(mktemp -d)"
trap 'rm -rf "$root"' EXIT

package=packages/client
rule=no_raw_image_or_avatar_in_features
client="$root/$package"
mkdir -p "$root/scripts" "$client/lib/ui/l10n" "$client/lib/app/router" \
  "$client/lib/features/example" "$client/lib/design_system"
cp "$repo/scripts/check-custom-lints.sh" "$root/scripts/"
cp "$repo/analysis_options.yaml" "$root/"
cp "$repo/$package/analysis_options.yaml" "$client/"
ln -s "$repo/packages/tentura_lints" "$root/packages/tentura_lints"
: >"$root/scripts/custom-lint-baseline.txt"
# The gate checks for these outputs before running the analyzer. The fixture
# has no generated dependencies.
touch "$client/lib/ui/l10n/l10n.dart" "$client/lib/app/router/root_router.gr.dart"

cat >"$client/pubspec.yaml" <<'YAML'
name: tentura_image_lint_fixture
environment:
  sdk: ^3.12.0
dependencies:
  flutter:
    sdk: flutter
dev_dependencies:
  bloc_lint: ^0.4.1
  flutter_lints: ^6.0.0
  very_good_analysis: ^10.3.0
YAML

feature=lib/features/example/raw_images.dart
cat >"$client/$feature" <<'DART'
import 'package:flutter/material.dart' as m;
import 'dart:typed_data';

const url = 'https://example.test/image';

m.Image rawPhoto() => m.Image.network(url); // expect lint
m.ImageProvider rawProvider() => const m.NetworkImage(url); // expect lint
m.CircleAvatar rawAvatar() => const m.CircleAvatar(); // expect lint
m.FadeInImage fadedPhoto() =>
    m.FadeInImage.assetNetwork(placeholder: 'placeholder.png', image: url); // expect lint
m.FadeInImage memoryPlaceholder(Uint8List bytes) =>
    m.FadeInImage.memoryNetwork(placeholder: bytes, image: url); // expect lint
m.Image asset() => m.Image.asset('local.png');

class BaseDisc extends m.CircleAvatar {
  const BaseDisc({super.key});
}

class FeatureDisc extends BaseDisc {
  const FeatureDisc.small({super.key});
}

m.Widget indirectAvatar() => const FeatureDisc.small(); // expect lint

class RemotePhoto extends m.Image {
  RemotePhoto.fromUrl({super.key}) : super.network(url);
  RemotePhoto.fromAsset({super.key}) : super.asset('local.png');
}

m.Image indirectPhoto() => RemotePhoto.fromUrl(); // expect lint
m.Image indirectAsset() => RemotePhoto.fromAsset();

class CircleAvatar extends m.StatelessWidget {
  const CircleAvatar({super.key});

  @override
  m.Widget build(m.BuildContext context) => const m.SizedBox();
}

class Image extends CircleAvatar {
  const Image.network({super.key});
}

Object NetworkImage(String value) => value;
List<Object> unrelated() => [const Image.network(), NetworkImage(url)];
DART

avatar="import 'package:flutter/material.dart';"
avatar="$avatar"$'\nconst avatar = CircleAvatar();\n'
for file in design_system/example.dart ui/widget/beacon_image.dart \
  ui/widget/beacon_image_gallery.dart ui/widget/tentura_fullscreen_image_viewer.dart \
  features/phantoms/ui/widget/private_person_avatar.dart app/example.dart; do
  mkdir -p "$client/lib/${file%/*}"
  printf '%s' "$avatar" >"$client/lib/$file"
done
shared=lib/ui/raw_avatar.dart
printf "%s\n%s\n" "import 'package:flutter/material.dart';" \
  'const avatar = CircleAvatar(); // expect lint' >"$client/$shared"

field=lib/features/graph/ui/widget/graph_node_widget.dart
mkdir -p "$client/${field%/*}"
cat >"$client/$field" <<'DART'
import 'package:flutter/material.dart';

class GraphNodeWidget {
  Widget deletedNode() => const CircleAvatar();
  Widget lockedNode() => const CircleAvatar();
  Widget draftNode() => const CircleAvatar();
  Widget plainNode() => const CircleAvatar();
}

Widget otherAvatar() => const CircleAvatar(); // expect lint
DART

for layer in presence_halo field_new_ring node_ring; do
  case "$layer" in
    presence_halo) declaration=ConstellationPresenceHaloSwatch ;;
    field_new_ring) declaration=ConstellationFieldNewRingSwatch ;;
    node_ring) declaration=ConstellationTrustBadgeSwatch ;;
  esac
  directory="$client/lib/features/constellation/ui/widget"
  mkdir -p "$directory"
  cat >"$directory/constellation_${layer}_layer.dart" <<DART
import 'package:flutter/material.dart';

class $declaration {
  Widget build() => const CircleAvatar();
}
DART
done

(cd "$client" && flutter pub get --offline)

output="$root/gate.log"
status=0
env -u TENTURA_ANALYZER_OUTPUT -u TENTURA_ANALYZER_STATUS \
  bash "$root/scripts/check-custom-lints.sh" "$package" >"$output" 2>&1 || status=$?
cat "$output"
if [[ "$status" != 1 ]] || ! grep -Fxq "$rule is over its baseline (9 > 0). Current locations:" "$output"; then
  echo "Expected the lint gate to reject nine raw image or avatar calls (exit $status)." >&2
  exit 1
fi

diff -u \
  <(cd "$client" && awk '/\/\/ expect lint/ { print FILENAME ":" FNR }' "$feature" "$field" "$shared" | sort) \
  <(sed -nE "s/^ *info - ([^:]+:[0-9]+):[0-9]+ - .* - $rule$/\1/p" "$output" | sort)
