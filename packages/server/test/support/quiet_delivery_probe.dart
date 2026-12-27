import 'package:meta/meta.dart';
import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

import 'quiet_forwards_harness.dart';
import 'quiet_forwards_probe.dart';

/// A stored receipt and what was decided about push and email for it.
@immutable
final class StoredReceipt {
  const StoredReceipt._(this.id, this.event, this.actor, this.channelEligible);

  final String id;

  /// Name of the event, for example `relayReceived`.
  final String event;
  final String actor;
  final bool channelEligible;

  @override
  String toString() => '$event by $actor, channel eligible: $channelEligible';
}

/// One queued push/email job.
@immutable
final class ChannelJob {
  const ChannelJob._(this.receiptId, this.status, this.row);

  final String receiptId;
  final String status;

  /// The whole stored row, to compare it with itself later.
  final Object row;

  @override
  String toString() => '$row';
}

/// A stored forward edge, as far as its delivery is concerned.
typedef DeliveredEdge = ({String id, bool quiet, bool invitation});

/// Forwards through `beaconForward`, as the app does, and reads what was
/// stored for the recipient.
final class QuietDeliveries {
  QuietDeliveries(this.app);

  final QuietForwardsHarness app;

  static const postBody = 'A neighbourhood story';

  var _messages = 0;

  /// A new item that each of [holders] already got from its author, so that
  /// they may forward it. No receipt is stored for that.
  Future<String> item({
    int kind = kindRequest,
    String author = quietAuthor,
    List<String> holders = const [quietSender, quietSecondSender],
  }) async {
    final beacon = await app.publish(kind: kind, author: author);
    if (kind == kindPost) {
      final root = 'Rquietroot${'${_messages++}'.padLeft(5, '0')}';
      await app.db.execute('''
INSERT INTO public.beacon_room_message (id, beacon_id, author_id, body)
VALUES ('$root', '$beacon', '$author', '$postBody')
''');
      await app.db.execute(
        "UPDATE public.beacon SET post_root_message_id = '$root' "
        "WHERE id = '$beacon'",
      );
    }
    for (final holder in holders) {
      await app.forward(beacon: beacon, sender: author, viewer: holder);
    }
    return beacon;
  }

  /// [sender] forwards [beacon]; returns the answer they get.
  Future<Map<String, dynamic>> send(
    String beacon, {
    String sender = quietSender,
    List<String> to = const [quietViewer],
    String note = '',
  }) async =>
      (await app.app.data(
            sender,
            r'''
mutation($id: String!, $to: [String!], $note: String) {
  beaconForward(id: $id, recipientIds: $to, note: $note) {
    batchId deliveredRecipientIds availabilitySkippedRecipientIds
    alreadyForwardedRecipientIds blockedSkippedRecipientIds } }
''',
            {'id': beacon, 'to': to, 'note': note},
          ))['beaconForward']
          as Map<String, dynamic>;

  /// [send] that must deliver to everybody in [to]; returns the edge of the
  /// first of them.
  Future<DeliveredEdge> deliver(
    String beacon, {
    String sender = quietSender,
    List<String> to = const [quietViewer],
    String note = '',
  }) async {
    final answer = await send(beacon, sender: sender, to: to, note: note);
    expect(answer['deliveredRecipientIds'], unorderedEquals(to));
    return edge(beacon, sender: sender, to: to.first);
  }

  /// Delivers a new item of [kind] and tells whether it was stamped quiet.
  Future<bool> quietForNew({
    int kind = kindRequest,
    String sender = quietSender,
  }) async => (await deliver(
    await item(kind: kind, holders: [sender]),
    sender: sender,
  )).quiet;

  Future<bool> cancel(String edge, {required String sender}) async =>
      (await app.app.data(
            sender,
            r'mutation($id: String!) { beaconForwardCancel(id: $id) }',
            {'id': edge},
          ))['beaconForwardCancel']
          as bool;

  Future<String> quietManually([String sender = quietSender]) =>
      app.quiet.quietManually(quietViewer, sender);

  // --- readings ----------------------------------------------------------

  Future<DeliveredEdge> edge(
    String beacon, {
    String sender = quietSender,
    String to = quietViewer,
  }) async {
    final row = (await app.db.execute(
      Sql.named('''
SELECT e.id, e.${QuietSpelling.deliveryColumn},
  EXISTS (SELECT 1 FROM public.author_invite_edge i
          WHERE i.forward_edge_id = e.id)
FROM public.beacon_forward_edge e
WHERE e.beacon_id = @beacon AND e.sender_id = @sender
  AND e.recipient_id = @to AND e.cancelled_at IS NULL
'''),
      parameters: {'beacon': beacon, 'sender': sender, 'to': to},
    )).single;
    return (
      id: row[0]! as String,
      quiet: row[1]! as bool,
      invitation: row[2]! as bool,
    );
  }

  Future<bool> stamp(String edge) async =>
      (await app.db.execute(
            Sql.named(
              'SELECT ${QuietSpelling.deliveryColumn} '
              'FROM public.beacon_forward_edge WHERE id = @id',
            ),
            parameters: {'id': edge},
          )).single.single!
          as bool;

  /// The receipts [account] holds, oldest first.
  Future<List<StoredReceipt>> receipts(
    String account, {
    String? beacon,
  }) async => [
    for (final row in await app.db.execute(
      Sql.named('''
SELECT o.id, e.event_type, o.actor_user_id, r.channel_eligible
FROM public.notification_outbox o
JOIN public.attention_occurrence e ON e.id = o.occurrence_id
JOIN public.attention_occurrence_recipient r
  ON r.occurrence_id = e.id AND r.account_id = o.account_id
WHERE o.account_id = @account
  AND (@beacon::text IS NULL OR o.beacon_id = @beacon)
ORDER BY o.created_at, o.id
'''),
      parameters: {'account': account, 'beacon': beacon},
    ))
      StoredReceipt._(
        row[0]! as String,
        row[1]! as String,
        (row[2] as String?) ?? '',
        row[3]! as bool,
      ),
  ];

  /// The one receipt [account] holds for the forward of [beacon] by [actor].
  Future<StoredReceipt> forwardReceipt(
    String beacon, {
    String actor = quietSender,
    String account = quietViewer,
  }) async => (await receipts(account, beacon: beacon)).singleWhere(
    (r) => r.event == 'relayReceived' && r.actor == actor,
    orElse: () => fail('$account holds no single receipt of $actor'),
  );

  Future<List<ChannelJob>> jobs(String account) async => [
    for (final row in await app.db.execute(
      Sql.named(
        'SELECT receipt_id, status, to_jsonb(d) '
        'FROM public.attention_channel_delivery d '
        'WHERE account_id = @account ORDER BY created_at, id',
      ),
      parameters: {'account': account},
    ))
      ChannelJob._(row[0]! as String, row[1]! as String, row[2]!),
  ];

  /// Every stamp, receipt, channel decision and job of everybody: what a
  /// change of a setting must leave alone.
  Future<List<Object?>> deliveries() async => [
    for (final row in await app.db.execute(
      'SELECT id, ${QuietSpelling.deliveryColumn} '
      'FROM public.beacon_forward_edge ORDER BY id',
    ))
      '${row[0]} quiet: ${row[1]}',
    for (final table in [
      'notification_outbox',
      'attention_occurrence_recipient',
      'attention_channel_delivery',
    ])
      ...await app.rows(table),
  ];

  /// Which receipts and jobs the viewer and the helper have.
  Future<List<Object?>> sent() async => [
    for (final account in [quietViewer, quietHelper]) ...[
      [for (final receipt in await receipts(account)) receipt.id],
      [for (final job in await jobs(account)) job.receiptId],
    ],
  ];

  /// Status of [account]'s inbox item, and whether it ended before an answer.
  Future<(int, bool)> inbox(
    String beacon, {
    String account = quietViewer,
  }) async {
    final row = (await app.db.execute(
      Sql.named(
        'SELECT status, before_response_terminal_at IS NOT NULL '
        'FROM public.inbox_item WHERE user_id = @user AND beacon_id = @beacon',
      ),
      parameters: {'user': account, 'beacon': beacon},
    )).single;
    return ((row[0]! as num).toInt(), row[1]! as bool);
  }

  // --- expectations ------------------------------------------------------

  /// The forward of [beacon] by [sender] was stored for [account] and
  /// delivered quietly or as usual, and stamp, decision and job agree on it.
  Future<void> expectDelivery(
    String beacon, {
    required bool quiet,
    String sender = quietSender,
    String account = quietViewer,
  }) async {
    final name = '$sender to $account';
    final edge = await this.edge(beacon, sender: sender, to: account);
    final receipt = await forwardReceipt(
      beacon,
      actor: sender,
      account: account,
    );
    expect(edge.quiet, quiet, reason: '$name: the stamp');
    expect(edge.invitation, isFalse, reason: '$name: an ordinary forward');
    expect(receipt.channelEligible, !quiet, reason: '$name: the decision');
    expect(
      (await jobs(account)).where((job) => job.receiptId == receipt.id),
      quiet ? isEmpty : hasLength(1),
      reason: '$name: the job',
    );
  }
}
