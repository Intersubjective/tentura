@Tags(['pg'])
library;

import 'package:test/test.dart';

import 'package:tentura_root/domain/entity/beacon_status.dart';
import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/consts/beacon_activity_event_consts.dart';
import 'package:tentura_server/consts/beacon_room_consts.dart';
import 'package:tentura_server/domain/commitment/commitment_state.dart';
import 'package:tentura_server/domain/entity/agent_auth.dart';
import 'package:tentura_server/domain/entity/help_offer_admission_event.dart';
import 'package:tentura_server/domain/port/phantom_merge_repository_port.dart';
import 'package:tentura_server/domain/use_case/help_offer_case.dart';
import 'package:tentura_server/domain/use_case/phantom_merge_case.dart';
import 'package:tentura_server/env.dart';

import '../grants/agent_grants_pg_fixture.dart';
import '../mcp/mcp_people_read_pg_fixture.dart';
import '../metrics/agent_cohort_metrics_pg_fixture.dart';
import 'mcp_admission_pg_fixture.dart';
import 'mcp_request_pg_fixture.dart';
import 'mcp_respond_pg_fixture.dart';

Future<void> main() => registerGrantTests('offer_accept', (fixture) {
  Future<JsonObject> accept(AdmissionOffer offer) async {
    final db = fixture().oauth;
    final before = await offer.snapshot();
    final result = expectApplied(
      await offer.data.call(acceptTool, 'admit', offer.args),
    );
    expect(
      (await offer.data.offers(offer.id)).single,
      allOf(
        containsPair('status', activeOffer),
        containsPair('stake_state', CommitmentStakeState.acknowledged.index),
      ),
    );
    expect(await offer.isAdmitted(), isTrue);
    expect(await offer.decisions(), [
      {
        'action': HelpOfferAdmissionAction.accept.smallintValue,
        'actor_user_id': offer.author,
        'reason': null,
      },
    ]);
    final joined = await db.query(
      '''
SELECT actor_id, target_user_id, diff->>'admissionReason'
FROM public.beacon_activity_event
WHERE beacon_id = @id AND type = ${BeaconActivityEventTypeBits.participantJoined}
''',
      {'id': offer.id},
    );
    expect(joined.single.toList(), [offer.author, offer.helper, 'accept']);
    final messages = await db.query(
      '''
SELECT system_payload->>'joinedUserId', system_payload->>'offerNote'
FROM public.beacon_room_message
WHERE beacon_id = @id AND thread_item_id IS NULL
  AND semantic_marker = ${BeaconRoomSemanticMarker.participantJoined}
''',
      {'id': offer.id},
    );
    expect(messages.single.toList(), [offer.helper, offerNote]);
    const room = 'beacon_room_message';
    expect((await offer.snapshot())[room], hasLength(before[room]!.length + 1));
    return result;
  }

  test(
    'any admits a regular offer once and replays the same operation',
    () async {
      final offer = await AdmissionOffer.create(fixture());
      final first = await accept(offer);
      final admitted = await offer.snapshot();
      expect(
        expectApplied(await offer.data.call(acceptTool, 'admit', offer.args)),
        first,
      );
      expect(await offer.snapshot(), admitted);
    },
  );

  test('known_only leaves an unknown volunteer pending', () async {
    final offer = await AdmissionOffer.create(
      fixture(),
      mode: AgentAdmissionMode.knownOnly,
    );
    final before = await offer.snapshot();
    expectAdmissionRefused(
      await offer.data.call(acceptTool, 'unknown', offer.args),
    );
    expect(await offer.snapshot(), before);
  });

  test(
    'known_only admits a volunteer merged from the author’s person entry',
    () async {
      final offer = await AdmissionOffer.create(
        fixture(),
        mode: AgentAdmissionMode.knownOnly,
      );
      final phantom = await PeopleReadPgFixture(fixture()).createPhantom(
        offer.author,
        'Van driver',
      );
      expect(
        await getIt<PhantomMergeCase>().merge(
          ownerId: offer.author,
          phantomId: phantom,
          userId: offer.helper,
          origin: PhantomMergeOrigin.manualLink.code,
        ),
        isA<PhantomMerged>(),
      );
      await accept(offer);
    },
  );

  for (final (status, label) in [
    (BeaconStatus.open, 'Open'),
    (BeaconStatus.needsMoreHelp, 'Needs more help'),
    (BeaconStatus.enoughHelp, 'Enough help'),
  ]) {
    test(
      'explicit acceptance in $label admits a pending backup once',
      () async {
        final offer = await AdmissionOffer.create(fixture(), backup: true);
        if (status != BeaconStatus.enoughHelp) {
          await offer.setStatus(status);
          await offer.expectPending(backup: true);
        }
        await accept(offer);
        expect(
          (await offer.data.row(offer.id))['status'],
          status.smallintValue,
        );
      },
    );
  }

  for (final backup in [false, true]) {
    final kind = backup ? 'backup' : 'regular';
    test('a withdrawn $kind offer cannot be accepted', () async {
      final offer = await AdmissionOffer.create(fixture(), backup: backup);
      if (backup) await offer.setStatus(BeaconStatus.open);
      await getIt<HelpOfferCase>().withdraw(
        beaconId: offer.id,
        userId: offer.helper,
        withdrawReason: 'cannot_do_it',
      );
      expect(
        (await offer.data.offers(offer.id)).single['status'],
        withdrawnOffer,
      );
      final before = await offer.snapshot();
      expectAdmissionRefused(
        await offer.data.call(acceptTool, 'stale', offer.args),
      );
      expect(await offer.snapshot(), before);
    });
  }

  test(
    'reopening a Request does not bypass disabled backup admission',
    () async {
      final offer = await AdmissionOffer.create(
        fixture(),
        backup: true,
        mode: AgentAdmissionMode.off,
      );
      await offer.setStatus(BeaconStatus.open);
      await offer.expectPending(backup: true);
      final before = await offer.snapshot();
      expectAdmissionRefused(
        await offer.data.call(acceptTool, 'disabled-backup', offer.args),
      );
      expect(await offer.snapshot(), before);
    },
  );

  test(
    'standby answers a backup without admitting it or posting a line',
    () async {
      final offer = await AdmissionOffer.create(fixture(), backup: true);
      // An unanswered backup looks the same in the room. Check the author's
      // outstanding decision as well, so a no-op cannot count as standby.
      Future<Object?> settlement() async {
        final rows = await fixture().oauth.query(
          '''
SELECT o.settlement_kind FROM public.notification_outbox o
JOIN public.attention_occurrence occ ON occ.id = o.occurrence_id
WHERE occ.event_type = 'helpOfferSubmitted' AND o.beacon_id = @id
  AND o.account_id = @author AND o.target_entity_id = @helper
''',
          {'id': offer.id, 'author': offer.author, 'helper': offer.helper},
        );
        return rows.single.single;
      }

      expect(await settlement(), isNull);
      final before = await offer.snapshot();
      expectApplied(
        await offer.data.call(acceptTool, 'standby', {
          ...offer.args,
          'standby': true,
        }),
      );
      expect(await settlement(), 'resolved');
      await offer.expectPending(backup: true);
      expect(await offer.snapshot(), before);
    },
  );

  Future<JsonObject> completedOperation(
    AdmissionOffer offer,
    String key,
  ) async {
    final rows = await fixture().oauth.query(
      """
SELECT state, to_char(created_at AT TIME ZONE 'UTC', 'YYYY-MM-DD') AS day
FROM public.agent_operation
WHERE grant_id = @grant::uuid AND tool = @tool AND operation_id = @key
""",
      {'grant': offer.data.grant.id, 'tool': acceptTool, 'key': key},
    );
    final operation = rows.single.toColumnMap();
    expect(operation['state'], 'done');
    return operation;
  }

  Future<List<String>> grantRows(AdmissionOffer offer) async {
    final csv = await runCohortReport(getIt<Env>());
    return csv
        .skip(1)
        .where((line) => line.startsWith('${offer.data.grant.id},'))
        .toList();
  }

  Future<void> expectSingleAdmission(AdmissionOffer offer) async {
    final day = (await completedOperation(offer, 'admit'))['day'];
    expect(await grantRows(offer), ['${offer.data.grant.id},$day,0,0,0,0,1,0']);
  }

  test(
    'cohort excludes completed standby decisions for pending backups',
    () async {
      final offer = await AdmissionOffer.create(fixture(), backup: true);
      final args = {...offer.args, 'standby': true};
      final first = expectApplied(
        await offer.data.call(acceptTool, 'standby', args),
      );
      expect(first['structuredContent'], {'request_id': offer.id});
      await completedOperation(offer, 'standby');
      await offer.expectPending(backup: true);

      final pending = await offer.snapshot();
      expect(
        expectApplied(await offer.data.call(acceptTool, 'standby', args)),
        first,
      );
      expect(await offer.snapshot(), pending);

      final counts = (await grantRows(offer)).map((line) => line.split(',')[6]);
      expect(counts, everyElement('0'), reason: 'Standby did not admit anyone');
    },
  );

  test(
    'cohort counts only the admission when a backup leaves standby',
    () async {
      final offer = await AdmissionOffer.create(fixture(), backup: true);
      expectApplied(
        await offer.data.call(acceptTool, 'standby', {
          ...offer.args,
          'standby': true,
        }),
      );
      await completedOperation(offer, 'standby');
      await offer.expectPending(backup: true);

      await accept(offer);
      await expectSingleAdmission(offer);
    },
  );

  test(
    'cohort counts the first room admission but not a fresh repeat accept',
    () async {
      final offer = await AdmissionOffer.create(fixture());
      final first = await accept(offer);
      expect(first['structuredContent'], {'request_id': offer.id});
      await expectSingleAdmission(offer);

      final admitted = await offer.snapshot();
      expect(
        expectApplied(await offer.data.call(acceptTool, 'admit', offer.args)),
        first,
      );
      final repeat = expectApplied(
        await offer.data.call(acceptTool, 'admit-again', offer.args),
      );
      expect(repeat['structuredContent'], {'request_id': offer.id});
      await completedOperation(offer, 'admit-again');
      expect(await offer.isAdmitted(), isTrue);
      expect(await offer.snapshot(), admitted);
      await expectSingleAdmission(offer);
    },
  );

  test('standby refuses a regular offer without changing it', () async {
    final offer = await AdmissionOffer.create(fixture());
    final before = await offer.snapshot();
    expectAdmissionRefused(
      await offer.data.call(acceptTool, 'standby', {
        ...offer.args,
        'standby': true,
      }),
    );
    expect(await offer.snapshot(), before);
  });
});
