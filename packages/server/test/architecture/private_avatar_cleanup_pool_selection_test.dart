@Tags(['pg'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

const _cleanupSuite = 'test/data/database/private_avatar_cleanup_pg_test.dart';
const _rowLockCase =
    'collects available work while another queue row is locked';
const _poolOverride = 'TENTURA_TEST_PG_POOL_SIZE';
const _storageGroup = 'Private avatar storage';
const _repositoryGroup = 'Private object cleanup repository';
const _workerGroup = 'Object cleanup worker';

void main() {
  test(
    'cleanup cases pass with one connection and the row-lock case runs separately',
    () async {
      final files = {
        _cleanupSuite,
        for (final file in Directory(
          'test',
        ).listSync(recursive: true).whereType<File>())
          if (file.path.endsWith('_pg_test.dart') &&
              file.readAsStringSync().contains(_rowLockCase))
            file.path,
      };
      final single = await _runCases(files, singleConnection: true);
      expect(single, everyElement(isNot(endsWith(_rowLockCase))));
      final passedByGroup = <String, int>{};
      for (final name in single) {
        final group = _cleanupGroup(name);
        passedByGroup.update(group, (count) => count + 1, ifAbsent: () => 1);
      }
      expect(passedByGroup, {
        _storageGroup: 13,
        _repositoryGroup: 4,
        _workerGroup: 7,
      }, reason: 'All 24 single-connection cases must run and pass.');

      final multi = await _runCases(files, singleConnection: false);
      expect(multi, hasLength(1));
      expect(multi.single, endsWith(_rowLockCase));
    },
    timeout: const Timeout(Duration(minutes: 4)),
  );
}

String _cleanupGroup(String name) {
  // Dart reports the parent group's name before each nested group's name.
  final child = name.replaceFirst(RegExp('^$_storageGroup '), '');
  if (child.startsWith('$_repositoryGroup ')) return _repositoryGroup;
  if (child.startsWith('$_workerGroup ')) return _workerGroup;
  return child != name ? _storageGroup : name;
}

Future<List<String>> _runCases(
  Set<String> files, {
  required bool singleConnection,
}) async {
  final run = await Process.run(
    'timeout',
    [
      '--kill-after=5s',
      '100s',
      'env',
      '-u',
      _poolOverride,
      if (singleConnection) '$_poolOverride=1',
      Platform.resolvedExecutable,
      'test',
      '--reporter=json',
      '-j',
      '1',
      if (singleConnection) ...[
        '--tags',
        'pg',
        '--exclude-tags',
        'mr,multi-connection',
      ] else ...[
        '--tags',
        'multi-connection',
      ],
      ...files,
    ],
  );

  final names = <Object?, String>{};
  final passed = <String>[];
  for (final line in const LineSplitter().convert(run.stdout as String)) {
    if (!line.startsWith('{')) continue;
    final event = jsonDecode(line) as Map<String, dynamic>;
    if (event['type'] == 'testStart') {
      final test = event['test'] as Map<String, dynamic>;
      names[test['id']] = test['name'] as String;
    }
    if (event['type'] == 'testDone' &&
        event['result'] == 'success' &&
        event['hidden'] == false &&
        event['skipped'] == false) {
      passed.add(names[event['testID']]!);
    }
  }
  // The test runner exits 79 when tag filters leave no cases. Let the caller
  // report which coverage it expected from that selection.
  expect(
    run.exitCode,
    anyOf(0, 79),
    reason: '${run.stdout}\n${run.stderr}',
  );
  return passed;
}
