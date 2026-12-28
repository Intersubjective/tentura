import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/use_case/author_invite_case.dart';
import 'package:tentura/features/beacon/data/repository/author_invite_repository.dart';
import 'package:tentura/features/inbox/ui/widget/activity_invite_card.dart';
import 'package:tentura/ui/effect/ui_effect.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../support/phone_surface.dart';
import '../../support/remote_wire_harness.dart';
import '../../ui/effect/fake_ui_effect_port.dart';
import 'activity_forward_removal_support.dart';
import 'activity_offers_test_support.dart';
import 'activity_stream_test_support.dart';
import 'author_invite_test_support.dart';
import 'inbox_case_test.dart' show FakeInboxRepository;

const _beaconId = 'B-piano';
const _inviteId = 'I-piano';
const _requestTitle = 'Move the piano';
const _note = 'Bring gloves';
const _inviter = Profile(id: 'U-anna', displayName: 'Anna Visser');

final _card = find.byType(ActivityInviteCard);
Finder _inCard(Finder finder) => find.descendant(of: _card, matching: finder);
Finder _insetText(String text) => find.descendant(
  of: _inCard(find.byType(TenturaInsetBox)),
  matching: find.text(text),
);

Future<void> _withInvitation(
  WidgetTester tester,
  Future<void> Function(List<WireSent>, FakeUiEffectPort) check, {
  Size size = const Size(390, 844),
  ThemeMode theme = ThemeMode.light,
  Locale locale = const Locale('en'),
  double textScale = 1,
}) async {
  final sent = <WireSent>[];
  final effects = FakeUiEffectPort();
  await withRemoteWire(
    {
      'MyPendingAuthorInvites': {
        '__typename': 'query_root',
        'myPendingAuthorInvites': [
          {
            '__typename': 'PendingAuthorInvite',
            'inviteId': _inviteId,
            'beaconId': _beaconId,
            'beaconTitle': _requestTitle,
            'inviterId': _inviter.id,
            'sourcePostId': null,
            'note': _note,
            'createdAt': DateTime.utc(2026, 12, 14).toIso8601String(),
          },
        ],
      },
      for (final (operation, field, status) in const [
        ('AuthorInviteAccept', 'beaconAuthorInviteAccept', 'accepted'),
        ('AuthorInviteDecline', 'beaconAuthorInviteDecline', 'declined'),
      ])
        operation: {
          '__typename': 'mutation_root',
          field: {
            '__typename': 'AuthorInviteResult',
            'inviteId': _inviteId,
            'beaconId': _beaconId,
            'status': status,
          },
        },
    },
    sent,
    (remote) async {
      final inbox = FakeInboxRepository();
      final attention = ActivityTestAttentionRepo(firstPage: const []);
      final offer = activityTestOffer(_beaconId);
      final item = offer.copyWith(
        beacon: offer.beacon!.copyWith(title: _requestTitle, author: _inviter),
      );
      wireActivityOffersV2(inbox: inbox, attention: attention, items: [item]);
      attention.offerRows = [
        activityOfferSortRow(item).copyWith(inviteId: _inviteId),
      ];
      final boot = await bootActivityStream(
        inboxRepo: inbox,
        attentionRepo: attention,
        authorInviteCase: AuthorInviteCase(AuthorInviteRepository(remote)),
        actorProfiles: buildActorProfiles(const [_inviter]),
        effects: effects,
      );
      addTearDown(boot.dispose);
      await pumpActivityStream(
        tester,
        boot: boot,
        logicalSize: size,
        locale: locale,
        themeMode: theme,
        textScale: textScale,
      );
      expect(_card, findsOneWidget);
      expect(tester.takeException(), isNull);
      await check(sent, effects);
    },
  );
}

void _expectCard(WidgetTester tester, {bool russian = false}) {
  final provenance = _inCard(
    find.text(
      russian
          ? 'Anna Visser зовёт вас помочь'
          : 'Anna Visser invites you to help',
    ),
  );
  expect(provenance, findsOneWidget);
  final inviterAvatar = find.descendant(
    of: find.ancestor(of: provenance, matching: find.byType(Row)).first,
    matching: find.byWidgetPredicate(
      (widget) => widget is TenturaAvatar && widget.profile.id == _inviter.id,
    ),
  );
  expect(inviterAvatar, findsOneWidget);
  final actions = tester.widget<OverflowBar>(
    _inCard(
      find.ancestor(
        of: find.text(russian ? 'Не смогу' : "Can't make it"),
        matching: find.byType(OverflowBar),
      ),
    ),
  );
  final decline = tester.widget<TextButton>(
    _inCard(
      find.widgetWithText(
        TextButton,
        russian ? 'Не смогу' : "Can't make it",
      ),
    ),
  );
  final accept = tester.widget<FilledButton>(
    _inCard(
      find.widgetWithText(
        FilledButton,
        russian ? 'Присоединиться как помощник' : 'Join as helper',
      ),
    ),
  );
  expect(actions.children.indexOf(decline), greaterThanOrEqualTo(0));
  expect(
    actions.children.indexOf(accept),
    greaterThan(actions.children.indexOf(decline)),
  );
  expect(_insetText(_note), findsOneWidget);
  expect(_inCard(find.text(_requestTitle)), findsOneWidget);
}

void main() {
  for (final size in const [Size(390, 844), Size(1440, 900)]) {
    for (final theme in [ThemeMode.light, ThemeMode.dark]) {
      testWidgets(
        'invitation shows its provenance, preview and actions '
        'at ${size.width.toInt()}×${size.height.toInt()} in ${theme.name} theme',
        (
          tester,
        ) async {
          await _withInvitation(
            tester,
            (_, _) async => _expectCard(tester),
            size: size,
            theme: theme,
          );
        },
      );
    }
  }

  testWidgets('Russian invitation fits a narrow phone with larger text', (
    tester,
  ) async {
    await _withInvitation(
      tester,
      (_, _) async => _expectCard(tester, russian: true),
      size: kPhoneSurface,
      locale: const Locale('ru'),
      textScale: 1.3,
    );
  });

  for (final join in [true, false]) {
    final label = join ? 'Join as helper' : "Can't make it";
    testWidgets('$label answers only the invitation on the displayed Request', (
      tester,
    ) async {
      await _withInvitation(tester, (sent, effects) async {
        expect(_inCard(find.text(_requestTitle)), findsOneWidget);
        final quotedNote = _insetText(_note).evaluate().length;
        await tester.tap(_inCard(find.text(label)));
        await pumpActivityFrames(tester);
        if (!join) {
          expect(find.byType(AlertDialog), findsOneWidget);
          expect(
            sent.where(
              (request) => request.operationName.startsWith('AuthorInvite'),
            ),
            isEmpty,
          );
          await tester.tap(find.text(lookupL10n(const Locale('en')).buttonOk));
          await pumpActivityFrames(tester);
        }
        // Both existing mutations identify the pending invite by inviteId,
        // not beaconId. The IDs are deliberately distinct in this fixture.
        final mutations = sent.where(
          (request) => request.operationName.startsWith('AuthorInvite'),
        );
        expect(mutations.map((request) => request.operationName), [
          join ? 'AuthorInviteAccept' : 'AuthorInviteDecline',
        ]);
        expect(mutations.single.variables, {'inviteId': _inviteId});
        expect(_card, findsNothing);
        expect(effects.emitted.whereType<ShowError>(), isEmpty);
        expect(tester.takeException(), isNull);
        expect(
          quotedNote,
          1,
          reason: 'the answered card displayed the invitation note as a quote',
        );
      });
    });
  }

  group('The × of an invitation in Activity', () {
    const decline = 'beaconAuthorInviteDecline';
    const revert = 'beaconAuthorInviteRevertDecline';
    late ForwardedItem invitation;
    List<ForwardedItem> items() => [
      invitation = ForwardedItem(_beaconId, _requestTitle, inviteId: _inviteId),
    ];
    final close = _inCard(find.byType(TenturaDismissButton));

    forwardsTest(
      'declines at once without a dialog, once by a double tap',
      items: items,
      body: (viewer) async {
        final answer = viewer.server.gate = Completer<void>();

        await viewer.pressTwice(close);

        expect(find.byType(AlertDialog), findsNothing);
        expect(_card, findsNothing, reason: 'before the server has answered');
        answer.complete();
        await viewer.app.settle();

        expect(_card, findsNothing);
        expect(viewer.server.decisions.map((write) => write.operation), [
          decline,
        ]);
        expect(viewer.server.decisions.single.arguments, {
          'inviteId': _inviteId,
        });
        expect(viewer.inBar(viewer.undo), findsOneWidget);
        viewer.expectNoRemovalActions();
      },
    );

    forwardsTest(
      'is taken back by Undo: the invitation is pending again',
      items: items,
      body: (viewer) async {
        await viewer.press(close);
        await viewer.pressTwice(viewer.inBar(viewer.undo));

        expect(viewer.server.decisions.map((write) => write.operation), [
          decline,
          revert,
        ]);
        expect(viewer.server.decisions.last.arguments, {'inviteId': _inviteId});
        expect(invitation.status, statusWaiting);
        expect(_card, findsOneWidget);
        expect(close, findsOneWidget);
      },
    );

    forwardsTest(
      'brings the invitation back with an error when declining fails',
      items: items,
      body: (viewer) async {
        viewer.server.refused.add(decline);

        await viewer.press(close);

        expect(viewer.server.decisions, hasLength(1));
        expect(_card, findsOneWidget);
        expect(find.byType(SnackBar), findsOneWidget, reason: 'the error');
        expect(viewer.inBar(viewer.undo), findsNothing);
        viewer.expectNoRemovalActions();
      },
    );

    forwardsTest(
      'fits a small phone in Russian with large text and has a name',
      items: items,
      locale: const Locale('ru'),
      size: kPhoneSurface,
      textScale: 1.3,
      body: (viewer) async {
        expect(close.hitTestable(), findsOneWidget);
        final box = viewer.tester.getRect(close);
        expect(box.left, greaterThanOrEqualTo(0));
        expect(box.right, lessThanOrEqualTo(kPhoneSurface.width));
        expect(
          viewer.tester.widget<TenturaDismissButton>(close).label,
          isNotEmpty,
        );
        expect(viewer.tester.takeException(), isNull);

        await viewer.press(close);
        expect(viewer.inBar('Отменить'), findsOneWidget);
        viewer.expectNoRemovalActions();
        expect(viewer.tester.takeException(), isNull);
      },
    );
  });

  testWidgets('An invitation embedded in the Request page has no ×', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        theme: TenturaTheme.light(),
        home: Scaffold(
          body: ActivityInviteCard(
            beaconId: _beaconId,
            inviter: _inviter,
            framed: false,
            onAccept: () {},
            onDecline: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text("Can't make it"), findsOneWidget);
    expect(_inCard(find.byType(TenturaDismissButton)), findsNothing);
    expect(_inCard(find.byIcon(Icons.close)), findsNothing);
  });
}
