import 'package:http/http.dart' as http;
import 'package:test/test.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/use_case/forward_case.dart';
import 'package:tentura_server/domain/use_case/user_block_case.dart';
import 'package:tentura_server/utils/id.dart';

import '../../support/forward_preapproval_pg_fixture.dart';
import '../grants/agent_grants_pg_fixture.dart';
import '../mcp/mcp_people_read_pg_fixture.dart';
import '../mcp/mcp_pg_fixture.dart';

export '../mcp/mcp_people_read_pg_fixture.dart'
    show JsonObject, jsonRows, readText, readToolOutput;

const treeTool = 'tentura_request_forward_tree';
const inboundTool = 'tentura_request_inbound_forwards';
const forwardReads = [treeTool, inboundTool];
const vanNote = 'Knows vans';

Future<void> forwardTests(
  String name,
  void Function(ForwardReads Function()) run,
) => registerGrantTests(name, (fixture) {
  late ForwardReads graph;
  setUpAll(() => PeopleReadPgFixture(fixture()).installForwardGraph());
  setUp(() async {
    graph = ForwardReads(fixture());
    await graph.seed();
  });
  run(() => graph);
}, lastInclusiveVersion: '0436');

// The same branches and statuses as the app's beacon_forward_tree_pg_test.
// Give each test its own Request, people (except the OAuth owner) and edges.
final class ForwardReads {
  ForwardReads(this.api) : people = PeopleReadPgFixture(api);

  final McpPgFixture api;
  final PeopleReadPgFixture people;
  final _tokens = <String, String>{};
  final names = <String, String>{grantOwner: 'Anna'};
  final anna = grantOwner;
  late final String id;
  late final String boris;
  late final String vera;
  late final String raf;
  late final String kim;
  late final String dima;
  late final String lena;
  late final String chris;
  late final String olga;
  late final String ab;
  late final String bv;
  late final String ar;
  late final String bk;
  late final String bd;
  late final String rl;
  late final String cancelled;
  final epoch = DateTime.utc(2025);
  DateTime get readAt => epoch.add(const Duration(minutes: 2));
  List<String> get live => [ab, bv, ar, bk, bd, rl];

  Future<String> person(String name) async {
    final user = await people.createUser(name);
    names[user] = name;
    return user;
  }

  Future<void> seed() async {
    final db = api.oauth;
    await db.query(
      'UPDATE public."user" SET display_name = @name WHERE id = @id',
      {'name': names[anna], 'id': anna},
    );
    final request = await ForwardShare.create(api);
    id = request.id;
    await db.query(
      'UPDATE public.beacon SET is_discoverable = true WHERE id = @id',
      {'id': id},
    );
    boris = await person('Boris');
    vera = await person('Vera');
    raf = await person('Raf');
    kim = await person('Kim');
    dima = await person('Dima');
    lena = await person('Lena');
    chris = await person('Chris');
    olga = await person('Olga');
    for (final peer in [boris, olga]) {
      await people.voteFor(anna, peer);
      await people.voteFor(peer, anna);
    }
    await getIt<ForwardCase>().forward(
      senderId: anna,
      beaconId: id,
      recipientIds: [boris],
      sharedNote: vanNote,
      sharedReasonSlugs: const ['transport'],
    );
    ab = (await request.edge(boris))['id']! as String;
    await db.query(
      'UPDATE public.beacon_forward_edge SET created_at = @at WHERE id = @edge',
      {'at': epoch, 'edge': ab},
    );
    // Insert out of order. Equal times straddle the first page boundary;
    // the later two branches deliberately sort before both ids.
    ar = await edge(anna, raf, 1, prefix: 'e');
    bv = await edge(boris, vera, 1, parent: ab, prefix: 'd');
    bd = await edge(boris, dima, 4, parent: ab, prefix: '2');
    bk = await edge(boris, kim, 3, parent: ab, prefix: '3');
    // Only historical deliveries carry reasons. Neither sending a new
    // forward nor editing its note can create these rows anymore.
    for (final (key, slug) in [
      (ab, 'transport'),
      (bk, 'transport'),
      (bk, 'pets'),
    ]) {
      await db.query(
        '''
INSERT INTO public.person_capability_event
  (id, subject_user_id, observer_user_id, tag_slug, source_type, forward_edge_id, beacon_id)
SELECT @event, recipient_id, sender_id, @slug, 1, id, beacon_id
FROM public.beacon_forward_edge WHERE id = @edge
''',
        {'event': generateId('CE'), 'slug': slug, 'edge': key},
      );
    }
    rl = await edge(raf, lena, 5, parent: ar, prefix: '1');
    cancelled = await edge(vera, chris, 6, parent: bv, cancelled: true);
    await getIt<ForwardCase>().cantHelp(beaconId: id, userId: dima);
    await db.query(
      'UPDATE public.beacon_forward_edge SET recipient_read_at = @read WHERE id = @edge',
      {'read': readAt, 'edge': bd},
    );
    await offer(vera);
    final params = {'request': id, 'helper': vera, 'author': anna};
    await db.query('''
INSERT INTO public.beacon_help_offer_coordination
  (offer_beacon_id, offer_user_id, author_user_id, response_type)
VALUES (@request, @helper, @author, 0)
''', params);
    await db.query(
      '''
INSERT INTO public.beacon_help_offer_admission_event
  (id, beacon_id, offer_user_id, actor_user_id, action)
VALUES (@event, @request, @helper, @author, 1)
''',
      {...params, 'event': generateId('E')},
    );
    await db.query(
      '''
INSERT INTO public.beacon_participant (beacon_id, user_id, role, status, room_access)
VALUES (@request, @helper, 2, 1, 3)
ON CONFLICT (beacon_id, user_id) DO UPDATE SET room_access = 3
''',
      {'request': id, 'helper': vera},
    );
  }

  Future<void> offer(String helper, {String? request}) => api.oauth.query(
    '''
INSERT INTO public.beacon_help_offer (beacon_id, user_id, status)
VALUES (@request, @helper, 0)
''',
    {'request': request ?? id, 'helper': helper},
  );

  Future<String> edge(
    String from,
    String to,
    int second, {
    String? parent,
    String? request,
    String prefix = 'a',
    bool cancelled = false,
    String note = '',
  }) async {
    final key = generateId('F').replaceRange(1, 2, prefix);
    await api.oauth.query(
      '''
INSERT INTO public.beacon_forward_edge
  (id, beacon_id, sender_id, recipient_id, parent_edge_id, created_at, cancelled_at, note)
VALUES (@key, @request, @sender, @recipient, @parent, @at, @cancelled, @note)
''',
      {
        'key': key,
        'request': request ?? id,
        'sender': from,
        'recipient': to,
        'parent': parent,
        'at': epoch.add(Duration(seconds: second)),
        'cancelled': cancelled ? readAt : null,
        'note': note,
      },
    );
    return key;
  }

  Future<void> cancel(String key) => api.oauth.query(
    'UPDATE public.beacon_forward_edge SET cancelled_at = now() WHERE id = @id',
    {'id': key},
  );

  Future<void> block(String from, String to) => getIt<UserBlockCase>().block(
    blockerId: from,
    blockedId: to,
    cascadeMode: 0,
  );

  Future<String> freshToken(String viewer) async {
    // The test OAuth client uses a fixed authorization state.
    await api.oauth.query('DELETE FROM public.oauth_authorize_tx');
    return people.token(viewer);
  }

  Future<String> token(String viewer) async =>
      _tokens[viewer] ??= await freshToken(viewer);

  Future<http.Response> call(
    String viewer,
    String tool, [
    JsonObject args = const {},
  ]) async => callPeopleReadTool(api, await token(viewer), tool, {
    'request_id': id,
    ...args,
  }).timeout(const Duration(seconds: 10));

  Future<JsonObject> read(
    String viewer,
    String tool, [
    JsonObject args = const {},
  ]) async => readToolOutput(await call(viewer, tool, args));

  Map<String, Object?> node(String user) => {
    'userId': user,
    'displayName': readText(names[user]!),
    'anonymousCount': 0,
  };

  void expectAbsent(http.Response response, Iterable<String> users) {
    for (final user in users) {
      expect(response.body, isNot(contains(user)));
      final name = names[user];
      if (name == null) fail('Missing fixture name for $user');
      expect(response.body, isNot(contains(name)));
    }
  }
}

JsonObject item(JsonObject page, String id) =>
    jsonRows(page['items']).singleWhere((edge) => edge['id'] == id);

DateTime instant(Object? value) => DateTime.parse(value! as String).toUtc();

Future<List<JsonObject>> walk(
  ForwardReads graph,
  String viewer,
  String tool, {
  required int size,
  required int count,
  String? request,
}) async {
  final rows = <JsonObject>[];
  String? cursor;
  final seen = <String>{};
  for (var start = 0; start < count; start += size) {
    final page = await graph.read(viewer, tool, {
      'request_id': ?request,
      'limit': size,
      'cursor': ?cursor,
    });
    final items = jsonRows(page['items']);
    expect(items, hasLength((count - start).clamp(0, size)));
    for (final row in items) {
      final key = row[tool == treeTool ? 'id' : 'edgeId']! as String;
      expect(seen.add(key), isTrue, reason: 'duplicate delivery $key');
    }
    rows.addAll(items);
    expect(page, contains('nextCursor'));
    cursor = page['nextCursor'] as String?;
    expect(cursor, rows.length < count ? isNotEmpty : isNull);
  }
  return rows;
}
