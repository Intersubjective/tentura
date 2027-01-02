@Tags(['pg', 'mr', 'repo-files'])
library;

import 'dart:async';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:injectable/injectable.dart' show Environment;
import 'package:logging/logging.dart';
import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/data/database/migration/_migrations.dart';
import 'package:tentura_server/domain/entity/account_credential_entity.dart';
import 'package:tentura_server/domain/use_case/credential_auth_case.dart';
import 'package:tentura_server/domain/use_case/phantom_merge_case.dart';
import 'package:tentura_server/domain/use_case/task_worker_case.dart';
import 'package:tentura_server/env.dart';
import 'package:tentura_server/utils/id.dart';

import '../agent/authorize/oauth_authorize_pg_fixture.dart';
import '../agent/client/agent_client_pg_fixture.dart';
import '../agent/mcp/mcp_phantom_lifecycle_fixture.dart';
import '../support/disposable_pg_target.dart';
import 'statement_contract_fixture.dart' show artifact;

const _legacy = [
  'person_capability_event',
  'capability_evidence_edge',
  'capability_evidence_generation',
  'capability_routing_mute',
  'ego_witness_window',
  'beacon_closure_acknowledgement',
  'phantom_capability_label',
];

Future<void> _hide(Connection writer) async {
  // Keep the FKs (including account-erasure cascades) but break SQL by name.
  await writer.runTx((tx) async {
    for (final table in _legacy) {
      await tx.execute('ALTER TABLE public.$table RENAME TO hidden_$table');
    }
  });
  addTearDown(
    () => writer.runTx((tx) async {
      for (final table in _legacy) {
        await tx.execute('ALTER TABLE public.hidden_$table RENAME TO $table');
      }
    }),
  );
}

// A fresh graph per test makes every periodic job due, with no prepared
// statements or leases from a previous test. Never fall back to a shared DB.
Future<Connection> _boot(
  DisposablePgWriterSession session,
  String environment,
) async {
  if (environment == Environment.prod) {
    final versions = await session.writer.execute(
      'SELECT version FROM schema_version ORDER BY version COLLATE "C"',
    );
    expect(
      versions.map((row) => row.single),
      migrationsForTesting
          .map((m) => m.version)
          .takeWhile((v) => v.compareTo('0436') <= 0),
    );
    final tables = await session.writer.execute(
      "SELECT tablename FROM pg_tables WHERE schemaname='public'",
    );
    expect(tables.map((row) => row.single), containsAll(_legacy));
    await _hide(session.writer);
  }
  final db = session.target.databaseEnv;
  addTearDown(() => getIt.reset());
  await configureDependencies(
    Env(
      environment: environment,
      serverUri: agentClientTestOrigin,
      publicOrigin: agentClientTestOrigin.origin,
      publicKey: Env.kJwtPublicKey,
      privateKey: Env.kJwtPrivateKey,
      pgHost: db.pgHost,
      pgPort: db.pgPort,
      pgDatabase: db.pgDatabase,
      pgUsername: db.pgUsername,
      pgPassword: db.pgPassword,
      maxConnectionCount: 1,
      agentApiEnabled: true,
      oauthPreloadEnabled: false,
      genealogyNodeKeySecret: 'agent-client-test',
      // tick catches individual errors and only prints them in debug mode.
      isDebugModeOn: true,
      printEnv: false,
      sentryDsn: '',
    ),
  );
  return session.writer;
}

Future<List<String>> _firstTick() async {
  final failures = <String>[];
  final logs = Logger.root.onRecord.listen((record) {
    final message = '${record.message} ${record.error ?? ''}';
    if (record.level >= Level.WARNING || message.contains('42P01')) {
      failures.add(message);
    }
  });
  try {
    await runZoned(
      () async {
        final worker = await getIt.getAsync<TaskWorkerCase>();
        await worker.tick();
      },
      zoneSpecification: ZoneSpecification(
        print: (_, _, _, line) {
          if (RegExp(
            '42P01|does not exist|exception|error|failed',
            caseSensitive: false,
          ).hasMatch(line)) {
            failures.add(line);
          }
        },
      ),
    );
  } finally {
    await logs.cancel();
  }
  return failures;
}

DisposablePgTarget _target() => DisposablePgTarget.fromNamedEnvironment(
  envVarName: 'TENTURA_WORKER_RETIREMENT_TEST_DB',
  defaultNamePrefix: 'tentura_test_worker_retirement',
);

void main() {
  late DisposablePgWriterSession session;
  setUpAll(() async {
    session = await setUpDisposablePgWriter(
      target: _target(),
      createPgmer2Extension: true,
      // Specifying the last version forces replay rather than a template clone.
      lastInclusiveVersion: '0436',
    );
    addTearDown(() => tearDownDisposablePgWriter(session: session));
  });

  setUp(() {
    // Debug mode exposes caught job failures. Keep Drift's SQL and arguments
    // out of the logs without silencing the worker's diagnostics.
    final debugPrint = driftRuntimeOptions.debugPrint;
    driftRuntimeOptions.debugPrint = (_) {};
    addTearDown(() => driftRuntimeOptions.debugPrint = debugPrint);
  });

  test(
    'production worker boots after fresh migration replay and runs without the old tables',
    () async {
      await _boot(session, Environment.prod);
      expect(await _firstTick(), isEmpty);
    },
  );

  group('Request and account services', () {
    late McpPgFixture api;
    late KnowledgeViewer owner;
    late KnowledgeViewer peer;
    final actors = LifecycleActors();
    setUp(() async {
      await session.writer.execute(
        'TRUNCATE public."user", public.oauth_rate_limit CASCADE',
      );
      final oauth = await OAuthAuthorizeFixture.start(
        session.target,
        setUpDatabase: (_) => _boot(session, Environment.dev),
      );
      api = McpPgFixture(oauth, requestContext: const {});
      owner = await actors(api, 'Owner');
      peer = await actors(api, 'Neighbour');
    });

    test(
      'development worker resolves without registering retired jobs or stores',
      () async {
        expect(await getIt.getAsync<TaskWorkerCase>(), isA<TaskWorkerCase>());
        final graph = artifact(
          'packages/server/lib/app/di.config.dart',
        ).readAsStringSync();
        expect(graph, contains('TaskWorkerCase'));
        final retired = RegExp(
          r'\b(?:(?:Capability(?:Cell|Evidence|OwnEvidence|TagEvidence|Telemetry)'
          r'|RoutingMute|WitnessWindow|BandCandidate|PersonCapabilityEvent)'
          r'(?:Repository(?:Mock|Port)?|Port)'
          r'|(?:Capability(?:Projection|Routing|Telemetry|CellExpirySweep)|ForwardBand)Case)\b',
        );
        expect(retired.allMatches(graph).map((m) => m[0]).toSet(), isEmpty);
      },
    );

    Future<void> connect() async {
      await owner.people.voteFor(owner.id, peer.id);
      await owner.people.voteFor(peer.id, owner.id);
    }

    Future<String> openReview({bool checkContext = false}) async {
      final created = graphqlObject(
        await owner.mutate(
          'beaconCreate',
          'title:"Garden work" description:"Plant trees" draft:false',
          '{id}',
        ),
      );
      final id = created['id']! as String;
      expect(
        await owner.mutate(
          'beaconForward',
          'id:"$id" recipientIds:["${peer.id}"] note:"Please look"',
          '{deliveredRecipientIds}',
        ),
        {
          'deliveredRecipientIds': [peer.id],
        },
      );
      if (checkContext) {
        expect(
          await owner.graph(
            'personFriendContextBatch',
            'personFriendContextBatch(subjectUserIds:["${peer.id}"]) {subjectId activeForwardsToCount coInvolvedBeaconsCount}',
          ),
          [
            {
              'subjectId': peer.id,
              'activeForwardsToCount': 1,
              'coInvolvedBeaconsCount': 1,
            },
          ],
        );
      }
      // Three helpers keep the episode open for the worker rather than
      // immediately settling a small episode on close.
      final team = [peer];
      for (final name in ['Jo', 'Sam']) {
        final helper = await actors(api, name);
        await owner.people.voteFor(owner.id, helper.id);
        await owner.people.voteFor(helper.id, owner.id);
        await owner.mutate(
          'beaconForward',
          'id:"$id" recipientIds:["${helper.id}"]',
          '{deliveredRecipientIds}',
        );
        team.add(helper);
      }
      for (final member in team) {
        expect(
          await member.mutate(
            'beaconOfferHelp',
            'id:"$id" message:"Happy to help"',
          ),
          isTrue,
        );
        expect(
          await owner.mutate(
            'acceptHelpOffer',
            'id:"$id" offerUserId:"${member.id}"',
            '{beaconId}',
          ),
          {'beaconId': id},
        );
      }
      expect(await owner.mutate('beaconClose', 'beaconId:"$id"'), isTrue);
      for (final member in team) {
        expect(
          await owner.mutate(
            'closureSaveOutcome',
            'beaconId:"$id" helperId:"${member.id}" expectedEpoch:1 outcome:done',
          ),
          isTrue,
        );
      }
      return id;
    }

    Future<void> finalizeRequest(String id) async {
      final args = {'id': id, 'peer': peer.id};
      await owner.sql(
        "UPDATE beacon_closure SET opened_at=now()-interval '8 days',closes_at=now()-interval '1 hour' WHERE beacon_id=@id",
        {'id': id},
      );
      final failures = await _firstTick();
      expect(
        await owner.sql(
          'SELECT note FROM beacon_forward_edge WHERE beacon_id=@id AND recipient_id=@peer',
          args,
        ),
        [
          {'note': 'Please look'},
        ],
      );
      expect(
        await owner.sql(
          'SELECT message FROM beacon_help_offer WHERE beacon_id=@id AND user_id=@peer',
          args,
        ),
        [
          {'message': 'Happy to help'},
        ],
      );
      expect(
        await owner.sql(
          'SELECT outcome FROM beacon_closure_result WHERE beacon_id=@id AND user_id=@peer',
          args,
        ),
        [
          {'outcome': 1},
        ],
      );
      final notifications = await owner.sql(
        'SELECT presentation_key FROM notification_outbox WHERE beacon_id=@id',
        {'id': id},
      );
      expect(
        notifications.map((row) => row['presentation_key']),
        containsAll([
          'relay_received',
          'help_offer_submitted',
          'closure_finalized',
        ]),
      );
      expect(
        await owner.sql('SELECT kind FROM trust_evidence WHERE beacon_id=@id', {
          'id': id,
        }),
        isNotEmpty,
      );
      expect(failures, isEmpty);
    }

    test(
      'open forwards count toward friend context and the worker finalizes help with trust and Activity without the old tables',
      () async {
        await _hide(api.oauth.writer);
        await connect();
        await finalizeRequest(await openReview(checkContext: true));
      },
    );

    test(
      'invitation prompts survive the first worker tick without the old tables',
      () async {
        await _hide(api.oauth.writer);
        final invite = await owner.appInvite();
        final join = await getIt<CredentialAuthCase>().resolveOrCreate(
          type: CredentialType.emailOtp,
          identifier: 'join@example.test',
          displayName: 'New neighbour',
          inviteId: invite['id']! as String,
        );
        expect(join.isNewAccount, isTrue);
        final args = 'subjectId:"${join.accountId}"';
        Future<Object?> state() => owner.graph(
          'inviteSeedPromptState',
          'inviteSeedPromptState($args) {state}',
        );
        expect(await state(), {'state': 'pending'});
        final failures = await _firstTick();
        expect(await owner.mutate('inviteSeedPromptSkip', args), isTrue);
        expect(await state(), {'state': 'skipped'});
        expect(failures, isEmpty);
      },
    );

    Future<void> seedEvent(String observer, String subject) async {
      await owner.sql(
        '''
INSERT INTO person_capability_event(id,observer_user_id,subject_user_id,source_type,tag_slug)
VALUES (@event,@observer,@subject,0,'transport')''',
        {'event': generateId('CE'), 'observer': observer, 'subject': subject},
      );
    }

    Future<void> seedMute() async {
      await owner.sql(
        "INSERT INTO capability_routing_mute(user_id,tag_slug) VALUES (@owner,'transport')",
        {'owner': owner.id},
      );
    }

    test(
      'a complete Request and first worker tick leave even overdue legacy records unchanged',
      () async {
        await connect();
        final old = await openReview();
        final phantom = await owner.mutate(
          'phantomCreate',
          'name:"Previous contact"',
        );
        final pair = {'owner': owner.id, 'peer': peer.id};
        await seedEvent(owner.id, peer.id);
        await seedMute();
        await owner.sql('''
INSERT INTO capability_evidence_edge(observer_user_id,subject_user_id,tag_slug,s_seed,next_expiry_at)
VALUES (@owner,@peer,'transport',1,now()-interval '1 day')''', pair);
        await owner.sql('''
INSERT INTO capability_evidence_generation(observer_user_id,subject_user_id,tag_slug,generation)
VALUES (@owner,@peer,'pets',1)''', pair);
        await owner.sql('''
INSERT INTO ego_witness_window(ego_user_id,context,witness_user_id,m,admitted,computed_at,mr_epoch)
VALUES (@owner,'',@peer,1,true,now()-interval '1 year',0)''', pair);
        await owner.sql(
          '''
INSERT INTO beacon_closure_acknowledgement(beacon_id,epoch,subject_id,evaluator_id,tag_slug,attribution)
VALUES (@id,1,@peer,@owner,'transport','anonymous')''',
          {...pair, 'id': old},
        );
        await owner.people.ownerWrite(
          owner.id,
          '''
INSERT INTO phantom_capability_label(owner_id,phantom_id,tag_slug)
VALUES (@owner,@id,'transport')''',
          {'owner': owner.id, 'id': phantom},
        );
        // xmin also exposes UPDATEs that write the original values back.
        Future<JsonObject> snapshot() async => {
          for (final table in _legacy)
            table: await owner.sql(
              'SELECT xmin::text AS version, to_jsonb(t)::text AS contents FROM public.$table t ORDER BY 2',
            ),
        };
        final before = await snapshot();
        for (final table in _legacy) {
          expect(before[table], hasLength(1), reason: table);
        }
        await finalizeRequest(await openReview());
        expect(await snapshot(), before);
      },
    );

    test(
      'voting, blocking and unblocking keep the same trust weights and block rows without the old tables',
      () async {
        Future<List<JsonObject>> sequence(
          KnowledgeViewer voter,
          KnowledgeViewer other,
        ) async {
          final steps = <JsonObject>[];
          final pair = {'actor': voter.id, 'peer': other.id};
          final target = 'objectId:"${other.id}"';
          for (final op in ['userVote', 'userBlock', 'userUnblock']) {
            final vote = op == 'userVote';
            expect(
              await voter.mutate(op, switch (op) {
                'userVote' => '$target amount:1',
                'userBlock' => '$target confirmTrustLoss:true',
                _ => target,
              }),
              vote ? 1 : true,
            );
            // Compare both directions, normalizing generated IDs and excluding
            // only wall-clock fields that differ between the two runs.
            final edges = await voter.sql('''
SELECT subject=@actor AS outgoing, object=@peer AS to_peer,
       trust_w, wall_d, target_w, prev_sent_weight
FROM user_trust_edge WHERE subject IN (@actor,@peer) AND object IN (@actor,@peer)
ORDER BY outgoing, to_peer''', pair);
            final blocks = await voter.sql('''
SELECT blocker_id=@actor AS outgoing, blocked_id=@peer AS to_peer,
       origin_id=@actor AS actor_origin, origin_id=@peer AS peer_origin
FROM user_block WHERE blocker_id IN (@actor,@peer) AND blocked_id IN (@actor,@peer)
ORDER BY outgoing, to_peer''', pair);
            if (vote) {
              expect(edges.single['outgoing'], isTrue);
              expect(edges.single['target_w'], greaterThan(0));
            }
            expect(blocks, op == 'userBlock' ? isNotEmpty : isEmpty);
            steps.add({'action': op, 'edges': edges, 'blocks': blocks});
          }
          return steps;
        }

        final control = await sequence(owner, peer);
        final voter = await actors(api, 'Voter');
        final other = await actors(api, 'Other');
        await _hide(api.oauth.writer);
        expect(await sequence(voter, other), control);
      },
    );

    test(
      'a claimed contact retains its name, note and personal tag and undo removes the copied membership without the old tables',
      () async {
        await _hide(api.oauth.writer);
        await connect();
        final tag = await owner.people.createTag(owner.id, 'Neighbours');
        for (final historical in [false, true]) {
          if (historical) {
            peer = await actors(api, 'Previous neighbour');
            await connect();
          }
          final id =
              (await owner.mutate(
                    'phantomCreate',
                    'name:"Garden helper" note:"Nearby" tagIds:["$tag"]',
                  ))!
                  as String;
          final proposal = await owner.proposeThroughApp(id, peer);
          expect(
            await peer.mutate(
              'phantomLinkProposalAnswer',
              'id:"$proposal" confirm:true',
            ),
            isTrue,
          );
          final now = DateTime.timestamp().add(const Duration(hours: 1));
          await getIt<PhantomMergeCase>().runDue(
            leaseOwner: 'claim',
            clock: () => now,
          );
          expect(
            await owner.graph(
              'myContacts',
              'myContacts {subjectId contactName}',
            ),
            contains(
              equals({'subjectId': peer.id, 'contactName': 'Garden helper'}),
            ),
          );
          expect(
            await owner.graph(
              'personNote',
              'personNote(subjectUserId:"${peer.id}"){body}',
            ),
            [
              {'body': 'Nearby'},
            ],
          );
          Future<Object?> tags() => owner.graph(
            'personTagsOf',
            'personTagsOf(personId:"${peer.id}"){own}',
          );
          expect(await tags(), {
            'own': [tag],
          });
          if (historical) {
            // A merge performed before retirement can also have an old undo entry.
            await owner.people.ownerWrite(
              owner.id,
              '''
UPDATE phantom_merge SET undo=undo || '{"copiedLabels":{"transport":"old-event"}}'::jsonb
WHERE owner_id=@owner AND phantom_id=@id''',
              {'owner': owner.id, 'id': id},
            );
          }
          expect(
            await owner.mutate('phantomUnmerge', 'phantomId:"$id"'),
            isTrue,
          );
          expect(await tags(), {'own': isEmpty});
          expect(
            await owner.sql(
              'SELECT tag_id FROM person_tag_member WHERE owner_id=@owner AND person_id=@peer',
              {'owner': owner.id, 'peer': peer.id},
            ),
            isEmpty,
          );
        }
      },
    );

    test(
      'account erasure clears both sides of historical events and owned mutes even after table renames',
      () async {
        for (final hidden in [false, true]) {
          if (hidden) owner = await actors(api, 'Second owner');
          await seedEvent(owner.id, peer.id);
          await seedEvent(peer.id, owner.id);
          await seedMute();
          if (hidden) await _hide(api.oauth.writer);
          await api.expectMutationSuccess(
            owner.jwt,
            'mutation { userDelete }',
            'userDelete',
          );
          final prefix = hidden ? 'hidden_' : '';
          for (final sql in [
            'SELECT id FROM "user" WHERE id=@id',
            'SELECT id FROM ${prefix}person_capability_event WHERE observer_user_id=@id OR subject_user_id=@id',
            'SELECT user_id FROM ${prefix}capability_routing_mute WHERE user_id=@id',
          ]) {
            expect(
              await owner.sql(sql, {'id': owner.id}),
              isEmpty,
              reason: sql,
            );
          }
        }
      },
    );
  });
}
