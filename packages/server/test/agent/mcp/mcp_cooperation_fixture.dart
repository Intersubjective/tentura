import 'package:http/http.dart' as http;
import 'package:test/test.dart';

import 'package:tentura_server/domain/entity/agent_auth.dart';
import 'package:tentura_server/utils/id.dart';

import '../authorize/oauth_authorize_pg_fixture.dart' show authorizeScopes;
import '../posts/mcp_post_pg_fixture.dart' show app, registerPostTests;
import '../requests/mcp_request_draft_pg_fixture.dart' show readTextOf;
import '../requests/mcp_request_pg_fixture.dart';
import '../trust/mcp_trust_pg_fixture.dart';
import 'mcp_confirmation_pg_fixture.dart';
import 'mcp_cooperation_tools.dart';
import 'mcp_knowledge_pg_fixture.dart';
import 'mcp_people_read_pg_fixture.dart';
import 'mcp_transport_fixture.dart';

export 'package:tentura_server/utils/id.dart' show generateId;
export '../requests/mcp_request_draft_pg_fixture.dart' show readTextOf;
export '../requests/mcp_request_pg_fixture.dart' show expectApplied;
export 'mcp_confirmation_pg_fixture.dart'
    show expectConfirmationRequired, requireJsonMap;
export 'mcp_cooperation_tools.dart';
export 'mcp_people_read_pg_fixture.dart' show JsonObject, jsonRows;
export 'mcp_refusal_fixture.dart' show expectMcpRefusal;

// Fresh app-valid owner, real OAuth grants and production registry. Every
// suite gets its own database even when registered through parity/main.
Future<void> controlTests(
  String name,
  void Function(Controls Function()) tests,
) => registerPostTests(name, (fixture) {
  late Controls controls;
  setUp(() async {
    final data = fixture();
    final viewer = await KnowledgeViewer.create(
      data.mcp,
      data.owner,
      scopes: authorizeScopes,
    );
    controls = Controls(data, viewer);
    await data.privacy.setMode(controls.grant, AgentConfirmMode.negativeOnly);
  });
  tests(() => controls);
});

void expectInvalid(http.Response response) {
  expectMcpError(response, -32602);
  expect(response.body, isNot(contains('Unknown tool')), reason: response.body);
}

const notificationFields = '''
  accountId pushCategories emailCategories mutedInAppEventClasses
  quietHoursStart quietHoursEnd tzOffsetMinutes emailDigest statementReviewDigest snoozeUntil
  lockScreenSafe locale
''';

final class Controls {
  Controls(this.data, this.viewer);
  final RequestPgFixture data;
  final KnowledgeViewer viewer;
  String get owner => viewer.id;
  ConfirmationGrant get grant => (id: viewer.grant, token: viewer.token);
  TrustPeoplePgFixture get trust => TrustPeoplePgFixture(data.mcp, owner);
  PeopleReadPgFixture get people => PeopleReadPgFixture(data.mcp);
  Future<String> person(String name) => people.createUser(name);
  Future<KnowledgeViewer> asUser(String user, String scope) =>
      KnowledgeViewer.create(data.mcp, user, scopes: [scope]);

  Future<http.Response> write(
    String tool,
    JsonObject args, {
    String? operation,
    bool? confirm,
  }) => data.call(
    tool,
    operation ?? generateId('O'),
    args,
    asGrant: grant,
    confirm: confirm,
  );
  Future<JsonObject> read(String tool, [JsonObject args = const {}]) =>
      viewer.read(tool, args);
  Future<JsonObject> personal() async {
    final result = await read(settings);
    return {
      ...result,
      for (final field in ['displayName', 'bio', 'handle'])
        if (result.containsKey(field)) field: readTextOf(result[field]),
    };
  }

  Future<Object?> query(String selection, {String? user}) => app(
    data,
    user ?? owner,
    'query { $selection }',
    selection.split(RegExp('[ (]')).first,
  );
  Future<Object?> mutate(String selection, {String? user}) => app(
    data,
    user ?? owner,
    'mutation { $selection }',
    selection.split(RegExp('[ (]')).first,
  );

  /// An invitation whose card shows the owner's availability to a guest.
  Future<String> invitation() async =>
      requireJsonMap(
            await mutate('invitationCreate(addresseeName: "Guest") { id }'),
          )['id']!
          as String;

  /// The owner's availability as the app shows it to [guest], in the shape of
  /// the settings tool's `availability`.
  Future<JsonObject> appAvailability(String invitation, String guest) async {
    final card = requireJsonMap(
      await query(
        'invitationById(id: "$invitation") { issuer { id user_availability { is_limited resume_on } } }',
        user: guest,
      ),
    );
    final issuer = requireJsonMap(card['issuer']);
    expect(issuer['id'], owner);
    final shown = requireJsonMap(issuer['user_availability']);
    return {'isLimited': shown['is_limited'], 'resumeOn': shown['resume_on']};
  }

  Future<JsonObject> preferences() async => requireJsonMap(
    await query('notificationPreferences { $notificationFields }'),
  );
  Future<JsonObject> appPreferences(String fields) async => requireJsonMap(
    await mutate(
      'notificationPreferencesUpdate($fields) { $notificationFields }',
    ),
  );
  Future<void> appBlock(String target, {String? user, int mode = 0}) async {
    expect(
      await mutate(
        'userBlock(objectId: "$target", cascadeMode: $mode)',
        user: user,
      ),
      isTrue,
    );
  }

  Future<void> appUnblock(String target) async {
    expect(await mutate('userUnblock(objectId: "$target")'), isTrue);
  }

  Future<List<JsonObject>> appBlocks() async => [
    for (final row in jsonRows(
      await query(
        'myBlocks { blocked { id displayName } cascadeMode inheritedCount cascadeCapped cascadePending }',
      ),
    ))
      {
        ...requireJsonMap(row['blocked']),
        ...({...row}..remove('blocked')),
      },
  ];
  Future<List<JsonObject>> appInherited(String origin) async => jsonRows(
    await query('blockInherited(originId: "$origin") { id displayName }'),
  );
  Future<List<JsonObject>> blockItems(
    String tool, [
    JsonObject args = const {},
  ]) async => [
    for (final item in jsonRows((await read(tool, args))['items']))
      {...item, 'displayName': readTextOf(item['displayName'])},
  ];

  // Materialize the async cascade worker's result deterministically; the
  // direct intent, reads, promotion and subsequent release use live APIs.
  Future<({String origin, String keep, String release})> cascade({
    String? user,
  }) async {
    final origin = await person('Origin');
    final keep = await person('Keep');
    final release = await person('Release');
    await appBlock(origin, mode: 1, user: user);
    final args = {'owner': user ?? owner, 'origin': origin};
    for (final id in [keep, release]) {
      await data.mcp.oauth.query(
        '''
INSERT INTO public.user_block (blocker_id, blocked_id, origin_id)
VALUES (@owner, @id, @origin)
''',
        {...args, 'id': id},
      );
    }
    await data.mcp.oauth.query('''
UPDATE public.user_block_intent SET materialized_count=2, cascade_status=2
WHERE blocker_id=@owner AND blocked_id=@origin
''', args);
    return (origin: origin, keep: keep, release: release);
  }

  Future<JsonObject> blockState() async => {
    'blocks': await viewer.rows('user_block'),
    'intents': await viewer.rows('user_block_intent'),
    'votes': await viewer.rows('vote_user'),
    'notifications': await viewer.rows('notification_outbox'),
  };

  /// Every stored notification and its recipients and deliveries, whole rows.
  Future<JsonObject> notificationRows() async => {
    for (final table in [
      'notification_outbox',
      'attention_occurrence',
      'attention_occurrence_recipient',
      'attention_channel_delivery',
    ])
      table: await viewer.rows(table),
  };

  // Hasura's two Post menu mutations write this join table directly. This
  // fixture also works on pg shards without Docker; the Hasura round trip is
  // exercised separately with a user JWT.
  Future<void> seedPin(
    String post, {
    required bool pinned,
    String? user,
  }) => data.mcp.oauth.query(
    pinned
        ? 'INSERT INTO public.beacon_pinned (user_id, beacon_id) VALUES (@user, @post)'
        : 'DELETE FROM public.beacon_pinned WHERE user_id=@user AND beacon_id=@post',
    {'user': user ?? owner, 'post': post},
  );
}
