@Tags(['pg'])
library;

import 'package:test/test.dart';

import '../../agent/grants/agent_grants_pg_fixture.dart';
import '../../support/forward_preapproval_pg_fixture.dart';

void _expectUnflagged(Map<String, Object?> row) {
  expect(row, containsPair('preapproved_at', isNull));
  _expectUnusedHumanShare(row);
}

void _expectHumanApproval(Map<String, Object?> row) {
  expect(row, containsPair('preapproved_at', isA<DateTime>()));
  _expectUnusedHumanShare(row);
}

void _expectUnusedHumanShare(Map<String, Object?> row) {
  for (final field in [
    'preapproved_by_operation',
    'preapproval_consumed_at',
    'preapproval_revoked_at',
  ]) {
    expect(row, containsPair(field, isNull));
  }
}

Future<void> main() => registerGrantTests('forward_preapproval', (fixture) {
  late ForwardShare share;
  late String user;

  setUp(() async {
    share = await ForwardShare.create(fixture());
    user = await share.recipient();
  });

  test('the author can pre-approve a new share without an agent', () async {
    await share.forward(user, preapprove: true);
    final edge = await share.edge(user);
    _expectHumanApproval(edge);
    expect(edge['cancelled_at'], isNull);
  });

  test('re-sharing upgrades the original active edge in place', () async {
    await share.forward(user);
    final before = await share.edge(user);
    await share.forward(user, preapprove: true, reshare: true);
    _expectUnflagged(before);
    final after = await share.edge(user);
    expect(after['id'], before['id']);
    expect(after['cancelled_at'], isNull);
    _expectHumanApproval(after);
  });

  test('a forwarder can share but cannot pre-approve a recipient', () async {
    await share.forward(user);
    final jwt = await fixture().humanJwt(user: user);
    final peer = await share.recipient(sender: user);
    // A schema validation error must not count as a policy refusal.
    final control = await ForwardShare.create(fixture());
    await control.forward(user, preapprove: true);
    _expectHumanApproval(await control.edge(user));

    final attempt = share.forwardDocument(peer, preapprove: true);
    await fixture().expectMutationRefused(jwt, attempt);
    await share.forward(peer, jwt: jwt);
    await fixture().expectMutationRefused(jwt, attempt);
    final rows = await fixture().oauth.query(
      '''
SELECT recipient_id, preapproved_at FROM public.beacon_forward_edge
WHERE beacon_id = @id
''',
      {'id': share.id},
    );
    expect(
      rows.map((row) => row.toList()),
      unorderedEquals([
        [user, null],
        [peer, null],
      ]),
    );
  });

  test('re-sharing upgrades the same pending phantom share', () async {
    final person = await share.phantom();
    Future<void> send({required bool preapprove}) async {
      final link = await fixture().graphqlSuccess(share.authorJwt, '''
mutation {
  beaconForwardToPhantom(beaconId: "${share.id}", phantomId: "$person"
    ${preapprove ? 'preapprove: true' : ''})
}
''', 'beaconForwardToPhantom');
      expect(link, startsWith('/invite/'));
    }

    Future<Map<String, Object?>> pending() async {
      final rows = await fixture().oauth.query(
        '''
SELECT * FROM public.phantom_pending_forward
WHERE beacon_id = @id AND phantom_id = @person
''',
        {'id': share.id, 'person': person},
      );
      expect(rows, hasLength(1));
      final row = rows.single.toColumnMap();
      expect(row['state'], 'pending');
      return row;
    }

    await send(preapprove: false);
    final before = await pending();
    await send(preapprove: true);
    _expectUnflagged(before);
    final after = await pending();
    expect(after['id'], before['id']);
    _expectHumanApproval(after);
  });

  test(
    'pre-approving an active offer admits and consumes in one transaction',
    () async {
      await share.forward(user);
      await share.offer(user);
      await share.expectOffer(user, admitted: false);

      // Observe top-level transaction IDs, including writes inside savepoints.
      final db = fixture().oauth;
      _expectUnflagged(await share.edge(user));
      await db.query('CREATE TABLE approval_writes (kind text, tx xid8)');
      addTearDown(() async {
        await db.query('DROP FUNCTION IF EXISTS observe_approval() CASCADE');
        await db.query('DROP TABLE approval_writes');
      });
      await db.query(r'''
CREATE FUNCTION observe_approval() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  INSERT INTO approval_writes VALUES (TG_ARGV[0], pg_current_xact_id());
  RETURN NEW;
END $$
''');
      for (final (kind, column) in [
        ('approve', 'preapproved_at'),
        ('consume', 'preapproval_consumed_at'),
      ]) {
        await db.query('''
CREATE TRIGGER observe_$kind AFTER UPDATE ON public.beacon_forward_edge
FOR EACH ROW WHEN (OLD.$column IS NULL AND NEW.$column IS NOT NULL)
EXECUTE FUNCTION observe_approval('$kind')
''');
      }
      await db.query('''
CREATE TRIGGER observe_admit AFTER INSERT ON public.beacon_help_offer_admission_event
FOR EACH ROW EXECUTE FUNCTION observe_approval('admit')
''');
      await share.forward(user, preapprove: true, reshare: true);
      await share.expectOffer(user, admitted: true);
      final edge = await share.edge(user);
      expect(edge['preapproved_at'], isA<DateTime>());
      expect(edge['preapproval_consumed_at'], isA<DateTime>());
      expect(edge['preapproval_revoked_at'], isNull);
      final writes = await db.query(
        'SELECT kind, tx::text FROM approval_writes',
      );
      expect(
        writes.map((row) => row[0]),
        unorderedEquals(['approve', 'consume', 'admit']),
      );
      expect(writes.map((row) => row[1]).toSet(), hasLength(1));
    },
  );

  test('only the author can revoke and the share stays active', () async {
    await share.forward(user, preapprove: true);
    final before = await share.edge(user);
    _expectHumanApproval(before);
    final edgeId = before['id']! as String;
    final denied = await fixture().graphqlBody(
      await fixture().humanJwt(user: user),
      share.revokeDocument(edgeId),
    );
    if (denied['errors'] == null) {
      expect(
        denied['data'],
        containsPair('beaconForwardPreapprovalRevoke', false),
      );
    } else {
      expectMutationRefusedBody(denied);
    }
    expect(await share.edge(user), before);
    await share.revoke(edgeId);
    final after = await share.edge(user);
    expect(after['id'], edgeId);
    expect(after['preapproved_at'], before['preapproved_at']);
    expect(after['preapproval_revoked_at'], isA<DateTime>());
    expect(after['preapproval_consumed_at'], isNull);
    expect(after['cancelled_at'], isNull);
  });

  test('after human revocation a later offer remains pending', () async {
    await share.forward(user, preapprove: true);
    final edge = await share.edge(user);
    _expectHumanApproval(edge);
    await share.revoke(edge['id']! as String);
    await share.offer(user);
    await share.expectOffer(user, admitted: false);
    final after = await share.edge(user);
    expect(after['preapproval_revoked_at'], isA<DateTime>());
    expect(after['preapproval_consumed_at'], isNull);
  });

  test('cancelling an unread share also revokes unused approval', () async {
    await share.forward(user, preapprove: true);
    final edge = await share.edge(user);
    _expectHumanApproval(edge);
    await fixture().expectMutationSuccess(
      share.authorJwt,
      'mutation { beaconForwardCancel(id: "${edge['id']}") }',
      'beaconForwardCancel',
    );
    final after = await share.edge(user);
    expect(after['id'], edge['id']);
    expect(after['cancelled_at'], isA<DateTime>());
    expect(after['preapproval_revoked_at'], isA<DateTime>());
    expect(after['preapproval_consumed_at'], isNull);
  });
});
