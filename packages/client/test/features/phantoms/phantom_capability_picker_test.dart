import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:logging/logging.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/capability/capability_tag.dart';
import 'package:tentura/domain/port/capability_repository_port.dart';
import 'package:tentura/features/capability/data/repository/capability_repository.dart';
import 'package:tentura/features/capability/ui/widget/capability_chip_set.dart';
import 'package:tentura/features/phantoms/domain/entity/phantom.dart';
import 'package:tentura/features/phantoms/ui/widget/phantom_context_panel.dart';
import 'package:tentura/features/profile_view/ui/dialog/edit_capabilities_dialog.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';
import 'package:tentura/ui/util/capability_tag_presenter.dart';

import '../../support/phone_surface.dart';
import '../../support/remote_wire_harness.dart';
import '../../support/test_realtime_sync.dart';

const _phantomId = 'PH0123456789ab';
const _name = 'Анна';
const _read = 'PhantomCapabilityLabels';
const _write = 'PhantomCapabilityLabelsSet';
const _initialLabels = ['transport', 'storage'];
const _saveError = 'Could not save your labels';
final _dialog = find.byType(EditCapabilitiesDialog);
Finder _inDialog(Finder finder) =>
    find.descendant(of: _dialog, matching: finder);
Finder _chip(String slug) =>
    _inDialog(find.byKey(TestIds.key(TestIds.capabilityChip(slug))));
Finder _save(L10n l10n) =>
    _inDialog(find.widgetWithText(FilledButton, l10n.buttonSave));

void main() {
  testWidgets('saving two picked capabilities writes only the phantom labels', (
    tester,
  ) async {
    await _withPanel(tester, (l10n, sent) async {
      await _tap(tester, _chip('transport'));
      await _tap(tester, _chip('storage'));
      await _tapSave(tester, l10n);
      await _settleWhen(tester, () => _dialog.evaluate().isEmpty);
      _expectWrite(sent, _initialLabels);
    });
  });

  testWidgets(
    'the phantom context panel opens the shared picker with the phantom name and saved selections',
    (tester) async {
      await _withPanel(tester, (l10n, sent) async {
        expect(
          _inDialog(find.text(l10n.capabilityEditorTitle(_name))),
          findsOneWidget,
        );
        expect(sent, hasLength(1));
        expect(sent.single.operationName, _read);
        expect(sent.single.variables, {'phantomId': _phantomId});
        for (final slug in _initialLabels) {
          expect(
            tester.widget<FilterChip>(_chip(slug)).selected,
            isTrue,
            reason: '$slug should be preselected',
          );
        }
        expect(tester.widget<FilterChip>(_chip('tools')).selected, isFalse);
        expect(
          tester
              .widget<CapabilityChipSet>(
                _inDialog(find.byType(CapabilityChipSet)),
              )
              .automaticSlugs,
          isEmpty,
        );
      }, labels: _initialLabels);
    },
  );

  testWidgets(
    'the phantom picker reads and replaces labels for the same phantom',
    (tester) async {
      const serverLabels = ['storage', 'transport'];
      await _withPanel(tester, (l10n, sent) async {
        expect(sent, hasLength(1));
        expect(sent.single.operationName, _read);
        expect(sent.single.variables, {'phantomId': _phantomId});
        for (final slug in serverLabels) {
          expect(tester.widget<FilterChip>(_chip(slug)).selected, isTrue);
        }
        await _tap(tester, _chip('tools'));
        await _tapSave(tester, l10n);
        await _settleWhen(tester, () => _dialog.evaluate().isEmpty);
        expect(sent.map((request) => request.operationName), [_read, _write]);
        _expectWrite(sent, [...serverLabels, 'tools']);
      }, labels: serverLabels);
    },
  );

  testWidgets(
    'deselecting a saved capability replaces the labels and closes the picker',
    (tester) async {
      await _withPanel(tester, (l10n, sent) async {
        expect(tester.widget<FilterChip>(_chip('storage')).selected, isTrue);
        await _tap(tester, _chip('storage'));
        expect(tester.widget<FilterChip>(_chip('storage')).selected, isFalse);
        await _tapSave(tester, l10n);
        await _settleWhen(tester, () => _dialog.evaluate().isEmpty);
        _expectWrite(sent, ['transport']);
        expect(_dialog, findsNothing);
      }, labels: _initialLabels);
    },
  );

  testWidgets(
    'a failed save shows an error without losing the selection and allows retry',
    (tester) async {
      await _withPanel(tester, (l10n, sent) async {
        await _tap(tester, _chip('transport'));
        await _tapSave(tester, l10n);
        await _settleWhen(
          tester,
          () => find.byType(SnackBar).evaluate().isNotEmpty,
        );
        _expectWrite(sent, ['transport']);
        expect(_dialog, findsOneWidget);
        final snackbar = find.byType(SnackBar);
        expect(snackbar, findsOneWidget);
        final bar = tester.widget<SnackBar>(snackbar);
        final colors = Theme.of(tester.element(snackbar)).colorScheme;
        expect(bar.backgroundColor, colors.errorContainer);
        expect(bar.behavior, SnackBarBehavior.floating);
        expect(
          find.descendant(
            of: snackbar,
            matching: find.text(_saveError, findRichText: true),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: snackbar,
            matching: find.text(l10n.copyErrorDetails),
          ),
          findsOneWidget,
        );
        expect(tester.widget<FilterChip>(_chip('transport')).selected, isTrue);
        expect(tester.widget<FilledButton>(_save(l10n)).onPressed, isNotNull);

        await _tapSave(tester, l10n);
        await _settleWhen(tester, () => _dialog.evaluate().isEmpty);
        _expectWrite(sent, ['transport'], count: 2);
      }, rejectFirstSave: true);
    },
  );

  testWidgets(
    'search in the shared picker shows only matching capability chips',
    (tester) async {
      await _withPanel(tester, (l10n, _) async {
        expect(_chip('transport'), findsOneWidget);
        expect(_chip('storage'), findsOneWidget);
        await tester.enterText(
          find.descendant(
            of: _inDialog(find.byType(TenturaSearchField)),
            matching: find.byType(TextField),
          ),
          CapabilityTag.storage.labelOf(l10n),
        );
        await tester.pumpAndSettle();
        expect(_chip('storage'), findsOneWidget);
        expect(_inDialog(find.byType(FilterChip)), findsOneWidget);
        expect(_chip('transport'), findsNothing);
      });
    },
  );

  testWidgets(
    'the shared capability picker from the phantom context panel fits 375×667 in Russian and saves a pick',
    (tester) async {
      tester.view
        ..devicePixelRatio = 1
        ..physicalSize = kPhoneSurface;
      addTearDown(tester.view.reset);
      await _withPanel(tester, (l10n, sent) async {
        expect(MediaQuery.sizeOf(tester.element(_dialog)), kPhoneSurface);
        expect(
          _inDialog(find.text(l10n.capabilityEditorTitle(_name))),
          findsOneWidget,
        );
        expect(_inDialog(find.byType(TenturaSearchField)), findsOneWidget);
        expect(_chip('transport'), findsOneWidget);
        expect(_chip('storage'), findsOneWidget);
        expect(_save(l10n), findsOneWidget);
        expect(tester.takeException(), isNull);
        await _tap(tester, _chip('transport'));
        await _tapSave(tester, l10n);
        await _settleWhen(tester, () => _dialog.evaluate().isEmpty);
        _expectWrite(sent, ['transport']);
        expect(tester.takeException(), isNull);
      }, locale: const Locale('ru'));
    },
  );
}

Future<void> _withPanel(
  WidgetTester tester,
  Future<void> Function(L10n, List<WireSent>) scenario, {
  List<String> labels = const [],
  bool rejectFirstSave = false,
  Locale locale = const Locale('en'),
}) async {
  await tester.runAsync(() async {
    final l10n = lookupL10n(locale);
    final sent = <WireSent>[];
    await withRemoteWire(
      {
        _read: {'phantomCapabilityLabels': labels},
        _write: {'phantomCapabilityLabelsSet': true},
        'CapabilitySetViewerVisible': {'capabilitySetViewerVisible': true},
      },
      sent,
      (remote) async {
        final sync = TestRealtimeSyncPort();
        final repository = CapabilityRepository(remote, sync);
        final getIt = GetIt.I..pushNewScope();
        getIt.registerSingleton<CapabilityRepositoryPort>(repository);
        if (!getIt.isRegistered<Logger>()) {
          getIt.registerSingleton<Logger>(Logger('phantom-label-picker-test'));
        }
        try {
          final now = DateTime.utc(2026, 12, 1);
          await tester.pumpWidget(
            MaterialApp(
              theme: TenturaTheme.light(),
              builder: (_, child) => TenturaResponsiveScope(child: child!),
              locale: locale,
              localizationsDelegates: L10n.localizationsDelegates,
              supportedLocales: L10n.supportedLocales,
              home: Scaffold(
                body: PhantomContextPanel(
                  person: Phantom(
                    id: _phantomId,
                    displayName: _name,
                    hasPrivateAvatar: false,
                    ownTagIds: const [],
                    inviteState: PhantomInviteState.none,
                    createdAt: now,
                  ),
                  tags: const [],
                  nowUtc: now,
                  linkCandidates: () => const [],
                  onChanged: () async {},
                  onClose: () {},
                  onSuggestTie: () {},
                ),
              ),
            ),
          );
          expect(tester.takeException(), isNull);
          final edit = find.descendant(
            of: find.byType(PhantomContextPanel),
            matching: find.text(l10n.profileEditLabels),
          );
          expect(
            edit,
            findsOneWidget,
            reason:
                'The phantom panel must offer an action to edit its capabilities.',
          );
          await _tap(tester, edit);
          await _settleWhen(
            tester,
            () => _chip('transport').evaluate().isNotEmpty,
          );
          expect(_dialog, findsOneWidget);
          final route = ModalRoute.of(tester.element(_dialog));
          expect(route?.isCurrent, isTrue);
          for (final control in [CapabilityChipSet, TenturaSearchField]) {
            expect(_inDialog(find.byType(control)), findsOneWidget);
            expect(
              find
                  .byWidgetPredicate((widget) => widget.runtimeType == control)
                  .evaluate()
                  .where((element) => ModalRoute.of(element) == route),
              hasLength(1),
            );
          }
          await scenario(l10n, sent);
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          await getIt.popScope();
          await repository.dispose();
          await sync.dispose();
        }
      },
      errorFor: (request) =>
          rejectFirstSave &&
              request.operationName == _write &&
              sent.where((r) => r.operationName == _write).length == 1
          ? {'message': _saveError}
          : null,
    );
  });
}

Future<void> _tapSave(WidgetTester tester, L10n l10n) async {
  // Selecting a chip can scroll Save out of the lazy list's built range.
  final save = _save(l10n);
  if (save.evaluate().isEmpty) {
    await tester.scrollUntilVisible(
      save,
      -100,
      scrollable: _inDialog(
        find.byWidgetPredicate(
          (widget) =>
              widget is Scrollable &&
              widget.axisDirection == AxisDirection.down,
        ),
      ),
    );
  }
  await _tap(tester, save);
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pump();
  expect(finder.hitTestable(), findsOneWidget);
  await tester.tap(finder);
  await tester.pump();
}

Future<void> _settleWhen(WidgetTester tester, bool Function() ready) async {
  for (var i = 0; i < 80 && !ready(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 25));
    await tester.pump(const Duration(milliseconds: 25));
  }
  expect(
    ready(),
    isTrue,
    reason: 'The picker did not finish responding to the action.',
  );
  await tester.pumpAndSettle(
    const Duration(milliseconds: 25),
    EnginePhase.sendSemanticsUpdate,
    const Duration(seconds: 2),
  );
  expect(tester.takeException(), isNull);
}

void _expectWrite(List<WireSent> sent, List<String> slugs, {int count = 1}) {
  expect(
    sent.map((r) => r.operationName),
    isNot(contains('CapabilitySetViewerVisible')),
  );
  final writes = sent.where((r) => r.operationName == _write);
  expect(writes, hasLength(count));
  for (final write in writes) {
    expect(write.variables.keys, unorderedEquals(['phantomId', 'slugs']));
    expect(write.variables['phantomId'], _phantomId);
    expect(write.variables['slugs'], unorderedEquals(slugs));
  }
}
