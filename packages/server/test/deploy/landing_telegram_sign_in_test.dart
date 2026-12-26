@Tags(['repo-files'])
library;

import 'dart:io';

import 'package:test/test.dart';

/// Runs every `*.mjs` file in [directory] with `node --test`. Returns null only
/// when node exits 0 and at least one test really ran; otherwise says why not.
Future<String?> _nodeTestFailure(
  Directory directory, {
  String node = 'node',
}) async {
  final files = [
    for (final file in directory.listSync().whereType<File>())
      if (file.path.endsWith('.mjs')) file.absolute.path,
  ]..sort();
  // With no file arguments node would go looking for tests on its own.
  if (files.isEmpty) return 'no test ran: no .mjs files in ${directory.path}';

  final ProcessResult result;
  try {
    result = await Process.run(node, [
      '--test',
      '--test-reporter=tap',
      '--test-timeout=60000',
      ...files,
    ]).timeout(const Duration(minutes: 3));
  } on ProcessException catch (e) {
    return 'node is not available: ${e.message}';
  }
  final output = '${result.stdout}\n${result.stderr}';
  if (result.exitCode != 0) {
    return 'node --test exited ${result.exitCode}:\n$output';
  }
  // Node reports a file that declares no test as one passing "test" named
  // after the file, so the `# tests` total alone would accept it.
  final ran = RegExp(r'^\s*ok \d+ - (.*)$', multiLine: true)
      .allMatches(output)
      .map((m) => m[1]!.trim())
      .where((name) => !name.contains('# SKIP') && !name.contains('# TODO'))
      .where((name) => !name.endsWith('.mjs'));
  return ran.isEmpty ? 'no test ran:\n$output' : null;
}

Directory _tempTests(Map<String, String> files) {
  final directory = Directory.systemTemp.createTempSync('landing_tests_');
  addTearDown(() => directory.deleteSync(recursive: true));
  for (final entry in files.entries) {
    File('${directory.path}/${entry.key}').writeAsStringSync(entry.value);
  }
  return directory;
}

const _passing = "import test from 'node:test';\ntest('holds', () => {});\n";
const _failing =
    "import test from 'node:test';\n"
    "test('breaks', () => { throw new Error('boom'); });\n";

void main() {
  test(
    'every landing test passes under node',
    () async {
      expect(await _nodeTestFailure(Directory('../landing/test')), isNull);
    },
    timeout: const Timeout(Duration(minutes: 4)),
  );

  test('a missing node executable is a failure', () async {
    final failure = await _nodeTestFailure(
      _tempTests({'a_test.mjs': _passing}),
      node: 'node-that-is-not-installed',
    );
    expect(failure, contains('node is not available'));
  });

  test('a run in which no test ran is a failure', () async {
    for (final files in [
      <String, String>{},
      {'helper.mjs': 'export const x = 1;\n'},
      {
        'skipped_test.mjs':
            "import test from 'node:test';\n"
            "test('later', { skip: true }, () => {});\n",
      },
    ]) {
      expect(
        await _nodeTestFailure(_tempTests(files)),
        startsWith('no test ran'),
        reason: '${files.keys}',
      );
    }
  });

  test('one failing test file is a failure', () async {
    final failure = await _nodeTestFailure(
      _tempTests({'a_test.mjs': _passing, 'b_test.mjs': _failing}),
    );
    expect(failure, contains('boom'));
  });
}
