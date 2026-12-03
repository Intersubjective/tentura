@TestOn('vm')
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:logging/logging.dart';
import 'package:tentura/consts.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/phantoms/data/repository/phantom_repository.dart';
import 'package:tentura/features/phantoms/domain/port/phantom_repository_port.dart';
import 'package:tentura/features/phantoms/ui/widget/phantom_create_sheet.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura_root/domain/constellation/constellation_anchor.dart';

import '../../support/people_tags_widget_harness.dart';
import '../../support/phone_surface.dart';
import '../../support/remote_wire_harness.dart';

/// Mathematical Bold Capital A…Z (U+1D400…), two UTF-16 units each.
String _mathematicalBoldLetter(int index) =>
    String.fromCharCode(0x1D400 + (index % 26));

String _mathematicalBoldName(int codePoints) => List.generate(
  codePoints,
  _mathematicalBoldLetter,
).join();

const _launchLabel = 'Open add-person sheet';

void main() {
  group('Add-person name counts Unicode code points', () {
    testWidgets(
      'two supplementary letters do not enable Save (${kTitleMinLength - 1} cp)',
      (tester) async {
        await _withOpenSheet(tester, 'en', (copy) async {
          final save = find.widgetWithText(FilledButton, copy.personCreateSave);
          expect(tester.widget<FilledButton>(save).onPressed, isNull);

          final field = _nameField(copy);
          final name = _mathematicalBoldName(kTitleMinLength - 1);
          expect(name.runes.length, kTitleMinLength - 1);
          expect(name.length, (kTitleMinLength - 1) * 2);

          await tester.enterText(field, name);
          await _settle(tester);
          expect(tester.widget<FilledButton>(save).onPressed, isNull);
        });
      },
    );

    testWidgets(
      'exactly $kTitleMaxLength supplementary letters fit and can be saved',
      (tester) async {
        final owner = _RecordingOwner();
        await _withOpenSheet(tester, 'en', (copy) async {
          final name = _mathematicalBoldName(kTitleMaxLength);
          expect(name.runes.length, kTitleMaxLength);
          expect(name.length, kTitleMaxLength * 2);

          await tester.enterText(_nameField(copy), name);
          await _settle(tester);

          final save = find.widgetWithText(FilledButton, copy.personCreateSave);
          expect(tester.widget<FilledButton>(save).onPressed, isNotNull);
          await tester.ensureVisible(save);
          await _settle(tester);
          await tester.tap(save.hitTestable());
          await _settle(tester);

          expect(owner.requestedNames, [name]);
        }, owner: owner);
      },
    );

    testWidgets(
      'input formatter caps at $kTitleMaxLength code points, not UTF-16 units',
      (tester) async {
        await _withOpenSheet(tester, 'en', (copy) async {
          final overlong = _mathematicalBoldName(kTitleMaxLength + 1);
          await tester.enterText(_nameField(copy), overlong);
          await _settle(tester);

          final editable = tester.widget<EditableText>(
            find.descendant(
              of: _nameField(copy),
              matching: find.byType(EditableText),
            ),
          );
          expect(editable.controller.text.runes.length, kTitleMaxLength);
          expect(
            editable.controller.text,
            _mathematicalBoldName(kTitleMaxLength),
          );
        });
      },
    );

    testWidgets('375×667 RU: sheet title fits with code-point name rules', (
      tester,
    ) async {
      await usePhoneSurface(tester);
      await _withOpenSheet(tester, 'ru', (copy) async {
        expect(find.text(copy.personCreateCanvasAction), findsOneWidget);
        final title = find.text(copy.personCreateCanvasAction);
        expect(tester.takeException(), isNull);
        await tester.ensureVisible(title);
        expect(tester.getRect(title).width, lessThanOrEqualTo(375));

        final save = find.widgetWithText(FilledButton, copy.personCreateSave);
        await tester.enterText(
          _nameField(copy),
          _mathematicalBoldName(kTitleMinLength - 1),
        );
        await _settle(tester);
        expect(tester.widget<FilledButton>(save).onPressed, isNull);
      });
    });
  });
}

Finder _nameField(L10n copy) => find.byWidgetPredicate(
  (widget) =>
      widget is TextField &&
      widget.decoration?.labelText == copy.personCreateName,
);

Future<void> _settle(WidgetTester tester) => tester.pumpAndSettle(
  const Duration(milliseconds: 40),
  EnginePhase.sendSemanticsUpdate,
  const Duration(seconds: 3),
);

Future<void> _withOpenSheet(
  WidgetTester tester,
  String locale,
  Future<void> Function(L10n copy) exercise, {
  _RecordingOwner? owner,
}) async {
  await usePhoneSurface(tester);
  final records = owner ?? _RecordingOwner();
  await withRemoteWire(
    {},
    records.sent,
    (remote) async {
      final services = GetIt.I..pushNewScope();
      addTearDown(services.popScope);
      services
        ..registerSingleton<Logger>(Logger.detached('PhantomCreateSheet'))
        ..registerSingleton<PhantomRepositoryPort>(PhantomRepository(remote));

      try {
        await tester.pumpPeopleTagsWidget(
          MaterialApp(
            locale: Locale(locale),
            theme: TenturaTheme.light(),
            localizationsDelegates: L10n.localizationsDelegates,
            supportedLocales: L10n.supportedLocales,
            home: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () => unawaited(
                    showPhantomCreateSheet(
                      context,
                      position: const ConstellationAnchorPosition(
                        xUnits: 1,
                        yUnits: 1,
                        coordinateSpaceVersion: 1,
                      ),
                      onPhotoSaved: () async {},
                      onImportContacts: (_) async {},
                    ),
                  ),
                  child: const Text(_launchLabel),
                ),
              ),
            ),
          ),
        );
        final launcher = find.text(_launchLabel);
        final copy = L10n.of(tester.element(launcher))!;
        await tester.tap(launcher);
        await _settle(tester);
        await exercise(copy);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
      }
    },
    responseFor: records.respond,
  );
}

final class _RecordingOwner {
  final sent = <WireSent>[];
  final requestedNames = <String>[];

  Future<Map<String, dynamic>> respond(WireSent call) async {
    switch (call.operationName) {
      case 'PhantomCreate':
        final name = call.variables['name']! as String;
        requestedNames.add(name);
        return {'phantomCreate': 'PH000000000001'};
      default:
        return {};
    }
  }
}
