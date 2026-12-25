@Tags(['toolchain', 'repo-files'])
@Timeout(Duration(minutes: 20))
library;

import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

import 'statement_contract_fixture.dart';

const _manifest = 'native/statement_encoder/Cargo.toml';
const _locked = ['--locked', '--manifest-path', _manifest];
const _mount = 'TENTURA_ENCODER_DIR';
final _bundle = Directory(
  repo.uri
      .resolve(Platform.environment[_mount] ?? 'packages/server/models/encoder')
      .toFilePath(),
);

const _abiMismatch = 2;
const _loadError = 7;

ProcessResult _run(
  List<String> command, {
  String limit = '15m',
  String? directory,
  Map<String, String> env = const {},
}) => Process.runSync(
  'timeout',
  ['--kill-after=10s', limit, ...command],
  workingDirectory: directory ?? repo.path,
  includeParentEnvironment: false,
  environment: {
    ...Map.of(Platform.environment)
      ..remove(_mount)
      ..remove('TEST_ENCODER_INPUT_DIR')
      ..remove('TEST_ENCODER_EVIDENCE_DIR')
      ..remove('STATEMENT_ENCODER_TEST_CHILD'),
    'CARGO_NET_OFFLINE': 'true',
    'LC_ALL': 'C',
    ...env,
  },
);

String _output(ProcessResult result) {
  final report = '${result.stdout}\n${result.stderr}';
  expect(result.exitCode, 0, reason: report);
  return report;
}

void _passed(ProcessResult result, String name) => expect(
  '${result.stdout}\n${result.stderr}',
  contains('test $name ... ok'),
  reason: 'No passing result for $name',
);

/// Builds one Cargo target and returns the shared library it reports.
String _library(List<String> target, String name) {
  final build = _run([
    'cargo',
    'build',
    ..._locked,
    ...target,
    '--message-format=json-render-diagnostics',
  ]);
  _output(build);
  return const LineSplitter()
      .convert(build.stdout.toString())
      .map((line) => jsonDecode(line) as Json)
      .where(
        (row) =>
            row['reason'] == 'compiler-artifact' &&
            (row['target']! as Json)['name'] == name,
      )
      .expand((row) => (row['filenames']! as List<Object?>).cast<String>())
      .singleWhere((path) => path.endsWith('.so'));
}

final String _shippedLibrary = _library(['--lib'], 'statement_encoder');
final String _testLibrary = _library([
  '--example',
  'ffi_test_runtime',
], 'ffi_test_runtime');

Json _probe(String scenario, String library) {
  final parent = File(library).parent;
  final result = _run(
    [
      Platform.resolvedExecutable,
      '--disable-dart-dev',
      'test/statement_search/ffi_queue_probe.dart',
      scenario,
      library,
    ],
    limit: '3m',
    directory: '${repo.path}/packages/server',
    env: {
      // The build script stages the ONNX runtime in the profile directory.
      'LD_LIBRARY_PATH': '${parent.path}:${parent.parent.path}',
      'ORT_DISABLE_TELEMETRY': '1',
    },
  );
  _output(result);
  return jsonDecode(result.stdout.toString().trim()) as Json;
}

const _refusals =
    'invalid_requests_are_refused_without_queueing_or_printing_their_text';
const _nativeTests = [
  'open_accepts_only_the_exported_abi_version_and_starts_nothing_on_a_mismatch',
  'a_full_queue_refuses_requests_until_the_runtime_drains_it',
  'indexing_leaves_the_interactive_reserve_free_and_runs_after_interactive_work',
  'enqueue_and_collect_return_while_the_runtime_is_busy',
  'concurrent_clients_collect_exactly_their_own_vectors_from_one_worker',
  'cancelled_requests_never_yield_a_vector_and_free_their_place',
  'inputs_are_copied_and_results_stay_intact_until_released',
  _refusals,
  'missing_and_damaged_bundles_fail_to_open_and_leave_no_worker',
  'a_panic_during_a_request_fails_only_that_request',
  'a_panic_during_startup_returns_an_error_and_no_handle',
  'shutdown_finishes_the_running_request_drops_the_queue_and_joins_the_worker',
  'repeated_startup_and_shutdown_leaves_no_worker_or_result_behind',
];

ProcessResult _cargoTest(
  List<String> options,
  List<String> arguments, {
  Map<String, String> env = const {},
}) => _run([
  'cargo',
  'test',
  ..._locked,
  ...options,
  '--',
  ...arguments,
], env: env);

final _queue = _cargoTest(['--test', 'ffi_queue'], []);

void main() {
  group('Native queue without a model', () {
    for (final name in _nativeTests) {
      test(name.replaceAll('_', ' '), () => _passed(_queue, name));
    }

    test('the native queue suite succeeds as a whole', () => _output(_queue));

    test('refused requests leave no text in the process output', () {
      // Run the body directly rather than in the captured child process.
      final result = _cargoTest(
        ['--test', 'ffi_queue'],
        ['--exact', _refusals, '--test-threads=1', '--nocapture'],
        env: {'STATEMENT_ENCODER_TEST_CHILD': '1'},
      );
      final output = _output(result);
      expect(output, contains('1 passed'));
      expect(output, isNot(contains('do-not-print-7f3a')));
    });
  });

  group('Encoder library loaded from Dart', () {
    test(
      'the shipped library checks the version and bundle and has no test runtime',
      () {
        final report = _probe('shipped', _shippedLibrary);
        expect(report['version'], greaterThan(0));
        expect(report['lower'], [_abiMismatch, 0]);
        expect(report['higher'], [_abiMismatch, 0]);
        expect(report['missingBundle'], [_loadError, 0]);
        expect(report['fixtures'], isEmpty);
      },
    );

    test('only the reported ABI version opens a usable handle', () {
      final report = _probe('versions', _testLibrary);
      expect(report['lower'], [_abiMismatch, 0]);
      expect(report['higher'], [_abiMismatch, 0]);
      expect(report['sessionsAfterMismatch'], 0);
      expect(report['status'], 0);
      expect(report['hasHandle'], isTrue);
      expect(report['vector'], report['expected']);
      expect(report['shutdown'], 0);
    });

    test(
      'Dart may reuse its input at once and keeps a result until it releases it',
      () {
        final report = _probe('memory', _testLibrary);
        expect(report['first'], hasLength(8));
        expect(report['first'], report['expected']);
        expect(report['afterLaterRequests'], report['expected']);
        expect(report['liveWhileHeld'], 1);
        expect(report['liveAfterRelease'], 0);
        expect(report['shutdown'], 0);
      },
    );

    test(
      'work finished for a killed isolate leaves the handle usable by another',
      () {
        final report = _probe('killed-isolate', _testLibrary);
        expect(report['collectedByKilledIsolate'], isEmpty);
        expect(report['vector'], hasLength(8));
        expect(report['vector'], report['expected']);
        expect(report['shutdown'], 0);
        expect(report['sessions'], 1);
        expect(report['live'], 0);
      },
    );
  });

  test(
    'reference queries and passages match through the C ABI with one session',
    () {
      const name =
          'reference_vectors_cross_the_c_abi_with_one_session_and_tokenizer';
      final result = _cargoTest(
        ['--release', '--test', 'ffi_real_model'],
        ['--ignored', '--exact', name, '--test-threads=1'],
        env: {_mount: _bundle.path},
      );
      _output(result);
      _passed(result, name);
    },
    skip: _bundle.existsSync()
        ? false
        : 'unavailable: set $_mount to the mounted model directory',
  );
}
