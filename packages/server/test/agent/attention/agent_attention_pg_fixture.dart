import 'package:http/http.dart' as http;
import 'package:postgres/postgres.dart';
import 'package:test/test.dart';
import 'package:uuid/uuid.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/consts/beacon_room_consts.dart';
import 'package:tentura_server/data/database/tentura_db.dart' show TenturaDb;
import 'package:tentura_server/data/repository/attention_dispatch_repository.dart';
import 'package:tentura_server/domain/entity/invite_accepted_notification_intent.dart';
import 'package:tentura_server/domain/use_case/attention_intent_case.dart';
import 'package:tentura_server/domain/use_case/beacon_room_case.dart';
import 'package:tentura_server/domain/use_case/coordination_case.dart';
import 'package:tentura_server/domain/use_case/help_offer_case.dart';

import '../../../tool/mcp_conformance/probe.dart';
import '../../support/pg_wait.dart';
import '../mcp/mcp_people_read_pg_fixture.dart';
import '../mcp/mcp_pg_fixture.dart';
import '../mcp/mcp_tool_error_fixture.dart';

export '../mcp/mcp_people_read_pg_fixture.dart'
    show JsonObject, jsonRows, readText;
export '../mcp/mcp_pg_fixture.dart';

const mentionText = '@Alex please check the blue folder';

/// The fixture writer and the MCP router use separate database connections.
/// Each test gets a new recipient: OAuth reset does not delete old receipts.
final class AttentionFixture {
  AttentionFixture._(this.api, this.owner, this.peer, this.request, this.token);

  final McpPgFixture api;
  final String owner;
  final String peer;
  final String request;
  final String token;
  Connection get writer => api.oauth.writer;

  static Future<AttentionFixture> create(
    McpPgFixture api, {
    bool discussions = false,
    bool asHelper = false,
  }) async {
    final people = PeopleReadPgFixture(api);
    final owner = await people.createUser('Alex');
    final peer = await people.createUser('Sam');
    final request = await people.createRequest(owner, 'Move the files');
    // A published Request has its author on the admitted mention roster.
    await api.oauth.query(
      '''
INSERT INTO public.beacon_participant (beacon_id, user_id, role, room_access)
VALUES (@request, @owner, @role, @access)
ON CONFLICT DO NOTHING
''',
      {
        'request': request,
        'owner': owner,
        'role': BeaconParticipantRoleBits.author,
        'access': RoomAccessBits.admitted,
      },
    );
    final token = await people.token(
      asHelper ? peer : owner,
      scopes: [
        'tentura.read',
        if (discussions) 'discussions.read',
      ],
    );
    return AttentionFixture._(api, owner, peer, request, token);
  }

  Future<JsonObject> page({int? limit, JsonObject? after}) async {
    final result = readToolOutput(
      await callPeopleReadTool(
        api,
        token,
        'tentura_attention',
        {
          'limit': ?limit,
          if (after != null) ...{
            'window_id': after['window_id'],
            'cursor': cursor(after),
          },
        },
      ),
    );
    expect(
      result['window_id'],
      isA<String>().having((s) => s, 'id', isNotEmpty),
    );
    return result;
  }

  Future<http.Response> callAck(JsonObject page, {List<Object?>? receipts}) =>
      callPeopleReadTool(
        api,
        token,
        'tentura_attention_ack',
        {
          'operation_id': const Uuid().v4(),
          'window_id': page['window_id'],
          'receipt_ids': ?receipts,
        },
      );

  Future<void> ack(
    JsonObject page, {
    List<String>? receipts,
    bool incomplete = false,
  }) async {
    final response = await callAck(page, receipts: receipts);
    final result = requireResult(response);
    if (incomplete) {
      expect(result['isError'], isTrue, reason: response.body);
      expect(
        toolErrorDetails(result),
        containsPair(
          'code',
          isA<String>().having((s) => s, 'code', isNotEmpty),
        ),
      );
    } else {
      expect(result['isError'], isNot(true), reason: response.body);
    }
  }

  Future<DateTime?> checkpoint() async {
    final rows = await writer.execute('''
SELECT c.upper FROM public.agent_grant g
LEFT JOIN public.agent_attention_checkpoint c ON c.grant_id = g.id
''');
    return rows.single.single as DateTime?;
  }

  /// Profile receipts as in the app attention surface fixtures. Let Postgres
  /// supply the timestamp, including when two receipts share a transaction.
  Future<String> invite(Session tx, {String? id, DateTime? createdAt}) async {
    final key = id ?? const Uuid().v4();
    await tx.execute(
      Sql.named('''
INSERT INTO public.notification_outbox (
  id, account_id, category, kind, priority, title, body, action_url,
  dedup_key, source_event_key, actor_user_id, target_entity_id,
  destination_kind, presentation_key, presentation_payload,
  suppression_class, access_policy, created_at
) VALUES (
  @id, @owner, 'connections', 'inviteAccepted', 'normal', 'Sam', '', '/profile',
  @id, @id, @peer, @peer, 'profile', 'invite_accepted',
  '{"eventType":"inviteAccepted"}'::jsonb, 'standard', 'profile',
  ${createdAt == null ? 'DEFAULT' : '@createdAt'}
)
'''),
      parameters: {
        'id': key,
        'createdAt': ?createdAt,
        'owner': owner,
        'peer': peer,
      },
    );
    return key;
  }

  /// Split an equal-timestamp pair across the page boundary. Neither insert
  /// order nor sorting solely by ID gives the expected sequence.
  Future<List<String>> threeChanges() async {
    final keys = List.generate(3, (_) => const Uuid().v4())..sort();
    await invite(writer, id: keys.last);
    await writer.runTx((tx) async {
      await invite(tx, id: keys[1]);
      await invite(tx, id: keys.first);
    });
    await waitUntilDeliverable();
    return [keys.last, keys.first, keys[1]];
  }

  /// Sleeping through the safety lag is not enough: any open transaction in the
  /// database also holds the server's cutoff one second behind its start.
  Future<void> waitUntilDeliverable() async {
    final wait = Stopwatch()..start();
    while (true) {
      final rows = await writer.execute(
        Sql.named('''
SELECT least(now() - interval '5 seconds',
             min(xact_start) - interval '1 second') >= (
         SELECT max(created_at) FROM public.notification_outbox
         WHERE account_id = @owner)
FROM pg_stat_activity WHERE datname = current_database()
'''),
        parameters: {'owner': owner},
      );
      if (rows.single.single! as bool) return;
      if (wait.elapsed >= kStableStateWait) {
        fail('An open transaction still holds back the newest receipts.');
      }
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
  }

  Future<void> offer({String? helper}) async {
    final offerer = helper ?? peer;
    await api.oauth.query(
      '''
INSERT INTO public.beacon_forward_edge (beacon_id, sender_id, recipient_id)
VALUES (@request, @owner, @peer)
''',
      {'request': request, 'owner': owner, 'peer': offerer},
    );
    await getIt<HelpOfferCase>().offerHelp(beaconId: request, userId: offerer);
  }

  Future<void> admit() => getIt<CoordinationCase>().acceptHelpOffer(
    beaconId: request,
    offerUserId: peer,
    actorUserId: owner,
  );

  Future<void> acceptInvite() async {
    await getIt<TenturaDb>().withMutatingUser(peer, () async {
      final intent = await getIt<AttentionIntentCase>().inviteAccepted(
        notification: InviteAcceptedNotificationIntent(
          inviterUserId: owner,
          accepterUserId: peer,
          accepterDisplayName: 'Sam',
          actionUrl: '/profile',
          inviteOrigin: 'existing_account',
        ),
        sourceEventKey: 'invite:${const Uuid().v4()}',
      );
      await getIt<AttentionDispatchRepository>().record(intent);
    });
  }

  Future<({String id, DateTime createdAt})> recordPrivateFieldMerge() async {
    final phantom = await PeopleReadPgFixture(api).createPhantom(owner, 'Pat');
    final merge = const Uuid().v4();
    await getIt<TenturaDb>().withMutatingUser(
      owner,
      () => getIt<AttentionDispatchRepository>().recordPersonMerged(
        ownerId: owner,
        phantomId: phantom,
        mergeId: merge,
        displayName: 'Pat',
      ),
    );
    final row = await api.oauth.query(
      '''
SELECT id, created_at FROM public.notification_outbox
WHERE account_id = @owner AND presentation_key = 'person_link_merged'
  AND target_entity_id = @phantom
''',
      {'owner': owner, 'phantom': phantom},
    );
    final [id, createdAt] = row.single.toList();
    return (id: id! as String, createdAt: createdAt! as DateTime);
  }

  Future<void> postMention() async {
    await getIt<BeaconRoomCase>().createMessage(
      beaconId: request,
      userId: peer,
      body: mentionText,
      explicitMentionUserIds: [owner],
      explicitMentionOffsets: const [0],
      explicitMentionLengths: const [5],
    );
  }

  Future<String> mention() async {
    await postMention();
    return receipt("kind = 'roomMention'");
  }

  Future<String> receipt(String predicate) async {
    final rows = await api.oauth.query(
      '''
SELECT id FROM public.notification_outbox
WHERE account_id = @owner AND beacon_id = @request AND $predicate
''',
      {'owner': owner, 'request': request},
    );
    return rows.single.single! as String;
  }
}

Object? cursor(JsonObject page) => page['nextCursor'] ?? page['next_cursor'];
DateTime upper(JsonObject page) =>
    DateTime.parse(page['upper']! as String).toUtc();
List<JsonObject> changes(JsonObject page) => jsonRows(page['changes']);
List<String> ids(JsonObject page) => [
  for (final row in changes(page)) row['id']! as String,
];

/// A second session, for a transaction that outlives or overlaps the writer's.
Future<Connection> openOtherSession(McpPgFixture api) async {
  final target = api.oauth.target;
  final connection = await Connection.open(
    target.databaseEnv.pgEndpoint,
    settings: target.databaseEnv.pgEndpointSettings,
  );
  addTearDown(connection.close);
  return connection;
}

// Real events, unlike backdated fixtures, must first clear the safety lag.
Future<void> clearLag() =>
    Future<void>.delayed(const Duration(milliseconds: 5100));

JsonObject singleChange(JsonObject page, String kind, {String? context}) {
  final matches = changes(page).where((row) => row['kind'] == kind);
  expect(
    matches,
    hasLength(1),
    reason:
        'Expected one $kind in ${changes(page)}'
        '${context == null ? '' : '\n$context'}',
  );
  final id = matches.single['id'];
  expect(id, isA<String>().having((s) => s, 'event ID', isNotEmpty));
  expect(ids(page).where((other) => other == id), hasLength(1));
  return matches.single;
}

// Exercise the same fresh check-in and receipt assertions with and without
// concurrent database activity, without altering the server's safety window.
Future<JsonObject> expectPrivateFieldMerge(
  AttentionFixture f,
  ({String id, DateTime createdAt}) receipt, {
  Future<JsonObject> Function()? readPage,
}) async {
  // Elapsed time alone is insufficient: an open transaction can hold the
  // cutoff back. Read fresh windows until one can actually cover the receipt.
  final nextPage = readPage ?? f.page;
  final wait = Stopwatch()..start();
  var page = await nextPage();
  var cutoff = upper(page);
  while (cutoff.isBefore(receipt.createdAt) &&
      wait.elapsed < kStableStateWait) {
    await Future<void>.delayed(const Duration(seconds: 1));
    page = await nextPage();
    cutoff = upper(page);
  }
  final context =
      'Receipt ${receipt.id} created at ${receipt.createdAt}; '
      'window upper: $cutoff';
  expect(
    cutoff.isBefore(receipt.createdAt),
    isFalse,
    reason:
        'The delivery window does not cover the receipt. '
        '$context; changes: ${changes(page)}',
  );
  final change = singleChange(page, 'phantomMerged', context: context);
  expect(change['id'], receipt.id);
  expect(change['surface'], 'fieldPersonLinks');
  return page;
}
