@Tags(['repo-files'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

/// The web bootstrap version suite builds with a private copy of the installed
/// Flutter SDK. During a full client run other Flutter processes use that same
/// SDK, and each start creates `bin/cache/engine.stamp.tmp.<pid>` and renames it
/// away again (bin/internal/update_engine_version.sh). The suite must not fail
/// because such a file disappears while it is copying the cache.
///
/// This reproduces those neighbours on a private mirror of the SDK and runs the
/// real suite against it, so the installed SDK is never written to.
void main() {
  late Directory work;
  Process? neighbours;

  setUp(() {
    work = Directory.systemTemp.createTempSync('tentura_sdk_churn_');
  });
  tearDown(() async {
    final running = neighbours;
    if (running != null) {
      File('${work.path}/stop').createSync();
      await running.exitCode;
    }
    work.deleteSync(recursive: true);
  });

  test(
    'web bootstrap version checks pass while other Flutter processes replace '
    'SDK cache stamp files',
    () async {
      final clientRoot = Directory.current.absolute;
      final repoRoot = clientRoot.parent.parent;
      final packageConfigFile = File(
        '${repoRoot.path}/.dart_tool/package_config.json',
      );
      final packageConfig =
          jsonDecode(packageConfigFile.readAsStringSync())
              as Map<String, dynamic>;
      final packages = (packageConfig['packages'] as List<dynamic>)
          .cast<Map<String, dynamic>>();
      for (final package in packages) {
        package['rootUri'] = packageConfigFile.uri
            .resolve(package['rootUri'] as String)
            .toString();
      }
      final flutter = packages.singleWhere((e) => e['name'] == 'flutter');
      final sdk = Directory.fromUri(
        Uri.parse(flutter['rootUri'] as String),
      ).parent.parent;

      final sdkMirror = await _mirrorSdk(sdk, work);
      flutter['rootUri'] = Uri.directory(
        '${sdkMirror.path}/packages/flutter',
      ).toString();

      // A repository view whose only difference is which SDK it resolves.
      // packages/client is a real directory, so that it stays the working
      // directory of the nested run instead of resolving back to the checkout.
      final shadow = Directory('${work.path}/repo')..createSync();
      _linkEntries(repoRoot, shadow, except: {'.dart_tool', 'packages'});
      Directory('${shadow.path}/packages').createSync();
      _linkEntries(
        Directory('${repoRoot.path}/packages'),
        Directory('${shadow.path}/packages'),
        except: {'client'},
      );
      final shadowClient = Directory('${shadow.path}/packages/client')
        ..createSync();
      _linkEntries(clientRoot, shadowClient, except: {'.dart_tool', 'build'});
      final shadowConfig = File('${shadow.path}/.dart_tool/package_config.json')
        ..createSync(recursive: true)
        ..writeAsStringSync(jsonEncode(packageConfig));

      neighbours = await _startStampReplacingNeighbours(sdkMirror, work);
      var neighboursEnded = false;
      neighbours!.exitCode.then((_) => neighboursEnded = true).ignore();

      final suite = await Process.run(
        'timeout',
        [
          '--kill-after=10s',
          '8m',
          '${sdk.path}/bin/cache/dart-sdk/bin/dart',
          '--packages=${shadowConfig.path}',
          'test/hook/web_bootstrap_build_time_version_test.dart',
        ],
        workingDirectory: shadowClient.path,
        environment: {'FLUTTER_ROOT': sdkMirror.path},
      );

      expect(
        neighboursEnded,
        isFalse,
        reason: 'The cache must have been churning for the whole run.',
      );
      expect(
        suite.exitCode,
        0,
        reason: '${suite.stdout}\n${suite.stderr}',
      );
    },
    timeout: const Timeout(Duration(minutes: 10)),
  );
}

/// Links [sdk] into [work], with private copies of everything a Flutter process
/// writes to.
Future<Directory> _mirrorSdk(Directory sdk, Directory work) async {
  final mirror = Directory('${work.path}/sdk')..createSync();
  _linkEntries(sdk, mirror, except: {'bin'});
  Directory('${mirror.path}/bin/cache').createSync(recursive: true);
  final copied = await Process.run('cp', [
    '-a',
    '${sdk.path}/bin/flutter',
    '${sdk.path}/bin/dart',
    '${sdk.path}/bin/internal',
    '${mirror.path}/bin/',
  ]);
  expect(copied.exitCode, 0, reason: '${copied.stderr}');
  for (final entry in Directory(
    '${sdk.path}/bin/cache',
  ).listSync(followLinks: false)) {
    final name = entry.path.split('/').last;
    // The installed SDK has neighbours of its own.
    if (name.contains('.tmp')) continue;
    if (entry is File) {
      entry.copySync('${mirror.path}/bin/cache/$name');
    } else {
      Link('${mirror.path}/bin/cache/$name').createSync(entry.path);
    }
  }
  return mirror;
}

void _linkEntries(
  Directory from,
  Directory to, {
  required Set<String> except,
}) {
  for (final entry in from.listSync(followLinks: false)) {
    final name = entry.path.split('/').last;
    if (except.contains(name)) continue;
    Link('${to.path}/$name').createSync(entry.path);
  }
}

/// Repeats, until `work/stop` exists, the create-then-rename that every Flutter
/// start performs on `engine.stamp`. Returns once it is under way.
Future<Process> _startStampReplacingNeighbours(
  Directory sdk,
  Directory work,
) async {
  final process = await Process.start('bash', [
    '-c',
    r'''
cache="$1" stop="$2" ready="$3"
stamp="$(cat "$cache/engine.stamp")"
# Also ends by itself if the test process is killed before its teardown.
while [[ ! -e "$stop" && -d "$cache" && $SECONDS -lt 600 ]]; do
  for pid in {1..200}; do
    printf '%s\n' "$stamp" > "$cache/engine.stamp.tmp.$pid"
  done
  : > "$ready"
  for pid in {1..200}; do
    mv -f "$cache/engine.stamp.tmp.$pid" "$cache/engine.stamp"
  done
done
''',
    'stamp-neighbours',
    '${sdk.path}/bin/cache',
    '${work.path}/stop',
    '${work.path}/ready',
  ]);
  process.stdout.drain<void>().ignore();
  process.stderr.drain<void>().ignore();
  final ready = File('${work.path}/ready');
  final waited = Stopwatch()..start();
  while (!ready.existsSync()) {
    if (waited.elapsed > const Duration(seconds: 30)) {
      process.kill();
      fail('The stamp-replacing neighbour processes did not start.');
    }
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  return process;
}
