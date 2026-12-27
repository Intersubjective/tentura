import 'dart:convert';

import 'package:injectable/injectable.dart' show Environment;
import 'package:postgres/postgres.dart';
import 'package:shelf_plus/shelf_plus.dart';
import 'package:test/test.dart';

import 'package:tentura_server/api/controllers/graphql_controller.dart';
import 'package:tentura_server/api/http/request_context_io_adapter.dart';
import 'package:tentura_server/api/middleware/auth_middleware.dart';
import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/entity/jwt_entity.dart';
import 'package:tentura_server/domain/use_case/auth_case.dart';
import 'package:tentura_server/domain/use_case/session_case.dart';
import 'package:tentura_server/env.dart';

import 'disposable_pg_target.dart';
import 'forward_contact_probe.dart';
import '../../../client/test/support/forward_removal_contract.dart';
import 'quiet_forwards_probe.dart';
import 'session_database_di_harness.dart';

/// An identity shaped like [id] that names no removal.
String unknownDecision(String id) =>
    id.substring(0, id.length - 1) + (id.endsWith('0') ? '1' : '0');

/// What one removal operation answered.
final class RemovalAnswer {
  RemovalAnswer(this.body, String operation)
    : _row = (body['data'] as Map?)?[operation] as Map?;

  final Map<String, dynamic> body;
  final Map<Object?, Object?>? _row;

  /// The operation was carried out, now or by an earlier identical call.
  bool get applied =>
      body['errors'] == null && _row?[RemovalWire.applied] == true;

  /// The operation was understood, but a newer decision or event had already
  /// overtaken the removal it names.
  bool get noLongerApplies =>
      body['errors'] == null &&
      _row != null &&
      _row[RemovalWire.applied] == false;

  String get decisionId => _row![RemovalWire.decision]! as String;

  Map<String, String> get forwarders => {
    for (final person in _row![RemovalWire.forwarders]! as List)
      (person as Map)[RemovalWire.personId]! as String:
          person[RemovalWire.personName]! as String,
  };

  @override
  String toString() => jsonEncode(body);
}

/// The people and items every suite starts from.
const removalAuthor = 'Uremovauthor1';
const removalViewer = 'Uremovviewer1';
const removalSender = 'Uremovsender1';
const removalSecondSender = 'Uremovsender2';
const removalStranger = 'Uremovstrang1';
const removalRequest = 'Bremovreq0001';
const removalOtherRequest = 'Bremovreq0002';
const removalPost = 'Bremovpost001';
const removalEdge = 'Fremovedge001';
const removalSecondEdge = 'Fremovedge002';
const removalOtherEdge = 'Fremovedge003';
const removalPostEdge = 'Fremovedge004';

const removalNames = {
  removalAuthor: 'Anna Author',
  removalViewer: 'Vera Viewer',
  removalSender: 'Sam Sender',
  removalSecondSender: 'Sofia Second',
  removalStranger: 'Stan Stranger',
};

/// The production GraphQL endpoint over a disposable Postgres. Each caller is
/// an authenticated account; the operations never see a database handle.
final class ForwardRemovalHarness {
  ForwardRemovalHarness._(this.writer, this._controller, this._session);

  /// Calls through a controller the suite has already set up.
  ForwardRemovalHarness.over(this.writer, this._controller) : _session = null;

  final Connection writer;
  final GraphqlController _controller;
  final DisposablePgWriterSession? _session;

  /// Boots over [target]. Pass the [session] another suite already opened to
  /// share its database; otherwise this harness owns one.
  static Future<ForwardRemovalHarness> start(
    DisposablePgTarget target, {
    DisposablePgWriterSession? session,
    int? connections,
  }) async {
    final own = session == null
        ? await setUpDisposablePgWriter(target: target)
        : null;
    final db = target.databaseEnv;
    final env = Env(
      environment: Environment.dev,
      serverUri: Uri.parse('http://127.0.0.1:2080'),
      publicOrigin: 'http://127.0.0.1:2080',
      publicKey: Env.kJwtPublicKey,
      privateKey: Env.kJwtPrivateKey,
      pgHost: db.pgHost,
      pgPort: db.pgPort,
      pgDatabase: db.pgDatabase,
      pgUsername: db.pgUsername,
      pgPassword: db.pgPassword,
      maxConnectionCount: connections ?? testPoolSizeOverride(),
      workersCount: 1,
      printEnv: false,
      isDebugModeOn: false,
    );
    // A shared session may have been opened without it; Activity reads it.
    await (session ?? own!).writer.execute(
      'CREATE EXTENSION IF NOT EXISTS pgmer2',
    );
    getIt.skipDoubleRegistration = true;
    await configureSessionDatabaseTestGraph(env);
    return ForwardRemovalHarness._(
      (session ?? own!).writer,
      GraphqlController(env),
      own,
    );
  }

  Future<void> stop() async {
    getIt.skipDoubleRegistration = false;
    await getIt.reset();
    if (_session case final own?) {
      await tearDownDisposablePgWriter(session: own);
    }
  }

  /// Posts [query] as [viewer]; a null viewer is not signed in.
  Future<Map<String, dynamic>> post(
    String? viewer,
    String query, [
    Map<String, Object?> variables = const {},
  ]) => _send(
    (request) => _controller.handler(
      viewer == null
          ? request
          : request.change(
              context: {kContextJwtKey: JwtEntity(sub: viewer)},
            ),
    ),
    query,
    variables,
  );

  /// Signs [account] in once more, as another device does, and returns the
  /// access token of that session.
  Future<String> signIn(String account) async {
    final sessions = getIt<SessionCase>();
    final session = await sessions.resolveSession(
      await sessions.createSession(accountId: account),
    );
    return getIt<AuthCase>()
        .issueAccessToken(account, session: session)
        .rawToken;
  }

  /// Posts [query] in the session [accessToken] belongs to, which the server
  /// checks as it does for the app.
  Future<Map<String, dynamic>> postIn(String accessToken, String query) =>
      _send(
        getIt<AuthMiddleware>().extractJwtClaims(_controller.handler),
        query,
        const {},
        accessToken: accessToken,
      );

  static Future<Map<String, dynamic>> _send(
    Handler inner,
    String query,
    Map<String, Object?> variables, {
    String? accessToken,
  }) async {
    final response = await requestContextIoAdapter(inner)(
      Request(
        'POST',
        Uri.parse('http://localhost/api/v2/graphql'),
        headers: {
          'content-type': 'application/json',
          if (accessToken != null) 'authorization': 'Bearer $accessToken',
        },
        body: jsonEncode({'query': query, 'variables': variables}),
      ),
    );
    return jsonDecode(await response.readAsString()) as Map<String, dynamic>;
  }

  /// Runs an operation the app already has and returns its `data`.
  Future<Map<String, dynamic>> data(
    String viewer,
    String query, [
    Map<String, Object?> variables = const {},
  ]) async {
    final body = await post(viewer, query, variables);
    expect(body['errors'], isNull, reason: '$query\n${jsonEncode(body)}');
    return body['data'] as Map<String, dynamic>;
  }

  Map<String, Map<String, String>>? _arguments;

  /// Argument name -> type of every mutation, as clients see the schema.
  Future<Map<String, Map<String, String>>> mutationArguments() async {
    if (_arguments case final known?) return known;
    final body = await data(removalViewer, '''
{ __schema { mutationType { fields { name args { name
  type { name ofType { name ofType { name } } } } } } } }
''');
    final fields =
        ((body['__schema'] as Map)['mutationType'] as Map)['fields'] as List;
    String typeName(Object? type) => switch (type) {
      {'name': final String name} => name,
      {'ofType': final Map<Object?, Object?> inner} => typeName(inner),
      _ => '$type',
    };
    return _arguments = {
      for (final field in fields.cast<Map<Object?, Object?>>())
        field['name']! as String: {
          for (final arg
              in ((field['args'] as List?) ?? const [])
                  .cast<Map<Object?, Object?>>())
            arg['name']! as String: typeName(arg['type']),
        },
    };
  }

  Future<RemovalAnswer> _call(
    RemovalCall call,
    String? viewer,
    String id, {
    String? note,
  }) async {
    // A refusal must come from the operation, never from its absence.
    final arguments = await mutationArguments();
    expect(
      arguments.containsKey(call.operation),
      isTrue,
      reason: 'the server has no ${call.operation} operation yet',
    );
    if (note != null) {
      expect(
        arguments[call.operation]!.keys,
        contains(RemovalWire.note),
        reason: '${call.operation} takes no private note yet',
      );
    }
    return RemovalAnswer(
      await post(
        viewer,
        'mutation { ${RemovalWire.field(call, id, note: note)} }',
      ),
      call.operation,
    );
  }

  Future<RemovalAnswer> remove({
    String? as = removalViewer,
    String beacon = removalRequest,
    String? note,
  }) => _call(RemovalWire.remove, as, beacon, note: note);

  Future<RemovalAnswer> notForMe({
    String? as = removalViewer,
    String beacon = removalRequest,
  }) => _call(RemovalWire.notForMe, as, beacon);

  Future<RemovalAnswer> upgrade(
    String decisionId, {
    String? as = removalViewer,
  }) => _call(RemovalWire.upgrade, as, decisionId);

  Future<RemovalAnswer> undo(
    String decisionId, {
    String? as = removalViewer,
  }) => _call(RemovalWire.undo, as, decisionId);

  Future<RemovalAnswer> returnToInbox({
    String? as = removalViewer,
    String beacon = removalRequest,
  }) => _call(RemovalWire.returnToInbox, as, beacon);

  /// [remove], for tests about what happens afterwards.
  Future<String> removed({String beacon = removalRequest}) async {
    final answer = await remove(beacon: beacon);
    expect(answer.applied, isTrue, reason: '$answer');
    return answer.decisionId;
  }

  /// [notForMe], for tests about what happens afterwards.
  Future<String> markedNotForMe({String beacon = removalRequest}) async {
    final answer = await notForMe(beacon: beacon);
    expect(answer.applied, isTrue, reason: '$answer');
    return answer.decisionId;
  }

  // --- the app's existing operations -------------------------------------

  Future<void> cantHelp([String message = '']) async {
    final answer = await data(
      removalViewer,
      r'mutation($id: String!, $m: String) { beaconCantHelp(id: $id, message: $m) }',
      {'id': removalRequest, 'm': message},
    );
    expect(answer['beaconCantHelp'], isTrue);
  }

  Future<void> offerHelp() => data(
    removalViewer,
    r'mutation($id: String!) { beaconOfferHelp(id: $id, message: "I can") }',
    {'id': removalRequest},
  );

  /// The author invites [removalViewer], who has already written in the Post
  /// the Request came from.
  Future<String> authorInvites() async {
    const message = 'Rremovwarm001';
    await writer.execute('''
INSERT INTO public.beacon_room_message (id, beacon_id, author_id, body)
VALUES ('$message', '$removalPost', '$removalViewer', 'I have a van')
''');
    await writer.execute('''
INSERT INTO public.post_first_response (beacon_id, user_id, source_kind, source_id)
VALUES ('$removalPost', '$removalViewer', 1, '$message')
''');
    final answer =
        (await data(
              removalAuthor,
              r'mutation($b: String!, $u: String!) { '
              r'beaconAuthorInviteCreate(beaconId: $b, userId: $u) '
              '{ outcome inviteId } }',
              {'b': removalRequest, 'u': removalViewer},
            ))['beaconAuthorInviteCreate']
            as Map;
    expect(answer['outcome'], 'invited');
    return answer['inviteId']! as String;
  }

  /// Writes in the Post as [removalViewer]; fails when they are not in it.
  Future<void> writeInPost(String body) => data(
    removalViewer,
    r'mutation($b: String!, $t: String!) '
    r'{ RoomMessageCreate(beaconId: $b, body: $t) { id } }',
    {'b': removalPost, 't': body},
  );

  Future<void> closeRequest() => data(
    removalAuthor,
    r'mutation($b: String!) { beaconClose(beaconId: $b) }',
    {'b': removalRequest},
  );

  Future<void> deleteRequest() => data(
    removalAuthor,
    r'mutation($b: String!) { beaconDeleteById(id: $b) }',
    {'b': removalRequest},
  );

  /// The status write the app makes through Hasura.
  Future<void> setStatus(int status, {String beacon = removalRequest}) =>
      writer.execute(
        Sql.named(
          'UPDATE public.inbox_item SET status = @status '
          'WHERE user_id = @user AND beacon_id = @beacon',
        ),
        parameters: {
          'status': status,
          'user': removalViewer,
          'beacon': beacon,
        },
      );

  Future<void> setNote(String note, {String beacon = removalRequest}) =>
      writer.execute(
        Sql.named(
          'UPDATE public.inbox_item SET private_note = @note '
          'WHERE user_id = @user AND beacon_id = @beacon',
        ),
        parameters: {'note': note, 'user': removalViewer, 'beacon': beacon},
      );

  // --- fixtures ----------------------------------------------------------

  /// One Post and two open Requests it led to (so that their author may invite
  /// its members), all by [removalAuthor] and each forwarded to
  /// [removalViewer] by [removalSender]; nobody has answered yet.
  Future<void> reset() async {
    await clearQuietForwards(writer);
    await writer.execute('''
TRUNCATE TABLE public.notification_outbox, public.attention_occurrence,
  public.attention_clear_operation, public.attention_request_state,
  public.inbox_item, public.beacon, public."user" CASCADE
''');
    for (final MapEntry(key: id, value: name) in removalNames.entries) {
      await writer.execute(
        Sql.named(
          'INSERT INTO public."user" (id, display_name, public_key) '
          'VALUES (@id, @name, @key)',
        ),
        parameters: {'id': id, 'name': name, 'key': 'key-$id'},
      );
    }
    await writer.execute('''
INSERT INTO public.beacon (id, user_id, title, description, status, kind,
  forward_policy, is_discoverable, published_at, expires_at)
VALUES ('$removalPost', '$removalAuthor', '', '', 0, 1, 1, false, now(),
  now() + interval '7 days')
''');
    // In the Post first: an author may invite only those who were there when
    // the Request appeared.
    await forward(removalPostEdge, beacon: removalPost);
    for (final id in [removalRequest, removalOtherRequest]) {
      await writer.execute('''
INSERT INTO public.beacon (id, user_id, title, description, status,
  parent_beacon_id, published_at)
VALUES ('$id', '$removalAuthor', 'Moving day', 'desc', 0, '$removalPost', now())
''');
    }
    await forward(removalEdge);
    await forward(removalOtherEdge, beacon: removalOtherRequest);
  }

  Future<void> forward(
    String edgeId, {
    String sender = removalSender,
    String recipient = removalViewer,
    String beacon = removalRequest,
  }) => writer.execute(
    Sql.named(
      'INSERT INTO public.beacon_forward_edge '
      '(id, beacon_id, sender_id, recipient_id, note) '
      "VALUES (@id, @beacon, @sender, @recipient, 'Could you?')",
    ),
    parameters: {
      'id': edgeId,
      'beacon': beacon,
      'sender': sender,
      'recipient': recipient,
    },
  );

  Future<void> cancelForward(String edgeId) => writer.execute(
    'UPDATE public.beacon_forward_edge SET cancelled_at = now() '
    "WHERE id = '$edgeId'",
  );

  /// A receipt [removalViewer] holds. `relay_received` is the arrival of a
  /// forward, anything else an independent event.
  Future<void> receipt(
    String id, {
    String beacon = removalRequest,
    String presentation = 'request_status_changed',
    String kind = 'coordinationChanged',
    bool obligation = false,
    bool seen = false,
    bool cleared = false,
  }) => writer.execute(
    Sql.named('''
INSERT INTO public.notification_outbox (
  id, account_id, category, kind, priority, title, body, action_url, dedup_key,
  created_at, beacon_id, source_event_key, destination_kind, presentation_key,
  presentation_payload, suppression_class, access_policy, requires_action,
  attention_thread_key, seen_at, cleared_at, clear_reason)
VALUES (@id, @viewer, 'coordination', @kind, 'normal', 'Title', 'Body',
  '/attention', @id, now(), @beacon, @id, 'beacon', @presentation,
  '{"eventType":"fixture"}'::jsonb, 'standard', 'beacon_content', @obligation,
  CASE WHEN @obligation THEN 'v1|fixture|task|' || @id END,
  CASE WHEN @seen THEN now() - interval '1 hour' END,
  CASE WHEN @cleared THEN now() - interval '1 hour' END,
  CASE WHEN @cleared THEN 'explicit' END)
'''),
    parameters: {
      'id': id,
      'viewer': removalViewer,
      'beacon': beacon,
      'presentation': presentation,
      'kind': kind,
      'obligation': obligation,
      'seen': seen,
      'cleared': cleared,
    },
  );

  // --- readings ----------------------------------------------------------

  Future<ContactState> contact([String edgeId = removalEdge]) =>
      readContact(writer, edgeId);

  /// The viewer's own inbox state, without the bookkeeping of who last
  /// relabelled the row.
  Future<Map<String, Object?>> inbox({String beacon = removalRequest}) async =>
      (await writer.execute('''
SELECT status, rejection_message, private_note, tombstone_dismissed_at,
  forward_count, latest_forward_at, latest_note_preview
FROM public.inbox_item
WHERE user_id = '$removalViewer' AND beacon_id = '$beacon'
''')).single.toColumnMap();

  /// Every forward of [beacon], whole rows.
  Future<List<Object?>> edges({String beacon = removalRequest}) => _json(
    'SELECT to_jsonb(e) FROM public.beacon_forward_edge e '
    "WHERE beacon_id = '$beacon' ORDER BY id",
  );

  /// What a removal may put aside and an Undo must bring back.
  Future<List<Object?>> restorable({String beacon = removalRequest}) async => [
    await inbox(beacon: beacon),
    await edges(beacon: beacon),
  ];

  /// Everything a refused or overtaken call must leave exactly as it is.
  Future<List<Object?>> everything() async => [
    for (final table in [
      'inbox_item',
      'beacon_forward_edge',
      'beacon_help_offer',
      'beacon_author_invite',
      'beacon_participant',
      'notification_outbox',
      'attention_occurrence',
      // Questions, quiets and refusals the viewer's decisions led to.
      for (final row in await writer.execute(
        'SELECT table_name FROM information_schema.tables '
        "WHERE table_schema = 'public' "
        "AND starts_with(table_name, '${QuietSpelling.tablePrefix}') "
        'ORDER BY 1',
      ))
        row.single! as String,
    ])
      await _json(
        'SELECT to_jsonb(t) FROM public.$table t ORDER BY to_jsonb(t)::text',
      ),
  ];

  Future<List<Object?>> _json(String sql) async => [
    for (final row in await writer.execute(sql)) row.single,
  ];

  /// Account and kind of every receipt anybody holds.
  Future<List<(Object?, Object?)>> receipts() async => [
    for (final row in await writer.execute(
      'SELECT account_id, presentation_key FROM public.notification_outbox '
      'ORDER BY account_id, id',
    ))
      (row[0], row[1]),
  ];

  /// Activity as a freshly started app reads it.
  Future<ActivityReading> activity({String as = removalViewer}) async =>
      ActivityReading(
        await data(as, '''
{
  attentionFeed(view: "all", surface: "activity", limit: 100) {
    page { items { id itemKind beaconId forwardOutcome eventTotal
      eventUnseenCount eventsPreview { id seenAt } } }
  }
  activityOffers(limit: 100) {
    totalCount
    items { beaconId inviteId latestForwardAt listPositionAt eventTotal
      eventUnseenCount eventsPreview { id seenAt } }
  }
  attentionSurfaceSummary { forYouDot myDeskDot myDeskCount needsYouTotal }
}
'''),
      );

  /// The viewer's History of [beacon]: receipt id -> (seen, cleared).
  Future<Map<Object?, (Object?, Object?)>> history([
    String beacon = removalRequest,
  ]) async {
    final page =
        (await data(
              removalViewer,
              r'query($b: String!) { attentionRequestHistory(beaconId: $b, '
              'limit: 100) { items { id seenAt clearedAt } } }',
              {'b': beacon},
            ))['attentionRequestHistory']
            as Map;
    return {
      for (final row in (page['items'] as List).cast<Map<Object?, Object?>>())
        row['id']: (row['seenAt'], row['clearedAt']),
    };
  }
}

/// One fresh read of Activity.
final class ActivityReading {
  ActivityReading(this.data);

  final Map<String, dynamic> data;

  List<Map<String, dynamic>> get _rows =>
      (((data['attentionFeed'] as Map)['page'] as Map)['items'] as List)
          .cast<Map<String, dynamic>>();

  List<Map<String, dynamic>> get _pins =>
      ((data['activityOffers'] as Map)['items'] as List)
          .cast<Map<String, dynamic>>();

  /// The pinned decision card of [beacon], if it has one.
  Map<String, dynamic>? pin(String beacon) =>
      _pins.where((row) => row['beaconId'] == beacon).singleOrNull;

  /// The answered-forward row of [beacon], if it has one.
  Map<String, dynamic>? outcome(String beacon) => _rows
      .where((r) => r['beaconId'] == beacon && r['itemKind'] == 'forward')
      .singleOrNull;

  /// The row that carries the live events of [beacon], if it has any.
  Map<String, dynamic>? events(String beacon) => _rows
      .where(
        (r) => r['beaconId'] == beacon && r['itemKind'] == 'requestActivity',
      )
      .singleOrNull;

  static List<Object?> eventIds(Map<String, dynamic>? row) => [
    for (final event in (row?['eventsPreview'] as List?) ?? const [])
      (event as Map)['id'],
  ];

  int get openForwards => (data['activityOffers'] as Map)['totalCount']! as int;

  Map<String, dynamic> get summary =>
      data['attentionSurfaceSummary'] as Map<String, dynamic>;

  bool get dot => summary['forYouDot']! as bool;

  /// What stands where, without the order of answered rows: a row the viewer
  /// touched again may move.
  Map<String, Object?> get placement => {
    'rows': {for (final row in _rows) row['id']: row},
    'pins': _pins,
    'openForwards': openForwards,
    'summary': summary,
  };

  /// Every Activity row that is not about [beacon].
  List<Object?> without(String beacon) => [
    ..._rows.where((r) => r['beaconId'] != beacon),
    ..._pins.where((r) => r['beaconId'] != beacon),
  ];
}
