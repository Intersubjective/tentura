@Tags(['pg'])
@Timeout(Duration(minutes: 3))
library;

import 'dart:convert';

import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

import 'package:tentura_server/consts/beacon_activity_event_consts.dart';
import 'package:tentura_server/domain/exception.dart';

import '../../../support/access_jwt_pg_harness.dart';
import '../../../support/disposable_pg_target.dart';

const _viewer = AccessJwtPgHarness.accountId;
const _author = 'Uacqauthor';

const _visible = 'Bacqvisible';
const _muted = 'Bacqmuted';
const _hidden = 'Bacqhidden';
const _draft = 'Bacqdraft';
const _unreadable = 'Bacqunreadable';
const _quiet = 'Bacqquiet';
const _unknown = 'Bacqunknown';

const _ineligible = [_muted, _hidden, _draft, _unreadable, _quiet, _unknown];

const _document = r'''
query ConstellationActivityFetch($ids: [String!]!, $replay: Boolean!) {
  constellationActivity(beaconIds: $ids, replay: $replay) {
    asOf
    events { personId beaconId slot }
  }
}
''';

/// `constellationActivity` over HTTP, with a signed access JWT, the production
/// schema and the real repository on Postgres. Only the visible-person set is
/// stubbed, so the suite needs no MeritRank.
Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_CONSTELLATION_ACTIVITY_GQL_TEST_DB',
    defaultNamePrefix: 'tentura_test_activity_gql',
    useDevBindings: true,
    fieldActivityEnabled: true,
  );
  final pgSkip = await pgSkipReason(target);
  if (pgSkip != null) {
    test('Postgres unavailable', () {}, skip: pgSkip);
    return;
  }

  late AccessJwtPgHarness harness;

  /// Start of the replay slot of the one event each object holds.
  late DateTime slot;

  // The tests share the viewer's read budgets: keep them under 10 replays.
  setUpAll(() async {
    harness = await AccessJwtPgHarness.start(target);
    final writer = harness.writer;
    Future<void> run(
      String sql, [
      Map<String, Object?> parameters = const {},
    ]) => writer.execute(Sql.named(sql), parameters: parameters);

    await run(
      '''
INSERT INTO public."user" (id, display_name, public_key)
VALUES (@id, 'Author', 'pk-activity-author')
''',
      {'id': _author},
    );
    await run('''
CREATE OR REPLACE FUNCTION public.person_visible_peers_symmetric(
  viewer_id text, ctx text
) RETURNS TABLE(peer_id text) LANGUAGE plpgsql STABLE AS \$\$
BEGIN
  RETURN QUERY SELECT '$_author'::text;
END;
\$\$
''');

    final at = DateTime.timestamp().subtract(const Duration(hours: 1));
    slot = DateTime.fromMicrosecondsSinceEpoch(
      at.microsecondsSinceEpoch -
          at.microsecondsSinceEpoch %
              const Duration(minutes: 15).inMicroseconds,
      isUtc: true,
    );

    for (final id in [_visible, _muted, _hidden, _draft, _unreadable, _quiet]) {
      await run(
        '''
INSERT INTO public.beacon
  (id, user_id, title, description, status, is_discoverable, published_at)
VALUES (@id, @author, 'Activity', '', @status, false,
        now() - interval '2 days')
''',
        {
          'id': id,
          // A draft is readable by its author only.
          'author': id == _draft ? _viewer : _author,
          'status': id == _draft ? 3 : 0,
        },
      );
      if (id != _draft && id != _unreadable) {
        // Older than the window: gives access and is no activity itself.
        await run(
          '''
INSERT INTO public.beacon_forward_edge
  (beacon_id, sender_id, recipient_id, created_at)
VALUES (@id, @author, @viewer, now() - interval '2 days')
''',
          {'id': id, 'author': _author, 'viewer': _viewer},
        );
      }
      if (id != _quiet) {
        await run(
          '''
INSERT INTO public.beacon_activity_event
  (beacon_id, visibility, type, actor_id, created_at)
VALUES (@id, @visibility, @type, @author, @at)
''',
          {
            'id': id,
            'visibility': BeaconActivityEventVisibilityBits.public,
            'type': BeaconActivityEventTypeBits.beaconPublished,
            'author': _author,
            'at': at,
          },
        );
      }
    }
    await run(
      '''
INSERT INTO public.notification_beacon_mute (account_id, beacon_id)
VALUES (@viewer, @id)
''',
      {'viewer': _viewer, 'id': _muted},
    );
    await run(
      '''
INSERT INTO public.field_hidden (viewer_id, target_kind, target_id)
VALUES (@viewer, 0, @id)
''',
      {'viewer': _viewer, 'id': _hidden},
    );
  });

  Future<Map<String, Object?>> post(
    List<String> ids, {
    String? jwt,
    bool replay = true,
  }) async {
    final response = await harness.request(
      'POST',
      '/api/v2/graphql',
      bearer: jwt,
      body: jsonEncode({
        'operationName': 'ConstellationActivityFetch',
        'query': _document,
        'variables': {'ids': ids, 'replay': replay},
      }),
    );
    final body = await response.readAsString();
    expect(response.statusCode, 200, reason: body);
    return jsonDecode(body) as Map<String, Object?>;
  }

  /// The answer of a request that must succeed.
  Future<Map<String, Object?>> answer(
    String jwt,
    List<String> ids, {
    bool replay = true,
  }) async {
    final body = await post(ids, jwt: jwt, replay: replay);
    expect(body['errors'], isNull, reason: '$body');
    final data = body['data']! as Map<String, Object?>;
    return data['constellationActivity']! as Map<String, Object?>;
  }

  Map<String, Object?> expectedEvent() => {
    'personId': _author,
    'beaconId': _visible,
    'slot': slot.toIso8601String(),
  };

  test('a signed-in viewer gets the server time and the event of a visible '
      'object, by replay only once it is old', () async {
    final jwt = (await harness.issue()).jwt;

    final replay = await answer(jwt, [_visible]);
    final asOf = replay['asOf']! as String;
    expect(asOf, endsWith('Z'));
    expect(DateTime.parse(asOf).isAfter(slot), isTrue);
    expect(replay['events'], [expectedEvent()]);

    final live = await answer(jwt, [_visible], replay: false);
    expect(live['events'], isEmpty);
  });

  test('muted, hidden, draft, unreadable, eventless and unknown ids all give '
      'no events and no error', () async {
    final jwt = (await harness.issue()).jwt;

    for (final id in _ineligible) {
      final result = await answer(jwt, [id]);
      expect(result['events'], isEmpty, reason: id);
    }

    final together = await answer(jwt, [_visible, ..._ineligible]);
    expect(together['events'], [expectedEvent()]);
  });

  test('a request without a token is refused', () async {
    final body = await post([_visible]);

    expect(body['data'], isNull, reason: '$body');
    final error = (body['errors']! as List).single as Map<String, Object?>;
    final extensions = error['extensions']! as Map<String, Object?>;
    expect(
      '${extensions['code']}',
      '${const UnauthorizedException().code.codeNumber}',
    );
  });
}
