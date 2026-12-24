@Tags(['pg'])
library;

import 'dart:convert';

import 'package:logging/logging.dart';
import 'package:mockito/mockito.dart';
import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

import 'package:tentura_root/domain/entity/beacon_status.dart';
import 'package:tentura_server/consts/beacon_room_consts.dart';
import 'package:tentura_server/data/database/tentura_db.dart'
    hide isNotNull, isNull;
import 'package:tentura_server/data/repository/attention_dispatch_repository.dart';
import 'package:tentura_server/data/repository/attention_system_settlement_repository.dart';
import 'package:tentura_server/data/repository/beacon_access_repository.dart';
import 'package:tentura_server/data/repository/beacon_hierarchy_outbox_repository.dart';
import 'package:tentura_server/data/repository/beacon_hierarchy_repository.dart';
import 'package:tentura_server/data/repository/beacon_repository.dart';
import 'package:tentura_server/data/repository/beacon_room_notification_context_repository.dart';
import 'package:tentura_server/data/repository/beacon_room_repository.dart';
import 'package:tentura_server/data/repository/closure_receipts_repository.dart';
import 'package:tentura_server/data/repository/closure_repository.dart';
import 'package:tentura_server/data/repository/commitment_repository.dart';
import 'package:tentura_server/data/repository/coordination_repository.dart';
import 'package:tentura_server/data/repository/forward_preapproval_repository.dart';
import 'package:tentura_server/data/repository/help_offer_repository.dart';
import 'package:tentura_server/data/repository/inbox_repository.dart';
import 'package:tentura_server/data/repository/mutating_unit_of_work.dart';
import 'package:tentura_server/data/repository/person_capability_event_repository.dart';
import 'package:tentura_server/data/repository/post_lock_repository.dart';
import 'package:tentura_server/data/repository/user_availability_repository.dart';
import 'package:tentura_server/data/repository/user_block_repository.dart';
import 'package:tentura_server/data/repository/user_profile_batch_lookup.dart';
import 'package:tentura_server/data/repository/user_repository.dart';
import 'package:tentura_server/data/repository/vote_user_friendship_lookup.dart';
import 'package:tentura_server/domain/entity/gql_public/beacon_status_result.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/exception_codes.dart';
import 'package:tentura_server/domain/port/closure_finalizer_port.dart';
import 'package:tentura_server/domain/port/invite_genealogy_repository_port.dart';
import 'package:tentura_server/domain/use_case/admission_operation.dart';
import 'package:tentura_server/domain/use_case/attention_intent_case.dart';
import 'package:tentura_server/domain/use_case/beacon_lifecycle_effects_case.dart';
import 'package:tentura_server/domain/use_case/capability_case.dart';
import 'package:tentura_server/domain/use_case/closure_case.dart';
import 'package:tentura_server/domain/use_case/commitment_query_case.dart';
import 'package:tentura_server/domain/use_case/coordination_case.dart';
import 'package:tentura_server/domain/use_case/forward_preapproval_operation.dart';
import 'package:tentura_server/domain/use_case/help_offer_case.dart';
import 'package:tentura_server/domain/use_case/transactional_attention_case.dart';
import 'package:tentura_server/env.dart';

import '../../support/admission_row_set.dart';
import '../../support/disposable_pg_target.dart';
import '../../support/fake_beacon_access_guard.dart';
import '../../support/fake_user_block_repository.dart';
import '../../support/mocks/invite_seed_prompt_repository_mock.dart';
import '../../support/pg_notification_recorder.dart';

/// A2 / Arch §5.3: one admission operation, two entry points. The row set an
/// admission leaves behind is pinned against offer + `acceptHelpOffer`, and
/// the shared operation must reproduce it when the helper is the mutating
/// actor and the author is recorded only as data.
const _authorId = 'Uadmrsauth01';
const _helperId = 'Uadmrshelp01';
const _forwarderId = 'Uadmrsfwdr01';
const _stewardId = 'Uadmrsstew01';
const _reviewerId = 'Uadmrsrvwr01';
const _offerNote = 'I can bring a van on Saturday.';
const _beaconId = 'Badmrsbeac01';

/// The admission facts, with [confirmer] as the confirming author. Trust
/// evidence: the approval edge (kind 5) credits the forwarder through whom the
/// helper arrived; kind 6 is the engagement the offer insert records.
List<String> _expectedRowSet(String confirmer) => [
  _row('beacon_help_offer', [
    'user=$_helperId',
    'status=0',
    'offer_kind=0',
    'stake_state=2',
  ]),
  _row('beacon_commitment_event', [
    'user=$_helperId',
    'actor=$_helperId',
    'kind=0',
  ]),
  _row('beacon_commitment_event', [
    'user=$_helperId',
    'actor=$confirmer',
    'kind=1',
  ]),
  _row('beacon_help_offer_coordination', [
    'user=$_helperId',
    'author=$confirmer',
    'response_type=0',
  ]),
  _row('beacon_help_offer_admission_event', [
    'user=$_helperId',
    'actor=$confirmer',
    'action=1',
  ]),
  _row('beacon_participant', [
    'user=$_helperId',
    'role=2',
    'status=5',
    'room_access=3',
  ]),
  _row('beacon_activity_event', [
    'user=$_helperId',
    'actor=$confirmer',
    'visibility=1',
    'reason=accept',
  ]),
  _row('trust_evidence', [
    'subject=$_helperId',
    'object=$_forwarderId',
    'related=$_forwarderId',
    'kind=5',
    'count=1.0',
    'retracted=false',
  ]),
  _row('trust_evidence', [
    'subject=$_helperId',
    'object=$_forwarderId',
    'related=null',
    'kind=6',
    'count=1.0',
    'retracted=false',
  ]),
];

String _row(String table, List<String> columns) =>
    [table, ...columns].join('|');

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_ADMISSION_ROW_SET_TEST_DB',
    defaultNamePrefix: 'tentura_test_admission_rows',
  );
  final reachable = await canReachPostgresAdmin(target);
  final skipReason = reachable
      ? false
      : 'Postgres admin database not reachable for disposable test target';

  group('admission row set', () {
    late DisposablePgWriterSession session;
    late Connection writer;
    late TenturaDb database;
    late _Harness harness;

    setUpAll(() async {
      if (skipReason != false) return;
      session = await setUpDisposablePgWriter(target: target);
      writer = session.writer;
      database = openDisposablePgDatabase(target);
      harness = _Harness.build(database, target.databaseEnv);
    });

    setUp(() async {
      if (skipReason != false) return;
      await _resetFixture(writer);
    });

    tearDownAll(() async {
      if (skipReason != false) return;
      await tearDownDisposablePgWriter(session: session, drift: database);
    });

    Future<List<String>> rowSet() => collectAdmissionRowSet(
      writer,
      beaconId: _beaconId,
      helperId: _helperId,
    );

    Future<void> offer() => harness.helpOfferCase.offerHelp(
      beaconId: _beaconId,
      userId: _helperId,
    );

    /// The shared operation, called the way invite accept will call it: the
    /// helper is the authenticated actor, the author confirms as data.
    Future<void> admitAsHelper() => harness.attention.runAction<void>(
      actorUserId: _helperId,
      action: (transaction) async {
        final beacon = await harness.beacons.getBeaconById(
          beaconId: _beaconId,
        );
        await harness.admission.admitWithConfirmations(
          beacon: beacon,
          helperId: _helperId,
          confirmingAuthorId: _authorId,
          actorId: _helperId,
          transaction: transaction,
          attention: () => harness.attentionIntents.offerAccepted(
            receiverId: _helperId,
            beaconId: _beaconId,
            actorUserId: _authorId,
            sourceEventKey: 'admission:test',
          ),
        );
      },
    );

    /// The ordinary accept: the author is the mutating actor, no invite.
    Future<void> admitAsAuthorWithoutInvite() =>
        harness.attention.runAction<void>(
          actorUserId: _authorId,
          action: (transaction) async {
            final beacon = await harness.beacons.getBeaconById(
              beaconId: _beaconId,
            );
            await harness.admission.admitWithConfirmations(
              beacon: beacon,
              helperId: _helperId,
              confirmingAuthorId: _authorId,
              actorId: _authorId,
              transaction: transaction,
              attention: () => harness.attentionIntents.offerAccepted(
                receiverId: _helperId,
                beaconId: _beaconId,
                actorUserId: _authorId,
                sourceEventKey: 'admission:test',
              ),
            );
          },
        );

    test('offer then author accept writes the admission row set', () async {
      await offer();
      await harness.coordinationCase.acceptHelpOffer(
        beaconId: _beaconId,
        offerUserId: _helperId,
        actorUserId: _authorId,
      );

      expect(await rowSet(), _expectedRowSet(_authorId));
    }, skip: skipReason);

    test(
      'a steward accept records the steward as the confirming author',
      () async {
        await writer.execute('''
INSERT INTO public.beacon_steward (beacon_id, user_id)
VALUES ('$_beaconId', '$_stewardId')
''');
        await offer();
        await harness.coordinationCase.acceptHelpOffer(
          beaconId: _beaconId,
          offerUserId: _helperId,
          actorUserId: _stewardId,
        );

        expect(await rowSet(), _expectedRowSet(_stewardId));
      },
      skip: skipReason,
    );

    test(
      'the operation under the helper as actor writes the same row set',
      () async {
        await offer();
        await admitAsHelper();

        expect(await rowSet(), _expectedRowSet(_authorId));
      },
      skip: skipReason,
    );

    test(
      'the operation creates the offer and offered event when none is active',
      () async {
        await admitAsHelper();

        expect(await rowSet(), _expectedRowSet(_authorId));
      },
      skip: skipReason,
    );

    test(
      'an ordinary admission without an active offer is rejected as an '
      'inactive offer and writes nothing',
      () async {
        final before = await rowSet();

        await expectLater(
          admitAsAuthorWithoutInvite(),
          throwsA(
            isA<HelpOfferCoordinationException>().having(
              (e) => e.code.codeNumber,
              'codeNumber',
              HelpOfferCoordinationExceptionCodes(
                HelpOfferCoordinationExceptionCode.helpOfferNotActive,
              ).codeNumber,
            ),
          ),
        );

        expect(await rowSet(), before);
      },
      skip: skipReason,
    );

    test(
      'an ordinary admission after the helper withdrew is rejected as an '
      'inactive offer and does not revive the offer',
      () async {
        await offer();
        await harness.helpOfferCase.withdraw(
          beaconId: _beaconId,
          userId: _helperId,
          withdrawReason: 'cannot_do_it',
        );
        final before = await rowSet();

        await expectLater(
          admitAsAuthorWithoutInvite(),
          throwsA(
            isA<HelpOfferCoordinationException>().having(
              (e) => e.code.codeNumber,
              'codeNumber',
              HelpOfferCoordinationExceptionCodes(
                HelpOfferCoordinationExceptionCode.helpOfferNotActive,
              ).codeNumber,
            ),
          ),
        );

        expect(await rowSet(), before);
      },
      skip: skipReason,
    );

    group('backup offer admission', () {
      late PgNotificationRecorder notifications;

      setUp(() async {
        final listener = await Connection.open(
          target.databaseEnv.pgEndpoint,
          settings: target.databaseEnv.pgEndpointSettings,
        );
        addTearDown(listener.close);
        await listener.execute('LISTEN entity_changes');
        notifications = PgNotificationRecorder(
          listener.channels['entity_changes'],
        );
        addTearDown(notifications.cancel);
      });

      Future<void> barrier(String token) => writer.execute(
        Sql.named("SELECT pg_notify('entity_changes', @payload)"),
        parameters: {
          'payload': jsonEncode({'entity': 'barrier', 'id': token}),
        },
      );

      List<Map<String, dynamic>> membershipHints() => [
        for (final message in notifications.messages)
          if (message['entity'] == 'participant' && message['id'] == _beaconId)
            message,
      ];

      Future<BeaconStatusResult> setStatus(BeaconStatus status) =>
          harness.coordinationCase.setBeaconStatus(
            beaconId: _beaconId,
            authorUserId: _authorId,
            status: status.smallintValue,
          );

      Future<void> submitOffer({String helper = _helperId}) =>
          harness.helpOfferCase.offerHelp(
            beaconId: _beaconId,
            userId: helper,
            message: _offerNote,
          );

      Future<void> submitBackup() async {
        final status = await setStatus(BeaconStatus.enoughHelp);
        expect(status.status, 8);
        await submitOffer();
        _expectPendingBackup(await rowSet());
      }

      Future<BeaconStatusResult> accept({
        String actor = _authorId,
        String helper = _helperId,
      }) => harness.coordinationCase.acceptHelpOffer(
        beaconId: _beaconId,
        offerUserId: helper,
        actorUserId: actor,
      );

      Future<void> keepAsStandby() =>
          harness.coordinationCase.keepHelpOfferAsStandby(
            beaconId: _beaconId,
            offerUserId: _helperId,
            actorUserId: _authorId,
          );

      Future<void> expectRefusal(
        Matcher error, {
        String actor = _authorId,
        String helper = _helperId,
      }) async {
        await notifications.drain(sendBarrier: barrier);
        final before = await _admissionState(writer);
        await expectLater(accept(actor: actor, helper: helper), throwsA(error));
        expect(
          await _admissionState(writer),
          before,
          reason:
              'Refusing $actor accepting $helper must leave state unchanged',
        );
        await notifications.flush(sendBarrier: barrier);
        expect(membershipHints(), isEmpty);
      }

      Future<void> reopenAndCheckPending(
        BeaconStatus status,
        int wireStatus,
      ) async {
        final pending = await rowSet();
        _expectPendingBackup(pending);
        await notifications.drain(sendBarrier: barrier);
        final reopened = await setStatus(status);
        expect(reopened.beaconId, _beaconId);
        expect(reopened.status, wireStatus);
        expect(
          await rowSet(),
          pending,
          reason: 'Reopening does not accept the offer',
        );
        expect(await _discussionJoins(writer), isEmpty);
        await notifications.flush(sendBarrier: barrier);
        expect(membershipHints(), isEmpty);
      }

      Future<Result> acceptanceAudience() => writer.execute('''
SELECT recipient.account_id
FROM public.attention_occurrence AS occurrence
JOIN public.attention_occurrence_recipient AS recipient
  ON recipient.occurrence_id = occurrence.id
WHERE occurrence.event_type = 'offerAccepted'
  AND occurrence.immutable_payload->>'beaconId' = '$_beaconId'
  AND occurrence.immutable_payload->>'targetEntityId' = '$_helperId'
''');

      Future<void> expectAdmissionAndRetry(
        int status, {
        String actor = _authorId,
      }) async {
        await notifications.drain(sendBarrier: barrier);
        final joinsBefore = await _discussionJoins(writer);
        final admitted = await accept(actor: actor);
        expect(admitted.beaconId, _beaconId);
        expect(admitted.status, status);
        final firstRows = await rowSet();
        // Admission may retain or convert the backup classification; the
        // useful response, acknowledgment and membership are what matter.
        List<String> withoutOfferKind(List<String> rows) => [
          for (final row in rows)
            row.replaceFirst(RegExp(r'\|offer_kind=[01]'), ''),
        ];
        expect(
          withoutOfferKind(firstRows),
          withoutOfferKind(_expectedRowSet(actor)),
        );
        final firstJoins = await _discussionJoins(writer);
        expect(
          firstJoins,
          unorderedEquals([
            ...joinsBefore,
            [_helperId, _offerNote],
          ]),
        );
        final acceptedAttention = await acceptanceAudience();
        expect(acceptedAttention.map((row) => row[0]), [_helperId]);
        await notifications.flush(sendBarrier: barrier);
        expect(membershipHints(), hasLength(1));

        final firstState = await _admissionState(writer);
        final retry = await accept(actor: actor);
        expect(retry.beaconId, admitted.beaconId);
        expect(retry.status, admitted.status);
        expect(retry.statusChangedAt, admitted.statusChangedAt);
        expect(
          await rowSet(),
          firstRows,
          reason: 'Retry must not append another accept or acknowledgment',
        );
        expect(
          await _admissionState(writer),
          firstState,
          reason:
              'Retry must not change admission, Discussion or attention state',
        );
        expect(await _discussionJoins(writer), unorderedEquals(firstJoins));
        await notifications.flush(sendBarrier: barrier);
        expect(
          membershipHints(),
          hasLength(1),
          reason: 'Retry must not emit another membership invalidation',
        );
      }

      test(
        'Request offer pre-approval: manual acceptance after withdrawal restores membership and adds one Discussion line only once',
        () async {
          // Replace the usual forwarder's edge with a delivered author share.
          await writer.execute('''
UPDATE public.beacon_forward_edge SET sender_id = '$_authorId', preapproved_at = now()
WHERE beacon_id = '$_beaconId' AND recipient_id = '$_helperId'
''');
          Future<List<Object?>> approval() async => (await writer.execute('''
SELECT preapproval_consumed_at, preapproval_revoked_at
FROM public.beacon_forward_edge
WHERE beacon_id = '$_beaconId' AND recipient_id = '$_helperId'
''')).single.toList();
          Future<List<Object?>> participant() async => (await writer.execute('''
SELECT id, room_access FROM public.beacon_participant
WHERE beacon_id = '$_beaconId' AND user_id = '$_helperId'
''')).single.toList();
          Future<List<List<Object?>>> admissions() async => [
            for (final row in await writer.execute('''
SELECT id, actor_user_id, action FROM public.beacon_help_offer_admission_event
WHERE beacon_id = '$_beaconId' AND offer_user_id = '$_helperId' ORDER BY seq
'''))
              row.toList(),
          ];

          await offer();
          final spent = await approval();
          expect(spent, [isA<DateTime>(), null]);
          final original = await participant();
          expect(original.last, RoomAccessBits.admitted);
          final initialEvents = await admissions();
          expect(initialEvents, hasLength(1));
          final initialJoins = await _discussionJoins(writer);
          expect(initialJoins, [
            [_helperId, null],
          ]);

          await harness.helpOfferCase.withdraw(
            beaconId: _beaconId,
            userId: _helperId,
            withdrawReason: 'cannot_do_it',
          );
          expect(await participant(), [original.first, RoomAccessBits.none]);
          await submitOffer();
          expect(await participant(), [original.first, RoomAccessBits.none]);
          expect(await admissions(), initialEvents);
          expect(await _discussionJoins(writer), initialJoins);
          expect(await approval(), spent);
          expect(
            (await rowSet()).where(
              (r) => r.startsWith('beacon_help_offer_coordination|'),
            ),
            isEmpty,
          );

          await notifications.drain(sendBarrier: barrier);
          await accept();
          expect(await participant(), original);
          final events = await admissions();
          expect(events, hasLength(2));
          expect(events.first, initialEvents.single);
          expect(events.last.skip(1), [_authorId, 1]);
          expect(
            (await acceptanceAudience()).map((row) => row.single),
            [_helperId, _helperId],
            reason: 'Only the helper receives each acceptance',
          );
          expect(
            await _discussionJoins(writer),
            unorderedEquals([
              ...initialJoins,
              [_helperId, _offerNote],
            ]),
          );
          expect(await approval(), spent);
          await notifications.flush(sendBarrier: barrier);
          expect(membershipHints(), hasLength(1));

          final accepted = await _admissionState(writer);
          await accept();
          expect(await _admissionState(writer), accepted);
          expect(await approval(), spent);
          await notifications.flush(sendBarrier: barrier);
          expect(membershipHints(), hasLength(1));
        },
      );

      for (final (status, wireStatus, label) in [
        (BeaconStatus.open, 0, 'Open'),
        (BeaconStatus.needsMoreHelp, 7, 'Needs more help'),
      ]) {
        test(
          'in $label only an eligible backup is accepted, once, by the author',
          () async {
            await submitBackup();
            await submitOffer(helper: _forwarderId);
            await submitOffer(helper: _stewardId);
            await harness.helpOfferCase.withdraw(
              beaconId: _beaconId,
              userId: _forwarderId,
              withdrawReason: 'cannot_do_it',
            );
            await harness.coordinationCase.declineHelpOffer(
              beaconId: _beaconId,
              offerUserId: _stewardId,
              actorUserId: _authorId,
              reason: 'The timing does not work.',
            );
            await reopenAndCheckPending(status, wireStatus);

            for (final actor in [_helperId, _forwarderId]) {
              await expectRefusal(
                _coordinationError(
                  HelpOfferCoordinationExceptionCode.notBeaconAuthor,
                ),
                actor: actor,
              );
            }
            // Seed just the block relation, not the cleanup that would withdraw
            // the offer. Acceptance must recheck the block on an active offer.
            await writer.execute("""
INSERT INTO public.user_block (blocker_id, blocked_id, origin_id)
VALUES ('$_authorId', '$_helperId', '$_helperId')
""");
            await expectRefusal(isA<UnauthorizedException>());
            await writer.execute("""
DELETE FROM public.user_block
WHERE blocker_id = '$_authorId' AND blocked_id = '$_helperId'
""");
            for (final stale in [_forwarderId, _stewardId]) {
              await expectRefusal(
                _coordinationError(
                  HelpOfferCoordinationExceptionCode.helpOfferNotActive,
                ),
                helper: stale,
              );
            }
            await expectAdmissionAndRetry(wireStatus);
          },
        );
      }

      test(
        'a steward accepting a standby backup in Open is recorded as confirmer',
        () async {
          await writer.execute("""
INSERT INTO public.beacon_steward (beacon_id, user_id)
VALUES ('$_beaconId', '$_stewardId')
""");
          await submitBackup();
          await keepAsStandby();
          await reopenAndCheckPending(BeaconStatus.open, 0);
          await expectAdmissionAndRetry(0, actor: _stewardId);
        },
      );

      test(
        'Enough help allows standby and explicit acceptance of a backup',
        () async {
          await submitBackup();
          await keepAsStandby();
          _expectPendingBackup(await rowSet());
          await expectAdmissionAndRetry(BeaconStatus.enoughHelp.smallintValue);
        },
      );

      test(
        'Closed and Final check refuse backups; reopening Final check allows explicit acceptance',
        () async {
          Future<void> closeAndCheckRefusal(BeaconStatus status) async {
            await harness.closureCase.close(
              authorId: _authorId,
              beaconId: _beaconId,
            );
            final beacon = await harness.beacons.getBeaconById(
              beaconId: _beaconId,
            );
            expect(beacon.status, status);
            _expectPendingBackup(await rowSet());
            await expectRefusal(
              _coordinationError(
                HelpOfferCoordinationExceptionCode.beaconNotOpen,
              ),
            );
          }

          await submitBackup();
          await closeAndCheckRefusal(BeaconStatus.closed);

          // A separate history with three admitted helpers opens Final check
          // instead of closing directly. None is the standby helper under test.
          await _resetFixture(writer);
          for (final member in [_forwarderId, _stewardId, _reviewerId]) {
            await submitOffer(helper: member);
            await accept(helper: member);
          }
          await submitBackup();
          await closeAndCheckRefusal(BeaconStatus.reviewOpen);
          expect((await setStatus(BeaconStatus.open)).status, 0);
          await expectAdmissionAndRetry(0);
        },
      );
    });
  }, skip: skipReason);
}

Matcher _coordinationError(HelpOfferCoordinationExceptionCode code) =>
    isA<HelpOfferCoordinationException>().having(
      (e) => e.code.codeNumber,
      'codeNumber',
      HelpOfferCoordinationExceptionCodes(code).codeNumber,
    );

void _expectPendingBackup(List<String> rows) {
  expect(
    rows,
    containsAll([
      _row('beacon_help_offer', [
        'user=$_helperId',
        'status=0',
        'offer_kind=1',
        'stake_state=1',
      ]),
      _row('beacon_commitment_event', [
        'user=$_helperId',
        'actor=$_helperId',
        'kind=0',
      ]),
    ]),
  );
  expect(
    rows.where((row) => row.startsWith('beacon_commitment_event|')),
    hasLength(1),
  );
  expect(
    rows.where(
      (row) => [
        'beacon_help_offer_coordination|',
        'beacon_help_offer_admission_event|',
        'beacon_participant|',
        'beacon_activity_event|',
      ].any(row.startsWith),
    ),
    isEmpty,
  );
}

Future<List<List<Object?>>> _discussionJoins(Connection writer) async {
  final result = await writer.execute('''
SELECT system_payload->>'joinedUserId', system_payload->>'offerNote'
FROM public.beacon_room_message
WHERE beacon_id = '$_beaconId'
  AND semantic_marker = ${BeaconRoomSemanticMarker.participantJoined}
  AND thread_item_id IS NULL
''');
  return [for (final row in result) row.toList()];
}

// The database is disposable and holds just this fixture. Compare full rows
// (not just counts) so an accidental update or attention settlement is visible.
Future<Map<String, String>> _admissionState(Connection writer) async => {
  for (final table in const [
    'beacon',
    'beacon_help_offer',
    'beacon_help_offer_coordination',
    'beacon_help_offer_admission_event',
    'beacon_commitment_event',
    'beacon_participant',
    'beacon_activity_event',
    'beacon_room_message',
    'trust_evidence',
    'inbox_item',
    'attention_request_state',
    'attention_occurrence',
    'attention_occurrence_recipient',
    'attention_channel_delivery',
    'notification_outbox',
  ])
    table:
        (await writer.execute("""
SELECT COALESCE(jsonb_agg(to_jsonb(row) ORDER BY to_jsonb(row)), '[]')::text
FROM public.$table AS row
""")).single[0]!
            as String,
};

Future<void> _resetFixture(Connection writer) async {
  await writer.execute('''
TRUNCATE TABLE
  public.trust_evidence,
  public.notification_outbox,
  public.attention_occurrence_recipient,
  public.attention_occurrence,
  public.beacon,
  public."user"
CASCADE
''');
  for (final id in [
    _authorId,
    _helperId,
    _forwarderId,
    _stewardId,
    _reviewerId,
  ]) {
    await writer.execute('''
INSERT INTO public."user" (id, display_name, public_key)
VALUES ('$id', '$id', 'key-$id')
''');
  }
  await writer.execute('''
INSERT INTO public.beacon (id, user_id, title, description, status)
VALUES (
  '$_beaconId', '$_authorId', 'Admission row set', 'desc',
  ${BeaconStatus.open.smallintValue}
)
''');
  await writer.execute('''
INSERT INTO public.beacon_forward_edge (
  id, beacon_id, sender_id, recipient_id, created_at
) VALUES (
  'Fadmrsedge01', '$_beaconId', '$_forwarderId', '$_helperId',
  now() - interval '1 hour'
)
''');
}

final class _Harness {
  const _Harness({
    required this.helpOfferCase,
    required this.coordinationCase,
    required this.admission,
    required this.attention,
    required this.attentionIntents,
    required this.beacons,
    required this.closureCase,
  });

  final HelpOfferCase helpOfferCase;
  final CoordinationCase coordinationCase;
  final AdmissionOperation admission;
  final TransactionalAttentionCase attention;
  final AttentionIntentCase attentionIntents;
  final BeaconRepository beacons;
  final ClosureCase closureCase;

  factory _Harness.build(TenturaDb db, Env env) {
    final logger = Logger('AdmissionRowSetPgTest');
    final unitOfWork = MutatingUnitOfWork(db);
    final dispatch = AttentionDispatchRepository(db, logger);
    final attention = TransactionalAttentionCase(unitOfWork, dispatch);
    final systemSettlement = AttentionSystemSettlementRepository(db);
    final room = BeaconRoomRepository(db);
    final helpOffers = HelpOfferRepository(db);
    final commitments = CommitmentRepository(db);
    final beacons = BeaconRepository(db);
    final access = BeaconAccessRepository(db);
    final hierarchy = BeaconHierarchyRepository(db);
    final coordination = CoordinationRepository(
      db,
      DriftUserProfileBatchLookup(db, UserAvailabilityRepository(db)),
      VoteUserFriendshipLookup(db),
      room,
    );
    final attentionIntents = AttentionIntentCase(
      BeaconRoomNotificationContextRepository(
        room,
        db,
        helpOffers,
        commitments,
      ),
      UserRepository(
        env,
        db,
        _NoopInviteGenealogyRepository(),
        InviteSeedPromptRepositoryMock(),
      ),
      access,
      FakeUserBlockRepository(),
    );
    final commitmentQuery = CommitmentQueryCase(
      commitments,
      helpOffers,
      env: env,
      logger: logger,
    );
    final closureCase = ClosureCase(
      unitOfWork: unitOfWork,
      closureRepository: ClosureRepository(db),
      beaconRepository: beacons,
      commitmentRepository: commitments,
      helpOfferRepository: helpOffers,
      hierarchyRepository: hierarchy,
      lifecycleEffects: BeaconLifecycleEffectsCase(
        BeaconHierarchyOutboxRepository(db),
        env: env,
        logger: logger,
      ),
      attentionSystemSettlement: systemSettlement,
      receipts: ClosureReceiptsRepository(db),
      finalizer: _NoFinalizer(),
      env: env,
      logger: logger,
    );
    final admission = AdmissionOperation(
      helpOffers,
      coordination,
      commitments,
      closureCase,
      systemSettlement,
    );
    return _Harness(
      admission: admission,
      attention: attention,
      attentionIntents: attentionIntents,
      beacons: beacons,
      closureCase: closureCase,
      helpOfferCase: HelpOfferCase(
        helpOffers,
        beacons,
        commitments,
        InboxRepository(db),
        CapabilityCase(
          PersonCapabilityEventRepository(db),
          env: env,
          logger: logger,
        ),
        FakeBeaconAccessGuard(),
        roomRepository: room,
        postLock: PostLockRepository(db),
        preapprovals: ForwardPreapprovalOperation(
          ForwardPreapprovalRepository(db),
          UserBlockRepository(env, db),
          admission,
          attentionIntents,
        ),
        attentionIntents: attentionIntents,
        attention: attention,
        attentionSystemSettlement: systemSettlement,
        closureCase: closureCase,
        env: env,
        logger: logger,
      ),
      coordinationCase: CoordinationCase(
        beacons,
        helpOffers,
        coordination,
        room,
        UserBlockRepository(env, db),
        commitments,
        commitmentQuery,
        hierarchy,
        attentionIntents: attentionIntents,
        attention: attention,
        attentionSystemSettlement: systemSettlement,
        guard: FakeBeaconAccessGuard(),
        closureCase: closureCase,
        env: env,
        logger: logger,
      ),
    );
  }
}

final class _NoopInviteGenealogyRepository extends Fake
    implements InviteGenealogyRepositoryPort {}

final class _NoFinalizer extends Fake implements ClosureFinalizerPort {}
