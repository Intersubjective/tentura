@Tags(['repo-files'])
@Timeout(Duration(minutes: 8))
library;

// affected-tests-input: deploy.sh
// affected-tests-input: compose.prod.yaml
// affected-tests-input: compose.dev.yaml
// affected-tests-input: Caddyfile
// affected-tests-input: .github/actions/deploy-web-archive/action.yml
// affected-tests-input: docs/plans/statement-search/model/manifest.json
// affected-tests-input: scripts/hasura_apply_metadata.sh
// affected-tests-input: scripts/statement_search/provisioning.sh
// affected-tests-input: scripts/test_deploy_build_first_rollback.sh
// affected-tests-input: scripts/test_support/deploy_docker_stub.py
// affected-tests-input: scripts/test_support/deploy_http_stub.py
// affected-tests-input: scripts/test_support/provisioning_commands_stub.py

// Same workflow parser as the CI architecture suites.
// ignore_for_file: depend_on_referenced_packages

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:yaml/yaml.dart';

import 'provisioning_fixture.dart';
import 'statement_contract_fixture.dart';

const _probe = 'scripts/statement_search/provisioning.sh';
const _deployAction = '.github/actions/deploy-web-archive/action.yml';
const _flag = 'SEMANTIC_SEARCH_ENABLED';
const _offline = {'PROVISIONING_FETCH': 'offline'};
const _unhealthy = {'PROVISIONING_HEALTH': 'fail'};

void _expectSuccess(DeployResult result) =>
    expect(result.exitCode, 0, reason: '$result');

void _expectFailure(DeployResult result) =>
    expect(result.exitCode, isNot(0), reason: '$result');

/// Any of them: the order of the downloads is up to the deploy.
Matcher _namesAFileOf(ModelBundle bundle) =>
    anyOf([for (final path in bundle.files.keys) contains(path)]);

/// Changes one byte but neither the size nor the modification time.
void _tamper(File file) {
  expect(file.existsSync(), isTrue, reason: 'missing ${file.path}');
  final modified = file.lastModifiedSync();
  expect(Process.runSync('chmod', ['u+w', file.path]).exitCode, 0);
  final bytes = file.readAsBytesSync();
  bytes[bytes.length ~/ 2] ^= 1;
  file
    ..writeAsBytesSync(bytes)
    ..setLastModifiedSync(modified);
}

void main() {
  group('installing a model bundle', () {
    test(
      'places every listed file under the manifest digest before the new server starts',
      () async {
        final host = ProvisioningHost();
        final bundle = ModelBundle('a');

        _expectSuccess(await host.deployBundle(bundle));

        expectVerified(host, bundle);
        expect(host.fetched.toSet(), {
          for (final path in bundle.files.keys) '${bundle.url}/$path',
        });
        final events = [
          for (final event in host.trace)
            if (event['event'] == 'fetch' ||
                event['event'] == 'up' && event['service'] == 'tentura')
              event['event'],
        ];
        expect(events.last, 'up');
        expect(events.where((event) => event == 'up'), hasLength(1));
        expect(host.runningServers.keys, ['tentura-green']);
        expect(host.mountedModel, host.modelDirectory(bundle).path);
      },
    );

    test('reads the manifest path and the source URL from .env', () async {
      final bundle = ModelBundle('a');
      final host = ProvisioningHost(
        envFile: '$_flag=true\nENCODER_SOURCE_URL=${bundle.url}\n',
      )..serve(bundle);
      host
        ..install(bundle, at: 'pinned/model.json')
        ..file('.env').writeAsStringSync(
          'ENCODER_MANIFEST=${host.deployDir}/pinned/model.json\n',
          mode: FileMode.append,
        );

      _expectSuccess(await host.deploy());

      expectVerified(host, bundle);
      expect(host.mountedModel, host.modelDirectory(bundle).path);
    });

    test('reads the manifest path from the deploy environment', () async {
      final host = ProvisioningHost();
      final bundle = ModelBundle('a');
      host
        ..serve(bundle)
        ..install(bundle, at: 'pinned/model.json');

      _expectSuccess(
        await host.deploy(
          env: {
            _flag: 'true',
            'ENCODER_MANIFEST': '${host.deployDir}/pinned/model.json',
            'ENCODER_SOURCE_URL': bundle.url,
          },
        ),
      );

      expectVerified(host, bundle);
    });

    // 077 would hide the files from the web user and 000 would let anyone
    // write them, unless the deploy sets the modes itself.
    for (final umask in ['077', '000']) {
      test(
        'lets the web user read the bundle and only the owner write it under umask $umask',
        () async {
          final host = ProvisioningHost();
          final bundle = ModelBundle('a');

          _expectSuccess(await host.deployBundle(bundle, umask: umask));

          final directory = host.modelDirectory(bundle);
          final entities = [
            directory,
            if (directory.existsSync()) ...directory.listSync(recursive: true),
          ];
          expect(
            entities.whereType<File>().length,
            greaterThanOrEqualTo(bundle.files.length),
          );
          for (final entity in entities) {
            final mode = entity.statSync().mode;
            final needed = entity is Directory ? 5 : 4; // r-x or r--
            final reason = '${entity.path}: ${mode.toRadixString(8)}';
            expect(mode & needed, needed, reason: reason);
            expect(mode & 18, 0, reason: reason); // group and other write
          }
        },
      );
    }
  });

  group(
    'a bundle that cannot be verified leaves the running release alone:',
    () {
      void refuses(
        String description, {
        String? names,
        ModelBundle Function()? bundle,
        void Function(ProvisioningHost host, ModelBundle bundle)? arrange,
        Map<String, String> env = const {},
        bool sourceUrl = true,
      }) => test(description, () async {
        final host = ProvisioningHost();
        final pinned = bundle?.call() ?? ModelBundle('a');
        host
          ..serve(pinned)
          ..install(pinned);
        arrange?.call(host, pinned);
        Map<String, String> publicState() => {
          for (final MapEntry(:key, :value) in treeOf(host.deployDir).entries)
            if (key == '.deploy-active' ||
                key == 'deploy.log' ||
                key.startsWith('web/'))
              key: value,
        };
        final before = publicState();
        expect(before, contains('.deploy-active'));

        final result = await host.deploy(
          env: {
            _flag: 'true',
            if (sourceUrl) 'ENCODER_SOURCE_URL': pinned.url,
            ...env,
          },
        );

        _expectFailure(result);
        expect(
          result.errors,
          names == null ? _namesAFileOf(pinned) : contains(names),
        );
        expect(host.startedServers, isEmpty);
        expect(
          host.retired.where(
            (container) => container.startsWith(ProvisioningHost.oldProject),
          ),
          isEmpty,
        );
        expect(host.runningServers.keys, [ProvisioningHost.oldProject]);
        expect(publicState(), before);
        expect(host.modelDirectory(pinned).existsSync(), isFalse);
      });

      // Only the size is wrong: a checksum alone would accept this file.
      refuses(
        'a file whose size differs from the manifest',
        names: ModelBundle.weights,
        bundle: () => ModelBundle(
          'a',
          describe: (entry) => entry['path'] == ModelBundle.weights
              ? {...entry, 'size': (entry['size']! as int) + 1}
              : entry,
        ),
      );
      refuses(
        'a file of the right size with another checksum',
        names: ModelBundle.tokenizer,
        arrange: (host, bundle) =>
            _tamper(host.servedFile(bundle, ModelBundle.tokenizer)),
      );
      refuses(
        'an unreachable source',
        env: _offline,
      );
      refuses(
        'a file the source does not have',
        names: ModelBundle.weights,
        arrange: (host, bundle) =>
            host.servedFile(bundle, ModelBundle.weights).deleteSync(),
      );
      refuses(
        'a missing manifest',
        names: 'encoder-manifest.json',
        arrange: (host, bundle) =>
            host.file('encoder-manifest.json').deleteSync(),
      );
      refuses(
        'no source URL when files must be fetched',
        names: 'ENCODER_SOURCE_URL',
        sourceUrl: false,
      );
      refuses(
        'an empty source URL when files must be fetched',
        names: 'ENCODER_SOURCE_URL',
        env: {'ENCODER_SOURCE_URL': ''},
      );
    },
  );

  group('a cached bundle', () {
    test('is used again without any download', () async {
      final host = ProvisioningHost();
      final bundle = ModelBundle('a');
      _expectSuccess(await host.deployBundle(bundle));
      host.clearTrace();

      // No source URL either: it is needed only for a fetch.
      _expectSuccess(
        await host.deployBundle(
          bundle,
          env: {..._offline, 'ENCODER_SOURCE_URL': ''},
        ),
      );

      expect(host.fetched, isEmpty);
      expect(host.runningServers.keys, ['tentura-blue']);
      expect(host.mountedModel, host.modelDirectory(bundle).path);
      expectVerified(host, bundle);
    });

    test('with one changed byte is fetched again', () async {
      final host = ProvisioningHost();
      final bundle = ModelBundle('a');
      _expectSuccess(await host.deployBundle(bundle));
      _tamper(
        File('${host.modelDirectory(bundle).path}/${ModelBundle.weights}'),
      );

      _expectSuccess(await host.deployBundle(bundle));

      expectVerified(host, bundle);
      expect(host.mountedModel, host.modelDirectory(bundle).path);
    });

    test('with one changed byte stops the deploy while offline', () async {
      final host = ProvisioningHost();
      final bundle = ModelBundle('a');
      _expectSuccess(await host.deployBundle(bundle));
      final running = host.runningServers;
      _tamper(
        File('${host.modelDirectory(bundle).path}/${ModelBundle.weights}'),
      );
      host.clearTrace();

      final result = await host.deployBundle(bundle, env: _offline);

      _expectFailure(result);
      expect(result.errors, _namesAFileOf(bundle));
      expect(host.startedServers, isEmpty);
      expect(host.runningServers, running);
    });
  });

  test(
    'a deploy terminated during a download publishes nothing, and the next one recovers',
    () async {
      final host = ProvisioningHost();
      final bundle = ModelBundle('a');
      final directory = host.modelDirectory(bundle);
      host
        ..serve(bundle)
        ..install(bundle);
      final env = {_flag: 'true', 'ENCODER_SOURCE_URL': bundle.url};

      final interrupted = await host.deploy(
        env: {
          ...env,
          'PROVISIONING_FETCH': 'block',
          'PROVISIONING_BLOCK_PATH': ModelBundle.weights,
        },
        whileRunning: (deploy) async {
          final blocked = File('${host.root.path}/fetch-blocked');
          var running = true;
          unawaited(deploy.exitCode.whenComplete(() => running = false));
          for (var i = 0; i < 400 && running && !blocked.existsSync(); i++) {
            await Future<void>.delayed(const Duration(milliseconds: 50));
          }
          expect(blocked.existsSync(), isTrue, reason: 'no download started');
          expect(directory.existsSync(), isFalse, reason: 'published early');
          expect(deploy.kill(), isTrue);
          // Bash may first wait for its child, so let the download go on.
          await Future<void>.delayed(const Duration(seconds: 1));
          File('${host.root.path}/fetch-release').createSync();
        },
      );

      _expectFailure(interrupted);
      expect(directory.existsSync(), isFalse);
      expect(host.startedServers, isEmpty);
      expect(host.runningServers.keys, [ProvisioningHost.oldProject]);

      _expectSuccess(await host.deploy(env: env));
      expectVerified(host, bundle);

      final undisturbed = ProvisioningHost();
      _expectSuccess(await undisturbed.deployBundle(bundle));
      expect(
        treeOf(host.deployDir).keys.toSet(),
        treeOf(undisturbed.deployDir).keys.toSet(),
        reason: 'the interrupted deploy left something behind',
      );
    },
  );

  group('the configuration of an enabled release', () {
    const operatorService =
        'services:\n'
        '  tentura:\n'
        '    volumes:\n'
        '      - ./operator-data:/srv/operator:ro\n'
        '    environment:\n'
        '      OPERATOR_SETTING: kept\n';
    for (final (source, env, envFile, override) in [
      ('the deploy environment', {_flag: 'true'}, '', operatorService),
      ('.env', <String, String>{}, '$_flag=true\n', operatorService),
      (
        'compose.override.yaml',
        <String, String>{},
        '',
        "$operatorService      $_flag: 'true'\n",
      ),
    ]) {
      test(
        'mounts one read-only bundle into the server alone when the flag comes from $source',
        () async {
          final bundle = ModelBundle('a');
          final host =
              ProvisioningHost(
                  envFile: '${envFile}ENCODER_SOURCE_URL=${bundle.url}\n',
                  override: override,
                )
                ..serve(bundle)
                ..install(bundle);

          _expectSuccess(
            await host.deploy(
              env: {...env, 'ENCODER_SOURCE_URL': bundle.url},
            ),
          );

          final config = host.activeConfig();
          final services = (config['services']! as Json).cast<String, Json>();
          // What the server was started with, and what a restart would use.
          for (final server in [
            host.startedServers.single,
            services['tentura']!,
          ]) {
            expect(modelMounts(server), hasLength(1));
            final mount = modelMounts(server).single;
            expect(mount['type'], 'bind');
            expect(mount['source'], host.modelDirectory(bundle).path);
            expect(mount['target'], modelMount);
            expect(mount['read_only'], isTrue);
            expect(
              environmentOf(server),
              allOf(
                containsPair(_flag, 'true'),
                containsPair('TENTURA_ENCODER_DIR', modelMount),
                containsPair('OPERATOR_SETTING', 'kept'),
              ),
            );
            expect(
              mountsOf(
                server,
              ).map((mount) => (mount['source'], mount['target'])),
              contains(('${host.deployDir}/operator-data', '/srv/operator')),
            );
          }

          final models = '${host.deployDir}/models';
          for (final MapEntry(key: name, value: service) in services.entries) {
            expect(
              environmentOf(service).keys,
              isNot(contains('ENCODER_SOURCE_URL')),
              reason: name,
            );
            if (name == 'tentura') continue;
            expect(modelMounts(service), isEmpty, reason: name);
            for (final mount in mountsOf(service)) {
              // Nor any parent directory: that would expose them too.
              expect(
                '$models/'.startsWith('${mount['source']}/'),
                isFalse,
                reason: '$name mounts ${mount['source']}',
              );
            }
          }
          expect(jsonEncode(config), isNot(contains(bundle.url)));
          for (final public in ['web', 'landing']) {
            expect(
              treeOf('${host.deployDir}/$public').values,
              isNot(
                anyElement(
                  isIn([
                    for (final file in bundle.files.values) digestOf(file),
                  ]),
                ),
              ),
              reason: 'model file in the $public root',
            );
          }
        },
      );
    }
  });

  group('a disabled release', () {
    for (final (description, envFile, override, served) in [
      ('the flag unset', '', 'services: {}\n', null),
      ('the flag false in .env', '$_flag=false\n', 'services: {}\n', 'false'),
      (
        'an operator override that turns off the flag of .env',
        '$_flag=true\n',
        "services:\n  tentura:\n    environment:\n      $_flag: 'false'\n",
        'false',
      ),
    ]) {
      test('needs no model assets with $description', () async {
        final host = ProvisioningHost(envFile: envFile, override: override);

        _expectSuccess(await host.deploy());

        expect(host.fetched, isEmpty);
        expect(Directory('${host.deployDir}/models').existsSync(), isFalse);
        final config = host.activeConfig();
        final services = (config['services']! as Json).cast<String, Json>();
        for (final service in [
          host.startedServers.single,
          ...services.values,
        ]) {
          expect(modelMounts(service), isEmpty);
        }
        for (final server in [
          host.startedServers.single,
          services['tentura']!,
        ]) {
          expect(environmentOf(server)[_flag], served);
        }
        expect(
          host.file('deploy.log').readAsStringSync(),
          'previous deployment record\n'
          'commit=$commit image=$serverImageDigest '
          'web_sha256=${host.archiveDigest}\n',
        );
      });
    }

    test('keeps the bundles of earlier releases', () async {
      final host = ProvisioningHost();
      final (a, b) = (ModelBundle('a'), ModelBundle('b'));
      _expectSuccess(await host.deployBundle(a));
      _expectSuccess(await host.deployBundle(b));

      _expectSuccess(await host.deploy(env: {_flag: 'false'}));

      expect(host.mountedModel, isNull);
      expectVerified(host, a);
      expectVerified(host, b);
    });

    // PyYAML and a full deploy per case: not for the CI server container.
    test('still passes the checks of the blue-green rollback', () {
      final result = Process.runSync('timeout', [
        '--kill-after=5s',
        '240s',
        'bash',
        artifact('scripts/test_deploy_build_first_rollback.sh').path,
      ]);
      expect(
        result.exitCode,
        0,
        reason: '${result.stdout}\n${result.stderr}',
      );
      expect(result.stdout, contains('OK [success]: successful deployment'));
    }, tags: ['toolchain']);

    test('of the local development stack has no model mount', () {
      final directory = Directory.systemTemp.createTempSync('compose-dev-');
      addTearDown(() => directory.deleteSync(recursive: true));
      artifact(
        'compose.dev.yaml',
      ).copySync('${directory.path}/compose.dev.yaml');
      final config = composeConfig(
        ['compose.dev.yaml'],
        project: 'tentura',
        directory: directory.path,
      );
      final services = (config['services']! as Json).cast<String, Json>();
      expect(services, contains('hasura'));
      expect(services.values.expand(modelMounts), isEmpty);
    });
  });

  test('the deploy log names the model of an enabled release', () async {
    final host = ProvisioningHost();
    final bundle = ModelBundle('a');

    _expectSuccess(await host.deployBundle(bundle));

    expect(
      host.file('deploy.log').readAsStringSync(),
      'previous deployment record\n'
      'commit=$commit image=$serverImageDigest '
      'web_sha256=${host.archiveDigest} model_sha256=${bundle.digest}\n',
    );
  });

  group('replacing only the model', () {
    test(
      'keeps the previous model serving when the candidate is unhealthy',
      () async {
        final host = ProvisioningHost();
        final (a, b) = (ModelBundle('a'), ModelBundle('b'));
        _expectSuccess(await host.deployBundle(a));
        expectVerified(host, a);
        final running = host.runningServers;
        final slot = host.file('.deploy-slots/${host.activeProject}.yaml');
        final overlay = slot.readAsStringSync();
        final files = treeOf(host.modelDirectory(a).path);
        host.clearTrace();

        _expectFailure(await host.deployBundle(b, env: _unhealthy));

        // It failed at the health check of a server that mounts the new model.
        expect(
          modelMounts(host.startedServers.single).single['source'],
          host.modelDirectory(b).path,
        );
        expect(host.trace.map((event) => event['event']), contains('health'));
        // The old server still runs, and rollback removed the candidate.
        expect(host.runningServers, running);
        expect(host.mountedModel, host.modelDirectory(a).path);
        expect(slot.readAsStringSync(), overlay);
        expect(treeOf(host.modelDirectory(a).path), files);
      },
    );

    test('takes effect, and rolls back without a download', () async {
      final host = ProvisioningHost();
      final (a, b) = (ModelBundle('a'), ModelBundle('b'));
      _expectSuccess(await host.deployBundle(a));
      _expectSuccess(await host.deployBundle(b));
      expect(host.mountedModel, host.modelDirectory(b).path);
      host.clearTrace();

      _expectSuccess(await host.deployBundle(a, env: _offline));

      expect(host.fetched, isEmpty);
      expect(host.mountedModel, host.modelDirectory(a).path);
      expectVerified(host, a);
    });
  });

  test(
    'only the bundles of the active and the previous successful release are retained',
    () async {
      final host = ProvisioningHost();
      final bundles = [
        for (final name in ['a', 'b', 'c', 'd']) ModelBundle(name),
      ];
      final [a, b, c, d] = bundles;
      Set<String> kept() => {
        for (final entity in Directory('${host.deployDir}/models').listSync())
          entity.uri.pathSegments.lastWhere((segment) => segment.isNotEmpty),
      };

      for (final bundle in [a, b, c]) {
        _expectSuccess(await host.deployBundle(bundle));
      }
      expectVerified(host, b);
      expectVerified(host, c);
      // Nothing else in models/ either, such as a staging directory.
      expect(kept(), {b.digest, c.digest});

      _expectFailure(await host.deployBundle(d, env: _unhealthy));
      expect(host.mountedModel, host.modelDirectory(c).path);
      expectVerified(host, b);
      expectVerified(host, c);

      // The failed attempt was never a release: c is what to roll back to.
      _expectSuccess(await host.deployBundle(d));
      expect(kept(), {c.digest, d.digest});
      expectVerified(host, c);
      expectVerified(host, d);
    },
  );

  group('the offline provisioning probe', () {
    for (final marked in [false, true]) {
      test(
        marked
            ? 'refuses a marked directory that stands in for the live one'
            : 'refuses a directory that is not marked as disposable',
        () async {
          final checkout = _ProbeCheckout();
          final target = Directory('${checkout.root.path}/target')
            ..createSync();
          File('${target.path}/.env').writeAsStringSync('untouched\n');
          if (marked) {
            File('${target.path}/$sentinel').createSync();
            // Marking the real live directory is out of the question, so the
            // copied scripts take this target for it.
            checkout.replaceInScripts(liveDirectory, target.path);
          }
          checkout.recordDeployCalls();
          final before = treeOf(target.path);

          final result = await checkout.run([target.path]);

          _expectFailure(result);
          expect(checkout.calls, isEmpty);
          expect(treeOf(target.path), before);
        },
      );
    }

    test('refuses $liveDirectory', () async {
      expect(
        FileSystemEntity.typeSync(liveDirectory),
        FileSystemEntityType.notFound,
        reason: 'this suite must not run on a deployment host',
      );
      final checkout = _ProbeCheckout()..recordDeployCalls();

      _expectFailure(await checkout.run([liveDirectory]));

      expect(checkout.calls, isEmpty);
      expect(
        FileSystemEntity.typeSync(liveDirectory),
        FileSystemEntityType.notFound,
      );
    });

    test('fetches only from hosts ending in .invalid', () async {
      const urls = [
        'https://models.example.com/tokenizer.json',
        'https://fixture.invalid.example.com/tokenizer.json',
        'https://notinvalid/tokenizer.json',
      ];
      final host = ProvisioningHost();
      final bundle = ModelBundle('a');
      host.serve(bundle);
      ProcessResult fetch(String url) => Process.runSync(
        '${host.root.path}/bin/curl',
        ['-sS', url],
        environment: {
          'PROVISIONING_ROOT': host.root.path,
          'DEPLOY_DIR': host.deployDir,
        },
      );
      final served = fetch('${bundle.url}/${ModelBundle.tokenizer}');
      expect(served.exitCode, 0, reason: '${served.stderr}');
      expect(
        served.stdout,
        utf8.decode(bundle.files[ModelBundle.tokenizer]!),
      );
      for (final url in urls) {
        expect(fetch(url).exitCode, isNot(0), reason: url);
      }

      // The same requests from inside the probe, in place of a deploy. Without
      // --fail a double that ignores the host answers 404 and exits 0. That
      // the probe can fetch at all is shown by its run with the real deploy.sh.
      final checkout = _ProbeCheckout();
      final answers = File('${checkout.root.path}/answers');
      writeExecutable('${checkout.path}/deploy.sh', '''
#!/bin/bash
for url in ${urls.join(' ')}; do
  status=0
  curl -sS "\$url" >/dev/null 2>&1 || status=\$?
  echo "\$status \$url" >> '${answers.path}'
done
exit 1
''');

      _expectFailure(await checkout.run([checkout.markedRoot()]));

      expect(answers.existsSync(), isTrue, reason: 'the probe ran no deploy');
      final lines = answers.readAsLinesSync();
      expect({for (final line in lines) line.split(' ').last}, urls.toSet());
      expect(lines.where((line) => line.startsWith('0 ')), isEmpty);
      expect(checkout.calls.where((call) => call.startsWith('curl')), isEmpty);
    });

    test(
      'passes with the real deploy script and fails with a broken one',
      () async {
        const breakages = {
          'every failure is reported as a success': 'exit 0',
          'bundles are unreadable for the web user':
              r'chmod -R go-rwx "$DEPLOY_DIR/models" 2>/dev/null; exit $status',
          'staged files are damaged':
              r'find "$DEPLOY_DIR/models" -type f -exec chmod u+w {} + '
              r'-exec sh -c "for f; do printf x >> \"\$f\"; done" sh {} + '
              r'2>/dev/null; exit $status',
        };
        final sound = _ProbeCheckout();
        final broken = {
          for (final MapEntry(:key, :value) in breakages.entries)
            key: _ProbeCheckout()..breakDeploy(value),
        };
        final results = await Future.wait([
          for (final checkout in [sound, ...broken.values])
            checkout.run([checkout.markedRoot()]),
        ]);

        _expectSuccess(results.first);
        for (final (i, description) in broken.keys.indexed) {
          expect(
            results[i + 1].exitCode,
            isNot(0),
            reason: '$description\n${results[i + 1]}',
          );
        }
        for (final checkout in [sound, ...broken.values]) {
          // Real tools may only read Compose files.
          expect(
            checkout.calls.where(
              (call) => !RegExp(
                r'^docker compose (.* )?(config|version)( |$)',
              ).hasMatch(call),
            ),
            isEmpty,
          );
        }
      },
    );
  });

  test(
    'the deploy action puts the committed manifest on the host before it deploys',
    () {
      final action =
          loadYaml(artifact(_deployAction).readAsStringSync()) as Map;
      final steps = (action['runs'] as Map)['steps'] as List;
      final root = Directory.systemTemp.createTempSync('deploy-action-');
      addTearDown(() => root.deleteSync(recursive: true));
      final runner = '${root.path}/checkout';
      final host = '${root.path}/host';
      void copy(String path) {
        final target = File('$runner/$path')..createSync(recursive: true);
        artifact(path).copySync(target.path);
      }

      [
        'compose.prod.yaml',
        'Caddyfile',
        'hasura/metadata.json',
        'scripts/hasura_apply_metadata.sh',
        committedManifest,
      ].forEach(copy);
      File('$runner/web.tar.gz').writeAsStringSync('archive');
      // Stands in for deploy.sh. The action itself has to copy it to the host
      // and start it there. It keeps the manifest that the host has at that
      // moment, wherever else the runner may have one.
      writeExecutable(
        '$runner/deploy.sh',
        '#!/bin/bash\n'
            "echo \"\$0\" >> '${root.path}/deploys'\n"
            "cp '$host$liveDirectory/encoder-manifest.json' "
            "'${root.path}/seen-manifest'\n",
      );
      Directory('$host/tmp').createSync(recursive: true);
      Directory('$host$liveDirectory').createSync(recursive: true);
      // Remote paths are redirected into a directory; no connection is made.
      writeExecutable('${root.path}/bin/ssh', _remoteDouble('ssh', host));
      writeExecutable('${root.path}/bin/scp', _remoteDouble('scp', host));

      const values = {
        'inputs.archive-name': 'web.tar.gz',
        'inputs.landing-archive-name': '',
        'env.VPS_HOST': 'vps.fixture.invalid',
        'github.sha': commit,
      };
      String expand(Object? text) => '$text'.replaceAllMapped(
        RegExp(r'\$\{\{\s*(.*?)\s*\}\}'),
        (match) =>
            values[match[1]] ?? fail('unknown workflow expression ${match[0]}'),
      );
      for (final step in steps.cast<Map<Object?, Object?>>()) {
        final result = Process.runSync(
          'bash',
          ['-c', expand(step['run'])],
          workingDirectory: runner,
          includeParentEnvironment: false,
          environment: {
            'PATH': '${root.path}/bin:$hostPath',
            'HOME': root.path,
            for (final MapEntry(:key, :value)
                in ((step['env'] as Map?) ?? const {}).entries)
              '$key': expand(value),
          },
        );
        // The stand-in fails when it finds no manifest; asserted below.
        if (File('${root.path}/deploys').existsSync()) break;
        expect(result.exitCode, 0, reason: '${step['name']}: ${result.stderr}');
      }

      final deploys = File('${root.path}/deploys');
      expect(deploys.existsSync(), isTrue, reason: 'deploy.sh was not run');
      expect(deploys.readAsLinesSync(), ['$host$liveDirectory/deploy.sh']);
      final seen = File('${root.path}/seen-manifest');
      expect(seen.existsSync(), isTrue, reason: 'no manifest on the host');
      expect(
        seen.readAsBytesSync(),
        artifact(committedManifest).readAsBytesSync(),
      );
    },
  );
}

String _remoteDouble(String command, String host) =>
    '''
#!/usr/bin/python3 -I
import re, shutil, subprocess, sys
args, words = iter(sys.argv[1:]), []
for arg in args:
    if arg in ('-i', '-o', '-P', '-p'):
        next(args)
    elif not arg.startswith('-'):
        words.append(arg)
def local(text):
    # In one pass: the replacement may itself be below /tmp.
    return re.sub('$liveDirectory|/tmp/', lambda match: '$host' + match[0], text)
if '$command' == 'ssh':
    destination, words = words[0], words[1:]
else:
    destination, _, target = words.pop().partition(':')
if not destination.endswith('@vps.fixture.invalid'):
    sys.exit('refusing to connect to ' + destination)
if '$command' == 'ssh':
    sys.exit(subprocess.run(['bash', '-c', local(' '.join(words))]).returncode)
for word in words:
    shutil.copy(word, local(target))
''';

/// The probe in a copy of the files it may use, so a test can replace
/// deploy.sh.
///
/// The probe has to put doubles of its own in front of PATH for every
/// deploy.sh it runs, as [ProvisioningHost] does with [commandDoubles]. What
/// it inherits here stands for the tools of the real host: they log each call
/// and answer nothing but `docker compose config` and `version`, which only
/// read files. So a call that gets past the doubles is seen, and does nothing.
class _ProbeCheckout {
  _ProbeCheckout() {
    addTearDown(() {
      Process.runSync('chmod', ['-R', 'u+rwX', root.path]);
      root.deleteSync(recursive: true);
    });
    final files = [
      _probe,
      commandDoubles,
      'deploy.sh',
      'compose.prod.yaml',
      'compose.dev.yaml',
      'Caddyfile',
      'scripts/hasura_apply_metadata.sh',
      'scripts/statement_search/model_manifest.py',
      _deployAction,
      committedManifest,
    ];
    expect(
      File('${repo.path}/$_probe').existsSync(),
      isTrue,
      reason: 'there is no offline provisioning probe at $_probe',
    );
    for (final name in files) {
      final target = File('$path/$name')..createSync(recursive: true);
      artifact(name).copySync(target.path);
    }
    Directory('${root.path}/tmp').createSync();
    final docker = executable('docker');
    writeExecutable('${root.path}/bin/docker', '''
#!/bin/bash
echo "docker \$*" >> '${_log.path}'
case " \$* " in
  *' config '*|*' version '*) exec '$docker' "\$@" ;;
esac
exit 97
''');
    writeExecutable('${root.path}/bin/curl', '''
#!/bin/bash
echo "curl \$*" >> '${_log.path}'
exit 97
''');
  }

  final Directory root = Directory(
    Directory.systemTemp
        .createTempSync('tentura-probe-')
        .resolveSymbolicLinksSync(),
  );
  late final String path = '${root.path}/checkout';
  late final File _log = File('${root.path}/calls');

  List<String> get calls =>
      _log.existsSync() ? _log.readAsLinesSync() : const [];

  String markedRoot() {
    final directory = Directory('${root.path}/marked')..createSync();
    File('${directory.path}/$sentinel').createSync();
    return directory.path;
  }

  void replaceInScripts(String from, String to) {
    for (final entity in Directory('$path/scripts').listSync(recursive: true)) {
      if (entity is File) {
        entity.writeAsStringSync(
          entity.readAsStringSync().replaceAll(from, to),
        );
      }
    }
  }

  void recordDeployCalls() => writeExecutable(
    '$path/deploy.sh',
    "#!/bin/bash\necho \"deploy.sh \$*\" >> '${_log.path}'\nexit 1\n",
  );

  /// Runs the real script, then [after] with its exit code in `status`.
  void breakDeploy(String after) {
    final real = File('$path/deploy.sh').copySync('${root.path}/deploy.sh');
    writeExecutable('$path/deploy.sh', '''
#!/bin/bash
bash '${real.path}' "\$@" & pid=\$!
trap 'kill -TERM "\$pid"' TERM
wait "\$pid"; status=\$?
while kill -0 "\$pid" 2>/dev/null; do wait "\$pid"; status=\$?; done
$after
''');
  }

  Future<DeployResult> run(List<String> arguments) async {
    const limit = 240;
    final result = await Process.run(
      'timeout',
      ['--kill-after=5s', '${limit}s', 'bash', '$path/$_probe', ...arguments],
      workingDirectory: root.path,
      includeParentEnvironment: false,
      environment: {
        'PATH': '${root.path}/bin:$hostPath',
        'HOME': Platform.environment['HOME'] ?? root.path,
        'TMPDIR': '${root.path}/tmp',
        'LC_ALL': 'C',
      },
    );
    expect(
      result.exitCode,
      isNot(anyOf(124, 137)),
      reason: 'the probe did not finish in $limit s: ${result.stdout}',
    );
    return DeployResult(
      result.exitCode,
      '${result.stdout}',
      '${result.stderr}',
    );
  }
}
