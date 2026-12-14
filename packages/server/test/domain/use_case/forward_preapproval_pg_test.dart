@Tags(['pg'])
library;

import 'package:test/test.dart';

import 'package:tentura_root/domain/entity/beacon_status.dart';
import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/consts/beacon_room_consts.dart';
import 'package:tentura_server/domain/entity/account_credential_entity.dart';
import 'package:tentura_server/domain/entity/help_offer_admission_event.dart';
import 'package:tentura_server/domain/entity/help_offer_entity.dart';
import 'package:tentura_server/domain/entity/phantom_pending_forward.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/port/owner_graph_transaction_port.dart';
import 'package:tentura_server/domain/port/phantom_merge_repository_port.dart';
import 'package:tentura_server/domain/port/phantom_pending_forward_repository_port.dart';
import 'package:tentura_server/domain/use_case/closure_case.dart';
import 'package:tentura_server/domain/use_case/coordination_case.dart';
import 'package:tentura_server/domain/use_case/credential_auth_case.dart';
import 'package:tentura_server/domain/use_case/help_offer_case.dart';
import 'package:tentura_server/domain/use_case/phantom_forward_delivery_case.dart';
import 'package:tentura_server/domain/use_case/phantom_merge_case.dart';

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

  Future<void> observeApprovalWrites() async {
    // Observe top-level transaction IDs, including writes inside savepoints.
    final db = fixture().oauth;
    await db.query(
      'CREATE TABLE approval_writes (kind text, tx xid8, actor text)',
    );
    addTearDown(() async {
      await db.query('DROP FUNCTION IF EXISTS observe_approval() CASCADE');
      await db.query('DROP TABLE approval_writes');
    });
    await db.query(r'''
CREATE FUNCTION observe_approval() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  INSERT INTO approval_writes VALUES
    (TG_ARGV[0], pg_current_xact_id(), current_setting('tentura.mutating_user_id', true));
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
  }

  Future<({String person, String code})> sendToPhantom({
    bool preapprove = true,
  }) async {
    final person = await share.phantom();
    final link = await fixture().graphqlSuccess(share.authorJwt, '''
mutation {
  beaconForwardToPhantom(beaconId: "${share.id}", phantomId: "$person"
    ${preapprove ? 'preapprove: true' : ''})
}
''', 'beaconForwardToPhantom');
    expect(link, startsWith('/invite/'));
    return (person: person, code: Uri.parse(link! as String).pathSegments.last);
  }

  Future<PhantomForwardClaim> mergeIntoRecipient(String person) async {
    // Stop at the same committed claim as an invite merge, before delivery.
    final claims = await getIt<OwnerGraphTransactionPort>().run(
      {grantOwner},
      grantOwner,
      (scope) async {
        final merges = getIt<PhantomMergeRepositoryPort>();
        final target = (
          ownerId: grantOwner,
          phantomId: person,
          userId: user,
        );
        final entry = await merges.lockEntry(scope, target);
        final mergeId = await merges.merge(
          scope,
          target,
          origin: PhantomMergeOrigin.inviteExisting,
          displayName: entry!.displayName,
        );
        return getIt<PhantomPendingForwardRepositoryPort>().assignForMerge(
          scope,
          phantomId: person,
          senderId: grantOwner,
          mergeId: mergeId,
          recipientId: user,
          source: PhantomForwardDeliverySource.inviteClaim,
        );
      },
    );
    return claims.single;
  }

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

      _expectUnflagged(await share.edge(user));
      final db = fixture().oauth;
      await observeApprovalWrites();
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

  group('Phantom share pre-approval', () {
    Future<String> signUpAndRunWorker(String code) async {
      final account = await getIt<CredentialAuthCase>().resolveOrCreate(
        type: CredentialType.emailOtp,
        identifier: 'join-$code@example.test',
        displayName: 'New helper',
        inviteId: code,
      );
      expect(account.isNewAccount, isTrue);
      await getIt<PhantomMergeCase>().runDue(
        leaseOwner: 'invite-delivery',
        clock: DateTime.timestamp,
      );
      return account.accountId;
    }

    Future<Map<String, Object?>> pending(String person) async {
      final rows = await fixture().oauth.query(
        '''
SELECT * FROM public.phantom_pending_forward
WHERE beacon_id = @id AND sender_id = @author AND phantom_id = @person
''',
        {'id': share.id, 'author': grantOwner, 'person': person},
      );
      return rows.single.toColumnMap();
    }

    Future<Map<String, Object?>> delivered(String person, String helper) async {
      final row = await pending(person);
      expect(row['state'], 'delivered');
      expect(row['recipient_id'], helper);
      final edge = await share.edge(helper);
      expect(edge['cancelled_at'], isNull);
      expect(row['forward_edge_id'], edge['id']);
      return edge;
    }

    test('signup carries the approval until the new helper offers', () async {
      final invite = await sendToPhantom();
      final saved = await pending(invite.person);
      _expectHumanApproval(saved);
      final helper = await signUpAndRunWorker(invite.code);
      final edge = await delivered(invite.person, helper);
      _expectHumanApproval(edge);
      expect(edge['preapproved_at'], saved['preapproved_at']);

      await share.offer(helper);
      await share.expectOffer(helper, admitted: true, admissionActor: helper);
      final spent = await share.edge(helper);
      expect(spent['id'], edge['id']);
      expect(spent['preapproval_consumed_at'], isA<DateTime>());
    });

    test('delivery upgrades an existing edge without an offer', () async {
      await share.forward(user);
      final original = await share.edge(user);
      _expectUnflagged(original);
      final invite = await sendToPhantom();
      final claim = await mergeIntoRecipient(invite.person);
      await getIt<PhantomForwardDeliveryCase>().deliver([claim]);
      final edge = await delivered(invite.person, user);
      expect(edge['id'], original['id']);
      _expectHumanApproval(edge);
    });

    for (final existing in [false, true]) {
      test(
        'delivery on ${existing ? 'an existing' : 'a new'} edge admits an earlier offer atomically',
        () async {
          String? originalId;
          if (existing) {
            await share.forward(user);
            final original = await share.edge(user);
            _expectUnflagged(original);
            originalId = original['id']! as String;
          }
          final invite = await sendToPhantom();
          final claim = await mergeIntoRecipient(invite.person);
          await share.offer(user);
          await share.expectOffer(user, admitted: false);
          await observeApprovalWrites();
          final db = fixture().oauth;
          // A new edge can carry the approval at INSERT or be upgraded
          // immediately afterwards. Count both forms of the same write.
          for (final (kind, column) in [
            ('approve', 'preapproved_at'),
            ('consume', 'preapproval_consumed_at'),
          ]) {
            await db.query('''
CREATE TRIGGER observe_initial_$kind AFTER INSERT ON public.beacon_forward_edge
FOR EACH ROW WHEN (NEW.$column IS NOT NULL)
EXECUTE FUNCTION observe_approval('$kind')
''');
          }
          await db.query('''
CREATE TRIGGER observe_delivery AFTER UPDATE ON public.phantom_pending_forward
FOR EACH ROW WHEN (OLD.state = 'claimed' AND NEW.state = 'delivered')
EXECUTE FUNCTION observe_approval('deliver')
''');
          await getIt<PhantomForwardDeliveryCase>().deliver([claim]);
          final edge = await delivered(invite.person, user);
          if (existing) expect(edge['id'], originalId);
          expect(edge['preapproved_at'], isA<DateTime>());
          expect(edge['preapproval_consumed_at'], isA<DateTime>());
          expect(edge['preapproval_revoked_at'], isNull);
          await share.expectOffer(user, admitted: true);
          final writes = await db.query(
            'SELECT kind, tx::text FROM approval_writes',
          );
          expect(
            writes.map((row) => row[0]),
            unorderedEquals(['approve', 'admit', 'consume', 'deliver']),
          );
          expect(writes.map((row) => row[1]).toSet(), hasLength(1));
        },
      );
    }

    test('ordinary delivery leaves an earlier offer pending', () async {
      final invite = await sendToPhantom(preapprove: false);
      final claim = await mergeIntoRecipient(invite.person);
      await share.offer(user);
      await share.expectOffer(user, admitted: false);
      await getIt<PhantomForwardDeliveryCase>().deliver([claim]);
      _expectUnflagged(await delivered(invite.person, user));
      await share.expectOffer(user, admitted: false);
    });

    test('a closed Request lapses without preventing signup', () async {
      final invite = await sendToPhantom();
      _expectHumanApproval(await pending(invite.person));
      await getIt<ClosureCase>().close(
        authorId: grantOwner,
        beaconId: share.id,
      );
      final helper = await signUpAndRunWorker(invite.code);
      final row = await pending(invite.person);
      expect(row['state'], 'lapsed');
      expect(row['recipient_id'], helper);
      expect(row['merge_id'], isNotNull);
      expect(row['forward_edge_id'], isNull);
      expect(row['preapproval_consumed_at'], isNull);
      final rows = await fixture().oauth.query(
        '''
SELECT u.id, b.status,
  EXISTS (SELECT 1 FROM public.beacon_help_offer o
          WHERE o.beacon_id = b.id AND o.user_id = u.id),
  EXISTS (SELECT 1 FROM public.beacon_participant p
          WHERE p.beacon_id = b.id AND p.user_id = u.id AND p.room_access = @admitted),
  EXISTS (SELECT 1 FROM public.beacon_help_offer_admission_event a
          WHERE a.beacon_id = b.id AND a.offer_user_id = u.id),
  EXISTS (SELECT 1 FROM public.beacon_forward_edge e
          WHERE e.beacon_id = b.id AND e.recipient_id = u.id)
FROM public."user" u CROSS JOIN public.beacon b
WHERE u.id = @helper AND b.id = @id
''',
        {'id': share.id, 'helper': helper, 'admitted': RoomAccessBits.admitted},
      );
      expect(rows.single.toList(), [
        helper,
        BeaconStatus.closed.smallintValue,
        false,
        false,
        false,
        false,
      ]);
      // A real session and an unrelated mutation still work for the joiner.
      final created = await fixture().graphqlSuccess(
        await fixture().humanJwt(user: helper),
        'mutation { phantomCreate(name: "Neighbour") }',
        'phantomCreate',
      );
      expect(
        created,
        isA<String>().having((id) => id, 'person id', isNotEmpty),
      );
    });

    test('two merges preserve the first and only admission', () async {
      final first = await sendToPhantom();
      final second = await sendToPhantom();
      expect(second.person, isNot(first.person));
      _expectHumanApproval(await pending(first.person));
      _expectHumanApproval(await pending(second.person));
      final delivery = getIt<PhantomForwardDeliveryCase>();
      await delivery.deliver([await mergeIntoRecipient(first.person)]);
      _expectHumanApproval(await delivered(first.person, user));
      await share.offer(user);
      await share.expectOffer(user, admitted: true, admissionActor: user);
      final spent = await share.edge(user);
      expect(spent['preapproval_consumed_at'], isA<DateTime>());

      await delivery.deliver([await mergeIntoRecipient(second.person)]);
      final edge = await delivered(second.person, user);
      expect(edge['id'], spent['id']);
      expect(edge['preapproval_consumed_at'], spent['preapproval_consumed_at']);
      expect(edge['preapproval_revoked_at'], isNull);
      await share.expectOffer(user, admitted: true, admissionActor: user);

      // Count effects independently: an active offer alone is not admission,
      // and the same membership could hide a second acceptance event.
      final counts = await fixture().oauth.query(
        '''
SELECT (SELECT count(*) FROM public.beacon_forward_edge
        WHERE beacon_id = @id AND sender_id = @author AND recipient_id = @user
          AND cancelled_at IS NULL) AS active_edges,
       (SELECT count(*) FROM public.beacon_help_offer o
        JOIN public.beacon_participant p USING (beacon_id, user_id)
        WHERE o.beacon_id = @id AND o.user_id = @user
          AND o.status = 0 AND p.room_access = @admitted) AS admitted_offers,
       (SELECT count(*) FROM public.beacon_help_offer_admission_event
        WHERE beacon_id = @id AND offer_user_id = @user
          AND action = @accept) AS acceptances
''',
        {
          'id': share.id,
          'author': grantOwner,
          'user': user,
          'admitted': RoomAccessBits.admitted,
          'accept': HelpOfferAdmissionAction.accept.smallintValue,
        },
      );
      expect(counts.single.toColumnMap(), {
        'active_edges': 1,
        'admitted_offers': 1,
        'acceptances': 1,
      });
    });
  });

  group('Request offer pre-approval', () {
    Future<void> changeStatus(BeaconStatus status) async {
      final result = await getIt<CoordinationCase>().setBeaconStatus(
        beaconId: share.id,
        authorUserId: grantOwner,
        status: status.smallintValue,
      );
      expect(result.status, status.smallintValue);
    }

    Future<void> accept(String helper) async {
      await getIt<CoordinationCase>().acceptHelpOffer(
        beaconId: share.id,
        offerUserId: helper,
        actorUserId: grantOwner,
      );
    }

    Future<void> expectBackup(String helper) async {
      await share.expectOffer(helper, admitted: false);
      final rows = await fixture().oauth.query(
        '''
SELECT offer_kind FROM public.beacon_help_offer
WHERE beacon_id = @id AND user_id = @user
''',
        {'id': share.id, 'user': helper},
      );
      expect(rows.single.single, HelpOfferKind.backup);
      final edge = await share.edge(helper);
      _expectHumanApproval(edge);
      expect(edge['cancelled_at'], isNull);
    }

    Future<void> expectAdmitted() async {
      final edge = await share.edge(user);
      expect(edge['preapproved_at'], isA<DateTime>());
      expect(edge['preapproval_consumed_at'], isA<DateTime>());
      expect(edge['preapproval_revoked_at'], isNull);
      final rows = await fixture().oauth.query(
        '''
SELECT o.status, o.offer_kind, p.room_access, c.author_user_id, c.response_type,
       a.action, a.actor_user_id
FROM public.beacon_help_offer o
JOIN public.beacon_participant p USING (beacon_id, user_id)
JOIN public.beacon_help_offer_coordination c
  ON c.offer_beacon_id = o.beacon_id AND c.offer_user_id = o.user_id
JOIN public.beacon_help_offer_admission_event a
  ON a.beacon_id = o.beacon_id AND a.offer_user_id = o.user_id
WHERE o.beacon_id = @id AND o.user_id = @user
''',
        {'id': share.id, 'user': user},
      );
      expect(rows, hasLength(1));
      expect(rows.single.toList(), [
        0,
        HelpOfferKind.normal,
        RoomAccessBits.admitted,
        grantOwner,
        0,
        1,
        user,
      ], reason: 'The author confirms; the offering helper acts');
    }

    test(
      'a delivered approval admits in the helper transaction without an author obligation',
      () async {
        await share.forward(user, preapprove: true);
        _expectHumanApproval(await share.edge(user));
        final db = fixture().oauth;
        await observeApprovalWrites();
        // A new offer inserts once; stake-state updates are not new offers.
        await db.query('''
CREATE TRIGGER observe_offer AFTER INSERT ON public.beacon_help_offer
FOR EACH ROW EXECUTE FUNCTION observe_approval('offer')
''');
        await share.offer(user);
        final writes = await db.query(
          'SELECT kind, tx::text, actor FROM approval_writes',
        );
        expect(
          writes.map((row) => row[0]),
          unorderedEquals(['offer', 'admit', 'consume']),
        );
        expect(writes.map((row) => row[1]).toSet(), hasLength(1));
        expect(writes.map((row) => row[2]), everyElement(user));
        final obligations = await db.query(
          '''
SELECT o.id FROM public.attention_occurrence o
JOIN public.attention_occurrence_recipient r ON r.occurrence_id = o.id
WHERE o.event_type = 'helpOfferSubmitted' AND r.account_id = @author
  AND o.immutable_payload->>'beaconId' = @id
''',
          {'id': share.id, 'author': grantOwner},
        );
        expect(
          obligations,
          isEmpty,
          reason: 'Not even an already settled submission',
        );
        await expectAdmitted();
      },
    );

    test(
      'withdrawal leaves a later offer pending against the spent approval',
      () async {
        await share.forward(user, preapprove: true);
        await share.offer(user);
        final spent = await share.edge(user);
        final consumed = spent['preapproval_consumed_at'];
        expect(consumed, isA<DateTime>());
        expect(spent['preapproval_revoked_at'], isNull);
        await getIt<HelpOfferCase>().withdraw(
          beaconId: share.id,
          userId: user,
          withdrawReason: 'cannot_do_it',
        );
        await share.offer(user);
        final rows = await fixture().oauth.query(
          '''
SELECT o.status, o.offer_kind, p.room_access, c.response_type,
       a.action, a.actor_user_id
FROM public.beacon_help_offer o
JOIN public.beacon_participant p USING (beacon_id, user_id)
LEFT JOIN public.beacon_help_offer_coordination c
  ON c.offer_beacon_id = o.beacon_id AND c.offer_user_id = o.user_id
JOIN public.beacon_help_offer_admission_event a
  ON a.beacon_id = o.beacon_id AND a.offer_user_id = o.user_id
WHERE o.beacon_id = @id AND o.user_id = @user
''',
          {'id': share.id, 'user': user},
        );
        expect(rows.single.toList(), [
          0,
          HelpOfferKind.normal,
          RoomAccessBits.none,
          null,
          1, // The single historical accept, not a second decision.
          user,
        ]);
        final after = await share.edge(user);
        expect(after['preapproval_consumed_at'], consumed);
        expect(after['preapproval_revoked_at'], isNull);
      },
    );

    test(
      'closing and reopening preserves an unused author confirmation',
      () async {
        await share.forward(user, preapprove: true);
        final before = await share.edge(user);
        // Three active helpers open a reopenable review rather than settling
        // immediately. The recipient of the unspent share is not one of them.
        for (var i = 0; i < 3; i++) {
          final member = await share.recipient();
          await share.forward(member);
          await share.offer(member);
          await accept(member);
        }
        final closure = getIt<ClosureCase>();
        await closure.close(authorId: grantOwner, beaconId: share.id);
        final closed = await fixture().oauth.query(
          'SELECT status FROM public.beacon WHERE id = @id',
          {'id': share.id},
        );
        expect(closed.single.single, BeaconStatus.reviewOpen.smallintValue);
        await closure.reopen(
          authorId: grantOwner,
          beaconId: share.id,
          expectedEpoch: 1,
        );
        final after = await share.edge(user);
        _expectHumanApproval(after);
        expect(after['id'], before['id']);
        expect(after['preapproved_at'], before['preapproved_at']);
        await share.offer(user);
        await expectAdmitted();
      },
    );

    test('cancelling the share leaves a later offer pending', () async {
      await share.forward(user, preapprove: true);
      final edge = await share.edge(user);
      _expectHumanApproval(edge);
      await fixture().expectMutationSuccess(
        share.authorJwt,
        'mutation { beaconForwardCancel(id: "${edge['id']}") }',
        'beaconForwardCancel',
      );
      await share.offer(user);
      await share.expectOffer(user, admitted: false);
      final after = await share.edge(user);
      expect(after['cancelled_at'], isA<DateTime>());
      expect(after['preapproval_revoked_at'], isA<DateTime>());
      expect(after['preapproval_consumed_at'], isNull);
    });

    test('a forwarder cannot supply the author confirmation', () async {
      await share.forward(user);
      final peer = await share.recipient(sender: user);
      await share.forward(peer, jwt: await fixture().humanJwt(user: user));
      final db = fixture().oauth;
      final edge = await db.query(
        '''
UPDATE public.beacon_forward_edge SET preapproved_at = now()
WHERE beacon_id = @id AND sender_id = @sender AND recipient_id = @peer
RETURNING id
''',
        {'id': share.id, 'sender': user, 'peer': peer},
      );
      await share.offer(peer);
      await share.expectOffer(peer, admitted: false);
      final after = await db.query(
        'SELECT * FROM public.beacon_forward_edge WHERE id = @edge',
        {'edge': edge.single.single},
      );
      final forwarderEdge = after.single.toColumnMap();
      expect(forwarderEdge, containsPair('preapproved_at', isA<DateTime>()));
      expect(forwarderEdge, containsPair('preapproved_by_operation', isNull));
      expect(forwarderEdge, containsPair('preapproval_consumed_at', isNull));
      expect(forwarderEdge, containsPair('preapproval_revoked_at', isNull));
      expect(forwarderEdge, containsPair('cancelled_at', isNull));
    });

    for (final authorBlocks in [true, false]) {
      test(
        '${authorBlocks ? 'author blocking helper' : 'helper blocking author'} prevents admission without consuming',
        () async {
          await share.forward(user, preapprove: true);
          final db = fixture().oauth;
          await db.query(
            '''
INSERT INTO public.user_block (blocker_id, blocked_id, origin_id)
VALUES (@blocker, @blocked, @blocked)
''',
            {
              'blocker': authorBlocks ? grantOwner : user,
              'blocked': authorBlocks ? user : grantOwner,
            },
          );
          try {
            await getIt<HelpOfferCase>().offerHelp(
              beaconId: share.id,
              userId: user,
            );
            await share.expectOffer(user, admitted: false);
          } on UnauthorizedException {
            // Content access can refuse the offer before the admission check.
          }
          final rows = await db.query(
            '''
SELECT count(*) FROM public.beacon_help_offer_admission_event WHERE beacon_id = @id
UNION ALL
SELECT count(*) FROM public.beacon_participant
WHERE beacon_id = @id AND user_id = @user AND room_access = @admitted
''',
            {'id': share.id, 'user': user, 'admitted': RoomAccessBits.admitted},
          );
          expect(rows.map((r) => r.single), [0, 0]);
          _expectHumanApproval(await share.edge(user));
        },
      );
    }

    test(
      'Enough help keeps an offer after a pre-approved share as a backup',
      () async {
        await changeStatus(BeaconStatus.enoughHelp);
        await share.forward(user, preapprove: true);
        await share.offer(user);
        await expectBackup(user);
      },
    );

    test(
      'Enough help keeps an active backup pending when the author pre-approves it',
      () async {
        await changeStatus(BeaconStatus.enoughHelp);
        await share.offer(user);
        await share.forward(user, preapprove: true);
        await expectBackup(user);
      },
    );

    test(
      'Enough help keeps a backup pending when a pre-approved phantom share arrives',
      () async {
        await changeStatus(BeaconStatus.enoughHelp);
        final invite = await sendToPhantom();
        final claim = await mergeIntoRecipient(invite.person);
        await share.offer(user);
        await share.expectOffer(user, admitted: false);
        await getIt<PhantomForwardDeliveryCase>().deliver([claim]);
        final pending = await fixture().oauth.query(
          '''
SELECT state, forward_edge_id, preapproval_consumed_at, preapproval_revoked_at
FROM public.phantom_pending_forward WHERE id = @id
''',
          {'id': claim.id},
        );
        final edge = await share.edge(user);
        expect(pending.single.toList(), ['delivered', edge['id'], null, null]);
        await expectBackup(user);
      },
    );

    test(
      'manual acceptance at Enough help admits only the chosen backup and reopening admits nobody else',
      () async {
        await changeStatus(BeaconStatus.enoughHelp);
        final selected = await share.recipient();
        final other = await share.recipient();
        for (final helper in [selected, user, other]) {
          await share.forward(helper, preapprove: true);
          await share.offer(helper);
          await expectBackup(helper);
        }
        await getIt<CoordinationCase>().keepHelpOfferAsStandby(
          beaconId: share.id,
          offerUserId: other,
          actorUserId: grantOwner,
        );
        await expectBackup(other);
        await accept(selected);
        await share.expectOffer(selected, admitted: true);
        await expectBackup(user);
        await expectBackup(other);
        await changeStatus(BeaconStatus.open);
        await expectBackup(user);
        await expectBackup(other);
      },
    );
  });
});
