import 'dart:convert';

import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/use_case/contact_resolution_sweep_case.dart';
import 'package:tentura_server/domain/use_case/task_worker_case.dart';

import 'contact_resolution_fixture.dart';
import 'disposable_pg_target.dart';
import 'forward_contact_probe.dart';
import 'forward_removal_harness.dart';
import 'pg_notification_recorder.dart';
import 'quiet_forwards_probe.dart';

/// The people every suite starts from, with ids a socket accepts.
const quietAuthor = 'Ua00000000001';
const quietViewer = 'Uf00000000001';
const quietSender = 'Ud00000000001';
const quietSecondSender = 'Ud00000000002';
const quietHelper = 'Uc00000000001';
const quietStranger = 'Ue00000000001';

/// Forwards the items that make the viewer pass somebody else's over.
const quietDecoySender = 'Ub00000000001';

const _people = [
  quietAuthor,
  quietViewer,
  quietSender,
  quietSecondSender,
  quietHelper,
  quietStranger,
  quietDecoySender,
];

/// One forwarded item and the edge that brought it.
typedef Forwarded = ({String beacon, String edge, int kind});

/// Steps of [QuietForwardsHarness.play] that are no recorded outcome.
const stepWatching = -1;
const stepUnresolved = -2;
const stepCancelled = -3;

/// The production GraphQL endpoint, use cases and background jobs over a
/// disposable Postgres.
///
/// Time passes by moving everything stored into the past ([pass]), so every
/// decision keeps the time the server itself gave it and no test depends on
/// where the rule keeps its evidence.
final class QuietForwardsHarness {
  QuietForwardsHarness._(this.app, this.target);

  final ForwardRemovalHarness app;
  final DisposablePgTarget target;
  final quiet = const QuietForwards();

  Connection get db => app.writer;

  var _items = 0;

  static Future<QuietForwardsHarness> start(
    DisposablePgTarget target, {
    DisposablePgWriterSession? session,
    int? connections,
  }) async {
    final app = await ForwardRemovalHarness.start(
      target,
      session: session,
      connections: connections,
    );
    // Who may see whom needs the MeritRank service and is not under test.
    final arguments =
        (await app.writer.execute(
              'SELECT pg_get_function_arguments(oid) FROM pg_proc '
              "WHERE proname = 'person_are_mutually_visible'",
            )).single.single!
            as String;
    await app.writer.execute(
      'CREATE OR REPLACE FUNCTION '
      'public.person_are_mutually_visible($arguments) RETURNS boolean '
      r'LANGUAGE sql STABLE AS $$ SELECT a_id <> b_id $$',
    );
    return QuietForwardsHarness._(app, target);
  }

  Future<void> stop() => app.stop();

  Future<void> reset() async {
    await repairQuietForwards(db);
    await clearQuietForwards(db);
    await db.execute('''
TRUNCATE TABLE public.notification_outbox, public.attention_occurrence,
  public.attention_clear_operation, public.attention_request_state,
  public.trust_evidence, public.user_trust_edge, public.trust_publish_queue,
  public.inbox_item, public.beacon, public."user" CASCADE
''');
    for (final id in _people) {
      await db.execute(
        Sql.named(
          'INSERT INTO public."user" (id, display_name, public_key) '
          'VALUES (@id, @id, @key)',
        ),
        parameters: {'id': id, 'key': 'key-$id'},
      );
    }
  }

  // --- items -------------------------------------------------------------

  /// A new open item by [author], not forwarded to anybody.
  Future<String> publish({
    int kind = kindRequest,
    String author = quietAuthor,
    String? parent,
  }) async {
    final id = 'Bquiet${'${_items++}'.padLeft(7, '0')}';
    await db.execute(
      Sql.named('''
INSERT INTO public.beacon (id, user_id, title, description, status, kind,
  forward_policy, is_discoverable, published_at, expires_at, parent_beacon_id)
VALUES (@id, @author, @title, '', 0, @kind::smallint, 1, false, now(),
  CASE WHEN @kind::smallint = 1 THEN now() + interval '7 days' END, @parent)
'''),
      parameters: {
        'id': id,
        'author': author,
        'title': kind == kindPost ? '' : 'Moving day',
        'kind': kind,
        'parent': parent,
      },
    );
    return id;
  }

  /// Forwards [beacon], or a new item, to the viewer. [edge] fixes its id.
  ///
  /// [at] is when it was delivered and [deadline] when the wait for an answer
  /// ends; without them the server decides.
  Future<Forwarded> forward({
    String? beacon,
    int kind = kindRequest,
    String sender = quietSender,
    String viewer = quietViewer,
    String? edge,
    DateTime? at,
    DateTime? deadline,
    bool? quietly,
  }) async {
    final item = beacon ?? await publish(kind: kind);
    final id = edge ?? 'Fquiet${'${_items++}'.padLeft(7, '0')}';
    // Quiet delivery is written by nobody yet, so the fixture stamps it.
    if (quietly != null) await expectDeliveryStamp(db);
    await db.execute(
      Sql.named('''
INSERT INTO public.beacon_forward_edge (id, beacon_id, sender_id, recipient_id,
  created_at${quietly == null ? '' : ', ${QuietSpelling.deliveryColumn}'})
VALUES (@id, @beacon, @sender, @viewer,
  coalesce(@at::timestamptz, now())${quietly == null ? '' : ', $quietly'})
'''),
      parameters: {
        'id': id,
        'beacon': item,
        'sender': sender,
        'viewer': viewer,
        'at': at?.toUtc().toIso8601String(),
      },
    );
    if (deadline != null) await setDeadline(id, deadline);
    return (beacon: item, edge: id, kind: kind);
  }

  Future<void> setDeadline(String edge, DateTime deadline) => db.execute(
    Sql.named(
      'UPDATE public.beacon_forward_edge '
      'SET contact_deadline_at = @at::timestamptz WHERE id = @id',
    ),
    parameters: {'id': edge, 'at': deadline.toUtc().toIso8601String()},
  );

  /// A forward whose deadline has passed at [deadline] and that the sweep must
  /// record as [outcome] (6, 7 or 8). It is not swept yet.
  Future<Forwarded> overdue(
    int outcome, {
    required DateTime at,
    required DateTime deadline,
    int kind = kindRequest,
    String sender = quietSender,
    String? beacon,
    String? edge,
    bool? quietly,
  }) async {
    final item = await forward(
      beacon: beacon,
      kind: kind,
      sender: sender,
      edge: edge,
      at: at,
      deadline: deadline,
      quietly: quietly,
    );
    final opened = deadline.subtract(const Duration(milliseconds: 1));
    switch (outcome) {
      case outcomeOpenedSilent:
        await _opened(item.beacon, opened);
      case outcomePassedOver:
        final other = await forward(sender: quietDecoySender, at: at);
        await setDeadline(
          other.edge,
          DateTime.now().add(const Duration(days: 365)),
        );
        await _opened(other.beacon, opened);
    }
    return item;
  }

  Future<void> _opened(String beacon, DateTime at) =>
      seedOpening(db, userId: quietViewer, beaconId: beacon, at: at);

  // --- what the viewer and the others do, through production -------------

  Future<String> remove(Forwarded item, {String as = quietViewer}) async {
    final answer = await app.remove(as: as, beacon: item.beacon);
    expect(answer.applied, isTrue, reason: '$answer');
    return answer.decisionId;
  }

  Future<String> notForMe(Forwarded item, {String as = quietViewer}) async {
    final answer = await app.notForMe(as: as, beacon: item.beacon);
    expect(answer.applied, isTrue, reason: '$answer');
    return answer.decisionId;
  }

  Future<void> upgrade(String decision) async {
    final answer = await app.upgrade(decision, as: quietViewer);
    expect(answer.applied, isTrue, reason: '$answer');
  }

  Future<void> undo(String decision) async {
    final answer = await app.undo(decision, as: quietViewer);
    expect(answer.applied, isTrue, reason: '$answer');
  }

  Future<void> cantHelp(Forwarded item) async {
    final answer = await app.data(
      quietViewer,
      r'mutation($id: String!) { beaconCantHelp(id: $id, message: "Away") }',
      {'id': item.beacon},
    );
    expect(answer['beaconCantHelp'], isTrue);
  }

  Future<void> offerHelp(Forwarded item) => app.data(
    quietViewer,
    r'mutation($id: String!) { beaconOfferHelp(id: $id, message: "I can") }',
    {'id': item.beacon},
  );

  Future<void> forwardOn(Forwarded item) => app.data(
    quietViewer,
    r'mutation($id: String!, $to: [String!]) '
    r'{ beaconForward(id: $id, recipientIds: $to) { __typename } }',
    {
      'id': item.beacon,
      'to': [quietHelper],
    },
  );

  Future<void> writeInPost(Forwarded item, {String as = quietViewer}) =>
      app.data(
        as,
        r'mutation($b: String!) '
        r'{ RoomMessageCreate(beaconId: $b, body: "Hello") { id } }',
        {'b': item.beacon},
      );

  Future<void> reactInPost(Forwarded item) async {
    final message = 'Rquiet${'${_items++}'.padLeft(7, '0')}';
    await db.execute('''
INSERT INTO public.beacon_room_message (id, beacon_id, author_id, body)
VALUES ('$message', '${item.beacon}', '$quietAuthor', 'Welcome')
''');
    await app.data(
      quietViewer,
      r'mutation($b: String!, $m: String!) '
      r'{ RoomMessageReactionToggle(beaconId: $b, messageId: $m, emoji: "👍") }',
      {'b': item.beacon, 'm': message},
    );
  }

  /// What the app sends when the viewer opens an item and reads it.
  Future<void> open(Forwarded item) async {
    for (final mutation in [
      r'beaconForwardMarkRead(id: $b)',
      r'attentionMarkSeenForBeacon(beaconId: $b)',
    ]) {
      await app.data(quietViewer, 'mutation(\$b: String!) { $mutation }', {
        'b': item.beacon,
      });
    }
    // Which of these records the first opening depends on the room the viewer
    // is in; the fact itself is what the sweep reads.
    await db.execute(
      Sql.named(
        'INSERT INTO public.beacon_field_seen (user_id, beacon_id) '
        'VALUES (@user, @beacon) ON CONFLICT DO NOTHING',
      ),
      parameters: {'user': quietViewer, 'beacon': item.beacon},
    );
  }

  Future<void> cancel(Forwarded item, {String as = quietSender}) async {
    final answer = await app.data(
      as,
      r'mutation($id: String!) { beaconForwardCancel(id: $id) }',
      {'id': item.edge},
    );
    expect(answer['beaconForwardCancel'], isTrue);
  }

  /// A Request [quietAuthor] may invite the viewer to. A warm candidate has
  /// answered in the Post it came from, a cold one has not. It is already
  /// forwarded to them by its author when [forwarded].
  Future<Forwarded> invitable({bool warm = true, bool forwarded = true}) async {
    final post = await forward(kind: kindPost, sender: quietDecoySender);
    if (warm) await writeInPost(post);
    final request = await publish(parent: post.beacon);
    return forwarded
        ? forward(beacon: request, sender: quietAuthor)
        : (beacon: request, edge: '', kind: kindRequest);
  }

  /// The author invites the viewer to [item]; returns the invitation's id.
  Future<String> invite(Forwarded item) async {
    final answer =
        (await app.data(
              quietAuthor,
              r'mutation($b: String!, $u: String!) { '
              r'beaconAuthorInviteCreate(beaconId: $b, userId: $u) '
              '{ outcome inviteId } }',
              {'b': item.beacon, 'u': quietViewer},
            ))['beaconAuthorInviteCreate']
            as Map;
    expect(answer['outcome'], 'invited');
    return answer['inviteId']! as String;
  }

  /// `Accept`, `Decline`, `RevertDecline` by the viewer or `Withdraw` by the
  /// author.
  Future<void> answerInvite(String action, String inviteId) => app.data(
    action == 'Withdraw' ? quietAuthor : quietViewer,
    'mutation(\$i: String!) { beaconAuthorInvite$action(inviteId: \$i) '
    '{ __typename } }',
    {'i': inviteId},
  );

  Future<void> quietAutomatically({
    required bool enabled,
    String as = quietViewer,
  }) async {
    final answer = await app.data(
      as,
      r'mutation($on: Boolean!) { setNoisyWallEnabled(enabled: $on) }',
      {'on': enabled},
    );
    expect(answer['setNoisyWallEnabled'], enabled);
  }

  // --- time and background work ------------------------------------------

  /// Lets [time] pass: every stored time moves that far into the past. No
  /// trigger runs, so nothing is re-evaluated by it. With [itemsStayNew] the
  /// items themselves do not age, which would remind their author of them.
  Future<void> pass(
    Duration time, {
    bool itemsStayNew = false,
  }) => db.runTx((tx) async {
    await tx.execute('SET LOCAL session_replication_role = replica');
    await tx.execute('''
DO \$\$
DECLARE
  _table record;
BEGIN
  FOR _table IN
    SELECT c.table_name AS name, string_agg(format('%1\$I = %1\$I - %2\$s',
      c.column_name, CASE WHEN c.data_type = 'date'
        THEN '${time.inDays}'
        ELSE 'make_interval(secs => ${time.inMicroseconds} / 1e6)' END), ', '
      ) AS shifts
    FROM information_schema.columns c
    JOIN information_schema.tables t USING (table_schema, table_name)
    WHERE c.table_schema = 'public' AND t.table_type = 'BASE TABLE'
      AND c.is_generated = 'NEVER'
      ${itemsStayNew ? "AND c.table_name <> 'beacon'" : ''}
      AND c.data_type IN ('timestamp with time zone',
        'timestamp without time zone', 'date')
    GROUP BY c.table_name
  LOOP
    EXECUTE format('UPDATE public.%I SET %s', _table.name, _table.shifts);
  END LOOP;
END
\$\$
''');
  });

  Future<void> passDays(int days) => pass(Duration(days: days));

  Future<void> sweep() => getIt<ContactResolutionSweepCase>().runDue();

  /// One round of the server's background worker, with every job due.
  Future<void> runScheduledWork() async {
    final worker = await getIt.getAsync<TaskWorkerCase>();
    await worker.tick().timeout(const Duration(seconds: 25));
    // The next round is by a worker that has run nothing yet.
    await getIt.resetLazySingleton<TaskWorkerCase>();
  }

  // --- readings ----------------------------------------------------------

  Future<QuietReading> state([String viewer = quietViewer]) =>
      quiet.state(viewer);

  Future<int?> outcome(Forwarded item) async =>
      (await readContact(db, item.edge)).outcome;

  /// Whole rows of [table], in a stable order.
  Future<List<Object?>> rows(String table) async => [
    for (final row in await db.execute(
      'SELECT to_jsonb(t) FROM public.$table t ORDER BY to_jsonb(t)::text',
    ))
      row.single,
  ];

  Future<QuietHints> listen() => QuietHints._start(this);

  // --- sequences ---------------------------------------------------------

  /// Brings one contact to [step] and lets a day pass. A positive step is the
  /// outcome production records for it. The contact arrived seven hours ago.
  Future<Forwarded> play(
    int step, {
    int kind = kindRequest,
    String sender = quietSender,
    bool? quietly,
  }) async {
    final now = DateTime.now();
    final at = now.subtract(const Duration(hours: 7));
    final deadline = now.subtract(const Duration(hours: 1));
    final Forwarded item;
    if (step >= outcomeOpenedSilent) {
      item = await overdue(
        step,
        at: at,
        deadline: deadline,
        kind: kind,
        sender: sender,
        quietly: quietly,
      );
      await sweep();
    } else {
      item = await forward(
        kind: kind,
        sender: sender,
        at: at,
        quietly: quietly,
      );
      switch (step) {
        case outcomeEngaged when kind == kindPost:
          await writeInPost(item);
        case outcomeEngaged:
          await offerHelp(item);
        case outcomeCantHelp:
          await cantHelp(item);
        case outcomeIgnored:
          // Only an older server wrote it.
          await seedContactOutcome(db, item.edge, outcomeIgnored);
        case outcomeRemoved:
          await remove(item);
        case outcomeNotForMe:
          await notForMe(item);
        case stepWatching:
          await setDeadline(item.edge, deadline);
          await db.execute(
            'UPDATE public.inbox_item SET status = 1 '
            "WHERE user_id = '$quietViewer' AND beacon_id = '${item.beacon}'",
          );
          await sweep();
        case stepUnresolved:
          break;
        case stepCancelled:
          await cancel(item, as: sender);
      }
    }
    expect(
      await outcome(item),
      step > 0 ? step : isNull,
      reason: 'the contact must end as the sequence says',
    );
    await passDays(1);
    return item;
  }

  Future<List<Forwarded>> playAll(
    List<int> steps, {
    int kind = kindRequest,
    String sender = quietSender,
  }) async => [
    for (final step in steps) await play(step, kind: kind, sender: sender),
  ];
}

var _more = 0;

/// [sender] forwards a new item of their own to [viewer], who removes it: one
/// more miss, for suites that keep their own people and items.
Future<void> removeOneMore(
  ForwardRemovalHarness app, {
  required String sender,
  required String viewer,
  int kind = kindRequest,
}) async {
  final number = '${_more++}'.padLeft(6, '0');
  final beacon = 'Bquietmore$number';
  await app.writer.execute(
    Sql.named('''
INSERT INTO public.beacon (id, user_id, title, description, status, kind,
  forward_policy, is_discoverable, published_at, expires_at)
VALUES (@id, @author, @title, '', 0, @kind::smallint, 1, false, now(),
  CASE WHEN @kind::smallint = 1 THEN now() + interval '7 days' END)
'''),
    parameters: {
      'id': beacon,
      'author': sender,
      'title': kind == kindPost ? '' : 'Another day',
      'kind': kind,
    },
  );
  await app.forward(
    'Fquietmore$number',
    sender: sender,
    recipient: viewer,
    beacon: beacon,
  );
  final answer = await app.remove(as: viewer, beacon: beacon);
  expect(answer.applied, isTrue, reason: '$answer');
}

/// Takes [viewer] through everything they can be with [sender]: asked about
/// them, quiet by agreement, shown as usual again, having refused, and quiet by
/// hand. [around] must run `reach`, which brings the named state about, and
/// may compare what others see before and after it.
Future<void> throughEveryQuietState(
  ForwardRemovalHarness app, {
  required String viewer,
  required String sender,
  required Future<void> Function(String state, Future<void> Function() reach)
  around,
}) async {
  const quiet = QuietForwards();
  Future<PendingOffer> asked() async {
    for (var i = 0; i < 3; i++) {
      await removeOneMore(app, sender: sender, viewer: viewer);
    }
    final offer = (await quiet.state(viewer)).offers.single;
    expect(offer.sender, sender);
    return offer;
  }

  var offer = await asked();
  await around('asked', () async {});
  await around('quiet by agreement', () => quiet.accept(viewer, offer.id));
  expect((await quiet.state(viewer)).quiets, isNotEmpty);
  await around('shown as usual', () => quiet.showAsUsual(viewer, sender));
  expect((await quiet.state(viewer)).quiets, isEmpty);
  offer = await asked();
  await around('refused', () => quiet.decline(viewer, offer.id));
  expect((await quiet.state(viewer)).offers, isEmpty);
  await around('quiet by hand', () => quiet.quietManually(viewer, sender));
  expect((await quiet.state(viewer)).quiets, isNotEmpty);
}

Future<void> expectDeliveryStamp(Session db) async => expect(
  await db.execute(
    Sql.named(
      'SELECT 1 FROM information_schema.columns '
      "WHERE table_schema = 'public' AND table_name = 'beacon_forward_edge' "
      'AND column_name = @name',
    ),
    parameters: {'name': QuietSpelling.deliveryColumn},
  ),
  isNotEmpty,
  reason: 'a forward does not record yet whether it was delivered quietly',
);

/// The realtime hints the server sends to everybody's sessions.
final class QuietHints {
  QuietHints._(this._db, this._listener, this._recorder);

  static Future<QuietHints> _start(QuietForwardsHarness harness) async {
    final env = harness.target.databaseEnv;
    final listener = await Connection.open(
      env.pgEndpoint,
      settings: env.pgEndpointSettings,
    );
    await listener.execute('LISTEN entity_changes');
    return QuietHints._(
      harness.db,
      listener,
      PgNotificationRecorder(listener.channels['entity_changes']),
    );
  }

  final Connection _db;
  final Connection _listener;
  final PgNotificationRecorder _recorder;

  Future<void> _barrier(String token) => _db.execute(
    Sql.named("SELECT pg_notify('entity_changes', @payload)"),
    parameters: {
      'payload': jsonEncode({'entity': 'barrier', 'id': token}),
    },
  );

  /// The hints sent while [action] ran.
  Future<List<Map<String, dynamic>>> during(
    Future<void> Function() action,
  ) async {
    await _recorder.drain(sendBarrier: _barrier);
    await action();
    await _recorder.flush(sendBarrier: _barrier);
    return [..._recorder.messages];
  }

  Future<void> stop() async {
    await _recorder.cancel();
    await _listener.close();
  }
}

/// The accounts a hint is addressed to.
List<String> hintedAccounts(Map<String, dynamic> hint) => [
  for (final id in (hint['user_ids'] as List?) ?? const []) id as String,
];
