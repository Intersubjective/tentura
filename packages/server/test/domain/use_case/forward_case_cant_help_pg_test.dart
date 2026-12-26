@Tags(['pg'])
library;

import 'dart:convert';

import 'package:logging/logging.dart';
import 'package:mockito/mockito.dart';
import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

import 'package:tentura_root/domain/entity/beacon_status.dart';
import 'package:tentura_server/data/database/tentura_db.dart'
    hide isNotNull, isNull;
import 'package:tentura_server/data/repository/attention_dispatch_repository.dart';
import 'package:tentura_server/data/repository/beacon_access_repository.dart';
import 'package:tentura_server/data/repository/beacon_repository.dart';
import 'package:tentura_server/data/repository/beacon_room_notification_context_repository.dart';
import 'package:tentura_server/data/repository/beacon_room_repository.dart';
import 'package:tentura_server/data/repository/capability_evidence_repository.dart';
import 'package:tentura_server/data/repository/commitment_repository.dart';
import 'package:tentura_server/data/repository/forward_edge_repository.dart';
import 'package:tentura_server/data/repository/help_offer_repository.dart';
import 'package:tentura_server/data/repository/inbox_repository.dart';
import 'package:tentura_server/data/repository/mutating_unit_of_work.dart';
import 'package:tentura_server/data/repository/user_repository.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/port/forward_attribution_repository_port.dart';
import 'package:tentura_server/domain/port/invite_genealogy_repository_port.dart';
import 'package:tentura_server/domain/port/person_visibility_repository_port.dart';
import 'package:tentura_server/domain/use_case/attention_intent_case.dart';
import 'package:tentura_server/domain/use_case/forward_case.dart';
import 'package:tentura_server/domain/use_case/transactional_attention_case.dart';

import '../../support/disposable_pg_target.dart';
import '../../support/fake_beacon_access_guard.dart';
import '../../support/fake_user_block_repository.dart';
import '../../support/forward_contact_probe.dart';
import '../../support/mocks/invite_seed_prompt_repository_mock.dart';

const _beaconId = 'Bcanthelp01';
const _postId = 'Bcanthelp02';
const _authorId = 'Ucanthauth1';
const _recipientId = 'Ucanthrcp01';
const _strangerId = 'Ucanthstr01';
const _senderId = 'Ucanthsnd01';
const _otherSenderId = 'Ucanthsnd02';
const _otherRequestId = 'Bcanthelp03';

/// #486 — «Can't help» on a forwarded Request tells the author, with the
/// recipient's note, once; nobody else hears the reason.
Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_FORWARD_CANT_HELP_TEST_DB',
    defaultNamePrefix: 'tentura_test_cant_help',
  );
  final reachable = await canReachPostgresAdmin(target);
  final skipReason = reachable
      ? false
      : 'Postgres admin database not reachable for disposable test target';

  group('ForwardCase.cantHelp (#486)', () {
    late DisposablePgWriterSession session;
    late Connection writer;
    late TenturaDb database;
    late ForwardCase forwardCase;
    late ForwardEdgeRepository forwardEdges;

    setUpAll(() async {
      if (skipReason != false) return;
      session = await setUpDisposablePgWriter(target: target);
      writer = session.writer;
      database = openDisposablePgDatabase(target);
      final env = target.databaseEnv;
      final logger = Logger('ForwardCaseCantHelpPgTest');
      final helpOffers = HelpOfferRepository(database);
      final commitments = CommitmentRepository(database);
      forwardEdges = ForwardEdgeRepository(database);
      await installContactOutcomeAudit(writer);
      forwardCase = ForwardCase(
        forwardEdges,
        _NoopForwardAttribution(),
        helpOffers,
        InboxRepository(database),
        CapabilityEvidenceRepository(database),
        BeaconRepository(database),
        FakeUserBlockRepository(),
        _AllVisiblePeers(),
        FakeBeaconAccessGuard(),
        attention: TransactionalAttentionCase(
          MutatingUnitOfWork(database),
          AttentionDispatchRepository(database, logger),
        ),
        attentionIntents: AttentionIntentCase(
          BeaconRoomNotificationContextRepository(
            BeaconRoomRepository(database),
            database,
            helpOffers,
            commitments,
          ),
          UserRepository(
            env,
            database,
            _NoopInviteGenealogyRepository(),
            InviteSeedPromptRepositoryMock(),
          ),
          BeaconAccessRepository(database),
          FakeUserBlockRepository(),
        ),
        env: env,
        logger: logger,
      );
    });

    setUp(() async {
      if (skipReason != false) return;
      await writer.execute('''
TRUNCATE TABLE
  public.notification_outbox,
  public.attention_occurrence_recipient,
  public.attention_occurrence,
  public.inbox_item,
  public.beacon,
  public."user"
CASCADE
''');
      for (final (id, name) in [
        (_authorId, 'Author'),
        (_recipientId, 'Nina Mover'),
        (_strangerId, 'Stranger'),
      ]) {
        await writer.execute('''
INSERT INTO public."user" (id, display_name, public_key)
VALUES ('$id', '$name', 'key-$id')
''');
      }
      await writer.execute('''
INSERT INTO public.beacon (id, user_id, title, description, status)
VALUES ('$_beaconId', '$_authorId', 'Moving day', 'desc',
  ${BeaconStatus.open.smallintValue})
''');
      await writer.execute('''
INSERT INTO public.inbox_item (user_id, beacon_id, status)
VALUES ('$_recipientId', '$_beaconId', 0)
''');
    });

    tearDownAll(() async {
      if (skipReason != false) return;
      await tearDownDisposablePgWriter(session: session, drift: database);
    });

    Future<List<Map<String, Object?>>> receipts(String accountId) async {
      final rows = await writer.execute('''
SELECT requires_action, presentation_payload::text
FROM public.notification_outbox
WHERE account_id = '$accountId' AND presentation_key = 'forward_declined'
''');
      return [
        for (final r in rows)
          {
            'requiresAction': r[0],
            'payload': jsonDecode(r[1]! as String),
          },
      ];
    }

    Future<(int, String)> inboxRow() async {
      final rows = await writer.execute('''
SELECT status, rejection_message FROM public.inbox_item
WHERE user_id = '$_recipientId' AND beacon_id = '$_beaconId'
''');
      return (rows.single[0]! as int, rows.single[1]! as String);
    }

    test('declines the row and tells the author, with the note', () async {
      final ok = await forwardCase.cantHelp(
        beaconId: _beaconId,
        userId: _recipientId,
        message: '  Away that weekend  ',
      );
      expect(ok, isTrue);
      expect(await inboxRow(), (2, 'Away that weekend'));
      final author = await receipts(_authorId);
      expect(author, hasLength(1));
      expect(author.single['requiresAction'], isFalse);
      final payload = author.single['payload']! as Map;
      expect(payload['targetEntityId'], _recipientId);
      expect(payload['eventType'], 'forwardDeclined');
      expect(payload['excerpt'], 'Away that weekend');
      expect(payload['actorUserId'], _recipientId);
      expect(await receipts(_recipientId), isEmpty);
    }, skip: skipReason);

    test('saving the note again does not tell the author twice', () async {
      await forwardCase.cantHelp(beaconId: _beaconId, userId: _recipientId);
      await forwardCase.cantHelp(
        beaconId: _beaconId,
        userId: _recipientId,
        message: 'Sorry',
      );
      expect(await inboxRow(), (2, 'Sorry'));
      expect(await receipts(_authorId), hasLength(1));
    }, skip: skipReason);

    test('someone with an active help offer is refused', () async {
      await writer.execute('''
INSERT INTO public.beacon_help_offer (beacon_id, user_id, message)
VALUES ('$_beaconId', '$_recipientId', 'I can help')
''');
      expect(
        await forwardCase.cantHelp(beaconId: _beaconId, userId: _recipientId),
        isFalse,
      );
      expect((await inboxRow()).$1, 0);
      expect(await receipts(_authorId), isEmpty);
    }, skip: skipReason);

    test('a Request that never reached the viewer is refused', () async {
      expect(
        await forwardCase.cantHelp(beaconId: _beaconId, userId: _strangerId),
        isFalse,
      );
      expect(await receipts(_authorId), isEmpty);
    }, skip: skipReason);

    test('a closed-before-you-answered row stays as it is', () async {
      // The tombstone guard (m0246) admits this only as the beacon trigger.
      await writer.runTx((tx) async {
        await tx.execute(
          "SELECT set_config('tentura.allow_inbox_tombstone_transition', "
          "'1', true)",
        );
        await tx.execute('''
UPDATE public.inbox_item
SET status = 3, before_response_terminal_at = now()
WHERE user_id = '$_recipientId' AND beacon_id = '$_beaconId'
''');
      });
      expect(
        await forwardCase.cantHelp(beaconId: _beaconId, userId: _recipientId),
        isFalse,
      );
      expect((await inboxRow()).$1, 3);
      expect(await receipts(_authorId), isEmpty);
    }, skip: skipReason);

    test('a Post has no «Can’t help»', () async {
      await writer.execute('''
INSERT INTO public.beacon (id, user_id, title, description, status, kind,
  is_discoverable)
VALUES ('$_postId', '$_authorId', '', '', 0, 1, false)
''');
      await expectLater(
        forwardCase.cantHelp(beaconId: _postId, userId: _recipientId),
        throwsA(isA<BeaconNotRequestException>()),
      );
    }, skip: skipReason);

    group('answers on the forwards that brought the Request', () {
      late String edgeId;

      Future<String> edge({
        String sender = _senderId,
        String recipient = _recipientId,
        String beacon = _beaconId,
      }) async {
        await forwardEdges.create(
          beaconId: beacon,
          senderId: sender,
          recipientId: recipient,
          note: 'Could you help?',
        );
        return (await forwardEdges.findActiveEdge(
          beaconId: beacon,
          senderId: sender,
          recipientId: recipient,
        ))!.id;
      }

      Future<void> setInboxStatus(int status) => writer.execute(
        'UPDATE public.inbox_item SET status = $status '
        "WHERE user_id = '$_recipientId' AND beacon_id = '$_beaconId'",
      );

      Future<void> dismiss({String privateNote = ''}) => dismissPlainly(
        writer,
        userId: _recipientId,
        beaconId: _beaconId,
        privateNote: privateNote,
      );

      /// Account and presentation of every receipt anybody holds.
      Future<List<(String, String?)>> everyReceipt() async => [
        for (final row in await writer.execute(
          'SELECT account_id, presentation_key '
          'FROM public.notification_outbox ORDER BY account_id',
        ))
          (row[0]! as String, row[1] as String?),
      ];

      const authorToldOnce = [(_authorId, 'forward_declined')];

      Future<bool> cantHelp([String message = '']) => forwardCase.cantHelp(
        beaconId: _beaconId,
        userId: _recipientId,
        message: message,
      );

      setUp(() async {
        if (skipReason != false) return;
        for (final id in [_senderId, _otherSenderId]) {
          await writer.execute(
            'INSERT INTO public."user" (id, display_name, public_key) '
            "VALUES ('$id', '$id', 'key-$id')",
          );
        }
        await writer.execute("""
INSERT INTO public.beacon (id, user_id, title, description, status)
VALUES ('$_otherRequestId', '$_authorId', 'Another day', 'desc',
  ${BeaconStatus.open.smallintValue})
""");
        edgeId = await edge();
        await clearContactOutcomeAudit(writer);
      });

      for (final note in ['', 'Away that weekend']) {
        final withNote = note.isEmpty ? 'without a note' : 'with a note';

        test("«Can't help» $withNote is recorded as can't help from the start "
            'and tells only the author, once', () async {
          expect(await cantHelp(note), isTrue);

          expect(await auditedOutcomes(writer, edgeId), [
            outcomeCantHelp,
          ], reason: 'never recorded as removed on the way');
          expect((await readContact(writer, edgeId)).resolvedAt, isNotNull);
          expect(await inboxRow(), (2, note));
          expect(await everyReceipt(), authorToldOnce);
        }, skip: skipReason);

        test('a plain dismissal $withNote is recorded as removed '
            'and tells nobody', () async {
          await dismiss(privateNote: note);

          expect(await auditedOutcomes(writer, edgeId), [outcomeRemoved]);
          expect((await readContact(writer, edgeId)).resolvedAt, isNotNull);
          expect(await everyReceipt(), isEmpty);
        }, skip: skipReason);
      }

      test(
        'a Request passed on through ForwardCase is an ordinary forward: '
        "dismissing it means removed, «Can't help» means can't help",
        () async {
          for (final viaCantHelp in [false, true]) {
            final recipient = viaCantHelp ? _otherSenderId : _strangerId;
            await forwardCase.forward(
              senderId: _senderId,
              beaconId: _beaconId,
              recipientIds: [recipient],
            );
            final forwarded = (await forwardEdges.findActiveEdge(
              beaconId: _beaconId,
              senderId: _senderId,
              recipientId: recipient,
            ))!.id;
            if (viaCantHelp) {
              await forwardCase.cantHelp(
                beaconId: _beaconId,
                userId: recipient,
              );
            } else {
              await dismissPlainly(
                writer,
                userId: recipient,
                beaconId: _beaconId,
              );
            }
            expect(
              (await readContact(writer, forwarded)).outcome,
              viaCantHelp ? outcomeCantHelp : outcomeRemoved,
            );
          }
        },
        skip: skipReason,
      );

      for (final (before, after) in [
        (null, outcomeCantHelp),
        (outcomeEngaged, outcomeEngaged),
        (outcomeCantHelp, outcomeCantHelp),
        (outcomeIgnored, outcomeCantHelp),
        (outcomeRemoved, outcomeCantHelp),
        (outcomeNotForMe, outcomeCantHelp),
        (outcomeOpenedSilent, outcomeCantHelp),
        (outcomePassedOver, outcomeCantHelp),
        (outcomeNoEvidence, outcomeCantHelp),
      ]) {
        test("«Can't help» turns outcome ${before ?? 'none'} into $after "
            'and leaves the read receipt as it was', () async {
          for (final read in [false, true]) {
            if (read) {
              await forwardEdges.markAsRead(edgeId, _recipientId);
              await setInboxStatus(0);
            }
            await seedContactOutcome(writer, edgeId, before);
            final seeded = await readContact(writer, edgeId);
            expect(seeded.readAt, read ? isNotNull : isNull);

            expect(await cantHelp('Sorry'), isTrue);

            final contact = await readContact(writer, edgeId);
            expect(contact.outcome, after);
            expect(contact.resolvedAt, isNotNull);
            expect(contact.readAt, seeded.readAt);
            if (before == outcomeCantHelp) {
              expect(contact.resolvedAt, seeded.resolvedAt);
            }
          }
        }, skip: skipReason);
      }

      test("«Can't help» answers both people who passed the Request on, "
          'and the author hears it once', () async {
        final second = await edge(sender: _otherSenderId);
        await seedContactOutcome(writer, second, outcomeOpenedSilent);
        await clearContactOutcomeAudit(writer);

        expect(await cantHelp(), isTrue);

        for (final id in [edgeId, second]) {
          expect(await auditedOutcomes(writer, id), [outcomeCantHelp]);
        }
        expect(await everyReceipt(), authorToldOnce);
      }, skip: skipReason);

      for (final removal in [outcomeRemoved, outcomeNotForMe]) {
        test(
          "«Can't help» after a private removal ($removal) is a new answer "
          'the author hears once; repeating it only edits the note',
          () async {
            await dismiss(privateNote: 'Private reason');
            await seedContactOutcome(writer, edgeId, removal);
            expect(await everyReceipt(), isEmpty);
            await clearContactOutcomeAudit(writer);

            expect(await cantHelp('Away that weekend'), isTrue);

            expect(await inboxRow(), (2, 'Away that weekend'));
            expect(await auditedOutcomes(writer, edgeId), [outcomeCantHelp]);
            expect(await everyReceipt(), authorToldOnce);
            final told = (await receipts(_authorId)).single['payload']! as Map;
            expect(told['excerpt'], 'Away that weekend');
            final answered = await readContact(writer, edgeId);

            expect(await cantHelp('Next week too'), isTrue);

            expect(await inboxRow(), (2, 'Next week too'));
            expect(await readContact(writer, edgeId), answered);
            expect(await everyReceipt(), authorToldOnce);
          },
          skip: skipReason,
        );
      }

      test('a note edit on a rejected Request nobody removed privately '
          'tells nobody', () async {
        // Already rejected, the live forward was answered by engaging, and
        // the only removal sits on a forward its sender has cancelled.
        final cancelled = await edge(sender: _otherSenderId);
        await writer.execute(
          'UPDATE public.beacon_forward_edge SET cancelled_at = now() '
          "WHERE id = '$cancelled'",
        );
        await dismiss();
        await seedContactOutcome(writer, edgeId, outcomeEngaged);
        await seedContactOutcome(writer, cancelled, outcomeRemoved);
        final before = [
          await readContact(writer, edgeId),
          await readContact(writer, cancelled),
        ];

        expect(await cantHelp('Just a note'), isTrue);

        expect(await inboxRow(), (2, 'Just a note'));
        expect([
          await readContact(writer, edgeId),
          await readContact(writer, cancelled),
        ], before);
        expect(await everyReceipt(), isEmpty);
      }, skip: skipReason);

      group('a refused answer changes no contact and tells nobody:', () {
        Future<void> expectRefused({
          required String userId,
          int? seeded = outcomeRemoved,
        }) async {
          await seedContactOutcome(writer, edgeId, seeded);
          final before = await readContact(writer, edgeId);
          expect(
            await forwardCase.cantHelp(
              beaconId: _beaconId,
              userId: userId,
              message: 'No',
            ),
            isFalse,
          );
          expect(await readContact(writer, edgeId), before);
          expect(await everyReceipt(), isEmpty);
        }

        test('someone the Request never reached', () async {
          await expectRefused(userId: _strangerId, seeded: null);
        }, skip: skipReason);

        for (final status in [3, 4]) {
          test(
            'a Request that ended before the answer (status $status)',
            () async {
              // The tombstone guard (m0246) admits this only as the beacon
              // trigger.
              await writer.runTx((tx) async {
                await tx.execute(
                  "SELECT set_config('tentura.allow_inbox_tombstone_transition', "
                  "'1', true)",
                );
                await tx.execute(
                  'UPDATE public.inbox_item SET status = $status, '
                  'before_response_terminal_at = now() '
                  "WHERE user_id = '$_recipientId' "
                  "AND beacon_id = '$_beaconId'",
                );
              });
              await expectRefused(userId: _recipientId, seeded: null);
              await expectRefused(userId: _recipientId);
            },
            skip: skipReason,
          );
        }

        test('someone who is helping', () async {
          await writer.execute("""
INSERT INTO public.beacon_help_offer (beacon_id, user_id, message)
VALUES ('$_beaconId', '$_recipientId', 'I can help')
""");
          await expectRefused(userId: _recipientId, seeded: outcomeEngaged);
          await expectRefused(userId: _recipientId);
        }, skip: skipReason);
      });

      for (final viaCantHelp in [true, false]) {
        test("${viaCantHelp ? "«Can't help»" : 'a dismissal'} answers only the "
            "viewer's own live forwards of that Request", () async {
          final cancelled = await edge(sender: _otherSenderId);
          await writer.execute(
            'UPDATE public.beacon_forward_edge SET cancelled_at = now() '
            "WHERE id = '$cancelled'",
          );
          final others = [
            cancelled,
            await edge(recipient: _authorId),
            await edge(recipient: _strangerId),
            await edge(beacon: _otherRequestId),
          ];
          Future<List<ContactState>> states() async => [
            for (final id in others) await readContact(writer, id),
          ];
          final before = await states();

          if (viaCantHelp) {
            expect(await cantHelp(), isTrue);
          } else {
            await dismiss();
          }

          expect(await states(), before);
          expect(
            (await readContact(writer, edgeId)).outcome,
            viaCantHelp ? outcomeCantHelp : outcomeRemoved,
          );

          // The same on a cancelled forward the deadline had already closed.
          await seedContactOutcome(writer, cancelled, outcomePassedOver);
          await setInboxStatus(0);
          final closed = await readContact(writer, cancelled);
          if (viaCantHelp) {
            expect(await cantHelp(), isTrue);
          } else {
            await dismiss();
          }
          expect(await readContact(writer, cancelled), closed);
        }, skip: skipReason);

        test("${viaCantHelp ? "«Can't help»" : 'a dismissal'} by the Request "
            'author leaves a forward to them unanswered', () async {
          final toAuthor = await edge(recipient: _authorId);
          await writer.execute("""
INSERT INTO public.inbox_item (user_id, beacon_id, status)
VALUES ('$_authorId', '$_beaconId', 0)
ON CONFLICT (user_id, beacon_id) DO UPDATE SET status = 0
""");
          if (viaCantHelp) {
            await forwardCase.cantHelp(
              beaconId: _beaconId,
              userId: _authorId,
            );
          } else {
            await dismissPlainly(
              writer,
              userId: _authorId,
              beaconId: _beaconId,
            );
          }
          final contact = await readContact(writer, toAuthor);
          expect(contact.outcome, isNull);
          expect(contact.resolvedAt, isNull);
          expect(await everyReceipt(), isEmpty);
        }, skip: skipReason);
      }
    });
  }, skip: skipReason);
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

final class _NoopInviteGenealogyRepository extends Fake
    implements InviteGenealogyRepositoryPort {}
