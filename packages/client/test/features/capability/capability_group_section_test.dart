import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/capability/capability_group.dart';
import 'package:tentura/domain/capability/capability_tag.dart';
import 'package:tentura/features/capability/ui/widget/capability_group_section.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';

import '../../support/phone_surface.dart';

void main() {
  testWidgets('a standalone expanded group reports enabling Transport once', (
    tester,
  ) async {
    await usePhoneSurface(tester);
    final toggles = <({String slug, bool selected})>[];
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('ru'),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        theme: TenturaTheme.light(),
        home: Scaffold(
          body: CapabilityGroupSection(
            group: CapabilityGroup.logistics,
            tags: CapabilityTag.values
                .where((tag) => tag.group == CapabilityGroup.logistics)
                .toList(),
            selectedSlugs: const {},
            initiallyExpanded: true,
            onToggle: (slug, selected) =>
                toggles.add((slug: slug, selected: selected)),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final transport = find.byKey(
      TestIds.key(TestIds.capabilityChip('transport')),
    );
    expect(tester.widget<FilterChip>(transport).selected, isFalse);
    expect(toggles, isEmpty);

    await tester.tap(transport);
    await tester.pumpAndSettle();

    expect(toggles, [(slug: 'transport', selected: true)]);
  });
}
