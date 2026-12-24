@Tags(['repo-files'])
library;

// What this suite stages and runs at runtime, for scripts/affected_tests.py
// (keep it in step with setUp and the suites passed to expectReleaseCheckExit
// below; a path that no longer exists voids the list).
// affected-tests-input: packages/server/test/client_release_alignment_test.dart
// affected-tests-input: packages/server/test/client_release_configuration_test.dart
// affected-tests-input: packages/server/test/client_release_cutover_test.dart
// affected-tests-input: packages/server/test/coordinated_client_release_test.dart
// affected-tests-input: packages/server/test/release_assertion_discovery_test.dart
// affected-tests-input: packages/server/test/support/client_floor_probe.dart
// affected-tests-input: packages/server/test/support/fixtures/server_release_history.pack
// affected-tests-input: packages/server/test/support/shipped_client_version.dart
// affected-tests-input: packages/client/test/hook/client_release_version_test.dart
// affected-tests-input: packages/client/test/hook/web_bootstrap_build_time_version_test.dart
// affected-tests-input: packages/server/pubspec.yaml
// affected-tests-input: packages/server/dart_test.yaml
// affected-tests-input: packages/client/pubspec.yaml
// affected-tests-input: packages/client/dart_test.yaml
// affected-tests-input: packages/client/hook/
// affected-tests-input: packages/client/l10n/
// affected-tests-input: packages/client/lib/
// affected-tests-input: packages/client/tool/
// affected-tests-input: packages/client/web/
// affected-tests-input: .env.example
// affected-tests-input: deploy.sh
// affected-tests-input: scripts/affected_tests.py
// affected-tests-input: scripts/bump_client_version.sh
// affected-tests-input: scripts/lib/

import 'dart:convert';
import 'dart:io';

import 'package:pub_semver/pub_semver.dart';
import 'package:pubspec_parse/pubspec_parse.dart';
import 'package:tentura_server/env.dart';
import 'package:test/test.dart';

import 'coordinated_client_release_test.dart' as coordinated;
import 'support/shipped_client_version.dart';

const _clientPubspecPath = 'packages/client/pubspec.yaml';
const _cutoverTest = 'client_release_cutover_test.dart';
const _cutoverVersionTest =
    'the client declares the patch release without a build suffix';
const _serverTest = 'coordinated_client_release_test.dart';
const _clientFloorProbe = 'test/support/client_floor_probe.dart';
const _alignmentTest = 'client_release_alignment_test.dart';
const _coordinatedReleaseAcceptance =
    'the coordinated release check accepts the existing floor';
const _floorTest = 'the shipped client meets the server minimum version';
const _sampleTest =
    'the sample environment documents the coordinated client floor';
const _samplePath = '.env.example';

void main() {
  final repo = Directory.current.absolute.parent.parent;
  final sourcePackages = repo.uri.resolve('packages/');
  final sourceConfig = File.fromUri(
    repo.uri.resolve('.dart_tool/package_config.json'),
  );
  late Directory release;
  late File packageConfig;
  late Uri testRunner;
  Directory? runnerCache;

  Future<String> compileTestRunner() async {
    final cache = Directory.systemTemp.createTempSync('tentura_test_runner_');
    runnerCache = cache;
    final kernel = cache.uri.resolve('test.dill').toFilePath();
    final result = await Process.run(Platform.resolvedExecutable, [
      '--packages=${sourceConfig.path}',
      '--snapshot-kind=kernel',
      '--snapshot=$kernel',
      testRunner.toFilePath(),
    ]);
    expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
    return kernel;
  }

  // Compile the runner once, outside the per-child deadline. Each child still
  // loads the actual test suite using its staged package configuration.
  late final runnerKernel = compileTestRunner();
  tearDownAll(() => runnerCache?.deleteSync(recursive: true));

  File stagedFile(String path) => File.fromUri(release.uri.resolve(path));

  void setClientVersion(Version version, {String comment = ''}) {
    final pubspec = stagedFile(_clientPubspecPath);
    final source = pubspec.readAsStringSync();
    final line = RegExp(
      r'^version:.*$',
      multiLine: true,
    ).allMatches(source).single;
    pubspec.writeAsStringSync(
      source.replaceRange(line.start, line.end, 'version: $version$comment'),
    );
  }

  setUp(() {
    release = Directory.systemTemp.createTempSync('tentura_client_release_');
    addTearDown(() => release.deleteSync(recursive: true));

    final config = jsonDecode(sourceConfig.readAsStringSync());
    final packages = switch (config) {
      {'packages': final List<Object?> packages} => packages,
      _ => fail('The workspace package configuration must list packages.'),
    };
    for (final entry in packages) {
      final (package, rootUri) = switch (entry) {
        final Map<String, Object?> package && {'rootUri': final String uri} => (
          package,
          uri,
        ),
        _ => fail('Each workspace package must have a root URI.'),
      };
      final root = Directory.fromUri(sourceConfig.uri.resolve(rootUri)).uri;
      package['rootUri'] = package['name'] == 'tentura_server'
          ? release.uri.resolve('packages/server/').toString()
          : root.toString();
      if (package['name'] == 'test') {
        testRunner = root.resolve('bin/test.dart');
      }
    }
    packageConfig =
        File.fromUri(
            release.uri.resolve('.dart_tool/package_config.json'),
          )
          ..createSync(recursive: true)
          ..writeAsStringSync(jsonEncode(config));

    for (final path in [_clientPubspecPath, _samplePath]) {
      final fixtureFile = stagedFile(path);
      fixtureFile.parent.createSync(recursive: true);
      File.fromUri(repo.uri.resolve(path)).copySync(fixtureFile.path);
    }
    final version = Pubspec.parse(
      stagedFile(_clientPubspecPath).readAsStringSync(),
    ).version!;
    setClientVersion(Version(version.major, version.minor, version.patch + 1));

    // Only the client release changes. The server and its sample override
    // continue to describe the deployed compatibility floor.
    for (final path in [
      'packages/client/dart_test.yaml',
      'packages/client/hook',
      'packages/client/l10n',
      'packages/client/lib',
      'packages/client/tool',
      'packages/client/web',
      'packages/server/dart_test.yaml',
      'packages/server/$_clientFloorProbe',
      'packages/server/test/support/shipped_client_version.dart',
      'deploy.sh',
      'scripts',
    ]) {
      Link.fromUri(release.uri.resolve(path)).createSync(
        File.fromUri(repo.uri.resolve(path)).path,
        recursive: true,
      );
    }
    final serverLib = Directory.fromUri(sourcePackages.resolve('server/lib/'));
    for (final entry in serverLib.listSync(followLinks: false)) {
      final name = entry.uri.pathSegments
          .where((segment) => segment.isNotEmpty)
          .last;
      final target = stagedFile('packages/server/lib/$name');
      if (name == 'env.dart') {
        target.parent.createSync(recursive: true);
        File(entry.path).copySync(target.path);
      } else {
        Link(target.path).createSync(entry.path, recursive: true);
      }
    }
  });

  Map<String, String> releaseEnvironment() => Map.of(Platform.environment)
    ..remove('MIN_CLIENT_VERSION')
    ..remove('WEB_BUILD_ID');

  Future<void> expectStagedServerUsesCompiledFloor() async {
    final result = await Process.run(
      Platform.resolvedExecutable,
      ['--packages=${packageConfig.path}', _clientFloorProbe],
      workingDirectory: release.uri.resolve('packages/server/').toFilePath(),
      environment: releaseEnvironment(),
      includeParentEnvironment: false,
    );
    expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
    expect(result.stdout, '$kDefaultMinClientVersion\n');
  }

  Future<void> expectReleaseCheckExit(
    String package,
    String testPath, {
    String? testName,
    String? testNamePattern,
    Map<String, String>? environment,
    int expectedExitCode = 0,
    bool boundProcess = false,
    Directory? checkout,
  }) async {
    final releasePackage = (checkout ?? release).uri.resolve(
      'packages/$package/',
    );
    final testFile = 'test/$testPath';
    final fixtureTest = File.fromUri(releasePackage.resolve(testFile));
    fixtureTest.parent.createSync(recursive: true);
    File.fromUri(sourcePackages.resolve('$package/$testFile')).copySync(
      fixtureTest.path,
    );

    // Both the test entry point and its working directory are in the fixture.
    // Relative reads such as ../client/pubspec.yaml use the staged release.
    final runner = await runnerKernel;
    final result = await Process.run(
      boundProcess ? 'timeout' : Platform.resolvedExecutable,
      [
        if (boundProcess) ...[
          '--kill-after=2s',
          '25s',
          Platform.resolvedExecutable,
        ],
        '--packages=${packageConfig.path}',
        runner,
        testFile,
        '--reporter=expanded',
        // Load these staged VM checks without a separate frontend server or
        // its temporary kernel, so loader failures can't mask floor assertions.
        if (testPath == _alignmentTest || testPath == _cutoverTest)
          '--compiler=source',
        if (testName != null) '--plain-name=$testName',
        if (testNamePattern != null) '--name=$testNamePattern',
      ],
      workingDirectory: releasePackage.toFilePath(),
      environment: environment ?? releaseEnvironment(),
      includeParentEnvironment: false,
    );
    expect(
      result.exitCode,
      expectedExitCode,
      reason: '${result.stdout}\n${result.stderr}',
    );
    if (expectedExitCode != 0) {
      if (testNamePattern != null) {
        expect(
          result.stdout,
          matches(
            RegExp(r'^\S+ \+0 -1: Some tests failed\.$', multiLine: true),
          ),
        );
      }
      expect(result.stdout, contains('Expected:'));
      expect(result.stdout, contains('Actual:'));
    } else if (boundProcess) {
      expect(
        result.stdout,
        testNamePattern == null
            ? contains('All tests passed!')
            : matches(RegExp(r'^\S+ \+1: All tests passed!$', multiLine: true)),
      );
    }
  }

  test(
    'release checks accept an unbumped lane change and its pushed patch',
    () async {
      Future<String> runCommand(String command, List<String> args) async {
        final result = await Process.run(
          'timeout',
          ['--kill-after=2s', '10s', command, ...args],
          workingDirectory: release.path,
          environment: {
            'GIT_CONFIG_NOSYSTEM': '1',
            'GIT_CONFIG_GLOBAL': '/dev/null',
            'GIT_AUTHOR_NAME': 'Fixture',
            'GIT_AUTHOR_EMAIL': 'fixture@example.invalid',
            'GIT_COMMITTER_NAME': 'Fixture',
            'GIT_COMMITTER_EMAIL': 'fixture@example.invalid',
          },
        );
        expect(
          result.exitCode,
          0,
          reason: '${result.stdout}\n${result.stderr}',
        );
        return (result.stdout as String).trim();
      }

      // Use physical files for Git and for the script's writes. The other
      // release checks use symlinks to read shared inputs from the checkout.
      for (final (directory, files) in [
        ('packages/client/lib', <String>[]),
        ('packages/client/web', ['index.html', 'manifest.json']),
        ('scripts', ['bump_client_version.sh']),
      ]) {
        Link(stagedFile(directory).path).deleteSync();
        Directory(stagedFile(directory).path).createSync();
        for (final file in files) {
          final path = '$directory/$file';
          File.fromUri(repo.uri.resolve(path)).copySync(stagedFile(path).path);
        }
      }
      final pubspec = stagedFile(_clientPubspecPath);
      final original = pubspec.readAsStringSync();
      final version = Pubspec.parse(original).version!;
      final patch = Version(version.major, version.minor, version.patch + 1);
      final library = stagedFile('packages/client/lib/value.dart')
        ..writeAsStringSync('const value = 1;\n');
      await runCommand('git', ['init', '-q', '-b', 'lane-client']);
      await runCommand('git', [
        'add',
        '.env.example',
        'packages/client',
        'packages/server/lib/env.dart',
        'scripts/bump_client_version.sh',
      ]);
      await runCommand('git', ['commit', '-qm', 'tentura-fixture: Lane base']);
      final base = await runCommand('git', [
        'log',
        '-1',
        '--format=%H',
        '--grep=^tentura-',
      ]);
      library.writeAsStringSync('const value = 2;\n');
      await runCommand('git', ['commit', '-qam', 'Change the client library']);
      expect(
        await runCommand('git', ['show', '$base:$_clientPubspecPath']),
        original.trim(),
      );
      expect(pubspec.readAsStringSync(), original);

      const trackers = 'client_version_trackers_agreement_test.dart';
      for (final testPath in [
        trackers,
        'client_release_version_agreement_test.dart',
        'min_client_version_gate_test.dart',
      ]) {
        await expectReleaseCheckExit('server', testPath, boundProcess: true);
      }
      expect(pubspec.readAsStringSync(), original);
      expect(
        await runCommand('bash', [
          'scripts/bump_client_version.sh',
          '--push',
          base,
        ]),
        '$version -> $patch',
      );
      expect(Pubspec.parse(pubspec.readAsStringSync()).version, patch);
      await expectReleaseCheckExit('server', trackers, boundProcess: true);
    },
    timeout: const Timeout(Duration(minutes: 3)),
  );

  group('release checks follow the declared client version', () {
    final baseline = Version(7, 78, 0);
    final patch = Version(7, 78, 1);
    final minor = Version(7, 79, 0);
    const compiledFloor = 'packages/server/lib/env.dart';
    const webReleaseTest = 'hook/client_release_version_test.dart';
    const sampleEntries = [
      'kDefaultMinClientVersion, currently ',
      '# MIN_CLIENT_VERSION=',
    ];

    void setSampleEntry(String prefix, Version version) {
      final sample = stagedFile(_samplePath);
      final source = sample.readAsStringSync();
      final match = RegExp(
        '${RegExp.escape(prefix)}[0-9]+\\.[0-9]+\\.[0-9]+',
      ).allMatches(source).single;
      sample.writeAsStringSync(
        source.replaceRange(match.start, match.end, '$prefix$version'),
      );
    }

    void setFloor(Version version) {
      final env = stagedFile(compiledFloor);
      final source = env.readAsStringSync();
      final match = RegExp(
        "const kDefaultMinClientVersion = '[^']+';",
      ).allMatches(source).single;
      env.writeAsStringSync(
        source.replaceRange(
          match.start,
          match.end,
          "const kDefaultMinClientVersion = '$version';",
        ),
      );
      for (final entry in sampleEntries) {
        setSampleEntry(entry, version);
      }
    }

    Future<void> expectServerAlignment({int exitCode = 0}) =>
        expectReleaseCheckExit(
          'server',
          _alignmentTest,
          expectedExitCode: exitCode,
          boundProcess: true,
        );

    void stageServerAlignmentDependency() {
      const coordinatedPath = 'server/test/$_serverTest';
      File.fromUri(sourcePackages.resolve(coordinatedPath)).copySync(
        stagedFile('packages/$coordinatedPath').path,
      );
    }

    test(
      'server alignment accepts a client patch above the unchanged floor',
      () async {
        stageServerAlignmentDependency();
        setFloor(baseline);
        setClientVersion(baseline);
        await expectServerAlignment();

        for (final suffix in ['-dev', '+3']) {
          setClientVersion(Version.parse('$patch$suffix'));
          await expectServerAlignment(exitCode: 1);
        }
        setClientVersion(baseline);
        final pubspec = stagedFile(_clientPubspecPath);
        final singleVersion = pubspec.readAsStringSync();
        pubspec.writeAsStringSync('$singleVersion\nversion: $baseline\n');
        await expectServerAlignment(exitCode: 1);
        pubspec.writeAsStringSync(singleVersion);

        setClientVersion(patch);
        await expectServerAlignment();
      },
      timeout: const Timeout(Duration(minutes: 3)),
    );

    test(
      'server alignment accepts a coordinated minor release with matching floor documentation',
      () async {
        stageServerAlignmentDependency();
        setClientVersion(baseline);
        setFloor(patch);
        await expectServerAlignment(exitCode: 1);

        setFloor(baseline);
        for (final entry in sampleEntries) {
          setSampleEntry(entry, patch);
          await expectServerAlignment(exitCode: 1);
          setSampleEntry(entry, baseline);
        }

        setClientVersion(minor);
        setFloor(minor);
        await expectServerAlignment();
      },
      timeout: const Timeout(Duration(minutes: 3)),
    );

    test('the built web bootstrap uses the client patch version', () async {
      for (final version in [baseline, patch]) {
        setClientVersion(version);
        await expectReleaseCheckExit(
          'client',
          webReleaseTest,
          boundProcess: true,
        );
      }
    }, timeout: const Timeout(Duration(minutes: 1)));
  });

  group(
    'a compatible client patch release keeps the existing server floor',
    () {
      test(
        'the full web release test file passes after a pubspec-only patch bump',
        () async {
          await expectReleaseCheckExit(
            'client',
            'hook/web_bootstrap_build_time_version_test.dart',
          );
        },
        timeout: const Timeout(Duration(minutes: 25)),
        tags: ['web-build'],
      );

      test(
        _coordinatedReleaseAcceptance,
        () async {
          await Future.wait([
            expectStagedServerUsesCompiledFloor(),
            coordinated.expectClientReleaseTerminology(
              Directory.fromUri(release.uri.resolve('packages/client/l10n/')),
            ),
          ]);
          expectShippedClientMeetsServerMinimum(
            pubspec: stagedFile(_clientPubspecPath),
          );
          coordinated.expectSampleDocumentsClientFloor(stagedFile(_samplePath));
        },
      );

      test('the cutover check accepts a later client patch', () async {
        await expectReleaseCheckExit(
          'server',
          _cutoverTest,
          testName: _cutoverVersionTest,
        );
      });

      test(
        'the cutover check rejects a later patch with a build suffix',
        () async {
          final pubspec = stagedFile(_clientPubspecPath);
          final version =
              Pubspec.parse(pubspec.readAsStringSync()).version ??
              fail('The staged client pubspec must declare a release version.');
          setClientVersion(Version.parse('$version+ci.1'));
          await expectReleaseCheckExit(
            'server',
            _cutoverTest,
            testName: _cutoverVersionTest,
            expectedExitCode: 1,
          );
        },
      );

      test(
        'the cutover check rejects a client release below its baseline',
        () async {
          setClientVersion(Version(7, 76, 9));
          await expectReleaseCheckExit(
            'server',
            _cutoverTest,
            testName: _cutoverVersionTest,
            expectedExitCode: 1,
          );
        },
      );
    },
  );

  group('the coordinated client version check', () {
    final floor = Version.parse(kDefaultMinClientVersion);
    final laterPatch = Version(floor.major, floor.minor, floor.patch + 1);

    Future<void> expectConfiguration({required int exitCode}) {
      const dependency = 'server/test/$_serverTest';
      File.fromUri(sourcePackages.resolve(dependency)).copySync(
        stagedFile('packages/$dependency').path,
      );
      return expectReleaseCheckExit(
        'server',
        'client_release_configuration_test.dart',
        testName: 'the coordinated client ships one unsuffixed release version',
        expectedExitCode: exitCode,
      );
    }

    for (final (description, version, exitCode) in [
      ('accepts the floor', floor, 0),
      ('accepts a later patch', laterPatch, 0),
      ('rejects a version below the floor', Version(0, 0, 0), 1),
      ('rejects a prerelease suffix', Version.parse('$laterPatch-rc.1'), 1),
      ('rejects a build suffix', Version.parse('$laterPatch+ci.1'), 1),
    ]) {
      test(description, () async {
        setClientVersion(version);
        await expectConfiguration(exitCode: exitCode);
      });
    }

    test('rejects a duplicate version', () async {
      setClientVersion(floor);
      stagedFile(_clientPubspecPath).writeAsStringSync(
        '\nversion: $floor\n',
        mode: FileMode.append,
      );
      await expectConfiguration(exitCode: 1);
    });
  });

  test(
    'the server release diff check passes at the release commit without an override',
    () async {
      const suite = 'client_release_configuration_test.dart';
      const subject = 'tentura-7hjc.39: Ship S3 (people): server version 3.0.4';
      Future<String> git(Directory cwd, List<String> args) async {
        final result = await Process.run(
          'timeout',
          ['--kill-after=2s', '20s', 'git', ...args],
          workingDirectory: cwd.path,
        );
        expect(result.exitCode, 0, reason: 'git $args: ${result.stderr}');
        return (result.stdout as String).trim();
      }

      final shallow = await git(repo, ['rev-parse', '--is-shallow-repository']);
      final String releaseCommit;
      final Directory checkout;
      if (shallow == 'true') {
        // Offline replay for CI's depth-one checkouts. The pack contains the
        // actual two commit objects and the trees/blobs on their changed paths.
        // To regenerate, list the release and its parent plus `git rev-parse
        // REV:PATH` for each changed file and each ancestor tree (including
        // `REV:` for the root); pipe the unique IDs to `git pack-objects --stdout`.
        releaseCommit = '916fb26e31187a820d860795bfa4d05aa497422c';
        checkout = release;
        await git(checkout, ['init', '--quiet', '--object-format=sha1']);
        final pack = File.fromUri(
          sourcePackages.resolve(
            'server/test/support/fixtures/server_release_history.pack',
          ),
        ).copySync(stagedFile('.git/objects/pack/release.pack').path);
        await git(checkout, ['index-pack', pack.path]);
        await git(checkout, [
          'update-ref',
          '--no-deref',
          'HEAD',
          releaseCommit,
        ]);
        const dependency = 'server/test/$_serverTest';
        File.fromUri(sourcePackages.resolve(dependency)).copySync(
          stagedFile('packages/$dependency').path,
        );
      } else {
        final matches = await git(repo, [
          'log',
          '--format=%H%x09%s',
          '--fixed-strings',
          '--grep=$subject',
        ]);
        final match = matches
            .split('\n')
            .where((line) => line.endsWith('\t$subject'))
            .firstOrNull;
        expect(match, isNotNull, reason: 'Missing release: $subject');
        releaseCommit = match!.split('\t').first;
        checkout = Directory.fromUri(release.uri.resolve('history/'));
        await git(repo, [
          'clone',
          '--quiet',
          '--shared',
          '--no-checkout',
          repo.path,
          checkout.path,
        ]);
        await git(checkout, ['checkout', '--quiet', '--detach', releaseCommit]);
      }

      expect(
        await git(checkout, ['show', '-s', '--format=%s', 'HEAD']),
        subject,
      );
      final firstParent = await git(checkout, ['rev-parse', 'HEAD^1']);
      await expectReleaseCheckExit(
        'server',
        suite,
        testNamePattern:
            r'^Package release versions the release updates the server pubspec and stays within the version files$',
        environment: releaseEnvironment()..remove('TENTURA_RELEASE_BASE'),
        boundProcess: true,
        checkout: checkout,
      );

      final source = File.fromUri(sourcePackages.resolve('server/test/$suite'));
      expect(
        source.readAsStringSync(),
        contains("_preReleaseCommit = '$firstParent';"),
        reason: 'The default release base must be the full first-parent SHA.',
      );
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );

  test(
    'the client pubspec must match the pinned version in ordinary and release checks',
    () async {
      const suite = 'client_release_configuration_test.dart';
      const dependency = 'server/test/$_serverTest';
      File.fromUri(sourcePackages.resolve(dependency)).copySync(
        stagedFile('packages/$dependency').path,
      );
      final serverPubspec = stagedFile('packages/server/pubspec.yaml');
      File.fromUri(sourcePackages.resolve('server/pubspec.yaml')).copySync(
        serverPubspec.path,
      );

      // Give the staged checks the checkout's release history without sharing
      // its working files. The staged manifest alone advances to a later minor.
      final checkout = release.uri.resolve('history/').toFilePath();
      final clone = await Process.run('git', [
        'clone',
        '--quiet',
        '--shared',
        '--no-checkout',
        repo.path,
        checkout,
      ]);
      expect(clone.exitCode, 0, reason: '${clone.stderr}');
      Directory('$checkout/.git').renameSync(stagedFile('.git').path);

      final original = File.fromUri(repo.uri.resolve(_clientPubspecPath));
      final releaseVersion = Pubspec.parse(
        original.readAsStringSync(),
      ).version!;
      Future<void> checkClientVersion({
        String? releaseBase,
        int exitCode = 0,
      }) => expectReleaseCheckExit(
        'server',
        suite,
        // Select the manifest assertion in both modes. The separate release
        // diff check requires a complete coordinated release checkout.
        testNamePattern:
            r'^Package release versions the client pubspec declares only version(?: \S+)?$',
        environment: releaseEnvironment()
          ..remove('TENTURA_RELEASE_BASE')
          ..addAll({'TENTURA_RELEASE_BASE': ?releaseBase}),
        expectedExitCode: exitCode,
        boundProcess: true,
      );

      setClientVersion(releaseVersion);
      await checkClientVersion(releaseBase: 'HEAD');
      await checkClientVersion();

      final pubspec = stagedFile(_clientPubspecPath);
      final singleVersion = pubspec.readAsStringSync();
      pubspec.writeAsStringSync('$singleVersion\nversion: $releaseVersion\n');
      await checkClientVersion(exitCode: 1);
      pubspec.writeAsStringSync(singleVersion);

      setClientVersion(
        Version(releaseVersion.major, releaseVersion.minor + 1, 0),
      );
      await checkClientVersion(releaseBase: 'HEAD', exitCode: 1);
      await checkClientVersion(exitCode: 1);
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );

  test('the compatible patch check runs without a second test suite', () async {
    const coordinatedPath = 'server/test/$_serverTest';
    final suite = stagedFile('packages/$coordinatedPath');
    suite.parent.createSync(recursive: true);
    // Keep the real file assertions available, but make an attempt to start
    // the coordinated suite fail with a distinct error.
    suite.writeAsStringSync('''
export '${sourcePackages.resolve(coordinatedPath)}';

void main() => throw StateError('Unexpected nested coordinated suite');
''');

    await expectReleaseCheckExit(
      'server',
      'compatible_client_release_checks_test.dart',
      testName: _coordinatedReleaseAcceptance,
    );
  });

  test(
    'a compatible client patch passes when release inputs take longer to read',
    () async {
      final server = release.uri.resolve('packages/server/');
      const thisTest = 'compatible_client_release_checks_test.dart';
      for (final name in [thisTest, _serverTest]) {
        final path = 'test/$name';
        File.fromUri(sourcePackages.resolve('server/$path')).copySync(
          File.fromUri(server.resolve(path)).path,
        );
      }

      // The staged test reads the real locale data through this pipe. Start
      // the delay only when it opens the file, so compile speed cannot absorb
      // the simulated delay. The read itself fits within the normal 30-second
      // deadline, which also has to cover the real runner startup and checks.
      final locales = stagedFile('packages/client/l10n');
      Link(locales.path).deleteSync();
      Directory(locales.path).createSync();
      final sourceLocales = sourcePackages.resolve('client/l10n/');
      Link('${locales.path}/app_ru.arb').createSync(
        sourceLocales.resolve('app_ru.arb').toFilePath(),
      );
      final pipe = '${locales.path}/app_en.arb';
      final madePipe = await Process.run('mkfifo', [pipe]);
      expect(madePipe.exitCode, 0, reason: '${madePipe.stderr}');

      final opened = File('$pipe.opened');
      Future<ProcessResult> runWithDelayedLocale({String? testTimeout}) async {
        if (opened.existsSync()) opened.deleteSync();
        final result = await Process.run(
          'timeout',
          [
            '--kill-after=2s',
            '60s',
            'bash',
            '-c',
            r'''
pipe=$1
locale=$2
shift 2
(
  exec 3>"$pipe"
  touch "$pipe.opened"
  sleep 29
  cat "$locale" >&3
) &
writer=$!
status=0
"$@" || status=$?
if [[ -f "$pipe.opened" ]]; then
  wait "$writer" || exit 125
else
  kill "$writer"
  wait "$writer" 2>/dev/null || true
fi
exit "$status"
''',
            'release-check',
            pipe,
            sourceLocales.resolve('app_en.arb').toFilePath(),
            Platform.resolvedExecutable,
            '--packages=${packageConfig.path}',
            File.fromUri(testRunner).path,
            'test/$thisTest',
            '--reporter=expanded',
            '--plain-name=$_coordinatedReleaseAcceptance',
            if (testTimeout != null) '--timeout=$testTimeout',
          ],
          workingDirectory: server.toFilePath(),
        );
        expect(
          opened.existsSync(),
          isTrue,
          reason: '${result.stdout}\n${result.stderr}',
        );
        return result;
      }

      void expectCheckPassed(ProcessResult result, String run) {
        expect(
          result.exitCode,
          0,
          reason: '$run\n${result.stdout}\n${result.stderr}',
        );
        expect(result.stdout, contains('All tests passed!'));
      }

      // First show that the complete release check accepts these inputs when
      // the runner gives it enough time. Then use the normal runner settings
      // to exercise the timeout policy used in the server test suite.
      expectCheckPassed(
        await runWithDelayedLocale(testTimeout: '50s'),
        'Release check with time for the delayed read',
      );
      expectCheckPassed(
        await runWithDelayedLocale(),
        'Release check with the server suite defaults',
      );
    },
    timeout: const Timeout(Duration(seconds: 130)),
  );

  group('client release validation with a pubspec version comment', () {
    final floor = Version.parse(kDefaultMinClientVersion);
    final laterPatch = Version(floor.major, floor.minor, floor.patch + 1);
    for (final (description, version, exitCode) in [
      ('accepts a later stable patch', laterPatch, 0),
      ('rejects a release below the floor', Version(0, 0, 0), 1),
      (
        'rejects a later patch with build metadata',
        Version.parse('$laterPatch+ci.1'),
        1,
      ),
    ]) {
      test(description, () async {
        // The release bump script preserves comments on the version line.
        setClientVersion(version, comment: ' # Client release');
        final pubspec = stagedFile(_clientPubspecPath).readAsStringSync();
        expect(Pubspec.parse(pubspec).version, version);
        await expectReleaseCheckExit(
          'server',
          _cutoverTest,
          testName: _cutoverVersionTest,
          expectedExitCode: exitCode,
        );
      });
    }
  });

  group('staged server release validation', () {
    final floor = Version.parse(kDefaultMinClientVersion);
    final belowFloor = Version(
      floor.major,
      floor.minor,
      floor.patch,
      pre: 'rc.1',
    );
    final nextFloor = Version(floor.major, floor.minor, floor.patch + 1);
    final commentText = 'kDefaultMinClientVersion, currently $floor)';
    final override = '# MIN_CLIENT_VERSION=$floor';

    test('rejects a client below the compiled floor', () async {
      setClientVersion(belowFloor);
      await expectReleaseCheckExit(
        'server',
        _serverTest,
        testName: _floorTest,
        expectedExitCode: 1,
      );
    });

    test('accepts a client equal to the compiled floor', () async {
      setClientVersion(floor);
      await expectReleaseCheckExit('server', _serverTest, testName: _floorTest);
    });

    for (final (entry, lookup) in [
      ('floor comment', commentText),
      ('floor override', override),
    ]) {
      for (final change in ['missing', 'mismatched', 'duplicate']) {
        test('rejects a $change $entry', () async {
          final sample = stagedFile(_samplePath);
          final lines = sample.readAsLinesSync();
          final line = lines.singleWhere((line) => line.contains(lookup));
          final index = lines.indexOf(line);
          switch (change) {
            case 'missing':
              lines.removeAt(index);
            case 'mismatched':
              lines[index] = line.replaceFirst('$floor', '$nextFloor');
            case 'duplicate':
              lines.add(line);
          }
          sample.writeAsStringSync('${lines.join('\n')}\n');
          await expectReleaseCheckExit(
            'server',
            _serverTest,
            testName: _sampleTest,
            expectedExitCode: 1,
          );
        });
      }
    }

    test('rejects an indented duplicate floor comment', () async {
      final sample = stagedFile(_samplePath);
      final comment = sample.readAsLinesSync().singleWhere(
        (line) => line.contains(commentText),
      );
      sample.writeAsStringSync('\n  $comment\n', mode: FileMode.append);
      await expectReleaseCheckExit(
        'server',
        _serverTest,
        testName: _sampleTest,
        expectedExitCode: 1,
      );
    });

    test(
      'accepts a new compiled floor documented in both sample entries',
      () async {
        final env = stagedFile('packages/server/lib/env.dart');
        env.writeAsStringSync(
          env.readAsStringSync().replaceFirst(
            "const kDefaultMinClientVersion = '$floor';",
            "const kDefaultMinClientVersion = '$nextFloor';",
          ),
        );
        final sample = stagedFile(_samplePath);
        sample.writeAsStringSync(
          sample
              .readAsStringSync()
              .replaceFirst(
                commentText,
                'kDefaultMinClientVersion, currently $nextFloor)',
              )
              .replaceFirst(override, '# MIN_CLIENT_VERSION=$nextFloor'),
        );
        await expectReleaseCheckExit('server', _serverTest);
      },
    );
  });

  group('client release guards follow the release inputs', () {
    final floor = Version.parse(kDefaultMinClientVersion);
    final nextFloor = Version(floor.major, floor.minor, floor.patch + 1);

    void advanceSampleOverride() {
      final sample = stagedFile(_samplePath);
      final lines = sample.readAsLinesSync();
      final override = lines.singleWhere(
        (line) => line.startsWith('# MIN_CLIENT_VERSION='),
      );
      expect(override, '# MIN_CLIENT_VERSION=$floor');
      lines[lines.indexOf(override)] = '# MIN_CLIENT_VERSION=$nextFloor';
      sample.writeAsStringSync('${lines.join('\n')}\n');
    }

    test('the cutover check accepts a coordinated floor bump', () async {
      setClientVersion(floor);
      await expectReleaseCheckExit('server', _cutoverTest, boundProcess: true);

      setClientVersion(nextFloor);
      advanceSampleOverride();
      final sample = stagedFile(_samplePath);
      final comment = 'kDefaultMinClientVersion, currently $floor)';
      final source = sample.readAsStringSync();
      expect(source, contains(comment));
      sample.writeAsStringSync(
        source.replaceFirst(
          comment,
          'kDefaultMinClientVersion, currently $nextFloor)',
        ),
      );
      final env = stagedFile('packages/server/lib/env.dart');
      final compiled = "const kDefaultMinClientVersion = '$floor';";
      final envSource = env.readAsStringSync();
      expect(envSource, contains(compiled));
      env.writeAsStringSync(
        envSource.replaceFirst(
          compiled,
          "const kDefaultMinClientVersion = '$nextFloor';",
        ),
      );
      await expectReleaseCheckExit('server', _cutoverTest, boundProcess: true);
    }, timeout: const Timeout(Duration(seconds: 60)));

    test(
      'the cutover check uses the sample override as the client floor',
      () async {
        setClientVersion(floor);
        advanceSampleOverride();
        // The prose and compiled default still describe the old floor.
        await expectReleaseCheckExit(
          'server',
          _cutoverTest,
          expectedExitCode: 1,
          boundProcess: true,
        );
        await expectReleaseCheckExit(
          'server',
          _cutoverTest,
          testName: _cutoverVersionTest,
          expectedExitCode: 1,
          boundProcess: true,
        );
      },
      timeout: const Timeout(Duration(seconds: 60)),
    );

    const discovery = 'release_assertion_discovery_test.dart';
    const sharedAssertions = '''
void guardRelease() {
  expectShippedClientMeetsServerMinimum();
  expect(Env().minClientVersion, kDefaultMinClientVersion);
}
''';
    const terminologyAssertion = "final term = RegExp('phantom|фантом');";

    void stageReleaseAssertions({required bool duplicateTerminology}) {
      stagedFile('packages/server/test/$_serverTest').writeAsStringSync(
        duplicateTerminology
            ? '$sharedAssertions\n$terminologyAssertion\n'
            : sharedAssertions,
      );
      stagedFile('packages/server/test/$_cutoverTest').writeAsStringSync(
        '$terminologyAssertion\n',
      );
    }

    test(
      'discovers a release assertion present only in the cutover suite',
      () async {
        stageReleaseAssertions(duplicateTerminology: false);
        await expectReleaseCheckExit('server', discovery, boundProcess: true);
      },
    );

    test(
      'rejects an assertion shared by the cutover and regular release suites',
      () async {
        stageReleaseAssertions(duplicateTerminology: true);
        await expectReleaseCheckExit(
          'server',
          discovery,
          expectedExitCode: 1,
          boundProcess: true,
        );
      },
    );
  });
}
