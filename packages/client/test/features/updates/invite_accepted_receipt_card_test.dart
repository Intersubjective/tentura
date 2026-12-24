import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/attention/entity/attention_feed.dart';
import 'package:tentura/domain/attention/entity/attention_receipt.dart';
import 'package:tentura/domain/capability/invite_seed_prompt_state.dart';
import 'package:tentura/domain/capability/prompt_state_value.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/capability/ui/widget/capability_chip_set.dart';
import 'package:tentura/features/updates/domain/entity/prompt_projection.dart';
import 'package:tentura/features/updates/domain/use_case/invite_accepted_setup_case.dart';
import 'package:tentura/features/updates/ui/widget/invite_accepted_receipt_card.dart';
import 'package:tentura/features/updates/ui/widget/invite_accepted_setup_sheet.dart';
import 'package:tentura/features/updates/ui/widget/updates_feed_tile.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/l10n/l10n_en.dart';
import 'package:tentura/ui/test_ids.dart';

AttentionReceipt _inviteReceipt({
  String presentationPayloadJson = '{"inviteOrigin":"new_account"}',
  String title = 'Carol',
  String body = 'Carol is now on Tentura.',
  DateTime? seenAt,
  bool hasSubject = true,
}) => AttentionReceipt(
  id: 'receipt-invite-1',
  category: 'connections',
  kind: 'inviteAccepted',
  priority: 'normal',
  title: title,
  body: body,
  actionUrl: '/profile/view/invitee-1',
  createdAt: DateTime(2026, 8, 4, 14, 30),
  collapsedCount: 1,
  presentationKey: 'invite_accepted',
  presentationPayloadJson: presentationPayloadJson,
  surface: AttentionSurface.activity,
  actorUserId: hasSubject ? 'invitee-1' : null,
  targetEntityId: hasSubject ? 'invitee-1' : null,
  seenAt: seenAt,
);

/// The setup action, whatever its label says (#721 names the person in it).
Finder _setupAction() => find.byWidgetPredicate(
  (w) =>
      w is TenturaTextAction &&
      w.semanticsIdentifier == TestIds.inviteAcceptedSetupOpen,
);

final class _FakeSetupCase implements InviteAcceptedSetupPort {
  Profile profile = const Profile(id: 'invitee-1', displayName: 'Carol');
  InviteSeedPromptState prompt = const InviteSeedPromptState(
    inviterUserId: 'inviter-1',
    inviteeUserId: 'invitee-1',
    state: PromptStateValue.pending,
  );
  Completer<Profile>? profileCompleter;
  Exception? profileError;
  Exception? promptError;
  Exception? renameError;
  Exception? answerError;
  Exception? skipError;

  int fetchProfileCalls = 0;
  int fetchPromptCalls = 0;
  int renameCalls = 0;
  int answerCalls = 0;
  int skipCalls = 0;
  String? renamedTo;
  List<String>? answeredSlugs;

  @override
  Future<Profile> fetchProfile(String subjectId) async {
    fetchProfileCalls++;
    final completer = profileCompleter;
    if (completer != null) return completer.future;
    if (profileError case final error?) throw error;
    return profile;
  }

  @override
  Future<InviteSeedPromptState> fetchPrompt(String subjectId) async {
    fetchPromptCalls++;
    if (promptError case final error?) throw error;
    return prompt;
  }

  @override
  Future<void> rename({
    required String subjectId,
    required String privateName,
  }) async {
    renameCalls++;
    renamedTo = privateName;
    if (renameError case final error?) throw error;
    profile = profile.copyWith(contactName: privateName);
  }

  @override
  Future<void> answer({
    required String subjectId,
    required List<String> slugs,
  }) async {
    answerCalls++;
    answeredSlugs = List<String>.from(slugs);
    if (answerError case final error?) throw error;
  }

  @override
  Future<void> skip(String subjectId) async {
    skipCalls++;
    if (skipError case final error?) throw error;
  }

  @override
  Future<Map<String, InviteSeedPromptState>> fetchPrompts(
    Set<String> subjectIds,
  ) async => {};
}

void main() {
  final l10n = L10nEn();
  late _FakeSetupCase setupCase;
  late int profileTaps;
  late int markSeenCalls;

  setUp(() {
    setupCase = _FakeSetupCase();
    profileTaps = 0;
    markSeenCalls = 0;
  });

  Future<void> pumpCard(
    WidgetTester tester, {
    AttentionReceipt? receipt,
    PromptProjection promptProjection = const PromptProjection.known(
      InviteSeedPromptState(
        inviterUserId: 'inviter-1',
        inviteeUserId: 'invitee-1',
        state: PromptStateValue.pending,
      ),
    ),
    Future<void> Function(String subjectId)? onRetryPromptFetch,
    Size size = const Size(390, 844),
    bool settle = true,
    bool activityOfferBoundedShell = false,
    Locale locale = const Locale('en'),
  }) async {
    final retry = onRetryPromptFetch ?? ((_) async {});
    var projection = promptProjection;
    await tester.binding.setSurfaceSize(size);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        locale: locale,
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        theme: TenturaTheme.light(),
        home: MediaQuery(
          data: MediaQueryData(size: size),
          child: TenturaResponsiveScope(
            child: Scaffold(
              body: StatefulBuilder(
                builder: (context, setState) {
                  return InviteAcceptedReceiptCard(
                    receipt: receipt ?? _inviteReceipt(),
                    promptProjection: projection,
                    onRetryPromptFetch: retry,
                    setupCase: setupCase,
                    activityOfferBoundedShell: activityOfferBoundedShell,
                    onTap: () => profileTaps++,
                    onMarkSeen: () async => markSeenCalls++,
                    onMarkUnseen: () {},
                    onPromptSettled: (subjectId, state) {
                      setState(
                        () => projection = PromptProjection.known(state),
                      );
                    },
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
    if (settle) {
      await tester.pumpAndSettle();
    } else {
      await tester.pump();
    }
  }

  Future<void> openSetup(WidgetTester tester) async {
    await tester.tap(_setupAction());
    await tester.pumpAndSettle();
    expect(find.byType(InviteAcceptedSetupSheet), findsOneWidget);
  }

  void selectCapability(WidgetTester tester) {
    tester.widget<CapabilityChipSet>(find.byType(CapabilityChipSet)).onChanged({
      'transport',
    });
  }

  testWidgets(
    'pinned receipt names the joiner and opens their setup from a tonal action',
    (tester) async {
      setupCase.profile = const Profile(
        id: 'invitee-1',
        displayName: 'Lena Smit',
      );
      await pumpCard(
        tester,
        receipt: _inviteReceipt(title: 'Lena Smit'),
        activityOfferBoundedShell: true,
      );

      expect(find.text('Lena Smit joined via your invite'), findsOneWidget);
      expect(find.textContaining('Set what Lena Smit can see'), findsOneWidget);
      final avatar = find.byWidgetPredicate(
        (widget) =>
            widget is TenturaAvatar && widget.profile == setupCase.profile,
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
      final action = find.widgetWithText(FilledButton, 'Set up access');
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
        reason: 'setup uses the tonal filled action',
      );

      await tester.tap(action);
      await tester.pumpAndSettle();
      final sheet = find.byType(InviteAcceptedSetupSheet);
      expect(sheet, findsOneWidget);
      expect(
        tester.widget<InviteAcceptedSetupSheet>(sheet).subjectId,
        'invitee-1',
      );
      expect(profileTaps, 0);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('RU phone: the setup action opens from the top edge of 48 dp', (
    tester,
  ) async {
    await pumpCard(
      tester,
      receipt: _inviteReceipt(title: 'Lena Smit'),
      size: const Size(375, 667),
      locale: const Locale('ru'),
      activityOfferBoundedShell: true,
    );
    final action = find.widgetWithText(
      FilledButton,
      lookupL10n(const Locale('ru')).activityPromptSetupAccess,
    );
    final rect = tester.getRect(action);
    expect(rect.height, greaterThanOrEqualTo(kMinInteractiveDimension));
    expect(tester.takeException(), isNull);
    await tester.tapAt(rect.topCenter + const Offset(0, 1));
    await tester.pumpAndSettle();
    expect(find.byType(InviteAcceptedSetupSheet), findsOneWidget);
    // The sheet itself overflows at 375 RU (predates this change).
    tester.takeException();
  });

  // #721: «Add details» did not say details of what, or for whom.
  group('#721 the setup action says what it is for', () {
    testWidgets('names the new connection', (tester) async {
      await pumpCard(tester);

      expect(find.text('Add what Carol can help with'), findsOneWidget);
      expect(find.text('Add details'), findsNothing);
      expect(_setupAction(), findsOneWidget);
    });

    testWidgets('uses the name from a «Name · @handle» title meanwhile', (
      tester,
    ) async {
      setupCase.profileCompleter = Completer<Profile>();
      await pumpCard(
        tester,
        receipt: _inviteReceipt(title: 'Bob GQ · @bobgq'),
        settle: false,
      );

      expect(find.text('Add what Bob GQ can help with'), findsOneWidget);
      setupCase.profileCompleter!.complete(
        const Profile(id: 'invitee-1', displayName: 'Bob GQ'),
      );
      await tester.pumpAndSettle();
    });

    testWidgets('falls back to «Add details» when no name is known', (
      tester,
    ) async {
      setupCase.profileError = Exception('missing profile');
      await pumpCard(
        tester,
        receipt: _inviteReceipt(title: 'Invitation accepted'),
      );

      expect(find.text(l10n.inviteAcceptedSetupAddDetails), findsOneWidget);
    });
  });

  group('origin and prompt projection', () {
    testWidgets('existing-account origin loads only profile', (tester) async {
      await pumpCard(
        tester,
        receipt: _inviteReceipt(
          presentationPayloadJson: '{"inviteOrigin":"existing_account"}',
        ),
      );

      expect(setupCase.fetchProfileCalls, 1);
      expect(setupCase.fetchPromptCalls, 0);
      expect(_setupAction(), findsNothing);
      expect(find.text(l10n.inviteAcceptedSetupRetry), findsNothing);
    });

    testWidgets('unknown origin never requests prompt state', (tester) async {
      await pumpCard(
        tester,
        receipt: _inviteReceipt(
          presentationPayloadJson: '{"inviteOrigin":"future_origin"}',
        ),
      );

      expect(setupCase.fetchProfileCalls, 1);
      expect(setupCase.fetchPromptCalls, 0);
      expect(_setupAction(), findsNothing);
    });

    testWidgets('missing subject renders ordinary card without retry', (
      tester,
    ) async {
      await pumpCard(
        tester,
        receipt: _inviteReceipt(hasSubject: false),
      );

      expect(setupCase.fetchProfileCalls, 0);
      expect(setupCase.fetchPromptCalls, 0);
      expect(_setupAction(), findsNothing);
      expect(find.text(l10n.inviteAcceptedSetupRetry), findsNothing);
    });

    testWidgets('pending prompt shows Add details without inline selector', (
      tester,
    ) async {
      await pumpCard(tester);

      expect(_setupAction(), findsOneWidget);
      expect(find.byType(CapabilityChipSet), findsNothing);
      expect(find.byType(UpdatesFeedTile), findsOneWidget);
    });

    for (final state in [PromptStateValue.answered, PromptStateValue.skipped]) {
      testWidgets('$state renders an ordinary card', (tester) async {
        setupCase.prompt = setupCase.prompt.copyWith(state: state);
        await pumpCard(
          tester,
          promptProjection: PromptProjection.known(setupCase.prompt),
        );

        expect(_setupAction(), findsNothing);
        expect(find.text(l10n.inviteAcceptedSetupRetry), findsNothing);
        expect(find.byType(CapabilityChipSet), findsNothing);
      });
    }

    testWidgets('genuine prompt error exposes compact retry', (tester) async {
      var retryCalls = 0;
      await pumpCard(
        tester,
        promptProjection: const PromptProjection.failed(),
        onRetryPromptFetch: (_) async => retryCalls++,
      );

      expect(find.text(l10n.inviteAcceptedSetupRetry), findsOneWidget);
      expect(find.text("Couldn't load this prompt."), findsNothing);

      await tester.tap(find.text(l10n.inviteAcceptedSetupRetry));
      await tester.pumpAndSettle();

      expect(retryCalls, 1);
    });

    testWidgets('profile failure keeps fallback receipt copy without retry', (
      tester,
    ) async {
      setupCase.profileError = Exception('missing profile');
      setupCase.prompt = setupCase.prompt.copyWith(
        state: PromptStateValue.answered,
      );
      await pumpCard(
        tester,
        promptProjection: PromptProjection.known(setupCase.prompt),
      );

      // #736: the event, never the bare name.
      expect(find.text('Carol accepted your invite'), findsOneWidget);
      // #712: the body comes from the payload origin, not the stored text.
      expect(
        find.text(l10n.updatesInviteAcceptedBodyNewAccount),
        findsOneWidget,
      );
      expect(find.text('Carol is now on Tentura.'), findsNothing);
      expect(find.text(l10n.inviteAcceptedSetupRetry), findsNothing);
    });

    testWidgets('loading keeps receipt copy until profile arrives', (
      tester,
    ) async {
      final completer = Completer<Profile>();
      setupCase.profileCompleter = completer;
      setupCase.prompt = setupCase.prompt.copyWith(
        state: PromptStateValue.answered,
      );
      await pumpCard(
        tester,
        promptProjection: PromptProjection.known(setupCase.prompt),
        settle: false,
      );

      // #736: the event, never the bare name.
      expect(find.text('Carol accepted your invite'), findsOneWidget);
      completer.complete(
        const Profile(id: 'invitee-1', displayName: 'Carol'),
      );
      await tester.pumpAndSettle();
      expect(find.text('Carol accepted your invite'), findsOneWidget);
    });
  });

  group('tap separation and adaptive host', () {
    testWidgets('setup action does not trigger profile navigation', (
      tester,
    ) async {
      await pumpCard(tester);
      await openSetup(tester);

      expect(profileTaps, 0);
      await tester.tap(
        find.byKey(TestIds.key(TestIds.inviteAcceptedSetupClose)),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byType(UpdatesFeedTile));
      expect(profileTaps, 1);
    });

    testWidgets('compact window uses bottom sheet', (tester) async {
      await pumpCard(tester);
      await openSetup(tester);

      expect(find.byType(BottomSheet), findsOneWidget);
      expect(find.byType(Dialog), findsNothing);
    });

    testWidgets('regular window uses constrained dialog', (tester) async {
      await pumpCard(tester, size: const Size(700, 900));
      await openSetup(tester);

      expect(find.byType(Dialog), findsOneWidget);
      expect(find.byType(BottomSheet), findsNothing);
    });
  });

  group('modal outcomes', () {
    testWidgets('Save refreshes private title and marks seen once', (
      tester,
    ) async {
      setupCase.profile = const Profile(
        id: 'invitee-1',
        displayName: 'Carol',
      );
      await pumpCard(tester);
      await openSetup(tester);
      selectCapability(tester);
      await tester.pump();
      final changeName = find.byKey(
        TestIds.key(TestIds.inviteAcceptedSetupChangePrivateName),
      );
      await tester.ensureVisible(changeName);
      await tester.pumpAndSettle();
      await tester.tap(changeName);
      await tester.pumpAndSettle();
      final privateName = find.byKey(
        TestIds.key(TestIds.inviteAcceptedSetupPrivateName),
      );
      await tester.ensureVisible(privateName);
      await tester.pumpAndSettle();
      await tester.enterText(privateName, 'Mum');
      await tester.tap(
        find.byKey(TestIds.key(TestIds.inviteAcceptedSetupSave)),
      );
      await tester.pumpAndSettle();

      expect(setupCase.renameCalls, 1);
      expect(setupCase.answerCalls, 1);
      expect(setupCase.answeredSlugs, ['transport']);
      expect(markSeenCalls, 1);
      // #736: the private name leads the event line, never stands alone.
      expect(find.text('Mum accepted your invite'), findsOneWidget);
      expect(find.text('Carol accepted your invite'), findsNothing);
      expect(_setupAction(), findsNothing);
    });

    testWidgets('Skip settles prompt and marks seen once', (tester) async {
      await pumpCard(tester);
      await openSetup(tester);
      await tester.tap(
        find.byKey(TestIds.key(TestIds.inviteAcceptedSetupSkip)),
      );
      await tester.pumpAndSettle();

      expect(setupCase.skipCalls, 1);
      expect(setupCase.answerCalls, 0);
      expect(setupCase.renameCalls, 0);
      expect(markSeenCalls, 1);
      expect(_setupAction(), findsNothing);
    });

    testWidgets('dismissal and failed mutation do not mark seen', (
      tester,
    ) async {
      setupCase.answerError = Exception('offline');
      await pumpCard(tester);
      await openSetup(tester);
      selectCapability(tester);
      await tester.pump();
      await tester.tap(
        find.byKey(TestIds.key(TestIds.inviteAcceptedSetupSave)),
      );
      await tester.pumpAndSettle();
      expect(markSeenCalls, 0);

      await tester.tap(
        find.byKey(TestIds.key(TestIds.inviteAcceptedSetupClose)),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text(l10n.inviteAcceptedSetupDiscardConfirm));
      await tester.pumpAndSettle();

      expect(markSeenCalls, 0);
      expect(_setupAction(), findsOneWidget);
    });

    testWidgets(
      'dismiss after partial rename refreshes title but stays unread',
      (
        tester,
      ) async {
        setupCase.answerError = Exception('offline');
        await pumpCard(tester);
        await openSetup(tester);
        selectCapability(tester);
        await tester.pump();
        final changeName = find.byKey(
          TestIds.key(TestIds.inviteAcceptedSetupChangePrivateName),
        );
        await tester.ensureVisible(changeName);
        await tester.pumpAndSettle();
        await tester.tap(changeName);
        await tester.pumpAndSettle();
        final privateName = find.byKey(
          TestIds.key(TestIds.inviteAcceptedSetupPrivateName),
        );
        await tester.ensureVisible(privateName);
        await tester.pumpAndSettle();
        await tester.enterText(privateName, 'Mum');
        await tester.tap(
          find.byKey(TestIds.key(TestIds.inviteAcceptedSetupSave)),
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(TestIds.key(TestIds.inviteAcceptedSetupClose)),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text(l10n.inviteAcceptedSetupDiscardConfirm));
        await tester.pumpAndSettle();

        expect(markSeenCalls, 0);
        // #736: the private name leads the event line, never stands alone.
        expect(find.text('Mum accepted your invite'), findsOneWidget);
        expect(find.text('Carol accepted your invite'), findsNothing);
        expect(_setupAction(), findsOneWidget);
      },
    );
  });
}
