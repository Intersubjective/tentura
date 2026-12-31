import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:image/image.dart' as image;
import 'package:test/test.dart';

import 'package:tentura_root/domain/entity/beacon_status.dart';
import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/closure/closure_outcome.dart';
import 'package:tentura_server/domain/entity/agent_auth.dart';
import 'package:tentura_server/domain/entity/beacon_entity.dart';
import 'package:tentura_server/domain/port/beacon_repository_port.dart';
import 'package:tentura_server/domain/port/remote_storage_port.dart';
import 'package:tentura_server/domain/use_case/closure_case.dart';
import 'package:tentura_server/domain/use_case/coordination_case.dart';
import 'package:tentura_server/domain/use_case/task_worker_case.dart';

import '../../support/disposable_pg_target.dart';
import '../../support/room_message_storage_fixture.dart';
import '../authorize/oauth_authorize_pg_fixture.dart';
import '../client/agent_client_pg_fixture.dart';
import '../mcp/mcp_confirmation_pg_fixture.dart';
import '../mcp/mcp_knowledge_pg_fixture.dart';
import '../mcp/mcp_people_read_pg_fixture.dart';
import '../mcp/mcp_pg_fixture.dart';
import '../mcp/mcp_tool_error_fixture.dart';
import 'mcp_request_closure_pg_fixture.dart';
import 'mcp_request_pg_fixture.dart';

export 'package:tentura_root/domain/entity/beacon_status.dart';
export 'package:tentura_server/app/di.dart' show getIt;
export 'package:tentura_server/domain/closure/closure_entities.dart'
    show ClosureEpochStatus;
export 'package:tentura_server/domain/use_case/closure_case.dart';
export 'package:tentura_server/utils/id.dart' show generateId;
export '../mcp/mcp_knowledge_pg_fixture.dart';
export '../mcp/mcp_people_read_pg_fixture.dart' show JsonObject, jsonRows;
export 'mcp_request_closure_pg_fixture.dart';
export 'mcp_request_pg_fixture.dart' show expectApplied;

const stageTool = 'tentura_request_media_stage';
const mediaTool = 'tentura_request_media_set';
const editTool = 'tentura_request_edit';
const statusTool = 'tentura_request_status_set';
const archiveTool = 'tentura_request_archive';
const unarchiveTool = 'tentura_request_unarchive';
const cancelTool = 'tentura_request_cancel';
const extendTool = 'tentura_request_extend';
const closeNowTool = 'tentura_request_close_now';
const deleteTool = 'tentura_request_delete';
const reopenTool = 'tentura_request_reopen';
const destructive = {mediaTool, cancelTool, closeNowTool, deleteTool};
const privateWrites = {stageTool, archiveTool, unarchiveTool};
const lifecycleWrites = {
  ...privateWrites,
  ...destructive,
  editTool,
  statusTool,
  extendTool,
};
const openFamily = {
  'open': BeaconStatus.open,
  'needs_more_help': BeaconStatus.needsMoreHelp,
  'enough_help': BeaconStatus.enoughHelp,
};

// Exercise the client's actual filters, joins and aliases, projecting only
// IDs in the card fragments so unrelated ranking reads are not required.
String myWorkQuery(String operation) {
  final source = File(
    '../client/lib/features/my_work/data/gql/my_work_fetch.graphql',
  ).readAsStringSync();
  final query = source
      .split(RegExp('^query ', multiLine: true))
      .singleWhere((q) => q.startsWith('$operation('));
  return '''
query $query
fragment BeaconModelWithHelpOfferUsers on beacon { id }
fragment UserModel on user { id }
''';
}

JsonObject picture([List<int>? bytes]) => {
  'name': 'garden.png',
  'mime_type': 'image/png',
  'base64': base64Encode(
    bytes ?? image.encodePng(image.Image(width: 8, height: 6)),
  ),
};
JsonObject media(List<String> ids, String? cover, {String source = 'photo'}) =>
    {
      'image_ids': ids,
      'cover_image_id': ?cover,
      'cover_source': source,
    };

/// The API captures the object store during DI startup. Only blob storage is
/// in memory; the HTTP dispatcher, grants and database are production paths.
Future<void> lifecycleTests(
  String name,
  void Function(Lifecycle Function()) tests, {
  int connections = 1,
  String? lastInclusiveVersion,
  Iterable<String> extraStatements = const [],
  int? factCopyRateMax,
  bool admission = false,
}) async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_MCP_${name.toUpperCase()}_TEST_DB',
    defaultNamePrefix: 'tentura_test_life_$name',
  );
  final skip = await pgSkipReason(target);
  if (skip != null) {
    test('Postgres unavailable', () {}, skip: skip);
    return;
  }
  group('Request ${name.replaceAll('_', ' ')}', () {
    final storage = RoomMediaMemoryStorage();
    late McpPgFixture api;
    late Lifecycle subject;
    setUpAll(() async {
      final oauth = await OAuthAuthorizeFixture.start(
        target,
        setUpDatabase: (target) async {
          getIt
            ..skipDoubleRegistration = true
            ..registerSingleton<RemoteStoragePort>(storage);
          try {
            final writer = await setUpAgentClientDatabase(
              target,
              maxConnectionCount: connections,
              lastInclusiveVersion: lastInclusiveVersion,
              factCopyRateMax: factCopyRateMax,
              oauthPreloadEnabled: false,
              contactMatchHmacKeys: '1:request-privacy-test-key',
            );
            for (final sql in extraStatements) {
              await writer.execute(sql);
            }
            return writer;
          } finally {
            getIt.skipDoubleRegistration = false;
          }
        },
      );
      api = McpPgFixture(oauth, requestContext: const {});
    });
    setUp(() async {
      await api.oauth.reset();
      final owner = await PeopleReadPgFixture(
        api,
      ).createUser('Garden organizer');
      subject = Lifecycle(
        api,
        storage,
        await writer(
          api,
          owner,
          scopes: [
            'tentura.read',
            'requests.write',
            if (admission) 'admission.write',
          ],
        ),
      );
    });
    tests(() => subject);
  });
}

Future<KnowledgeViewer> writer(
  McpPgFixture api,
  String user, {
  List<String> scopes = const ['tentura.read', 'requests.write'],
}) async {
  final caller = await KnowledgeViewer.create(api, user, scopes: scopes);
  await ConfirmationPgFixture(api.oauth).setMode((
    id: caller.grant,
    token: caller.token,
  ), AgentConfirmMode.negativeOnly);
  return caller;
}

final class Lifecycle {
  Lifecycle(this.api, this.storage, this.author)
    : data = RequestPgFixture(ConfirmationPgFixture(api.oauth), (
        id: author.grant,
        token: author.token,
      ), author.id);
  final McpPgFixture api;
  final RoomMediaMemoryStorage storage;
  final KnowledgeViewer author;
  final RequestPgFixture data;
  int sequence = 0;

  Future<String> seed({BeaconStatus status = BeaconStatus.open}) async {
    final id = await data.seed(published: status != BeaconStatus.draft);
    if (status == BeaconStatus.reviewOpen || status == BeaconStatus.closed) {
      await data.closeInApp(id, count: status == BeaconStatus.closed ? 1 : 3);
    } else if (status.isOpenFamily && status != BeaconStatus.open) {
      await getIt<CoordinationCase>().setBeaconStatus(
        beaconId: id,
        authorUserId: author.id,
        status: status.smallintValue,
      );
    } else if (status == BeaconStatus.cancelled ||
        status == BeaconStatus.deleted) {
      await api.oauth.query(
        'UPDATE public.beacon SET status=@status WHERE id=@id',
        {'id': id, 'status': status.smallintValue},
      );
    }
    expect((await data.row(id))['status'], status.smallintValue);
    return id;
  }

  Future<KnowledgeViewer> reader(String id) async {
    final user = await PeopleReadPgFixture(api).createUser('Reader');
    await api.oauth.query(
      'INSERT INTO public.beacon_forward_edge (beacon_id,sender_id,recipient_id) VALUES (@id,@owner,@user)',
      {'id': id, 'owner': author.id, 'user': user},
    );
    return writer(api, user);
  }

  Future<void> removedCommitter(String id) async {
    final helper = (await data.admitCommitters(id, count: 1)).single;
    await getIt<CoordinationCase>().removeFromRoom(
      beaconId: id,
      offerUserId: helper,
      actorUserId: author.id,
      reason: 'Moved away',
    );
  }

  Future<BeaconEntity> app(String id) => getIt<BeaconRepositoryPort>()
      .getBeaconById(beaconId: id, filterByUserId: author.id);
  Future<JsonObject> state(
    String id, {
    String? expand,
    KnowledgeViewer? caller,
  }) => (caller ?? author).read('tentura_request_state', {
    'request_id': id,
    if (expand != null) 'expand': [expand],
  });

  Future<http.Response> send(
    String tool,
    String id, {
    JsonObject fields = const {},
    KnowledgeViewer? caller,
    String? key,
    bool confirm = false,
  }) => (caller ?? author).call(tool, {
    'request_id': id,
    'operation_id': key ?? 'action-${sequence++}',
    ...fields,
    if (confirm) 'confirm': true,
  });

  Future<http.Response> attempt(
    String tool,
    String id, {
    JsonObject fields = const {},
    KnowledgeViewer? caller,
  }) async {
    final key = 'attempt-${sequence++}';
    final first = await send(
      tool,
      id,
      fields: fields,
      caller: caller,
      key: key,
    );
    if (asksConfirmation(
      (jsonDecode(first.body) as JsonObject)['result'] as JsonObject?,
    )) {
      expect(
        destructive,
        contains(tool),
        reason: 'Unexpected author confirmation',
      );
      expect(expectConfirmationRequired(first), key);
      return send(
        tool,
        id,
        fields: fields,
        caller: caller,
        key: key,
        confirm: true,
      );
    }
    return first;
  }

  Future<JsonObject> apply(
    String tool,
    String id, {
    JsonObject fields = const {},
    KnowledgeViewer? caller,
  }) async {
    final result = expectApplied(
      await attempt(tool, id, fields: fields, caller: caller),
    );
    return result['structuredContent']! as JsonObject;
  }

  Future<String> stage(String id) async {
    final result = await apply(stageTool, id, fields: {'file': picture()});
    expect(result['request_id'], id);
    expect(
      result['image_id'],
      isA<String>().having((v) => v, 'opaque id', isNotEmpty),
    );
    return result['image_id']! as String;
  }

  Future<JsonObject> effects() async => {
    for (final table in const [
      'beacon',
      'beacon_archived',
      'beacon_closure',
      'beacon_closure_member',
      'beacon_participant',
      'beacon_activity_event',
      'beacon_room_message',
      'attention_occurrence',
      'attention_occurrence_recipient',
      'attention_channel_delivery',
      'inbox_item',
      'notification_outbox',
      'image',
      'beacon_image',
      'beacon_image_stage',
      'image_object_gc',
    ])
      table: await author.rows(table),
    'objects': {
      for (final entry in storage.objects.entries)
        entry.key: Uint8List.fromList(entry.value),
    },
  };

  Future<JsonObject> denied(
    String tool,
    String id, {
    JsonObject fields = const {},
    KnowledgeViewer? caller,
  }) async {
    final before = await effects();
    final response = await attempt(tool, id, fields: fields, caller: caller);
    final envelope = requireJsonMap(jsonDecode(response.body));
    // Malformed input (not a missing tool) can be refused by the schema
    // before dispatch. Domain denials must come from a registered write.
    if (envelope['error'] case final JsonObject error) {
      expect(
        [stageTool, mediaTool, editTool, statusTool],
        contains(tool),
        reason: 'Expected a domain refusal, not malformed arguments',
      );
      expect(error, containsPair('code', -32602));
      expect(error, containsPair('message', 'Invalid params'));
      expect(
        await effects(),
        before,
        reason: '$tool changed data on invalid arguments',
      );
      return error;
    }
    expectRequestRefused(response);
    final details = refusal(response);
    expect(await effects(), before, reason: '$tool changed data on refusal');
    return details;
  }

  Future<int> epoch(String id) async =>
      (await data.epochs(id)).last['epoch']! as int;
  Future<void> openReview(
    String id, {
    bool outcomes = true,
    bool votes = false,
    bool elapsed = false,
  }) async {
    final helpers = await data.admitCommitters(id);
    final closure = getIt<ClosureCase>();
    await closure.close(authorId: author.id, beaconId: id);
    final current = await epoch(id);
    for (final helper in helpers) {
      if (outcomes) {
        await closure.saveOutcome(
          authorId: author.id,
          beaconId: id,
          expectedEpoch: current,
          helperId: helper,
          outcome: ClosureOutcome.done,
        );
      }
      if (votes) {
        await closure.skip(
          voterId: helper,
          beaconId: id,
          expectedEpoch: current,
        );
      }
    }
    if (elapsed) {
      await api.oauth.query(
        "UPDATE public.beacon_closure SET opened_at=now()-interval '49 hours' WHERE beacon_id=@id AND epoch=@epoch",
        {'id': id, 'epoch': current},
      );
    }
    expect((await app(id)).status, BeaconStatus.reviewOpen);
  }
}

/// Time and the server's own scheduled work, for behaviour nobody requests.
extension ScheduledWorkFixture on Lifecycle {
  /// An open Request with one accepted helper, then closed in the app.
  Future<(String, KnowledgeViewer)> closedWithHelper() async {
    final id = await seed();
    final helper = await writer(
      api,
      (await data.admitCommitters(id, count: 1)).single,
    );
    await getIt<ClosureCase>().close(authorId: author.id, beaconId: id);
    expect(
      (await data.row(id))['status'],
      BeaconStatus.closed.smallintValue,
    );
    return (id, helper);
  }

  /// Moves the Request's latest status change [age] (a Postgres interval) into
  /// the past.
  Future<void> ageStatusChange(String id, String age) => api.oauth.query(
    'UPDATE public.beacon SET status_changed_at = now() - @age::text::interval '
    'WHERE id = @id',
    {'id': id, 'age': age},
  );

  /// One pass of a freshly started production worker, so that no cadence
  /// interval can skip a job.
  Future<void> runTaskWorker() async {
    final worker = await getIt.getAsync<TaskWorkerCase>();
    await worker.tick();
    await getIt.resetLazySingleton<TaskWorkerCase>();
  }

  /// Who has this Request in Archived.
  Future<Set<String>> archivedFor(String id) async => {
    for (final row in await api.oauth.query(
      'SELECT user_id FROM public.beacon_archived WHERE beacon_id = @id',
      {'id': id},
    ))
      row.single! as String,
  };
}
