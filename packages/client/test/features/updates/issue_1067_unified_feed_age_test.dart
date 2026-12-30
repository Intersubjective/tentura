// Activity uses the compact card age; Notification History keeps the full
// relative label. Real path: wire invite-accepted receipts → AttentionRepository.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/consts.dart';
import 'package:tentura/data/repository/attention_repository.dart';
import 'package:tentura/design_system/components/server_image_provider.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/attention/entity/attention_feed.dart';
import 'package:tentura/domain/attention/entity/attention_receipt.dart';
import 'package:tentura/features/updates/ui/widget/updates_feed_tile.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/l10n/l10n_ru.dart';
import 'package:tentura/ui/util/relative_time.dart';
import 'package:tentura/ui/widget/relative_timestamp_ticker.dart';

import '../../support/activity_row_finders.dart';
import '../../support/phone_surface.dart';
import '../../support/remote_wire_harness.dart';

final _now = DateTime.utc(2026, 11, 7, 12);

AttentionReceipt _inviteAccepted({
  required String id,
  required Duration age,
}) {
  final createdAt = _now.subtract(age);
  return AttentionReceipt(
    id: id,
    category: 'connections',
    kind: 'inviteAccepted',
    priority: 'normal',
    title: 'New connection',
    body: 'Body',
    actionUrl: '/#/',
    createdAt: createdAt,
    collapsedCount: 1,
    presentationPayloadJson: '{"inviteOrigin":"new_account"}',
    surface: AttentionSurface.activity,
    presentationKey: 'invite_accepted',
    actorUserId: 'invitee-$id',
    targetEntityId: 'invitee-$id',
  );
}

Map<String, dynamic> _wireInvite(int i, String iso) => {
  '__typename': 'v2_AttentionReceipt',
  'id': 'Ninvite00000$i',
  'category': 'connections',
  'kind': 'inviteAccepted',
  'priority': 'low',
  'title': 'Connection $i',
  'body': 'Body',
  'actionUrl': '/#/profile/invitee-$i',
  'createdAt': iso,
  'seenAt': null,
  'collapsedCount': 1,
  'beaconId': null,
  'coordinationItemId': null,
  'actorUserId': 'Uinvitee0000$i',
  'sourceEventKey': 'invite:$i',
  'destinationKind': 'user',
  'targetEntityId': 'Uinvitee0000$i',
  'presentationKey': 'invite_accepted',
  'presentationPayloadJson': '{"inviteOrigin":"new_account"}',
  'inAppPreferenceClass': null,
  'requiresAction': false,
  'attentionThreadKey': null,
  'settlementKind': null,
  'settledAt': null,
  'clearedAt': null,
  'clearReason': null,
  'surface': 'activity',
  'itemKind': 'receipt',
  'forwardOutcome': null,
  'forwardCount': null,
  'digestCount': null,
  'eventTotal': null,
  'eventUnseenCount': null,
  'provenanceJson': null,
  'beaconAuthorId': null,
  'beaconAuthorName': null,
  'beaconAuthorImageId': null,
  'beaconImageId': null,
  'beaconEndAt': null,
  'allowsForward': null,
  'beaconTitle': null,
  'beaconKind': null,
  'postRootExcerpt': null,
  'postRootImageId': null,
  'eventsPreview': <Object?>[],
};

Future<void> _pumpTile(
  WidgetTester tester, {
  required AttentionReceipt receipt,
  required bool activityRow,
  required Locale locale,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      locale: locale,
      theme: TenturaTheme.light(),
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      home: TenturaResponsiveScope(
        child: Scaffold(
          body: UpdatesFeedTile(
            receipt: receipt,
            onTap: () {},
            onMarkSeen: () {},
            onMarkUnseen: () {},
            activityRow: activityRow,
          ),
        ),
      ),
    ),
  );
  await tester.pump();
}

void main() {
  setUp(() {
    RelativeTimestampTicker.debugClock = () => _now.toLocal();
  });
  tearDown(() => RelativeTimestampTicker.debugClock = null);

  test('RU copy names the menu and the screen separately', () {
    final ru = lookupL10n(const Locale('ru'));
    expect(ru.notificationHistoryTitle, 'История уведомлений');
    expect(ru.notificationHistoryScreenTitle, 'История');
  });

  testWidgets('wire invite shows the under-week age', (tester) async {
    await usePhoneSurface(tester);
    final receipts = <AttentionReceipt>[];
    final sent = <WireSent>[];
    final items = [
      _wireInvite(
        1,
        _now.subtract(const Duration(days: 6, hours: 23)).toIso8601String(),
      ),
      _wireInvite(2, _now.subtract(const Duration(hours: 2)).toIso8601String()),
    ];
    Future<void> fetch() => withRemoteWire(
      {
        'AttentionFeed': {
          '__typename': 'query_root',
          'attentionFeed': {
            '__typename': 'v2_AttentionFeed',
            'summary': {
              '__typename': 'v2_AttentionSummary',
              'unreadTotal': 2,
              'needsYouTotal': 0,
            },
            'page': {
              '__typename': 'v2_AttentionPage',
              'nextCursor': null,
              'items': items,
            },
          },
        },
      },
      sent,
      (remote) async {
        final page = await AttentionRepository(remote).fetch(
          view: AttentionView.all,
          surface: AttentionSurface.activity,
        );
        receipts.addAll(page.page.items);
        expect(
          page.page.items.map((r) => r.presentationKey),
          everyElement('invite_accepted'),
        );
      },
    );
    await tester.runAsync(fetch);
    expect(receipts, hasLength(2));
    await _pumpTile(
      tester,
      receipt: receipts.first,
      activityRow: true,
      locale: const Locale('ru'),
    );
    expect(activityRowAge('6 дн.'), findsOneWidget);
  });

  testWidgets('thumbnail corners on the Request photo from the Activity feed', (
    tester,
  ) async {
    await usePhoneSurface(tester);
    const authorId = 'Uauthor000001';
    const imageId = 'Icover0000001';
    const title = 'Починить велосипед';
    late AttentionReceipt receipt;
    await tester.runAsync(
      () => withRemoteWire(
        {
          'AttentionFeed': {
            '__typename': 'query_root',
            'attentionFeed': {
              '__typename': 'v2_AttentionFeed',
              'summary': {
                '__typename': 'v2_AttentionSummary',
                'unreadTotal': 1,
                'needsYouTotal': 0,
              },
              'page': {
                '__typename': 'v2_AttentionPage',
                'nextCursor': null,
                'items': [
                  {
                    ..._wireInvite(1, _now.toIso8601String()),
                    'category': 'requestProgress',
                    'kind': 'helpOfferSubmitted',
                    'title': 'Предложение помощи',
                    'body': title,
                    'beaconId': 'Bbike00000001',
                    'destinationKind': 'beacon',
                    'targetEntityId': 'Bbike00000001',
                    'sourceEventKey': null,
                    'presentationKey': 'help_offer_submitted',
                    'presentationPayloadJson':
                        '{"eventType":"helpOfferSubmitted","beaconTitle":"$title"}',
                    'beaconTitle': title,
                    'beaconKind': 0,
                    'beaconAuthorId': authorId,
                    'beaconImageId': imageId,
                  },
                ],
              },
            },
          },
        },
        <WireSent>[],
        (remote) async {
          final feed = await AttentionRepository(remote).fetch(
            view: AttentionView.all,
            surface: AttentionSurface.activity,
          );
          receipt = feed.page.items.single;
        },
      ),
    );
    await _pumpTile(
      tester,
      receipt: receipt,
      activityRow: true,
      locale: const Locale('ru'),
    );

    final photo = find.byType(TenturaPhoto);
    expect(photo, findsOneWidget);
    expect(find.text(title), findsOneWidget);
    expect(tester.takeException(), isNull);
    final image = tester.widget<Image>(
      find.descendant(of: photo, matching: find.byType(Image)),
    );
    expect(
      image.image,
      isA<UploadedImageProvider>().having(
        (provider) => provider.uri,
        'Request image URI',
        Uri.parse(serverImageUrl(authorId: authorId, imageId: imageId)),
      ),
    );
    expect(tester.widget<TenturaPhoto>(photo).radius, 12);
  });

  testWidgets(
    'History places the seven-minute age beside the headline and overflow',
    (
      tester,
    ) async {
      const locale = Locale('en');
      await _pumpTile(
        tester,
        receipt: _inviteAccepted(id: 'a', age: const Duration(minutes: 7))
            .copyWith(
              title: 'Invitation accepted',
            ),
        activityRow: false,
        locale: locale,
      );
      final headline = find.text('Invitation accepted');
      final age = find.text('7m ago');
      final overflow = find.byIcon(Icons.more_vert);
      expect(headline, findsOneWidget);
      expect(overflow, findsOneWidget);
      expect(find.byType(TenturaDismissButton), findsNothing);
      expect(find.byIcon(Icons.close), findsNothing);
      expect(find.byIcon(Icons.chevron_right), findsNothing);
      expect(find.textContaining('waiting for your answer'), findsNothing);
      expect(age, findsOneWidget);
      expect(
        tester.getCenter(age).dy,
        closeTo(tester.getCenter(headline).dy, 2),
      );
      expect(
        tester.getTopLeft(age).dx,
        greaterThan(tester.getTopLeft(headline).dx),
      );
    },
  );

  testWidgets(
    '375×667 RU: Activity uses the compact age and History says how long ago',
    (
      tester,
    ) async {
      await usePhoneSurface(tester);
      final ru = L10nRu();
      final receipt = _inviteAccepted(id: 'a', age: const Duration(hours: 1));

      final ageText = ru.relativeTimeCompactHours(1);

      await _pumpTile(
        tester,
        receipt: receipt,
        activityRow: true,
        locale: const Locale('ru'),
      );
      expect(activityRowAge(ageText), findsOneWidget);

      await _pumpTile(
        tester,
        receipt: receipt,
        activityRow: false,
        locale: const Locale('ru'),
      );
      expect(find.text(ru.relativeTimeHoursAgo(1)), findsOneWidget);
      expect(find.text(ageText), findsNothing);
      expect(
        cardRelativeAgeSpoken(
          when: receipt.createdAt,
          now: _now.toLocal(),
          l10n: ru,
        ),
        ru.relativeTimeSpokenHours(1),
      );
    },
  );

  testWidgets(
    '375×667 RU: three History receipts show their distinct ages in full',
    (
      tester,
    ) async {
      await usePhoneSurface(tester);
      final ru = L10nRu();
      final receipts = [
        _inviteAccepted(id: '1', age: const Duration(hours: 1)),
        _inviteAccepted(id: '2', age: const Duration(hours: 2)),
        _inviteAccepted(id: '3', age: const Duration(hours: 3)),
      ];

      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('ru'),
          theme: TenturaTheme.light(),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: TenturaResponsiveScope(
            child: Scaffold(
              body: ListView(
                children: [
                  for (final receipt in receipts)
                    UpdatesFeedTile(
                      receipt: receipt,
                      onTap: () {},
                      onMarkSeen: () {},
                      onMarkUnseen: () {},
                      activityRow: false,
                    ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.text(ru.relativeTimeHoursAgo(1)), findsOneWidget);
      expect(find.text(ru.relativeTimeHoursAgo(2)), findsOneWidget);
      expect(find.text(ru.relativeTimeHoursAgo(3)), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
