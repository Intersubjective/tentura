@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';

import 'package:tentura_root/domain/entity/beacon_status.dart';

import '../trust/mcp_trust_pg_fixture.dart';
import 'mcp_fact_fixture.dart';

Future<List<JsonObject>> _app(KnowledgeViewer who, String fact) async =>
    jsonRows(
      await who.graph('BeaconFactCopyDestinations', '''
BeaconFactCopyDestinations(sourceFactCardId:"$fact") {id kind title isDraft expiresAt}
'''),
    );

Future<void> _compare(
  KnowledgeViewer who,
  String fact,
  List<JsonObject> app,
) async {
  Future<JsonObject> snapshot() async => {
    for (final table in [
      'beacon_fact_card',
      'beacon_room_message',
      'beacon_activity_event',
    ])
      table: await who.rows(table),
  };
  final before = await snapshot();
  final result = await who.read(factDestinations, {'fact_id': fact});
  expect(await snapshot(), before);
  expect(jsonRows(result['items']).length, lessThanOrEqualTo(100));
  expect(result['items'], [
    for (final row in app.take(100))
      {...row, 'title': readText(row['title']! as String)},
  ]);
}

Future<void> main() => McpPgFixture.register('fact_destinations', (fixture) {
  test(
    'app order includes writable Requests, Posts and own drafts only, with no outward effects',
    () async {
      final api = fixture();
      final source = await FactRoom.create(api);
      final fact = await source.pin('Meeting map');
      final who = await factReader(api, source.author);
      final allowed = [
        for (final draft in [true, false])
          for (final post in [false, true])
            await FactRoom.create(api, owner: who.id, draft: draft, post: post),
      ];
      final blocked = await FactRoom.create(api);
      await blocked.invite(user: who.id);
      await TrustPeoplePgFixture(api, blocked.author).seedBlock(who.id);
      final excluded = [
        source,
        blocked,
        await FactRoom.create(api, owner: who.id, status: BeaconStatus.closed),
        await FactRoom.create(api, owner: who.id, post: true, expired: true),
        await FactRoom.create(api, draft: true),
      ];
      final app = await _app(who, fact);
      final ids = app.map((r) => r['id']);
      expect(ids, unorderedEquals(allowed.map((r) => r.id)));
      for (final room in excluded) {
        expect(ids, isNot(contains(room.id)));
      }
      expect(
        app.where((r) => r['isDraft'] == true).map((r) => r['kind']),
        unorderedEquals([0, 1]),
      );
      await _compare(who, fact, app);
    },
  );
  test('only the first hundred writable destinations are returned', () async {
    final api = fixture();
    final source = await FactRoom.create(api);
    final fact = await source.pin('Shared map');
    final who = await factReader(api, source.author);
    for (var i = 0; i < 101; i++) {
      await FactRoom.create(api, owner: who.id);
    }
    final app = await _app(who, fact);
    expect(app.length, greaterThanOrEqualTo(100));
    await _compare(who, fact, app);
  });
  test(
    'hidden, removed and unknown sources produce identical destination refusals',
    () async {
      final room = await FactRoom.create(fixture());
      final who = await factReader(fixture(), await room.invite(member: false));
      final hidden = await room.pin('Confidential directions', visibility: 1);
      final removed = await room.pin('Withdrawn directions');
      await room.remove(removed);
      final missing = missingFact(hidden);
      final responses = [
        for (final id in [missing, hidden, removed])
          await who.call(factDestinations, {'fact_id': id}),
      ];
      for (final reply in responses) {
        refused(reply);
        expect(reply.bodyBytes, responses.first.bodyBytes);
        absent(reply.body, [room.id, hidden, removed, 'directions']);
      }
    },
  );
});
