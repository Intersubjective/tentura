import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/updates/domain/use_case/invite_accepted_setup_case.dart';
import 'package:tentura/features/updates/ui/widget/invite_accepted_setup_sheet.dart';
import 'package:tentura/features/updates/ui/widget/prompt_batch_sheet.dart';
import 'package:tentura/features/updates/ui/widget/updates_feed_pane.dart';
import 'package:tentura/ui/test_ids.dart';

import '../../support/phone_surface.dart';
import 'activity_offers_test_support.dart';
import 'activity_stream_test_support.dart';
import 'inbox_case_test.dart' show FakeInboxRepository;

const _joiners = ['Lena Smit', 'Luca Dias', 'Mia Chen', 'Sam Ali', 'Ari Hall'];
const _collapsedTitleKey = 'activityPromptCollapsedTitle';
const _collapsedMetaKey = 'activityPromptCollapsedMeta';
const _singleTitleKey = 'activityPromptSingleTitle';
const _singleMetaKey = 'activityPromptSingleMeta';
const _englishBatchTitle = 'Set up access for 5 people';
final _row = find.byType(UpdatesCollapsedInvitePromptRow);
final _pin = find.byKey(
  TestIds.key(TestIds.activityPromptPin('prompt-batch-0')),
);

final class _NamedPromptSetup extends PendingActivityPromptSetup {
  @override
  Future<Profile> fetchProfile(String subjectId) async => Profile(
    id: subjectId,
    displayName: _joiners[int.parse(subjectId.split('-').last)],
  );
}

Future<void> _pumpPrompts(
  WidgetTester tester, {
  required int count,
  Size size = const Size(390, 844),
  ThemeMode theme = ThemeMode.light,
  Locale locale = const Locale('en'),
  double textScale = 1,
}) async {
  final receipts = [
    for (var i = 0; i < count; i++)
      pendingActivityInviteReceipt(i).copyWith(title: _joiners[i]),
  ];
  final inbox = FakeInboxRepository();
  final attention = ActivityTestAttentionRepo(firstPage: receipts);
  wireActivityOffersV2(inbox: inbox, attention: attention, items: const []);
  final setup = _NamedPromptSetup();
  GetIt.I.registerSingleton<InviteAcceptedSetupPort>(setup);
  addTearDown(() => GetIt.I.unregister<InviteAcceptedSetupPort>());
  final boot = await bootActivityStream(
    inboxRepo: inbox,
    attentionRepo: attention,
    setup: setup,
  );
  addTearDown(boot.dispose);
  final prompts = await setup.fetchPrompts({
    for (final receipt in receipts) receipt.actorUserId!,
  });
  for (final entry in prompts.entries) {
    boot.stream.applyKnownPrompt(entry.key, entry.value);
  }
  await pumpActivityStream(
    tester,
    boot: boot,
    logicalSize: size,
    themeMode: theme,
    locale: locale,
    textScale: textScale,
  );
  expect(tester.takeException(), isNull);
}

Finder _inRow(Finder matching) => find.descendant(of: _row, matching: matching);
Finder _inPin(Finder matching) => find.descendant(of: _pin, matching: matching);

void _expectFaces(int count) {
  final stack = _inRow(find.byType(TenturaAvatarStack));
  expect(stack, findsOneWidget);
  expect(
    find.descendant(of: stack, matching: find.byType(TenturaAvatar)),
    findsExactly(3),
  );
  expect(
    _inRow(find.textContaining(RegExp(r'^\+\d+$'))),
    count == 3 ? findsNothing : findsOneWidget,
  );
  if (count > 3) {
    expect(
      find.descendant(of: stack, matching: find.text('+${count - 3}')),
      findsOneWidget,
    );
  }
}

void _expectEnglishBatch(WidgetTester tester, int count) {
  expect(_row, findsOneWidget);
  final title = _inRow(find.text('Set up access for $count people'));
  expect(title, findsOneWidget);
  expect(_inRow(find.text('Joined via your invites')), findsOneWidget);
  _expectFaces(count);
  final chevron = _inRow(find.byIcon(Icons.chevron_right));
  expect(chevron, findsOneWidget);
  expect(tester.getSize(chevron).width, greaterThan(0));
  expect(
    tester.getCenter(chevron).dx,
    greaterThan(tester.getTopRight(title).dx),
  );
}

Finder _expectEnglishSingle(WidgetTester tester) {
  expect(_pin, findsOneWidget);
  expect(_inPin(find.text('Lena Smit joined via your invite')), findsOneWidget);
  expect(
    _inPin(find.textContaining('Set what Lena Smit can see')),
    findsOneWidget,
  );
  final avatar = _inPin(
    find.byWidgetPredicate(
      (widget) =>
          widget is TenturaAvatar && widget.profile.shownName == _joiners.first,
    ),
  );
  expect(avatar, findsOneWidget);
  expect(
    tester.getSize(avatar),
    const Size.square(kMinInteractiveDimension),
  );
  final paintedFace = find.descendant(
    of: avatar,
    matching: find.byType(ClipOval),
  );
  expect(tester.getSize(paintedFace), const Size.square(40));
  final action = _inPin(find.widgetWithText(FilledButton, 'Set up access'));
  expect(action, findsOneWidget);
  expect(
    tester.getSize(action).height,
    greaterThanOrEqualTo(kMinInteractiveDimension),
  );
  final button = tester.widget<FilledButton>(action);
  final context = tester.element(action);
  expect(
    button.defaultStyleOf(context).backgroundColor!.resolve({}),
    Theme.of(context).colorScheme.secondaryContainer,
    reason: 'setup is a tonal, not a primary filled, action',
  );
  return action;
}

Map<String, dynamic> _catalog(String language) =>
    jsonDecode(File('l10n/app_$language.arb').readAsStringSync())
        as Map<String, dynamic>;

String _message(Map<String, dynamic> catalog, String key) {
  final message = catalog[key];
  expect(
    message,
    isA<String>().having((text) => text.trim(), 'copy', isNotEmpty),
    reason: key,
  );
  return message as String;
}

RegExp _pluralBranch(String category) =>
    RegExp('\\b$category\\s*\\{((?:[^{}]|\\{count\\})*)\\}');

void main() {
  for (final size in const [Size(390, 844), Size(1440, 900)]) {
    for (final theme in [ThemeMode.light, ThemeMode.dark]) {
      final layout =
          '${size.width.toInt()}×${size.height.toInt()} in ${theme.name} theme';
      testWidgets(
        'five setup prompts fit as one row with a face stack at $layout',
        (tester) async {
          await _pumpPrompts(tester, count: 5, size: size, theme: theme);
          _expectEnglishBatch(tester, 5);
        },
      );
      testWidgets(
        'a single setup prompt fits with its joiner and tonal action at $layout',
        (tester) async {
          await _pumpPrompts(tester, count: 1, size: size, theme: theme);
          final action = _expectEnglishSingle(tester);
          await tester.tap(action);
          await pumpActivityFrames(tester);
          final sheet = find.byType(InviteAcceptedSetupSheet);
          expect(sheet, findsOneWidget);
          expect(
            tester.widget<InviteAcceptedSetupSheet>(sheet).subjectId,
            'invitee-batch-0',
          );
          expect(tester.takeException(), isNull);
        },
      );
    }
  }

  testWidgets('exactly three setup prompts show three faces without overflow', (
    tester,
  ) async {
    await _pumpPrompts(tester, count: 3);
    _expectEnglishBatch(tester, 3);
  });

  testWidgets(
    'the batch row opens all five receipts when tapped away from its trailing icon',
    (tester) async {
      final semantics = tester.ensureSemantics();
      try {
        await _pumpPrompts(tester, count: 5);
        expect(_row, findsOneWidget);
        final button = find.semantics
            .byPredicate((node) {
              final data = node.getSemanticsData();
              return !node.isMergedIntoParent &&
                  data.flagsCollection.isButton &&
                  data.hasAction(SemanticsAction.tap) &&
                  data.label.contains(_englishBatchTitle);
            })
            .evaluate()
            .length;

        final target = find.byKey(TestIds.key(TestIds.activityPromptCollapsed));
        final bounds = tester.getRect(target);
        await tester.tapAt(bounds.centerLeft + const Offset(16, 0));
        await pumpActivityFrames(tester);
        final sheet = find.byType(PromptBatchSheet);
        expect(sheet, findsOneWidget);
        expect(
          tester
              .widget<PromptBatchSheet>(sheet)
              .receipts
              .map((receipt) => receipt.actorUserId),
          unorderedEquals([for (var i = 0; i < 5; i++) 'invitee-batch-$i']),
        );
        expect(tester.takeException(), isNull);
        expect(
          button,
          1,
          reason: 'the batch row has one named, tappable button node',
        );
      } finally {
        semantics.dispose();
      }
    },
  );

  test(
    'both catalogs include the setup messages',
    () {
      for (final language in ['en', 'ru']) {
        final catalog = _catalog(language);
        final title = _message(catalog, _collapsedTitleKey);
        _message(catalog, _collapsedMetaKey);
        for (final key in [_singleTitleKey, _singleMetaKey]) {
          expect(_message(catalog, key), contains('{name}'));
        }
        if (language == 'ru') {
          for (final category in ['one', 'few', 'many', 'other']) {
            expect(title, matches(_pluralBranch(category)));
          }
        }
      }
    },
  );

  testWidgets(
    'five Russian setup prompts use the many form on a narrow phone with larger text',
    (tester) async {
      await _pumpPrompts(
        tester,
        count: 5,
        size: kPhoneSurface,
        locale: const Locale('ru'),
        textScale: 1.3,
      );
      expect(_row, findsOneWidget);
      final catalog = _catalog('ru');
      final title = _message(catalog, _collapsedTitleKey);
      final many = _pluralBranch('many').firstMatch(title);
      expect(many, isNotNull);
      final expected = many!
          .group(1)!
          .replaceAll('{count}', '5')
          .replaceAll('#', '5');
      expect(_inRow(find.text(expected)), findsOneWidget);
      expect(
        _inRow(find.text(_message(catalog, _collapsedMetaKey))),
        findsOneWidget,
      );
      expect(_inRow(find.textContaining(RegExp('[A-Za-z]'))), findsNothing);
      _expectFaces(5);
    },
  );

  testWidgets('one Russian setup prompt fits a narrow phone with larger text', (
    tester,
  ) async {
    await _pumpPrompts(
      tester,
      count: 1,
      size: kPhoneSurface,
      locale: const Locale('ru'),
      textScale: 1.3,
    );
    expect(_pin, findsOneWidget);
    final catalog = _catalog('ru');
    final expectedTitle = _message(
      catalog,
      _singleTitleKey,
    ).replaceAll('{name}', _joiners.first);
    final expectedMeta = _message(
      catalog,
      _singleMetaKey,
    ).replaceAll('{name}', _joiners.first);
    expect(_inPin(find.text(expectedTitle)), findsOneWidget);
    expect(_inPin(find.textContaining(expectedMeta)), findsOneWidget);
    final action = _inPin(find.byType(FilledButton));
    expect(action.hitTestable(), findsOneWidget);
    expect(_inPin(find.text('Set up access')), findsNothing);
  });

  for (final textScale in [1.0, 1.3]) {
    testWidgets(
      'the setup button on a Russian prompt opens a sheet that fits the phone '
      'at text scale $textScale',
      (tester) async {
        // The platform value reaches the modal route, not only the stream.
        tester.platformDispatcher.textScaleFactorTestValue = textScale;
        addTearDown(tester.platformDispatcher.clearAllTestValues);
        await _pumpPrompts(
          tester,
          count: 1,
          size: kPhoneSurface,
          locale: const Locale('ru'),
          textScale: textScale,
        );

        await tester.tap(_inPin(find.byType(FilledButton)));
        await pumpActivityFrames(tester);

        final sheet = find.byType(InviteAcceptedSetupSheet);
        expect(sheet, findsOneWidget);
        expect(
          tester.widget<InviteAcceptedSetupSheet>(sheet).subjectId,
          'invitee-batch-0',
        );
        expect(tester.takeException(), isNull);
        for (final id in [
          TestIds.inviteAcceptedSetupSkip,
          TestIds.inviteAcceptedSetupSave,
        ]) {
          final button = find.byKey(TestIds.key(id));
          expect(button.hitTestable(), findsOneWidget);
          expect(tester.getRect(button).left, greaterThanOrEqualTo(0));
          expect(
            tester.getRect(button).right,
            lessThanOrEqualTo(kPhoneSurface.width),
          );
        }
      },
    );
  }
}
