import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:logging/logging.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/capability/person_capability_cues.dart';
import 'package:tentura/domain/port/capability_repository_port.dart';
import 'package:tentura/features/capability/data/repository/capability_repository.dart';
import 'package:tentura/features/profile_view/ui/dialog/edit_capabilities_dialog.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';

import '../../support/phone_surface.dart';
import '../../support/remote_wire_harness.dart';
import '../../support/test_realtime_sync.dart';

const _subjectId = 'Upeer00000001';
const _write = 'CapabilitySetViewerVisible';
const _saveError = 'Could not save your labels';

typedef _Save = ({List<String> slugs, Set<String> automatic});

final _dialog = find.byType(EditCapabilitiesDialog);
Finder _chip(String slug) =>
    find.byKey(TestIds.key(TestIds.capabilityChip(slug)));

void main() {
  testWidgets(
    'saving a real profile writes only the viewer-visible capabilities',
    (tester) => _withDialog(tester, (l10n, sent, saves) async {
      await _tap(tester, _chip('transport'));
      await _tap(tester, find.text(l10n.buttonSave));
      await _settleWhen(tester, () => _dialog.evaluate().isEmpty);
      expect(saves, hasLength(1));
      expect(
        saves.single.slugs,
        unorderedEquals(['storage', 'tools', 'transport']),
      );
      expect(saves.single.automatic, {'storage'});
      _expectWrites(sent, ['storage', 'tools', 'transport']);
    }),
  );

  testWidgets(
    'deselecting a saved capability writes the list without it',
    (tester) => _withDialog(tester, (l10n, sent, saves) async {
      expect(tester.widget<FilterChip>(_chip('tools')).selected, isTrue);
      await _tap(tester, _chip('tools'));
      expect(tester.widget<FilterChip>(_chip('tools')).selected, isFalse);
      await _tap(tester, find.text(l10n.buttonSave));
      await _settleWhen(tester, () => _dialog.evaluate().isEmpty);
      expect(saves.single.slugs, ['storage']);
      _expectWrites(sent, ['storage']);
    }),
  );

  testWidgets(
    'a failed save shows an error, keeps the selection and allows a retry',
    (tester) => _withDialog(tester, (l10n, sent, saves) async {
      await _tap(tester, _chip('transport'));
      await _tap(tester, find.text(l10n.buttonSave));
      await _settleWhen(
        tester,
        () => find.byType(SnackBar).evaluate().isNotEmpty,
      );
      final snackBar = find.byType(SnackBar);
      Finder shown(String text) => find.descendant(
        of: snackBar,
        matching: find.text(text, findRichText: true),
      );
      final bar = tester.widget<SnackBar>(snackBar);
      expect(
        bar.backgroundColor,
        Theme.of(tester.element(snackBar)).colorScheme.errorContainer,
      );
      expect(bar.behavior, SnackBarBehavior.floating);
      for (final text in [_saveError, l10n.copyErrorDetails]) {
        expect(shown(text), findsOneWidget);
      }
      expect(_dialog, findsOneWidget);
      expect(saves, isEmpty);
      expect(tester.widget<FilterChip>(_chip('transport')).selected, isTrue);

      await _tap(tester, find.text(l10n.buttonSave));
      await _settleWhen(tester, () => _dialog.evaluate().isEmpty);
      expect(saves, hasLength(1));
      _expectWrites(sent, ['storage', 'tools', 'transport'], count: 2);
    }, rejectFirstSave: true),
  );

  testWidgets(
    'the capability editor fits 375×667 in Russian and saves a pick',
    (tester) async {
      tester.view
        ..devicePixelRatio = 1
        ..physicalSize = kPhoneSurface;
      addTearDown(tester.view.reset);
      await _withDialog(tester, (l10n, sent, saves) async {
        expect(MediaQuery.sizeOf(tester.element(_dialog)), kPhoneSurface);
        expect(find.text(l10n.capabilityEditorTitle('Anna')), findsOneWidget);
        expect(find.byType(TenturaSearchField), findsOneWidget);
        await _tap(tester, _chip('transport'));
        await _tap(tester, find.text(l10n.buttonSave));
        await _settleWhen(tester, () => _dialog.evaluate().isEmpty);
        _expectWrites(sent, ['storage', 'tools', 'transport']);
      }, locale: const Locale('ru'));
    },
  );
}

/// Opens the editor of a registered person who has one automatic and one
/// manual capability, over a real repository and a faked transport.
Future<void> _withDialog(
  WidgetTester tester,
  Future<void> Function(L10n, List<WireSent>, List<_Save>) scenario, {
  bool rejectFirstSave = false,
  Locale locale = const Locale('en'),
}) => tester.runAsync(() async {
  final sent = <WireSent>[];
  final saves = <_Save>[];
  await withRemoteWire(
    {
      _write: {'capabilitySetViewerVisible': true},
    },
    sent,
    (remote) async {
      final sync = TestRealtimeSyncPort();
      final repository = CapabilityRepository(remote, sync);
      final getIt = GetIt.I
        ..pushNewScope()
        ..registerSingleton<CapabilityRepositoryPort>(repository);
      if (!getIt.isRegistered<Logger>()) {
        getIt.registerSingleton<Logger>(Logger('capability-editor-test'));
      }
      final l10n = lookupL10n(locale);
      try {
        await tester.pumpWidget(
          MaterialApp(
            builder: (_, child) => TenturaResponsiveScope(child: child!),
            theme: TenturaTheme.light(),
            locale: locale,
            localizationsDelegates: L10n.localizationsDelegates,
            supportedLocales: L10n.supportedLocales,
            home: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () => EditCapabilitiesDialog.show(
                    context,
                    subjectId: _subjectId,
                    subjectName: 'Anna',
                    currentVisible: const [
                      CapabilityWithSource(
                        slug: 'storage',
                        hasManualLabel: false,
                      ),
                      CapabilityWithSource(
                        slug: 'tools',
                        hasManualLabel: true,
                      ),
                    ],
                    onSaved: (slugs, automatic) => saves.add((
                      slugs: slugs.toList(),
                      automatic: automatic.toSet(),
                    )),
                  ),
                  child: Text(l10n.buttonEdit),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text(l10n.buttonEdit));
        await tester.pumpAndSettle();
        expect(_dialog, findsOneWidget);
        await scenario(l10n, sent, saves);
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await getIt.popScope();
        await repository.dispose();
        await sync.dispose();
      }
    },
    errorFor: (_) =>
        rejectFirstSave && sent.length == 1 ? {'message': _saveError} : null,
  );
});

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  expect(finder.hitTestable(), findsOneWidget);
  await tester.tap(finder);
  await tester.pump();
}

Future<void> _settleWhen(WidgetTester tester, bool Function() ready) async {
  for (var i = 0; i < 80 && !ready(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 25));
    await tester.pump(const Duration(milliseconds: 25));
  }
  expect(ready(), isTrue, reason: 'The editor did not respond to the action.');
  await tester.pump(const Duration(milliseconds: 500));
}

void _expectWrites(List<WireSent> sent, List<String> slugs, {int count = 1}) {
  expect(sent.map((request) => request.operationName), [
    for (var i = 0; i < count; i++) _write,
  ]);
  for (final (operationName: _, :variables) in sent) {
    expect(variables.keys, unorderedEquals(['subjectUserId', 'slugs']));
    expect(variables['subjectUserId'], _subjectId);
    expect(variables['slugs'], unorderedEquals(slugs));
  }
}
