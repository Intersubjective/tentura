import 'dart:async';
import 'dart:convert';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:logging/logging.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon.dart';
import 'package:tentura/domain/entity/beacon_fact_card.dart';
import 'package:tentura/domain/entity/beacon_fact_card_consts.dart';
import 'package:tentura/domain/entity/beacon_room_consts.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/beacon_threads/data/repository/beacon_fact_card_repository.dart';
import 'package:tentura/features/beacon_threads/ui/widget/fact_history_sheet.dart';
import 'package:tentura/features/beacon_view/ui/bloc/beacon_view_cubit.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_pinned_fact_card.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_pinned_facts_sheet.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';

import '../../support/phone_surface.dart';
import '../../support/remote_wire_harness.dart';
import '../../ui/effect/fake_ui_effect_port.dart';
import '../beacon_threads/fact_origin_test_support.dart'
    show OriginWire, wireRevisionRow;
import 'beacon_view_case_test_support.dart';
import 'beacon_view_initial_load_test.dart' show pumpUntil;

const _beaconId = 'Bfacts000001';
const _author = Profile(id: 'Uauthor00001', displayName: 'Author');
const _viewer = Profile(id: 'Uviewer000001', displayName: 'Viewer');
const _firstFact = 'Meeting at the station';
const _secondFact = 'Bring a flashlight';
const _openLabel = 'Open pinned facts';

final _l10n = lookupL10n(const Locale('ru'));
final _title = find.text(_l10n.beaconFactsSheetTitle);
final _close = find.byTooltip(_l10n.buttonClose);
final _add = find.byKey(TestIds.key(TestIds.beaconFactsAdd));

Map<String, Object?> _factRow(
  String id,
  String text,
  DateTime createdAt,
  int visibility, {
  bool album = false,
  int revisionSeq = 1,
}) => {
  '__typename': 'v2_BeaconFactCardRow',
  'id': id,
  'beaconId': _beaconId,
  'factText': text,
  'visibility': visibility,
  'pinnedBy': _author.id,
  'pinnedByTitle': _author.displayName,
  'status': BeaconFactCardStatusBits.active,
  'createdAt': createdAt.toIso8601String(),
  'attachmentsJson': jsonEncode([
    if (album)
      for (var i = 0; i < 2; i++)
        {
          'id': 'Aalbum00000$i',
          'kind': BeaconRoomMessageAttachmentKind.image,
          'position': i,
          'mime': 'image/png',
          'sizeBytes': 64,
          'imageId': 'Ialbum00000$i',
          'imageAuthorId': _author.id,
        },
  ]),
  'revisionSeq': revisionSeq,
  'otherEditorCount': 0,
  'historyTruncated': false,
  'savedByMe': false,
};

class _WireFacts extends FakeBeaconViewFactCardRepository {
  _WireFacts(this.repository);

  final BeaconFactCardRepository repository;

  @override
  Future<List<BeaconFactCard>> list({required String beaconId}) =>
      repository.list(beaconId: beaconId);
}

Future<void> _openSheet(
  WidgetTester tester, {
  Profile profile = _author,
  List<String> facts = const [_firstFact],
  bool lastCardHasAlbum = false,
  bool phone = false,
  int revisionSeq = 1,
  int visibility = BeaconFactCardVisibilityBits.public,
}) async {
  if (phone) {
    await usePhoneSurface(tester);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = kPhoneSurface;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
  } else {
    await tester.binding.setSurfaceSize(const Size(1280, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
  }

  final getIt = GetIt.instance;
  if (!getIt.isRegistered<Logger>()) {
    getIt.registerSingleton<Logger>(Logger('pinned facts test'));
    addTearDown(() async => getIt.unregister<Logger>());
  }

  final sent = <WireSent>[];
  final cubit = (await tester.runAsync(() async {
    late BeaconViewCubit cubit;
    await withRemoteWire(
      {
        'BeaconFactCardList': {
          '__typename': 'query_root',
          'BeaconFactCardList': [
            for (final (index, fact) in facts.indexed)
              _factRow(
                'F${index.toString().padLeft(11, '0')}',
                fact,
                DateTime.utc(2026).subtract(Duration(days: index)),
                visibility,
                album: lastCardHasAlbum && index == facts.length - 1,
                revisionSeq: revisionSeq,
              ),
          ],
        },
      },
      sent,
      (remote) async {
        await remote.getAuthToken();
        cubit = BeaconViewCubit(
          id: _beaconId,
          myProfile: profile,
          beaconViewCase: buildTestBeaconViewCase(
            beaconRepo: TrackingBeaconRepository()
              ..fetchByIdHandler = (_) async => Beacon(
                id: _beaconId,
                title: 'Station meeting',
                createdAt: DateTime.utc(2026),
                updatedAt: DateTime.utc(2026),
                author: _author,
              ),
            factCardsRepo: _WireFacts(BeaconFactCardRepository(remote)),
          ),
          effects: FakeUiEffectPort(),
        );
        addTearDown(cubit.close);
        await pumpUntil(cubit.stream, () => cubit.state.beaconContextLoaded);
      },
    );
    return cubit;
  }))!;
  expect(
    sent.map((request) => request.operationName),
    contains('BeaconFactCardList'),
  );
  expect(cubit.state.canCoordinateInBeaconRoom, profile == _author);

  await tester.pumpWidget(
    MaterialApp(
      theme: TenturaTheme.light(),
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      locale: const Locale('ru'),
      home: TenturaResponsiveScope(
        child: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => unawaited(
                showBeaconPinnedFactsSheet(context, cubit: cubit),
              ),
              child: const Text(_openLabel),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text(_openLabel));
  await tester.pumpAndSettle();
  expect(_title, findsOneWidget);
  expect(
    find.text(facts.isEmpty ? _l10n.beaconFactsSheetEmpty : facts.first),
    findsOneWidget,
  );
  expect(_add, profile == _author ? findsOneWidget : findsNothing);
}

Finder _card(String text) => find.ancestor(
  of: find.text(text),
  matching: find.byType(BeaconPinnedFactCard),
);

Finder _manage(String text) => find.descendant(
  of: _card(text),
  matching: find.byTooltip(_l10n.beaconRoomFactManageSheetTitle),
);

Finder _albumNext(String text) => find
    .descendant(
      of: find.descendant(
        of: _card(text),
        matching: find.byType(TenturaPhotoCollage),
      ),
      matching: find.byType(InkWell),
    )
    .last;

bool _hasPrimaryFocus(Finder control) {
  final elements = control.evaluate().toSet();
  final focused = FocusManager.instance.primaryFocus?.context;
  if (focused == null) return false;
  if (elements.contains(focused)) return true;
  var inside = false;
  focused.visitAncestorElements((element) {
    inside = elements.contains(element);
    return !inside;
  });
  return inside;
}

Future<void> _tab(
  WidgetTester tester, {
  bool backward = false,
  bool requireControl = false,
}) async {
  final sheetRoute = ModalRoute.of(tester.element(_title));
  if (backward) await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
  await tester.sendKeyEvent(LogicalKeyboardKey.tab);
  if (backward) await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
  if (requireControl) {
    await tester.pumpAndSettle();
  } else {
    await tester.pump();
  }
  final primaryFocus = FocusManager.instance.primaryFocus;
  final focused = primaryFocus?.context;
  expect(focused, isNotNull, reason: 'Tab must keep focus in the dialog');
  expect(ModalRoute.of(focused!), same(sheetRoute));
  if (requireControl) {
    expect(
      primaryFocus,
      isNot(isA<FocusScopeNode>()),
      reason: 'A sheet control must have focus after each Tab',
    );
  }
}

Future<void> _tabTo(WidgetTester tester, Finder target) async {
  for (var i = 0; i < 12 && !_hasPrimaryFocus(target); i++) {
    await _tab(tester);
  }
  expect(_hasPrimaryFocus(target), isTrue, reason: 'Tab should reach $target');
}

Future<void> _tabToManage(WidgetTester tester, String text) async {
  final manage = _manage(text);
  for (var i = 0; i < 12; i++) {
    await _tab(tester);
    if (_hasPrimaryFocus(manage)) return;
    if (_hasPrimaryFocus(_add) || _hasPrimaryFocus(_close)) break;
  }
  fail('Tab skipped the Manage fact button for "$text" before Add fact');
}

void _expectVisibleManageButton(WidgetTester tester, String text) {
  final card = _card(text);
  final icon = find.descendant(
    of: card,
    matching: find.byIcon(Icons.more_horiz),
  );
  expect(icon.hitTestable(), findsOneWidget);
  expect(
    find.descendant(
      of: card,
      matching: find.byTooltip(_l10n.beaconRoomFactManageSheetTitle),
    ),
    findsOneWidget,
  );
  RenderObject? ancestor = tester.renderObject(icon);
  while (ancestor != null) {
    if (ancestor is RenderOpacity) expect(ancestor.opacity, greaterThan(0));
    if (ancestor is RenderAnimatedOpacity) {
      expect(ancestor.opacity.value, greaterThan(0));
    }
    ancestor = ancestor.parent;
  }
}

void _expectFactActions(
  WidgetTester tester, {
  required String visibilityAction,
}) {
  final title = find.text(_l10n.beaconRoomFactManageSheetTitle);
  expect(title, findsOneWidget);
  final actionsRoute = ModalRoute.of(tester.element(title));
  expect(actionsRoute?.isCurrent, isTrue);
  for (final label in [
    _l10n.beaconRoomFactCardActionEdit,
    _l10n.beaconRoomFactCardActionEditHistory,
    visibilityAction,
    _l10n.beaconRoomFactCardActionRemove,
  ]) {
    final action = find.text(label);
    expect(action, findsOneWidget);
    expect(ModalRoute.of(tester.element(action)), same(actionsRoute));
  }
}

void main() {
  final desktop = TargetPlatformVariant.only(TargetPlatform.linux);

  group('Pinned facts sheet focus loop', () {
    final manyFacts = List.generate(30, (i) => 'Факт ${i + 1}');

    testWidgets('Add fact wraps to Close in empty and scrollable sheets', (
      tester,
    ) async {
      await _openSheet(tester, facts: const []);
      await _tabTo(tester, _close);
      await _tab(tester, requireControl: true);
      expect(_hasPrimaryFocus(_add), isTrue);
      await _tab(tester, requireControl: true);
      expect(_hasPrimaryFocus(_close), isTrue);
      await _tab(tester, backward: true, requireControl: true);
      expect(_hasPrimaryFocus(_add), isTrue);
      await tester.tap(_close);
      await tester.pumpAndSettle();
      expect(_title, findsNothing);

      await _openSheet(tester, facts: manyFacts);
      await _tabTo(tester, _close);
      for (
        var i = 0;
        i < 2 * manyFacts.length + 3 && !_hasPrimaryFocus(_add);
        i++
      ) {
        await _tab(tester, requireControl: true);
      }
      expect(_hasPrimaryFocus(_add), isTrue, reason: 'Tab reaches Add fact');
      await _tab(tester, requireControl: true);
      expect(_hasPrimaryFocus(_close), isTrue, reason: 'Tab wraps to Close');
    }, variant: desktop);

    testWidgets('the phone sheet visits every fact in order and Add fact '
        'once before returning to Close without overflowing', (tester) async {
      // Keep desktop keyboard controls available at the compact viewport.
      await _openSheet(tester, facts: manyFacts, phone: true);
      expect(MediaQuery.sizeOf(tester.element(_title)), kPhoneSurface);
      expect(find.text(_l10n.beaconFactsAddFact).hitTestable(), findsOneWidget);
      expect(_card(manyFacts.last).hitTestable(), findsNothing);
      expect(tester.takeException(), isNull);

      await _tabTo(tester, _close);
      final stops = <String>[];
      var previousWasAdd = false;
      var returnedToClose = false;
      // Keep checking containment even after the first cycle is complete.
      for (var i = 0; i < 2 * manyFacts.length + 3; i++) {
        await _tab(tester, requireControl: true);
        expect(tester.takeException(), isNull);
        if (returnedToClose) continue;
        if (_hasPrimaryFocus(_close)) {
          returnedToClose = true;
          continue;
        }
        previousWasAdd = _hasPrimaryFocus(_add);
        if (previousWasAdd) stops.add(_l10n.beaconFactsAddFact);
        for (final fact in manyFacts) {
          if (_hasPrimaryFocus(_manage(fact))) stops.add(fact);
        }
      }

      expect(stops, [...manyFacts, _l10n.beaconFactsAddFact]);
      expect(returnedToClose, isTrue, reason: 'Tab must return to Close');
      expect(previousWasAdd, isTrue, reason: 'Tab wraps from Add fact');
    }, variant: desktop);

    for (final album in [true, false]) {
      testWidgets(
        'Shift+Tab wraps to Add fact then reveals the final '
        '${album ? 'photo tile' : 'Manage fact button'}',
        (tester) async {
          await _openSheet(tester, facts: manyFacts, lastCardHasAlbum: album);
          final lastControl = album
              ? _albumNext(manyFacts.last)
              : _manage(manyFacts.last);
          expect(lastControl.hitTestable(), findsNothing);
          await _tabTo(tester, _close);

          await _tab(tester, backward: true, requireControl: true);
          final addFocused = _hasPrimaryFocus(_add);
          await _tab(tester, backward: true, requireControl: true);
          final lastControlFocused = _hasPrimaryFocus(lastControl);
          final lastControlVisible = lastControl
              .hitTestable()
              .evaluate()
              .isNotEmpty;
          final firstCardVisible = _card(
            manyFacts.first,
          ).hitTestable().evaluate().isNotEmpty;

          for (var i = 0; i < 2 * manyFacts.length + 3; i++) {
            await _tab(tester, backward: true, requireControl: true);
          }
          expect(
            addFocused,
            isTrue,
            reason: 'Shift+Tab wraps from Close to Add fact',
          );
          expect(
            lastControlFocused,
            isTrue,
            reason: 'Shift+Tab from Add fact focuses the last card',
          );
          expect(
            lastControlVisible,
            isTrue,
            reason: 'The last control scrolls into view',
          );
          expect(
            firstCardVisible,
            isFalse,
            reason: 'The list stays at the final card',
          );
        },
        variant: desktop,
      );
    }

    for (final album in [true, false]) {
      final control = album ? 'photo tile' : 'Manage fact button';
      testWidgets(
        'without Add fact Close wraps to and from the final $control',
        (tester) async {
          await _openSheet(
            tester,
            facts: manyFacts,
            profile: _viewer,
            lastCardHasAlbum: album,
          );
          final lastControl = album
              ? _albumNext(manyFacts.last)
              : _manage(manyFacts.last);

          await _tabTo(tester, _close);
          await _tab(tester, backward: true, requireControl: true);
          expect(
            _hasPrimaryFocus(lastControl),
            isTrue,
            reason: 'Shift+Tab from Close focuses the final $control',
          );
          expect(lastControl.hitTestable(), findsOneWidget);
          await _tab(tester, requireControl: true);
          expect(
            _hasPrimaryFocus(_close),
            isTrue,
            reason: 'Tab from the final $control focuses Close',
          );
        },
        variant: desktop,
      );
    }
  });

  testWidgets('viewers can copy a fact and read its history without '
      'editing, unpinning, or restoring it', (tester) async {
    final wire = (await tester.runAsync(
      () => OriginWire.start(
        origin: const {},
        revisions: [
          {...wireRevisionRow(2), 'factText': _firstFact},
          {...wireRevisionRow(1), 'factText': _secondFact},
        ],
      ),
    ))!;
    final getIt = GetIt.instance
      ..registerSingleton<BeaconFactCardRepository>(wire.repository);
    addTearDown(() async {
      await getIt.unregister<BeaconFactCardRepository>();
      await wire.close();
    });

    await _openSheet(tester, profile: _viewer, revisionSeq: 2);
    await _tabTo(tester, _close);
    await _tabToManage(tester, _firstFact);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();

    final actionsTitle = find.text(_l10n.beaconRoomFactManageSheetTitle);
    expect(actionsTitle, findsOneWidget);
    expect(ModalRoute.of(tester.element(actionsTitle))?.isCurrent, isTrue);
    final history = find.widgetWithText(
      ListTile,
      _l10n.beaconRoomFactCardActionEditHistory,
    );
    expect(history.hitTestable(), findsOneWidget);
    expect(
      find
          .widgetWithText(ListTile, _l10n.beaconRoomFactCardActionCopy)
          .hitTestable(),
      findsOneWidget,
    );
    expect(
      find
          .widgetWithText(ListTile, _l10n.beaconRoomFactCardActionUseElsewhere)
          .hitTestable(),
      findsOneWidget,
    );
    final restore = find.text(_l10n.beaconRoomFactHistoryRestoreAction);
    for (final label in [
      _l10n.beaconRoomFactCardActionEdit,
      _l10n.beaconRoomFactCardActionRemove,
      _l10n.beaconRoomFactCardActionMakePrivate,
      _l10n.beaconRoomFactCardActionMakePublic,
    ]) {
      expect(find.text(label), findsNothing);
    }
    expect(restore, findsNothing);

    await tester.tap(history);
    await tester.pump();
    final historySheet = find.byType(FactHistorySheet);
    final olderRevision = find.descendant(
      of: historySheet,
      matching: find.text(_secondFact, findRichText: true),
    );
    for (
      var attempt = 0;
      attempt < 20 && olderRevision.evaluate().isEmpty;
      attempt++
    ) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.pumpAndSettle();

    expect(wire.sent, ['BeaconFactCardRevisions']);
    expect(olderRevision.hitTestable(), findsOneWidget);
    expect(ModalRoute.of(tester.element(historySheet))?.isCurrent, isTrue);
    expect(tester.widget<FactHistorySheet>(historySheet).canMutate, isFalse);
    expect(restore, findsNothing);
  }, variant: desktop);

  testWidgets('Enter and a mouse click open the same public fact actions', (
    tester,
  ) async {
    await _openSheet(tester);

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    await mouse.moveTo(tester.getCenter(_card(_firstFact)));
    await tester.pumpAndSettle();
    _expectVisibleManageButton(tester, _firstFact);
    await mouse.moveTo(tester.getCenter(_manage(_firstFact)));
    await mouse.down(tester.getCenter(_manage(_firstFact)));
    await mouse.up();
    await mouse.removePointer();
    await tester.pumpAndSettle();
    _expectFactActions(
      tester,
      visibilityAction: _l10n.beaconRoomFactCardActionMakePrivate,
    );

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text(_l10n.beaconRoomFactManageSheetTitle), findsNothing);

    await _tabTo(tester, _close);
    await _tabToManage(tester, _firstFact);
    _expectVisibleManageButton(tester, _firstFact);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    _expectFactActions(
      tester,
      visibilityAction: _l10n.beaconRoomFactCardActionMakePrivate,
    );
  }, variant: desktop);

  testWidgets('Space opens private fact actions without mouse hover', (
    tester,
  ) async {
    await _openSheet(tester, visibility: BeaconFactCardVisibilityBits.room);
    await _tabTo(tester, _close);
    await _tabToManage(tester, _firstFact);
    _expectVisibleManageButton(tester, _firstFact);

    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pumpAndSettle();

    _expectFactActions(
      tester,
      visibilityAction: _l10n.beaconRoomFactCardActionMakePublic,
    );
  }, variant: desktop);

  testWidgets('Tab cycles inside the sheet and reaches each coordinator '
      'manage button in display order', (tester) async {
    await _openSheet(tester, profile: _viewer);
    await _tabTo(tester, _close);
    await _tab(tester);
    await _tabTo(tester, _close);
    expect(_add, findsNothing);
    await tester.tap(_close);
    await tester.pumpAndSettle();
    expect(_title, findsNothing);

    await _openSheet(tester, facts: const [_firstFact, _secondFact]);
    expect(
      tester.getTopLeft(_card(_firstFact)).dy,
      lessThan(tester.getTopLeft(_card(_secondFact)).dy),
    );
    await _tabTo(tester, _close);
    await _tab(tester, backward: true);
    expect(
      _hasPrimaryFocus(_add),
      isTrue,
      reason: 'Shift+Tab wraps to Add fact',
    );
    await _tab(tester);
    expect(_hasPrimaryFocus(_close), isTrue, reason: 'Tab wraps to Close');

    final visited = <String>[];
    for (var i = 0; i < 12; i++) {
      await _tab(tester);
      if (_hasPrimaryFocus(_add) || _hasPrimaryFocus(_close)) break;
      for (final text in [_firstFact, _secondFact]) {
        if (_hasPrimaryFocus(_manage(text))) visited.add(text);
      }
    }
    expect(visited, [_firstFact, _secondFact]);
    expect(_hasPrimaryFocus(_add), isTrue);
  }, variant: desktop);
}
