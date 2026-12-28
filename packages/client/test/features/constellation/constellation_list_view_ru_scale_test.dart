import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/constellation/domain/constellation_filters.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../support/phone_surface.dart';
import 'fixtures/constellation_list_surface_fixture.dart';
import 'fixtures/floating_field_test_harness.dart';

void main() {
  group('Field List surfaces in Russian', () {
    for (final size in [kPhoneSurface, ...floatingFieldSurfaces]) {
      for (final brightness in Brightness.values) {
        testWidgets(
          '${size.width.toInt()}×${size.height.toInt()} ${brightness.name} fits at 130% text',
          (tester) async {
            final phone = size == kPhoneSurface;
            const locale = Locale('ru');
            final l10n = lookupL10n(locale);
            await withListSurface(
              tester,
              (cubit) async {
                final empty = find.byKey(
                  const Key('constellation.filter.empty'),
                );
                final cap = find.byKey(
                  const Key('constellation.notice.peers_capped'),
                );
                final proposal = find.text(
                  l10n.personLinkHint(listPrivateName, listContactName),
                );
                expect(cap, findsOneWidget);
                expect(proposal, findsOneWidget);
                expect(MediaQuery.sizeOf(tester.element(cap)), size);
                expect(
                  MediaQuery.textScalerOf(tester.element(cap)).scale(10),
                  13,
                );
                expect(Theme.of(tester.element(cap)).brightness, brightness);
                if (phone) {
                  // The empty-filter banner is map-only. Check it with the same
                  // top chrome, then use the cap notice to enter List view.
                  cubit.setFilterLocation(LocationFilter.hasLocation);
                  await tester.pumpAndSettle();
                  expect(empty, findsOneWidget);
                  expect(tester.takeException(), isNull);
                  final clear = find.byKey(
                    const Key('constellation.filter.clear'),
                  );
                  await tester.ensureVisible(clear);
                  await tester.tap(clear);
                  await tester.pumpAndSettle();
                  expect(empty, findsNothing);
                  final fallback = find.byKey(
                    const Key('constellation.notice.fallback_list'),
                  );
                  await tester.ensureVisible(fallback);
                  await tester.tap(fallback);
                  await tester.pumpAndSettle();
                }
                expect(
                  tester.takeException(),
                  isNull,
                  reason:
                      'The settled List header, cap notice and proposal must fit before scrolling',
                );
                final header = find.byKey(
                  const Key('constellation.text.section.direct'),
                );
                final person = listPerson(listContactId);
                final list = find.byKey(
                  const PageStorageKey<String>('constellation.text.list'),
                );
                final scrollable = find.descendant(
                  of: list,
                  matching: find.byType(Scrollable),
                );
                // At the smallest width the plain-list notice can fill the
                // viewport first; lazy sections only mount when reached.
                await tester.scrollUntilVisible(
                  header,
                  60,
                  scrollable: scrollable,
                );
                await tester.pumpAndSettle();
                expect(tester.widget(header), isA<TenturaSectionHeader>());
                await tester.scrollUntilVisible(
                  person,
                  100,
                  scrollable: scrollable,
                );
                await tester.pumpAndSettle();
                expect(person, findsOneWidget);
                expect(proposal, findsOneWidget);
                expect(cap, findsOneWidget);
                final rows = [
                  listRequest('anna-1'),
                  listRequest('anna-2'),
                  listPost('anna-post'),
                ];
                // Compact and scaled viewports can initially budget fewer
                // satellites. Expand the same person's group before checking
                // how the three rows fit together.
                if (rows.any((row) => row.evaluate().isEmpty)) {
                  final more = find.byKey(
                    const Key('constellation.overflow.$listContactId'),
                  );
                  expect(more, findsOneWidget);
                  await tester.ensureVisible(more);
                  await tester.pumpAndSettle();
                  expect(more.hitTestable(), findsOneWidget);
                  await tester.tap(more);
                  await tester.pumpAndSettle();
                }
                expect(
                  tester.takeException(),
                  isNull,
                  reason:
                      'The full List must fit with the three person rows laid out',
                );
                for (final row in rows) {
                  expect(row, findsOneWidget);
                  await tester.ensureVisible(row);
                  await tester.pumpAndSettle();
                  expect(tester.takeException(), isNull);
                }
                final row = rows.first;
                final title = find.descendant(
                  of: row,
                  matching: find.text('Нужна помощь 1'),
                );
                final meta = find.descendant(
                  of: row,
                  matching: find.text(listRequestMeta(cubit, 'anna-1', l10n)),
                );
                await tester.ensureVisible(title);
                await tester.pumpAndSettle();
                expect(title.hitTestable(), findsOneWidget);
                final rowContext = tester.element(row);
                final titleSize = paintedFieldTextStyle(tester, title).fontSize;
                final metaColor = paintedFieldTextStyle(tester, meta).color;
                final muted = rowContext.tt.textMuted;
                final legacyFill = Theme.of(
                  rowContext,
                ).colorScheme.surfaceContainerHighest;
                final fills = floatingSurfaces(
                  floatingControlSurfaces(row),
                ).map((surface) => surface.fill).toList();
                final currentCard = listPersonCard(listContactId);
                final personCardCount = currentCard.evaluate().length;
                final groupedRows = [
                  for (final row in rows)
                    find
                        .descendant(of: currentCard, matching: row)
                        .evaluate()
                        .length,
                ];
                final dividerCount = find
                    .descendant(of: currentCard, matching: find.byType(Divider))
                    .evaluate()
                    .length;
                final proposalCardCounts = [
                  for (final type in [TenturaTechCard, Card])
                    find
                        .ancestor(of: proposal, matching: find.byType(type))
                        .evaluate()
                        .length,
                ];

                await tester.tap(title);
                await tester.pumpAndSettle();
                expect(
                  find.byKey(const Key('constellation.request_preview')),
                  findsOneWidget,
                );
                expect(tester.takeException(), isNull);

                expect([titleSize, metaColor], [16, muted]);
                expect(fills, isNot(contains(legacyFill)));
                expect(
                  proposalCardCounts,
                  [1, 0],
                  reason: 'The proposal uses one TechCard and no Material Card',
                );
                expect(personCardCount, 1);
                expect(groupedRows, [1, 1, 1]);
                expect(dividerCount, 2);
              },
              size: size,
              locale: locale,
              theme: floatingFieldTheme(brightness),
              textScaler: const TextScaler.linear(1.3),
              capped: true,
              hint: true,
              list: !phone,
            );
          },
        );
      }
    }
  });
}
