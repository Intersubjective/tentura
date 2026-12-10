// Refs #1484: plain-text previews must not strip `<…>` — Flutter Text is not HTML.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/data/repository/attention_repository.dart';
import 'package:tentura/data/service/remote_api_client/remote_request_client.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/attention/entity/attention_feed.dart';
import 'package:tentura/features/attention/data/gql/_g/attention_feed.data.gql.dart';
import 'package:tentura/features/attention/data/gql/_g/attention_feed.req.gql.dart';
import 'package:tentura/features/inbox/domain/entity/post_summary.dart';
import 'package:tentura/features/inbox/ui/widget/post_attention_row.dart';
import 'package:tentura/features/inbox/ui/widget/post_conversation_row.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/widget/relative_timestamp_ticker.dart';
import 'package:ferry/ferry.dart';

import '../../support/phone_surface.dart';

const _verbatimExcerpt = 'if a<b and c>d then e; 2 <3 love; <i>keep</i>';
const _postId = 'Bpost14840001';

void main() {
  final now = DateTime.utc(2030, 6, 1, 12);
  setUp(() => RelativeTimestampTicker.debugClock = () => now);
  tearDown(() => RelativeTimestampTicker.debugClock = null);

  group('#1484 Posts list row verbatim angle brackets', () {
    testWidgets('RU 375×667 PostConversationRow', (tester) async {
      await usePhoneSurface(tester);
      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          locale: const Locale('ru'),
          theme: TenturaTheme.light(),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: Scaffold(
            body: TenturaResponsiveScope(
              child: PostConversationRow(
                post: PostSummary(
                  id: _postId,
                  authorId: 'U1',
                  authorName: 'Маша',
                  rootExcerpt: _verbatimExcerpt,
                  lastMessageExcerpt: 'ответ',
                  lastActivityAt: now.subtract(const Duration(minutes: 3)),
                ),
                now: now,
                onOpen: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.text(_verbatimExcerpt), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('#1484 Activity PostAttentionRow verbatim angle brackets', () {
    testWidgets('RU 375×667 after AttentionRepository wire mapping', (
      tester,
    ) async {
      await usePhoneSurface(tester);
      final remote = _FixtureRemoteClient()
        ..feedData = _feedData([
          _groupWire(postRootExcerpt: _verbatimExcerpt),
        ]);
      final receipt = (await AttentionRepository(
        remote,
      ).fetch(view: AttentionView.all)).page.items.single;
      expect(receipt.postRootExcerpt, _verbatimExcerpt);

      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          locale: const Locale('ru'),
          theme: TenturaTheme.light(),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: Scaffold(
            body: TenturaResponsiveScope(
              child: PostAttentionRow(
                receipt: receipt,
                onOpen: () {},
                onDismiss: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.textContaining(_verbatimExcerpt), findsWidgets);
      expect(tester.takeException(), isNull);
    });
  });
}

Map<String, dynamic> _receiptWire({
  required String id,
  required String kind,
  required String itemKind,
  required String beaconId,
  int? beaconKind,
  String? postRootExcerpt,
  List<Map<String, dynamic>> events = const [],
}) => {
  '__typename': 'AttentionReceipt',
  'id': id,
  'category': 'requestProgress',
  'kind': kind,
  'priority': 'normal',
  'title': 'Заголовок',
  'body': 'Текст',
  'actionUrl': '/#/',
  'createdAt': '2030-06-01T12:00:00.000Z',
  'seenAt': null,
  'collapsedCount': 1,
  'beaconId': beaconId,
  'coordinationItemId': null,
  'actorUserId': 'Uactor000001',
  'sourceEventKey': null,
  'destinationKind': 'beacon',
  'targetEntityId': beaconId,
  'presentationKey': null,
  'presentationPayloadJson': '{}',
  'inAppPreferenceClass': null,
  'requiresAction': false,
  'attentionThreadKey': null,
  'settlementKind': null,
  'settledAt': null,
  'surface': 'activity',
  'itemKind': itemKind,
  'forwardOutcome': null,
  'forwardCount': null,
  'digestCount': null,
  'eventTotal': events.length,
  'eventUnseenCount': events.length,
  'provenanceJson': null,
  'beaconAuthorId': 'Uactor000001',
  'beaconAuthorName': 'Маша',
  'beaconAuthorImageId': null,
  'beaconImageId': null,
  'beaconEndAt': null,
  'allowsForward': false,
  'beaconTitle': 'Пост',
  'beaconKind': beaconKind,
  'postRootExcerpt': postRootExcerpt,
  'postRootImageId': null,
  'eventsPreview': events,
};

Map<String, dynamic> _eventWire(String id) => {
  '__typename': 'AttentionReceipt',
  'id': id,
  'category': 'requestProgress',
  'kind': 'newRelay',
  'priority': 'normal',
  'title': 'Заголовок',
  'body': 'Текст',
  'actionUrl': '/#/',
  'createdAt': '2030-06-01T12:00:00.000Z',
  'seenAt': null,
  'collapsedCount': 1,
  'beaconId': _postId,
  'coordinationItemId': null,
  'actorUserId': 'Uactor000001',
  'sourceEventKey': null,
  'destinationKind': 'beacon',
  'targetEntityId': _postId,
  'presentationKey': null,
  'presentationPayloadJson': '{"eventType":"relayReceived"}',
  'inAppPreferenceClass': null,
  'requiresAction': false,
  'attentionThreadKey': null,
  'settlementKind': null,
  'settledAt': null,
  'surface': 'activity',
  'itemKind': 'receipt',
  'forwardOutcome': null,
  'forwardCount': null,
  'digestCount': null,
  'beaconAuthorId': 'Uactor000001',
  'beaconAuthorName': 'Маша',
  'beaconAuthorImageId': null,
  'beaconImageId': null,
  'beaconEndAt': null,
  'allowsForward': false,
  'beaconTitle': 'Пост',
  'beaconKind': 1,
  'postRootExcerpt': null,
  'postRootImageId': null,
};

Map<String, dynamic> _groupWire({String? postRootExcerpt}) => _receiptWire(
  id: 'group-$_postId',
  kind: 'roomActivityLowPriority',
  itemKind: 'requestActivity',
  beaconId: _postId,
  beaconKind: 1,
  postRootExcerpt: postRootExcerpt,
  events: [_eventWire('E1484')],
);

GAttentionFeedData _feedData(List<Map<String, dynamic>> items) =>
    GAttentionFeedData.fromJson({
      '__typename': 'query_root',
      'attentionFeed': {
        '__typename': 'AttentionFeed',
        'summary': {
          '__typename': 'AttentionSummary',
          'unreadTotal': items.length,
          'needsYouTotal': 0,
        },
        'page': {
          '__typename': 'AttentionPage',
          'nextCursor': null,
          'items': items,
        },
      },
    })!;

final class _FixtureRemoteClient implements RemoteRequestClient {
  GAttentionFeedData? feedData;

  @override
  Stream<OperationResponse<TData, TVars>> request<TData, TVars>(
    OperationRequest<TData, TVars> request, [
    Stream<OperationResponse<TData, TVars>> Function(
      OperationRequest<TData, TVars>,
    )?
    forward,
  ]) {
    if (request is GAttentionFeedReq) {
      return Stream.value(
        OperationResponse<TData, TVars>(
          operationRequest: request,
          dataSource: DataSource.Link,
          data: feedData as TData,
        ),
      );
    }
    throw UnsupportedError('Unexpected operation: $request');
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
