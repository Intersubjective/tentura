import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:ferry/ferry.dart' show OperationRequest, RequestSerializer;
import 'package:http/http.dart' as http;
import 'package:tentura/features/beacon/data/gql/_g/beacon_child_create.req.gql.dart';
import 'package:tentura/features/beacon/data/gql/_g/beacon_create.req.gql.dart';
import 'package:tentura/features/beacon_view/data/gql/_g/beacon_help_offer_accept.req.gql.dart';
import 'package:tentura/features/forward/data/gql/_g/beacon_offer_help.req.gql.dart';
import 'package:tentura/features/forward/data/gql/_g/forward_beacon.req.gql.dart';
import 'package:webdriver/async_io.dart' hide TimeoutException;

const _appOrigin = 'https://dev.lvh.me:9443';
const _apiOrigin = 'http://127.0.0.1:2080';
const _driverUri = 'http://127.0.0.1:4444/';
const _sessionCookieName = '__Host-tentura_session';

Future<void> main() async {
  final qaToken = Platform.environment['QA_AUTH_TOKEN']?.trim() ?? '';
  if (qaToken.isEmpty) {
    throw StateError('QA_AUTH_TOKEN is required');
  }
  final runId =
      Platform.environment['REALTIME_MULTICLIENT_RUN_ID'] ??
      'realtime-${DateTime.now().microsecondsSinceEpoch}';
  final disabledPath =
      Platform.environment['REALTIME_MULTICLIENT_DISABLE_PATH']?.trim() ?? '';
  if (disabledPath.isNotEmpty &&
      disabledPath != 'live' &&
      disabledPath != 'catch_up') {
    throw StateError(
      'REALTIME_MULTICLIENT_DISABLE_PATH must be live or catch_up',
    );
  }
  final artifactDir = Directory(
    Platform.environment['REALTIME_MULTICLIENT_ARTIFACT_DIR'] ??
        'realtime-multiclient-artifacts/$runId',
  )..createSync(recursive: true);

  final timings = <String, int>{};
  final proof = <String, dynamic>{};
  final fixture = await _bootstrap(qaToken, runId);
  BrowserSession? author;
  BrowserSession? authorPeer;
  BrowserSession? helper;
  BrowserSession? helperPeer;
  Object? failure;
  StackTrace? failureStack;
  try {
    author = await BrowserSession.start('author', artifactDir);
    authorPeer = await BrowserSession.start('author-peer', artifactDir);
    helper = await BrowserSession.start('helper', artifactDir);
    helperPeer = await BrowserSession.start('helper-peer', artifactDir);
    await Future.wait([
      author.login(fixture.authorEmail),
      authorPeer.login(fixture.authorEmail),
      helper.login(fixture.helperEmail),
      helperPeer.login(fixture.helperEmail),
    ]);
    final authorAttentionBaseline = await _readAuthorAttentionBaseline(
      author,
      authorPeer,
    );
    if (disabledPath == 'live') {
      final suspended = await _controlSocket(
        qaToken,
        fixture.helperUserId,
        action: 'suspend',
      );
      _require(
        suspended.sessionsClosed > 0,
        'Live-delivery negative proof closed no helper session',
      );
    }
    await _runJourney(
      author: author,
      authorPeer: authorPeer,
      helper: helper,
      helperPeer: helperPeer,
      fixture: fixture,
      qaToken: qaToken,
      timings: timings,
      proof: proof,
      artifactDir: artifactDir,
      disabledPath: disabledPath,
      authorAttentionBaseline: authorAttentionBaseline,
    );
    await _assertNoUncaughtFlutterErrors([
      author,
      authorPeer,
      helper,
      helperPeer,
    ]);
  } catch (error, stackTrace) {
    failure = error;
    failureStack = stackTrace;
    File('${artifactDir.path}/failure.txt').writeAsStringSync(
      '$error\n$stackTrace',
    );
    await Future.wait([
      if (author != null) author.captureFailure(),
      if (authorPeer != null) authorPeer.captureFailure(),
      if (helper != null) helper.captureFailure(),
      if (helperPeer != null) helperPeer.captureFailure(),
    ]);
  } finally {
    await _controlSocket(
      qaToken,
      fixture.authorUserId,
      action: 'resume',
    );
    await _controlSocket(
      qaToken,
      fixture.helperUserId,
      action: 'resume',
    );
    await Future.wait([
      if (author != null) author.finish(),
      if (authorPeer != null) authorPeer.finish(),
      if (helper != null) helper.finish(),
      if (helperPeer != null) helperPeer.finish(),
    ]);
    File('${artifactDir.path}/timings.json').writeAsStringSync(
      const JsonEncoder.withIndent('  ').convert(timings),
    );
    if (proof.isNotEmpty) {
      File('${artifactDir.path}/proof.json').writeAsStringSync(
        const JsonEncoder.withIndent('  ').convert(proof),
      );
    }
  }

  if (failure != null) {
    Error.throwWithStackTrace(failure, failureStack!);
  }
  stdout.writeln(
    '[realtime-multiclient] PASS run=$runId timings=${jsonEncode(timings)}',
  );
}

Future<void> _runJourney({
  required BrowserSession author,
  required BrowserSession authorPeer,
  required BrowserSession helper,
  required BrowserSession helperPeer,
  required Fixture fixture,
  required String qaToken,
  required Map<String, int> timings,
  required Map<String, dynamic> proof,
  required Directory artifactDir,
  required String disabledPath,
  required int authorAttentionBaseline,
}) async {
  final suffix = DateTime.now().microsecondsSinceEpoch;
  final title = 'Realtime request $suffix';
  final chatMessage = 'Realtime chat $suffix';
  final failedMessage = 'Must not deliver $suffix';
  final gapMessage = 'Reconnect catch-up $suffix';
  final myWorkUnreadMessage = 'Same account My Work unread $suffix';

  // 1. Helper Inbox stays mounted while the author publishes and forwards.
  await helper.open('/home/inbox');
  await helper.waitForText('For you');
  await author.open('/beacon/new');
  await author.setTestId('request.title', title);
  await author.setTestId(
    'request.description',
    'Simultaneous WebDriver proof for $title',
  );
  await author.clickText('Next: Recipients');
  await author.clickTestId(
    'forward.recipient.checkbox.${fixture.helperUserId}',
  );

  await author.setNetworkLatency(const Duration(milliseconds: 700));
  final submitStarted = author.clickTestId('forward.submit');
  // A recipient with no personal note opens the shared-note coverage sheet.
  // Empty optional note + primary Forward is enough; there is no skip-send CTA.
  await author.waitForText('Shared note');
  await author.clickText('Forward to 1');
  await author.waitForTestIdDisabled('forward.submit');
  await author.setNetworkLatency(Duration.zero);
  await submitStarted;
  timings['inbox_delivery_ms'] = await _measureUntil(
    () => helper.hasText(title),
    timeout: const Duration(seconds: 5),
  );
  _require(await helper.textCount(title) == 1, 'Inbox card duplicated');

  // Open People before the helper command so convergence cannot be navigation.
  await author.open('/home/work');
  await author.clickText(title);
  await _waitUntil(
    () async => (await author.driver.currentUrl).contains('/beacon/view/'),
  );
  final beaconId = _beaconIdFromUrl(await author.driver.currentUrl);
  await author.clickTestId('beacon.tab.people');
  await authorPeer.open('/home/inbox/history');
  await authorPeer.waitForText('Updates');

  // 2. Helper offers help; the already-mounted People projection converges.
  await helper.open('/home/inbox');
  await helper.waitForText('For you');
  await helper.waitForText(title);
  await helper.waitForTestId('inbox.offer_help');
  await helper.clickTestId('inbox.offer_help');
  await helper.waitForTestId('help_offer.message');
  await helper.setTestId('help_offer.message', 'I can help with software');
  await helper.clickTestId('help_offer.browse_categories');
  await helper.setTestId('help_offer.search', 'software');
  await helper.clickTestId('capability.software');
  await helper.clickTestId('help_offer.submit');
  timings['updates_delivery_ms'] = await _measureUntil(
    () => authorPeer.hasUpdatesUnreadCount(authorAttentionBaseline + 1),
    timeout: const Duration(seconds: 5),
  );

  // 2a. The enabled Updates slice receives exactly one offer receipt in both
  // author sessions. Opening the card must mark it seen before navigating to
  // exact People target. Reading preserves active attention (R2).
  await author.open('/home/inbox/history');
  await author.waitForText('Updates');
  await Future.wait([
    author.waitForText('offered help'),
    authorPeer.waitForText('offered help'),
    _waitUntil(() => author.hasUpdatesUnreadCount(authorAttentionBaseline + 1)),
    _waitUntil(
      () => authorPeer.hasUpdatesUnreadCount(authorAttentionBaseline + 1),
    ),
  ]);
  _require(
    await authorPeer.textCount('offered help') == 1,
    'Offer produced duplicate Updates cards',
  );
  final offerReceiptIds = (await author.updatesReceiptIds()).toSet()
    ..removeAll(await authorPeer.seenUpdatesReceiptIds());
  _require(offerReceiptIds.length == 1, 'Expected one unseen offer receipt');
  final offerReceiptId = offerReceiptIds.single;
  await author.clickText('offered help');
  await _waitUntil(
    () async =>
        (await author.driver.currentUrl).contains('/beacon/view/$beaconId'),
  );
  await author.waitForText('People');
  await author.open('/home/inbox/history');
  await author.waitForText('Updates');
  timings['updates_open_ack_ms'] = await _measureUntil(
    () async =>
        await author.isUpdatesReceiptSeen(offerReceiptId) &&
        await authorPeer.isUpdatesReceiptSeen(offerReceiptId) &&
        await author.hasUpdatesUnreadCount(authorAttentionBaseline + 1) &&
        await authorPeer.hasUpdatesUnreadCount(authorAttentionBaseline + 1),
    timeout: const Duration(seconds: 3),
  );

  // An offer is not room admission. Accept it through the author-facing
  // People workflow before asserting the helper can participate in General.
  await author.open('/beacon/view/$beaconId');
  await author.clickTestId('beacon.hud_author_action.reviewOffers');
  await author.waitForTestId('help_offer.${fixture.helperUserId}.accept');
  await author.clickTestId('help_offer.${fixture.helperUserId}.accept');

  // 3. Both Chat views stay mounted. First prove the established error UI,
  // then prove the successful hint creates exactly one remote bubble.
  // helperPeer enters Chat so helper's same-account My Work tab stays room-naive.
  await Future.wait([
    _openGeneral(author, beaconId),
    _openGeneral(helperPeer, beaconId),
  ]);

  await helperPeer.blockGraphql(true);
  await helperPeer.sendChatMessage(failedMessage);
  await helperPeer.waitForText('No Internet connection');
  _require(
    !await author.hasText(failedMessage),
    'Failed message was delivered',
  );
  await helperPeer.blockGraphql(false);
  // Error snackbars remain visible for 15 seconds and cover the composer. The
  // blocked mutation remains the pending composer action, so explicitly retry
  // it before proving a distinct subsequent send.
  await helperPeer.dismissSnackBar('No Internet connection');
  await helperPeer.waitForTextGone('No Internet connection');
  await helperPeer.sendChatMessage(failedMessage);
  await _waitUntil(
    () => author.hasText(failedMessage),
    timeout: const Duration(seconds: 8),
  );

  await helperPeer.sendChatMessage(chatMessage);
  timings['chat_delivery_ms'] = await _measureUntil(
    () => author.hasText(chatMessage),
    timeout: const Duration(seconds: 5),
  );
  _require(await author.textCount(chatMessage) == 1, 'Chat bubble duplicated');

  // 3a. Two independently authenticated sessions for the helper account prove
  // room_seen convergence. One tab remains mounted on My Work while its
  // same-account peer reads Chat; the mounted projection never navigates or
  // reloads. Inbox uses the same desk-relevant stream and has a focused Cubit
  // contract because offered Requests are no longer present in Inbox.
  await Future.wait([
    helper.open('/home/work'),
    helperPeer.open('/home/work'),
  ]);
  await Future.wait([
    helper.waitForText(title),
    helperPeer.waitForText(title),
  ]);
  final unreadBeforeProbe = await _roomUnreadFromStatus(helper, beaconId);
  await author.sendChatMessage(myWorkUnreadMessage);
  await author.waitForText(myWorkUnreadMessage);
  await _waitUntil(
    () async =>
        await _roomUnreadFromStatus(helper, beaconId) == unreadBeforeProbe + 1,
  );
  await _openGeneral(helperPeer, beaconId);
  await helperPeer.waitForText(myWorkUnreadMessage);
  timings['same_account_my_work_read_ms'] = await _measureUntil(
    () async => await _roomUnreadFromStatus(helper, beaconId) == 0,
    timeout: const Duration(seconds: 5),
  );

  // 4. Nested child hierarchy convergence on a mounted parent Now view.
  // The helper is an admitted participant and may publish a child; the author's
  // second session must converge without navigation while Inbox stays unchanged.
  final childTitle = 'Nested child $suffix';
  final childClientCommandId = 'nested-$suffix';
  await Future.wait([
    authorPeer.open('/beacon/view/$beaconId'),
    helper.open('/beacon/view/$beaconId'),
  ]);
  await Future.wait([
    authorPeer.clickTestId('beacon.tab.now'),
    helper.clickTestId('beacon.tab.now'),
  ]);
  // Child request cards render on Now; Chat opens General directly.
  // Keep Now mounted so the new card must arrive without navigation.
  await Future.wait([
    authorPeer.waitForTestId('request.child.create'),
    helper.waitForTestId('request.child.create'),
  ]);
  final childBeaconId = await _createPublishedChildViaApi(
    helperEmail: fixture.helperEmail,
    parentBeaconId: beaconId,
    title: childTitle,
    clientCommandId: childClientCommandId,
  );
  timings['hierarchy_child_create_ms'] = await _measureUntil(
    () => authorPeer.hasText(childTitle),
    timeout: const Duration(seconds: 5),
  );
  _require(
    await authorPeer.textCount(childTitle) == 1,
    'Nested child card duplicated on parent view',
  );
  await author.open('/home/inbox');
  await author.waitForText('For you');
  _require(
    !await author.hasText(childTitle),
    'Nested child appeared in Inbox without direct involvement',
  );
  proof['nested_hierarchy'] = {
    'childBeaconId': childBeaconId,
    'delivery_ms': timings['hierarchy_child_create_ms'],
    'ok': true,
  };

  // 5. Helper My Work stays mounted while the author enters review.
  await helper.open('/home/work');
  await helper.waitForText(title);
  await author.open('/beacon/view/$beaconId');
  await author.clickTestId('beacon.hud_author_action.markEnoughHelp');
  await author.clickTestId('beacon.hud.mark_enough_help.confirm');
  timings['my_work_status_ms'] = await _measureUntil(
    () => helper.hasText('Enough help — in motion'),
    timeout: const Duration(seconds: 5),
  );
  await author.clickTestId('beacon.hud_author_action.wrapUpForReview');
  await author.clickTestId('beacon.close.confirm');
  timings['my_work_review_ms'] = await _measureUntil(
    () => helper.hasText('Wrapping up'),
    timeout: const Duration(seconds: 5),
  );
  _require(await helper.hasText(title), 'Request disappeared from My Work');

  // 6. Force a confirmed missed-event window. The server deny gate prevents
  // auth until resume, so the mutation cannot be delivered live.
  await Future.wait([
    _openGeneral(author, beaconId),
    _openGeneral(helper, beaconId),
  ]);
  final suspended = await _controlSocket(
    qaToken,
    fixture.helperUserId,
    action: 'suspend',
  );
  _require(suspended.sessionsClosed > 0, 'QA gate closed no helper session');
  await author.sendChatMessage(gapMessage);
  _require(
    !await helper.hasText(gapMessage),
    'Gap mutation arrived while gated',
  );
  if (disabledPath != 'catch_up') {
    await _controlSocket(qaToken, fixture.helperUserId, action: 'resume');
  }
  timings['reconnect_catch_up_ms'] = await _measureUntil(
    () => helper.hasText(gapMessage),
    timeout: const Duration(seconds: 8),
  );
  _require(
    await helper.textCount(gapMessage) == 1,
    'Catch-up produced duplicate stable content',
  );

  // 7. Author Profile stays mounted while helper changes the friendship.
  await author.open('/profile/view/${fixture.helperUserId}');
  await author.waitForText('Trust: mutual');
  await helper.open('/profile/view/${fixture.authorUserId}');
  await helper.waitForText('Trust: mutual');
  await helper.clickText('Show menu');
  await helper.clickText('Stop trusting');
  await helper.clickText('Remove');
  timings['profile_friendship_ms'] = await _measureUntil(
    () => author.hasText('Trust: one-way out'),
    timeout: const Duration(seconds: 5),
  );

  // Issue #102 setup: ask/promise/blocker coordination items are retired
  // (General-only discussion, see nested-requests plan); the closest surviving
  // "directed obligation transition, accepted by the counterpart, receipt to
  // the initiator" flow is a help offer being accepted by the beacon author.
  // The receipt lands on the OFFERER (helper), not the accepter, so helper is
  // the party staying on My Work / Updates while author performs the accept
  // via API. A fresh beacon isolates this from the help-offer cycle already
  // exercised on the primary beaconId earlier in this journey.
  final offer102BeaconId = await _createBeaconViaApi(
    authorEmail: fixture.authorEmail,
    title: 'Accept proof $suffix',
  );
  await _forwardBeaconViaApi(
    authorEmail: fixture.authorEmail,
    beaconId: offer102BeaconId,
    recipientId: fixture.helperUserId,
  );
  await _offerHelpViaApi(
    helperEmail: fixture.helperEmail,
    beaconId: offer102BeaconId,
    message: '102 accept regression $suffix',
  );

  // 8. Issue #102: helper stays on My Work; author accepts the offer via API.
  await Future.wait([
    helper.open('/home/work'),
    helperPeer.open('/home/inbox/history'),
  ]);
  await Future.wait([
    helper.waitForText('Accept proof $suffix'),
    helperPeer.waitForText('Updates'),
  ]);
  final receiptIdsBefore102 = await helperPeer.collectUpdatesReceiptIds();
  await _acceptHelpOfferViaApi(
    authorEmail: fixture.authorEmail,
    beaconId: offer102BeaconId,
    offerUserId: fixture.helperUserId,
  );
  // Do not additionally require helper.hasText('Coordinating the plan'):
  // the main journey beacon already shows that exact phase text on this
  // same My Work list well before this point, so it is always trivially
  // true and cannot signal this specific beacon's own convergence. The
  // receipt id delta on helperPeer is the only signal precise to this
  // beacon's own accept event.
  timings['my_work_102_delivery_ms'] = await _measureUntil(
    () async => (await helperPeer.collectUpdatesReceiptIds())
        .difference(receiptIdsBefore102)
        .isNotEmpty,
    timeout: const Duration(seconds: 5),
  );
  // Note: 'Your offer was accepted' is the generic offer_accepted fallback
  // body shared by any beacon's acceptance event, including the main
  // beaconId's own help-offer accepted earlier in this journey (step 2b) —
  // a whole-feed text count is not scoped per beacon, so uniqueness is
  // instead proven below via the receipt id delta, which is.
  final receiptIdsAfter102 = await helperPeer.collectUpdatesReceiptIds();
  final newReceiptIds102 = receiptIdsAfter102.difference(receiptIdsBefore102);
  _require(
    newReceiptIds102.length == 1,
    'Expected exactly one new Updates receipt id',
  );
  final receiptId102 = newReceiptIds102.single;
  _require(
    await helperPeer.receiptIdCount(receiptId102) == 1,
    'Duplicate stable receipt id in Updates feed',
  );
  final qaLatencyMs = await helper.readQaHeadRefreshLatencyMs();
  if (qaLatencyMs != null) {
    timings['my_work_102_qa_head_refresh_latency_ms'] = qaLatencyMs;
  }
  proof['my_work_102'] = {
    'runId': Platform.environment['REALTIME_MULTICLIENT_RUN_ID'],
    'beaconId': offer102BeaconId,
    'receiptId': receiptId102,
    'delivery_ms': timings['my_work_102_delivery_ms'],
    'qa_head_refresh_latency_ms': qaLatencyMs,
    'artifactDir': artifactDir.path,
    'ok': true,
  };

  // 9. Missed attention receipt: helper socket gated, then catch-up without dupes.
  // Forwarding itself notifies helper (the recipient) via Updates, so let that
  // settle before snapshotting the pre-suspend baseline — otherwise its own
  // delivery can race the suspend and look like a receipt that arrived while
  // gated.
  final receiptIdsBeforeForward = await helperPeer.collectUpdatesReceiptIds();
  final reconnectBeaconId = await _createBeaconViaApi(
    authorEmail: fixture.authorEmail,
    title: 'Reconnect catch-up offer $suffix',
  );
  await _forwardBeaconViaApi(
    authorEmail: fixture.authorEmail,
    beaconId: reconnectBeaconId,
    recipientId: fixture.helperUserId,
  );
  await _waitUntil(
    () async => (await helperPeer.collectUpdatesReceiptIds())
        .difference(receiptIdsBeforeForward)
        .isNotEmpty,
  );
  await _offerHelpViaApi(
    helperEmail: fixture.helperEmail,
    beaconId: reconnectBeaconId,
    message: 'Attention reconnect proof $suffix',
  );
  final receiptIdsBeforeReconnect = await helperPeer.collectUpdatesReceiptIds();
  final suspendedHelper = await _controlSocket(
    qaToken,
    fixture.helperUserId,
    action: 'suspend',
  );
  _require(
    suspendedHelper.sessionsClosed > 0,
    'QA gate closed no helper session',
  );
  await _acceptHelpOfferViaApi(
    authorEmail: fixture.authorEmail,
    beaconId: reconnectBeaconId,
    offerUserId: fixture.helperUserId,
  );
  final receiptIdsWhileGated = await helperPeer.collectUpdatesReceiptIds();
  _require(
    receiptIdsWhileGated.difference(receiptIdsBeforeReconnect).isEmpty,
    'Attention receipt arrived while helper socket was gated',
  );
  if (disabledPath != 'catch_up') {
    await _controlSocket(qaToken, fixture.helperUserId, action: 'resume');
  }
  timings['attention_reconnect_catch_up_ms'] = await _measureUntil(
    () async {
      final ids = await helperPeer.collectUpdatesReceiptIds();
      return ids.difference(receiptIdsBeforeReconnect).length == 1;
    },
    timeout: const Duration(seconds: 8),
  );
  final receiptIdsAfterReconnect = await helperPeer.collectUpdatesReceiptIds();
  _require(
    receiptIdsAfterReconnect.length == receiptIdsAfterReconnect.toSet().length,
    'Reconnect catch-up duplicated a receipt id in the feed',
  );
  final newReceiptIdsReconnect = receiptIdsAfterReconnect.difference(
    receiptIdsBeforeReconnect,
  );
  _require(
    newReceiptIdsReconnect.length == 1,
    'Reconnect catch-up produced wrong receipt id count',
  );
  _require(
    await helperPeer.receiptIdCount(newReceiptIdsReconnect.single) == 1,
    'Reconnect catch-up duplicated stable receipt content',
  );
  proof['attention_reconnect'] = {
    'receiptIdsBefore': receiptIdsBeforeReconnect.toList(),
    'receiptIdsAfter': receiptIdsAfterReconnect.toList(),
    'newReceiptIds': newReceiptIdsReconnect.toList(),
    'catch_up_ms': timings['attention_reconnect_catch_up_ms'],
    'ok': true,
  };

  // Connected delivery budget is p95 <= 1.5s. A single run records samples;
  // the shell runner aggregates five consecutive runs as the exit gate.
  for (final entry in timings.entries) {
    final reconnect =
        entry.key == 'reconnect_catch_up_ms' ||
        entry.key == 'attention_reconnect_catch_up_ms';
    final budgetMs = reconnect ? 3000 : 1500;
    _require(
      entry.value <= budgetMs,
      '${entry.key}=${entry.value}ms exceeded ${budgetMs}ms',
    );
  }
}

// Chat opens General directly; there is no thread list to select from.
Future<void> _openGeneral(BrowserSession session, String beaconId) async {
  await session.open('/beacon/view/$beaconId');
  await _waitUntil(
    () async =>
        await session.hasTestId('room.message.input') ||
        await session.hasTestId('beacon.tab.room'),
  );
  if (!await session.hasTestId('room.message.input')) {
    await session.clickTestId('beacon.tab.room');
  }
  await session.waitForTestId('room.message.input');
}

Future<int> _readAuthorAttentionBaseline(
  BrowserSession author,
  BrowserSession authorPeer,
) async {
  // Bootstrap receipts remain active after Read all (R2). Prove seen-state
  // convergence separately and retain their count as the journey baseline.
  await Future.wait([
    author.open('/home/inbox/history'),
    authorPeer.open('/home/inbox/history'),
  ]);
  await Future.wait([
    author.waitForText('Updates'),
    authorPeer.waitForText('Updates'),
  ]);
  late List<String> baselineIds;
  await _waitUntil(() async {
    baselineIds = await author.updatesReceiptIds();
    if (baselineIds.isEmpty) return false;
    return await author.hasUpdatesUnreadCount(baselineIds.length) &&
        await authorPeer.hasUpdatesUnreadCount(baselineIds.length) &&
        (await authorPeer.updatesReceiptIds()).toSet().containsAll(baselineIds);
  });
  for (final session in [author, authorPeer]) {
    for (final id in baselineIds) {
      _require(
        await session.hasUpdatesReceiptReadState(id, seen: false),
        'Bootstrap receipt was already seen: $id',
      );
    }
  }

  await author.clickText('Read all');
  await _waitUntil(() async {
    for (final session in [author, authorPeer]) {
      for (final id in baselineIds) {
        if (!await session.isUpdatesReceiptSeen(id)) return false;
      }
      if (!await session.hasUpdatesUnreadCount(baselineIds.length))
        return false;
    }
    return true;
  }, timeout: const Duration(seconds: 5));

  return baselineIds.length;
}

String _beaconIdFromUrl(String rawUrl) {
  final match = RegExp('/beacon/view/([^/?#]+)').firstMatch(rawUrl);
  if (match == null) throw StateError('No beacon id in $rawUrl');
  return match.group(1)!;
}

Future<int> _roomUnreadFromStatus(
  BrowserSession session,
  String beaconId,
) async {
  final testId = 'my_work.room_status.$beaconId';
  final result = await session.driver.execute(
    '''
    const wanted = arguments[0];
    const elements = Array.from(document.querySelectorAll('*'));
    for (const element of elements) {
      for (const attr of Array.from(element.attributes || [])) {
        if (attr.value !== wanted) continue;
        const text = element.getAttribute('aria-label') ||
          element.innerText || element.textContent || '';
        const match = text.match(/\\+(\\d+)/);
        return match ? parseInt(match[1], 10) : 0;
      }
    }
    return 0;
  ''',
    [testId],
  );
  return (result as num?)?.toInt() ?? 0;
}

Future<int> _measureUntil(
  FutureOr<bool> Function() condition, {
  required Duration timeout,
}) async {
  final stopwatch = Stopwatch()..start();
  await _waitUntil(condition, timeout: timeout);
  return stopwatch.elapsedMilliseconds;
}

Future<void> _waitUntil(
  FutureOr<bool> Function() condition, {
  Duration timeout = const Duration(seconds: 45),
}) async {
  final deadline = DateTime.timestamp().add(timeout);
  while (DateTime.timestamp().isBefore(deadline)) {
    if (await condition()) return;
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
  throw TimeoutException('Condition did not converge within $timeout');
}

void _require(bool condition, String message) {
  if (!condition) throw StateError(message);
}

Future<Fixture> _bootstrap(String token, String runId) async {
  final response = await http.post(
    Uri.parse('$_apiOrigin/_qa/integration/bootstrap'),
    headers: {
      HttpHeaders.authorizationHeader: 'Bearer $token',
      HttpHeaders.contentTypeHeader: 'application/json',
    },
    body: jsonEncode({'runId': runId}),
  );
  if (response.statusCode != HttpStatus.ok) {
    throw HttpException(
      'QA bootstrap ${response.statusCode}: ${response.body}',
    );
  }
  final body = jsonDecode(response.body) as Map<String, dynamic>;
  return Fixture(
    authorEmail: body['authorEmail']! as String,
    authorUserId: body['authorUserId']! as String,
    helperEmail: body['helperEmail']! as String,
    helperUserId: body['helperUserId']! as String,
  );
}

Future<SocketControlResult> _controlSocket(
  String token,
  String userId, {
  required String action,
}) async {
  final response = await http.post(
    Uri.parse('$_apiOrigin/_qa/integration/realtime-socket'),
    headers: {
      HttpHeaders.authorizationHeader: 'Bearer $token',
      HttpHeaders.contentTypeHeader: 'application/json',
    },
    body: jsonEncode({'userId': userId, 'action': action}),
  );
  if (response.statusCode != HttpStatus.ok) {
    throw HttpException(
      'QA realtime socket $action ${response.statusCode}: ${response.body}',
    );
  }
  final body = jsonDecode(response.body) as Map<String, dynamic>;
  return SocketControlResult(
    suspended: body['suspended']! as bool,
    sessionsClosed: body['sessionsClosed']! as int,
  );
}

Future<String> _createBeaconViaApi({
  required String authorEmail,
  required String title,
}) async {
  final request = GBeaconCreateReq(
    (b) => b.vars
      ..title = title
      ..description = title
      ..draft = false,
  );
  final response = await _postGraphQlAuthenticated(
    email: authorEmail,
    request: request,
  );
  final errors = response['errors'];
  if (errors != null) {
    throw StateError('beaconCreate failed: $errors');
  }
  final data = response['data'] as Map<String, dynamic>?;
  final beaconCreate = data?['beaconCreate'] as Map<String, dynamic>?;
  final id = beaconCreate?['id'] as String?;
  if (id == null || id.isEmpty) {
    throw StateError('beaconCreate returned no id: $response');
  }
  return id;
}

Future<void> _forwardBeaconViaApi({
  required String authorEmail,
  required String beaconId,
  required String recipientId,
}) async {
  final request = GForwardBeaconReq(
    (b) => b.vars
      ..beaconId = beaconId
      ..recipientIds.add(recipientId),
  );
  final response = await _postGraphQlAuthenticated(
    email: authorEmail,
    request: request,
  );
  final errors = response['errors'];
  if (errors != null) {
    throw StateError('beaconForward failed: $errors');
  }
  final data = response['data'] as Map<String, dynamic>?;
  final beaconForward = data?['beaconForward'] as Map<String, dynamic>?;
  final delivered =
      (beaconForward?['deliveredRecipientIds'] as List?)?.cast<String>() ??
      const <String>[];
  if (!delivered.contains(recipientId)) {
    throw StateError('beaconForward did not deliver to recipient: $response');
  }
}

Future<void> _offerHelpViaApi({
  required String helperEmail,
  required String beaconId,
  required String message,
}) async {
  final request = GBeaconOfferHelpReq(
    (b) => b.vars
      ..beaconId = beaconId
      ..message = message,
  );
  final response = await _postGraphQlAuthenticated(
    email: helperEmail,
    request: request,
  );
  final errors = response['errors'];
  if (errors != null) {
    throw StateError('beaconOfferHelp failed: $errors');
  }
  final data = response['data'] as Map<String, dynamic>?;
  if (data?['beaconOfferHelp'] != true) {
    throw StateError('beaconOfferHelp did not succeed: $response');
  }
}

Future<void> _acceptHelpOfferViaApi({
  required String authorEmail,
  required String beaconId,
  required String offerUserId,
}) async {
  final request = GAcceptHelpOfferReq(
    (b) => b.vars
      ..beaconId = beaconId
      ..offerUserId = offerUserId,
  );
  final response = await _postGraphQlAuthenticated(
    email: authorEmail,
    request: request,
  );
  final errors = response['errors'];
  if (errors != null) {
    throw StateError('acceptHelpOffer failed: $errors');
  }
  final data = response['data'] as Map<String, dynamic>?;
  final acceptHelpOffer = data?['acceptHelpOffer'] as Map<String, dynamic>?;
  if (acceptHelpOffer?['beaconId'] != beaconId) {
    throw StateError('acceptHelpOffer did not resolve: $response');
  }
}

Future<String> _createPublishedChildViaApi({
  required String helperEmail,
  required String parentBeaconId,
  required String title,
  required String clientCommandId,
}) async {
  final request = GBeaconChildCreateReq(
    (b) => b.vars
      ..parentBeaconId = parentBeaconId
      ..clientCommandId = clientCommandId
      ..title = title
      ..description = title
      ..draft = false,
  );
  final response = await _postGraphQlAuthenticated(
    email: helperEmail,
    request: request,
  );
  final errors = response['errors'];
  if (errors != null) {
    throw StateError('beaconChildCreate failed: $errors');
  }
  final data = response['data'] as Map<String, dynamic>?;
  final result = data?['beaconChildCreate'] as Map<String, dynamic>?;
  final beaconId = result?['beaconId'] as String?;
  if (beaconId == null || beaconId.isEmpty) {
    throw StateError('beaconChildCreate returned no beaconId: $response');
  }
  return beaconId;
}

Future<Map<String, dynamic>> _postGraphQlAuthenticated({
  required String email,
  required OperationRequest<Object?, Object?> request,
}) async {
  final bearer = await _bearerTokenForEmail(email);
  final client = HttpClient();
  try {
    final gqlUri = Uri.parse('$_apiOrigin/api/v2/graphql');
    final gqlRequest = await client.postUrl(gqlUri);
    gqlRequest.headers.set(HttpHeaders.contentTypeHeader, 'application/json');
    gqlRequest.headers.set(HttpHeaders.authorizationHeader, 'Bearer $bearer');
    gqlRequest.write(
      jsonEncode(
        const RequestSerializer().serializeRequest(request.execRequest),
      ),
    );
    final gqlResponse = await gqlRequest.close();
    final gqlBody = await gqlResponse.transform(utf8.decoder).join();
    if (gqlResponse.statusCode != HttpStatus.ok) {
      throw StateError(
        'GraphQL HTTP ${gqlResponse.statusCode} for $email: $gqlBody',
      );
    }
    final decoded = jsonDecode(gqlBody);
    if (decoded is! Map<String, dynamic>) {
      throw StateError('GraphQL returned non-object for $email: $gqlBody');
    }
    return decoded;
  } finally {
    client.close(force: true);
  }
}

Future<String> _bearerTokenForEmail(String email) async {
  final client = HttpClient();
  try {
    final loginUri = Uri.parse('$_apiOrigin/api/v2/auth/email/test-login');
    final loginRequest = await client.postUrl(loginUri);
    loginRequest.headers.set(HttpHeaders.contentTypeHeader, 'application/json');
    loginRequest.write(jsonEncode({'email': email}));
    final loginResponse = await loginRequest.close();
    final loginBody = await loginResponse.transform(utf8.decoder).join();
    if (loginResponse.statusCode != HttpStatus.ok) {
      throw StateError(
        'test-login failed for $email: ${loginResponse.statusCode} $loginBody',
      );
    }

    final sessionCookie = _sessionCookieFromResponse(loginResponse);
    if (sessionCookie == null) {
      throw StateError('test-login did not set session cookie for $email');
    }

    final tokenUri = Uri.parse('$_apiOrigin/api/v2/session/access-token');
    final tokenRequest = await client.postUrl(tokenUri);
    tokenRequest.headers.set(HttpHeaders.cookieHeader, sessionCookie);
    final tokenResponse = await tokenRequest.close();
    final tokenBody = await tokenResponse.transform(utf8.decoder).join();
    if (tokenResponse.statusCode != HttpStatus.ok) {
      throw StateError(
        'access-token failed for $email: ${tokenResponse.statusCode} $tokenBody',
      );
    }
    final decoded = jsonDecode(tokenBody) as Map<String, dynamic>;
    final token = decoded['access_token'] as String?;
    if (token == null || token.isEmpty) {
      throw StateError('access-token missing for $email: $tokenBody');
    }
    return token;
  } finally {
    client.close(force: true);
  }
}

String? _sessionCookieFromResponse(HttpClientResponse response) {
  final setCookies = response.headers[HttpHeaders.setCookieHeader];
  if (setCookies == null) {
    return null;
  }
  for (final raw in setCookies) {
    final nameValue = raw.split(';').first.trim();
    if (nameValue.startsWith('$_sessionCookieName=')) {
      return nameValue;
    }
  }
  return null;
}

Future<void> _assertNoUncaughtFlutterErrors(
  Iterable<BrowserSession> sessions,
) async {
  final pattern = RegExp(
    'FlutterError|Another exception was thrown|Uncaught (?:Error|Exception)|DartError',
  );
  for (final session in sessions) {
    final logs = await session.readBrowserLogs();
    final uncaught = logs.where(
      (entry) => pattern.hasMatch(entry.message ?? ''),
    );
    if (uncaught.isNotEmpty) {
      throw StateError(
        '${session.name} had uncaught Flutter errors:\n${uncaught.join('\n')}',
      );
    }
  }
}

final class BrowserSession {
  BrowserSession._(this.name, this.driver, this._artifactDir);

  final String name;
  final WebDriver driver;
  final Directory _artifactDir;
  final _browserLogs = <LogEntry>[];
  final _performanceLogs = <LogEntry>[];

  static Future<BrowserSession> start(
    String name,
    Directory artifactDir,
  ) async {
    final driver = await createDriver(
      uri: Uri.parse(_driverUri),
      spec: WebDriverSpec.W3c,
      desired: {
        Capabilities.browserName: Browser.chrome,
        Capabilities.acceptInsecureCerts: true,
        Capabilities.chromeOptions: {
          'args': [
            '--headless=new',
            '--no-sandbox',
            '--disable-dev-shm-usage',
            '--window-size=500,1000',
          ],
        },
        'goog:loggingPrefs': {'browser': 'ALL', 'performance': 'ALL'},
      },
    );
    return BrowserSession._(name, driver, artifactDir);
  }

  Future<void> login(String email) async {
    await driver.get(_appOrigin);
    final result = await driver.executeAsync(
      '''
      const done = arguments[arguments.length - 1];
      fetch('/api/v2/auth/email/test-login', {
        method: 'POST',
        credentials: 'include',
        headers: {'Content-Type': 'application/json'},
        body: JSON.stringify({email: arguments[0]})
      }).then(async response => done({
        status: response.status,
        body: await response.text()
      })).catch(error => done({error: String(error)}));
    ''',
      [email],
    );
    if (result is! Map || result['status'] != HttpStatus.ok) {
      throw StateError('$name login failed: $result');
    }
    await driver.refresh();
    await waitForText(
      'Requests',
      timeout: const Duration(seconds: 45),
    );
  }

  Future<void> open(String path) async {
    final route = '#$path';
    await driver.get('$_appOrigin/$route');
    await _waitUntil(
      () async => (await driver.currentUrl).contains(path.split('?').first),
    );
  }

  Future<void> setTestId(String id, String value) async {
    late WebElement editable;
    await _waitUntil(() async {
      final result = await driver.execute(
        '''
        const wanted = arguments[0];
        const visible = element => {
          const style = window.getComputedStyle(element);
          const rect = element.getBoundingClientRect();
          return style.visibility !== 'hidden' && style.display !== 'none' &&
            rect.width > 0 && rect.height > 0;
        };
        const tagged = Array.from(document.querySelectorAll('*')).filter(
          element => Array.from(element.attributes || []).some(
            attr => attr.value === wanted,
          ) && visible(element),
        );
        for (const anchor of tagged) {
          const input = anchor.matches(
            'input:not([disabled]), textarea:not([disabled]), [contenteditable="true"]',
          ) ? anchor : anchor.querySelector(
            'input:not([disabled]), textarea:not([disabled]), [contenteditable="true"]',
          );
          if (input && visible(input)) return input;
        }
        return null;
      ''',
        [id],
      );
      if (result is! WebElement) return false;
      editable = result;
      return true;
    });
    await driver.execute('arguments[0].focus();', [editable]);
    await editable.clear();
    await editable.sendKeys(value);
  }

  Future<void> clickTestId(String id) async {
    final element = await waitForTestId(id);
    final resolved = await driver.execute(
      '''
      const element = arguments[0];
      if (element.matches('[flt-tappable], button, a')) return element;
      return element.querySelector('[flt-tappable], button, a') || element;
    ''',
      [element],
    );
    final target = resolved is WebElement ? resolved : element;
    try {
      await target.click();
    } on WebDriverException {
      await driver.execute('arguments[0].click();', [target]);
    }
  }

  Future<void> clickText(String text) async {
    late WebElement element;
    await _waitUntil(() async {
      final found = await _elementByText(text);
      if (found == null) return false;
      element = found;
      return true;
    });
    try {
      await element.click();
    } on WebDriverException {
      await driver.execute('arguments[0].click();', [element]);
    }
  }

  Future<WebElement> waitForTestId(String id) async {
    late WebElement element;
    await _waitUntil(() async {
      final found = await _elementByTestId(id);
      if (found == null) return false;
      element = found;
      return true;
    });
    return element;
  }

  Future<void> waitForTestIdDisabled(String id) => _waitUntil(() async {
    final element = await _elementByTestId(id);
    if (element == null) return false;
    return await driver.execute(
          '''
      const e = arguments[0];
      return e.getAttribute('aria-disabled') === 'true' ||
        e.hasAttribute('disabled') || e.disabled === true;
    ''',
          [element],
        ) ==
        true;
  });

  Future<bool> hasTestId(String id) async => await _elementByTestId(id) != null;

  Future<List<String>> updatesReceiptIds() async {
    final result = await driver.execute(
      r'''
      const ids = new Set();
      for (const element of document.querySelectorAll('*')) {
        for (const attr of Array.from(element.attributes || [])) {
          if (attr.value.startsWith('updates-receipt-')) ids.add(attr.value);
        }
      }
      return Array.from(ids);
      ''',
      const [],
    );
    return (result as List).cast<String>();
  }

  Future<List<String>> seenUpdatesReceiptIds() async {
    final seen = <String>[];
    for (final id in await updatesReceiptIds()) {
      if (await isUpdatesReceiptSeen(id)) seen.add(id);
    }
    return seen;
  }

  Future<bool> isUpdatesReceiptSeen(String id) =>
      hasUpdatesReceiptReadState(id, seen: true);

  Future<bool> hasUpdatesReceiptReadState(String id, {required bool seen}) =>
      hasTestId(
        // Mirrors TestIds.updatesReceiptReadState without importing Flutter
        // into this standalone Dart WebDriver executable.
        'updates-read-state-${id.substring('updates-receipt-'.length)}-'
        '${seen ? 'seen' : 'unseen'}',
      );

  Future<bool> hasUpdatesUnreadCount(int count) async {
    final element = await _elementByTestId('updates-unread');
    if (element == null) return false;
    // The tab renders positive counts as text and omits the count at zero.
    // Read its semantics subtree so an unrelated badge cannot satisfy the wait.
    return await driver.execute(
          r'''
          const root = arguments[0];
          const expected = arguments[1];
          const nodes = [root, ...root.querySelectorAll('*')];
          const text = nodes.map(element =>
            element.getAttribute('aria-label') || element.innerText ||
            element.textContent || ''
          ).join(' ');
          if (!text.includes('Unread')) return false;
          const counts = (text.match(/\b\d+\b/g) || []).map(Number);
          return expected === 0
            ? counts.length === 0
            : counts.length > 0 && counts.every(count => count === expected);
          ''',
          [element, count],
        ) ==
        true;
  }

  Future<void> waitForTestIdText(String id, String text) =>
      _waitUntil(() => testIdTextContains(id, text));

  Future<bool> testIdTextContains(String id, String text) async {
    final element = await _elementByTestId(id);
    if (element == null) return false;
    return await driver.execute(
          '''
      const root = arguments[0];
      const wanted = arguments[1];
      const nodes = [root, ...root.querySelectorAll('*')];
      return nodes.some(element => {
        const value = element.getAttribute('aria-label') ||
          element.innerText || element.textContent || '';
        return value.includes(wanted);
      });
    ''',
          [element, text],
        ) ==
        true;
  }

  Future<WebElement?> _elementByTestId(String id) async {
    final result = await driver.execute(
      '''
      const wanted = arguments[0];
      const elements = Array.from(document.querySelectorAll('*'));
      for (const element of elements) {
        for (const attr of Array.from(element.attributes || [])) {
          if (attr.value === wanted) return element;
        }
      }
      return null;
    ''',
      [id],
    );
    return result is WebElement ? result : null;
  }

  Future<WebElement?> _elementByText(String text) async {
    final result = await driver.execute(
      '''
      const wanted = arguments[0];
      const visible = element => {
        const style = window.getComputedStyle(element);
        const rect = element.getBoundingClientRect();
        return style.visibility !== 'hidden' && style.display !== 'none' &&
          rect.width > 0 && rect.height > 0;
      };
      const actionable = element => element?.closest(
        '[flt-tappable], button, a, [role="button"], [role="tab"]',
      ) || element;
      const elements = Array.from(document.querySelectorAll('*')).filter(visible);
      const aria = elements.find(element =>
        (element.getAttribute('aria-label') || '').trim() === wanted);
      if (aria) return actionable(aria);
      const ariaContaining = elements.filter(element =>
        (element.getAttribute('aria-label') || '').includes(wanted));
      ariaContaining.sort((a, b) =>
        (a.getAttribute('aria-label') || '').length -
        (b.getAttribute('aria-label') || '').length);
      if (ariaContaining.length) return actionable(ariaContaining[0]);
      const exact = elements.filter(element =>
        (element.innerText || element.textContent || '').trim() === wanted);
      exact.sort((a, b) => a.childElementCount - b.childElementCount);
      return actionable(exact[0]) || null;
    ''',
      [text],
    );
    return result is WebElement ? result : null;
  }

  Future<bool> hasText(String text) async =>
      await driver.execute(
        '''
        const wanted = arguments[0];
        const body = (document.body.innerText || document.body.textContent || '');
        if (body.includes(wanted)) return true;
        return Array.from(document.querySelectorAll('[aria-label]')).some(
          element => (element.getAttribute('aria-label') || '').includes(wanted));
      ''',
        [text],
      ) ==
      true;

  Future<void> waitForText(
    String text, {
    Duration timeout = const Duration(seconds: 45),
  }) => _waitUntil(() => hasText(text), timeout: timeout);

  Future<void> waitForTextGone(String text) =>
      _waitUntil(() async => !await hasText(text));

  Future<void> dismissSnackBar(String message) async {
    late WebElement closeButton;
    await _waitUntil(() async {
      final result = await driver.execute(
        '''
        const snackBar = Array.from(document.querySelectorAll('[aria-label]')).find(
          element => element.getAttribute('aria-label') === arguments[0],
        );
        return snackBar?.querySelector('[role="button"][aria-owns]') || null;
        ''',
        [message],
      );
      if (result is! WebElement) return false;
      closeButton = result;
      return true;
    });
    await closeButton.click();
  }

  Future<Set<String>> collectUpdatesReceiptIds() async {
    final result = await driver.execute(
      '''
      const prefix = 'updates-receipt-';
      const ids = [];
      const elements = Array.from(document.querySelectorAll('*'));
      for (const element of elements) {
        for (const attr of Array.from(element.attributes || [])) {
          if (attr.value && attr.value.startsWith(prefix)) {
            ids.push(attr.value.slice(prefix.length));
          }
        }
      }
      return ids;
    ''',
      [],
    );
    return (result as List).map((value) => value as String).toSet();
  }

  Future<int> receiptIdCount(String receiptId) async {
    final testId = 'updates-receipt-$receiptId';
    final result = await driver.execute(
      '''
      const wanted = arguments[0];
      let count = 0;
      const elements = Array.from(document.querySelectorAll('*'));
      for (const element of elements) {
        for (const attr of Array.from(element.attributes || [])) {
          if (attr.value === wanted) count++;
        }
      }
      return count;
    ''',
      [testId],
    );
    return (result as num).toInt();
  }

  Future<int?> readQaHeadRefreshLatencyMs() async {
    final fromWindow = await driver.execute(
      'return window.__tenturaQaHeadRefreshLatencyMs ?? null;',
      [],
    );
    if (fromWindow is num) {
      return fromWindow.toInt();
    }
    await readBrowserLogs();
    final pattern = RegExp(
      r'attention_event=head_refresh_latency latency_ms=(\d+)',
    );
    for (final entry in _browserLogs.reversed) {
      final message = entry.message ?? '';
      final match = pattern.firstMatch(message);
      if (match != null) {
        return int.parse(match.group(1)!);
      }
    }
    return null;
  }

  Future<Map<String, dynamic>> postGraphQl(String query) async {
    final result = await driver.executeAsync(
      '''
      const done = arguments[arguments.length - 1];
      fetch('/api/v2/graphql', {
        method: 'POST',
        credentials: 'include',
        headers: {'Content-Type': 'application/json'},
        body: JSON.stringify({query: arguments[0]})
      }).then(async response => {
        const text = await response.text();
        try {
          return JSON.parse(text);
        } catch (_) {
          return {errors: [{message: text}], status: response.status};
        }
      }).then(body => done(body))
        .catch(error => done({errors: [{message: String(error)}]}));
    ''',
      [query],
    );
    if (result is! Map) {
      throw StateError('$name GraphQL failed: $result');
    }
    return result.cast<String, dynamic>();
  }

  Future<int> textCount(String text) async {
    final result = await driver.execute(
      '''
      const wanted = arguments[0];
      const elements = Array.from(document.querySelectorAll('*'));
      const valueOf = element =>
        element.getAttribute('aria-label') || element.innerText ||
          element.textContent || '';
      const containing = elements.filter(element =>
        valueOf(element).includes(wanted));
      return containing.filter(element =>
        !Array.from(element.querySelectorAll('*')).some(descendant =>
          valueOf(descendant).includes(wanted))).length;
    ''',
      [text],
    );
    return (result as num).toInt();
  }

  Future<void> sendChatMessage(String message) async {
    await setTestId('room.message.input', message);
    await clickTestId('room.message.send');
  }

  Future<void> setNetworkLatency(Duration latency) async {
    await _cdp('Network.enable', const {});
    await _cdp('Network.emulateNetworkConditions', {
      'offline': false,
      'latency': latency.inMilliseconds,
      'downloadThroughput': -1,
      'uploadThroughput': -1,
      'connectionType': 'wifi',
    });
  }

  Future<void> blockGraphql(bool blocked) async {
    await _cdp('Network.enable', const {});
    await _cdp('Network.setBlockedURLs', {
      'urls': blocked ? ['*api/v2/graphql*'] : <String>[],
    });
  }

  Future<dynamic> _cdp(String command, Map<String, dynamic> params) => driver
      .postRequest('goog/cdp/execute', {'cmd': command, 'params': params});

  Future<List<LogEntry>> readBrowserLogs() async {
    _browserLogs.addAll(await driver.logs.get(LogType.browser).toList());
    return List.unmodifiable(_browserLogs);
  }

  Future<void> captureFailure() async {
    try {
      File('${_artifactDir.path}/$name-failure.png').writeAsBytesSync(
        await driver.captureScreenshotAsList(),
      );
    } catch (_) {}
    try {
      File('${_artifactDir.path}/$name-page.html').writeAsStringSync(
        await driver.pageSource,
      );
    } catch (_) {}
  }

  Future<void> finish() async {
    try {
      await readBrowserLogs();
      _performanceLogs.addAll(
        await driver.logs.get(LogType.performance).toList(),
      );
      File('${_artifactDir.path}/$name-browser.log').writeAsStringSync(
        _browserLogs.join('\n'),
      );
      File('${_artifactDir.path}/$name-network.log').writeAsStringSync(
        _performanceLogs.join('\n'),
      );
    } finally {
      await driver.quit();
    }
  }
}

final class Fixture {
  const Fixture({
    required this.authorEmail,
    required this.authorUserId,
    required this.helperEmail,
    required this.helperUserId,
  });

  final String authorEmail;
  final String authorUserId;
  final String helperEmail;
  final String helperUserId;
}

final class SocketControlResult {
  const SocketControlResult({
    required this.suspended,
    required this.sessionsClosed,
  });

  final bool suspended;
  final int sessionsClosed;
}
