@Tags(['pg', 'multi-connection', 'repo-files'])
@Timeout(Duration(minutes: 5))
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:test/test.dart';

import '../support/disposable_pg_target.dart';
import '../support/search_index_maintenance.dart';
import '../support/statement_visibility_fixture.dart' show a;
import 'crash_recovery_fixture.dart';

typedef _Contract = CrashRecoveryContract;

const _marker = 'zqmarker81c4';

Future<String> _compile(String source, Directory into) async {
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

/// Forms in which a text could be recognised without being quoted.
Set<String> _traces(String text) => {
  for (final form in {text, text.trim(), text.toLowerCase()}) ...{
    form,
    for (final digest in [md5, sha1, sha224, sha256, sha384, sha512])
      if (digest.convert(utf8.encode(form)) case final value) ...{
        '$value',
        base64.encode(value.bytes).replaceAll('=', ''),
        base64Url.encode(value.bytes).replaceAll('=', ''),
      },
    base64.encode(utf8.encode(form)).replaceAll('=', ''),
    [
      for (final byte in utf8.encode(form))
        byte.toRadixString(16).padLeft(2, '0'),
    ].join(),
  },
};

Future<void> main() async {
  final target = CrashRecoveryFixture.newTarget('crash_recovery');
  final skipReason = await pgSkipReason(target);

  // tentura-pyi22: on CI the server's clean shutdown races and the shard never exits.
  final quarantine = Platform.environment['CI'] == 'true'
      ? 'quarantined on CI: tentura-pyi22'
      : null;

  group('Server with a crashing encoder', skip: skipReason ?? quarantine, () {
    late CrashRecoveryFixture f;

    setUpAll(() async {
      final previous = driftRuntimeOptions.dontWarnAboutMultipleDatabases;
      driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
      addTearDown(
        () => driftRuntimeOptions.dontWarnAboutMultipleDatabases = previous,
      );
      final build = await Directory.systemTemp.createTemp('crash_build_');
      addTearDown(() => build.delete(recursive: true));
      final [server, command] = await Future.wait([
        _compile('test/statement_search/encoder_server_probe.dart', build),
        _compile('bin/tentura.dart', build),
      ]);
      final library = buildCrashingEncoder(build);
      final session = await setUpDisposablePgWriter(
        target: target,
        createPgmer2Extension: true,
      );
      addTearDown(() => tearDownDisposablePgWriter(session: session));
      f = await CrashRecoveryFixture.prepare(
        session,
        server: [Platform.resolvedExecutable, server],
        command: [Platform.resolvedExecutable, command],
        library: library,
      );
      addTearDown(f.people.db.close);
    });

    setUp(() => f.reset());

    /// The active generation holds [sources] and nothing else, each encoded
    /// from its current text, which contains [texts] at the same place.
    Future<void> expectCurrent(
      List<IndexSource> sources,
      List<String> texts,
    ) async {
      final stored = await f.index.current();
      expect(
        [for (final vector in stored) vector.key],
        unorderedEquals([for (final source in sources) (generation, source)]),
      );
      for (final (i, source) in sources.indexed) {
        final vector = stored.singleWhere((v) => v.key.$2 == source);
        expect(
          vector.mean,
          source.type == 'statement' ? isNotNull : isNull,
          reason: '$source',
        );
        expect(
          [
            for (final event in f.events)
              if (event.name == 'start' && event.kind == passage)
                for (final text in event.texts)
                  if (text.contains(texts[i]))
                    float32Bytes(f.vectorOf(passage, text)),
          ],
          contains(equals(vector.bytes)),
          reason: 'the vector of "${texts[i]}"',
        );
      }
    }

    group('indexing', () {
      test('a first start indexes every kind of source and activates the '
          'configured generation', () async {
        const texts = [
          'Repairs bicycles',
          'Plants an orchard',
          'Lend a ladder',
          'Bakes sourdough',
        ];
        final sources = [
          await f.statement(texts[0]),
          await f.statement(texts[1]),
          await f.request(texts[2]),
          await f.post(texts[3]),
        ];
        final server = await f.start();
        await f.awaitIndexed(sources, server);
        await soon(
          () async => (await f.index.current()).isNotEmpty,
          'The complete generation never became active.\n${server.output}',
        );
        expect(await f.queued(), isEmpty);
        await expectCurrent(sources, texts);
        // Specific to a passage, not a constant.
        final means = {
          for (final vector in await f.index.current()) ?vector.mean,
        };
        expect(means, hasLength(2));
        await server.awaitState('ready');
        expect(f.opens, 1);
      });

      test('a server with search by meaning off leaves the work alone, and '
          'the next enabled start catches up', () async {
        final old = [
          await f.request('Lend a ladder'),
          await f.post('Bakes sourdough'),
        ];
        final first = await f.start();
        await f.awaitIndexed(old, first);
        await f.stop(first);

        final events = f.events.length;
        final disabled = await f.start(enabled: false);
        final sources = [
          await f.statement('Repairs bicycles'),
          await f.editRequest(old[0], 'Lend a telescope'),
          await f.editPost(old[1], 'Bakes pretzels'),
        ];
        expect(sources, isNot(contains(anyOf(old.map(equals).toList()))));
        final work = await f.dump('search_index_job');
        expect(await disabled.semanticState('Worker #0'), 'disabled');
        expect(disabled.mappedFiles, isNot(contains('crashing_encoder')));
        await f.stop(disabled);
        expect(await f.dump('search_index_job'), work);
        expect(f.events, hasLength(events));

        final second = await f.start();
        await f.awaitIndexed(sources, second);
        await expectCurrent(sources, [
          'Repairs bicycles',
          'Lend a telescope',
          'Bakes pretzels',
        ]);
        expect(await f.queued(), isEmpty);
      });
    });

    group('a leased job', () {
      Future<Directory> otherDirectory() async {
        final other = await Directory.systemTemp.createTemp('crash_other_');
        addTearDown(() => other.delete(recursive: true));
        return other;
      }

      test('is not encoded by a second server while the first works on it, '
          'which leaves the other jobs to the second', () async {
        final long = await f.statement('Lengthy story');
        f.hold('Lengthy');
        final first = await f.start();
        await f.awaitAttempt('Lengthy', first);

        final other = await otherDirectory();
        final second = await f.start(directory: other);
        await f.awaitIdlePass(second);
        expect(f.attempts('Lengthy', other), 0);

        f.release();
        await f.awaitIndexed([long], first);
        await f.awaitIdlePass(second);
        expect(f.attempts('Lengthy'), 1);
        expect(f.attempts('Lengthy', other), 0);
        expect(
          (await f.indexed()).where((source) => source == long),
          hasLength(1),
        );
      });

      test('of a server that died before its native call is encoded after the '
          'lease expires, not before', () async {
        // The generation is active, so a new source is queued at once and the
        // first write to the job is its claim.
        final prepared = await f.start();
        await f.awaitIdlePass(prepared);
        await f.stop(prepared);
        final source = await f.statement('Interrupted story');

        final claimed = await f.pauseAfterClaim(source);
        final holder = await f.start();
        await soon(
          claimed.isPaused,
          'No claim was committed before the work that precedes a native '
          'call.\n${holder.output}',
        );
        expect(f.attempts('Interrupted'), 0);
        holder.process.kill(ProcessSignal.sigkill);
        await holder.ended;
        await claimed.end();

        final next = await f.start();
        await f.awaitIdlePass(next);
        expect(f.attempts('Interrupted'), 0);

        await f.passTime(const Duration(days: 1));
        await f.awaitIndexed([source], next);
        await f.awaitIdlePass(next);
        expect(f.attempts('Interrupted'), 1);
        expect((await f.metrics(next))[_Contract.quarantinedRevisions], 0);
      });

      test('that expired gives its former holder nothing to store', () async {
        final source = await f.statement('Lengthy story');
        f.hold('Lengthy');
        final former = await f.start();
        await f.awaitAttempt('Lengthy', former);
        // It cannot renew anything while it is stopped.
        former.process.kill(ProcessSignal.sigstop);
        await f.passTime(const Duration(days: 1));

        final next = await f.start(directory: await otherDirectory());
        // A holder that vanished during a native call may count as crashed.
        await soon(
          () async =>
              (await f.indexed()).contains(source) ||
              (await f.metrics(next))[_Contract.quarantinedRevisions] == 1,
          'Nobody took the expired job over.\n${next.output}',
        );
        await f.stop(next);
        Future<List<String>> stored() async => [
          for (final row in (await f.index.vectors()).entries)
            if (row.key.$2 == source) '${row.key} written by ${row.value}',
        ];
        final before = await stored();

        former.process.kill(ProcessSignal.sigcont);
        f.release();
        await f.awaitIdlePass(former);
        expect(await stored(), before);
      });

      test('of a Request edited meanwhile yields the vector of the new text '
          'only', () async {
        final old = await f.request('Lengthy story');
        f.hold('Lengthy');
        final server = await f.start();
        await f.awaitAttempt('Lengthy', server);
        final edited = await f.editRequest(old, 'Short poem');
        f.release();
        await f.awaitIndexed([edited], server);
        await f.awaitIdlePass(server);
        final stored = [
          for (final vector in await f.index.current())
            if (vector.key.$2.id == old.id) vector,
        ];
        expect([for (final vector in stored) vector.key.$2], [edited]);
        expect(
          [
            for (final event in f.events)
              for (final text in event.texts)
                if (text.contains('Lengthy'))
                  float32Bytes(f.vectorOf(passage, text)),
          ],
          isNot(contains(equals(stored.single.bytes))),
        );
      });

      test('of a statement withdrawn meanwhile leaves no vector', () async {
        final source = await f.statement('Lengthy story');
        f.hold('Lengthy');
        final server = await f.start();
        await f.awaitAttempt('Lengthy', server);
        await f.people.store.withdraw(statementId: source.id, actorId: a);
        f.release();
        await f.awaitIdlePass(server);
        expect(
          [...await f.indexed(), ...await f.queued()].map((s) => s.id),
          isNot(contains(source.id)),
        );
      });
    });

    group('an ordinary encoder failure', () {
      const wait = Duration(hours: 1);
      final settings = {
        _Contract.retryDelayVariable: '${wait.inMilliseconds}',
      };
      final slightlyLonger = wait + const Duration(minutes: 6);

      test('is tried three times in all with growing waits, across a restart, '
          'and then quarantined', () async {
        final source = await f.statement('$alwaysFails story');
        final first = await f.start(settings: settings);
        await f.awaitAttempt(alwaysFails, first);
        await f.awaitIdlePass(first);
        expect(f.attempts(alwaysFails), 1);
        await f.stop(first);

        final server = await f.start(settings: settings);
        await f.awaitIdlePass(server);
        expect(f.attempts(alwaysFails), 1, reason: 'before the first wait');
        await f.passTime(slightlyLonger);
        await f.awaitAttempt(alwaysFails, server, number: 2);
        await f.awaitIdlePass(server);

        await f.passTime(slightlyLonger);
        await f.awaitIdlePass(server);
        expect(f.attempts(alwaysFails), 2, reason: 'the second wait is longer');
        expect((await f.metrics(server))[_Contract.quarantinedRevisions], 0);
        await f.passTime(const Duration(days: 1));
        await f.awaitAttempt(alwaysFails, server, number: 3);
        await f.awaitIdlePass(server);

        await f.passTime(const Duration(days: 30));
        await f.awaitIdlePass(server);
        expect(f.attempts(alwaysFails), 3);
        final metrics = await f.metrics(server);
        expect(metrics[_Contract.quarantinedRevisions], 1);
        expect(metrics[_Contract.recentCrashes], 0);
        expect(await f.indexed(), isNot(contains(source)));
        await f.stop(server);

        final last = await f.start(settings: settings);
        await f.awaitIdlePass(last);
        expect(f.attempts(alwaysFails), 3);
      });

      test('that does not repeat costs nothing but the wait', () async {
        final source = await f.statement('$failsOnce story');
        final server = await f.start(settings: settings);
        await f.awaitAttempt(failsOnce, server);
        await f.awaitIdlePass(server);
        await f.passTime(slightlyLonger);
        await f.awaitIndexed([source], server);
        await f.awaitIdlePass(server);
        expect(f.attempts(failsOnce), 2);
        expect((await f.metrics(server))[_Contract.quarantinedRevisions], 0);
      });
    });

    test('a revision that ends the process is on record before its native '
        'call, never gets another, and stops nobody else', () async {
      // The generation is active, so new sources are queued before a server
      // with the encoder claims them.
      final prepared = await f.start();
      await f.awaitIdlePass(prepared);
      await f.stop(prepared);
      final poison = await f.statement('$aborts story');
      final healthy = [
        await f.statement('Repairs bicycles'),
        await f.request('Lend a ladder'),
        await f.post('Bakes sourdough'),
      ];
      final before = await f.rowsAbout(poison);
      f.hold(aborts);
      final crashing = await f.start();
      await f.awaitAttempt(aborts, crashing);
      // The fixture reads through a connection of its own.
      final recorded = (await f.rowsAbout(poison)).difference(before);
      expect(
        recorded,
        isNotEmpty,
        reason: 'the call in progress is not on record',
      );
      // A query that waits at that moment does not make it two crashes.
      await crashing.awaitState('ready');
      crashing.ask('Worker #0', ['waiting']);
      await soon(
        () => f.events.any(
          (e) => e.name == 'accepted' && e.texts.contains('waiting'),
        ),
        'The query was not accepted.\n${crashing.output}',
      );
      f.release();
      await f.expectCrash(crashing);

      final server = await f.start();
      final metrics = await f.metrics(server);
      expect(metrics[_Contract.quarantinedRevisions], 1);
      expect(metrics[_Contract.recentCrashes], 1);
      await f.passTime(const Duration(days: 1));
      await f.awaitIndexed(healthy, server);
      await server.awaitState('ready');
      while (await f.index.backfill(100) > 0) {}
      await f.awaitIdlePass(server);
      await f.stop(server);
      final later = await f.start();
      await f.awaitIdlePass(later);
      expect(f.attempts(aborts), 1);
      expect(await f.indexed(), isNot(contains(poison)));
      expect((await f.metrics(later))[_Contract.quarantinedRevisions], 1);

      final edited = await f.reviseStatement(poison, 'Harmless story');
      await f.awaitIndexed([edited], later);
      expect((await f.metrics(later))[_Contract.quarantinedRevisions], 0);
      expect(f.attempts(aborts), 1);
    });

    /// The process runs without the library, and will after any restart.
    Future<void> expectSafeMode(
      EncoderServer server,
      IndexSource waiting,
      int opens,
    ) async {
      await server.awaitState('degraded');
      for (final worker in probedWorkers) {
        expect(await server.encode(worker, 'any'), isUnavailable);
      }
      final metrics = await f.metrics(server);
      expect(metrics[_Contract.safeMode], isTrue);
      expect(metrics[_Contract.state], 'degraded');
      expect(server.mappedFiles, isNot(contains('crashing_encoder')));
      final work = await f.rowsAbout(waiting);
      await f.stop(server);
      expect(await f.rowsAbout(waiting), containsAll(work));
      expect(await f.indexed(), isNot(contains(waiting)));
      expect(f.opens, opens);
    }

    group('safe mode', () {
      Future<void> expectPermanent(int opens) async {
        final waiting = await f.statement('Waiting story');
        await expectSafeMode(await f.start(), waiting, opens);
        await f.passTime(const Duration(days: 1));
        await expectSafeMode(await f.start(), waiting, opens);
      }

      test('follows two crashes in queries within ten minutes', () async {
        await f.crashByQuery(await f.startReady());
        await f.passTime(const Duration(minutes: 9));
        await f.crashByQuery(await f.startReady());
        await expectPermanent(2);
      });

      test('follows two crashes on different revisions', () async {
        for (final name in ['first', 'second']) {
          await f.statement('$aborts $name');
          await f.expectCrash(await f.launch());
        }
        expect(f.attempts('$aborts first'), 1);
        expect(f.attempts('$aborts second'), 1);
        await expectPermanent(2);
      });

      test('follows two crashes while loading', () async {
        for (var i = 0; i < 2; i++) {
          await f.expectCrash(await f.launch(switches: ['abort-open']));
        }
        await expectPermanent(2);
      });

      test('does not follow one crash, or two that are more than ten minutes '
          'apart', () async {
        await f.crashByQuery(await f.startReady());
        final second = await f.startReady();
        expect((await f.metrics(second))[_Contract.recentCrashes], 1);
        await f.passTime(const Duration(minutes: 11));
        await f.crashByQuery(second);

        final third = await f.startReady();
        final metrics = await f.metrics(third);
        expect(metrics[_Contract.safeMode], isFalse);
        expect(metrics[_Contract.recentCrashes], 1);
        expect(await third.encode('Worker #0', 'any'), contains('vector'));
        await f.awaitIdlePass(third);
        expect(f.opens, 3);
      });
    });

    test(
      'a server whose encoder sessions broke goes on, and its crash is still '
      'seen by the next',
      () async {
        final server = await f.startReady();
        await f.awaitIdlePass(server);
        final broken = await f.db.execute('''
SELECT pg_terminate_backend(pid, 10000) FROM pg_stat_activity
WHERE datname = current_database() AND pid <> pg_backend_pid() AND (
  query LIKE '%search_index%' OR pid IN (
    SELECT pid FROM pg_locks WHERE locktype = 'advisory' AND classid = 425))
''');
        // One that marks native calls, and one that works off the jobs.
        expect(broken, hasLength(2));

        await f.awaitIdlePass(server);
        expect(
          await server.encode('Worker #0', 'any'),
          isVector(f.vectorOf(query, 'any')),
        );
        expect((await f.metrics(server))[_Contract.recentCrashes], 0);

        await f.statement('$aborts story');
        await f.expectCrash(server);
        final next = await f.startReady();
        await f.awaitIdlePass(next);
        final metrics = await f.metrics(next);
        expect(metrics[_Contract.recentCrashes], 1);
        expect(metrics[_Contract.quarantinedRevisions], 1);
        expect(f.attempts(aborts), 1);
      },
    );

    group('the operator', () {
      test('ends safe mode and the crash count with one command', () async {
        await f.crashByQuery(await f.startReady());
        await f.crashByQuery(await f.startReady());
        final waiting = await f.statement('Waiting story');
        await expectSafeMode(await f.start(), waiting, 2);

        await f.operate(_Contract.recovery);
        final recovered = await f.startReady();
        expect(f.opens, 3);
        await f.awaitIndexed([waiting], recovered);
        final metrics = await f.metrics(recovered);
        expect(metrics[_Contract.safeMode], isFalse);
        expect(metrics[_Contract.recentCrashes], 0);

        await f.crashByQuery(recovered);
        await f.crashByQuery(await f.startReady());
        final late = await f.statement('Late story');
        await expectSafeMode(await f.start(), late, 4);
      });

      test('releases a quarantined revision, which is quarantined again when '
          'it crashes again', () async {
        final poison = await f.statement('$aborts story');
        await f.expectCrash(await f.launch());
        final first = await f.startReady();
        await f.awaitIdlePass(first);
        await f.stop(first);
        // Ending safe mode does not release anything.
        await f.operate(_Contract.recovery);
        final second = await f.startReady();
        await f.awaitIdlePass(second);
        expect(f.attempts(aborts), 1);
        await f.stop(second);

        await f.operate(_Contract.release(poison));
        await f.expectCrash(await f.launch());
        expect(f.attempts(aborts), 2);
        final last = await f.startReady();
        await f.awaitIdlePass(last);
        expect((await f.metrics(last))[_Contract.quarantinedRevisions], 1);
        expect(f.attempts(aborts), 2);
      });

      test('finds the command in the deployment guide', () {
        final guide = File(
          '../../docs/production-deploy.md',
        ).readAsStringSync();
        expect(guide, contains(_Contract.recovery.join(' ')));
        expect(guide, contains('--release'));
        expect(guide, contains(_Contract.healthPath));
      });
    });

    group('liveness and keyword search do not change', () {
      for (final (state, prepare) in [
        (
          'while the encoder is loading',
          () => f.start(switches: ['hold-open']),
        ),
        (
          'while a native call does not return',
          () async {
            await f.statement('Lengthy story');
            f.hold('Lengthy');
            // Search asks the encoder too, and waits for it until the deadline.
            final server = await f.start(settings: shortDeadline);
            await f.awaitAttempt('Lengthy', server);
            return server;
          },
        ),
        (
          'while a revision is quarantined',
          () async {
            await f.statement('$aborts story');
            await f.expectCrash(await f.launch());
            final server = await f.start();
            expect(
              (await f.metrics(server))[_Contract.quarantinedRevisions],
              1,
            );
            return server;
          },
        ),
        (
          'in safe mode',
          () async {
            await f.crashByQuery(await f.startReady());
            await f.crashByQuery(await f.startReady());
            final server = await f.start();
            await server.awaitState('degraded');
            return server;
          },
        ),
      ]) {
        test(state, () async {
          final server = await prepare();
          final plain = await f.start(enabled: false);
          final statement = await f.statement('Lighthouse keeper');
          final request = await f.request('Paint the lighthouse');
          final post = await f.post('Lighthouse open day');
          for (final worker in webWorkers) {
            // Expects HTTP 200 and status ok.
            expect(await server.semanticState(worker), isNot('disabled'));
            final found = await f.searchField(server, worker, 'lighthouse');
            expect(found, await f.searchField(plain, worker, 'lighthouse'));
            expect(jsonEncode(found), contains(request.id));
            expect(jsonEncode(found), contains(post.id));
          }
          expect(await f.searchStatements('lighthouse'), [statement.id]);
          // The operator still sees which state this is.
          expect(
            (await f.metrics(server))[_Contract.state],
            await server.semanticState('Worker #0'),
          );
        });
      }
    });

    test('neither a query nor a statement reaches the output or a core file '
        'when the library prints it and aborts', () async {
      final servers = <EncoderServer>[];
      Future<EncoderServer> run(Future<EncoderServer> starting) async {
        final server = await starting;
        servers.add(server);
        return server;
      }

      final asked = await run(f.startReady(coreFiles: true));
      await f.crashByQuery(asked, '${_marker}query');
      await f.statement('$aborts ${_marker}statement');
      await f.expectCrash(await run(f.launch(coreFiles: true)));
      final last = await run(f.start(coreFiles: true));
      await last.awaitState('degraded');
      await f.stop(last);

      expect(
        f.events.where((event) => event.texts.any((t) => t.contains(_marker))),
        isNotEmpty,
      );
      final files = Directory('${f.directory.path}/files');
      for (final server in servers) {
        expect(server.output, isNotEmpty);
        expect(server.output, isNot(contains(_marker)));
        expect(coreFiles(server.process.pid, files), isEmpty);
      }
    });

    test('a crash in a query is stored as a count and a time, with no trace '
        'of the query', () async {
      Future<Map<String, List<String>>> crashWith(String text) async {
        await f.reset();
        final crashing = await f.startReady();
        // The first start is over when its generation is active.
        final source = await f.request('Lend a ladder');
        await soon(
          () async => (await f.index.current()).isNotEmpty,
          'Nothing was indexed.\n${crashing.output}',
        );
        final before = await f.dump();
        await f.crashByQuery(crashing, text);
        final server = await f.startReady();
        expect((await f.metrics(server))[_Contract.recentCrashes], 1);
        final after = await f.dump();
        await f.stop(server);

        final traces = _traces('$aborts $text');
        void expectClean(String place, String content) {
          for (final trace in {...traces, text}) {
            expect(content.contains(trace), isFalse, reason: place);
          }
        }

        for (final MapEntry(key: table, value: rows) in after.entries) {
          expectClean(table, rows.join('\n'));
        }
        for (final file in Directory(
          '${f.directory.path}/files',
        ).listSync(recursive: true).whereType<File>()) {
          expectClean(file.path, latin1.decode(file.readAsBytesSync()));
        }
        // What the crash added, without times and process identifiers.
        final variable = RegExp(
          r'\d{4}-\d\d-\d\d[T ][\d:.]+(\+\d\d(:\d\d)?|Z)?'
          '|[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}'
          '|\\b(${crashing.process.pid}|${server.process.pid})\\b',
        );
        List<String> stable(List<String>? rows) => [
          for (final row in rows ?? <String>[])
            row
                .replaceAll(source.id, '<source>')
                .replaceAll(variable, '<variable>'),
        ]..sort();
        return {
          for (final table in after.keys)
            if ('${before[table]}' != '${after[table]}')
              table: stable(after[table]),
        };
      }

      final one = await crashWith('${_marker}one');
      final other = await crashWith('quite another question');
      expect(one, isNotEmpty);
      expect(one, other);
    });

    test('queries go before the queued indexing work of any size', () async {
      final sources = [
        for (var i = 0; i < 40; i++) await f.request('Errand number $i.'),
      ];
      f.hold();
      final server = await f.start();
      await server.awaitState('ready');
      await soon(
        () => f.events.any((e) => e.name == 'start' && e.kind == passage),
        'No passage was sent to the encoder.\n${server.output}',
      );
      final questions = {
        for (final worker in webWorkers)
          worker: server.ask(worker, ['asked by $worker']),
      };
      final asked = {for (final worker in webWorkers) 'asked by $worker'};
      await soon(
        () => f.events
            .where((e) => e.name == 'accepted' && e.kind == query)
            .expand((e) => e.texts)
            .toSet()
            .containsAll(asked),
        'The queries were not accepted.\n${server.output}',
      );
      f.release();
      for (final MapEntry(key: worker, value: question) in questions.entries) {
        expect(
          (await question.answers).single,
          isVector(f.vectorOf(query, 'asked by $worker')),
        );
      }
      final starts = [
        for (final event in f.events)
          if (event.name == 'start') event,
      ];
      final running = starts.indexWhere((event) => event.kind == passage);
      expect(
        [for (final event in starts.skip(running + 1).take(2)) ...event.texts],
        unorderedEquals(asked),
      );
      await f.awaitIndexed(sources, server);
      expect(await f.queued(), isEmpty);
      // A full queue is no failed attempt.
      expect((await f.metrics(server))[_Contract.quarantinedRevisions], 0);
    });

    test('SIGTERM during an indexing call answers every waiting query and is '
        'no crash', () async {
      final source = await f.statement('Lengthy story');
      f.hold('Lengthy');
      final server = await f.start();
      await f.awaitAttempt('Lengthy', server);
      await server.awaitState('ready');
      final questions = [
        for (final worker in probedWorkers)
          server.ask(worker, ['asked by $worker']),
      ];
      await soon(
        () =>
            f.events
                .where(
                  (e) =>
                      e.name == 'accepted' &&
                      e.texts.any((text) => text.startsWith('asked by')),
                )
                .length ==
            probedWorkers.length,
        'The queries were not accepted.\n${server.output}',
      );
      server.terminate();
      for (final question in questions) {
        expect((await question.answers).single, isUnavailable);
      }
      await server.expectCleanExit();
      expect(f.events.where((event) => event.name == 'closed'), hasLength(1));
      f.release();

      final next = await f.startReady();
      final metrics = await f.metrics(next);
      expect(metrics[_Contract.recentCrashes], 0);
      expect(metrics[_Contract.quarantinedRevisions], 0);
      // The lease may not have been given back.
      await f.passTime(const Duration(days: 1));
      await f.awaitIndexed([source], next);
      await f.awaitIdlePass(next);
      expect(f.attempts('Lengthy'), lessThanOrEqualTo(2));
      expect(
        (await f.indexed()).where((stored) => stored == source),
        hasLength(1),
      );
    });

    group('health metrics', () {
      test('tell the operator the state and the numbers in the database, and '
          'no content', () async {
        final poison = await f.statement('$aborts $_marker');
        await f.expectCrash(await f.launch());
        final waiting = [
          await f.statement('Repairs $_marker'),
          await f.request('Lend $_marker'),
          await f.post('Bakes $_marker'),
        ];
        // Nothing is claimed while the encoder loads.
        final server = await f.start(switches: ['hold-open']);
        for (final worker in webWorkers) {
          final response = await server.get(
            worker,
            _Contract.healthPath,
            bearer: healthToken,
          );
          expect(response.status, 200, reason: response.body);
          final metrics = jsonDecode(response.body) as Map<String, Object?>;
          expect(metrics, containsPair(_Contract.state, 'unavailable'));
          expect(metrics, containsPair(_Contract.safeMode, false));
          expect(metrics, containsPair(_Contract.queuedJobs, waiting.length));
          expect(metrics, containsPair(_Contract.quarantinedRevisions, 1));
          expect(metrics, containsPair(_Contract.recentCrashes, 1));
          for (final source in [poison, ...waiting]) {
            expect(response.body, isNot(contains(source.id)));
            if (source.type == 'statement') {
              expect(response.body, isNot(contains(source.revision)));
            }
          }
          expect(response.body, isNot(contains(_marker)));

          for (final bearer in [null, 'x$healthToken', '']) {
            final refused = await server.get(
              worker,
              _Contract.healthPath,
              bearer: bearer,
            );
            expect(refused.status, 401);
            for (final name in metrics.keys) {
              expect(refused.body, isNot(contains(name)));
            }
          }
          final public = await server.get(worker, '/health');
          expect(
            (jsonDecode(public.body) as Map<String, Object?>)['semantic'],
            {'state': 'unavailable'},
          );
        }
        server.switchOff('hold-open');
        await f.passTime(const Duration(days: 1));
        await f.awaitIndexed(waiting, server);
        await server.awaitState('ready');
        final metrics = await f.metrics(server);
        expect(metrics, containsPair(_Contract.state, 'ready'));
        expect(metrics, containsPair(_Contract.queuedJobs, 0));
      });

      test('exist only where a token is configured', () async {
        final open = await f.start();
        expect((await f.metrics(open))[_Contract.safeMode], isFalse);
        await f.stop(open);
        final server = await f.start(withToken: false);
        for (final bearer in [null, '', healthToken]) {
          final response = await server.get(
            'Worker #0',
            _Contract.healthPath,
            bearer: bearer,
          );
          expect(response.status, 404);
        }
      });
    });
  }, tags: ['pg', 'multi-connection']);
}
