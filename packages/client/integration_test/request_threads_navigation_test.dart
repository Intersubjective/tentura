import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:integration_test/integration_test.dart';
import 'package:tentura/consts.dart';
import 'package:tentura/features/beacon_threads/data/gql/_g/mark_thread_seen.req.gql.dart';
import 'package:tentura/features/beacon_threads/data/gql/_g/room_message_create.req.gql.dart';
import 'package:tentura/features/beacon_threads/domain/use_case/beacon_threads_case.dart';
import 'package:tentura/features/beacon_threads/domain/entity/request_thread.dart';
import 'package:tentura/features/beacon_view/data/gql/_g/beacon_help_offer_accept.req.gql.dart';
import 'package:tentura/main.dart' as app;
import 'package:tentura/ui/test_ids.dart';
import 'package:web/web.dart' as web;

import '../test/features/beacon_view/request_reading_finders.dart';
import 'support/e2e_test_helpers.dart';

String _beaconIdFromUrl(String url) {
  final match = RegExp(r'/beacon/view/([^/?]+)').firstMatch(url);
  if (match == null) {
    throw StateError('beacon id not found in url: $url');
  }
  return match.group(1)!;
}

bool _urlHasThreadQuery(String url, String threadId) =>
    url.contains('thread=$threadId');

Future<void> _backToMyWork(WidgetTester tester) async {
  for (var attempt = 0; attempt < 3; attempt++) {
    if (currentAppUrl() == kPathMyWork) {
      return;
    }

    // AutoLeadingWithFallback uses AutoLeadingButton (BackButton) when the
    // stack can pop, otherwise an IconButton with Icons.arrow_back (e.g. after
    // browser history.back() desyncs the AutoRoute stack from the URL).
    final back = find.byType(BackButton);
    final arrowBack = find.byIcon(Icons.arrow_back);
    if (back.evaluate().isNotEmpty) {
      await tapAndSettle(tester, back.first);
    } else if (arrowBack.evaluate().isNotEmpty) {
      await tapAndSettle(tester, arrowBack.first);
    } else {
      // Last resort: same destination as onFallback / fallbackPath.
      await goToPath(tester, kPathMyWork);
      return;
    }
  }

  if (currentAppUrl() != kPathMyWork) {
    throw StateError(
      'AppBar Back did not return to My Work after 3 attempts '
      '(url=${currentAppUrl()})',
    );
  }
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('request CHAT surface and deep-link routing', (tester) async {
    await launchApp(app.main);
    await tester.pump(const Duration(seconds: 2));

    final fixture = await bootstrapFixture(
      runId: uniqueRunId('request-threads-nav'),
    );
    final title = uniqueRequestTitle('IT threads nav');

    await logout(tester);
    await runE2eStep(
      'publish parent',
      () => createAndForwardRequest(
        tester,
        fixture: fixture,
        title: title,
      ),
    );

    await logout(tester);
    await runE2eStep(
      'helper offers help',
      () => offerHelpFromInbox(
        tester,
        fixture: fixture,
        requestTitle: title,
      ),
    );

    await logout(tester);
    await loginAs(tester, fixture.authorEmail);
    await runE2eStep(
      'open Request detail from My Work',
      () => openRequestFromMyWork(tester, requestTitle: title),
    );
    await tapAndSettle(
      tester,
      find.byKey(TestIds.key(TestIds.beaconTabPeople)),
    );
    final accept = find.byKey(
      TestIds.key(TestIds.helpOfferAccept(fixture.helperUserId)),
    );
    final remove = find.byKey(
      TestIds.key(TestIds.helpOfferRemove(fixture.helperUserId)),
    );
    if (accept.evaluate().isEmpty && remove.evaluate().isEmpty) {
      await tapAndSettle(tester, find.textContaining('Willing to help').first);
    }
    await pumpUntil(
      tester,
      () => accept.evaluate().isNotEmpty || remove.evaluate().isNotEmpty,
    );
    if (accept.evaluate().isNotEmpty) {
      await tapAndSettle(tester, accept);
    }

    await logout(tester);
    await loginAs(tester, fixture.helperEmail);
    await runE2eStep(
      'open Request detail from My Work',
      () => openRequestFromMyWork(tester, requestTitle: title),
    );
    final beaconId = _beaconIdFromUrl(currentAppUrl());

    await tapAndSettle(
      tester,
      find.byKey(TestIds.key(TestIds.beaconTabRoom)),
    );
    await pumpUntilVisible(
      tester,
      find.byKey(TestIds.key(TestIds.roomMessageInput)),
    );

    final message = await sendRoomMessage(
      tester,
      'Semantic thread navigation message',
    );

    await goToDeepLink(
      tester,
      '$kPathBeaconView/$beaconId/thread/${RequestThread.generalId}',
    );
    await pumpUntilVisible(
      tester,
      find.byKey(TestIds.key(TestIds.roomMessageInput)),
    );
    expect(
      _urlHasThreadQuery(currentAppUrl(), RequestThread.generalId),
      isTrue,
    );

    await goToDeepLink(
      tester,
      '$kPathBeaconView/$beaconId?tab=threads&message=${message.id}',
    );
    await pumpUntilVisible(
      tester,
      find.byKey(TestIds.key(TestIds.roomMessageInput)),
    );
    expect(
      _urlHasThreadQuery(currentAppUrl(), RequestThread.generalId),
      isTrue,
    );

    final chatUrl = currentAppUrl();
    web.window.history.back();
    await pumpUntil(
      tester,
      () => currentAppUrl() != chatUrl,
      timeout: const Duration(seconds: 15),
    );

    await _backToMyWork(tester);
    expect(currentAppUrl(), kPathMyWork);

    await runE2eStep(
      'open Request detail from My Work',
      () => openRequestFromMyWork(tester, requestTitle: title),
    );
    await tapAndSettle(
      tester,
      find.byKey(TestIds.key(TestIds.beaconTabRoom)),
    );
    await pumpUntilVisible(
      tester,
      find.byKey(TestIds.key(TestIds.roomMessageInput)),
    );
  });

  testWidgets(
    'Request reading session: title and Overview taps return to the start, '
    'Discussion keeps draft and anchor across a hidden arrival, links win',
    (tester) async {
      await launchApp(app.main);
      await pumpSettleBounded(tester);
      final fixture = await bootstrapClosureFixture(
        runId: uniqueRunId('reading'),
      );
      final id = fixture.beaconId;
      final helper = fixture.helperEmails.first;
      final title = toolbarTitle(fixture.beaconTitle);
      // The Discussion tab's own unread count badge, not any text '1'.
      final oneUnread = discussionUnreadBadge(1);

      // The fixture's helpers have offered help but are not admitted to the
      // Discussion yet: the author accepts the first one's offer.
      final admission = await postGraphQlAsUser(
        email: fixture.authorEmail,
        restoreEmail: fixture.authorEmail,
        request: GAcceptHelpOfferReq(
          (b) => b.vars
            ..beaconId = id
            ..offerUserId = fixture.helperUserIds.first,
        ),
      );
      expect((admission['data'] as Map)['acceptHelpOffer'], isNotNull);

      await logout(tester);
      await loginAs(tester, helper);
      final chat = GetIt.I<BeaconThreadsCase>();

      // This is a network read, not the ThreadsCubit projection under test.
      Future<RequestThread> serverThread() async => (await chat.listThreads(
        id,
      )).singleWhere((thread) => thread.isGeneral);

      Future<void> readLatest(String messageId) async {
        await tester.drag(discussion, const Offset(0, -4000));
        await pumpUntil(
          tester,
          () => messageVisible(tester, messageId),
          label: 'newest message in the viewport',
        );
        await pumpUntilAsync(tester, () async {
          final server = await serverThread();
          return server.unreadCount == 0 &&
              server.lastSeenAt != null &&
              !server.lastSeenAt!.isBefore(server.lastMessageAt!);
        }, label: 'read marker through the presented message');
      }

      final ids = <String>[];
      Future<void> postPackingList(int count) async {
        for (var i = ids.length, end = ids.length + count; i < end; i++) {
          final posted = await chat.createMessage(
            beaconId: id,
            body: 'Packing list $i: books and shelves',
          );
          expect(posted, isNotNull);
          ids.add(posted!);
        }
      }

      // Leave a known unread boundary well away from either end. The server
      // reads the room through its newest message, so the author reads the
      // first six before the other eighteen arrive.
      await postPackingList(6);
      final boundary = (await chat.fetchMessages(
        beaconId: id,
      )).singleWhere((m) => m.id == ids[5]);
      final seen = await postGraphQlAsUser(
        email: fixture.authorEmail,
        restoreEmail: helper,
        request: GMarkThreadSeenReq(
          (b) => b.vars
            ..beaconId = id
            ..threadId = RequestThread.generalId
            ..readThroughAt = boundary.createdAt.toUtc().toIso8601String(),
        ),
      );
      expect((seen['data'] as Map)['MarkThreadSeen'], isNotNull);
      await postPackingList(18);
      await logout(tester);
      await loginAs(tester, fixture.authorEmail);
      expect((await serverThread()).unreadCount, 18);
      await openRequestFromMyWork(tester, requestTitle: fixture.beaconTitle);
      await pumpUntilVisible(tester, title);
      await tapAndSettle(tester, discussionTab);
      await pumpUntilVisible(tester, composer);
      await pumpUntil(
        tester,
        () => messageVisible(tester, ids[6]),
        label: 'first unread on initial entry',
      );
      await settleReading(tester);
      expect(messageVisible(tester, ids[6]), isTrue);
      expect(messageVisible(tester, ids.last), isFalse);
      await readLatest(ids.last);

      const draft = 'Bring another trolley?';
      await tester.enterText(composer, draft);
      await settleReading(tester);
      final anchor = await readOlderMessages(tester);
      final before = await serverThread();
      expect(before.unreadCount, 0);
      await tapAndSettle(tester, overviewTab);
      expect(Uri.parse(currentAppUrl()).queryParameters['tab'], 'now');
      expect(overview, findsOneWidget);
      expect(oneUnread, findsNothing);
      final posted = await postGraphQlAsUser(
        email: helper,
        restoreEmail: fixture.authorEmail,
        request: GRoomMessageCreateReq(
          (b) => b.vars
            ..beaconId = id
            ..body = 'The trolley is here',
        ),
      );
      final arrival =
          ((posted['data'] as Map)['RoomMessageCreate'] as Map)['id'] as String;
      // Do not fetch, refresh or navigate to make the badge appear.
      await pumpUntilVisible(
        tester,
        oneUnread,
        label: 'realtime unread badge on hidden Discussion',
      );
      await settleReading(tester);
      expect(overview, findsOneWidget);
      expect(oneUnread, findsOneWidget);
      final hidden = await serverThread();
      expect(hidden.lastSeenAt, before.lastSeenAt);
      expect(hidden.unreadCount, 1);
      expect(hidden.messageCount, before.messageCount + 1);

      await tapAndSettle(tester, discussionTab);
      await pumpUntilVisible(tester, composer);
      await settleReading(tester);
      expectReadingAnchor(tester, anchor);
      expect(draftText(tester), draft);
      expect(messageVisible(tester, arrival), isFalse);
      expect((await serverThread()).lastSeenAt, before.lastSeenAt);
      await readLatest(arrival);
      await pumpUntil(
        tester,
        () => oneUnread.evaluate().isEmpty,
        label: 'badge clears on presentation',
      );

      final older = await readOlderMessages(tester);
      await tapAndSettle(tester, title);
      expectOverviewStart(tester);
      expect(Uri.parse(currentAppUrl()).queryParameters['tab'], 'now');
      await tapAndSettle(tester, discussionTab);
      await pumpUntilVisible(tester, composer);
      await settleReading(tester);
      expectReadingAnchor(tester, older);
      expect(draftText(tester), draft);
      expect(
        (await chat.fetchMessages(beaconId: id)).map((row) => row.body),
        isNot(contains(draft)),
      );
      await activateTitleWithKey(tester, title, LogicalKeyboardKey.enter);
      expectOverviewStart(tester);
      expect(Uri.parse(currentAppUrl()).queryParameters['tab'], 'now');
      await tapAndSettle(tester, discussionTab);
      await pumpUntilVisible(tester, composer);
      await settleReading(tester);
      expectReadingAnchor(tester, older);
      expect(draftText(tester), draft);
      await activateTitleWithKey(tester, title, LogicalKeyboardKey.space);
      expectOverviewStart(tester);
      expect(Uri.parse(currentAppUrl()).queryParameters['tab'], 'now');
      await tapAndSettle(tester, discussionTab);
      await pumpUntilVisible(tester, composer);
      await settleReading(tester);
      expectReadingAnchor(tester, older);
      expect(draftText(tester), draft);
      await tester.enterText(composer, '');
      await tapAndSettle(
        tester,
        find.byKey(TestIds.key(TestIds.beaconTabPeople)),
      );
      await tapAndSettle(tester, title);
      expectOverviewStart(tester);
      expect(Uri.parse(currentAppUrl()).queryParameters['tab'], 'now');
      web.window.history.back();
      await pumpUntil(
        tester,
        () => currentAppUrl() == kPathMyWork,
        label: 'one browser Back to My Work',
      );

      await openRequestFromMyWork(tester, requestTitle: fixture.beaconTitle);
      await pumpUntilVisible(tester, discussionTab);
      await tapAndSettle(tester, discussionTab);
      await pumpUntilVisible(tester, composer);
      await settleReading(tester);
      // Reselect while reading older history, without a URL message target.
      // Requests have one General list, not a second list of item threads.
      await readOlderMessages(tester);
      await tapAndSettle(tester, discussionTab);
      await pumpUntilVisible(tester, composer);
      await settleReading(tester);
      expect(messageVisible(tester, arrival), isTrue);
      expect(Uri.parse(currentAppUrl()).queryParameters['message'], isNull);
      await readOlderMessages(tester);
      final target = ids.first;
      expect(messageVisible(tester, target), isFalse);
      await tapAndSettle(tester, overviewTab);
      await goToDeepLink(
        tester,
        '$kPathBeaconView/$id?tab=room&thread=${RequestThread.generalId}&message=$target',
      );
      await pumpUntil(
        tester,
        () => messageVisible(tester, target),
        label: 'explicit message instead of saved anchor',
      );
      await settleReading(tester);
      expect(messageVisible(tester, target), isTrue);
      final otherTitle = uniqueRequestTitle('Separate reading session');
      final other = await createPublishedBeacon(
        title: otherTitle,
        description: List.filled(
          6,
          'Collect the boxes on Saturday.',
        ).join('\n'),
      );
      final otherIds = <String>[];
      for (var i = 0; i < 16; i++) {
        final posted = await chat.createMessage(
          beaconId: other,
          body: 'Delivery details for shelf $i',
        );
        expect(posted, isNotNull);
        otherIds.add(posted!);
      }
      await tapAndSettle(tester, overviewTab);
      await goToDeepLink(tester, '$kPathBeaconView/$other');
      await pumpUntilVisible(tester, toolbarTitle(otherTitle));
      expectOverviewStart(tester);
      await tapAndSettle(tester, discussionTab);
      await pumpUntilVisible(tester, composer);
      await pumpUntil(
        tester,
        () => messageVisible(tester, otherIds.last),
        label: 'latest when there is no unread or saved position',
      );
      await settleReading(tester);
      expect(messageVisible(tester, otherIds.last), isTrue);
      expect(messageVisible(tester, otherIds.first), isFalse);
      expect(draftText(tester), isEmpty);
      expect(messageTile(anchor.id), findsNothing);

      // Leave both surfaces well away from their initial positions. Use two
      // long Requests: a short destination could clamp a leaked offset to 0.
      final otherAnchor = await readOlderMessages(tester);
      final otherChatY = readingPosition(tester, discussion).pixels;
      await tapAndSettle(tester, overviewTab);
      await tester.drag(overview, const Offset(0, -280));
      await settleReading(tester);
      expect(readingPosition(tester, overview).pixels, greaterThan(0));
      // Repeat Overview tap: Overview to its start, Discussion untouched.
      await tapAndSettle(tester, overviewTab);
      await settleReading(tester);
      expectOverviewStart(tester);
      expect(Uri.parse(currentAppUrl()).queryParameters['tab'], 'now');
      await tapAndSettle(tester, discussionTab);
      await pumpUntilVisible(tester, composer);
      await settleReading(tester);
      expectReadingAnchor(tester, otherAnchor);
      expect(
        readingPosition(tester, discussion).pixels,
        closeTo(otherChatY, 1),
      );
      await tapAndSettle(tester, overviewTab);
      await settleReading(tester);
      expectOverviewStart(tester);
      await tester.drag(overview, const Offset(0, -280));
      await settleReading(tester);
      expect(readingPosition(tester, overview).pixels, greaterThan(0));
      final nextTitle = uniqueRequestTitle('Another long Request');
      final next = await createPublishedBeacon(
        title: nextTitle,
        description: List.filled(
          6,
          'Collect the boxes on Saturday.',
        ).join('\n'),
      );
      await goToDeepLink(tester, '$kPathBeaconView/$next');
      await pumpUntilVisible(tester, toolbarTitle(nextTitle));
      await settleReading(tester);
      expectOverviewStart(tester);
      expect(readingPosition(tester, overview).maxScrollExtent, greaterThan(0));
    },
  );
}
