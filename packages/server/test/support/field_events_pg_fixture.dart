import 'dart:convert';

import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/consts/beacon_activity_event_consts.dart';
import 'package:tentura_server/domain/use_case/session_case.dart';

import 'access_jwt_pg_harness.dart';
import 'disposable_pg_target.dart';
import 'pg_test_public_keys.dart';

const fieldViewer = AccessJwtPgHarness.accountId;
const fieldAuthor = 'Ufieldauthor1';
const fieldOther = 'Ufieldother01';
const fieldStranger = 'Ufeedface0001';
const fieldHelpers = ['Ufehelper0001', 'Ufehelper0002', 'Ufehelper0003'];
const fieldTitle = 'Собрать теплицу';
const fieldAvatar = {
  'id': 'c183d0c0-e02b-4333-a123-d1a000000001',
  'author_id': fieldAuthor,
  'hash': 'greenhouse',
  'width': 120,
  'height': 90,
};

// The same selection as the repository wire test. No client-supplied viewer.
const _query = '''
query ConstellationFieldEventsFetch {
  constellationFieldEvents {
    capped
    events {
      key type beaconId title occurredAt authorId authorName
      authorImage { id author_id hash width height }
    }
  }
}
''';

typedef FieldEventJson = Map<String, Object?>;
typedef FieldEventsPage = ({bool capped, List<FieldEventJson> events});

DateTime eventTime(FieldEventJson event) =>
    DateTime.parse(event['occurredAt']! as String).toUtc();

/// Use the public read for all assertions, including after domain mutations.
/// Only the peer set is stubbed; read grants, pins and blocks are real.
final class FieldEventsPgFixture {
  late final AccessJwtPgHarness api;
  late final String jwt;
  Connection get db => api.writer;

  Future<bool> register(String suite) async {
    final target = DisposablePgTarget.fromNamedEnvironment(
      envVarName: 'TENTURA_FIELD_EVENTS_${suite.toUpperCase()}_PG_TEST_DB',
      defaultNamePrefix: 'tentura_test_fe_$suite',
      useDevBindings: true,
    );
    final skip = await pgSkipReason(target);
    if (skip != null) {
      test('Postgres unavailable', () {}, skip: skip);
      return false;
    }
    setUpAll(() async {
      api = await AccessJwtPgHarness.start(target);
      jwt = (await api.issue()).jwt;
      for (final (index, id) in [
        fieldAuthor,
        fieldOther,
        fieldStranger,
        ...fieldHelpers,
      ].indexed) {
        final name = id == fieldAuthor ? 'Анна' : 'Мария $index';
        await db.execute('''
INSERT INTO public."user" (id, display_name, public_key)
VALUES ('$id', '$name', '${pgTestPublicKey('fe', index + 1)}')
''');
      }
      await db.execute('''
INSERT INTO public.image (id, author_id, hash, width, height)
VALUES ('${fieldAvatar['id']}', '$fieldAuthor', 'greenhouse', 120, 90)
''');
      await db.execute('''
UPDATE public."user" SET image_id = '${fieldAvatar['id']}' WHERE id = '$fieldAuthor'
''');
      await db.execute('''
CREATE OR REPLACE FUNCTION public.person_visible_peers_symmetric(viewer_id text, ctx text)
RETURNS TABLE(peer_id text) LANGUAGE sql STABLE AS \$\$
  SELECT '$fieldAuthor'::text WHERE viewer_id = '$fieldViewer'
\$\$
''');
    });
    setUp(() async {
      await db.execute(
        'TRUNCATE public.beacon, public.field_hidden, public.user_block CASCADE',
      );
    });
    return true;
  }

  Future<String> strangerJwt() async {
    final cookie = await getIt<SessionCase>().createSession(
      accountId: fieldStranger,
    );
    final response = await api.request(
      'POST',
      '/api/v2/session/access-token',
      cookie: cookie,
    );
    final body = jsonDecode(await response.readAsString()) as FieldEventJson;
    expect(body['subject'], fieldStranger);
    return body['access_token']! as String;
  }

  Future<FieldEventJson> post(String? token) async {
    final response = await api.request(
      'POST',
      '/api/v2/graphql',
      bearer: token,
      body: jsonEncode({
        'operationName': 'ConstellationFieldEventsFetch',
        'query': _query,
      }),
    );
    final body = await response.readAsString();
    expect(response.statusCode, 200, reason: body);
    return jsonDecode(body) as FieldEventJson;
  }

  Future<FieldEventsPage> read({String? token}) async =>
      decode(await post(token ?? jwt));

  FieldEventsPage decode(FieldEventJson body) {
    expect(
      body['errors'],
      isNull,
      reason: 'The viewer must be able to read constellationFieldEvents',
    );
    final data = body['data']! as FieldEventJson;
    final page = data['constellationFieldEvents']! as FieldEventJson;
    final events = (page['events']! as List).cast<FieldEventJson>();
    final keys = events.map((e) => e['key']).toList();
    expect(
      keys,
      everyElement(
        isA<String>().having((s) => s.trim(), 'event key', isNotEmpty),
      ),
    );
    expect(
      keys.toSet(),
      hasLength(events.length),
      reason: 'Each transition needs its own key',
    );
    return (events: events, capped: page['capped']! as bool);
  }

  Future<void> beacon(
    String id, {
    String author = fieldAuthor,
    String title = fieldTitle,
    int status = 0,
    bool published = true,
    String publicationTime = "now() - interval '9 days'",
    bool discoverable = true,
    bool forwarded = false,
  }) async {
    await db.execute('''
INSERT INTO public.beacon (id, user_id, title, description, status, is_discoverable, published_at, created_at)
VALUES ('$id', '$author', '$title', 'Garden', $status, $discoverable,
  ${published ? publicationTime : 'NULL'}, least(now() - interval '9 days', $publicationTime))
''');
    if (forwarded) await forward(id, author, fieldViewer);
  }

  Future<void> forward(String id, String author, String viewer) =>
      db.execute('''
INSERT INTO public.beacon_forward_edge (beacon_id, sender_id, recipient_id)
VALUES ('$id', '$author', '$viewer')
''');

  Future<void> block(String from, String to) => db.execute('''
INSERT INTO public.user_block (blocker_id, blocked_id, origin_id) VALUES ('$from', '$to', '$from')
''');

  Future<void> hide(String id) => db.execute('''
INSERT INTO public.field_hidden (viewer_id, target_kind, target_id) VALUES ('$fieldViewer', 0, '$id')
''');

  Future<void> pin(String id) => db.execute('''
INSERT INTO public.beacon_pinned (user_id, beacon_id) VALUES ('$fieldViewer', '$id')
''');

  Future<bool> readable(String id, [String viewer = fieldViewer]) async =>
      (await db.execute(
        "SELECT public.beacon_readable_ids('$viewer', ARRAY['$id'])",
      )).isNotEmpty;

  /// Backdate a public lifecycle row, independently of creation and edits.
  Future<DateTime> log(String id, {int to = 8, String at = 'now()'}) async {
    final reason = to == 8
        ? BeaconLifecycleChangeReason.enoughHelp
        : BeaconLifecycleChangeReason.directClose;
    final row = await db.execute('''
INSERT INTO public.beacon_activity_event (beacon_id, visibility, type, actor_id, diff, created_at)
SELECT id, ${BeaconActivityEventVisibilityBits.public}, ${BeaconActivityEventTypeBits.beaconLifecycleChanged}, user_id,
  jsonb_build_object('fromStatus', 0, 'toStatus', $to, 'fromState', 0, 'toState', $to, 'reason', '$reason'), $at
FROM public.beacon WHERE id = '$id' RETURNING created_at
''');
    return (row.single.single! as DateTime).toUtc();
  }
}
