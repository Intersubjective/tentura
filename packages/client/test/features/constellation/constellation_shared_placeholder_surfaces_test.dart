@TestOn('vm')
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/constellation/data/repository/constellation_field_search_repository.dart';
import 'package:tentura/features/constellation/data/repository/constellation_repository.dart';
import 'package:tentura/features/constellation/domain/constellation_visibility.dart';
import 'package:tentura/features/constellation/domain/use_case/constellation_field_search_case.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_cubit.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_app_bar.dart';
import 'package:tentura/features/phantoms/data/repository/phantom_repository.dart';
import 'package:tentura/features/phantoms/domain/port/phantom_repository_port.dart';
import 'package:tentura/features/phantoms/ui/widget/shared_phantom_context_panel.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';

import '../../support/constellation_field_wire_fixture.dart';
import '../../support/constellation_store_fixture.dart';
import '../../support/phone_surface.dart';
import '../../support/remote_wire_harness.dart';
import 'fixtures/constellation_reference_fixture.dart';

const _viewer = Profile(id: 'Uviewer000001', displayName: 'Alex');
const _owner = (id: 'Upeer00000001', name: 'Chris');
const _anna = (id: 'PH0123456789ab', name: 'Anna Reed');
const _tess = (id: 'PH0123456789cd', name: 'Tessa Gray');
const _robin = (id: 'PH0123456789ef', name: 'Robin Banks');
const _en = Locale('en');
const _ru = Locale('ru');
const _fieldFetch = 'ConstellationFieldFetch';
final _now = DateTime.utc(2026, 11, 24, 12);

typedef _Entry = ({String id, String name});

void main() {
  group('Field placeholder counts', () {
    for (final (description, shared, owned) in [
      ('includes both shared entries', [_anna, _tess], <_Entry>[]),
      ('counts an owned entry and a shared entry once each', [_anna], [_robin]),
    ]) {
      test(description, () async {
        await withRemoteWire(
          {_fieldFetch: _fieldWire(shared: shared, owned: owned)},
          [],
          (remote) async {
            final field = await ConstellationRepository(remote).fetch();
            expect(
              constellationVisibilityCounts(
                field: field,
                viewerId: _viewer.id,
                peopleOnField: {_viewer.id, _owner.id},
                asOfUtc: _now,
              ).phantoms,
              2,
            );
          },
        );
      });
    }
  });

  for (final (locale, layout, label, status) in [
    (_en, 'desktop English', 'Not here yet', 'Not on Tentura yet'),
    (_ru, '375×667 Russian', 'Пока не здесь', 'Ещё не в Тентуре'),
  ]) {
    testWidgets(
      'a Field with shared placeholders shows their chip, list rows and search match in $layout',
      (tester) async {
        await _withField(tester, (cubit, _) async {
          expect(cubit.state.field!.phantoms, isEmpty);
          expect(cubit.state.field!.foreignPhantoms.map((entry) => entry.id), [
            _anna.id,
            _tess.id,
          ]);
          for (final entry in [_anna, _tess]) {
            expect(_node('fh:${entry.id}'), findsOneWidget);
          }

          final chipLabel = _textInside(_chip, label);
          final labelCount = chipLabel.evaluate().length;
          final chipCounts = tester
              .widgetList<Text>(
                find.byKey(const Key('constellation.show.phantoms.count')),
              )
              .map((text) => text.data)
              .toList();

          await _switchView(tester, TestIds.constellationAppBarViewModeText);
          final rows = [
            for (final entry in [_anna, _tess])
              _entryCopy(_row(entry), entry, status),
          ];
          final empty = find.byKey(const Key('constellation.text.empty'));
          final noContacts = find.byKey(
            const Key('constellation.text.no_contacts'),
          );
          expect(empty, findsNothing);
          expect(noContacts, findsNothing);

          await _switchView(tester, TestIds.constellationAppBarViewModeMap);
          await _openSearch(tester, 'Ree');
          final result = _entryCopy(_suggestion(_anna), _anna, status);
          expect(_suggestion(_tess), findsNothing);

          expect(
            {
              'chip label': labelCount,
              'chip count': chipCounts,
              'list rows': rows,
              'search result': result,
            },
            {
              'chip label': 1,
              'chip count': ['2'],
              'list rows': [_completeEntry, _completeEntry],
              'search result': _completeEntry,
            },
            reason: 'Shared placeholders reach every Field surface',
          );
        }, locale: locale);
      },
    );
  }

  testWidgets(
    'a hidden placeholder layer can be restored on the map and list',
    (
      tester,
    ) async {
      await _withField(tester, (cubit, _) async {
        for (final entry in [_anna, _tess]) {
          expect(_node('fh:${entry.id}'), findsNothing);
        }
        await _openSearch(tester, 'Anna');
        expect(_suggestion(_anna), findsNothing);
        await tester.pageBack();
        await _settle(tester);

        await _switchView(tester, TestIds.constellationAppBarViewModeText);
        for (final entry in [_anna, _tess]) {
          expect(_row(entry), findsNothing);
        }
        await _switchView(tester, TestIds.constellationAppBarViewModeMap);

        expect(
          _chip,
          findsOneWidget,
          reason: 'The hidden layer can be restored',
        );
        expect(tester.widget<FilterChip>(_chip).selected, isFalse);
        expect(
          tester
              .widget<Text>(
                find.byKey(const Key('constellation.show.phantoms.count')),
              )
              .data,
          '2',
        );
        await _tap(tester, _chip);
        expect(tester.widget<FilterChip>(_chip).selected, isTrue);
        expect(cubit.state.visibility.phantoms, isTrue);
        for (final entry in [_anna, _tess]) {
          expect(_node('fh:${entry.id}'), findsOneWidget);
        }

        await _switchView(tester, TestIds.constellationAppBarViewModeText);
        for (final entry in [_anna, _tess]) {
          expect(_row(entry), findsOneWidget);
        }
      }, visibility: const ConstellationVisibility(phantoms: false));
    },
  );

  testWidgets('the list filters shared placeholders by display name', (
    tester,
  ) async {
    await _withField(tester, (_, _) async {
      await _switchView(tester, TestIds.constellationAppBarViewModeText);
      final query = find.descendant(
        of: find.byKey(const Key('constellation.text.search')),
        matching: find.byType(TextField),
      );
      await tester.enterText(query, 'eed');
      await _settle(tester);
      final matching = _row(_anna).evaluate().length;
      expect(_row(_tess), findsNothing);
      expect(
        find.byKey(Key('constellation.text.person_row.${_owner.id}')),
        findsNothing,
      );

      await tester.enterText(query, 'No matching name');
      await _settle(tester);
      expect(_row(_anna), findsNothing);
      expect(_row(_tess), findsNothing);
      expect(
        find.byKey(const Key('constellation.text.search.no_match')),
        findsOneWidget,
      );
      expect(matching, 1, reason: 'A partial name keeps the shared row');
    });
  });

  testWidgets(
    'choosing a shared search result focuses its node and opens its panel',
    (
      tester,
    ) async {
      await _withField(tester, (cubit, _) async {
        expect(_node('fh:${_anna.id}'), findsOneWidget);
        expect(find.byType(SharedPhantomContextPanel), findsNothing);
        await _openSearch(tester, 'Ree');
        expect(
          _suggestion(_anna),
          findsOneWidget,
          reason: 'Field search exposes the shared placeholder by name',
        );
        await _tap(tester, _suggestion(_anna));

        expect(cubit.state.selectedPhantomId, _anna.id);
        final panel = find.byType(SharedPhantomContextPanel);
        expect(panel, findsOneWidget);
        expect(
          find.descendant(of: panel, matching: find.text(_anna.name)),
          findsOneWidget,
        );
      });
    },
  );

  testWidgets(
    'the list and Field search each show owned and shared entries once',
    (
      tester,
    ) async {
      await _withField(
        tester,
        (_, _) async {
          await _switchView(tester, TestIds.constellationAppBarViewModeText);
          final rows = [
            for (final entry in [_robin, _anna]) _row(entry).evaluate().length,
          ];
          await _switchView(tester, TestIds.constellationAppBarViewModeMap);
          // Both names match "an" (Banks and Anna).
          await _openSearch(tester, 'an');
          final suggestions = [
            for (final entry in [_robin, _anna])
              _suggestion(entry).evaluate().length,
          ];
          expect(
            {'list': rows, 'search': suggestions},
            {
              'list': [1, 1],
              'search': [1, 1],
            },
          );
        },
        shared: [_anna],
        owned: [_robin],
      );
    },
  );

  for (final (locale, layout, shared) in [
    (_en, 'desktop', [_tess, _anna]),
    (_ru, '375×667 Russian', [_anna]),
  ]) {
    testWidgets(
      'the $layout tie picker sorts visible placeholders by name and saves a shared target',
      (tester) async {
        await _withField(
          tester,
          (_, sent) async {
            for (final entry in [...shared, _robin]) {
              expect(_node('fh:${entry.id}'), findsOneWidget);
            }
            final l10n = lookupL10n(locale);
            await _tap(tester, _node(_viewer.id));
            await _tap(tester, find.text(l10n.suggestedTieAction));
            final sheet = find.byType(locale == _ru ? BottomSheet : Dialog);
            expect(
              find.descendant(
                of: sheet,
                matching: find.text(l10n.suggestedTieSheetTitle),
              ),
              findsOneWidget,
            );
            final choices = find.descendant(
              of: sheet,
              matching: find.byType(ListTile),
            );
            final orderedNames = [
              _anna.name,
              _robin.name,
              if (shared.contains(_tess)) _tess.name,
            ];
            expect(
              tester
                  .widgetList<ListTile>(choices)
                  .map((tile) => (tile.title! as Text).data),
              orderedNames,
            );
            for (final name in orderedNames) {
              final choice = find.ancestor(
                of: find.text(name),
                matching: choices,
              );
              expect(
                find.descendant(
                  of: choice,
                  matching: find.text(l10n.constellationPhantomStatus),
                ),
                findsOneWidget,
              );
            }

            await _tap(
              tester,
              find.descendant(of: sheet, matching: find.text(_anna.name)),
            );
            await _tap(
              tester,
              find.text(
                l10n.suggestedTieFromVouchesTo(_viewer.displayName, _anna.name),
              ),
            );
            await _tap(tester, find.text(l10n.buttonSave));

            expect(
              sent
                  .where(
                    (call) =>
                        call.operationName.toLowerCase() == 'phantomtiecreate',
                  )
                  .map((call) => call.variables),
              [
                {
                  'fromId': _viewer.id,
                  'toId': _anna.id,
                  'kind': 'from_vouches_to',
                },
              ],
            );
            expect(sheet, findsNothing);
          },
          locale: locale,
          shared: shared,
          owned: [_robin],
        );
      },
    );
  }
}

const _completeEntry = (row: 1, name: 1, status: 1);

({int row, int name, int status}) _entryCopy(
  Finder row,
  _Entry entry,
  String status,
) => (
  row: row.evaluate().length,
  name: _textInside(row, entry.name).evaluate().length,
  status: _textInside(row, status).evaluate().length,
);

Finder get _chip => find.byKey(const Key('constellation.show.phantoms'));

Finder _row(_Entry entry) =>
    find.byKey(Key('constellation.text.phantom.${entry.id}'));

Finder _suggestion(_Entry entry) =>
    find.byKey(Key('constellation.field_search.phantom.${entry.id}'));

Finder _node(String id) => find.byKey(TestIds.key(TestIds.graphNode(id)));

Finder _textInside(Finder parent, String copy) =>
    find.descendant(of: parent, matching: find.text(copy));

Future<void> _tap(WidgetTester tester, Finder finder) async {
  expect(finder.hitTestable(), findsOneWidget);
  await tester.tap(finder);
  await _settle(tester);
}

Future<void> _switchView(WidgetTester tester, String identifier) => _tap(
  tester,
  find.byWidgetPredicate(
    (widget) =>
        widget is Semantics && widget.properties.identifier == identifier,
  ),
);

Future<void> _openSearch(WidgetTester tester, String query) async {
  await _tap(tester, find.byKey(const Key('constellation.app_bar.search')));
  await tester.enterText(find.byType(TextField).last, query);
  await _settle(tester);
}

Future<void> _settle(WidgetTester tester) async {
  await tester.pumpAndSettle(
    const Duration(milliseconds: 50),
    EnginePhase.sendSemanticsUpdate,
    const Duration(seconds: 4),
  );
  expect(tester.takeException(), isNull);
}

Future<void> _withField(
  WidgetTester tester,
  Future<void> Function(ConstellationCubit cubit, List<WireSent> sent)
  scenario, {
  Locale locale = _en,
  List<_Entry> shared = const [_anna, _tess],
  List<_Entry> owned = const [],
  ConstellationVisibility visibility = ConstellationVisibility.all,
}) {
  final sent = <WireSent>[];
  return withRemoteWire(
    {
      _fieldFetch: _fieldWire(shared: shared, owned: owned),
      'FieldSearch': {
        '__typename': 'query_root',
        'fieldSearch': {
          '__typename': 'v2_FieldSearchResult',
          'people': <Object?>[],
          'requests': <Object?>[],
          'posts': <Object?>[],
        },
      },
      'PhantomTieCreate': {
        '__typename': 'mutation_root',
        'phantomTieCreate': 'PT0123456789ab',
      },
    },
    sent,
    (remote) async {
      final store = ConstellationStoreFixture(
        ConstellationRepository(remote),
        accountId: _viewer.id,
        now: () => _now,
      );
      final cubit = ConstellationCubit(
        case_: store.store,
        viewer: _viewer,
        loadOnCreate: false,
        fieldSearchCase: ConstellationFieldSearchCase(
          ConstellationFieldSearchRepository(remote),
        ),
      );
      addTearDown(cubit.close);
      final getIt = GetIt.I
        ..pushNewScope(
          init: (scope) => scope.registerSingleton<PhantomRepositoryPort>(
            PhantomRepository(remote),
          ),
        );
      addTearDown(getIt.popScope);
      await cubit.load().timeout(const Duration(seconds: 4));
      expect(cubit.state.loadError, isNull);
      expect(sent.map((call) => call.operationName), contains(_fieldFetch));
      cubit.setVisibility(visibility);

      final phone = locale == _ru;
      if (phone) await usePhoneSurface(tester);
      await pumpConstellationBody(
        tester,
        cubit,
        size: phone ? kPhoneSurface : const Size(1240, 900),
        locale: locale,
        disableAnimations: true,
        wrapBody: (body) => Scaffold(
          body: Column(
            children: [
              ConstellationAppBarRow(
                legendExpanded: false,
                onToggleLegend: () {},
              ),
              Expanded(child: body),
            ],
          ),
        ),
      );
      try {
        await _settle(tester);
        await scenario(cubit, sent);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
      }
    },
  );
}

Map<String, dynamic> _fieldWire({
  required List<_Entry> shared,
  required List<_Entry> owned,
}) {
  final data = constellationFieldWire(
    now: _now,
    viewerId: _viewer.id,
    phantoms: [
      for (final entry in owned)
        constellationPhantomWire(entry.id, entry.name, now: _now),
    ],
    contacts: {_owner.id: _owner.name},
  );
  (data['constellationField'] as Map<String, dynamic>)['foreignPhantoms'] = [
    for (final entry in shared)
      {
        '__typename': 'v2_ConstellationForeignPhantom',
        'id': entry.id,
        'displayName': entry.name,
        'attribution': {
          '__typename': 'v2_ConstellationPhantomAttribution',
          'visibleOwners': [
            {
              '__typename': 'v2_ConstellationPhantomVisibleOwner',
              'id': _owner.id,
              'displayName': _owner.name,
            },
          ],
          'otherOwnerCount': 0,
        },
      },
  ];
  return data;
}
