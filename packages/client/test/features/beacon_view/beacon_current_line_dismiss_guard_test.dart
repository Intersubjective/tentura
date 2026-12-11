import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';

import 'package:tentura/design_system/tentura_theme.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_current_line_sheet.dart';
import 'package:tentura/features/beacon_threads/domain/use_case/beacon_threads_case.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../beacon_threads/room_cubit_fakes.dart';

Future<void> _pumpSheet(
  WidgetTester tester, {
  String initialText = 'Ship the beta',
}) async {
  await tester.pumpWidget(
    MaterialApp(
      locale: const Locale('en'),
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      theme: TenturaTheme.light(),
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => showBeaconCurrentLineSheet(
              context,
              beaconId: 'beacon-1',
              initialText: initialText,
              baseRevision: 0,
            ),
            child: const Text('open'),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
}

void main() {
  setUp(() {
    if (GetIt.I.isRegistered<BeaconThreadsCase>()) {
      GetIt.I.unregister<BeaconThreadsCase>();
    }
    GetIt.I.registerSingleton<BeaconThreadsCase>(
      roomCubitMakeCase(FakeBeaconThreadsRepository(userId: 'user-1')),
    );
  });

  tearDown(() async {
    if (GetIt.I.isRegistered<BeaconThreadsCase>()) {
      await GetIt.I.unregister<BeaconThreadsCase>();
    }
  });

  testWidgets('Save is enabled only while the current line has changed', (
    tester,
  ) async {
    await _pumpSheet(tester);
    final field = find.byType(TextField);
    final save = find.widgetWithText(
      FilledButton,
      MaterialLocalizations.of(tester.element(field)).saveButtonLabel,
    );
    String editorText() => tester.widget<TextField>(field).controller!.text;
    bool saveEnabled() => tester.widget<FilledButton>(save).onPressed != null;

    final original = editorText();
    expect(original, 'Ship the beta');
    final enabledOnOpen = saveEnabled();

    await tester.enterText(field, 'New plan line');
    await tester.pumpAndSettle();
    expect(editorText(), 'New plan line');
    expect(saveEnabled(), isTrue);

    await tester.enterText(field, original);
    await tester.pumpAndSettle();
    expect(editorText(), original);
    expect(
      (enabledOnOpen, saveEnabled()),
      (false, false),
      reason:
          'Save is disabled both before editing and after restoring the '
          'original nonempty line',
    );
  });

  testWidgets('Barrier tap with unchanged text closes immediately', (
    tester,
  ) async {
    await _pumpSheet(tester);

    expect(find.byType(TextField), findsOneWidget);

    await tester.tapAt(const Offset(20, 20));
    await tester.pumpAndSettle();

    expect(find.text('Leave without saving?'), findsNothing);
    expect(find.byType(TextField), findsNothing);
  });

  testWidgets('Barrier tap with edited text prompts discard', (tester) async {
    await _pumpSheet(tester);

    await tester.enterText(find.byType(TextField), 'New plan line');
    await tester.pumpAndSettle();

    await tester.tapAt(const Offset(20, 20));
    await tester.pumpAndSettle();

    expect(find.text('Leave without saving?'), findsOneWidget);
    expect(find.byType(TextField), findsOneWidget);

    await tester.tap(find.text('Leave and discard'));
    await tester.pumpAndSettle();

    expect(find.byType(TextField), findsNothing);
  });

  // #444: the Next step sheet had no Cancel or ✕.
  testWidgets('the Close button closes the unchanged sheet', (tester) async {
    await _pumpSheet(tester);

    await tester.tap(
      find.byTooltip(lookupL10n(const Locale('en')).buttonClose),
    );
    await tester.pumpAndSettle();

    expect(find.byType(TextField), findsNothing);
  });

  testWidgets('the Close button asks before dropping an edit', (tester) async {
    await _pumpSheet(tester);
    await tester.enterText(find.byType(TextField), 'New plan line');
    await tester.pumpAndSettle();

    await tester.tap(
      find.byTooltip(lookupL10n(const Locale('en')).buttonClose),
    );
    await tester.pumpAndSettle();

    expect(find.text('Leave without saving?'), findsOneWidget);
  });
}
