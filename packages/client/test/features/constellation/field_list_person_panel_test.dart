import 'dart:ui' show Tristate;

import 'package:flutter/material.dart';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/constellation/data/repository/constellation_repository.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_cubit.dart';
import 'package:tentura/features/phantoms/ui/widget/phantom_context_panel.dart';
import 'package:tentura/features/phantoms/ui/widget/private_person_avatar.dart';
import 'package:tentura/features/phantoms/ui/widget/shared_phantom_context_panel.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../support/constellation_field_wire_fixture.dart';
import '../../support/constellation_store_fixture.dart';
import '../../support/person_row_semantics.dart';
import '../../support/phone_surface.dart';
import '../../support/remote_wire_harness.dart';
import 'fixtures/constellation_reference_fixture.dart';

const _viewer = Profile(id: 'Uviewer000001', displayName: 'Иван');
const _ownerId = 'Umapowner0001';
const _otherContactId = 'Ucontact00001';
const _personalId = 'PH000000000001';
const _sharedId = 'PH000000000002';
const _otherMatchId = 'PH000000000003';
const _unmatchedId = 'PH000000000004';
const _personalName = 'Маша';
const _sharedName = 'Дарья';
const _otherMatchName = 'Мария';
const _unmatchedName = 'Олег';
final _search = find.byKey(const Key('constellation.text.search'));

Finder _row(String id) => find.byKey(Key('constellation.text.phantom.$id'));

void main() {
  for (final (kind, id, name, panelType) in [
    ('private', _personalId, _personalName, PhantomContextPanel),
    ('shared', _sharedId, _sharedName, SharedPhantomContextPanel),
  ]) {
    for (final keyboard in [false, true]) {
      final method = keyboard ? 'Enter' : 'tap';
      testWidgets('Field List opens the $kind person panel with $method', (
        tester,
      ) async {
        await _withFieldList(tester, (cubit) async {
          expect(cubit.state.selectedPhantomId, isNull);
          expect(_row(id), findsOneWidget);
          if (keyboard) await tabToPersonRow(tester, name);
          expect(
            personRowButton(name).getSemanticsData().flagsCollection.isSelected,
            Tristate.isFalse,
          );
          if (keyboard) {
            await tester.sendKeyEvent(LogicalKeyboardKey.enter);
          } else {
            tapPersonRowButton(name);
          }
          await tester.pumpAndSettle();
          _expectPanel(tester, cubit, id, name, panelType);
          expect(
            personRowButton(name).getSemanticsData().flagsCollection.isSelected,
            Tristate.isTrue,
          );
          if (!keyboard) {
            await _closePanelAndPointerTapRow(tester, panelType, id);
            _expectPanel(tester, cubit, id, name, panelType);
          }
        });
      });
    }
  }

  testWidgets('#1645 not-on-Tentura list rows show a phantom avatar', (
    tester,
  ) async {
    await _withFieldList(tester, (_) async {
      final row = _row(_personalId);
      expect(
        find.descendant(of: row, matching: find.byType(PrivatePersonAvatar)),
        findsOneWidget,
      );
    });
  });

  testWidgets('Field List uses a common row widget for people and placeholders', (
    tester,
  ) async {
    await _withFieldList(tester, (_) async {
      final realRow = find.byKey(
        const Key('constellation.text.person_row.$_ownerId'),
      );
      // The row owns the button Semantics wrapping its InkWell. Obtain its
      // widget type from a rendered contact so the private class may be renamed.
      final button = find
          .ancestor(
            of: realRow,
            matching: find.byWidgetPredicate(
              (widget) =>
                  widget is Semantics && widget.properties.button == true,
            ),
          )
          .first;
      final element = tester.element(button);
      late final Type rowType;
      element.visitAncestorElements((parent) {
        rowType = parent.widget.runtimeType;
        return false;
      });
      for (final name in [
        _personalName,
        _sharedName,
        _otherMatchName,
        _unmatchedName,
      ]) {
        expect(
          find.ancestor(of: find.text(name), matching: find.byType(rowType)),
          findsOneWidget,
          reason: '$name uses the same row widget as a registered contact',
        );
      }
    });
  });

  testWidgets(
    'Field List tabs through every person and placeholder in display order',
    (tester) async {
      await _withFieldList(tester, (_) async {
        List<String> inDisplayOrder(List<String> names) => names
          ..sort(
            (a, b) => tester
                .getTopLeft(find.text(a))
                .dy
                .compareTo(
                  tester.getTopLeft(find.text(b)).dy,
                ),
          );
        final expectedOrder = [
          ...inDisplayOrder(['Анна', 'Борис']),
          ...inDisplayOrder([
            _personalName,
            _sharedName,
            _otherMatchName,
            _unmatchedName,
          ]),
        ];
        expect(inDisplayOrder([...expectedOrder]), expectedOrder);
        await tester.tap(_search);
        await tester.pump();
        await tabToPersonRow(tester, expectedOrder.first);
        for (final name in expectedOrder.skip(1)) {
          await tester.sendKeyEvent(LogicalKeyboardKey.tab);
          await tester.pump();
          expect(personRowHasFocus(name), isTrue, reason: 'Next row is $name');
        }
        expect(tester.takeException(), isNull);
      });
    },
  );

  for (final keyboard in [false, true]) {
    final method = keyboard ? 'Enter' : 'tap';
    testWidgets(
      'Field List search keeps matching people and opens their panel with $method',
      (tester) async {
        await _withFieldList(tester, (cubit) async {
          await tester.enterText(_search, 'Ма');
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          expect(_row(_personalId), findsOneWidget);
          expect(_row(_otherMatchId), findsOneWidget);
          expect(_row(_sharedId), findsNothing);
          expect(_row(_unmatchedId), findsNothing);
          if (keyboard) await tabToPersonRow(tester, _personalName);
          personRowButton(_personalName);
          personRowButton(_otherMatchName);
          if (keyboard) {
            await tester.sendKeyEvent(LogicalKeyboardKey.enter);
          } else {
            tapPersonRowButton(_personalName);
          }
          await tester.pumpAndSettle();
          _expectPanel(
            tester,
            cubit,
            _personalId,
            _personalName,
            PhantomContextPanel,
          );
          if (!keyboard) {
            await _closePanelAndPointerTapRow(
              tester,
              PhantomContextPanel,
              _personalId,
            );
            _expectPanel(
              tester,
              cubit,
              _personalId,
              _personalName,
              PhantomContextPanel,
            );
          }
        });
      },
    );
  }
}

Future<void> _closePanelAndPointerTapRow(
  WidgetTester tester,
  Type panelType,
  String id,
) async {
  final panel = find.byType(panelType);
  await tester.tap(
    find.descendant(
      of: panel,
      matching: find.byTooltip(lookupL10n(const Locale('ru')).buttonClose),
    ),
  );
  await tester.pumpAndSettle();
  expect(panel, findsNothing);
  final row = _row(id);
  expect(row.hitTestable(), findsOneWidget);
  await tester.tap(row);
  await tester.pumpAndSettle();
}

void _expectPanel(
  WidgetTester tester,
  ConstellationCubit cubit,
  String id,
  String name,
  Type panelType,
) {
  expect(tester.takeException(), isNull);
  expect(cubit.state.selectedPhantomId, id);
  final panel = find.byType(panelType);
  expect(panel, findsOneWidget);
  expect(find.descendant(of: panel, matching: find.text(name)), findsWidgets);
  if (panelType == PhantomContextPanel) {
    final header = find.descendant(
      of: panel,
      matching: find.byType(TenturaSheetHeader),
    );
    expect(header, findsOneWidget);
    expect(
      find.descendant(of: header, matching: find.text(name)),
      findsOneWidget,
    );
    final dismiss = find.descendant(
      of: header,
      matching: find.byType(TenturaDismissButton),
    );
    expect(dismiss, findsOneWidget);
    expect(
      tester.widget<TenturaDismissButton>(dismiss).label,
      lookupL10n(const Locale('ru')).buttonClose,
    );
  }
}

Future<void> _withFieldList(
  WidgetTester tester,
  Future<void> Function(ConstellationCubit) exercise,
) async {
  await usePhoneSurface(tester);
  await tester.runAsync(() async {
    final now = DateTime.utc(2026, 12, 4);
    await withRemoteWire(
      {
        'ConstellationFieldFetch':
            constellationFieldWire(
              now: now,
              viewerId: _viewer.id,
              phantoms: [
                constellationPhantomWire(_personalId, _personalName, now: now),
                constellationPhantomWire(
                  _otherMatchId,
                  _otherMatchName,
                  now: now,
                ),
                constellationPhantomWire(
                  _unmatchedId,
                  _unmatchedName,
                  now: now,
                ),
              ],
              contacts: const {_ownerId: 'Анна', _otherContactId: 'Борис'},
            )..update(
              'constellationField',
              (value) => (value as Map<String, dynamic>)
                ..['foreignPhantoms'] = [
                  {
                    '__typename': 'v2_ConstellationForeignPhantom',
                    'id': _sharedId,
                    'displayName': _sharedName,
                    'attribution': {
                      '__typename': 'v2_ConstellationPhantomAttribution',
                      'visibleOwners': [
                        {
                          '__typename': 'v2_ConstellationPhantomVisibleOwner',
                          'id': _ownerId,
                          'displayName': 'Анна',
                        },
                      ],
                      'otherOwnerCount': 0,
                    },
                  },
                ],
            ),
      },
      [],
      (remote) async {
        final cubit = ConstellationStoreFixture(
          ConstellationRepository(remote),
          accountId: _viewer.id,
          now: () => now,
        ).createCubit(viewer: _viewer);
        await cubit.load().timeout(const Duration(seconds: 5));
        expect(cubit.state.loadError, isNull);
        expect(
          cubit.state.field!.mapPlaceholders.map((person) => person.id),
          unorderedEquals([
            _personalId,
            _sharedId,
            _otherMatchId,
            _unmatchedId,
          ]),
        );
        cubit.setViewMode(ConstellationViewMode.text);
        await pumpConstellationBody(
          tester,
          cubit,
          size: kPhoneSurface,
          disableAnimations: true,
        );
        try {
          final context = tester.element(_search);
          expect(MediaQuery.sizeOf(context), const Size(375, 667));
          expect(Localizations.localeOf(context), const Locale('ru'));
          expect(tester.takeException(), isNull);
          await exercise(cubit);
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          await cubit.close();
        }
      },
    );
  });
}
