import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_spacing.dart';

void main() {
  test('public spacing sets the compact gutter and shared content gaps', () {
    expect(
      {
        'screenH': TenturaSpacing.screenH,
        'cardPadding': TenturaSpacing.cardPadding,
        'cardGap': TenturaSpacing.cardGap,
        'sectionGap': TenturaSpacing.sectionGap,
        'headingGap': TenturaSpacing.headingGap,
        'rowGap': TenturaSpacing.rowGap,
        'iconTextGap': TenturaSpacing.iconTextGap,
        'metaItemGap': TenturaSpacing.metaItemGap,
        'avatarTextGap': TenturaSpacing.avatarTextGap,
        'photoGap': TenturaSpacing.photoGap,
        'topBarToTitle': TenturaSpacing.topBarToTitle,
      },
      {
        'screenH': 16,
        'cardPadding': 16,
        'cardGap': 12,
        'sectionGap': 24,
        'headingGap': 12,
        'rowGap': 12,
        'iconTextGap': 8,
        'metaItemGap': 12,
        'avatarTextGap': 12,
        'photoGap': 4,
        'topBarToTitle': 4,
      },
    );
  });
}
