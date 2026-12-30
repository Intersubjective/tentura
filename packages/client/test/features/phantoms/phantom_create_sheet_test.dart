@TestOn('vm')
@Tags(['add-person-lifecycle'])
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:logging/logging.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tentura/consts.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/home/ui/widget/home_bottom_navigation_bar.dart';
import 'package:tentura/features/home/ui/widget/home_rail_layout.dart';
import 'package:tentura/features/phantoms/data/repository/phantom_repository.dart';
import 'package:tentura/features/phantoms/domain/port/phantom_repository_port.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura_root/domain/constellation/constellation_anchor.dart';

import '../../../integration_test/support/add_person_sheet_controls.dart';
import '../../support/people_tags_widget_harness.dart';
import '../../support/phone_surface.dart';
import '../../support/remote_wire_harness.dart';
import 'fixtures/open_add_person.dart';

/// Mathematical Bold Capital A…Z (U+1D400…), two UTF-16 units each.
String _mathematicalBoldLetter(int index) =>
    String.fromCharCode(0x1D400 + (index % 26));

String _mathematicalBoldName(int codePoints) => List.generate(
  codePoints,
  _mathematicalBoldLetter,
).join();

const _launchLabel = 'Open add-person sheet';

void main() {
  group('Prefilled name', () {
    testWidgets(
      'empty inputs close cleanly; an untouched name saves and reports its ID',
      (
        tester,
      ) async {
        for (final initialName in [omittedInitialName, null, '']) {
          final owner = _RecordingOwner();
          await _withOpenSheet(
            tester,
            'ru',
            (copy) async {
              expect(_nameText(tester, copy), isEmpty);
              expect(
                tester.widget<FilledButton>(addPersonAction('ru')).onPressed,
                isNull,
              );
              await tester.tap(find.byTooltip(copy.buttonClose));
              await _settle(tester);
              expect(_nameField(copy), findsNothing);
              expect(find.byType(TenturaConfirmDialog), findsNothing);
              expect(owner.requestedNames, isEmpty);
            },
            initialName: initialName,
            owner: owner,
          );
        }

        const name = 'Анна';
        final owner = _RecordingOwner();
        final ids = <String>[];
        var saves = 0;
        await _withOpenSheet(
          tester,
          'ru',
          (copy) async {
            expect(_nameText(tester, copy), name);
            await _savePrefill(tester, copy, owner, name);
            expect(ids, [_RecordingOwner.createdId]);
            expect(saves, 1);
          },
          initialName: name,
          owner: owner,
          onPersonCreated: (id) async => ids.add(id),
          onSaved: () async {
            saves++;
          },
        );
      },
    );

    for (final replacement in ['Анна Соседка', '']) {
      testWidgets(
        replacement.isEmpty
            ? 'clearing the name survives a keyboard and window resize'
            : 'editing the name survives a keyboard and window resize and saves the edit',
        (tester) async {
          tester.view.devicePixelRatio = 1;
          tester.view.physicalSize = kPhoneSurface;
          addTearDown(tester.view.reset);
          final owner = _RecordingOwner();
          await _withOpenSheet(
            tester,
            'ru',
            (copy) async {
              expect(_nameText(tester, copy), 'Анна');
              await tester.enterText(_nameField(copy), replacement);
              await _settle(tester);
              tester.view.viewInsets = const FakeViewPadding(bottom: 307);
              await _settle(tester);
              expect(_nameText(tester, copy), replacement);
              final save = addPersonAction('ru');
              expect(
                tester.widget<FilledButton>(save).onPressed,
                replacement.isEmpty ? isNull : isNotNull,
              );
              tester.view.resetViewInsets();
              const resized = Size(410, 720);
              tester.view.physicalSize = resized;
              await tester.binding.setSurfaceSize(resized);
              addTearDown(() => tester.binding.setSurfaceSize(null));
              await _settle(tester);
              expect(_nameText(tester, copy), replacement);
              if (replacement.isEmpty) {
                expect(tester.widget<FilledButton>(save).onPressed, isNull);
                expect(owner.requestedNames, isEmpty);
              } else {
                await _savePrefill(tester, copy, owner, replacement);
              }
            },
            initialName: 'Анна',
            owner: owner,
          );
        },
      );
    }

    for (final (label, initialName, sentName) in [
      ('surrounding spaces', '  Анна  ', 'Анна'),
      (
        'the Unicode limit',
        _mathematicalBoldName(kTitleMaxLength),
        _mathematicalBoldName(kTitleMaxLength),
      ),
      (
        'one supplementary letter over the limit',
        _mathematicalBoldName(kTitleMaxLength + 1),
        _mathematicalBoldName(kTitleMaxLength),
      ),
    ]) {
      testWidgets('$label saves with typed-input normalization', (
        tester,
      ) async {
        final owner = _RecordingOwner();
        await _withOpenSheet(
          tester,
          'ru',
          (copy) async {
            final shown = _nameText(tester, copy);
            expect(
              label == 'surrounding spaces' ? shown.trim() : shown,
              sentName,
            );
            await _savePrefill(tester, copy, owner, sentName);
          },
          initialName: initialName,
          owner: owner,
        );
      });
    }

    testWidgets('whitespace and too few supplementary letters cannot save', (
      tester,
    ) async {
      for (final initialName in [
        '   ',
        _mathematicalBoldName(kTitleMinLength - 1),
      ]) {
        final owner = _RecordingOwner();
        await _withOpenSheet(
          tester,
          'ru',
          (copy) async {
            final shown = _nameText(tester, copy);
            expect(shown.trim(), initialName.trim());
            expect(
              tester.widget<FilledButton>(addPersonAction('ru')).onPressed,
              isNull,
            );
            expect(owner.requestedNames, isEmpty);
          },
          initialName: initialName,
          owner: owner,
        );
      }
    });
  });

  testWidgets('the avatar menu applies an emoji to the add-person draft', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    await _withOpenSheet(tester, 'ru', (copy) async {
      final avatar = find.byTooltip(copy.personCreateAvatar);
      final save = addPersonAction(copy.localeName);
      expect(avatar, findsOneWidget);
      expect(save, findsOneWidget);
      await tester.tap(avatar);
      await _settle(tester);

      final emojiAction = find.text(copy.composerEmojiButtonTooltip);
      expect(emojiAction, findsOneWidget);
      expect(find.text(copy.personPhotoAdd), findsOneWidget);
      expect(find.text(copy.personCreateAvatarRemove), findsNothing);
      await tester.tap(emojiAction);
      await _settle(tester);
      const emoji = '😀';
      final choice = find.text(emoji).hitTestable();
      expect(choice, findsWidgets);
      await tester.tap(choice.first);
      await _settle(tester);
      await tester.pump(kTenturaSheetCloseTapShield);
      expect(
        find.descendant(of: avatar, matching: find.text(emoji)),
        findsOneWidget,
      );
      expect(save, findsOneWidget);

      await tester.tap(avatar);
      await _settle(tester);
      final remove = find.text(copy.personCreateAvatarRemove);
      expect(remove, findsOneWidget);
      await tester.tap(remove);
      await _settle(tester);
      expect(
        find.descendant(of: avatar, matching: find.text(emoji)),
        findsNothing,
      );
    });
  });

  testWidgets(
    'The add action stays on the root sheet above the home navigation bar',
    (
      tester,
    ) async {
      final owner = _RecordingOwner();
      await _withOpenSheet(
        tester,
        'ru',
        (copy) async {
          final nav = find.byType(HomeBottomNavigationBar);
          expect(nav, findsOneWidget);
          const name = 'Анна';
          await tester.enterText(_nameField(copy), name);
          await _settle(tester);

          final save = addPersonAction(copy.localeName);
          expect(save, findsOneWidget);
          expect(tester.widget<FilledButton>(save).onPressed, isNotNull);
          final button = tester.getRect(save);
          final view = tester.getRect(find.byType(BottomSheet));
          expect(button.top, greaterThanOrEqualTo(view.top));
          expect(view.bottom, greaterThan(tester.getTopLeft(nav).dy));
          expect(button.bottom, lessThanOrEqualTo(view.bottom));
          expect(
            save.hitTestable(at: const Alignment(0, -0.9)),
            findsOneWidget,
          );
          expect(save.hitTestable(at: const Alignment(0, 0.9)), findsOneWidget);
          await tester.tap(save);
          await _settle(tester);
          expect(owner.requestedNames, [name]);
          expect(personAddedHeading(copy.localeName, name), findsOneWidget);
        },
        owner: owner,
        showHomeBar: true,
      );
    },
  );

  group('Add-person name counts Unicode code points', () {
    testWidgets(
      'two supplementary letters do not enable Save (${kTitleMinLength - 1} cp)',
      (tester) async {
        await _withOpenSheet(tester, 'en', (copy) async {
          final save = addPersonAction(copy.localeName);
          expect(save, findsOneWidget);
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

          final save = addPersonAction(copy.localeName);
          expect(save, findsOneWidget);
          expect(tester.widget<FilledButton>(save).onPressed, isNotNull);
          await tester.ensureVisible(save);
          await _settle(tester);
          await tester.tap(save.hitTestable());
          await _settle(tester);

          expect(owner.requestedNames, [name]);
          expect(personAddedHeading(copy.localeName, name), findsOneWidget);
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
          expect(addPersonAction(copy.localeName), findsOneWidget);
          expect(editable.controller.text.runes.length, kTitleMaxLength);
          expect(
            editable.controller.text,
            _mathematicalBoldName(kTitleMaxLength),
          );
        });
      },
    );

    testWidgets(
      'The phone sheet title is fully visible below its drag handle',
      (tester) async {
        await _withOpenSheet(tester, 'ru', (copy) async {
          final sheet = find.byType(BottomSheet);
          final nav = find.byType(HomeBottomNavigationBar);
          expect(sheet, findsOneWidget);
          expect(nav, findsOneWidget);
          final dismissLabel = MaterialLocalizations.of(
            tester.element(sheet),
          ).modalBarrierDismissLabel;
          final handle = find.descendant(
            of: sheet,
            matching: find.byWidgetPredicate(
              (widget) =>
                  widget is Semantics &&
                  widget.container &&
                  widget.properties.label == dismissLabel,
            ),
          );
          expect(handle, findsOneWidget);

          final title = find.text(copy.personCreateTitle);
          expect(title, findsOneWidget);
          expect(
            tester
                .widget<TenturaSheetHeader>(find.byType(TenturaSheetHeader))
                .title,
            copy.personCreateTitle,
          );
          final scrollable = find
              .ancestor(
                of: title,
                matching: find.byType(Scrollable),
              )
              .first;
          expect(tester.state<ScrollableState>(scrollable).position.pixels, 0);
          final paragraph = tester.renderObject<RenderParagraph>(
            find.descendant(of: title, matching: find.byType(RichText)),
          );
          expect(paragraph.didExceedMaxLines, isFalse);
          final visible = tester
              .getRect(sheet)
              .intersect(tester.getRect(scrollable))
              .intersect(
                Rect.fromLTRB(
                  0,
                  0,
                  kPhoneSurface.width,
                  tester.getTopLeft(nav).dy,
                ),
              );
          final bounds = tester.getRect(title);
          expect(
            bounds.top,
            greaterThanOrEqualTo(tester.getBottomLeft(handle).dy),
          );
          expect(bounds.left, greaterThanOrEqualTo(visible.left));
          expect(bounds.top, greaterThanOrEqualTo(visible.top));
          expect(bounds.right, lessThanOrEqualTo(visible.right));
          expect(bounds.bottom, lessThanOrEqualTo(visible.bottom));
          expect(tester.takeException(), isNull);

          final save = addPersonAction(copy.localeName);
          expect(save, findsOneWidget);
          await tester.enterText(
            _nameField(copy),
            _mathematicalBoldName(kTitleMinLength - 1),
          );
          await _settle(tester);
          expect(tester.widget<FilledButton>(save).onPressed, isNull);
        }, showHomeBar: true);
      },
    );
  });
}

String _nameText(WidgetTester tester, L10n copy) => tester
    .widget<EditableText>(
      find.descendant(
        of: _nameField(copy),
        matching: find.byType(EditableText),
      ),
    )
    .controller
    .text;

Future<void> _savePrefill(
  WidgetTester tester,
  L10n copy,
  _RecordingOwner owner,
  String name,
) async {
  final save = addPersonAction(copy.localeName);
  expect(tester.widget<FilledButton>(save).onPressed, isNotNull);
  await tester.ensureVisible(save);
  await _settle(tester);
  await tester.tap(save.hitTestable());
  await _settle(tester);
  expect(owner.requestedNames, [name]);
  expect(personAddedHeading(copy.localeName, name), findsOneWidget);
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
  bool showHomeBar = false,
  Object? initialName = omittedInitialName,
  Future<void> Function(String)? onPersonCreated,
  Future<void> Function()? onSaved,
}) async {
  final open = bindAddPerson(
    initialName: initialName,
    onPersonCreated: onPersonCreated,
    onSaved: onSaved,
    position: const ConstellationAnchorPosition(
      xUnits: 1,
      yUnits: 1,
      coordinateSpaceVersion: 1,
    ),
    onImportContacts: (_) async {},
  );
  await usePhoneSurface(tester);
  if (showHomeBar) {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = kPhoneSurface;
    addTearDown(tester.view.reset);
  }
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
        final launcherBody = Builder(
          builder: (context) => TextButton(
            onPressed: () => unawaited(
              open(context),
            ),
            child: const Text(_launchLabel),
          ),
        );
        await tester.pumpPeopleTagsWidget(
          MaterialApp(
            locale: Locale(locale),
            theme: TenturaTheme.light(),
            localizationsDelegates: L10n.localizationsDelegates,
            supportedLocales: L10n.supportedLocales,
            home: showHomeBar
                ? HomeRailLayout.compact(
                    bottomBar: HomeBottomNavigationBar(
                      selectedIndex: 0,
                      onDestinationSelected: (_) {},
                      destinations: const [
                        HomeNavDestination(
                          icon: Icon(Icons.map_outlined),
                          selectedIcon: Icon(Icons.map),
                          label: 'Карта',
                        ),
                      ],
                    ),
                    child: Navigator(
                      onGenerateRoute: (_) => MaterialPageRoute<void>(
                        builder: (_) => Scaffold(body: launcherBody),
                      ),
                    ),
                  )
                : Scaffold(body: launcherBody),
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
  static const createdId = 'PH000000000001';
  final sent = <WireSent>[];
  final requestedNames = <String>[];

  Future<Map<String, dynamic>> respond(WireSent call) async {
    switch (call.operationName) {
      case 'PhantomCreate':
        final name = call.variables['name']! as String;
        requestedNames.add(name);
        return {'phantomCreate': createdId};
      default:
        return {};
    }
  }
}
