import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon_kind.dart';

import '../../support/phone_surface.dart';
import 'copy_source_picker_test_support.dart';

PickerWire _searchSources() => PickerWire(
  authored: [
    requestSource('Bactive00001', 'Fix the roof'),
    requestSource('Bdraft000001', 'Paint samples', status: BeaconStatus.draft),
  ],
  forwarded: [requestSource('Bother000001', 'Garden tools', authored: false)],
  archived: [requestSource('Barchive0001', 'Old roof')],
);

const _allGroups = {
  'My active': ['Fix the roof'],
  'Drafts': ['Paint samples'],
  'From others': ['Garden tools'],
  'Archive': ['Old roof'],
};

void main() {
  testWidgets('source groups are ordered and empty groups are omitted', (
    tester,
  ) async {
    await withPicker(tester, BeaconKind.request, _searchSources(), (
      host,
    ) async {
      await host.open();
      await waitForPicker(tester, find.text('Old roof'));
      expectPickerGroups(tester, _allGroups);
    });
    await withPicker(
      tester,
      BeaconKind.request,
      PickerWire(
        authored: [
          requestSource('Bdraft000001', 'A draft', status: BeaconStatus.draft),
        ],
        archived: [requestSource('Barchive0001', 'Past work')],
      ),
      (host) async {
        await host.open();
        await waitForPicker(tester, find.text('Past work'));
        expectPickerGroups(tester, {
          'Drafts': ['A draft'],
          'Archive': ['Past work'],
        });
      },
    );
  });

  testWidgets(
    'search trims spaces, ignores case and restores groups when cleared',
    (
      tester,
    ) async {
      await withPicker(tester, BeaconKind.request, _searchSources(), (
        host,
      ) async {
        await host.open();
        await waitForPicker(tester, find.text('Old roof'));
        await typePickerSearch(tester, ' ROOF ');
        expectPickerGroups(tester, {
          'My active': ['Fix the roof'],
          'Archive': ['Old roof'],
        });
        expect(find.text('Paint samples'), findsNothing);
        expect(find.text('Garden tools'), findsNothing);
        await typePickerSearch(tester, 'fix');
        expectPickerGroups(tester, {
          'My active': ['Fix the roof'],
        });
        expect(find.text('Old roof'), findsNothing);
        expect(find.text('Paint samples'), findsNothing);
        expect(find.text('Garden tools'), findsNothing);
        await typePickerSearch(tester, '');
        expectPickerGroups(tester, _allGroups);
      });
    },
  );

  for (final (kind, label) in [
    (BeaconKind.request, 'Requests'),
    (BeaconKind.post, 'Posts'),
  ]) {
    testWidgets(
      'no $label shows a kind-specific empty state without search or groups',
      (
        tester,
      ) async {
        final wire = kind == BeaconKind.request
            ? PickerWire(
                archived: [
                  requestSource(
                    'Bpost0000001',
                    'Not a Request',
                    kind: BeaconKind.post,
                  ),
                ],
              )
            : PickerWire(
                authored: [requestSource('Brequest0001', 'Not a Post')],
              );
        await withPicker(tester, kind, wire, (host) async {
          await host.open();
          final empty = find.byType(TenturaEmptyState);
          await waitForPicker(tester, empty);
          // Match the kind inside the empty state, not the sheet heading.
          expect(
            find.descendant(
              of: empty,
              matching: find.textContaining(
                RegExp('\\b$label\\b', caseSensitive: false),
              ),
            ),
            findsWidgets,
          );
          expectPickerGroups(tester, {});
          expect(pickerSearch, findsNothing);
          expect(find.text(enNothingFound), findsNothing);
        });
      },
    );
  }

  for (final (locale, noMatch, headers) in [
    (const Locale('en'), enNothingFound, enHeaders),
    (const Locale('ru'), ruNothingFound, ruHeaders),
  ]) {
    testWidgets(
      'search ignores descriptions and author names and retains the query in ${locale.languageCode}',
      (
        tester,
      ) async {
        await withPicker(tester, BeaconKind.request, _searchSources(), (
          host,
        ) async {
          await host.open();
          await waitForPicker(tester, find.text('Fix the roof'));
          // These strings exist on the wire, but neither is a visible title.
          for (final query in ['Full description', 'Other author']) {
            await typePickerSearch(tester, query);
            expect(find.text(noMatch), findsOneWidget);
            expectPickerGroups(tester, {}, headers: headers);
            for (final title in _allGroups.values.expand((rows) => rows)) {
              expect(find.text(title), findsNothing);
            }
            expect(
              tester.widget<EditableText>(pickerSearch).controller.text,
              query,
            );
          }
        }, locale: locale);
      },
    );
  }

  testWidgets(
    'Russian phone layout keeps search, group labels and long titles usable',
    (
      tester,
    ) async {
      await usePhoneSurface(tester);
      final titles = [
        for (final prefix in [
          'Починить',
          'Подготовить',
          'Обсудить',
          'Вспомнить',
        ])
          '$prefix: ${List.filled(9, 'Длинное название для проверки узкого экрана').join(' ')}',
      ];
      final wire = PickerWire(
        authored: [
          requestSource('Bactive00001', titles[0]),
          requestSource('Bdraft000001', titles[1], status: BeaconStatus.draft),
        ],
        forwarded: [requestSource('Bother000001', titles[2], authored: false)],
        archived: [requestSource('Barchive0001', titles[3])],
      );
      await withPicker(tester, BeaconKind.request, wire, (host) async {
        await host.open();
        await waitForPicker(tester, find.text(ruHeaders.first));
        final searchBounds = tester.getRect(pickerSearch);
        expect(
          (Offset.zero & kPhoneSurface).contains(searchBounds.center),
          isTrue,
        );
        expect(pickerSearch.hitTestable(), findsOneWidget);
        final scroll = find.byWidgetPredicate(
          (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
        );
        for (var i = 0; i < ruHeaders.length; i++) {
          for (final target in [
            find.text(ruHeaders[i]),
            find.text(titles[i]),
          ]) {
            if (target.evaluate().isEmpty) {
              await tester.scrollUntilVisible(
                target,
                100,
                scrollable: scroll.first,
              );
            } else {
              await tester.ensureVisible(target);
            }
            await tester.pumpAndSettle();
            expect(target.hitTestable(), findsOneWidget);
            final bounds = tester.getRect(target);
            expect(bounds.left, greaterThanOrEqualTo(0));
            expect(bounds.right, lessThanOrEqualTo(kPhoneSurface.width));
          }
        }
        expect(tester.takeException(), isNull);
      }, locale: const Locale('ru'));
    },
  );
}
