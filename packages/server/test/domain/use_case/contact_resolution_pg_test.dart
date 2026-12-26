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
        sweep = ContactResolutionSweepCase(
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
      'deadline passes unresolved: sweep records noisy and resolves as ignored',
      () async {
        final edgeId = await createEdge();
        await pastDeadline(edgeId);

        await sweep.runDue();

        final contact = await _contact(writer, edgeId);
        expect(contact.outcome, 3);
        expect(contact.resolvedAt, isNotNull);
        final evidence = await _evidence(writer, 'contact:$edgeId:noisy');
        expect(evidence, isNotNull);
        expect(evidence!.subject, _recipientId);
        expect(evidence.object, _senderId);
        expect(evidence.kind, 7);
        expect(evidence.retracted, isFalse);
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

        await sweep.runDue();

        expect((await _contact(writer, future)).resolvedAt, isNull);
        expect((await _contact(writer, cancelled)).outcome, isNull);
        expect(await _contactEvidenceCount(writer), 0);
      },
      skip: skipReason,
    );

    test(
      'sweep is idempotent: a second run adds no second noisy row',
      () async {
        final edgeId = await createEdge();
        await pastDeadline(edgeId);

        await sweep.runDue();
        await sweep.runDue();

        expect(await _contactEvidenceCount(writer), 1);
        expect((await _contact(writer, edgeId)).outcome, 3);
      },
      skip: skipReason,
    );

    test(
      'watching is neutral: no evidence after the deadline sweep',
      () async {
        final edgeId = await createEdge();
        await InboxRepository(database).setStatus(
          userId: _recipientId,
          beaconId: _beaconId,
          status: 1,
          rejectionMessage: '',
        );
        await pastDeadline(edgeId);

        await sweep.runDue();

        expect(await _contactEvidenceCount(writer), 0);
        expect((await _contact(writer, edgeId)).outcome, isNot(3));
      },
      skip: skipReason,
    );

    test(
      'late engagement after ignored retracts noisy and records engaged',
      () async {
        final edgeId = await createEdge();
        await pastDeadline(edgeId);
        await sweep.runDue();
        expect((await _contact(writer, edgeId)).outcome, 3);

        await helpOfferCase.offerHelp(
          beaconId: _beaconId,
          userId: _recipientId,
        );

        final noisy = await _evidence(writer, 'contact:$edgeId:noisy');
        expect(noisy, isNotNull);
        expect(noisy!.retracted, isTrue);
        final engaged = await _evidence(writer, 'contact:$edgeId:engaged');
        expect(engaged, isNotNull);
        expect(engaged!.retracted, isFalse);
        expect((await _contact(writer, edgeId)).outcome, 1);
      },
      skip: skipReason,
    );

    test(
      'late forward after ignored retracts noisy and records engaged',
      () async {
        final edgeId = await createEdge();
        await pastDeadline(edgeId);
        await sweep.runDue();

        await forwardCase.forward(
          senderId: _recipientId,
          beaconId: _beaconId,
          recipientIds: [_thirdId],
        );

        expect(
          (await _evidence(writer, 'contact:$edgeId:noisy'))!.retracted,
          isTrue,
        );
        expect(
          (await _evidence(writer, 'contact:$edgeId:engaged'))!.retracted,
          isFalse,
        );
        expect((await _contact(writer, edgeId)).outcome, 1);
      },
      skip: skipReason,
    );

    group('a late answer by engaging', () {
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

            await engage();

            final contact = await readContact(writer, edgeId);
            expect(contact.outcome, outcomeEngaged);
            expect(contact.resolvedAt!.isAfter(seeded.resolvedAt!), isTrue);
            expect(await _liveContactEvidence(writer), [
              ('contact:$edgeId:engaged', _recipientId, _senderId, 6),
            ]);
          }, skip: skipReason);
        }

        test("$route after can't help leaves that answer in place", () async {
          final edgeId = await createEdge();
          await seedContactOutcome(writer, edgeId, outcomeCantHelp);
          final seeded = await readContact(writer, edgeId);

          await engage();

          expect(await readContact(writer, edgeId), seeded);
          expect(await _liveContactEvidence(writer), isEmpty);
        }, skip: skipReason);
      }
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
  for (final id in [_authorId, _senderId, _recipientId, _thirdId]) {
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
