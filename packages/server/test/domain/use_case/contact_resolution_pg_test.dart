@Tags(['pg'])
library;

import 'dart:convert';

import 'package:logging/logging.dart';
import 'package:mockito/mockito.dart';
import 'package:postgres/postgres.dart';
import 'package:shelf_plus/shelf_plus.dart' show Request;
import 'package:test/test.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/data/database/contact_match_storage.dart';
import 'package:tentura_server/data/database/migration/_migrations.dart';

import 'package:tentura_server/data/database/tentura_db.dart'
    hide isNotNull, isNull;
import 'package:tentura_server/data/repository/attention_dispatch_repository.dart';
import 'package:tentura_server/data/repository/beacon_repository.dart';
import 'package:tentura_server/data/repository/beacon_room_repository.dart';
import 'package:tentura_server/data/repository/capability_evidence_repository.dart';
import 'package:tentura_server/data/repository/commitment_repository.dart';
import 'package:tentura_server/data/repository/forward_edge_repository.dart';
import 'package:tentura_server/data/repository/help_offer_repository.dart';
import 'package:tentura_server/data/repository/inbox_repository.dart';
import 'package:tentura_server/data/repository/mutating_unit_of_work.dart';
import 'package:tentura_server/data/repository/person_capability_event_repository.dart';
import 'package:tentura_server/data/repository/trust_ledger_repository.dart';
import 'package:tentura_server/domain/port/forward_attribution_repository_port.dart';
import 'package:tentura_server/domain/port/phantom_merge_repository_port.dart';
import 'package:tentura_server/domain/port/person_visibility_repository_port.dart';
import 'package:tentura_server/domain/use_case/auth_case.dart';
import 'package:tentura_server/domain/use_case/capability_case.dart';
import 'package:tentura_server/domain/use_case/contact_resolution_sweep_case.dart';
import 'package:tentura_server/domain/use_case/forward_case.dart';
import 'package:tentura_server/domain/use_case/help_offer_case.dart';
import 'package:tentura_server/domain/use_case/phantom_merge_case.dart';
import 'package:tentura_server/domain/use_case/task_worker_case.dart';
import 'package:tentura_server/domain/use_case/transactional_attention_case.dart';
import 'package:tentura_server/env.dart';

import '../../../tool/mcp_conformance/probe.dart';
import '../../agent/authorize/oauth_authorize_pg_fixture.dart';
import '../../agent/mcp/mcp_people_read_pg_fixture.dart' show readToolOutput;
import '../../agent/mcp/mcp_transport_fixture.dart';
import '../../agent/token/oauth_token_pg_fixture.dart';
import '../../support/contact_resolution_fixture.dart';
import '../../support/disposable_pg_target.dart';
import '../../support/fake_beacon_access_guard.dart';
import '../../support/fake_user_block_repository.dart';
import '../../support/forward_contact_probe.dart';
import '../../support/pg_test_public_keys.dart';

/// B2: the writers of the contact-resolution transition table
/// (`docs/plans/episode-closure-architecture.md` § 6). Declining is covered in
/// `test/data/database/m0206_noisy_contact_pg_test.dart` (inbox trigger).
const _beaconId = 'Bcr0206beacon';
const _authorId = 'Ucr0206author';
const _senderId = 'Ucr0206sender';
const _recipientId = 'Ucr0206recip1';
const _thirdId = 'Ucr0206third1';
const _otherSenderId = 'Ucr0206other1';

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_CONTACT_RESOLUTION_PG_TEST_DB',
    defaultNamePrefix: 'tentura_test_contact_res',
  );
  final reachable = await canReachPostgresAdmin(target);
  final skipReason = reachable
      ? false as Object
      : 'Postgres admin database not reachable for disposable test target';

  group('contact resolution transitions', () {
    late DisposablePgWriterSession session;
    late Connection writer;
    late TenturaDb database;
    late ForwardEdgeRepository forwardEdges;
    late ForwardCase forwardCase;
    late HelpOfferCase helpOfferCase;
    late ContactResolutionSweepCase sweep;

    if (reachable) {
      setUpAll(() async {
        session = await setUpDisposablePgWriter(target: target);
        writer = session.writer;
        database = openDisposablePgDatabase(target);
        forwardEdges = ForwardEdgeRepository(database);

        final env = target.databaseEnv;
        final logger = Logger('ContactResolutionPgTest');
        final unitOfWork = MutatingUnitOfWork(database);
        final attention = TransactionalAttentionCase(
          unitOfWork,
          AttentionDispatchRepository(database, logger),
        );
        final helpOffers = HelpOfferRepository(database);
        final beacons = BeaconRepository(database);
        final inbox = InboxRepository(database);

        forwardCase = ForwardCase(
          forwardEdges,
          _NoopForwardAttribution(),
          helpOffers,
          inbox,
          CapabilityEvidenceRepository(database),
          beacons,
          FakeUserBlockRepository(),
          _AllVisiblePeers(),
          FakeBeaconAccessGuard(),
          attention: attention,
          env: env,
          logger: logger,
        );
        helpOfferCase = HelpOfferCase(
          helpOffers,
          beacons,
          CommitmentRepository(database),
          inbox,
          CapabilityCase(
            PersonCapabilityEventRepository(database),
            env: env,
            logger: logger,
          ),
          FakeBeaconAccessGuard(),
          roomRepository: BeaconRoomRepository(database),
          attention: attention,
          env: env,
          logger: logger,
        );
        sweep = buildContactResolutionSweep(
          unitOfWork: unitOfWork,
          forwardEdgeRepository: forwardEdges,
          trustLedger: TrustLedgerRepository(database),
          env: env,
          logger: logger,
        );
      });

      setUp(() async {
        await _resetFixture(writer);
      });

      tearDownAll(() async {
        await tearDownDisposablePgWriter(session: session, drift: database);
      });
    }

    Future<String> createEdge({
      String sender = _senderId,
      String recipient = _recipientId,
    }) async {
      await forwardEdges.create(
        beaconId: _beaconId,
        senderId: sender,
        recipientId: recipient,
        note: '',
      );
      final rows = await writer.execute('''
SELECT id FROM public.beacon_forward_edge
WHERE beacon_id = '$_beaconId' AND sender_id = '$sender'
  AND recipient_id = '$recipient'
''');
      return rows.single.single! as String;
    }

    Future<void> pastDeadline(String edgeId) => writer.execute('''
UPDATE public.beacon_forward_edge
SET contact_deadline_at = now() - interval '1 hour'
WHERE id = '$edgeId'
''');

    test(
      'recipient offers help before the deadline: engaged evidence, resolved',
      () async {
        final edgeId = await createEdge();
        await helpOfferCase.offerHelp(
          beaconId: _beaconId,
          userId: _recipientId,
        );

        final contact = await _contact(writer, edgeId);
        expect(contact.outcome, 1);
        expect(contact.resolvedAt, isNotNull);
        final evidence = await _evidence(writer, 'contact:$edgeId:engaged');
        expect(evidence, isNotNull);
        expect(evidence!.subject, _recipientId);
        expect(evidence.object, _senderId);
        expect(evidence.kind, 6);
        expect(evidence.retracted, isFalse);
      },
      skip: skipReason,
    );

    test(
      'recipient forwards the request on before the deadline: '
      'engaged evidence on the incoming edge, resolved',
      () async {
        final edgeId = await createEdge();
        await forwardCase.forward(
          senderId: _recipientId,
          beaconId: _beaconId,
          recipientIds: [_thirdId],
        );

        final contact = await _contact(writer, edgeId);
        expect(contact.outcome, 1);
        expect(contact.resolvedAt, isNotNull);
        final evidence = await _evidence(writer, 'contact:$edgeId:engaged');
        expect(evidence, isNotNull);
        expect(evidence!.subject, _recipientId);
        expect(evidence.object, _senderId);
        expect(evidence.retracted, isFalse);
      },
      skip: skipReason,
    );

    test(
      'sender cancels before resolution: resolved with NULL outcome, '
      'no evidence',
      () async {
        final edgeId = await createEdge();
        expect(
          await forwardCase.cancelForward(
            edgeId: edgeId,
            senderId: _senderId,
          ),
          isTrue,
        );

        final contact = await _contact(writer, edgeId);
        expect(contact.outcome, isNull);
        expect(contact.resolvedAt, isNotNull);
        expect(await _contactEvidenceCount(writer), 0);
      },
      skip: skipReason,
    );

    test(
      'deadline passes with nothing opened: the sweep records no evidence and '
      'leaves trust alone',
      () async {
        final edgeId = await createEdge();
        await pastDeadline(edgeId);

        await sweep.runDue();

        final contact = await _contact(writer, edgeId);
        expect(contact.outcome, outcomeNoEvidence);
        expect(contact.resolvedAt, isNotNull);
        expect(await _contactEvidenceCount(writer), 0);
      },
      skip: skipReason,
    );

    test(
      'sweep leaves edges before their deadline and already resolved edges',
      () async {
        final future = await createEdge();
        final cancelled = await createEdge(recipient: _thirdId);
        await forwardCase.cancelForward(
          edgeId: cancelled,
          senderId: _senderId,
        );
        await pastDeadline(cancelled);
        final cancelledBefore = await _contact(writer, cancelled);
        final due = await createEdge(recipient: _otherSenderId);
        await pastDeadline(due);

        await sweep.runDue();

        expect((await _contact(writer, due)).outcome, outcomeNoEvidence);
        expect(await _contact(writer, future), (
          outcome: null,
          resolvedAt: null,
        ));
        expect(await _contact(writer, cancelled), cancelledBefore);
        expect(await _contactEvidenceCount(writer), 0);
      },
      skip: skipReason,
    );

    test(
      'sweep keeps every outcome that was recorded before it',
      () async {
        final edgeId = await createEdge();
        await pastDeadline(edgeId);
        for (var outcome = outcomeEngaged; outcome <= 8; outcome++) {
          await seedContactOutcome(writer, edgeId, outcome);
          final before = await readContact(writer, edgeId);

          await sweep.runDue();

          expect(await readContact(writer, edgeId), before);
        }
        await seedContactOutcome(writer, edgeId, null);
        await sweep.runDue();
        expect((await _contact(writer, edgeId)).outcome, outcomeNoEvidence);
      },
      skip: skipReason,
    );

    test(
      'a second sweep changes neither the outcome nor its time',
      () async {
        final edgeId = await createEdge();
        await pastDeadline(edgeId);

        await sweep.runDue();
        final first = await _contact(writer, edgeId);
        await sweep.runDue();

        expect(first.outcome, outcomeNoEvidence);
        expect(await _contact(writer, edgeId), first);
        expect(await _contactEvidenceCount(writer), 0);
      },
      skip: skipReason,
    );

    test(
      'watching is neutral until the recipient stops watching',
      () async {
        final edgeId = await createEdge();
        Future<void> setInbox(int status) =>
            InboxRepository(database).setStatus(
              userId: _recipientId,
              beaconId: _beaconId,
              status: status,
              rejectionMessage: '',
            );
        await setInbox(1);
        await pastDeadline(edgeId);

        await sweep.runDue();
        expect(await _contact(writer, edgeId), (
          outcome: null,
          resolvedAt: null,
        ));

        await setInbox(0);
        await sweep.runDue();
        expect((await _contact(writer, edgeId)).outcome, outcomeNoEvidence);
        expect(await _contactEvidenceCount(writer), 0);
      },
      skip: skipReason,
    );

    test(
      'an edge locked on a second connection is skipped without waiting and '
      'resolved by the next run after the lock is gone',
      () async {
        final held = await createEdge();
        final free = await createEdge(recipient: _thirdId);
        await pastDeadline(held);
        await pastDeadline(free);
        final before = await readContact(writer, held);

        final holder = await Connection.open(
          target.databaseEnv.pgEndpoint,
          settings: target.databaseEnv.pgEndpointSettings,
        );
        try {
          await holder.execute('BEGIN');
          final locked = await holder.execute(
            Sql.named(
              'SELECT id FROM public.beacon_forward_edge '
              'WHERE id = @id FOR UPDATE',
            ),
            parameters: {'id': held},
          );
          expect(locked.single.single, held);

          // The lock outlives this call, so a sweep that waits for it fails
          // here instead of finishing late.
          await sweep.runDue().timeout(const Duration(seconds: 10));

          expect(await readContact(writer, held), before);
          expect(before.resolvedAt, isNull);
          expect((await _contact(writer, free)).outcome, outcomeNoEvidence);
          await holder.execute('ROLLBACK');
        } finally {
          await holder.close();
        }

        await sweep.runDue();
        expect((await _contact(writer, held)).outcome, outcomeNoEvidence);
      },
      skip: skipReason,
      tags: ['multi-connection'],
    );

    group('engaging with optional categories', () {
      for (final (route, engage) in [
        (
          'offering help',
          () => helpOfferCase.offerHelp(
            beaconId: _beaconId,
            userId: _recipientId,
            helpTypes: const ['pets'],
          ),
        ),
        (
          'forwarding on',
          () => forwardCase.forward(
            senderId: _recipientId,
            beaconId: _beaconId,
            recipientIds: [_thirdId],
            sharedReasonSlugs: const ['pets'],
          ),
        ),
      ]) {
        for (final outcome in [
          outcomeIgnored,
          outcomeRemoved,
          outcomeNotForMe,
          outcomeOpenedSilent,
          outcomePassedOver,
          outcomeNoEvidence,
        ]) {
          test('$route turns outcome $outcome into engaged', () async {
            final edgeId = await createEdge();
            await seedContactOutcome(writer, edgeId, outcome);
            final seeded = await readContact(writer, edgeId);
            final before = await _capabilityEvidence(writer);

            await engage();

            final contact = await readContact(writer, edgeId);
            expect(contact.outcome, outcomeEngaged);
            expect(contact.resolvedAt!.isAfter(seeded.resolvedAt!), isTrue);
            expect(await _liveContactEvidence(writer), [
              ('contact:$edgeId:engaged', _recipientId, _senderId, 6),
            ]);
            expect(await _capabilityEvidence(writer), before);
          }, skip: skipReason);
        }

        test("$route after can't help leaves that answer in place", () async {
          final edgeId = await createEdge();
          await seedContactOutcome(writer, edgeId, outcomeCantHelp);
          final seeded = await readContact(writer, edgeId);
          final before = await _capabilityEvidence(writer);

          await engage();

          expect(await readContact(writer, edgeId), seeded);
          expect(await _liveContactEvidence(writer), isEmpty);
          expect(await _capabilityEvidence(writer), before);
        }, skip: skipReason);
      }
    });

    group('an ignored contact from before the finer outcomes', () {
      for (final (route, engage) in [
        (
          'offering help',
          () => helpOfferCase.offerHelp(
            beaconId: _beaconId,
            userId: _recipientId,
          ),
        ),
        (
          'forwarding on',
          () => forwardCase.forward(
            senderId: _recipientId,
            beaconId: _beaconId,
            recipientIds: [_thirdId],
          ),
        ),
      ]) {
        test('$route retracts its noisy row and records engaged', () async {
          final edgeId = await createEdge();
          await pastDeadline(edgeId);
          await seedContactOutcome(writer, edgeId, outcomeIgnored);
          await writer.execute(
            Sql.named('''
INSERT INTO public.trust_evidence
  (id, subject_user_id, object_user_id, kind, count, source_key, beacon_id)
VALUES ('historicalnoisy', @recipient, @sender, 7, 1, @key, @beacon)
'''),
            parameters: {
              'recipient': _recipientId,
              'sender': _senderId,
              'key': 'contact:$edgeId:noisy',
              'beacon': _beaconId,
            },
          );

          await sweep.runDue();
          expect((await _contact(writer, edgeId)).outcome, outcomeIgnored);
          expect(
            (await _evidence(writer, 'contact:$edgeId:noisy'))!.retracted,
            isFalse,
          );

          await engage();

          expect((await _contact(writer, edgeId)).outcome, outcomeEngaged);
          expect(
            (await _evidence(writer, 'contact:$edgeId:noisy'))!.retracted,
            isTrue,
          );
          expect(await _liveContactEvidence(writer), [
            ('contact:$edgeId:engaged', _recipientId, _senderId, 6),
          ]);
        }, skip: skipReason);
      }
    });

    group('classification as of the deadline', () {
      // The sweep below always runs ten days after the deadline.
      final deadline = DateTime.now().toUtc().subtract(
        const Duration(days: 10),
      );
      final arrival = deadline.subtract(const Duration(days: 8));
      const hour = Duration(hours: 1);
      final inTime = arrival.add(const Duration(days: 2));
      const otherItem = 'Bcr0206other1';
      const secondItem = 'Bcr0206other2';

      Future<void> item(
        String id, {
        int kind = _request,
        String author = _thirdId,
      }) => writer.execute(
        Sql.named('''
INSERT INTO public.beacon
  (id, user_id, title, description, status, kind, is_discoverable,
   published_at)
VALUES (@id, @author, @title, '', 0, @kind, false, @at::timestamptz)
'''),
        parameters: {
          'id': id,
          'author': author,
          'title': kind == _postKind ? '' : 'Another item',
          'kind': kind,
          'at': arrival.subtract(const Duration(days: 30)).toIso8601String(),
        },
      );

      Future<String> forwarded(
        String beacon, {
        required DateTime at,
        String sender = _otherSenderId,
        String recipient = _recipientId,
        DateTime? due,
        DateTime? cancelledAt,
        bool invitation = false,
        bool exempt = false,
      }) async {
        final id =
            (await writer.execute(
                  Sql.named('''
INSERT INTO public.beacon_forward_edge
  (beacon_id, sender_id, recipient_id, created_at, cancelled_at,
   contact_resolved_at, contact_sweep_exempt)
VALUES (@beacon, @sender, @recipient, @at::timestamptz,
        @cancelled::timestamptz, @cancelled::timestamptz, @exempt)
RETURNING id
'''),
                  parameters: {
                    'beacon': beacon,
                    'sender': sender,
                    'recipient': recipient,
                    'at': at.toIso8601String(),
                    'cancelled': cancelledAt?.toIso8601String(),
                    'exempt': exempt,
                  },
                )).single.single!
                as String;
        if (due != null) {
          await writer.execute(
            Sql.named(
              'UPDATE public.beacon_forward_edge '
              'SET contact_deadline_at = @due::timestamptz WHERE id = @id',
            ),
            parameters: {'id': id, 'due': due.toIso8601String()},
          );
        }
        if (invitation) {
          await writer.execute(
            Sql.named(
              'INSERT INTO public.author_invite_edge (forward_edge_id) '
              'VALUES (@id)',
            ),
            parameters: {'id': id},
          );
        }
        return id;
      }

      Future<void> opened(
        String beacon, {
        required DateTime? at,
        String by = _recipientId,
      }) => seedOpening(writer, userId: by, beaconId: beacon, at: at);

      /// A valid comparison: another item, forwarded by somebody else before
      /// the recipient opened it inside the window.
      Future<void> passOver({int kind = _request}) async {
        await item(otherItem, kind: kind);
        await forwarded(otherItem, at: arrival.subtract(hour));
        await opened(otherItem, at: inTime);
      }

      /// Another item opened at [openedAt], with the given forwards first.
      Future<void> other(
        List<Future<Object?> Function()> forwards, {
        DateTime? openedAt,
      }) async {
        await item(otherItem);
        for (final forward in forwards) {
          await forward();
        }
        await opened(otherItem, at: openedAt ?? inTime);
      }

      /// The evaluated item. Its kind is fixed when it is created.
      Future<void> makeItem(int kind) async {
        await writer.execute(
          "DELETE FROM public.beacon WHERE id = '$_beaconId'",
        );
        await item(_beaconId, kind: kind, author: _authorId);
      }

      Future<String> evaluated({String sender = _senderId, DateTime? at}) =>
          forwarded(
            _beaconId,
            sender: sender,
            at: at ?? arrival,
            due: deadline,
          );

      const openedItem = {
        _request: outcomeOpenedSilent,
        _postKind: outcomeNoEvidence,
      };
      const passed = {
        _request: outcomePassedOver,
        _postKind: outcomePassedOver,
      };
      const nothing = {
        _request: outcomeNoEvidence,
        _postKind: outcomeNoEvidence,
      };

      final cases = <(String, Map<int, int>, Future<void> Function())>[
        // This item.
        for (final (moment, at) in [
          ('between arrival and deadline', inTime),
          ('exactly at the deadline', deadline),
          ('before this forward arrived', arrival.subtract(hour)),
          ('at an unrecorded time', null),
        ]) ...[
          (
            'this item opened $moment',
            openedItem,
            () => opened(_beaconId, at: at),
          ),
          (
            'this item opened $moment, and another one passed it over',
            openedItem,
            () async {
              await opened(_beaconId, at: at);
              await passOver();
            },
          ),
        ],
        (
          'this item opened only after the deadline',
          nothing,
          () => opened(_beaconId, at: deadline.add(hour)),
        ),
        (
          'this item opened only after the deadline, another one in time',
          passed,
          () async {
            await opened(_beaconId, at: deadline.add(hour));
            await passOver();
          },
        ),
        (
          'this item opened only by somebody else',
          nothing,
          () => opened(_beaconId, at: inTime, by: _thirdId),
        ),
        ('nothing opened', nothing, () async {}),

        // Another item that counts.
        ('another Request opened instead', passed, passOver),
        (
          'another Post opened instead',
          passed,
          () => passOver(kind: _postKind),
        ),
        (
          'another item opened exactly at the deadline',
          passed,
          () => other([
            () => forwarded(otherItem, at: arrival),
          ], openedAt: deadline),
        ),
        (
          'another item opened at the moment it was forwarded',
          passed,
          () => other([() => forwarded(otherItem, at: inTime)]),
        ),
        (
          'another item that arrived in the window and was opened after it',
          passed,
          () => other([
            () => forwarded(otherItem, at: inTime.subtract(hour)),
          ]),
        ),
        (
          'another item whose own contact was answered',
          passed,
          () => other([
            () async => seedContactOutcome(
              writer,
              await forwarded(otherItem, at: arrival),
              outcomeEngaged,
            ),
          ]),
        ),
        (
          'one other item opened too early and a second one in time',
          passed,
          () async {
            await other([
              () => forwarded(otherItem, at: arrival.subtract(hour * 2)),
            ], openedAt: arrival.subtract(hour));
            await item(secondItem);
            await forwarded(secondItem, at: arrival);
            await opened(secondItem, at: inTime);
          },
        ),

        // Another item opened at the wrong time.
        (
          'another item opened before this forward arrived',
          nothing,
          () => other([
            () => forwarded(otherItem, at: arrival.subtract(hour * 2)),
          ], openedAt: arrival.subtract(hour)),
        ),
        (
          'another item opened exactly when this forward arrived',
          nothing,
          () => other([
            () => forwarded(otherItem, at: arrival.subtract(hour)),
          ], openedAt: arrival),
        ),
        (
          'another item opened after the deadline',
          nothing,
          () => other([
            () => forwarded(otherItem, at: arrival),
          ], openedAt: deadline.add(hour)),
        ),
        (
          'another item opened at an unrecorded time',
          nothing,
          () async {
            await item(otherItem);
            await forwarded(otherItem, at: arrival);
            await opened(otherItem, at: null);
          },
        ),
        (
          'another item opened only by somebody else',
          nothing,
          () async {
            await item(otherItem, author: _authorId);
            await forwarded(otherItem, at: arrival);
            await opened(otherItem, at: inTime, by: _thirdId);
          },
        ),

        // Another item without an eligible forward.
        (
          'another item forwarded only after it was opened',
          nothing,
          () => other([
            () => forwarded(otherItem, at: inTime.add(hour)),
          ]),
        ),
        (
          'another item never forwarded to the recipient',
          nothing,
          () => other([
            () => forwarded(
              otherItem,
              at: arrival,
              recipient: _authorId,
            ),
          ]),
        ),
        for (final (label, kind) in [
          ('Request', _request),
          ('Post', _postKind),
        ])
          (
            "the recipient's own $label opened, though somebody sent it "
                'back to them',
            nothing,
            () async {
              await item(otherItem, kind: kind, author: _recipientId);
              await forwarded(otherItem, at: arrival);
              await opened(otherItem, at: inTime);
            },
          ),
        for (final (label, exempt) in [('warm', true), ('cold', false)])
          (
            'another item that came only as a $label author invitation',
            nothing,
            () => other([
              () => forwarded(
                otherItem,
                sender: _thirdId,
                at: arrival,
                invitation: true,
                exempt: exempt,
              ),
            ]),
          ),
        (
          'another item that came as an invitation and as a forward',
          passed,
          () => other([
            () => forwarded(
              otherItem,
              sender: _thirdId,
              at: arrival,
              invitation: true,
            ),
            () => forwarded(otherItem, at: arrival),
          ]),
        ),

        // The evaluated sender forwarded the other item too.
        (
          'another item forwarded only by the same sender',
          nothing,
          () => other([
            () => forwarded(otherItem, sender: _senderId, at: arrival),
          ]),
        ),
        for (final (moment, at, cancelledAt) in [
          ('before it was opened', inTime.subtract(hour), null),
          ('after it was opened', inTime.add(hour), null),
          (
            'and cancelled before it was opened',
            arrival,
            inTime.subtract(hour),
          ),
        ])
          (
            'another item the same sender forwarded too, $moment',
            nothing,
            () => other([
              () => forwarded(otherItem, at: arrival),
              () => forwarded(
                otherItem,
                sender: _senderId,
                at: at,
                cancelledAt: cancelledAt,
              ),
            ]),
          ),
        (
          'another item the same sender forwarded too, after the deadline',
          passed,
          () => other([
            () => forwarded(otherItem, at: arrival),
            () => forwarded(
              otherItem,
              sender: _senderId,
              at: deadline.add(hour),
            ),
          ]),
        ),
        (
          'another item the same sender forwarded to somebody else',
          passed,
          () => other([
            () => forwarded(otherItem, at: arrival),
            () => forwarded(
              otherItem,
              sender: _senderId,
              recipient: _authorId,
              at: arrival,
            ),
          ]),
        ),

        // Forwards that were cancelled.
        for (final (moment, cancelledAt, expected) in [
          ('after it was opened', inTime.add(hour), passed),
          ('after the deadline', deadline.add(hour), passed),
          ('before it was opened', inTime.subtract(hour), nothing),
          (
            'at the very moment it was opened (counts as before)',
            inTime,
            nothing,
          ),
        ])
          (
            'another item whose forward was cancelled $moment',
            expected,
            () => other([
              () => forwarded(
                otherItem,
                at: arrival,
                cancelledAt: cancelledAt,
              ),
            ]),
          ),
        (
          'another item with one cancelled and one active sender',
          passed,
          () => other([
            () => forwarded(
              otherItem,
              at: arrival,
              cancelledAt: inTime.subtract(hour),
            ),
            () => forwarded(otherItem, sender: _thirdId, at: arrival),
          ]),
        ),
        (
          'another item whose senders all cancelled before it was opened '
              'or forwarded after',
          nothing,
          () => other([
            () => forwarded(
              otherItem,
              at: arrival,
              cancelledAt: inTime.subtract(hour),
            ),
            () => forwarded(
              otherItem,
              sender: _thirdId,
              at: inTime.add(hour),
            ),
          ]),
        ),
        (
          'another item cancelled and forwarded again before it was opened',
          passed,
          () => other([
            () => forwarded(
              otherItem,
              at: arrival,
              cancelledAt: inTime.subtract(hour * 2),
            ),
            () => forwarded(otherItem, at: inTime.subtract(hour)),
          ]),
        ),
      ];

      for (final (kind, kindLabel) in [
        (_request, 'Request'),
        (_postKind, 'Post'),
      ]) {
        group('of a $kindLabel', () {
          for (final (description, expected, arrange) in cases) {
            test('$description: outcome ${expected[kind]}', () async {
              await makeItem(kind);
              final edgeId = await evaluated();
              await arrange();

              await sweep.runDue();

              final contact = await _contact(writer, edgeId);
              expect(contact.outcome, expected[kind]);
              expect(contact.resolvedAt, isNotNull);
              expect(await _noisyEvidenceCount(writer), 0);
            }, skip: skipReason);
          }

          test('judges each sender of the same item on their own', () async {
            await makeItem(kind);
            final fromA = await evaluated();
            final fromB = await evaluated(sender: _otherSenderId);
            final late = await evaluated(
              sender: _thirdId,
              at: inTime.add(hour),
            );
            // B also forwarded the item that was opened instead, so it passes
            // over A's forward but not B's. The third sender's forward arrived
            // after that opening, so it was not passed over either.
            await passOver();

            await sweep.runDue();

            expect(
              (await _contact(writer, fromA)).outcome,
              outcomePassedOver,
            );
            expect(
              (await _contact(writer, fromB)).outcome,
              outcomeNoEvidence,
            );
            expect(
              (await _contact(writer, late)).outcome,
              outcomeNoEvidence,
            );
          }, skip: skipReason);
        });
      }

      test('one opening is in time for a later deadline and late for an '
          'earlier one', () async {
        final early = await evaluated();
        final later = await forwarded(
          _beaconId,
          at: arrival,
          due: deadline.add(hour * 2),
        );
        await opened(_beaconId, at: deadline.add(hour));

        await sweep.runDue();

        expect((await _contact(writer, early)).outcome, outcomeNoEvidence);
        expect((await _contact(writer, later)).outcome, outcomeOpenedSilent);
      }, skip: skipReason);

      for (final (kind, kindLabel) in [
        (_request, 'Request'),
        (_postKind, 'Post'),
      ]) {
        test('author invitations to a $kindLabel stay unresolved, whatever was '
            'opened', () async {
          await makeItem(kind);
          final cold = await forwarded(
            _beaconId,
            sender: _authorId,
            at: arrival,
            due: deadline,
            invitation: true,
          );
          final warm = await forwarded(
            _beaconId,
            sender: _authorId,
            recipient: _thirdId,
            at: arrival,
            due: deadline,
            invitation: true,
            exempt: true,
          );
          final ordinary = await evaluated();
          await opened(_beaconId, at: inTime);

          await sweep.runDue();

          expect((await _contact(writer, ordinary)).outcome, openedItem[kind]);
          for (final edgeId in [cold, warm]) {
            expect(await _contact(writer, edgeId), (
              outcome: null,
              resolvedAt: null,
            ));
          }
        }, skip: skipReason);
      }

      group('has no effect on trust:', () {
        /// One edge per outcome; returns them with the outcome expected.
        Future<Map<String, int>> oneOfEach([int kind = _request]) async {
          await makeItem(kind);
          final silent = await evaluated();
          await opened(_beaconId, at: inTime);
          await item(secondItem, kind: kind);
          final skipped = await forwarded(
            secondItem,
            sender: _senderId,
            at: arrival,
            due: deadline,
          );
          await passOver();
          final unknown = await forwarded(
            _beaconId,
            sender: _senderId,
            recipient: _thirdId,
            at: arrival,
            due: deadline,
          );
          return {
            silent: openedItem[kind]!,
            skipped: outcomePassedOver,
            unknown: outcomeNoEvidence,
          };
        }

        for (final (kind, kindLabel) in [
          (_request, 'Request'),
          (_postKind, 'Post'),
        ]) {
          test(
            'a sweep over opened, passed over and unopened ${kindLabel}s '
            'writes no evidence, projects no pair and never passes through ignored',
            () async {
              final edges = await oneOfEach(kind);
              final capabilities = await _capabilityEvidence(writer);
              await installContactOutcomeAudit(writer);
              await clearContactOutcomeAudit(writer);
              await logTrustProjections(writer);
              addTearDown(() => stopLoggingTrustProjections(writer));

              await sweep.runDue();

              for (final MapEntry(key: edgeId, value: outcome)
                  in edges.entries) {
                expect((await _contact(writer, edgeId)).outcome, outcome);
                expect(
                  await auditedOutcomes(writer, edgeId),
                  isNot(contains(outcomeIgnored)),
                );
              }
              expect(await _contactEvidenceCount(writer), 0);
              expect(await loggedTrustProjections(writer), isEmpty);
              expect(await _capabilityEvidence(writer), capabilities);
            },
            skip: skipReason,
          );
        }

        for (final (route, engage) in [
          (
            'a help offer',
            (String beacon, String user) => helpOfferCase.offerHelp(
              beaconId: beacon,
              userId: user,
              helpTypes: const ['pets'],
            ),
          ),
          (
            'an onward forward',
            (String beacon, String user) => forwardCase.forward(
              senderId: user,
              beaconId: beacon,
              recipientIds: [_otherSenderId],
              sharedReasonSlugs: const ['pets'],
            ),
          ),
        ]) {
          test(
            '$route after the sweep turns 6, 7 and 8 on a Request into engaged',
            () async {
              final edges = await oneOfEach();
              final before = await _capabilityEvidence(writer);
              await sweep.runDue();
              expect(await _capabilityEvidence(writer), before);
              for (final MapEntry(key: edgeId, value: outcome)
                  in edges.entries) {
                expect((await _contact(writer, edgeId)).outcome, outcome);
                final edge = (await writer.execute(
                  Sql.named(
                    'SELECT beacon_id, recipient_id '
                    'FROM public.beacon_forward_edge WHERE id = @id',
                  ),
                  parameters: {'id': edgeId},
                )).single;
                final user = edge[1]! as String;

                await engage(edge[0]! as String, user);

                expect(
                  (await _contact(writer, edgeId)).outcome,
                  outcomeEngaged,
                );
                final engaged = await _evidence(
                  writer,
                  'contact:$edgeId:engaged',
                );
                expect(engaged, (
                  subject: user,
                  object: _senderId,
                  kind: 6,
                  retracted: false,
                ));
              }
              expect(await _noisyEvidenceCount(writer), 0);
              expect(await _capabilityEvidence(writer), before);
            },
            skip: skipReason,
          );
        }
      });
    });
  });

  final discoverabilityTarget = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_EMAIL_DISCOVERABILITY_PG_TEST_DB',
    defaultNamePrefix: 'tentura_test_email_discoverability',
  );
  _emailDiscoverabilityGroup(
    discoverabilityTarget,
    await pgSkipReason(discoverabilityTarget),
  );
}

/// Request or Post, as `beacon.kind` stores them.
const _request = 0;
const _postKind = 1;

Future<void> _resetFixture(Connection writer) async {
  await writer.execute('''
TRUNCATE TABLE
  public.trust_evidence,
  public.beacon_forward_edge,
  public.inbox_item,
  public.beacon,
  public."user"
CASCADE
''');
  for (final id in [
    _authorId,
    _senderId,
    _recipientId,
    _thirdId,
    _otherSenderId,
  ]) {
    await writer.execute('''
INSERT INTO public."user" (id, display_name, public_key)
VALUES ('$id', '$id', 'key-$id')
''');
  }
  await writer.execute('''
INSERT INTO public.beacon (id, user_id, title, description, status)
VALUES ('$_beaconId', '$_authorId', 'Contact beacon', 'desc', 0)
''');
}

Future<({int? outcome, DateTime? resolvedAt})> _contact(
  Connection writer,
  String edgeId,
) async {
  final row = (await writer.execute(
    Sql.named(
      'SELECT contact_outcome, contact_resolved_at '
      'FROM public.beacon_forward_edge WHERE id = @id',
    ),
    parameters: {'id': edgeId},
  )).single;
  return (outcome: row[0] as int?, resolvedAt: row[1] as DateTime?);
}

/// Live contact evidence as (source key, subject, object, kind).
Future<List<(String, String, String, int)>> _liveContactEvidence(
  Connection writer,
) async => [
  for (final r in await writer.execute(
    'SELECT source_key, subject_user_id, object_user_id, kind '
    'FROM public.trust_evidence '
    "WHERE source_key LIKE 'contact:%' AND retracted_at IS NULL "
    'ORDER BY source_key',
  ))
    (r[0]! as String, r[1]! as String, r[2]! as String, r[3]! as int),
];

Future<int> _contactEvidenceCount(Connection writer) async {
  final rows = await writer.execute(
    'SELECT count(*)::int FROM public.trust_evidence '
    "WHERE source_key LIKE 'contact:%'",
  );
  return rows.single.single! as int;
}

/// Rows of the capability event log and of the evidence built from it.
Future<List<Object?>> _capabilityEvidence(Connection writer) async =>
    (await writer.execute(
      'SELECT (SELECT count(*) FROM public.person_capability_event), '
      '(SELECT count(*) FROM public.capability_evidence_edge), '
      '(SELECT count(*) FROM public.capability_evidence_generation)',
    )).single.toList();

Future<int> _noisyEvidenceCount(Connection writer) async =>
    (await writer.execute(
          'SELECT count(*)::int FROM public.trust_evidence WHERE kind = 7',
        )).single.single!
        as int;

Future<({String subject, String object, int kind, bool retracted})?> _evidence(
  Connection writer,
  String sourceKey,
) async {
  final rows = await writer.execute(
    Sql.named(
      'SELECT subject_user_id, object_user_id, kind, retracted_at IS NOT NULL '
      'FROM public.trust_evidence WHERE source_key = @k',
    ),
    parameters: {'k': sourceKey},
  );
  if (rows.isEmpty) return null;
  final r = rows.single;
  return (
    subject: r[0]! as String,
    object: r[1]! as String,
    kind: r[2]! as int,
    retracted: r[3]! as bool,
  );
}

class _AllVisiblePeers extends Fake implements PersonVisibilityRepositoryPort {
  @override
  Future<Set<String>> personVisiblePeerIds({
    required String viewerId,
    required Iterable<String> peerIds,
    required String context,
  }) async => peerIds.toSet();
}

class _NoopForwardAttribution extends Fake
    implements ForwardAttributionRepositoryPort {}

// "Already on Tentura" resolution of an imported or typed email to a
// discoverable account. The seeded accounts verified their email before the
// server stored a keyed match digest for it: their verified-contact row has
// no digest, and only some of them ever saved the discoverability setting.
// The setting reads ON unless the account turned it off, so every entry point
// that answers "is this email on Tentura?" must match them, and must still
// answer only yes/no, never which account.
const _discoverKeyConfig = '1:email-discoverability-test-key';
const _discoverCaller = 'U1e9ac0000001';
const _noRowAccount = 'U1e9ac0000002';
const _offAccount = 'U1e9ac0000003';
const _digestAccount = 'U1e9ac0000004';
const _explicitOnAccount = 'U1e9ac0000005';
const _togglingAccount = 'U1e9ac0000006';
const _noRowEmail = 'legacy.default@example.com';
const _offEmail = 'legacy.optedout@example.com';
const _digestEmail = 'current.account@example.com';
const _explicitOnEmail = 'legacy.explicit@example.com';
const _togglingEmail = 'legacy.toggling@example.com';
const _unknownEmail = 'nobody.here@example.com';
const _discoverAccountIds = [
  _noRowAccount,
  _offAccount,
  _digestAccount,
  _explicitOnAccount,
  _togglingAccount,
];

void _emailDiscoverabilityGroup(DisposablePgTarget target, Object? skip) {
  group('Already on Tentura for accounts whose verified email has no stored '
      'match digest', () {
    late OAuthAuthorizeFixture db;

    Future<Map<String, Object?>> graphql(
      String query, {
      Map<String, Object?> variables = const {},
      String as = _discoverCaller,
    }) async {
      final token = getIt<AuthCase>().issueAccessToken(as).rawToken;
      final response = await db.api(
        Request(
          'POST',
          Uri.parse(db.origin).resolve('/api/v2/graphql'),
          headers: {
            'content-type': 'application/json',
            'authorization': 'Bearer $token',
          },
          body: jsonEncode({'query': query, 'variables': variables}),
        ),
      );
      final body = await response.readAsString();
      expect(response.statusCode, 200, reason: body);
      final reply = jsonDecode(body) as Map<String, Object?>;
      expect(reply['errors'], isNull, reason: body);
      return reply['data']! as Map<String, Object?>;
    }

    Future<bool?> appCheck(String email) async {
      final data = await graphql(
        r'mutation Check($value: String!) {'
        r' contactCheck(kind: "email", value: $value) { alreadyOnTentura } }',
        variables: {'value': email},
      );
      return (data['contactCheck']! as Map<String, Object?>)['alreadyOnTentura']
          as bool?;
    }

    Future<void> setDiscoverability(String account, {required bool on}) async {
      final data = await graphql(
        r'mutation Set($enabled: Boolean!) {'
        r' emailDiscoverabilitySet(enabled: $enabled) }',
        variables: {'enabled': on},
        as: account,
      );
      expect(data['emailDiscoverabilitySet'], on);
    }

    Future<(Map<int, Object?>, String)> appImport(
      List<(String, String)> rows,
    ) async {
      final data = await graphql(
        r'mutation Import($rows: [v2_PhantomImportContactInput!]!) {'
        r' phantomCreateBatch(rows: $rows, keepContacts: false) {'
        ' created { rowIndex id alreadyOnTentura } refused { rowIndex } } }',
        variables: {
          'rows': [
            for (final (name, email) in rows)
              {
                'name': name,
                'emails': [email],
              },
          ],
        },
      );
      final result = data['phantomCreateBatch']! as Map<String, Object?>;
      expect(result['refused'], isEmpty);
      return (
        {
          for (final row
              in (result['created']! as List<Object?>)
                  .cast<Map<String, Object?>>())
            row['rowIndex']! as int: row['alreadyOnTentura'],
        },
        jsonEncode(result),
      );
    }

    late McpProbe probe;
    late String mcpToken;

    /// The answer per email (looked up by email, not by position) plus the
    /// raw body for the no-account-reveal check.
    Future<(Map<String, Object?>, String)> mcpCheck(List<String> emails) async {
      final response = await probe.post(
        'tools/call',
        token: mcpToken,
        revision: legacyRevision,
        params: {
          'name': 'tentura_contacts_check',
          'arguments': {'emails': emails},
        },
      );
      final results = (readToolOutput(response)['results']! as List<Object?>)
          .cast<Map<String, Object?>>();
      return (
        {for (final row in results) row['email']! as String: row['result']},
        response.body,
      );
    }

    setUpAll(() async {
      db = await startTokenFixture(
        target,
        contactMatchHmacKeys: _discoverKeyConfig,
      );
      await _seedDiscoverabilityAccounts(db);
      await _runServerUpgradeWork(db);
      probe = createMcpProbe(
        db.api,
        Uri.parse(db.origin),
        requestContext: const {},
      );
      final code = await db.approveCode(
        browserSession: await db.session(user: _discoverCaller),
        scopes: ['tentura.read'],
      );
      mcpToken = (await expectIssuedTokens(await db.redeem(code))).access;
    });

    setUp(() async {
      // Every test starts with an unused daily quota, no cached answers and
      // no placeholders.
      await db.query(
        'TRUNCATE public.contact_check_usage, public.contact_check_cache',
      );
      await db.query(
        'DELETE FROM public.phantom WHERE owner_id = @owner',
        {'owner': _discoverCaller},
      );
    });

    group('in the app email check', () {
      test(
        'reports an account that never saved the setting as on Tentura',
        () async {
          expect(await appCheck(_noRowEmail), isTrue);
        },
      );

      test(
        'reports an account that explicitly turned the setting on '
        'as on Tentura',
        () async {
          expect(await appCheck(_explicitOnEmail), isTrue);
        },
      );

      test('matches an email typed with other case and spaces', () async {
        expect(await appCheck('  Current.Account@EXAMPLE.com '), isTrue);
        expect(await appCheck('  Legacy.Default@EXAMPLE.com '), isTrue);
      });

      test('does not match an account that turned the setting off', () async {
        expect(await appCheck(_offEmail), isFalse);
      });

      test(
        'matches an account whose email digest was written at verification, '
        'and not an email nobody verified',
        () async {
          expect(await appCheck(_digestEmail), isTrue);
          expect(await appCheck(_unknownEmail), isFalse);
        },
      );
    });

    test(
      'app contact import flags discoverable accounts as on Tentura, '
      'an opted-out or unknown email as not, without naming any account',
      () async {
        final (flags, body) = await appImport([
          ('Default friend', _noRowEmail),
          ('Opted-out friend', _offEmail),
          ('Digest friend', _digestEmail),
          ('Stranger', _unknownEmail),
          ('Explicit friend', _explicitOnEmail),
        ]);
        expect(flags, {0: true, 1: false, 2: true, 3: false, 4: true});
        for (final id in _discoverAccountIds) {
          expect(body, isNot(contains(id)));
        }
        final linked = await db.query(
          'SELECT count(*)::int FROM public.phantom '
          'WHERE owner_id = @owner AND merged_user_id IS NOT NULL',
          {'owner': _discoverCaller},
        );
        expect(
          linked.single.single,
          0,
          reason: 'A match only flags the placeholder; it never links it.',
        );
      },
    );

    test(
      'MCP contacts check answers on_tentura or not_found per email '
      'and never names the matched account',
      () async {
        final (answers, body) = await mcpCheck(const [
          _noRowEmail,
          _offEmail,
          _digestEmail,
          _unknownEmail,
          _explicitOnEmail,
        ]);
        expect(answers, {
          _noRowEmail: 'on_tentura',
          _offEmail: 'not_found',
          _digestEmail: 'on_tentura',
          _unknownEmail: 'not_found',
          _explicitOnEmail: 'on_tentura',
        });
        for (final id in _discoverAccountIds) {
          expect(body, isNot(contains(id)));
        }
      },
    );

    test(
      'a repeated MCP check follows the account turning the setting off '
      'and on again instead of replaying the earlier answer',
      () async {
        expect((await mcpCheck(const [_togglingEmail])).$1, {
          _togglingEmail: 'on_tentura',
        });
        await setDiscoverability(_togglingAccount, on: false);
        expect((await mcpCheck(const [_togglingEmail])).$1, {
          _togglingEmail: 'not_found',
        });
        expect(await appCheck(_togglingEmail), isFalse);
        await setDiscoverability(_togglingAccount, on: true);
        expect((await mcpCheck(const [_togglingEmail])).$1, {
          _togglingEmail: 'on_tentura',
        });
        expect(await appCheck(_togglingEmail), isTrue);
      },
    );

    test(
      'an account stays on Tentura after its placeholder was merged into it '
      'and then unlinked',
      () async {
        final (_, body) = await appImport([('Default friend', _noRowEmail)]);
        final created =
            ((jsonDecode(body) as Map<String, Object?>)['created']!
                        as List<Object?>)
                    .single!
                as Map<String, Object?>;
        final placeholder = created['id']! as String;

        // The account opens the owner's invite: the placeholder merges.
        final merged = await getIt<PhantomMergeCase>().merge(
          ownerId: _discoverCaller,
          phantomId: placeholder,
          userId: _noRowAccount,
          origin: PhantomMergeOrigin.inviteExisting.code,
        );
        expect(merged, isA<PhantomMerged>());
        // The owner unlinks it again.
        final undone = await graphql(
          r'mutation Undo($phantomId: String!) {'
          r' phantomUnmerge(phantomId: $phantomId) }',
          variables: {'phantomId': placeholder},
        );
        expect(undone['phantomUnmerge'], isTrue);
        final row = await db.query(
          'SELECT merged_user_id FROM public.phantom WHERE id = @id',
          {'id': placeholder},
        );
        expect(row.single.single, isNull);

        expect(await appCheck(_noRowEmail), isTrue);
        expect((await mcpCheck(const [_noRowEmail])).$1, {
          _noRowEmail: 'on_tentura',
        });
        // Re-importing the email finds the owner's unlinked placeholder
        // instead of creating a second one.
        final again = await graphql(
          r'mutation Import($rows: [v2_PhantomImportContactInput!]!) {'
          r' phantomCreateBatch(rows: $rows, keepContacts: false) {'
          ' created { rowIndex } existing { rowIndex id } } }',
          variables: {
            'rows': [
              {
                'name': 'Default again',
                'emails': [_noRowEmail],
              },
            ],
          },
        );
        expect(again['phantomCreateBatch'], {
          'created': isEmpty,
          'existing': [
            {'rowIndex': 0, 'id': placeholder},
          ],
        });
      },
    );
  }, skip: skip);
}

/// Replays what a deployed server does on the database when it starts after
/// an upgrade — schema migrations, the boot-time contact-key check, then one
/// round of the background task worker — so the assertions hold whichever of
/// those steps (or the lookup itself) makes these accounts matchable.
Future<void> _runServerUpgradeWork(OAuthAuthorizeFixture db) async {
  await migrateDbSchema(db.writer);
  await checkStoredContactMatchKeys(
    db.writer,
    getIt<Env>().contactMatchKeyRing,
  );
  final worker = await getIt.getAsync<TaskWorkerCase>();
  await worker.tick().timeout(const Duration(seconds: 30));
}

/// Accounts whose verified email has no match digest (one never saved the
/// setting, one turned it off, one turned it on, one toggles it during a
/// test) and one whose digest was written at verification (setting ON).
Future<void> _seedDiscoverabilityAccounts(OAuthAuthorizeFixture db) async {
  String key(int n) => pgTestPublicKey('email-discover', n);
  await db.query('''
INSERT INTO public."user" (id, display_name, public_key)
VALUES ('$_discoverCaller', 'Caller', '${key(1)}'),
       ('$_noRowAccount', 'Never saved', '${key(2)}'),
       ('$_offAccount', 'Turned off', '${key(3)}'),
       ('$_digestAccount', 'Digest account', '${key(4)}'),
       ('$_explicitOnAccount', 'Turned on', '${key(5)}'),
       ('$_togglingAccount', 'Toggling', '${key(6)}')
''');
  await db.query('''
INSERT INTO public.account_verified_contact
  (id, account_id, kind, value, last_source, match_hmac, hmac_key_version)
VALUES
  ('legacy-on', '$_noRowAccount', 'email', '$_noRowEmail', 'email_otp', NULL, NULL),
  ('legacy-off', '$_offAccount', 'email', '$_offEmail', 'email_otp', NULL, NULL),
  ('legacy-explicit', '$_explicitOnAccount', 'email', '$_explicitOnEmail', 'email_otp', NULL, NULL),
  ('legacy-toggling', '$_togglingAccount', 'email', '$_togglingEmail', 'email_otp', NULL, NULL)
''');
  final hash = getIt<Env>().contactMatchKeyRing.hashNormalizedEmailForWrite(
    _digestEmail,
  );
  await db.query(
    '''
INSERT INTO public.account_verified_contact
  (id, account_id, kind, value, last_source, match_hmac, hmac_key_version)
VALUES ('current', @id, 'email', @email, 'email_otp',
        decode(@hash, 'hex'), @version)
''',
    {
      'id': _digestAccount,
      'email': _digestEmail,
      'hash': hash.digest.toString(),
      'version': hash.version,
    },
  );
  await db.query('''
INSERT INTO public.user_privacy_setting (user_id, enabled)
VALUES ('$_offAccount', false), ('$_digestAccount', true),
       ('$_explicitOnAccount', true)
''');
}
