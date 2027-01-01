@Tags(['pg', 'multi-connection', 'repo-files'])
@Timeout(Duration(minutes: 2))
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:clock/clock.dart';
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:logging/logging.dart';
import 'package:postgres/postgres.dart'
    show Connection, ConnectionSettings, SslMode;
import 'package:test/test.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/consts/constellation_consts.dart';
import 'package:tentura_server/data/database/migration/_migrations.dart';
import 'package:tentura_server/data/database/tentura_db.dart' show TenturaDb;
import 'package:tentura_server/data/repository/attention_dispatch_repository.dart';
import 'package:tentura_server/data/repository/beacon_hierarchy_outbox_repository.dart';
import 'package:tentura_server/data/repository/field_search_reader.dart';
import 'package:tentura_server/data/repository/mutating_unit_of_work.dart';
import 'package:tentura_server/domain/entity/beacon_kind.dart';
import 'package:tentura_server/domain/port/mutating_unit_of_work_port.dart';
import 'package:tentura_server/domain/port/statement_repository_port.dart';
import 'package:tentura_server/domain/use_case/beacon_case.dart';
import 'package:tentura_server/domain/use_case/beacon_lifecycle_effects_case.dart';
import 'package:tentura_server/domain/use_case/beacon_room_case.dart';
import 'package:tentura_server/domain/use_case/post_case.dart';
import 'package:tentura_server/domain/use_case/statement_authoring_case.dart';
import 'package:tentura_server/domain/use_case/statement_review_case.dart';
import 'package:tentura_server/domain/use_case/transactional_attention_case.dart';

import '../support/deny_direct_grants.dart';
import '../support/disposable_pg_target.dart';
import '../support/field_content_fixture.dart';
import '../support/field_content_maintenance.dart' show fieldBackfillNotices;
import '../support/log_capture.dart';
import '../support/pg_wait.dart';
import '../support/search_index_maintenance.dart';
import '../support/session_database_di_harness.dart';
import '../support/statement_visibility_fixture.dart';
import '../support/user_erasure_test_stack.dart';
import 'd01_storage_pg_test.dart'
    show
        legacyLabelTable,
        publicTableNames,
        seedLegacyLabel,
        statementTableSchema;

const _old = 'Greenhouse';
const _new = 'Sunflowers';
const _legacyRequest = 'Bstatement001';

final class _RolledBack implements Exception {
  const _RolledBack();
}

/// One change made through the production use case, starting from its seed.
/// Its actor owns the transaction when a test wraps the change in one.
typedef _Change = ({
  String name,
  String actor,
  Future<String> Function() seed,
  Future<void> Function(String id) apply,
});

/// The migrations that create the search index storage. Before they exist,
/// upgrade from head: the catalogue assertions then report missing storage.
({String before, String through}) _storageUpgrade() {
  final registry = migrationsForTesting;
  final creates = RegExp(
    r'\bcreate\s+table\s+(if\s+not\s+exists\s+)?(public\.)?"?search_index_',
    caseSensitive: false,
  );
  final versions = [
    for (final (index, migration) in registry.indexed)
      if (migration.statements.any(creates.hasMatch)) index,
  ];
  final head = registry.last.version;
  return versions.isEmpty
      ? (before: head, through: head)
      : (
          before: registry[versions.first - 1].version,
          through: registry[versions.last].version,
        );
}

void main() {
  late StatementVisibilityFixture f;
  late StatementVisibilityFixture legacy;
  late List<String> added;
  late FieldContentFixture seed;
  late SearchIndexMaintenance index;
  late IndexGeneration first;
  late IndexGeneration second;
  late IndexGeneration third;
  late StatementAuthoringCase author;
  late StatementReviewCase review;

  setUpAll(() async {
    final previous = driftRuntimeOptions.dontWarnAboutMultipleDatabases;
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    addTearDown(
      () => driftRuntimeOptions.dontWarnAboutMultipleDatabases = previous,
    );
    final manifest =
        jsonDecode(
              File(
                '../../docs/plans/statement-search/model/manifest.json',
              ).readAsStringSync(),
            )
            as Map<String, Object?>;
    expect(manifest['dimension'], kEmbeddingDimension);
    first = (
      encoder: manifest['encoderVersion']! as String,
      background: manifest['backgroundVersion']! as String,
    );
    second = (encoder: 'another-encoder-v2', background: first.background);
    third = (encoder: first.encoder, background: 'another-background-v2');

    final session = await setUpDisposablePgWriter(
      target: DisposablePgTarget.fromNamedEnvironment(
        envVarName: 'TENTURA_SEARCH_INDEX_TEST_DB',
        defaultNamePrefix: 'tentura_test_search_index',
        useDevBindings: true,
      ),
    );
    f = StatementVisibilityFixture(session);
    addTearDown(
      () => tearDownDisposablePgWriter(session: session, drift: f.db),
    );
    addTearDown(() async {
      getIt.skipDoubleRegistration = false;
      await getIt.reset();
    });
    await configureSessionDatabaseTestGraph(session.target.databaseEnv);
    addTearDown(getIt<TenturaDb>().close);
    author = getIt<StatementAuthoringCase>();
    review = getIt<StatementReviewCase>();
    seed = FieldContentFixture(f.pg, a);
    index = SearchIndexMaintenance(f.pg);

    final upgrade = _storageUpgrade();
    final upgraded = await setUpDisposablePgWriter(
      target: DisposablePgTarget.fromNamedEnvironment(
        envVarName: 'TENTURA_SEARCH_INDEX_UPGRADE_TEST_DB',
        defaultNamePrefix: 'tentura_test_search_index_upgrade',
      ),
      lastInclusiveVersion: upgrade.before,
    );
    legacy = StatementVisibilityFixture(upgraded);
    addTearDown(
      () => tearDownDisposablePgWriter(session: upgraded, drift: legacy.db),
    );
    await legacy.insertUsers(actors);
    await legacy.pg.execute('''
INSERT INTO public.beacon (id, user_id, title, description, published_at)
VALUES ('$_legacyRequest', '$a', 'Old request', '', now())
''');
    await seedLegacyLabel(
      legacy.pg,
      subject: b,
      observer: a,
      request: _legacyRequest,
    );
    final before = await publicTableNames(legacy.pg);
    await migrateDbSchemaThrough(legacy.pg, upgrade.through);
    added = (await publicTableNames(legacy.pg)).difference(before).toList()
      ..sort();
    // Prove the label survived index installation before retirement at head.
    expect(
      (await legacy.pg.execute(
        "SELECT * FROM public.$legacyLabelTable WHERE subject_user_id = '$b'",
      )).single,
      contains('plumbing'),
    );
    await migrateDbSchema(legacy.pg);
  });

  setUp(() async {
    await f.reset();
    await index.clear();
    for (final (left, right) in [...requiredPairs, (c, d)]) {
      await f.trust(left, right);
    }
  });

  // ---------------------------------------------------------------------
  // Sources, written through the production use cases.

  var keys = 0;
  String key() => 'key-${++keys}';

  /// Several writes in one test are not an exercise of the submission limits.
  Future<T> unlimited<T>(Future<T> Function() write) async {
    final result = await write();
    await f.pg.execute('DELETE FROM public.statement_reservation');
    return result;
  }

  Future<String> currentRevision(String statement) async =>
      (await f.pg.execute(
            "SELECT current_revision_id FROM public.attributed_statement WHERE id = '$statement'",
          )).single.single!
          as String;

  /// Long enough ago that the author may already edit it.
  Future<String> submit(String text, {String from = a, String about = b}) =>
      unlimited(
        () => withClock(
          Clock.fixed(
            DateTime.timestamp().subtract(const Duration(seconds: 2)),
          ),
          () async => (await author.submit(
            authorId: from,
            subjectId: about,
            text: text,
            submissionKey: key(),
          )).statementId,
        ),
      );

  Future<void> decide(
    String statement, {
    String by = b,
    StatementOutcome outcome = StatementOutcome.approved,
  }) async => review.decide(
    subjectId: by,
    revisionId: await currentRevision(statement),
    outcome: outcome,
  );

  Future<String> approved(
    String text, {
    String from = a,
    String about = b,
  }) async {
    final statement = await submit(text, from: from, about: about);
    await decide(statement, by: about);
    return statement;
  }

  Future<void> editStatement(String statement, [String text = _new]) async {
    await getIt<StatementRepositoryPort>().revise(
      authorId: a,
      statementId: statement,
      text: text,
      submissionKey: key(),
    );
  }

  Future<void> withdraw(String statement) =>
      author.withdraw(authorId: a, statementId: statement);

  Future<void> remove(String statement) async => review.remove(
    subjectId: b,
    revisionId: await currentRevision(statement),
  );

  Future<void> describeSelf(String text) => author.publish(
    authorId: b,
    subjectId: b,
    text: text,
    submissionKey: key(),
  );

  Future<String> draft(String text) async => (await getIt<BeaconCase>().create(
    userId: a,
    title: 'Weekend plan',
    description: text,
    draft: true,
  )).id;

  /// The composer creates an empty Post, then saves its text.
  Future<String> draftPost(String text) async {
    final created = await getIt<BeaconCase>().create(
      userId: a,
      title: '',
      draft: true,
      isDiscoverable: false,
      kind: BeaconKind.post,
    );
    await getIt<PostCase>().updatePostDraft(
      authorId: a,
      beaconId: created.id,
      body: text,
      forwardPolicy: BeaconForwardPolicyValue.closed,
    );
    return created.id;
  }

  Future<void> publishRequest(String id) =>
      getIt<BeaconCase>().publishDraft(userId: a, beaconId: id);

  Future<void> publishPost(String id, [String text = _old]) =>
      getIt<PostCase>().publish(
        authorId: a,
        beaconId: id,
        body: FieldContentFixture.lateRoot(text),
        mentionUserIds: const [],
        mentionOffsets: const [],
        mentionLengths: const [],
        recipientIds: const [],
        notes: const {},
      );

  Future<void> editRequest(
    String id, {
    String title = 'Weekend plan',
    String description = _new,
  }) => getIt<BeaconCase>().update(
    userId: a,
    beaconId: id,
    title: title,
    description: description,
  );

  Future<void> editRoot(String id, [String text = _new]) async {
    final root =
        (await f.pg.execute(
              "SELECT post_root_message_id FROM public.beacon WHERE id = '$id'",
            )).single.single!
            as String;
    expect(
      await getIt<BeaconRoomCase>().editMessage(
        beaconId: id,
        messageId: root,
        userId: a,
        newBody: FieldContentFixture.lateRoot(text),
      ),
      isTrue,
    );
  }

  Future<void> deleteItem(String id) async => expect(
    await getIt<BeaconCase>().deleteById(beaconId: id, userId: a),
    isTrue,
  );

  Future<void> erase(String account) async {
    final db = getIt<TenturaDb>();
    final logger = Logger('SearchIndexErasure');
    final stack = buildUserErasureTestStack(
      db: db,
      userRepository: buildDefaultUserRepository(db),
      lifecycleEffects: BeaconLifecycleEffectsCase(
        BeaconHierarchyOutboxRepository(db),
        env: f.session.target.databaseEnv,
        logger: logger,
      ),
      attention: TransactionalAttentionCase(
        MutatingUnitOfWork(db),
        AttentionDispatchRepository(db, logger),
      ),
      logger: logger,
    );
    expect(await stack.erasureCase.deleteById(id: account), isTrue);
  }

  Future<String> request() => seed.request(_old);
  Future<String> post() => seed.post(FieldContentFixture.lateRoot(_old));

  /// By D, about C: no change to A's or B's sources may touch these.
  Future<void> bystanders() async {
    await approved('$_old by D', from: d, about: c);
    await seed.request(_old, author: d);
    await seed.post(
      FieldContentFixture.lateRoot(_old),
      author: d,
      admit: false,
    );
  }

  // ---------------------------------------------------------------------
  // Expectations.

  /// The current revisions that keyword search may already return.
  Future<List<IndexSource>> eligible() async => [
    for (final row in await f.pg.execute('''
SELECT 'statement', s.id, s.current_revision_id
FROM public.attributed_statement s
WHERE s.withdrawn_at IS NULL AND s.subject_id IS NOT NULL
UNION ALL
SELECT 'statement', 'published:' || s.id, s.published_revision_id
FROM public.attributed_statement s
WHERE s.withdrawn_at IS NULL AND s.subject_id IS NOT NULL
  AND s.published_revision_id <> s.current_revision_id
UNION ALL
SELECT CASE b.kind WHEN 0 THEN 'request' ELSE 'post' END, b.id,
       b.field_content_revision::text
FROM public.beacon b WHERE public.field_content_eligible(b)
'''))
      (
        type: row[0]! as String,
        id: row[1]! as String,
        revision: row[2]! as String,
      ),
  ];

  Future<IndexSource> sourceOf(String id) async =>
      (await eligible()).singleWhere((source) => source.id == id);

  /// Each eligible revision once in every live generation, as a vector or as a
  /// job, and no other revision anywhere, not even in a retained generation.
  Future<void> expectIndexed(List<IndexGeneration> live) async {
    final sources = await eligible();
    final rows = [
      ...(await index.jobs()).keys,
      ...(await index.vectors()).keys,
    ];
    for (final generation in live) {
      expect(
        [
          for (final (stored, source) in rows)
            if (stored == generation) source,
        ],
        unorderedEquals(sources),
        reason: 'current revisions in $generation',
      );
    }
    expect(
      [
        for (final (_, source) in rows)
          if (!sources.contains(source)) source,
      ],
      isEmpty,
      reason: 'old or ineligible revisions',
    );
  }

  Future<void> expectCurrent(
    IndexGeneration generation,
    List<IndexSource> sources, {
    List<StoredVector>? read,
  }) async {
    final rows = read ?? await index.current();
    expect(rows, hasLength(sources.length));
    expect(
      {for (final row in rows) row.key: row.bytes},
      {
        for (final source in sources)
          (generation, source): Embedding.of(generation, source).bytes,
      },
    );
  }

  // ---------------------------------------------------------------------
  // Indexing work.

  /// Runs bounded batches until none is left.
  Future<void> settle({SearchIndexMaintenance? worker, int limit = 100}) async {
    for (var batch = 0; batch < 100; batch++) {
      if (await (worker ?? index).backfill(limit) == 0) return;
    }
    fail('Repeated batches never drained the remaining work');
  }

  Future<void> complete(IndexGeneration generation, IndexSource source) async =>
      expect(
        await index.complete(
          generation,
          source,
          Embedding.of(generation, source),
        ),
        isTrue,
        reason: 'completing $source',
      );

  Future<void> completeAll(IndexGeneration generation) async {
    for (final (stored, source) in (await index.jobs()).keys) {
      if (stored == generation) await complete(generation, source);
    }
  }

  Future<void> fill(IndexGeneration generation) async {
    await index.stage(generation);
    await settle();
    await completeAll(generation);
  }

  Future<void> switchTo(IndexGeneration generation) async {
    await fill(generation);
    expect(await index.activate(generation), isTrue);
  }

  Future<void> rollBack(String actor, Future<void> Function() change) =>
      expectLater(
        getIt<MutatingUnitOfWorkPort>().run<void>(
          actorUserId: actor,
          action: () async {
            await change();
            throw const _RolledBack();
          },
        ),
        throwsA(isA<_RolledBack>()),
      );

  Future<Connection> connect() async {
    final env = f.session.target.databaseEnv;
    final connection = await Connection.open(
      env.pgEndpoint,
      settings: env.pgEndpointSettings,
    );
    addTearDown(connection.close);
    return connection;
  }

  /// Starts [concurrent] while [held] keeps its transaction open, until it has
  /// either finished or is waiting for that transaction. Returns once both
  /// have committed.
  Future<void> overlap({
    required Future<void> Function(Future<void> Function() hold) held,
    required Future<void> Function() concurrent,
  }) async {
    final observer = await connect();
    // The concurrent write must not inherit the zone of the held transaction.
    final outside = Zone.current;
    late Future<void> other;
    await held(() async {
      var finished = false;
      other = outside.run(
        () => concurrent().whenComplete(() => finished = true),
      )..ignore();
      final waited = Stopwatch()..start();
      while (!finished) {
        final blocked = await observer.execute('''
SELECT count(*) FROM pg_stat_activity
WHERE datname = current_database() AND cardinality(pg_blocking_pids(pid)) > 0
''');
        if (blocked.single.single! as int > 0) return;
        if (waited.elapsed > kStableStateWait) {
          fail('The concurrent write neither finished nor waited');
        }
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    });
    await other.timeout(kCompletionWait);
  }

  /// A session of its own: use cases also read through the shared writer.
  Future<void> inTransaction(
    Future<void> Function(SearchIndexMaintenance index) action,
  ) async => (await connect()).runTx(
    (tx) => action(SearchIndexMaintenance(tx)),
  );

  // ---------------------------------------------------------------------

  final writes = <_Change>[
    (
      name: 'submitting a statement',
      actor: a,
      seed: () async => '',
      apply: (_) => submit(_old),
    ),
    (
      name: 'publishing a self-description',
      actor: b,
      seed: () async => '',
      apply: (_) => describeSelf(_old),
    ),
    (
      name: 'editing a statement',
      actor: a,
      seed: () => approved(_old),
      apply: editStatement,
    ),
    (
      name: 'publishing a Request',
      actor: a,
      seed: () => draft(_old),
      apply: publishRequest,
    ),
    (
      name: 'editing a Request title',
      actor: a,
      seed: request,
      apply: (id) => editRequest(id, title: _new, description: _old),
    ),
    (
      name: 'editing a Request description',
      actor: a,
      seed: request,
      apply: editRequest,
    ),
    (
      name: 'publishing a Post',
      actor: a,
      seed: () => draftPost(_old),
      apply: publishPost,
    ),
    (name: 'editing a Post root', actor: a, seed: post, apply: editRoot),
  ];

  /// Each ends the old revision. An edited statement awaits approval again.
  final statementChanges = <_Change>[
    (
      name: 'a statement edit',
      actor: a,
      seed: () => approved(_old),
      apply: editStatement,
    ),
    (
      name: 'author withdrawal',
      actor: a,
      seed: () => approved(_old),
      apply: withdraw,
    ),
  ];
  final contentChanges = <_Change>[
    (name: 'a Request edit', actor: a, seed: request, apply: editRequest),
    (name: 'Request deletion', actor: a, seed: request, apply: deleteItem),
    (name: 'a Post edit', actor: a, seed: post, apply: editRoot),
    (name: 'Post deletion', actor: a, seed: post, apply: deleteItem),
  ];
  final erasures = <_Change>[
    (
      name: "erasure of a statement author's account",
      actor: a,
      seed: () => approved(_old),
      apply: (_) => erase(a),
    ),
    (
      name: "erasure of a statement subject's account",
      actor: b,
      seed: () => approved(_old),
      apply: (_) => erase(b),
    ),
    (
      name: "erasure of a Request owner's account",
      actor: a,
      seed: request,
      apply: (_) => erase(a),
    ),
    (
      name: "erasure of a Post owner's account",
      actor: a,
      seed: post,
      apply: (_) => erase(a),
    ),
  ];
  final endings = [...statementChanges, ...contentChanges, ...erasures];

  group('work recorded with its source', () {
    for (final write in [
      ...writes,
      (
        // Today's composer writes no Post title, so there is no use case.
        name: 'editing a Post title',
        actor: a,
        seed: post,
        apply: (String id) => seed.storedPost(id, title: _new),
      ),
    ]) {
      test(
        '${write.name} leaves one job for the new revision per live generation',
        () async {
          final id = await write.seed();
          await switchTo(first);
          await index.stage(second);
          await write.apply(id);
          final sources = await eligible();
          expect(
            sources,
            hasLength(write.name == 'editing a statement' ? 2 : 1),
          );
          if (id.isNotEmpty) expect(sources.map((s) => s.id), contains(id));
          await expectIndexed([first, second]);
          expect((await index.vectors()).keys, [
            if (write.name == 'editing a statement')
              (first, await sourceOf('published:$id')),
          ]);
        },
      );
    }

    test(
      'without a staged generation only the active one gets a job',
      () async {
        await switchTo(first);
        final ids = [await approved(_old), await draft(_old)];
        await publishRequest(ids.last);
        expect(
          (await index.jobs()).keys,
          unorderedEquals([for (final id in ids) (first, await sourceOf(id))]),
        );
      },
    );

    for (final write in writes) {
      test('${write.name} leaves no job when it rolls back', () async {
        final id = await write.seed();
        await switchTo(first);
        await index.stage(second);
        final jobs = await index.jobs();
        final vectors = await index.vectors();
        expect(jobs, isEmpty);
        await rollBack(write.actor, () async {
          await write.apply(id);
          // Another connection must not see work for an uncommitted source.
          expect(await index.jobs(), jobs);
        });
        expect(await index.jobs(), jobs);
        expect(await index.vectors(), vectors);
      });
    }
  });

  test(
    'withdrawn statements, unpublished items, replies, discussion and '
    'Questions are never queued, and no row holds any wording',
    () async {
      const marker = 'Zqprivatewording';
      await switchTo(first);
      final statement = await approved('$marker approved');
      final request = await draft('$marker Request');
      await publishRequest(request);
      final post = await draftPost('$marker Post');
      await publishPost(post, '$marker Post');
      final asked = await seed.request('$marker asked');

      final pending = await submit('$marker submitted');
      final declined = await submit('$marker declined');
      await decide(declined, outcome: StatementOutcome.declined);
      final removed = await approved('$marker removed');
      await remove(removed);
      await withdraw(await approved('$marker withdrawn'));
      await draft('$marker draft Request');
      await draftPost('$marker draft Post');
      final deletedRequest = await draft('$marker deleted Request');
      await publishRequest(deletedRequest);
      await deleteItem(deletedRequest);
      final deletedPost = await draftPost('$marker deleted Post');
      await publishPost(deletedPost, '$marker deleted Post');
      await deleteItem(deletedPost);
      for (final (id, text) in [(post, 'reply'), (request, 'discussion')]) {
        await getIt<BeaconRoomCase>().createMessage(
          beaconId: id,
          userId: a,
          body: '$marker $text',
        );
      }
      await f.pg.execute('''
INSERT INTO public.coordination_item (id, beacon_id, kind, status, title, body,
 creator_id, published, published_at, source, ordering)
VALUES ('Q$asked','$asked',7,0,'Questions','','$a',true,now(),0,0)
''');
      await f.pg.execute('''
INSERT INTO public.beacon_room_message (beacon_id, author_id, body, thread_item_id)
VALUES ('$asked','$a','$marker question','Q$asked')
''');

      final allowed = [
        statement,
        pending,
        declined,
        removed,
        request,
        post,
        asked,
      ];
      expect(
        (await eligible()).map((source) => source.id),
        unorderedEquals(allowed),
      );
      // First from the live writes alone, then from a complete backfill.
      expect(
        (await index.jobs()).keys.map((job) => job.$2.id),
        everyElement(isIn(allowed)),
      );
      await index.stage(second);
      await settle();
      await expectIndexed([first, second]);

      final queued = await index.rowsAsText();
      await completeAll(first);
      await completeAll(second);
      expect(await index.vectors(), hasLength(allowed.length * 2));
      for (final row in [...queued, ...await index.rowsAsText()]) {
        expect(row.toLowerCase(), isNot(contains(marker.toLowerCase())));
      }
    },
  );

  group('bounded backfill', () {
    Future<int> seedMixed() async {
      for (var i = 0; i < 3; i++) {
        await approved('$_old $i');
        await request();
      }
      await post();
      await post();
      await submit('$_old pending');
      await seed.request(_old, status: 3);
      return 9;
    }

    test(
      'an interrupted run resumes on a new connection with only the rest',
      () async {
        final total = await seedMixed();
        expect(await eligible(), hasLength(total));
        await index.stage(first);

        final interrupted = await connect();
        final worker = SearchIndexMaintenance(interrupted);
        expect(await worker.backfill(3), 3);
        final committed = await index.jobs();
        expect(committed, hasLength(3));
        // The connection dies before its next batch commits.
        await interrupted.execute('BEGIN');
        expect(await worker.backfill(2), 2);
        await interrupted.close();
        // One job is finished in the meantime. It must not be queued again.
        final done = committed.keys.first;
        await complete(first, done.$2);
        final vectors = await index.vectors();

        final resumed = SearchIndexMaintenance(await connect());
        final counts = <int>[];
        for (var batch = 0; batch < 4; batch++) {
          counts.add(await resumed.backfill(3));
        }
        expect(counts, [3, 3, 0, 0]);
        final jobs = await index.jobs();
        expect(jobs, hasLength(total - 1));
        for (final MapEntry(key: job, value: written) in committed.entries) {
          if (job != done) expect(jobs[job], written, reason: 'rewrote $job');
        }
        expect(await index.vectors(), vectors);
        await expectIndexed([first]);

        expect(await resumed.backfill(100), 0);
        expect(await index.jobs(), jobs);
        expect(await index.vectors(), vectors);
      },
    );

    test('filling a staged generation counts sources and leaves the active '
        'vectors unchanged', () async {
      final total = await seedMixed();
      await switchTo(first);
      final active = await index.vectors();
      expect(active, hasLength(total));
      await index.stage(second);
      expect(await index.backfill(5), 5);
      expect(await index.jobs(), hasLength(5));
      expect(await index.backfill(5), total - 5);
      expect(await index.backfill(5), 0);
      expect(await index.vectors(), active);
      await expectIndexed([first, second]);
    });
  });

  group('switching generations', () {
    for (final (difference, next) in [
      ('model', () => second),
      ('background', () => third),
    ]) {
      for (final missing in ['statement', 'request', 'post']) {
        test('another $difference version is refused while a $missing has no '
            'vector', () async {
          final candidate = next();
          await approved(_old);
          await request();
          await post();
          final sources = await eligible();
          await switchTo(first);
          await index.stage(candidate);
          // No job is not the same as no missing vector.
          expect(await index.jobs(), isEmpty);
          expect(await index.activate(candidate), isFalse);
          await settle();
          await expectCurrent(first, sources);
          for (final source in sources) {
            if (source.type != missing) await complete(candidate, source);
          }
          expect(await index.activate(candidate), isFalse);
          await expectCurrent(first, sources);
          await completeAll(candidate);
          await expectCurrent(first, sources);
          expect(await index.activate(candidate), isTrue);
          await expectCurrent(candidate, sources);
        });
      }
    }

    test('a concurrent reader sees one complete generation', () async {
      for (var i = 0; i < 3; i++) {
        await approved('$_old $i');
        await request();
        await post();
      }
      final sources = await eligible();
      await switchTo(first);
      await fill(second);

      final reader = SearchIndexMaintenance(await connect());
      final reads = <List<StoredVector>>[];
      var stop = false;
      Future<void> poll() async {
        while (!stop) {
          reads.add(await reader.current());
        }
      }

      late Future<void> polling;
      await inTransaction((index) async {
        expect(await index.activate(second), isTrue);
        await expectCurrent(first, sources, read: await reader.current());
        polling = poll()..ignore();
      });
      stop = true;
      await polling;
      await expectCurrent(second, sources, read: await reader.current());
      for (final read in reads) {
        final generation = read.isEmpty ? second : read.first.key.$1;
        await expectCurrent(generation, sources, read: read);
      }
    });
  });

  group('stored vectors', () {
    test(
      'a 768-value unit vector reads back as the same little-endian floats',
      () async {
        final id = await approved(_old);
        await index.stage(first);
        await settle();
        final source = await sourceOf(id);
        final values = unitVector('$first $source');
        await complete(first, source);
        expect(await index.jobs(), isEmpty);
        expect(await index.activate(first), isTrue);
        final stored = (await index.current()).single;
        expect(stored.key, (first, source));
        expect(stored.dimension, 768);
        expect(stored.format, kEmbeddingFormat);
        expect(stored.bytes, hasLength(3072));
        final data = ByteData.sublistView(Uint8List.fromList(stored.bytes));
        expect(
          [for (var i = 0; i < 768; i++) data.getFloat32(i * 4, Endian.little)],
          values,
        );
        expect(stored.digest, sha256Of(stored.bytes));
      },
    );

    List<double> changed(int position, double value) =>
        [...unitVector('invalid')]..[position] = value;
    Embedding of(List<double> values, {int dimension = 768}) =>
        Embedding(float32Bytes(values), mean: 0.25, dimension: dimension);
    final valid = float32Bytes(unitVector('invalid'));

    for (final (problem, embedding) in [
      (
        'another dimension',
        of(unitVector('short', length: 767), dimension: 767),
      ),
      (
        'a dimension that its bytes do not have',
        of(unitVector('x'), dimension: 767),
      ),
      ('too few bytes', of(unitVector('short', length: 767))),
      ('too many bytes', of([...unitVector('x'), 0])),
      (
        'an incomplete last value',
        Embedding(valid.sublist(0, valid.length - 1), mean: 0.25),
      ),
      ('no bytes', of(const [])),
      ('an unknown format', Embedding(valid, mean: 0.25, format: 'float64le')),
      (
        "another vector's digest",
        Embedding(valid, mean: 0.25, digest: sha256Of([1, 2, 3])),
      ),
      ('an empty digest', Embedding(valid, mean: 0.25, digest: const [])),
      ('NaN', of(changed(767, double.nan))),
      ('infinity', of(changed(0, double.infinity))),
      ('negative infinity', of(changed(400, double.negativeInfinity))),
      ('no length', of(List.filled(768, 0))),
      ('a length above one', of([for (final x in unitVector('x')) x * 1.05])),
      ('a length below one', of([for (final x in unitVector('x')) x * 0.95])),
    ]) {
      test('a vector with $problem is not stored', () async {
        final source = await sourceOf(await approved(_old));
        await index.stage(first);
        await settle();
        final jobs = await index.jobs();
        expect(jobs.keys, [(first, source)]);
        expect(await index.complete(first, source, embedding), isFalse);
        expect(await index.vectors(), isEmpty);
        expect(await index.jobs(), hasLength(1));
        expect((await index.jobs()).keys, jobs.keys);
        // The same job still accepts a valid vector.
        await complete(first, source);
        expect((await index.vectors()).keys, jobs.keys);
      });
    }

    for (final (type, make) in [
      ('statement', () => approved(_old)),
      ('request', request),
      ('post', post),
    ]) {
      test(
        'a $type is stored ${type == 'statement' ? 'only with a finite' : 'only without a'} mean',
        () async {
          final source = await sourceOf(await make());
          expect(source.type, type);
          await index.stage(first);
          await settle();
          Embedding withMean(double? mean) =>
              Embedding(float32Bytes(unitVector('mean')), mean: mean);
          for (final mean in [
            if (type == 'statement') null else 0.25,
            double.nan,
            double.infinity,
            double.negativeInfinity,
          ]) {
            expect(
              await index.complete(first, source, withMean(mean)),
              isFalse,
              reason: 'mean $mean',
            );
            expect(await index.vectors(), isEmpty, reason: 'mean $mean');
            expect((await index.jobs()).keys, [(first, source)]);
          }
          final accepted = type == 'statement' ? -0.125 : null;
          expect(
            await index.complete(first, source, withMean(accepted)),
            isTrue,
          );
          expect(await index.activate(first), isTrue);
          expect((await index.current()).single.mean, accepted);
        },
      );
    }
  });

  group('obsolete results', () {
    for (final change in [...statementChanges, ...contentChanges]) {
      test('a result from before ${change.name} is discarded', () async {
        final id = await change.seed();
        await index.stage(first);
        await settle();
        final read = await sourceOf(id);
        expect((await index.jobs()).keys, [(first, read)]);
        await change.apply(id);
        if (change.name == 'a statement edit') await decide(id);
        final jobs = await index.jobs();
        expect(jobs.keys, [
          for (final source in await eligible()) (first, source),
        ]);
        expect(jobs.keys, isNot(contains((first, read))));
        expect(
          await index.complete(first, read, Embedding.of(first, read)),
          isFalse,
        );
        expect(await index.vectors(), isEmpty);
        expect(await index.jobs(), jobs);
      });
    }

    test(
      'a result for a discarded or unknown generation is not stored',
      () async {
        final source = await sourceOf(await approved(_old));
        await switchTo(first);
        await index.stage(second);
        await settle();
        expect((await index.jobs()).keys, [(second, source)]);
        // Another candidate replaces the unfinished one.
        await index.stage(third);
        await settle();
        final jobs = await index.jobs();
        final vectors = await index.vectors();
        expect(jobs.keys, [(third, source)]);
        for (final generation in [
          second,
          (encoder: 'never-staged', background: third.background),
          (encoder: third.encoder, background: 'never-staged'),
        ]) {
          expect(
            await index.complete(
              generation,
              source,
              Embedding.of(generation, source),
            ),
            isFalse,
            reason: '$generation',
          );
          expect(await index.jobs(), jobs);
          expect(await index.vectors(), vectors);
        }
      },
    );

    test('completing the same job again leaves one vector', () async {
      final source = await sourceOf(await approved(_old));
      await index.stage(first);
      await settle();
      await complete(first, source);
      // The answer to a retry is not prescribed, only its effect.
      await index.complete(first, source, Embedding.of(first, source));
      expect(await index.jobs(), isEmpty);
      expect((await index.vectors()).keys, [(first, source)]);
      expect(await index.activate(first), isTrue);
      await expectCurrent(first, [source]);
    });
  });

  group('purging every generation', () {
    /// The first generation is retained, the second active, the third staged.
    Future<IndexSource> inThreeGenerations(_Change change) async {
      final id = await change.seed();
      await bystanders();
      await switchTo(first);
      await switchTo(second);
      await fill(third);
      final source = await sourceOf(id);
      expect(
        (await index.vectors()).keys,
        containsAll([
          for (final generation in [first, second, third]) (generation, source),
        ]),
      );
      return source;
    }

    for (final change in endings) {
      test('${change.name} purges the superseded revision', () async {
        final source = await inThreeGenerations(change);
        final before = await index.vectors();
        await change.apply(source.id);
        if (change.name == 'a statement edit') {
          final published = await sourceOf('published:${source.id}');
          expect(published.revision, source.revision);
          // Moving the vector changes its xmin, but not its revision.
          expect(
            (await index.vectors()).keys,
            unorderedEquals([
              for (final row in before.keys)
                if (row.$2 == source) (row.$1, published) else row,
            ]),
          );
          await decide(source.id);
        }
        final after = await index.vectors();
        expect(after, {
          for (final MapEntry(key: row, value: written) in before.entries)
            if (row.$2 != source) row: written,
        });
        // Three unrelated sources in three generations.
        expect(after, hasLength(9));
        expect(
          (await index.jobs()).keys.map((job) => job.$2),
          isNot(contains(source)),
        );
      });

      test('rolling back ${change.name} removes nothing', () async {
        final source = await inThreeGenerations(change);
        final vectors = await index.vectors();
        final jobs = await index.jobs();
        await rollBack(change.actor, () => change.apply(source.id));
        expect(await index.vectors(), vectors);
        expect(await index.jobs(), jobs);
      });
    }
  });

  group('catching up', () {
    test('changes made while no work was recorded are reconciled without '
        'repeating the rest', () async {
      final kept = [
        await approved('$_old kept'),
        await request(),
        await post(),
      ];
      final edited = await approved('$_old edited');
      final withdrawn = await approved('$_old withdrawn');
      final removed = await approved('$_old removed');
      final pending = await submit('$_old pending');
      final editedRequest = await request();
      final deletedRequest = await request();
      final editedPost = await post();
      final deletedPost = await post();
      await switchTo(first);
      final before = await eligible();
      late String published;
      await withoutIndexingWork(f.pg, () async {
        await unlimited(() => editStatement(edited));
        await decide(edited);
        await decide(pending);
        await withdraw(withdrawn);
        await remove(removed);
        await editRequest(editedRequest);
        await deleteItem(deletedRequest);
        published = await draft(_old);
        await publishRequest(published);
        await editRoot(editedPost);
        await deleteItem(deletedPost);
      });
      final missed = await index.vectors();
      expect(
        missed.keys,
        unorderedEquals([for (final s in before) (first, s)]),
      );
      expect(await index.jobs(), isEmpty);

      await settle(limit: 2);
      await expectIndexed([first]);
      expect(await index.vectors(), {
        for (final id in [...kept, pending, removed])
          (first, await sourceOf(id)): missed[(first, await sourceOf(id))],
      });
      expect(
        (await index.jobs()).keys,
        unorderedEquals([
          for (final id in [
            edited,
            editedRequest,
            published,
            editedPost,
          ])
            (first, await sourceOf(id)),
        ]),
      );
    });

    test('rolling back to the previous generation queues only what changed '
        'since the switch', () async {
      final kept = await approved('$_old kept');
      final withdrawn = await approved('$_old withdrawn');
      final pending = await submit('$_old pending');
      final keptRequest = await request();
      final edited = await request();
      final keptPost = await post();
      await switchTo(first);
      await switchTo(second);
      final retained = await index.vectors();

      await editStatement(pending);
      await editRequest(edited);
      await withdraw(withdrawn);
      final changed = [await sourceOf(pending), await sourceOf(edited)];
      // The inactive generation is only purged until someone needs it.
      expect(
        (await index.jobs()).keys,
        unorderedEquals([for (final source in changed) (second, source)]),
      );
      await completeAll(second);
      final sources = await eligible();

      await index.stage(first);
      await settle();
      expect(
        (await index.jobs()).keys,
        unorderedEquals([for (final source in changed) (first, source)]),
      );
      expect(await index.activate(first), isFalse);
      await expectCurrent(second, sources);
      await complete(first, changed.first);
      expect(await index.activate(first), isFalse);
      await complete(first, changed.last);
      expect(await index.activate(first), isTrue);

      await expectCurrent(first, sources);
      final vectors = await index.vectors();
      for (final id in [kept, keptRequest, keptPost]) {
        final row = (first, await sourceOf(id));
        expect(vectors[row], retained[row], reason: 'rewrote $row');
      }
      expect(
        vectors.keys.map((row) => row.$2.id),
        isNot(contains(withdrawn)),
      );
    });
  });

  group('concurrent changes', () {
    final racing = <_Change>[
      writes.first, // Submission, not approval, creates the job.
      ...statementChanges,
      (
        name: 'a Request publication',
        actor: a,
        seed: () => draft(_old),
        apply: publishRequest,
      ),
      ...contentChanges,
    ];
    Future<void> neighbours() async {
      await approved('$_old neighbour');
      await request();
      await post();
    }

    for (final change in racing) {
      test('${change.name} during an open backfill batch', () async {
        final id = await change.seed();
        await neighbours();
        final count = (await eligible()).length;
        await index.stage(first);
        await overlap(
          held: (hold) => inTransaction((index) async {
            expect(await index.backfill(100), count);
            await hold();
          }),
          concurrent: () => change.apply(id),
        );
        await expectIndexed([first]);
      });

      test('${change.name} during an open generation switch', () async {
        final id = await change.seed();
        await neighbours();
        await switchTo(first);
        await fill(second);
        await overlap(
          held: (hold) => inTransaction((index) async {
            expect(await index.activate(second), isTrue);
            await hold();
          }),
          concurrent: () => change.apply(id),
        );
        await expectIndexed([second]);
        expect(
          (await index.current()).map((row) => row.key.$1),
          everyElement(second),
        );
      });
    }

    for (final change in [...statementChanges, ...contentChanges]) {
      test('${change.name} during an uncommitted completion', () async {
        final id = await change.seed();
        await index.stage(first);
        await settle();
        final source = await sourceOf(id);
        await overlap(
          held: (hold) => inTransaction((index) async {
            expect(
              await index.complete(first, source, Embedding.of(first, source)),
              isTrue,
            );
            await hold();
          }),
          concurrent: () => change.apply(id),
        );
        await expectIndexed([first]);
      });

      for (final (work, run) in [
        (
          'completion',
          (IndexSource source) async {
            await index.complete(first, source, Embedding.of(first, source));
          },
        ),
        (
          'backfill',
          (IndexSource _) async {
            await index.backfill(100);
          },
        ),
      ]) {
        test('$work during an uncommitted change: ${change.name}', () async {
          final id = await change.seed();
          await index.stage(first);
          if (work == 'completion') await settle();
          final source = await sourceOf(id);
          await overlap(
            held: (hold) => getIt<MutatingUnitOfWorkPort>().run<void>(
              actorUserId: change.actor,
              action: () async {
                await change.apply(id);
                await hold();
              },
            ),
            concurrent: () => run(source),
          );
          await expectIndexed([first]);
        });
      }
    }
  });

  group('keyword results never wait for indexing', () {
    Future<List<String>> statements(String word) => f.db.withConnectionScope(
      () async => [
        for (final hit in await f.people.searchStatements(
          viewerId: c,
          context: kConstellationContext,
          query: word,
        ))
          hit.statement.statementId,
      ],
      actorUserId: c,
    );

    Future<List<String>> content(String word) async {
      final hits = await FieldSearchReader(f.db).read(
        viewerId: a,
        context: kConstellationContext,
        words: [word.toLowerCase()],
      );
      return [
        for (final hit in hits.requests) hit.id,
        for (final hit in hits.posts) hit.id,
      ];
    }

    Future<void> expectWording(
      String word,
      String? statement,
      List<String> items,
    ) async {
      const limit = Duration(seconds: 10);
      expect(await statements(word).timeout(limit), [?statement], reason: word);
      expect(
        await content(word).timeout(limit),
        unorderedEquals(items),
        reason: word,
      );
    }

    for (final state in [
      'without any generation',
      'with unfinished jobs',
      'with every job locked by another connection',
    ]) {
      test(state, () async {
        final statement = await approved(_old);
        final items = [await request(), await post()];
        if (state != 'without any generation') {
          await switchTo(first);
        }
        await unlimited(() => editStatement(statement));
        await decide(statement);
        await editRequest(items.first);
        await editRoot(items.last);
        Future<void> expectReplaced() async {
          await expectWording(_new, statement, items);
          await expectWording(_old, null, const []);
        }

        await expectReplaced();
        // Nothing has embedded the new wording yet.
        expect(await index.vectors(), isEmpty);
        expect(
          await index.jobs(),
          hasLength(state == 'without any generation' ? 0 : 3),
        );
        if (state != 'with every job locked by another connection') return;
        final holder = await connect();
        await holder.runTx((tx) async {
          final locked = await tx.execute(
            'SELECT source_id FROM public.search_index_job FOR UPDATE',
          );
          expect(locked, hasLength(3));
          await expectReplaced();
          // Sources written meanwhile are found by the next read as well.
          final other = await submit('Bicycles');
          await decide(other).timeout(kCompletionWait);
          final added = await draft('Bicycles');
          await publishRequest(added).timeout(kCompletionWait);
          await expectWording('Bicycles', other, [added]);
        });
      });
    }
  });

  group('private storage', () {
    void expectStorage() => expect(
      added,
      containsAll([
        'search_index_generation',
        'search_index_job',
        'search_index_vector',
      ]),
      reason: 'The upgrade added no search index storage',
    );

    test('fresh and upgraded tables are identical and match Drift', () async {
      expectStorage();
      final drift = {for (final t in f.db.allTables) t.actualTableName: t};
      expect(await publicTableNames(f.pg), containsAll(added));
      for (final table in added) {
        final schema = await statementTableSchema(f.pg, table);
        expect(
          await statementTableSchema(legacy.pg, table),
          schema,
          reason: table,
        );
        expect(drift, contains(table));
        expect(
          drift[table]!.$columns.map((column) => column.name),
          unorderedEquals([
            for (final row in schema)
              if (row.first == 'column') row[1],
          ]),
          reason: table,
        );
      }
    });

    test('no role or Hasura can reach the tables directly', () async {
      expectStorage();
      await expectNoDirectGrants(f.pg, added);
      await expectNoDirectGrants(legacy.pg, added);
    });

    test('an account with only legacy labels gets no statement job', () async {
      expect(
        await publicTableNames(legacy.pg),
        isNot(contains(legacyLabelTable)),
      );
      final upgraded = SearchIndexMaintenance(legacy.pg);
      await upgraded.stage(first);
      await settle(worker: upgraded);
      expect(
        (await upgraded.jobs()).keys.map((job) => (job.$2.type, job.$2.id)),
        [('request', _legacyRequest)],
      );
    });

    test('indexing reports neither wording nor vector values', () async {
      const marker = 'Zqsecretwording';
      final output = <String>[];
      final worker = await Connection.open(
        f.session.target.databaseEnv.pgEndpoint,
        settings: ConnectionSettings(
          sslMode: SslMode.disable,
          transformer: fieldBackfillNotices(output),
        ),
      );
      addTearDown(worker.close);
      final indexing = SearchIndexMaintenance(worker, rejections: output);
      final level = Logger.root.level;
      Logger.root.level = Level.ALL;
      final records = Logger.root.onRecord.listen(
        (record) => output.add(logRecordText(record)),
      );
      final values = unitVector('secret');
      final invalid = [
        Embedding(float32Bytes(values), mean: 0.25, digest: sha256Of([1])),
        Embedding(float32Bytes(values)),
        Embedding(float32Bytes(values), mean: double.nan),
        Embedding(float32Bytes(values), mean: 0.25, format: 'float64le'),
        Embedding(float32Bytes(values), mean: 0.25, dimension: 767),
        Embedding(float32Bytes([...values]..[767] = double.nan), mean: 0.25),
        Embedding(float32Bytes([...values]..[767] = 3), mean: 0.25),
      ];
      try {
        await runZoned(
          () async {
            // Without this the check below could pass by hearing nothing.
            await worker.execute(
              r"DO $$ BEGIN RAISE NOTICE 'notice-probe'; END $$",
            );
            final statement = await approved('$marker statement');
            final request = await seed.request(
              '$marker description',
              title: '$marker title',
            );
            await seed.post(FieldContentFixture.lateRoot('$marker root'));
            await indexing.stage(first);
            await settle(worker: indexing, limit: 1);
            expect(await indexing.jobs(), hasLength(3));
            final source = await sourceOf(statement);
            for (final embedding in invalid) {
              expect(
                await indexing.complete(first, source, embedding),
                isFalse,
              );
            }
            expect(await indexing.activate(first), isFalse);
            await withoutIndexingWork(f.pg, () async {
              await withdraw(statement);
              await editRequest(request, description: '$marker edited');
            });
            expect(
              await indexing.complete(
                first,
                source,
                Embedding(float32Bytes(values), mean: 0.25),
              ),
              isFalse,
            );
            await settle(worker: indexing, limit: 1);
            expect(await indexing.jobs(), hasLength(2));
          },
          zoneSpecification: ZoneSpecification(
            print: (_, _, _, line) => output.add(line),
          ),
        );
      } finally {
        await records.cancel();
        Logger.root.level = level;
      }
      final report = output.join('\n').toLowerCase();
      expect(report, contains('notice-probe'));
      expect(report, isNot(contains(marker.toLowerCase())));
      final start = float32Bytes(values).sublist(0, 9);
      expect(
        report,
        isNot(
          contains(
            start.map((x) => x.toRadixString(16).padLeft(2, '0')).join(),
          ),
        ),
      );
      expect(report, isNot(contains(base64Encode(start).toLowerCase())));
    });
  });
}
