import 'package:meta/meta.dart';
import 'package:test/test.dart';

import '../../../client/test/support/activity_quiet_forwards_contract.dart';
import 'forward_removal_harness.dart';
import 'quiet_delivery_probe.dart';
import 'quiet_forwards_harness.dart';
import 'quiet_forwards_probe.dart';

/// One item of the viewer's Quiet list.
@immutable
final class QuietItem {
  QuietItem._(Map<Object?, Object?> row)
    : beacon = row[QuietPageWire.beaconId]! as String,
      kind = row[QuietPageWire.kind]! as int,
      at = DateTime.parse(row[QuietPageWire.listPositionAt]! as String),
      senders = [
        for (final sender in row[QuietPageWire.senders]! as List)
          (sender as Map)[QuietPageWire.senderId]! as String,
      ]..sort(),
      total = row[QuietPageWire.totalDistinctSenders]! as int;

  final String beacon;
  final int kind;

  /// Its place in the list: when it first reached the viewer.
  final DateTime at;

  /// Sorted; the order of the people of one item is free.
  final List<String> senders;
  final int total;

  @override
  bool operator ==(Object other) =>
      other is QuietItem && '$other' == toString();

  @override
  int get hashCode => toString().hashCode;

  @override
  String toString() => '$beacon (kind $kind) at $at from $senders of $total';
}

/// One page of the viewer's Quiet list.
final class QuietPage {
  QuietPage._(Map<Object?, Object?> page)
    : items = [
        for (final row in page[QuietPageWire.items]! as List)
          QuietItem._(row as Map<Object?, Object?>),
      ],
      total = page[QuietPageWire.totalCount]! as int,
      next = page[QuietPageWire.nextCursor] as String?;

  final List<QuietItem> items;
  final int total;
  final String? next;

  List<String> get beacons => [for (final item in items) item.beacon];

  @override
  String toString() => '$total: $items, next $next';
}

/// Everything about one viewer that counts or lights up because of a forward.
typedef Counters = Map<String, Object?>;

/// Reads where forwards stand, each time as a freshly started app does.
final class QuietPlacement {
  QuietPlacement(this.app) : forwards = QuietDeliveries(app);

  final QuietForwardsHarness app;
  final QuietDeliveries forwards;

  Set<String>? _arguments;

  /// The arguments the Quiet read takes, as clients see the schema.
  Future<Set<String>> arguments() async {
    if (_arguments case final known?) return known;
    final body = await app.app.data(quietViewer, '''
{ __schema { queryType { fields { name args { name } } } } }
''');
    final field =
        (((body['__schema'] as Map)['queryType'] as Map)['fields'] as List)
            .cast<Map<Object?, Object?>>()
            .where((field) => field['name'] == QuietPageWire.operation)
            .firstOrNull;
    // A refusal must come from the operation, never from its absence.
    expect(
      field,
      isNotNull,
      reason: 'the server has no ${QuietPageWire.operation} query yet',
    );
    return _arguments = {
      for (final argument in (field!['args'] as List?) ?? const [])
        (argument as Map)['name']! as String,
    };
  }

  /// The answer of the Quiet read, whatever it is; a null [viewer] is not
  /// signed in.
  Future<Map<String, dynamic>> answer(
    String? viewer, {
    String? cursor,
    int? limit,
  }) async {
    await arguments();
    final given = [
      if (cursor != null) '${QuietPageWire.cursor}: "$cursor"',
      if (limit != null) '${QuietPageWire.limit}: $limit',
    ].join(', ');
    return app.app.post(
      viewer,
      '{ ${QuietPageWire.operation}${given.isEmpty ? '' : '($given)'} '
      '{ ${QuietPageWire.selection} } }',
    );
  }

  Future<QuietPage> page({
    String viewer = quietViewer,
    String? cursor,
    int? limit,
  }) async {
    final body = await answer(viewer, cursor: cursor, limit: limit);
    expect(body['errors'], isNull, reason: '$body');
    return QuietPage._(
      (body['data'] as Map)[QuietPageWire.operation]! as Map<Object?, Object?>,
    );
  }

  /// The viewer keeps [sender] quiet from now on, if they do not already.
  Future<void> keepQuiet([String sender = quietSender]) async {
    final quieted = (await app.state()).quieted;
    if (quieted.any((quiet) => quiet.$1 == sender)) return;
    await forwards.quietManually(sender);
  }

  Future<ActivityReading> activity([String viewer = quietViewer]) =>
      app.app.activity(as: viewer);

  /// Normal Activity rows of [beacon]: pinned cards, answered forwards and
  /// rows with events, each under the name of what it is.
  Future<List<String>> normalRows(
    String beacon, {
    String viewer = quietViewer,
  }) async {
    final data = (await activity(viewer)).data;
    return [
      for (final pin in (data['activityOffers'] as Map)['items'] as List)
        if ((pin as Map)['beaconId'] == beacon) 'pinned',
      for (final row
          in ((data['attentionFeed'] as Map)['page'] as Map)['items'] as List)
        if ((row as Map)['beaconId'] == beacon)
          row[row['itemKind'] == 'forward' ? 'forwardOutcome' : 'itemKind']
              as String,
    ];
  }

  /// The row an unanswered forward of [kind] has in normal Activity.
  static String normalRowOf(int kind) =>
      kind == kindPost ? 'requestActivity' : 'pinned';

  /// [beacon] is one Quiet item attributed to exactly [from], and has no row
  /// in normal Activity but [normally].
  Future<void> expectQuiet(
    String beacon, {
    List<String> from = const [quietSender],
    int? kind,
    List<String> normally = const [],
    String viewer = quietViewer,
    String? reason,
  }) async {
    final page = await this.page(viewer: viewer, limit: 100);
    final rows = [
      for (final item in page.items)
        if (item.beacon == beacon) item,
    ];
    expect(rows, hasLength(1), reason: '${reason ?? ''} one Quiet item: $page');
    expect(rows.single.senders, [...from]..sort(), reason: reason);
    expect(rows.single.total, from.length, reason: reason);
    if (kind != null) expect(rows.single.kind, kind, reason: reason);
    expect(page.total, page.items.length, reason: reason);
    expect(
      await normalRows(beacon, viewer: viewer),
      normally,
      reason: '${reason ?? ''} rows in normal Activity',
    );
  }

  Future<void> expectNotQuiet(
    String beacon, {
    String viewer = quietViewer,
    String? reason,
  }) async {
    final page = await this.page(viewer: viewer, limit: 100);
    expect(page.beacons, isNot(contains(beacon)), reason: reason);
    expect(page.total, page.items.length, reason: reason);
  }

  /// [beacon] of [kind] is one unanswered item in normal Activity and not in
  /// Quiet.
  Future<void> expectNormal(
    String beacon, {
    required int kind,
    String viewer = quietViewer,
    String? reason,
  }) async {
    await expectNotQuiet(beacon, viewer: viewer, reason: reason);
    expect(await normalRows(beacon, viewer: viewer), [
      normalRowOf(kind),
    ], reason: reason);
  }

  /// [beacon]'s forward is in neither list; [normally] are the rows left.
  Future<void> expectGone(
    String beacon, {
    List<String> normally = const [],
    String? reason,
  }) async {
    await expectNotQuiet(beacon, reason: reason);
    expect(await normalRows(beacon), normally, reason: reason);
  }

  /// Every count, dot and marker of [viewer]; [beacons] are looked up by id.
  Future<Counters> counters(
    List<String> beacons, {
    String viewer = quietViewer,
  }) async {
    final data = await app.app.data(
      viewer,
      r'''
query($ids: [String!]!) {
  attentionSurfaceSummary { unreadTotal needsYouTotal myDeskDot myDeskCount
    forYouDot forYouSweepEligible forYouReceiptSweepEligible }
  history: attentionFeed(view: "unread", limit: 100) {
    summary { unreadTotal needsYouTotal } page { items { id } } }
  activity: attentionFeed(view: "all", surface: "activity", limit: 100) {
    summary { unreadTotal needsYouTotal } }
  activityOffers(limit: 100) { totalCount }
  attentionMarkers(beaconIds: $ids) { unreadBeaconIds }
  myWorkAttention(beaconIds: $ids) { beaconId unseenCount }
}
''',
      {'ids': beacons},
    );
    final events = <String, Object?>{};
    for (final id in beacons) {
      events['events of $id'] = (await app.app.data(
        viewer,
        r'query($b: String!) { activityAttention(beaconId: $b) '
        '{ eventTotal unseenCount } }',
        {'b': id},
      ))['activityAttention'];
    }
    return {
      ...data['attentionSurfaceSummary'] as Map<String, dynamic>,
      'history unread total':
          ((data['history'] as Map)['summary'] as Map)['unreadTotal'],
      'history unread rows':
          (((data['history'] as Map)['page'] as Map)['items'] as List).length,
      'activity unread total':
          ((data['activity'] as Map)['summary'] as Map)['unreadTotal'],
      'pinned total': (data['activityOffers'] as Map)['totalCount'],
      'markers': (data['attentionMarkers'] as Map)['unreadBeaconIds'],
      'my work': data['myWorkAttention'],
      ...events,
    };
  }

  /// Ids of [viewer]'s receipts in the History view "all".
  Future<List<Object?>> history([String viewer = quietViewer]) async => [
    for (final row
        in (((await app.app.data(
                      viewer,
                      '{ attentionFeed(view: "all", limit: 100) '
                      '{ page { items { id } } } }',
                    ))['attentionFeed']
                    as Map)['page']
                as Map)['items']
            as List)
      (row as Map)['id'],
  ];

  // --- independent events ------------------------------------------------

  var _operations = 0;

  /// Something other than a forward happens to [beacon]: its author changes
  /// the Request's status, or somebody answers the viewer in the Post. Returns
  /// the one receipt the viewer got for it.
  Future<String> event(String beacon, {required int kind}) async {
    final before = {
      for (final r in await forwards.receipts(quietViewer, beacon: beacon))
        r.id,
    };
    if (kind == kindRequest) {
      await app.app.data(
        quietAuthor,
        r'mutation($id: String!) { setBeaconStatus(id: $id, status: 8) '
        '{ __typename } }',
        {'id': beacon},
      );
    } else {
      await reply(beacon);
    }
    return (await forwards.receipts(
      quietViewer,
      beacon: beacon,
    )).where((r) => !before.contains(r.id)).single.id;
  }

  Future<void> reply(String post) async {
    final mine = await say(post, as: quietViewer, 'Hello');
    await say(post, as: quietAuthor, 'Hi back', to: mine);
  }

  Future<String> say(
    String post,
    String text, {
    required String as,
    String? to,
  }) async =>
      ((await app.app.data(
                as,
                r'''
mutation($b: String!, $t: String!, $m: String) {
  RoomMessageCreate(beaconId: $b, body: $t, replyToMessageId: $m) { id } }
''',
                {'b': post, 't': text, 'm': to},
              ))['RoomMessageCreate']
              as Map)['id']!
          as String;

  /// The viewer dismisses [receipt] with its own ×.
  Future<void> clear(String receipt) async {
    final token =
        ((await app.app.data(
                  quietViewer,
                  r'''
query($r: String!) {
  attentionClearSnapshot(kind: "explicit", receiptId: $r) { snapshotToken } }
''',
                  {'r': receipt},
                ))['attentionClearSnapshot']
                as Map)['snapshotToken']!
            as String;
    final answer =
        (await app.app.data(
              quietViewer,
              r'''
mutation($t: String!, $o: String!) {
  attentionClear(snapshotToken: $t, operationId: $o) { appliedReceiptIds } }
''',
              {'t': token, 'o': 'OPquietclear${_operations++}'},
            ))['attentionClear']
            as Map;
    expect(answer['appliedReceiptIds'], [receipt]);
  }
}
