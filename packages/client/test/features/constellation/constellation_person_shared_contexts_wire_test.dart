import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:tentura/features/constellation/data/repository/constellation_person_field_items_repository.dart';
import 'package:tentura/features/constellation/domain/use_case/constellation_person_field_items_case.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_cubit.dart';
import 'package:tentura/features/profile_view/data/repository/person_shared_context_repository.dart';
import 'package:tentura/features/profile_view/domain/port/person_shared_context_port.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';

import '../../support/fake_app_navigator.dart';
import '../../support/phone_surface.dart';
import '../../support/remote_wire_harness.dart';
import '../../support/search_field_expectations.dart';
import '../../support/typography_expectations.dart';
import 'fixtures/constellation_reference_fixture.dart';

void main() {
  setUpAll(loadBundledBodyFont);
  _testPersonItemsSearch();
  testWidgets(
    'opening a person reads only shared and authored work and opens off-map shared work in detail',
    (tester) async {
      final navigator = registerFakeAppNavigator();
      final sent = <WireSent>[];
      const id = 'Boffmap000001';
      const title = 'Restore the orchard';
      await withRemoteWire(
        {
          'PersonSharedContexts': {
            '__typename': 'query_root',
            'personSharedContexts': [
              {
                '__typename': 'v2_PersonSharedContext',
                'beaconId': id,
                'title': title,
              },
            ],
          },
          'PersonFieldItems': {
            '__typename': 'query_root',
            'personFieldItems': {
              '__typename': 'v2_PersonFieldItemsPage',
              'items': [
                {
                  '__typename': 'v2_PersonFieldItem',
                  'id': 'Bauthored0001',
                  'kind': 0,
                  'authorId': 'am',
                  'title': 'Carry chairs',
                  'rootExcerpt': '',
                  'status': 0,
                  'hidden': false,
                  'canHide': true,
                  'lastActivityAt': '2026-11-05T12:00:00Z',
                  'expiresAt': null,
                },
              ],
              'counts': {
                '__typename': 'v2_PersonFieldCounts',
                'active': 1,
                'closed': 0,
                'hidden': 0,
              },
              'nextCursor': null,
            },
          },
        },
        sent,
        (remote) async {
          GetIt.I.registerSingleton<PersonSharedContextPort>(
            PersonSharedContextRepository(remote),
          );
          addTearDown(() => GetIt.I.unregister<PersonSharedContextPort>());
          final cubit = ConstellationCubit(
            case_: constellationCaseForField(constellationReferenceField()),
            viewer: kRefEgo,
            personFieldItemsCase: ConstellationPersonFieldItemsCase(
              ConstellationPersonFieldItemsRepository(remote),
            ),
          );
          addTearDown(cubit.close);
          await cubit.stream.firstWhere((s) => s.status is StateIsSuccess);
          await pumpConstellationBody(
            tester,
            cubit,
            size: const Size(1280, 800),
            locale: const Locale('en'),
            disableAnimations: true,
          );
          expect(cubit.requestById(id), isNull);
          expect(cubit.postById(id), isNull);
          expect(sent, isEmpty);
          await tester.tap(
            find.byKey(TestIds.key(TestIds.graphNode('am'))).hitTestable(),
          );
          await tester.pumpAndSettle();
          expect(find.text('Carry chairs'), findsOneWidget);
          expect(
            sent.map((s) => s.operationName),
            unorderedEquals(['PersonSharedContexts', 'PersonFieldItems']),
          );
          expect(
            sent
                .singleWhere((s) => s.operationName == 'PersonSharedContexts')
                .variables['userId'],
            'am',
          );
          expect(
            sent
                .singleWhere((s) => s.operationName == 'PersonFieldItems')
                .variables['personId'],
            'am',
          );
          final panel = find.byKey(
            TestIds.key(TestIds.graphPersonContextPanel),
          );
          final shared = find.descendant(
            of: panel,
            matching: find.byKey(
              const Key('constellation.person_items.row.$id'),
            ),
          );
          expect(shared, findsOneWidget);
          expect(
            find.descendant(of: panel, matching: find.text(title)),
            findsOneWidget,
          );
          expect(
            tester.getBottomLeft(shared).dy,
            lessThan(tester.getTopLeft(find.text('Carry chairs')).dy),
          );
          await tester.ensureVisible(shared);
          await tester.pumpAndSettle();
          await tester.tap(shared.hitTestable());
          await tester.pumpAndSettle();
          expect(navigator.named('openBeacon').map((call) => call.args['id']), [
            id,
          ]);
          expect(
            find.byKey(const Key('constellation.request_preview')),
            findsNothing,
          );
          expect(
            find.byKey(const Key('constellation.post_preview')),
            findsNothing,
          );
          expect(panel, findsOneWidget);
        },
      );
    },
  );
}

const _japaneseComposition = ['へ', 'へる', 'へるぱ', 'へるぱー'];
const _desktop = Size(1440, 900);
const _en = Locale('en');
const _ru = Locale('ru');
const _unfilteredTitle = 'Carry chairs';
const _filteredTitle = 'Bring a ladder';

Map<String, dynamic> _personItemsResponse({required bool filtered}) => {
  '__typename': 'query_root',
  'personFieldItems': {
    '__typename': 'v2_PersonFieldItemsPage',
    'items': [
      {
        '__typename': 'v2_PersonFieldItem',
        'id': filtered ? 'Bfiltered0001' : 'Bauthored0001',
        'kind': 0,
        'authorId': 'am',
        'title': filtered ? _filteredTitle : _unfilteredTitle,
        'rootExcerpt': '',
        'status': 1,
        'hidden': false,
        'canHide': true,
        'lastActivityAt': '2026-11-05T12:00:00Z',
        'expiresAt': null,
      },
    ],
    'counts': {
      '__typename': 'v2_PersonFieldCounts',
      'active': 0,
      'closed': 1,
      'hidden': 0,
    },
    'nextCursor': null,
  },
};

void _testPersonItemsSearch() {
  group('Field person panel IME search', () {
    for (final (label, size, locale, composing, commit) in const [
      ('desktop EN Japanese', _desktop, _en, _japaneseComposition, 'ヘルパー'),
      ('desktop EN Latin', _desktop, _en, ['h', 'he', 'hel', 'help'], 'help'),
      ('phone EN Japanese', kPhoneSurface, _en, _japaneseComposition, 'ヘルパー'),
      ('phone RU Japanese', kPhoneSurface, _ru, _japaneseComposition, 'ヘルパー'),
    ]) {
      testWidgets(
        '$label: only committed text filters the selected tab; Clear restores it',
        (
          tester,
        ) async {
          final sent = <WireSent>[];
          List<WireSent> itemReads() => sent
              .where((request) => request.operationName == 'PersonFieldItems')
              .toList();
          await withRemoteWire(
            const {},
            sent,
            responseFor: (request) async {
              return _personItemsResponse(
                filtered: request.variables['query'] == commit,
              );
            },
            (remote) async {
              final cubit = ConstellationCubit(
                case_: constellationCaseForField(constellationReferenceField()),
                viewer: kRefEgo,
                personFieldItemsCase: ConstellationPersonFieldItemsCase(
                  ConstellationPersonFieldItemsRepository(remote),
                ),
              );
              addTearDown(cubit.close);
              await cubit.stream.firstWhere((s) => s.status is StateIsSuccess);
              await pumpConstellationBody(
                tester,
                cubit,
                size: size,
                locale: locale,
                disableAnimations: true,
              );
              await tester.tap(
                find.byKey(TestIds.key(TestIds.graphNode('am'))).hitTestable(),
              );
              await tester.pumpAndSettle();
              final panel = find.byKey(
                TestIds.key(TestIds.graphPersonContextPanel),
              );
              Finder inPanel(Finder match) => find.descendant(
                of: panel,
                matching: match,
              );
              final closed = inPanel(
                find.byKey(const Key('constellation.person_items.tab.closed')),
              );
              await tester.ensureVisible(closed);
              await tester.pumpAndSettle();
              await tester.tap(closed.hitTestable());
              await tester.pumpAndSettle();
              final beforeTyping = itemReads().length;
              expect(itemReads().last.variables['bucket'], 'closed');
              final unfiltered = inPanel(find.text(_unfilteredTitle));
              expect(unfiltered, findsOneWidget);

              final field = inPanel(
                find.byKey(TestIds.key(TestIds.constellationPersonItemsSearch)),
              );
              await tester.ensureVisible(field);
              await tester.pumpAndSettle();
              expect(searchEditable(field).hitTestable(), findsOneWidget);
              final clear = SearchClearJourney(
                tester,
                field,
                label: lookupL10n(locale).capabilitySearchClear,
              );
              await tester.showKeyboard(field);
              TextEditingValue currentValue() => tester
                  .widget<EditableText>(searchEditable(field))
                  .controller
                  .value;
              void deliver(String text, TextRange range) {
                tester.testTextInput.updateEditingValue(
                  TextEditingValue(
                    text: text,
                    selection: TextSelection.collapsed(offset: text.length),
                    composing: range,
                  ),
                );
              }

              for (final text in composing) {
                final range = TextRange(start: 0, end: text.length);
                deliver(text, range);
                await tester.pump();
                expect(currentValue().text, text);
                expect(currentValue().composing, range);
                await tester.pump(const Duration(milliseconds: 350));
                expect(currentValue().text, text);
                expect(currentValue().composing, range);
                expect(
                  itemReads(),
                  hasLength(beforeTyping),
                  reason: 'composing $text',
                );
              }

              deliver(commit, TextRange.empty);
              await tester.pump();
              expect(currentValue().text, commit);
              expect(currentValue().composing, TextRange.empty);
              await tester.pump(const Duration(milliseconds: 299));
              expect(itemReads(), hasLength(beforeTyping));
              await tester.pump(const Duration(milliseconds: 51));
              await tester.pumpAndSettle();
              expect(currentValue().text, commit);
              expect(currentValue().composing, TextRange.empty);
              expect(itemReads(), hasLength(beforeTyping + 1));
              expect(itemReads().last.variables, containsPair('query', commit));
              expect(
                itemReads().last.variables,
                containsPair('personId', 'am'),
              );
              expect(
                itemReads().last.variables,
                containsPair('bucket', 'closed'),
              );
              final filtered = inPanel(find.text(_filteredTitle));
              await tester.ensureVisible(filtered);
              await tester.pumpAndSettle();
              expect(filtered.hitTestable(), findsOneWidget);
              expect(unfiltered, findsNothing);

              await tester.ensureVisible(field);
              await tester.pumpAndSettle();
              await clear.tap();
              await tester.pump(const Duration(milliseconds: 350));
              await tester.pumpAndSettle();
              expect(currentValue().text, isEmpty);
              expect(itemReads(), hasLength(beforeTyping + 2));
              final reset = itemReads().last.variables;
              // The repository serializes an empty search as an absent/null query.
              expect(reset['query'] ?? '', isEmpty);
              expect(reset, containsPair('personId', 'am'));
              expect(reset, containsPair('bucket', 'closed'));
              await tester.ensureVisible(unfiltered);
              await tester.pumpAndSettle();
              expect(unfiltered.hitTestable(), findsOneWidget);
              expect(filtered, findsNothing);
              expect(itemReads(), hasLength(beforeTyping + 2));
              expect(tester.takeException(), isNull);
              clear.expectReset();
            },
          );
        },
      );
    }
  });
}
