@TestOn('vm')
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/constellation/data/repository/constellation_repository.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_cubit.dart';
import 'package:tentura/features/constellation/ui/screen/constellation_screen.dart';
import 'package:tentura/features/graph/ui/bloc/graph_person_context_cubit.dart';
import 'package:tentura/features/graph/ui/widget/adaptive_context_overlay.dart';
import 'package:tentura/features/graph/ui/widget/graph_person_context_panel.dart';
import 'package:tentura/features/home/ui/bloc/home_tab_reselect_cubit.dart';
import 'package:tentura/features/phantoms/data/repository/person_note_repository.dart';
import 'package:tentura/features/phantoms/domain/port/person_note_repository_port.dart';
import 'package:tentura/features/phantoms/ui/widget/phantom_context_panel.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/navigation/home_tab.dart';
import 'package:tentura/ui/test_ids.dart';

import '../../support/constellation_field_wire_fixture.dart';
import '../../support/constellation_store_fixture.dart';
import '../../support/people_tags_widget_harness.dart';
import '../../support/person_sheet_test_harness.dart';
import '../../support/phone_surface.dart';
import '../../support/remote_wire_harness.dart';
import '../../ui/effect/fake_ui_effect_port.dart';
import 'fixtures/constellation_reference_fixture.dart';
import '../../support/typography_expectations.dart';

const _viewerId = 'Uviewer000001';
const _personId = 'Ukira00000001';
const _placeholderId = 'PHanna0000001';
const _existingNote = 'Встретились в парке';
const _editedNote = 'Договорились встретиться в субботу';

Finder get _handle => find.byKey(const Key('field.context_sheet.handle'));
Finder get _overlay => find.byType(AdaptiveContextOverlay);
Finder get _map => find.byType(InteractiveViewer);

double _sheetHeight(WidgetTester tester, Finder panel) =>
    tester.getBottomLeft(panel).dy - tester.getTopLeft(_handle).dy;

double _expandedHeight(WidgetTester tester) =>
    tester.getSize(_map).height -
    tester.element(_overlay).tt.fieldSheetMinMapHeight;

Future<void> _openPanel(
  WidgetTester tester,
  String nodeId,
  Finder panel,
) async {
  final node = find.byKey(TestIds.key(TestIds.graphNode(nodeId)));
  expect(node, findsOneWidget);
  expect(node.hitTestable(), findsOneWidget);
  await tester.tap(node);
  await settlePersonSheet(tester);
  expect(find.descendant(of: _overlay, matching: panel), findsOneWidget);
  expect(
    tester.widget<TextField>(personNoteField).controller!.text,
    _existingNote,
  );
}

Future<void> _withField(
  WidgetTester tester,
  Future<void> Function(List<WireSent> sent) exercise, {
  bool placeholder = false,
  Size size = kPhoneSurface,
}) async {
  if (size == kPhoneSurface) {
    await usePhoneSurface(tester);
  } else {
    await tester.binding.setSurfaceSize(size);
    addTearDown(() => tester.binding.setSurfaceSize(null));
  }
  tester.view
    ..devicePixelRatio = 1
    ..physicalSize = size;
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  final now = DateTime.utc(2026, 11, 12);
  final sent = <WireSent>[];
  await withRemoteWire(
    {
      'ConstellationFieldFetch': constellationFieldWire(
        now: now,
        viewerId: _viewerId,
        contacts: const {_personId: 'Кира'},
        phantoms: [
          if (placeholder)
            constellationPhantomWire(_placeholderId, 'Анна', now: now),
        ],
      ),
      'PersonNote': {
        '__typename': 'query_root',
        'personNote': [
          {
            '__typename': 'PersonNoteSection',
            'body': _existingNote,
            'subjectPhantomId': null,
            'phantomName': null,
          },
        ],
      },
      'PersonNoteUpsert': {
        '__typename': 'mutation_root',
        'personNoteUpsert': true,
      },
    },
    sent,
    (remote) async {
      final store = ConstellationStoreFixture(
        ConstellationRepository(remote),
        accountId: _viewerId,
        now: () => now,
      );
      final cubit = ConstellationCubit(
        case_: store.store,
        viewer: const Profile(id: _viewerId, displayName: 'Вера'),
      );
      await cubit.stream.firstWhere((state) => state.field != null);
      final getIt = GetIt.I
        ..pushNewScope(
          init: (scope) => scope.registerSingleton<PersonNoteRepositoryPort>(
            PersonNoteRepository(remote),
          ),
        );
      try {
        await tester.pumpPeopleTagsWidget(
          MaterialApp(
            locale: personSheetLocale,
            theme: TenturaTheme.light(),
            localizationsDelegates: L10n.localizationsDelegates,
            supportedLocales: L10n.supportedLocales,
            home: TenturaResponsiveScope(
              child: MultiBlocProvider(
                providers: [
                  BlocProvider<ConstellationCubit>.value(value: cubit),
                  BlocProvider(create: (_) => HomeTabReselectCubit()),
                  BlocProvider<GraphPersonContextCubit>(
                    create: (_) => FieldBodyTestGraphPersonContextCubit(),
                  ),
                  BlocProvider(create: (_) => ScreenCubit(FakeUiEffectPort())),
                ],
                child: Builder(
                  builder: (context) =>
                      context.windowClass == WindowClass.compact
                      ? personSheetHomeBranch(
                          HomeTab.constellation,
                          const ConstellationScreen(),
                        )
                      : const ConstellationScreen(),
                ),
              ),
            ),
          ),
        );
        await settlePersonSheet(tester);
        await exercise(sent);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await cubit.close();
        await getIt.popScope();
      }
    },
  );
}

void main() {
  setUpAll(loadBundledBodyFont);
  testWidgets(
    'a Field person sheet expands and saves a note with the phone keyboard open',
    (tester) async {
      final panel = find.byType(GraphPersonContextPanel);
      await _withField(tester, (_) async {
        await _openPanel(tester, _personId, panel);
        expect(_handle, findsNothing);
        final rail = tester.getRect(panel);
        final map = tester.getRect(_map);
        final tt = tester.element(_overlay).tt;
        expect(rail.width, closeTo(tt.graphPersonContextWidth, 1));
        expect(rail.right, closeTo(map.right - tt.screenHPadding, 1));
      }, size: const Size(1024, 768));

      await _withField(tester, (sent) async {
        await _openPanel(tester, _personId, panel);
        final tt = tester.element(_overlay).tt;
        final peekHeight = _sheetHeight(tester, panel);
        expect(
          peekHeight,
          closeTo(tester.getSize(_map).height * tt.fieldSheetPeekFraction, 1),
        );
        expectPersonControlAboveChrome(tester, _handle, label: 'Peek handle');

        await scrollPersonSheetTo(tester, personNoteSave);
        expectPersonControlAboveChrome(
          tester,
          personNoteSave,
          label: 'Save at peek',
        );
        expect(_sheetHeight(tester, panel), closeTo(peekHeight, 1));

        await tester.tap(_handle);
        await settlePersonSheet(tester);
        final expandedHeight = _sheetHeight(tester, panel);
        expect(expandedHeight, greaterThan(peekHeight));
        expect(expandedHeight, closeTo(_expandedHeight(tester), 1));

        await tester.tap(_handle);
        await settlePersonSheet(tester);
        expect(_sheetHeight(tester, panel), closeTo(peekHeight, 1));

        final travel = _expandedHeight(tester) - peekHeight;
        final drag = await tester.startGesture(tester.getCenter(_handle));
        await drag.moveBy(
          const Offset(0, -20),
          timeStamp: const Duration(milliseconds: 100),
        );
        await tester.pump(const Duration(milliseconds: 100));
        await drag.moveBy(
          Offset(0, -travel * 0.7),
          timeStamp: const Duration(milliseconds: 350),
        );
        await tester.pump(const Duration(milliseconds: 250));
        expect(
          _sheetHeight(tester, panel),
          greaterThan(peekHeight + travel / 2),
        );
        await drag.up(timeStamp: const Duration(milliseconds: 550));
        await settlePersonSheet(tester);
        expect(
          _sheetHeight(tester, panel),
          closeTo(_expandedHeight(tester), 1),
        );

        await scrollPersonSheetTo(tester, personNoteField);
        expectPersonControlAboveChrome(
          tester,
          personNoteField,
          label: 'Expanded note editor',
        );
        await scrollPersonSheetTo(tester, personNoteSave);
        expectPersonControlAboveChrome(
          tester,
          personNoteSave,
          label: 'Expanded Save',
        );
        await scrollPersonSheetTo(tester, personNoteField);
        expect(tester.widget<TextButton>(personNoteSave).onPressed, isNull);
        await focusPersonNoteWithKeyboard(tester);

        // Send input through the already focused connection, without scrolling
        // or focusing again after the keyboard has resized the usable area.
        tester.testTextInput.enterText(_editedNote);
        await settlePersonSheet(tester);
        expect(tester.widget<TextButton>(personNoteSave).onPressed, isNotNull);
        expectPersonControlAboveChrome(
          tester,
          personNoteField,
          label: 'Focused note editor',
          keyboardOpen: true,
        );
        expectPersonControlAboveChrome(
          tester,
          personNoteSave,
          label: 'Save',
          keyboardOpen: true,
        );
        await tester.tap(personNoteSave);
        await settlePersonSheet(tester);
        expect(
          sent
              .where((call) => call.operationName == 'PersonNoteUpsert')
              .map(
                (call) =>
                    (call.variables['subjectUserId'], call.variables['body']),
              ),
          [(_personId, _editedNote)],
        );
      });
    },
  );

  testWidgets(
    'a Field placeholder sheet expands and keeps the editor above the phone keyboard',
    (tester) async {
      await _withField(tester, (_) async {
        final panel = find.byType(PhantomContextPanel);
        await _openPanel(tester, 'fh:$_placeholderId', panel);
        final peekHeight = _sheetHeight(tester, panel);
        expectPersonControlAboveChrome(tester, _handle, label: 'Peek handle');
        await tester.tap(_handle);
        await settlePersonSheet(tester);
        expect(_sheetHeight(tester, panel), greaterThan(peekHeight));
        expect(
          _sheetHeight(tester, panel),
          closeTo(_expandedHeight(tester), 1),
        );

        await scrollPersonSheetTo(tester, personNoteField);
        expectPersonControlAboveChrome(
          tester,
          personNoteField,
          label: 'Expanded note editor',
        );
        await scrollPersonSheetTo(tester, personNoteSave);
        expectPersonControlAboveChrome(
          tester,
          personNoteSave,
          label: 'Expanded Save',
        );
        await scrollPersonSheetTo(tester, personNoteField);
        await focusPersonNoteWithKeyboard(tester);
        expectPersonControlAboveChrome(
          tester,
          personNoteField,
          label: 'Focused placeholder note editor',
          keyboardOpen: true,
        );
        expectPersonControlAboveChrome(
          tester,
          personNoteSave,
          label: 'Placeholder Save',
          keyboardOpen: true,
        );
      }, placeholder: true);
    },
  );
}
