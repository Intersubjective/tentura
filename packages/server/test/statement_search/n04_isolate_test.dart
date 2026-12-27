@Tags(['repo-files'])
@Timeout(Duration(minutes: 5))
library;

import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:test/test.dart';

import 'package:tentura_server/data/service/query_encoder_adapters.dart';
import 'package:tentura_server/domain/port/query_encoder_port.dart';

import '../support/disposable_pg_target.dart';
import 'encoder_server_fixture.dart';
import 'statement_contract_fixture.dart';

const _enabled = {'SEMANTIC_SEARCH_ENABLED': 'true'};

/// Must never reach the output of the server.
const _marker = 'zq-private-query-81c4';

Future<List<double>> _deterministic(String text) async =>
    (await const DeterministicQueryEncoder().encode(text) as QueryEncoded)
        .vector;

/// Env reads `Platform.environment`, which only a new process can change.
Future<Json> _readSettings(Map<String, String> variables) async {
  final directory = await Directory.systemTemp.createTemp('semantic_env_');
  addTearDown(() => directory.delete(recursive: true));
  final script = File('${directory.path}/read_settings.dart')
    ..writeAsStringSync('''
import 'dart:convert';
import 'package:tentura_server/env.dart';

void main() {
  final env = Env();
  print(jsonEncode({
    'enabled': env.semanticSearchEnabled,
    'timeoutMs': env.semanticSearchTimeout.inMilliseconds,
  }));
}
''');
  final packages = await Isolate.packageConfig;
  final result = await Process.run(
    Platform.resolvedExecutable,
    ['--packages=${packages!.toFilePath()}', script.path],
    includeParentEnvironment: false,
    environment: {
      ...Map.of(Platform.environment)..removeWhere(
        (name, _) => name.startsWith('SEMANTIC_SEARCH_') || name == 'PRINT_ENV',
      ),
      'SERVER_NAME': 'http://127.0.0.1',
      ...variables,
    },
  );
  expect(result.exitCode, 0, reason: '${result.stderr}');
  return jsonDecode('${result.stdout}'.trim()) as Json;
}

Future<String> _compile(String source, Directory into) async {
  final kernel = '${into.path}/${source.replaceAll('.dart', '.dill')}';
  final compilation = await Process.run(Platform.resolvedExecutable, [
    'compile',
    'kernel',
    'test/statement_search/$source',
    '-o',
    kernel,
  ]);
  expect(compilation.exitCode, 0, reason: '${compilation.stderr}');
  return kernel;
}

/// Builds one Cargo target and returns the shared library it reports.
String _nativeLibrary(List<String> target, String name) {
  final build = Process.runSync(
    'cargo',
    [
      'build',
      '--offline',
      '--locked',
      '--manifest-path',
      'native/statement_encoder/Cargo.toml',
      ...target,
      '--message-format=json-render-diagnostics',
    ],
    workingDirectory: repo.path,
  );
  expect(build.exitCode, 0, reason: '${build.stderr}');
  return const LineSplitter()
      .convert('${build.stdout}')
      .map((line) => jsonDecode(line) as Json)
      .where(
        (row) =>
            row['reason'] == 'compiler-artifact' &&
            (row['target']! as Json)['name'] == name,
      )
      .expand((row) => (row['filenames']! as List<Object?>).cast<String>())
      .singleWhere((path) => path.endsWith('.so'));
}

/// Why the native library cannot be built here. CI must have what it selects.
String? _nativeBuildSkipReason() {
  if (Platform.environment['CI'] == 'true') return null;
  final cargo = Process.runSync('sh', ['-c', 'command -v cargo']);
  return cargo.exitCode == 0
      ? null
      : 'cargo is unavailable: the native encoder library is not verified here';
}

Future<void> _expectUnavailableEverywhere(EncoderServer server) async {
  for (final worker in probedWorkers) {
    expect(
      await server.encode(worker, 'any'),
      isUnavailable,
      reason: '$worker\n${server.output}',
    );
  }
}

/// The server serves without an encoder, and asking again changes nothing.
Future<void> _expectStaysDegraded(EncoderServer server) async {
  await server.awaitState('degraded');
  await _expectUnavailableEverywhere(server);
  await _expectUnavailableEverywhere(server);
  await server.awaitState('degraded');
}

void _expectNoContent(String output, List<List<double>> vectors) {
  // The output was captured at all.
  expect(output, contains('Worker #0'));
  expect(output, isNot(contains(_marker)));
  for (final vector in vectors) {
    // Three neighbours: a single short number may occur by chance.
    expect(output, isNot(contains(vector.take(3).join(', '))));
    expect(output, isNot(contains(vector.take(3).join(','))));
  }
}

Future<void> main() async {
  group('Semantic search settings', () {
    test('search by meaning is on only when the variable is true', () async {
      expect((await _readSettings({}))['enabled'], isFalse);
      expect(
        (await _readSettings({'SEMANTIC_SEARCH_ENABLED': 'false'}))['enabled'],
        isFalse,
      );
      expect((await _readSettings(_enabled))['enabled'], isTrue);
    });

    test('a query may take 500 ms unless configured otherwise', () async {
      expect((await _readSettings({}))['timeoutMs'], 500);
      expect(
        (await _readSettings({
          'SEMANTIC_SEARCH_TIMEOUT_MS': '1250',
        }))['timeoutMs'],
        1250,
      );
    });
  });

  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_ENCODER_ISOLATE_PG_TEST_DB',
    defaultNamePrefix: 'tentura_test_encoder_isolate',
  );
  final skipReason = await pgSkipReason(target);

  group(
    'Running server',
    () {
      late Directory build;
      late String server;

      setUpAll(() async {
        build = await Directory.systemTemp.createTemp('encoder_build_');
        addTearDown(() => build.delete(recursive: true));
        server = await _compile('encoder_server_probe.dart', build);
        final session = await setUpDisposablePgWriter(
          target: target,
          createPgmer2Extension: true,
        );
        addTearDown(() => tearDownDisposablePgWriter(session: session));
        await prepareServerDatabase(session.writer);
      });

      Future<EncoderServer> start({
        required Map<String, String> settings,
        String? library,
        List<String> switches = const [],
      }) => EncoderServer.start(
        [Platform.resolvedExecutable, server],
        target,
        settings: settings,
        library: library,
        switches: switches,
      );

      test(
        'with search by meaning off, two web workers and the task worker serve '
        'and stop without an encoder isolate or library',
        () async {
          final running = await start(
            settings: {
              ...noDeadline,
              'SEMANTIC_SEARCH_ENABLED': 'false',
              'TENTURA_ENCODER_DIR': '${build.path}/absent-bundle',
            },
            library: '${build.path}/libabsent.so',
          );
          for (final worker in webWorkers) {
            expect(await running.semanticState(worker), 'disabled');
          }
          await _expectUnavailableEverywhere(running);
          expect(await running.encoderIsolates(), isEmpty);
          expect(
            running.mappedFiles,
            isNot(matches('statement_encoder|onnxruntime')),
          );
          running.terminate();
          await running.expectCleanExit();
        },
      );

      for (final (name, library) in [
        ('a missing library file', 'libabsent.so'),
        ('no configured library', null),
      ]) {
        test('$name leaves the server serving without an encoder', () async {
          final running = await start(
            settings: {
              ..._enabled,
              ...noDeadline,
              'TENTURA_ENCODER_DIR': build.path,
            },
            library: library == null ? null : '${build.path}/$library',
          );
          await _expectStaysDegraded(running);
          final refused = await running.encode('Worker #0', _marker);
          expect(refused, isUnavailable);
          running.terminate();
          await running.expectCleanExit();
          _expectNoContent(running.output, []);
        });
      }

      group('with a Dart encoder in the shared isolate', () {
        late String fakeServer;

        setUpAll(() async {
          fakeServer = await _compile('encoder_server_fake_probe.dart', build);
        });

        Future<EncoderServer> start({
          Map<String, String> settings = noDeadline,
          List<String> switches = const [],
        }) => EncoderServer.start(
          [Platform.resolvedExecutable, fakeServer],
          target,
          settings: {..._enabled, ...settings},
          switches: switches,
        );

        test(
          'web workers answer while the encoder is loading and report when it '
          'is ready',
          () async {
            final running = await start(
              settings: shortDeadline,
              switches: ['hold-open'],
            );
            await running.awaitEvent('open');
            for (final worker in webWorkers) {
              expect(await running.semanticState(worker), 'unavailable');
            }
            await _expectUnavailableEverywhere(running);

            running.switchOff('hold-open');
            await running.awaitState('ready');
            for (final worker in probedWorkers) {
              final question = 'loaded for $worker';
              await eventually(
                () async {
                  final answer = await running.encode(worker, question);
                  return answer.containsKey('vector') ? true : null;
                },
                () => '$worker never got a vector.\n${running.output}',
              );
            }
            expect(running.count('open'), 1);
            expect(await running.encoderIsolates(), hasLength(1));
          },
        );

        test(
          'simultaneous queries of all workers each get their own vector',
          () async {
            final running = await start();
            await running.awaitState('ready');
            final questions = {
              for (final worker in probedWorkers)
                worker: [for (var i = 0; i < 12; i++) '$worker asks $i'],
            };
            final asked = {
              for (final MapEntry(:key, :value) in questions.entries)
                key: running.ask(key, value),
            };
            for (final worker in probedWorkers) {
              final answers = await asked[worker]!.answers;
              for (final (index, text) in questions[worker]!.indexed) {
                expect(
                  answers[index],
                  isVector(await _deterministic(text)),
                  reason: text,
                );
              }
            }
            expect(running.count('open'), 1);
            expect(await running.encoderIsolates(), hasLength(1));
          },
        );

        test(
          'a query past its deadline is unavailable and its late result goes '
          'to nobody',
          () async {
            final running = await start(settings: shortDeadline);
            await running.awaitState('ready');
            running.switchOn('hold-encode');
            for (final worker in probedWorkers) {
              expect(await running.encode(worker, 'late'), isUnavailable);
            }
            await running.awaitState('ready');
            running.switchOff('hold-encode');
            for (final worker in probedWorkers) {
              final text = 'next from $worker';
              expect(
                await running.encode(worker, text),
                isVector(await _deterministic(text)),
              );
            }
          },
        );

        test('a web worker serves other requests during a query', () async {
          final running = await start();
          await running.awaitState('ready');
          const route = '/firebase-messaging-sw.js';
          final usual = await running.get('Worker #0', route);
          expect(usual.status, 200);
          running.switchOn('hold-encode');
          final question = running.ask('Worker #0', ['slow']);
          await running.awaitEvent('received');
          expect(await running.semanticState('Worker #0'), 'ready');
          expect(await running.get('Worker #0', route), usual);
          expect(question.isPending, isTrue);
          running.switchOff('hold-encode');
          expect(
            (await question.answers).single,
            isVector(await _deterministic('slow')),
          );
        });

        test('an encoder that fails to load is not loaded again', () async {
          final running = await start(switches: ['fail-open']);
          await _expectStaysDegraded(running);
          expect(running.count('open'), 1);
        });

        test(
          'the end of the encoder isolate answers waiting and later queries',
          () async {
            final running = await start();
            await running.awaitState('ready');
            running.switchOn('hold-encode');
            final waiting = {
              for (final worker in probedWorkers)
                worker: running.ask(worker, ['waiting']),
            };
            await eventually(
              () => running.count('received') == probedWorkers.length
                  ? true
                  : null,
              () => 'Not every query arrived: ${running.events}',
            );
            final [encoder] = await running.encoderIsolates();
            await running.killIsolate(encoder);
            for (final MapEntry(key: worker, value: question)
                in waiting.entries) {
              expect(
                (await question.answers).single,
                isUnavailable,
                reason: worker,
              );
            }
            running.switchOff('hold-encode');
            await _expectStaysDegraded(running);
            expect(running.count('open'), 1);
          },
        );

        test('SIGTERM answers a running query and ends cleanly', () async {
          final running = await start();
          await running.awaitState('ready');
          running.switchOn('hold-encode');
          final question = running.ask('Worker #0', ['interrupted']);
          await running.awaitEvent('received');
          running.terminate();
          expect((await question.answers).single, isUnavailable);
          // The query is still held: shutdown does not wait for the encoder.
          // A Dart encoder has nothing to close. That the encoder isolate
          // shuts its session down is seen in the native variant.
          await running.expectCleanExit();
        });

        test('SIGTERM while the encoder is loading ends cleanly', () async {
          final running = await start(switches: ['hold-open']);
          await running.awaitEvent('open');
          expect(await running.semanticState('Worker #0'), 'unavailable');
          running
            ..terminate()
            ..switchOff('hold-open');
          await running.expectCleanExit();
        });

        test(
          'neither queries nor vectors are printed on success, timeout or error',
          () async {
            final running = await start(settings: shortDeadline);
            await running.awaitState('ready');
            const texts = ['$_marker found', '$_marker late'];
            expect(
              await running.encode('Worker #0', texts[0]),
              isVector(await _deterministic(texts[0])),
            );
            running.switchOn('hold-encode');
            expect(await running.encode('Worker #1', texts[1]), isUnavailable);
            running.switchOff('hold-encode');
            // The encoder throws an error that quotes the query. It does so in
            // its own isolate: the worker only learns that there is no vector.
            expect(
              await running.encode('Task worker', 'refuse $_marker'),
              isUnavailable,
            );
            await running.awaitState('ready');
            running.terminate();
            await running.expectCleanExit();
            _expectNoContent(running.output, [
              for (final text in texts) await _deterministic(text),
            ]);
          },
        );
      });

      group(
        'with the native encoder library',
        () {
          late String testRuntime;
          late String shipped;

          setUpAll(() {
            final parts = [
              for (final name in ['runtime', 'shipped'])
                Directory('${build.path}/$name')..createSync(),
            ];
            testRuntime = buildEncoderStub(
              _nativeLibrary([
                '--example',
                'ffi_test_runtime',
              ], 'ffi_test_runtime'),
              parts[0],
            );
            shipped = buildEncoderStub(
              _nativeLibrary(['--lib'], 'statement_encoder'),
              parts[1],
            );
          });

          // The test runtime needs a bundle setting, but does not read it.
          Future<EncoderServer> startRuntime({
            Map<String, String> settings = noDeadline,
            List<String> switches = const [],
          }) => start(
            settings: {
              ..._enabled,
              'TENTURA_ENCODER_DIR': build.path,
              ...settings,
            },
            library: testRuntime,
            switches: switches,
          );

          test(
            'an installed library is not opened when search is off',
            () async {
              final running = await start(
                settings: {
                  ...noDeadline,
                  'SEMANTIC_SEARCH_ENABLED': 'false',
                  'TENTURA_ENCODER_DIR': build.path,
                },
                library: testRuntime,
              );
              expect(await running.semanticState('Worker #0'), 'disabled');
              await _expectUnavailableEverywhere(running);
              expect(running.events, isEmpty);
              expect(running.mappedFiles, isNot(contains('libencoder_stub')));
            },
          );

          test(
            'all workers get their own vectors from one native session',
            () async {
              final running = await startRuntime();
              await running.awaitState('ready');
              // As many at once as a small native queue has to take.
              final questions = {
                for (final worker in probedWorkers)
                  worker: ['$worker asks A', '$worker asks Б'],
              };
              final asked = {
                for (final MapEntry(:key, :value) in questions.entries)
                  key: running.ask(key, value),
              };
              for (final worker in probedWorkers) {
                final answers = await asked[worker]!.answers;
                for (final (index, text) in questions[worker]!.indexed) {
                  expect(
                    answers[index],
                    isVector(await running.fixtureVector(text)),
                    reason: text,
                  );
                }
              }
              expect(await running.native('fixture_sessions'), 1);
              expect(await running.encoderIsolates(), hasLength(1));
              expect(running.count('open'), 1);
            },
          );

          test('a library with another ABI version is never opened', () async {
            final running = await startRuntime(
              settings: {...noDeadline, 'STUB_ABI_VERSION': '999'},
            );
            await _expectStaysDegraded(running);
            expect(running.events, isEmpty);
            expect(await running.native('fixture_sessions'), 0);
          });

          test(
            'a query past its deadline leaves no native result behind',
            () async {
              final running = await startRuntime(settings: shortDeadline);
              await running.awaitState('ready');
              await running.native('fixture_hold');
              // More than the runtime can take: some wait, others are refused.
              final late = running.ask('Worker #0', [
                for (var i = 0; i < 100; i++) 'late $i',
              ]);
              expect(await late.answers, everyElement(isUnavailable));
              await running.awaitState('ready');
              await running.native('fixture_release');
              for (final worker in probedWorkers) {
                final text = 'next from $worker';
                expect(
                  await running.encode(worker, text),
                  isVector(await running.fixtureVector(text)),
                );
              }
              await eventually(
                () async =>
                    await running.native('statement_encoder_live_results') == 0
                    ? true
                    : null,
                () => 'A native result was never released.',
              );
              expect(await running.native('fixture_sessions'), 1);
            },
          );

          test('native work does not block the asking web worker', () async {
            final running = await startRuntime();
            await running.awaitState('ready');
            const route = '/firebase-messaging-sw.js';
            final usual = await running.get('Worker #0', route);
            await running.native('fixture_hold');
            final question = running.ask('Worker #0', ['slow']);
            await eventually(
              () async =>
                  await running.native('fixture_received') == 1 ? true : null,
              () => 'The query never arrived.\n${running.output}',
            );
            expect(await running.semanticState('Worker #0'), 'ready');
            expect(await running.get('Worker #0', route), usual);
            expect(question.isPending, isTrue);
            await running.native('fixture_release');
            expect(
              (await question.answers).single,
              isVector(await running.fixtureVector('slow')),
            );
          });

          for (final (name, bundle, opened) in [
            ('a missing bundle', 'absent-bundle', lessThanOrEqualTo(1)),
            ('a damaged bundle', 'damaged-bundle', 1),
            ('no configured bundle', null, lessThanOrEqualTo(1)),
          ]) {
            test(
              '$name is tried at most once and leaves the server serving',
              () async {
                final damaged = Directory('${build.path}/damaged-bundle/onnx')
                  ..createSync(recursive: true);
                for (final file in [
                  '../bundle.json',
                  '../tokenizer.json',
                  'model_quantized_acc4.onnx',
                  'model_quantized.onnx_data',
                ]) {
                  File('${damaged.path}/$file').writeAsStringSync('damaged');
                }
                final running = await start(
                  settings: {
                    ..._enabled,
                    ...noDeadline,
                    if (bundle != null)
                      'TENTURA_ENCODER_DIR': '${build.path}/$bundle',
                  },
                  library: shipped,
                );
                await _expectStaysDegraded(running);
                // Only the library can tell that a bundle is damaged. The other
                // faults may be found before it is asked.
                expect(running.count('open'), opened);
                running.terminate();
                await running.expectCleanExit();
              },
            );
          }

          test(
            'a library that appears after a failed start is ignored',
            () async {
              final late = '${build.path}/libinstalled_later.so';
              final running = await start(
                settings: {
                  ..._enabled,
                  ...noDeadline,
                  'TENTURA_ENCODER_DIR': build.path,
                },
                library: late,
              );
              await running.awaitState('degraded');
              File(testRuntime).copySync(late);
              await _expectStaysDegraded(running);
              expect(running.events, isEmpty);
            },
          );

          test(
            'SIGTERM answers a running query and closes the native session',
            () async {
              final running = await startRuntime();
              await running.awaitState('ready');
              await running.native('fixture_hold');
              final question = running.ask('Worker #1', ['interrupted']);
              await eventually(
                () async =>
                    await running.native('fixture_received') == 1 ? true : null,
                () => 'The query never arrived.\n${running.output}',
              );
              running.terminate();
              expect((await question.answers).single, isUnavailable);
              await running.expectCleanExit();
              // Written after the native call that joins the session's thread.
              expect(running.events, ['open', 'closed']);
            },
          );

          test('SIGTERM while the library is loading ends cleanly', () async {
            final running = await startRuntime(switches: ['hold-open']);
            await running.awaitEvent('open');
            expect(await running.semanticState('Worker #0'), 'unavailable');
            running
              ..terminate()
              ..switchOff('hold-open');
            await running.expectCleanExit();
          });

          test('the native path prints neither queries nor vectors', () async {
            final running = await startRuntime(settings: shortDeadline);
            await running.awaitState('ready');
            final vector = await running.fixtureVector(_marker);
            expect(
              await running.encode('Worker #0', _marker),
              isVector(vector),
            );
            await running.native('fixture_hold');
            expect(await running.encode('Worker #1', _marker), isUnavailable);
            await running.native('fixture_release');
            running.terminate();
            await running.expectCleanExit();
            _expectNoContent(running.output, [vector]);
          });
        },
        tags: ['toolchain'],
        skip: _nativeBuildSkipReason(),
      );

      test(
        'without a mounted model the AOT probe checks the disabled server and '
        'reports the rest as unavailable',
        () async {
          final result = await Process.run(
            'timeout',
            [
              '--kill-after=10s',
              '10m',
              'bash',
              'scripts/statement_search/isolate.sh',
            ],
            workingDirectory: repo.path,
            includeParentEnvironment: false,
            environment: Map.of(Platform.environment)
              ..remove('TENTURA_ENCODER_DIR'),
          );
          final output = '${result.stdout}\n${result.stderr}';
          expect(result.exitCode, 3, reason: output);
          expect(output, contains('Disabled AOT server'));
          expect(output, contains('All tests passed!'));
          expect(output, isNot(contains('Enabled AOT server')));
          expect(
            const LineSplitter().convert(output),
            contains(
              'unavailable: set TENTURA_ENCODER_DIR to the mounted model directory',
            ),
          );
        },
        tags: ['toolchain'],
        timeout: const Timeout(Duration(minutes: 12)),
      );
    },
    tags: ['pg', 'multi-connection'],
    skip: skipReason,
  );
}
