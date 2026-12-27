import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/updates/domain/use_case/invite_accepted_setup_case.dart';
import 'package:tentura/ui/test_ids.dart';

import 'activity_offers_test_support.dart';
import 'activity_stream_test_support.dart';
import 'inbox_case_test.dart' show FakeInboxRepository;

const _joiners = ['Lena Smit', 'Luca Dias', 'Mia Chen', 'Sam Ali', 'Ari Hall'];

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

Finder _pinOf(int index) => find.byKey(
  TestIds.key(TestIds.activityPromptPin('prompt-batch-$index')),
);

/// The one prominent action on the card of joiner [index].
Finder _question(int index) => find.descendant(
  of: _pinOf(index),
  matching: find.widgetWithText(
    FilledButton,
    'What can ${_joiners[index]} help with?',
  ),
);

void _expectOwnPrompts(int count) {
  for (var index = 0; index < count; index++) {
    expect(_question(index), findsOneWidget, reason: _joiners[index]);
  }
  expect(find.textContaining('Set up access'), findsNothing);
}

void main() {
  for (final size in const [Size(390, 844), Size(1440, 900)]) {
    for (final theme in [ThemeMode.light, ThemeMode.dark]) {
      final layout =
          '${size.width.toInt()}×${size.height.toInt()} in ${theme.name} theme';
      testWidgets(
        'a single setup prompt fits with its joiner and action at $layout',
        (tester) async {
          await _pumpPrompts(tester, count: 1, size: size, theme: theme);
          _expectOwnPrompts(1);
          final avatar = find.descendant(
            of: _pinOf(0),
            matching: find.byWidgetPredicate(
              (widget) =>
                  widget is TenturaAvatar &&
                  widget.profile.shownName == _joiners.first,
            ),
          );
          expect(avatar, findsOneWidget);
          expect(
            tester.getSize(avatar),
            const Size.square(kMinInteractiveDimension),
          );
          expect(
            tester.getSize(
              find.descendant(of: avatar, matching: find.byType(ClipOval)),
            ),
            const Size.square(40),
          );
          expect(
            tester.getSize(_question(0)).height,
            greaterThanOrEqualTo(kMinInteractiveDimension),
          );
          expect(tester.takeException(), isNull);
        },
      );
    }
  }

  testWidgets('five setup prompts each have their own action', (tester) async {
    await _pumpPrompts(tester, count: 5, size: const Size(390, 3000));
    _expectOwnPrompts(5);
    expect(tester.takeException(), isNull);
  });
}
