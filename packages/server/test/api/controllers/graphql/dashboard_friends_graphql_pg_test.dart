@Tags(['pg'])
library;

import 'dart:io';

import 'package:test/test.dart';
import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/env.dart';

import '../../../support/dashboard_results_pg_fixture.dart';
import '../../../support/field_events_pg_fixture.dart';

const _friends = r'''
query DashboardFriends($limit: Int, $continuation: String) {
  dashboardFriends(limit: $limit, continuation: $continuation) {
    people { personId displayName avatarImageId additionalCount
      representative { beaconId title authorId authorName authorImageId }
    }
    continuation
  }
}
''';
const _requests = r'''
query DashboardFriendRequests($personId: String!, $limit: Int, $continuation: String) {
  dashboardFriendRequests(personId: $personId, limit: $limit, continuation: $continuation) {
    requests { beaconId title authorId authorName authorImageId }
    continuation
  }
}
''';

Future<void> main() async {
  final f = DashboardResultsFixture();
  if (!await f.register('friends_wire')) return;
  setUpAll(() async {
    await f.sql('''
CREATE OR REPLACE FUNCTION public.person_visible_peers_symmetric(viewer_id text, ctx text)
RETURNS TABLE(peer_id text) LANGUAGE sql STABLE AS \$\$
 SELECT id FROM public."user" WHERE viewer_id = '$fieldViewer' AND id LIKE 'Uabbaaa%'
\$\$
''');
  });
  Future<void> seed(int n, int helpers) async {
    await f.field.beacon(resultId(n), forwarded: true);
    await f.field.pin(resultId(n));
    await f.sql('''
INSERT INTO public.beacon_participant (user_id,beacon_id,role,room_access,created_at)
SELECT id,'${resultId(n)}',2,3,'2026-03-01'::timestamptz + interval '$n minutes'
FROM public."user" WHERE id BETWEEN '${personId(1)}' AND '${personId(helpers)}'
''');
  }

  Future<Json> read({
    String? person,
    int? limit,
    String? cursor,
    String? token,
  }) async => (await f.post(
    person == null ? _friends : _requests,
    bearer: token ?? f.jwt,
    variables: {
      'personId': ?person,
      'limit': limit,
      'continuation': cursor,
    },
  )).data(person == null ? 'dashboardFriends' : 'dashboardFriendRequests');
  Json request(int i) => {
    'beaconId': resultId(i),
    'title': fieldTitle,
    'authorId': fieldAuthor,
    'authorName': 'Анна',
    'authorImageId': fieldAvatar['id'],
  };
  Json friend(int i, int n, int count) => {
    'personId': personId(i),
    'displayName': person(i)['displayName'],
    'avatarImageId': null,
    'additionalCount': count,
    'representative': request(n),
  };
  Future<List<Object?>> counts() async => (await f.field.db.execute('''
SELECT (SELECT count(*) FROM public.beacon_activity_event), (SELECT count(*) FROM public.dashboard_event_read), (SELECT count(*) FROM public.dashboard_event_snapshot), (SELECT count(*) FROM public.dashboard_read_operation)
''')).single;
  test('empty then one person even with graph activity disabled', () async {
    if (Platform.environment['FIELD_ACTIVITY_ENABLED'] != 'true') {
      expect(getIt<Env>().fieldActivityEnabled, isFalse);
    }
    expect(await read(), {'people': <Json>[], 'continuation': null});
    await seed(1, 1);
    expect(await read(), {
      'people': [friend(1, 1, 0)],
      'continuation': null,
    });
    expect(await read(person: personId(1)), {
      'requests': [request(1)],
      'continuation': null,
    });
  });
  test(
    'preview cap, both keysets and exact counts; no reads or events written',
    () async {
      await seed(1, 8);
      for (var n = 2; n <= 4; n++) {
        await seed(n, 1);
      }
      final before = await counts();
      final first = await read(limit: 50);
      expect(first.rows('people'), [
        friend(1, 4, 3),
        friend(2, 1, 0),
        friend(3, 1, 0),
      ]);
      final second = await read(limit: 2, cursor: first.next);
      expect(second.rows('people'), [friend(4, 1, 0), friend(5, 1, 0)]);
      expect(await read(cursor: second.next), {
        'people': [for (var i = 6; i <= 8; i++) friend(i, 1, 0)],
        'continuation': null,
      });
      final requests = await read(person: personId(1), limit: 2);
      expect(requests.rows('requests'), [request(4), request(3)]);
      expect(await read(person: personId(1), cursor: requests.next), {
        'requests': [request(2), request(1)],
        'continuation': null,
      });
      expect(await counts(), before);
      await f.field.block(personId(4), fieldViewer);
      await f.field.hide(resultId(2));
      expect((await read(limit: 1, cursor: first.next)).rows('people'), [
        friend(5, 1, 0),
      ]);
      expect(
        (await read(
          person: personId(1),
          cursor: requests.next,
        )).rows('requests'),
        [request(1)],
      );
      expect((await read(person: personId(4))).rows('requests'), isEmpty);
      final other = await f.field.strangerJwt();
      expect((await read(token: other)).rows('people'), isEmpty);
      expect(
        (await read(person: personId(1), token: other)).rows('requests'),
        isEmpty,
      );
      expect((await read(person: personId(57))).rows('requests'), isEmpty);
    },
  );
  test(
    'credentials, limits and cursors bound to viewer, query and person',
    () async {
      await seed(1, 5);
      await seed(2, 2);
      final other = await f.field.strangerJwt();
      final page = await read();
      final requests = await read(person: personId(1), limit: 1);
      for (final query in [_friends, _requests]) {
        Future<void> error(
          String? token,
          String code, {
          int? limit,
          String? cursor,
          String? id,
        }) async {
          final body = await f.post(
            query,
            bearer: token,
            variables: {
              if (query == _requests) 'personId': id ?? personId(1),
              'limit': limit,
              'continuation': cursor,
            },
          );
          expect((body['data'] as Json?)?.values.nonNulls ?? [], isEmpty);
          expect(
            '${(body.rows('errors').single['extensions']! as Json)['code']}',
            code,
            reason: '$body',
          );
        }

        await error(null, '1102');
        for (final n in [0, 51]) {
          await error(f.jwt, '1001', limit: n);
        }
        for (final bad in [
          ' ',
          'bad',
          'x' * 1025,
          if (query == _friends) requests.next else page.next,
        ]) {
          await error(f.jwt, '1001', cursor: bad);
        }
        await error(
          other,
          '1001',
          cursor: query == _friends ? page.next : requests.next,
        );
        if (query == _requests) {
          await error(f.jwt, '1001', cursor: requests.next, id: personId(2));
        }
      }
    },
  );
}
