/// One database and the servers that follow each other on it, with an encoder
/// that can fail or end the process (`crashing_encoder.c`).
library;

import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:dart_jsonwebtoken/dart_jsonwebtoken.dart';
import 'package:ffi/ffi.dart';
import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

import 'package:tentura_root/domain/entity/auth_request_intent.dart';
import 'package:tentura_server/consts/constellation_consts.dart';
import 'package:tentura_server/domain/enum.dart';

import '../support/disposable_pg_target.dart';
import '../support/field_content_fixture.dart';
import '../support/search_index_maintenance.dart';
import '../support/statement_visibility_fixture.dart';
import 'encoder_server_fixture.dart';

export 'encoder_server_fixture.dart';

/// Contract to implement, and the only place that binds the tests to a name. A
/// different name needs a change here alone.
///
/// All state that has to survive a restart is in PostgreSQL, in tables whose
/// names contain one of the words of [_ownTables], with every time in a
/// timestamptz column. A running server looks for due work again every few
/// seconds, so it notices when a lease of another server or a wait runs out.
abstract final class CrashRecoveryContract {
  /// The operator's bearer token for [healthPath]. Unset: no such route.
  static const healthTokenVariable = 'SEMANTIC_HEALTH_TOKEN';
  static const healthPath = '/health/semantic';

  // Its JSON object.
  static const state = 'state';
  static const safeMode = 'safeMode';

  /// Unfinished work that may still be attempted, so without quarantined work.
  static const queuedJobs = 'queuedJobs';
  static const quarantinedRevisions = 'quarantinedRevisions';

  /// Native crashes that count towards safe mode now.
  static const recentCrashes = 'recentCrashes';

  /// How long an ordinary failure waits for its second attempt.
  static const retryDelayVariable = 'SEARCH_INDEX_RETRY_DELAY_MS';

  /// Arguments of the server executable (`bin/tentura.dart`), which then ends
  /// safe mode and forgets the counted crashes, and exits with code 0.
  static const recovery = ['semantic_recovery'];

  /// The same command, which then releases the quarantined revision of a
  /// source, given as `statement:<id>`, `request:<id>` or `post:<id>`.
  static List<String> release(IndexSource source) => [
    ...recovery,
    '--release',
    '${source.type}:${source.id}',
  ];
}

const _ownTables = '(search_index|semantic|encoder|native|crash)';

const healthToken = 'operator-token-0123456789-0123456789-abcdef';

const query = 1;
const passage = 2;

/// Words that `crashing_encoder.c` reacts to.
const aborts = 'Abortnow';
const alwaysFails = 'Failalways';
const failsOnce = 'Failonce';

const generation = (
  encoder: 'gemma-mini20-int8a4-v1',
  background: 'nl-en-ru-v1',
);

/// Owns the Requests and Posts. The API accepts only hexadecimal account IDs.
const owner = 'U0f1e1d5ea4c4';

typedef EncoderEvent = ({String name, int kind, List<String> texts});

/// Builds the encoder that the servers load.
String buildCrashingEncoder(Directory into) {
  final library = '${into.path}/libcrashing_encoder.so';
  final build = Process.runSync('cc', [
    '-shared',
    '-fPIC',
    '-Wall',
    '-Wextra',
    '-Werror',
    '-o',
    library,
    'test/statement_search/crashing_encoder.c',
    '-lpthread',
    '-lm',
  ]);
  expect(build.exitCode, 0, reason: '${build.stderr}');
  return library;
}

Future<String> compileKernel(String source, Directory into) async {
  final kernel = '${into.path}/${source.split('/').last}.dill';
  final result = await Process.run(Platform.resolvedExecutable, [
    'compile',
    'kernel',
    source,
    '-o',
    kernel,
  ]);
  expect(result.exitCode, 0, reason: '${result.stderr}');
  return kernel;
}

final class CrashRecoveryFixture {
  CrashRecoveryFixture._(
    this.people,
    this._server,
    this._command,
    this._library,
  );

  final StatementVisibilityFixture people;

  /// The command lines of the probed server and of the server executable.
  final List<String> _server;
  final List<String> _command;
  final String _library;

  late final index = SearchIndexMaintenance(db);
  late final _content = FieldContentFixture(db, owner);

  /// Of the current test. Its servers share the switches and events.
  late Directory directory;

  Connection get db => people.pg;
  DisposablePgTarget get target => people.session.target;

  static DisposablePgTarget newTarget(String name) =>
      DisposablePgTarget.fromNamedEnvironment(
        envVarName: 'TENTURA_${name.toUpperCase()}_PG_TEST_DB',
        defaultNamePrefix: 'tentura_test_$name',
        useDevBindings: true,
      );

  /// Prepares the database of [session] for all tests of a suite.
  static Future<CrashRecoveryFixture> prepare(
    DisposablePgWriterSession session, {
    required List<String> server,
    required List<String> command,
    required String library,
  }) async {
    final fixture = CrashRecoveryFixture._(
      StatementVisibilityFixture(session),
      server,
      command,
      library,
    );
    final db = session.writer;
    await prepareServerDatabase(db);
    // The server wants the extension, but its functions would write the people
    // and Requests of these tests to the shared MeritRank service.
    await db.execute(r'''
DO $$
DECLARE f regprocedure;
BEGIN
  FOR f IN SELECT d.objid::regprocedure FROM pg_depend d
    JOIN pg_extension e ON e.oid = d.refobjid AND e.extname = 'pgmer2'
    WHERE d.refclassid = 'pg_extension'::regclass
      AND d.classid = 'pg_proc'::regclass AND d.deptype = 'e'
  LOOP
    EXECUTE format('ALTER EXTENSION pgmer2 DROP FUNCTION %s', f);
    EXECUTE format('DROP FUNCTION %s', f);
  END LOOP;
END
$$
''');
    await db.execute('CREATE SCHEMA pristine');
    for (final table in await fixture._tables()) {
      await db.execute(
        'CREATE TABLE pristine."$table" AS TABLE public."$table"',
      );
    }
    return fixture;
  }

  Future<List<String>> _tables([String pattern = _ownTables]) async => [
    for (final row in await db.execute('''
SELECT tablename::text FROM pg_tables
WHERE schemaname = 'public' AND tablename ~ '$pattern' ORDER BY 1
'''))
      row.single! as String,
  ];

  Future<List<String>> _columns(String table, String condition) async => [
    for (final row in await db.execute('''
SELECT quote_ident(attname) FROM pg_attribute
WHERE attrelid = 'public."$table"'::regclass AND attnum > 0
  AND NOT attisdropped AND attgenerated = '' AND $condition ORDER BY attnum
'''))
      row.single! as String,
  ];

  /// As on a new installation: people who trust each other, and nothing else.
  Future<void> reset() async {
    directory = await Directory.systemTemp.createTemp('crash_recovery_');
    final created = directory;
    addTearDown(() => created.delete(recursive: true));
    await people.reset();
    await people.insertUsers([owner]);
    final tables = await _tables();
    await db.runTx((tx) async {
      await tx.execute('SET LOCAL session_replication_role = replica');
      await tx.execute(
        'TRUNCATE ${tables.map((t) => 'public."$t"').join(', ')} '
        'RESTART IDENTITY',
      );
    });
    for (final table in tables) {
      final columns = (await _columns(table, 'true')).join(', ');
      await db.runTx((tx) async {
        await tx.execute('SET LOCAL session_replication_role = replica');
        await tx.execute(
          'INSERT INTO public."$table" ($columns) OVERRIDING SYSTEM VALUE '
          'SELECT $columns FROM pristine."$table"',
        );
      });
    }
    for (final (left, right) in requiredPairs) {
      await people.trust(left, right);
    }
  }

  /// For the server everything it recorded is now [duration] older.
  Future<void> passTime(Duration duration) async {
    final times = {
      for (final table in await _tables())
        table: await _columns(table, "atttypid = 'timestamptz'::regtype"),
    };
    await db.runTx((tx) async {
      await tx.execute('SET LOCAL session_replication_role = replica');
      for (final MapEntry(key: table, value: columns) in times.entries) {
        if (columns.isEmpty) continue;
        final changes = [
          for (final column in columns)
            "$column = $column - interval '${duration.inSeconds} seconds'",
        ];
        await tx.execute('UPDATE public."$table" SET ${changes.join(', ')}');
      }
    });
  }

  // -------------------------------------------------------------------------
  // Servers.

  /// Starts a server that may end before it serves. With [coreFiles] it runs
  /// where nothing outside the process limits its core files.
  Future<EncoderServer> launch({
    bool enabled = true,
    bool coreFiles = false,
    bool withToken = true,
    List<String> switches = const [],
    Map<String, String> settings = const {},
    Directory? directory,
  }) {
    final probes = directory ?? this.directory;
    final files = Directory('${probes.path}/files')..createSync();
    return EncoderServer.launch(
      [
        if (coreFiles) ...[
          'bash',
          '-c',
          r'ulimit -c unlimited; exec "$@"',
          'bash',
        ],
        ..._server,
      ],
      target,
      directory: probes,
      workingDirectory: files.path,
      library: _library,
      switches: switches,
      settings: {
        ...noDeadline,
        'HOME': files.path,
        'TMPDIR': files.path,
        'IMAGES_PATH': files.path,
        'SEMANTIC_SEARCH_ENABLED': '$enabled',
        'TENTURA_ENCODER_DIR': probes.path,
        if (withToken) CrashRecoveryContract.healthTokenVariable: healthToken,
        ...settings,
      },
    );
  }

  Future<EncoderServer> start({
    bool enabled = true,
    bool coreFiles = false,
    bool withToken = true,
    List<String> switches = const [],
    Map<String, String> settings = const {},
    Directory? directory,
  }) async {
    final server = await launch(
      enabled: enabled,
      coreFiles: coreFiles,
      withToken: withToken,
      switches: switches,
      settings: settings,
      directory: directory,
    );
    await server.awaitServing();
    return server;
  }

  Future<EncoderServer> startReady({bool coreFiles = false}) async {
    final server = await start(coreFiles: coreFiles);
    await server.awaitState('ready');
    return server;
  }

  Future<void> stop(EncoderServer server) async {
    server.terminate();
    await server.expectCleanExit();
  }

  /// The native library ended the process, and nothing else did.
  Future<void> expectCrash(EncoderServer server) async => expect(
    await server.ended,
    -ProcessSignal.sigabrt.signalNumber,
    reason: server.output,
  );

  /// Ends the process of a ready [server] with a query.
  Future<void> crashByQuery(EncoderServer server, [String text = '']) async {
    server.ask('Worker #0', ['$aborts $text']);
    await expectCrash(server);
  }

  /// Runs the operator's command as documented, on this database.
  Future<String> operate(List<String> arguments) async {
    final env = target.databaseEnv;
    final result = await Process.run(
      _command.first,
      [..._command.sublist(1), ...arguments],
      includeParentEnvironment: false,
      environment: {
        'ENVIRONMENT': 'dev',
        'SERVER_NAME': 'http://127.0.0.1',
        'IMAGE_SERVER': 'http://127.0.0.1',
        'POSTGRES_HOST': env.pgHost,
        'POSTGRES_PORT': '${env.pgPort}',
        'POSTGRES_DBNAME': env.pgDatabase,
        'POSTGRES_USERNAME': env.pgUsername,
        'POSTGRES_PASSWORD': env.pgPassword,
        'SEMANTIC_SEARCH_ENABLED': 'true',
      },
    ).timeout(const Duration(minutes: 1));
    final output = '${result.stdout}\n${result.stderr}';
    expect(result.exitCode, 0, reason: output);
    return output;
  }

  /// What the operator's route tells about [server].
  Future<Map<String, Object?>> metrics(EncoderServer server) async {
    final response = await server.get(
      'Worker #0',
      CrashRecoveryContract.healthPath,
      bearer: healthToken,
    );
    expect(
      response.status,
      200,
      reason: 'health metrics for the operator: ${response.body}',
    );
    return jsonDecode(response.body) as Map<String, Object?>;
  }

  // -------------------------------------------------------------------------
  // What the native library was asked.

  static List<EncoderEvent> eventsIn(Directory directory) {
    final file = File('${directory.path}/events');
    if (!file.existsSync()) return [];
    return [
      for (final line in file.readAsLinesSync())
        if (line.split(' ') case [final name, ...final rest])
          (
            name: name,
            kind: rest.isEmpty ? 0 : int.parse(rest.first),
            texts: [
              if (rest.length > 1)
                for (final text in rest[1].split(',')) _fromHex(text),
            ],
          ),
    ];
  }

  static String _fromHex(String hex) => utf8.decode([
    for (var i = 0; i < hex.length; i += 2)
      int.parse(hex.substring(i, i + 2), radix: 16),
  ]);

  List<EncoderEvent> get events => eventsIn(directory);

  /// How often the library was opened by all servers of this test.
  int get opens => events.where((event) => event.name == 'open').length;

  /// Native calls that began to encode a passage containing [word].
  int attempts(String word, [Directory? directory]) =>
      eventsIn(directory ?? this.directory)
          .where(
            (event) =>
                event.name == 'start' &&
                event.kind == passage &&
                event.texts.any((text) => text.contains(word)),
          )
          .length;

  Future<void> awaitAttempt(
    String word,
    EncoderServer server, {
    int number = 1,
  }) => _soon(
    () => attempts(word) >= number,
    () =>
        'Passage "$word" was sent to the encoder ${attempts(word)} times, '
        'not $number.\n${server.output}',
  );

  void hold([String word = '']) =>
      File('${directory.path}/hold-encode').writeAsStringSync(word);
  void release() => File('${directory.path}/hold-encode').deleteSync();

  late final _fixtureVector = DynamicLibrary.open(_library)
      .lookupFunction<
        Void Function(Uint32, Pointer<Uint8>, Size, Pointer<Float>),
        void Function(int, Pointer<Uint8>, int, Pointer<Float>)
      >('fixture_vector');

  /// What the library returns for [text].
  Float32List vectorOf(int kind, String text) => using((arena) {
    final bytes = utf8.encode(text);
    final data = arena<Uint8>(bytes.length + 1);
    data.asTypedList(bytes.length).setAll(0, bytes);
    final values = arena<Float>(kEmbeddingDimension);
    _fixtureVector(kind, data, bytes.length, values);
    return Float32List.fromList(values.asTypedList(kEmbeddingDimension));
  });

  // -------------------------------------------------------------------------
  // Sources and their index.

  var _keys = 0;

  Future<IndexSource> _approve(
    ({String statementId, String revisionId}) ids,
  ) async {
    await people.store.decide(
      statementId: ids.statementId,
      revisionId: ids.revisionId,
      decision: 'approved',
    );
    return (type: 'statement', id: ids.statementId, revision: ids.revisionId);
  }

  /// A's approved statement about B.
  Future<IndexSource> statement(String text) async => _approve(
    await people.store.create(
      authorId: a,
      subjectId: b,
      text: text,
      submissionKey: 'crash-${++_keys}',
    ),
  );

  Future<IndexSource> reviseStatement(IndexSource source, String text) async =>
      _approve(
        await people.store.revise(
          authorId: a,
          statementId: source.id,
          text: text,
          submissionKey: 'crash-${++_keys}',
        ),
      );

  Future<IndexSource> _current(String type, String id) async => (
    type: type,
    id: id,
    revision:
        (await db.execute(
              'SELECT field_content_revision::text FROM public.beacon '
              "WHERE id = '$id'",
            )).single.single!
            as String,
  );

  /// Published by [owner], who can therefore find both.
  Future<IndexSource> request(
    String text, {
    String title = 'Weekend plan',
  }) async => _current('request', await _content.request(text, title: title));
  Future<IndexSource> post(String text) async =>
      _current('post', await _content.post(text));

  Future<IndexSource> editRequest(IndexSource source, String text) async {
    await db.execute(
      Sql.named('UPDATE public.beacon SET description = @text WHERE id = @id'),
      parameters: {'text': text, 'id': source.id},
    );
    return _current(source.type, source.id);
  }

  Future<IndexSource> editPost(IndexSource source, String text) async {
    await db.execute(
      Sql.named(
        'UPDATE public.beacon_room_message SET body = @text '
        'WHERE beacon_id = @id',
      ),
      parameters: {'text': text, 'id': source.id},
    );
    return _current(source.type, source.id);
  }

  /// The revisions that have a vector, in whatever generation.
  Future<List<IndexSource>> indexed() async => [
    for (final (_, source) in (await index.vectors()).keys) source,
  ];

  Future<List<IndexSource>> queued() async => [
    for (final (_, source) in (await index.jobs()).keys) source,
  ];

  Future<void> awaitIndexed(
    Iterable<IndexSource> sources,
    EncoderServer server,
  ) async {
    var missing = sources.toList();
    await _soon(
      () async {
        final done = await indexed();
        missing = [
          for (final source in sources)
            if (!done.contains(source)) source,
        ];
        return missing.isEmpty;
      },
      () => 'Never indexed: $missing\n${server.output}',
    );
  }

  /// Returns when [server] has looked for work after this call, twice: what it
  /// has not begun by then, it does not consider due.
  Future<void> awaitIdlePass(EncoderServer server) async {
    for (var i = 0; i < 2; i++) {
      await awaitIndexed([await statement('Canary ${++_keys}')], server);
    }
  }

  /// Every row of the server's own indexing and crash state that mentions
  /// [source], with the transaction that wrote it.
  Future<Set<String>> rowsAbout(IndexSource source) async => {
    for (final table in await _tables())
      for (final row in await db.execute(
        Sql.named(
          "SELECT xmin::text || ' ' || to_jsonb(t)::text "
          'FROM public."$table" t WHERE strpos(to_jsonb(t)::text, @revision) > 0',
        ),
        parameters: {'revision': source.revision},
      ))
        '$table ${row.single}',
  };

  /// Lets the first transaction that writes about [source] in the server's own
  /// state commit, which is its claim if the job is already queued, and stops
  /// whoever writes about it next.
  Future<({Future<bool> Function() isPaused, Future<void> Function() end})>
  pauseAfterClaim(IndexSource source) async {
    const paused = 602026;
    final gate = await Connection.open(
      target.databaseEnv.pgEndpoint,
      settings: target.databaseEnv.pgEndpointSettings,
    );
    const waiting =
        'FROM pg_locks l JOIN pg_database d ON d.oid = l.database '
        "WHERE d.datname = current_database() AND l.locktype = 'advisory' "
        'AND l.objid = $paused AND NOT l.granted';
    Future<void> end() async {
      // The session of a killed server would still finish its write.
      await db.execute('SELECT pg_terminate_backend(l.pid, 10000) $waiting');
      await db.execute(
        'DROP FUNCTION IF EXISTS pristine.pause_after_claim() CASCADE',
      );
      await db.execute('DROP TABLE IF EXISTS pristine.claim');
      await gate.close();
    }

    addTearDown(end);
    await gate.execute('SELECT pg_advisory_lock($paused)');
    await db.execute('CREATE TABLE pristine.claim (xid xid8 UNIQUE)');
    await db.execute('''
CREATE FUNCTION pristine.pause_after_claim() RETURNS trigger LANGUAGE plpgsql AS \$\$
DECLARE
  written text := to_jsonb(CASE WHEN TG_OP = 'DELETE' THEN OLD ELSE NEW END)::text;
BEGIN
  IF strpos(written, '${source.id}') > 0 OR strpos(written, '${source.revision}') > 0 THEN
    IF EXISTS (SELECT FROM pristine.claim WHERE xid <> pg_current_xact_id()) THEN
      PERFORM pg_advisory_xact_lock_shared($paused);
    ELSE
      INSERT INTO pristine.claim VALUES (pg_current_xact_id()) ON CONFLICT DO NOTHING;
    END IF;
  END IF;
  RETURN NULL;
END
\$\$
''');
    for (final table in await _tables()) {
      await db.execute('''
CREATE TRIGGER zz_pause_after_claim AFTER INSERT OR UPDATE OR DELETE ON public."$table"
FOR EACH ROW EXECUTE FUNCTION pristine.pause_after_claim()
''');
    }
    return (
      isPaused: () async =>
          (await db.execute('SELECT count(*) $waiting')).single.single! as int >
          0,
      end: end,
    );
  }

  /// Every row of the database as text, by table.
  Future<Map<String, List<String>>> dump([String tables = '']) async => {
    for (final table in await _tables(tables))
      table: [
        for (final row in await db.execute(
          'SELECT to_jsonb(t)::text FROM public."$table" t ORDER BY 1',
        ))
          row.single! as String,
      ],
  };

  // -------------------------------------------------------------------------
  // Search.

  late final _viewer =
      JWT({
        AuthRequestIntent.keyRoles: UserRoles.user.name,
      }, subject: owner).sign(
        target.databaseEnv.privateKey,
        algorithm: JWTAlgorithm.EdDSA,
        expiresIn: const Duration(hours: 1),
      );

  /// The data that [owner] gets for a GraphQL [document], without any error.
  Future<Map<String, Object?>> query(
    EncoderServer server,
    String worker,
    String document,
  ) async {
    final response = await server.post(worker, '/api/v2/graphql', {
      'query': document,
    }, bearer: _viewer);
    expect(response.status, 200, reason: '${response.body}\n${server.output}');
    final answer = jsonDecode(response.body) as Map<String, Object?>;
    expect(answer['errors'], isNull, reason: response.body);
    return answer['data']! as Map<String, Object?>;
  }

  /// The Field search of [owner] through the public API of one web worker.
  Future<Object?> searchField(
    EncoderServer server,
    String worker,
    String word,
  ) async => (await query(
    server,
    worker,
    '{ fieldSearch(query: "$word", context: "") '
    '{ people { id } requests { id title } posts { id rootExcerpt } } }',
  ))['fieldSearch'];

  /// The Requests that [owner] finds, and what the answer says about search by
  /// meaning.
  Future<Map<String, Object?>> findRequests(
    EncoderServer server,
    String worker,
    String word,
  ) async {
    final answer =
        (await query(
              server,
              worker,
              '{ fieldSearch(query: "$word", context: "") '
              '{ availability requests { id } } }',
            ))['fieldSearch']!
            as Map<String, Object?>;
    return {
      'ids': [
        for (final hit in answer['requests']! as List<Object?>)
          (hit! as Map<String, Object?>)['id'],
      ],
      'availability': answer['availability'],
    };
  }

  /// Statements that C finds by keyword.
  Future<List<String>> searchStatements(String word) =>
      people.db.withConnectionScope(
        () async => [
          for (final hit in await people.people.searchStatements(
            viewerId: c,
            context: kConstellationContext,
            query: word,
          ))
            hit.statement.statementId,
        ],
        actorUserId: c,
      );
}

/// Indexing in these tests takes well under a second; waits between looks for
/// work are a few seconds.
const _soonLimit = Duration(seconds: 30);

Future<void> _soon(
  FutureOr<bool> Function() condition,
  String Function() failure,
) async {
  final clock = Stopwatch()..start();
  while (!await condition()) {
    if (clock.elapsed > _soonLimit) fail(failure());
    await Future<void>.delayed(const Duration(milliseconds: 25));
  }
}

Future<void> soon(FutureOr<bool> Function() condition, String failure) =>
    _soon(condition, () => failure);

/// Core files of the ended process [pid], wherever this host puts them.
List<String> coreFiles(int pid, Directory workingDirectory) {
  final pattern = File(
    '/proc/sys/kernel/core_pattern',
  ).readAsStringSync().trim();
  final places = {
    workingDirectory,
    // Ubuntu pipes cores to apport, which honours the process's limit.
    Directory('/var/lib/apport/coredump'),
    if (pattern.startsWith('/')) File(pattern).parent,
  };
  return [
    for (final place in places)
      if (place.existsSync())
        for (final file in place.listSync().whereType<File>())
          if (file.uri.pathSegments.last case final name
              when name.contains('core') &&
                  (place.path == workingDirectory.path ||
                      name.contains('$pid')))
            file.path,
  ];
}
