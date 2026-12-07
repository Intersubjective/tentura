import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_radii.dart';
import 'package:tentura/design_system/tentura_tokens.dart';

void main() {
  test('public radii shape surfaces, controls, avatars and accents', () {
    expect(
      {
        'card': TenturaRadii.card,
        'cardDense': TenturaRadii.cardDense,
        'pane': TenturaRadii.pane,
        'inset': TenturaRadii.inset,
        'thumbnail': TenturaRadii.thumbnail,
        'photoInner': TenturaRadii.photoInner,
        'filterChip': TenturaRadii.filterChip,
        'tag': TenturaRadii.tag,
        'pill': TenturaRadii.pill,
        'button': TenturaRadii.button,
        'avatar': TenturaRadii.avatar,
        'accentBar': TenturaRadii.accentBar,
        'light.cardRadius': TenturaTokens.light.cardRadius,
        'light.buttonRadius': TenturaTokens.light.buttonRadius,
      },
      {
        'card': 24,
        'cardDense': 16,
        'pane': 28,
        'inset': 16,
        'thumbnail': 12,
        'photoInner': 4,
        'filterChip': 8,
        'tag': 8,
        'pill': 999,
        'button': 999,
        'avatar': 999,
        'accentBar': 4,
        'light.cardRadius': 24,
        'light.buttonRadius': 999,
      },
    );
    expect(TenturaRadii.cardDense, TenturaRadii.inset);
  });
}
