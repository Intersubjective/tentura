@Tags(['repo-files'])
library;

// Match the other CI workflow tests' use of the transitively supplied parser.
// ignore_for_file: depend_on_referenced_packages

import 'dart:io';

import 'package:test/test.dart';
import 'package:yaml/yaml.dart';

final _root = Directory.current.parent.parent;
const _builder = 'ghcr.io/intersubjective/tentura-builder';
const _sha = r'${{ github.sha }}';
const _recipeHash = r"${{ hashFiles('Dockerfile.builder') }}";
const _fullRecipeHash =
    r"${{ hashFiles('Dockerfile.builder', '.dockerignore', 'scripts/flutter_patches/**') }}";
const _buildStep = 'Build dev web in builder container';
const _cacheKey =
    r'web-build-${{ needs.changes.outputs.web_key }}-${{ github.run_id }}';

YamlMap _workflow(String file) =>
    loadYaml(File('${_root.path}/.github/workflows/$file').readAsStringSync())
        as YamlMap;

YamlMap _job(YamlMap workflow, String id) =>
    (workflow['jobs'] as YamlMap)[id] as YamlMap;

List<YamlMap> _steps(YamlMap job) => (job['steps'] as YamlList).cast<YamlMap>();

String _canonical(String value) => value
    .replaceAll(RegExp(r'\$\{\{\s*env\.BUILDER_IMAGE\s*\}\}'), _builder)
    .replaceAll(RegExp(r'\$\{BUILDER_IMAGE\}|\$BUILDER_IMAGE\b'), _builder)
    .replaceAll(RegExp(r'\$\{\{\s*github\.sha\s*\}\}'), _sha)
    .replaceAll(RegExp(r'\$\{GITHUB_SHA\}|\$GITHUB_SHA\b'), _sha)
    .replaceAll(
      RegExp(
        r'''\$\{\{\s*hashFiles\(\s*['"]Dockerfile\.builder['"]\s*\)\s*\}\}''',
      ),
      _recipeHash,
    );

// Read the image argument, not an occurrence in a comment, volume, --env
// value or the container's own script. This is deliberately not a shell
// interpreter: unfamiliar docker syntax must be reviewed, not silently allowed.
String _shell(String run) => _canonical(run).replaceAll('\\\n', ' ');

Iterable<({String verb, String image, int start, int end})> _dockerImages(
  String shell,
) sync* {
  final commands = RegExp(
    r'(?:^|&&|\|\||;)[ \t]*(?:(?:if|then|elif|while|until|do|command|exec|sudo)[ \t]+)*'
    r'docker[ \t]+(pull|run)[ \t]+',
    multiLine: true,
  );
  final byStart = {
    for (final match in commands.allMatches(shell))
      match.start + match[0]!.lastIndexOf('docker'): match,
  };
  final token = RegExp(r'''(?:\$\{\{[^}]+\}\}|"[^"]*"|'[^']*'|[^\s"';&|])+''');
  const takesValue = {
    '-e',
    '-v',
    '-w',
    '-u',
    '--env',
    '--env-file',
    '--volume',
    '--workdir',
    '--user',
    '--pull',
    '--platform',
    '--entrypoint',
    '--name',
    '--mount',
  };
  const switches = {
    '--rm',
    '-i',
    '-t',
    '-it',
    '--interactive',
    '--tty',
    '-q',
    '--quiet',
  };
  for (final docker in RegExp(r'\bdocker\b').allMatches(shell)) {
    final command = byStart[docker.start];
    if (command == null) {
      throw const FormatException('Unrecognized Docker invocation');
    }
    final end = shell.indexOf('\n', command.end);
    final line = shell.substring(command.end, end < 0 ? null : end);
    final args = token.allMatches(line).iterator;
    RegExpMatch? image;
    var consumed = 0;
    var optionsEnded = false;
    while (args.moveNext()) {
      final arg = args.current;
      if (line.substring(consumed, arg.start).trim().isNotEmpty) break;
      consumed = arg.end;
      final text = arg[0]!;
      if (optionsEnded || !text.startsWith('-')) {
        image = arg;
        break;
      }
      if (text == '--') {
        optionsEnded = true;
      } else if (takesValue.contains(text)) {
        if (!args.moveNext() ||
            line.substring(consumed, args.current.start).trim().isNotEmpty) {
          break;
        }
        consumed = args.current.end;
      } else if (!switches.contains(text) &&
          !(text.contains('=') && takesValue.contains(text.split('=').first))) {
        break;
      }
    }
    if (image == null) {
      throw const FormatException('Cannot identify the Docker image');
    }
    yield (
      verb: command[1]!,
      image: image[0]!.replaceAll(RegExp(r'''^['"]|['"]$'''), ''),
      start: command.end + image.start,
      end: command.end + image.end,
    );
  }
}

Iterable<YamlMap> _publishSteps(YamlMap job) sync* {
  if (job['steps'] == null) return;
  final steps = _steps(job);
  for (final (index, step) in steps.indexed) {
    final withArgs = step['with'] as YamlMap?;
    if (!'${step['uses']}'.startsWith('docker/build-push-action@') ||
        withArgs?['file'] != 'Dockerfile.builder' ||
        withArgs?['push'] != true) {
      continue;
    }
    // The default Git context builds the triggering ref. A path context has
    // to use a checkout of this run's commit, not e.g. an explicit main ref.
    final checkouts = steps
        .take(index)
        .where(
          (s) => '${s['uses']}'.startsWith('actions/checkout@'),
        );
    if (withArgs?['context'] == null ||
        (withArgs?['context'] == '.' &&
            checkouts.isNotEmpty &&
            switch ((checkouts.last['with'] as YamlMap?)?['ref']) {
              null => true,
              final String ref => _canonical(ref) == _sha,
              _ => false,
            })) {
      yield step;
    }
  }
}

Set<String> _publishedTags(YamlMap step) =>
    RegExp(
          r'(?:\$\{\{[^}]+\}\}|[^,\n])+',
        )
        .allMatches(
          _canonical((step['with'] as YamlMap)['tags'] as String? ?? ''),
        )
        .map((match) => match[0]!.trim())
        .toSet();

// An earlier step can gate the build on publication without a pipeline job
// dependency. Polling a pull of the exact SHA tag exits only once the registry
// serves that image. A single pull, a skipped step, or polling a branch tag
// does not demonstrate that the step waits for this run's builder.
bool _waitsForCommitBuilder(Iterable<YamlMap> earlierSteps, String image) {
  if (image != '$_builder:$_sha') return false;
  final ref = RegExp.escape(image);
  final wait = RegExp(
    r'^(?:set -euo pipefail\s*\n\s*)?until[ \t]+docker[ \t]+pull[ \t]+'
    '(?:"$ref"|$ref)'
    r'(?:[ \t]*;|[ \t]*\n)\s*do\s+sleep[ \t]+[1-9][0-9]*'
    r'(?:[ \t]*;|[ \t]*\n)\s*done$',
  );
  return earlierSteps.any(
    (step) =>
        step['if'] == null &&
        (step['continue-on-error'] ?? false) == false &&
        wait.hasMatch(_shell(step['run'] as String? ?? '').trim()),
  );
}

String? _builderProblem(YamlMap pipeline, {YamlMap? publisher}) {
  final web = _job(pipeline, 'build-web');
  final steps = _steps(web);
  final build = steps.singleWhere((step) => step['name'] == _buildStep);
  final images = <String>{};
  final buildRuns = <String>[];
  var extraBuilderReference = false;
  for (final step in steps) {
    final shell = _shell(step['run'] as String? ?? '');
    try {
      final commands = _dockerImages(shell).toList();
      for (final command in commands) {
        images.add(command.image);
        if (identical(step, build) && command.verb == 'run') {
          buildRuns.add(command.image);
        }
      }
      // Check aliases, action inputs, shell assignments, etc., not just the
      // commands that the argument scanner already accounted for.
      var otherText = shell;
      for (final command in commands.reversed) {
        otherText = otherText.replaceRange(command.start, command.end, ' ');
      }
      final otherFields = step.entries.where((entry) => entry.key != 'run');
      extraBuilderReference =
          extraBuilderReference ||
          otherText.contains(_builder) ||
          _canonical('$otherFields').contains(_builder);
    } on FormatException catch (error) {
      return '${step['name']}: ${error.message}';
    }
  }
  if (buildRuns.length != 1) return 'Expected one docker run for the web build';
  final image = buildRuns.single;
  if (images.length != 1) return 'Web build can use multiple images: $images';
  if (image.startsWith('$_builder@sha256:') &&
      RegExp(
        r'^[0-9a-fA-F]{64}$',
      ).hasMatch(image.substring('$_builder@sha256:'.length))) {
    if (extraBuilderReference) {
      return 'Found another builder reference outside the pinned image arguments';
    }
    return null;
  }

  final needs = switch (web['needs']) {
    final String job => [job],
    final YamlList jobs => jobs.cast<String>(),
    _ => const <String>[],
  };
  final jobs = pipeline['jobs'] as YamlMap;
  for (final id in needs) {
    final dependency = jobs[id] as YamlMap?;
    if (dependency == null) continue;
    for (final push in _publishSteps(dependency)) {
      // A required job can publish and pass its digest for this commit. Merely
      // naming a job in needs is not evidence that it published this image.
      if (_publishedTags(push).any((tag) => tag.startsWith('$_builder:')) &&
          push['id'] != null) {
        final outputs = dependency['outputs'] as YamlMap? ?? const {};
        for (final output in outputs.entries) {
          String compact(String value) => value.replaceAll(RegExp(r'\s+'), '');
          final digest =
              r'${{steps.'
              '${push['id']}.outputs.digest}}';
          final pin =
              '$_builder@'
              r'${{needs.'
              '$id.outputs.${output.key}}}';
          if (compact('${output.value}') == digest && compact(image) == pin) {
            return null;
          }
        }
      }
    }
  }

  if (_waitsForCommitBuilder(
    steps.takeWhile((step) => !identical(step, build)),
    image,
  )) {
    return null;
  }

  final commitTag =
      image == '$_builder:$_sha' ||
      image == '$_builder:$_recipeHash' ||
      image == '$_builder:$_fullRecipeHash';
  if (!commitTag) {
    return 'Web build uses $image without a digest or a same-commit builder pin';
  }
  final externalJobs = publisher?['jobs'] as YamlMap?;
  final publishingJobs = [
    for (final id in needs)
      if (jobs[id] case final YamlMap job) job,
    ...?externalJobs?.values.whereType<YamlMap>(),
  ];
  if (!publishingJobs
      .expand(_publishSteps)
      .any((push) => _publishedTags(push).contains(image))) {
    return 'No builder publisher pushes the web build tag $image from Dockerfile.builder';
  }
  return null;
}

List<String> _archiveProblems(YamlMap pipeline) {
  final steps = _steps(_job(pipeline, 'build-web'));
  final buildIndex = steps.indexWhere((step) => step['name'] == _buildStep);
  final cacheIndex = steps.indexWhere(
    (step) => step['name'] == 'Cache web build for deploy',
  );
  final cache = cacheIndex < 0 ? null : steps[cacheIndex];
  final stepText = _shell(steps.join('\n'));
  return [
    if (stepText.contains('$_builder:latest')) 'Web steps reference :latest',
    if (RegExp(r'\|\|\s*(?:command\s+)?docker\s+pull\b').hasMatch(stepText))
      'Web steps can fall back to docker pull',
    if (buildIndex < 0 || cacheIndex <= buildIndex)
      'Web cache save must follow the builder run',
    if (!'${cache?['uses']}'.startsWith('actions/cache/save@') ||
        (cache?['with'] as YamlMap?)?['key'] != _cacheKey)
      'Missing web cache save with the deploy key',
    if (RegExp(r'\b(?:always|failure)\s*\(').hasMatch('${cache?['if'] ?? ''}'))
      'Web cache save can run after a failed build',
    if (buildIndex >= 0 &&
        (steps[buildIndex]['continue-on-error'] ?? false) != false)
      'Builder failure is ignored',
  ];
}

YamlMap _webFixture(
  String image, {
  String extra = '',
  String beforeBuild = '',
  String buildPrefix = '',
  String fallback = '',
  bool cacheFirst = false,
  String? cacheIf,
}) {
  final cache =
      '''
      - name: Cache web build for deploy
        uses: actions/cache/save@v5
        with:
          key: $_cacheKey
${cacheIf == null ? '' : '        if: $cacheIf\n'}''';
  return loadYaml('''
jobs:
  build-web:
    steps:
${cacheFirst ? cache : ''}$beforeBuild      - name: $_buildStep
        run: |
          ${buildPrefix}docker run --rm $image bash -c "flutter build web"$fallback
$extra${cacheFirst ? '' : cache}''')
      as YamlMap;
}

void main() {
  test('web build uses only a builder pinned to its recipe or commit', () {
    expect(
      _builderProblem(
        _workflow('pipeline.yml'),
        publisher: _workflow('builder-image.yml'),
      ),
      isNull,
    );
  });

  test(
    'missing builder cannot fall back or cache an unsuccessful web build',
    () {
      expect(_archiveProblems(_workflow('pipeline.yml')), isEmpty);
    },
  );

  test(
    'web cache keys include the builder recipe and deploy restores by that key',
    () {
      final inputs = Process.runSync('python3', [
        'scripts/ci_changes.py',
        '--ci-inputs',
      ], workingDirectory: _root.path);
      expect(inputs.exitCode, 0, reason: '${inputs.stderr}');
      expect(
        (inputs.stdout as String).split('\n'),
        containsAll([
          'Dockerfile.builder',
          '.dockerignore',
          'scripts/flutter_patches',
        ]),
      );
      final pipeline = _workflow('pipeline.yml');
      final changes = _job(pipeline, 'changes');
      final keys = _steps(changes).singleWhere(
        (step) => step['name'] == 'Content keys for the deployable artifacts',
      );
      final script = (keys['run'] as String).replaceAll('\\\n', ' ');
      expect(
        script,
        contains(
          'mapfile -t recipe < <(python3 scripts/ci_changes.py --ci-inputs)',
        ),
      );
      expect(
        script,
        matches(
          RegExp(r'^shared=\([^\n]*"\$\{recipe\[@\]\}"', multiLine: true),
        ),
      );
      expect(
        script,
        matches(
          RegExp(
            r'^web_key=\$\(git ls-tree[^\n]*"\$\{shared\[@\]\}"',
            multiLine: true,
          ),
        ),
      );
      expect(
        (changes['outputs'] as YamlMap)['web_key'],
        r'${{ steps.keys.outputs.web_key }}',
      );
      final restore = _steps(
        _job(pipeline, 'deploy-dev'),
      ).singleWhere((step) => step['name'] == 'Restore web build from cache');
      expect(restore['uses'], startsWith('actions/cache/restore@'));
      final args = restore['with'] as YamlMap;
      expect(args['key'], _cacheKey);
      expect(
        (args['restore-keys'] as String).trim(),
        r'web-build-${{ needs.changes.outputs.web_key }}-',
      );
    },
  );

  test(
    'a latest-only build without a wait is rejected by the workflow checks',
    () {
      final fixture = _webFixture('$_builder:latest');
      expect(_builderProblem(fixture), contains('without a digest'));
      // Even the normal cache step cannot make a stale build safe to deploy.
      expect(_archiveProblems(fixture), ['Web steps reference :latest']);
    },
  );

  final pin = '$_builder@sha256:${'a' * 64}';
  final alternate = '$_builder@sha256:${'b' * 64}';
  test('a single immutable builder and a success-only cache are accepted', () {
    final fixture = _webFixture(pin);
    expect(_builderProblem(fixture), isNull);
    expect(_archiveProblems(fixture), isEmpty);
  });

  test(
    'fallback and premature or failure-triggered cache saves are rejected',
    () {
      final fixture = _webFixture(
        '$_builder:latest',
        fallback: ' || docker pull $_builder:latest',
        cacheFirst: true,
        cacheIf: 'always() || failure()',
      );
      expect(_builderProblem(fixture), contains('without a digest'));
      expect(
        _archiveProblems(fixture),
        unorderedEquals([
          'Web steps reference :latest',
          'Web steps can fall back to docker pull',
          'Web cache save must follow the builder run',
          'Web cache save can run after a failed build',
        ]),
      );
      final pinnedFallback = _webFixture(
        pin,
        fallback: ' || docker pull $_builder:latest',
      );
      expect(_builderProblem(pinnedFallback), contains('multiple images'));
      expect(
        _archiveProblems(pinnedFallback),
        contains('Web steps can fall back to docker pull'),
      );
    },
  );

  test(
    'wrapped and continued Docker commands count toward the image inventory',
    () {
      for (final command in [
        'command docker run $_builder:latest true',
        'if true; then docker pull \\\n          $alternate; fi',
      ]) {
        final fixture = _webFixture(
          pin,
          extra:
              '''
      - run: |
          $command
''',
        );
        expect(
          _builderProblem(fixture),
          contains('multiple images'),
          reason: command,
        );
      }
    },
  );

  test('unrecognized Docker forms fail closed', () {
    final fixture = _webFixture(
      pin,
      extra:
          '''
      - run: docker --context runner image pull $alternate
''',
    );
    expect(
      _builderProblem(fixture),
      contains('Unrecognized Docker invocation'),
    );
  });

  test(
    'another builder reference outside Docker arguments invalidates a digest pin',
    () {
      final fixture = _webFixture(
        pin,
        extra:
            '''
      - env:
          OTHER_BUILDER: $alternate
        run: echo "Builder candidate configured"
''',
      );
      expect(_builderProblem(fixture), contains('another builder reference'));
    },
  );

  test('printing a Docker command is not a pinned builder run', () {
    final fixture = _webFixture(pin, buildPrefix: 'echo ');
    expect(
      _builderProblem(fixture),
      contains('Unrecognized Docker invocation'),
    );
  });

  test('commit tag is accepted only when the builder publisher pushes it', () {
    final pipeline =
        loadYaml('''
jobs:
  build-web:
    steps:
      - name: $_buildStep
        run: docker run $_builder:$_sha flutter build web
''')
            as YamlMap;
    YamlMap publisher(String tag) =>
        loadYaml('''
jobs:
  build:
    steps:
      - uses: docker/build-push-action@v7
        with:
          file: Dockerfile.builder
          push: true
          tags: $_builder:$tag
''')
            as YamlMap;
    expect(_builderProblem(pipeline, publisher: publisher(_sha)), isNull);
    expect(
      _builderProblem(pipeline, publisher: publisher(_recipeHash)),
      contains('No builder publisher'),
    );
  });

  test(
    'an earlier wait gates the build on publication of its SHA-tagged image',
    () {
      const image = '$_builder:$_sha';
      String waitFor(String ref) =>
          '''
      - name: Wait for this commit's builder image
        run: |
          until docker pull "$ref"; do
            sleep 5
          done
''';
      final waited = _webFixture(image, beforeBuild: waitFor(image));
      expect(_builderProblem(waited), isNull);
      expect(_archiveProblems(waited), isEmpty);

      const branchImage = '$_builder:main';
      expect(
        _builderProblem(
          _webFixture(branchImage, beforeBuild: waitFor(branchImage)),
        ),
        contains('without a digest or a same-commit builder pin'),
      );
      expect(
        _builderProblem(_webFixture(image, beforeBuild: waitFor(branchImage))),
        contains('multiple images'),
      );
      expect(
        _builderProblem(_webFixture(image, extra: waitFor(image))),
        contains('No builder publisher'),
      );
      expect(
        _builderProblem(
          _webFixture(
            image,
            beforeBuild: waitFor(image).replaceFirst(
              '        run: |',
              '        if: false\n        run: |',
            ),
          ),
        ),
        contains('No builder publisher'),
      );
    },
  );

  test('web build can wait for a required same-commit publisher digest', () {
    const pin = r'${{ needs.publish.outputs.digest }}';
    const digest = r'${{ steps.push.outputs.digest }}';
    YamlMap fixture(String checkoutRef) =>
        loadYaml('''
jobs:
  publish:
    outputs:
      digest: $digest
    steps:
      - uses: actions/checkout@v6
        with:
          ref: $checkoutRef
      - uses: docker/build-push-action@v7
        id: push
        with:
          context: .
          file: Dockerfile.builder
          push: true
          tags: $_builder:$_sha
  build-web:
    needs: [publish]
    steps:
      - name: $_buildStep
        run: docker run $_builder@$pin flutter build web
''')
            as YamlMap;
    expect(_builderProblem(fixture(_sha)), isNull);
    expect(_builderProblem(fixture('main')), isNotNull);
  });
}
