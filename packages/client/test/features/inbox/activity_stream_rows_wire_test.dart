@Tags(['pg', 'repo-files'])
library;

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:tentura/data/repository/attention_repository.dart';
import 'package:tentura/data/service/remote_api_service.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/attention/attention_dismissible_membership.dart';
import 'package:tentura/domain/attention/entity/attention_feed.dart';
import 'package:tentura/env.dart';
import 'package:tentura/features/inbox/ui/widget/activity_row.dart';
import 'package:tentura/ui/test_ids.dart';
import 'package:tentura/ui/widget/relative_timestamp_ticker.dart';

import '../../support/activity_stream_row_fixtures.dart';
import '../../support/production_receipt_transport.dart';
import 'activity_stream_test_support.dart';
import 'inbox_case_test.dart' show FakeInboxRepository;

const _viewer = 'Ua00000000001';

Future<void> _withProductionStream(
  WidgetTester tester, {
  required String destinationId,
  required String receiptId,
  required void Function(Finder row) verify,
  bool liveObligation = false,
  bool groupedOnActivity = false,
}) async {
  await tester.runAsync(() async {
    final transport = await ProductionReceiptTransport.start(
      activityTileFixture: !liveObligation,
      countedRowsFixture: liveObligation,
    );
    try {
      await http.runWithClient(
        () async {
          final remote = RemoteApiService(
            const Env(),
            const WebSocketClientRealtimeSocketFactory(),
          );
          try {
            await remote.setSessionAuth();
            final repository = AttentionRepository(remote);
            if (groupedOnActivity) {
              final feed = await repository.fetch(
                view: AttentionView.all,
                surface: AttentionSurface.activity,
              );
              final group = feed.page.items.singleWhere(
                (item) =>
                    item.eventsPreview.any((event) => event.id == receiptId),
              );
              expect(group.itemKind, AttentionItemKind.requestActivity);
            }
            final boot = await bootActivityStream(
              inboxRepo: FakeInboxRepository(),
              attentionRepo: repository,
              accountId: _viewer,
              destinationId: destinationId,
            );
            try {
              // A refresh already started by the constructor can still be
              // in flight when bootActivityStream returns.
              if (!boot.stream.state.firstLoadDone &&
                  boot.stream.state.refreshError == null) {
                await boot.stream.stream
                    .firstWhere(
                      (state) =>
                          state.firstLoadDone || state.refreshError != null,
                    )
                    .timeout(const Duration(seconds: 10));
              }
              expect(boot.stream.state.refreshError, isNull);
              final receipt = boot.stream.state.items.singleWhere(
                (receipt) => receipt.id == receiptId,
              );
              expect(receipt.isLiveObligation, liveObligation);
              if (!liveObligation) expect(isActiveOptional(receipt), isTrue);
              expect(
                receipt.surface,
                liveObligation
                    ? AttentionSurface.myWork
                    : AttentionSurface.activity,
              );
              final now = receipt.createdAt.add(const Duration(minutes: 7));
              RelativeTimestampTicker.debugClock = () => now;
              addTearDown(() => RelativeTimestampTicker.debugClock = null);
              await pumpActivityStream(
                tester,
                boot: boot,
                logicalSize: const Size(800, 900),
              );

              final row = find.bySemanticsIdentifier(
                TestIds.updatesReceipt(receiptId),
              );
              expect(tester.takeException(), isNull);
              expect(row, findsOneWidget);
              verify(row);
            } finally {
              await boot.dispose();
            }
          } finally {
            await remote.close();
          }
        },
        () => MockClient((request) async {
          if (request.url.path.endsWith('/session/access-token')) {
            return http.Response(
              jsonEncode({
                'subject': _viewer,
                'access_token': 'test-token',
                'expires_in': 3600,
              }),
              200,
              headers: {'content-type': 'application/json'},
            );
          }
          final payload = jsonDecode(request.body) as Map<String, dynamic>;
          return transport.graphql(_viewer, payload);
        }),
      );
    } finally {
      await transport.close();
    }
  });
}

Finder _in(Finder row, Finder finder) =>
    find.descendant(of: row, matching: finder);

void _expectThreeLines(
  WidgetTester tester, {
  required Finder headline,
  required Finder subject,
  required Finder meta,
}) {
  expect(headline, findsOneWidget);
  expect(subject, findsOneWidget);
  expect(meta, findsOneWidget);
  expect(
    tester.getTopLeft(headline).dy,
    lessThan(tester.getTopLeft(subject).dy),
  );
  expect(tester.getTopLeft(subject).dy, lessThan(tester.getTopLeft(meta).dy));
}

void main() {
  testWidgets(
    'a persisted optional Activity update has age in its third line and a named dismiss action',
    (
      tester,
    ) async {
      await _withProductionStream(
        tester,
        destinationId: AttentionFeedDestinationId.activityStream,
        receiptId: 'loose-connection',
        verify: (row) {
          const headline = 'You and Lena Smit are now connected';
          final dismiss = _in(row, find.byType(TenturaDismissButton));
          expect(_in(row, find.text(headline)), findsOneWidget);
          expect(_in(row, find.text('Weekend repair group')), findsOneWidget);
          expect(dismiss, findsOneWidget);
          expect(_in(row, find.byIcon(Icons.chevron_right)), findsNothing);
          expect(
            _in(dismiss, find.bySemanticsLabel('Dismiss: $headline')),
            findsOneWidget,
          );
          _expectThreeLines(
            tester,
            headline: _in(row, find.text(headline)),
            subject: _in(row, find.text('Weekend repair group')),
            meta: find.descendant(
              of: _in(row, find.byKey(ActivityRowMeta.ageKey)),
              matching: find.textContaining(RegExp(r'^7(?:\s|m|$)')),
              matchRoot: true,
            ),
          );
        },
      );
    },
  );

  testWidgets(
    'the Activity renderer gives a persisted optional offer age in its third line and a named dismiss',
    (tester) async {
      await _withProductionStream(
        tester,
        // Activity groups this real offer under its Request; History returns
        // the unchanged receipt so the loose Activity tile can be exercised.
        destinationId: AttentionFeedDestinationId.history,
        receiptId: 'optional-offer',
        groupedOnActivity: true,
        verify: (row) {
          const headline = 'Anna Visser offered help';
          final dismiss = _in(row, find.byType(TenturaDismissButton));
          expect(_in(row, find.text(headline)), findsOneWidget);
          expect(_in(row, find.text(activityOfferTitle)), findsOneWidget);
          expect(dismiss, findsOneWidget);
          expect(_in(row, find.byIcon(Icons.chevron_right)), findsNothing);
          expect(
            _in(dismiss, find.bySemanticsLabel('Dismiss: $headline')),
            findsOneWidget,
          );
          _expectThreeLines(
            tester,
            headline: _in(row, find.text(headline)),
            subject: _in(row, find.text(activityOfferTitle)),
            meta: find.descendant(
              of: _in(row, find.byKey(ActivityRowMeta.ageKey)),
              matching: find.textContaining(RegExp(r'^7(?:\s|m|$)')),
              matchRoot: true,
            ),
          );
        },
      );
    },
  );

  testWidgets(
    'the Activity renderer gives a persisted live offer a third-line decision hint and only a chevron',
    (
      tester,
    ) async {
      await _withProductionStream(
        tester,
        // Request obligations are routed to My Work on the server. Give the
        // Activity renderer the real receipt via an unscoped History session
        // without changing the GraphQL response or the receipt's state.
        destinationId: AttentionFeedDestinationId.history,
        receiptId: 'counted-offer',
        liveObligation: true,
        verify: (row) {
          final headline = _in(row, find.textContaining('Алиса offered help'));
          final subject = _in(row, find.text('Moving day'));
          expect(headline, findsOneWidget);
          expect(subject, findsOneWidget);
          expect(_in(row, find.byType(TenturaDismissButton)), findsNothing);
          expect(_in(row, find.byIcon(Icons.close)), findsNothing);
          _expectThreeLines(
            tester,
            headline: headline,
            subject: subject,
            meta: _in(row, activityWaitingText('en')),
          );
          expect(_in(row, find.byIcon(Icons.chevron_right)), findsOneWidget);
        },
      );
    },
  );
}
