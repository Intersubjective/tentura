@Tags(['repo-files'])
library;

import 'dart:io';
import 'dart:math';

import 'package:test/test.dart';

const _idName = 'TELEGRAM_LOGIN_CLIENT_ID';
const _secretName = 'TELEGRAM_LOGIN_CLIENT_SECRET';
const _id = 'tg-id-7f3a91';
const _secret = 'tg-secret-c04d2e';

String _repoFile(String path) => File('../../$path').readAsStringSync();

/// Runs a copy of the config script against a throwaway `.env`, so the
/// developer's own `.env` and exported variables are never involved.
Future<ProcessResult> _resolveConfig(
  String mode,
  Map<String, String> settings,
) async {
  final root = Directory.systemTemp.createTempSync('web_config_');
  addTearDown(() => root.deleteSync(recursive: true));
  Directory('${root.path}/scripts/lib').createSync(recursive: true);
  for (final path in [
    'scripts/resolve_local_web_config.sh',
    'scripts/lib/web_config_urls.sh',
  ]) {
    File('../../$path').copySync('${root.path}/$path');
  }
  final env = {
    'SERVER_NAME': 'https://dev.lvh.me:9443',
    'IMAGE_SERVER': 'https://dev.lvh.me:9443/images',
    ...settings,
  };
  File('${root.path}/.env').writeAsStringSync(
    env.entries.map((e) => '${e.key}=${e.value}\n').join(),
  );
  return Process.run(
    'bash',
    ['${root.path}/scripts/resolve_local_web_config.sh', mode],
    environment: {'PATH': Platform.environment['PATH']!},
    includeParentEnvironment: false,
  ).timeout(const Duration(seconds: 15));
}

const _landingName = 'LANDING_TELEGRAM_ENABLED';
const _workflows = [
  '.github/workflows/pipeline.yml',
  '.github/workflows/pipeline-prod.yml',
];
const _guidePath = 'docs/production-deploy.md';

/// Lines of the workflow step that packages the static landing.
List<String> _packagingStep(String workflow) {
  final lines = _repoFile(workflow).split('\n');
  final start = lines.indexWhere(
    (line) => line.trim() == '- name: Package static landing',
  );
  expect(start, isNot(-1), reason: 'no packaging step in $workflow');
  final indent = lines[start].indexOf('-');
  return [
    lines[start],
    ...lines
        .skip(start + 1)
        .takeWhile(
          (line) =>
              line.trim().isEmpty ||
              line.length - line.trimLeft().length > indent,
        ),
  ];
}

/// Runs the step's own shell snippet on a copy of the landing files and
/// returns the config.js found in the archive it produces.
Future<String> _packagedConfig(
  String workflow,
  Map<String, String> variables,
) async {
  final step = _packagingStep(workflow);
  final run = step.indexWhere((line) => line.trim() == 'run: |');
  expect(run, isNot(-1), reason: 'no run block in $workflow');
  // GitHub expands `${{ ... }}` before bash sees the script.
  final script = step
      .skip(run + 1)
      .join('\n')
      .replaceAll(RegExp(r'\$\{\{[^}]*\}\}'), '1.2.3');

  final root = Directory.systemTemp.createTempSync('package_landing_');
  addTearDown(() => root.deleteSync(recursive: true));
  final landing = Directory('${root.path}/packages/landing')
    ..createSync(recursive: true);
  Directory('${landing.path}/fonts').createSync();
  Directory('${landing.path}/images').createSync();
  for (final file in Directory('../../packages/landing').listSync()) {
    if (file is File) {
      file.copySync('${landing.path}/${file.uri.pathSegments.last}');
    }
  }
  final localConfig = File('${landing.path}/config.local.js');
  if (!localConfig.existsSync()) localConfig.writeAsStringSync('');

  final result = await Process.run(
    'bash',
    ['-c', script],
    workingDirectory: root.path,
    environment: {'PATH': Platform.environment['PATH']!, ...variables},
    includeParentEnvironment: false,
  ).timeout(const Duration(seconds: 15));
  expect(result.exitCode, 0, reason: '${result.stderr}');

  final archive = root.listSync().whereType<File>().singleWhere(
    (file) => file.path.endsWith('.tar.gz'),
  );
  final packaged = await Process.run('tar', [
    '-xzOf',
    archive.path,
    'config.js',
  ]).timeout(const Duration(seconds: 15));
  expect(packaged.exitCode, 0, reason: '${packaged.stderr}');
  return packaged.stdout as String;
}

/// The boolean a landing config file assigns to [key].
bool? _flag(String config, String key) {
  final values = RegExp(
    '^\\s*$key:\\s*(true|false)\\b',
    multiLine: true,
  ).allMatches(config).map((m) => m[1]).toList();
  return values.length == 1 ? values.single == 'true' : null;
}

/// Runs a copy of the landing config sync script against a throwaway `.env`.
Future<(ProcessResult, String)> _syncLandingConfig(
  Map<String, String> settings, {
  Map<String, String> variables = const {},
}) async {
  final root = Directory.systemTemp.createTempSync('landing_config_');
  addTearDown(() => root.deleteSync(recursive: true));
  Directory('${root.path}/scripts/lib').createSync(recursive: true);
  Directory('${root.path}/packages/landing').createSync(recursive: true);
  for (final path in [
    'scripts/sync-landing-local-config.sh',
    'scripts/resolve_local_web_config.sh',
    'scripts/lib/web_config_urls.sh',
  ]) {
    File('../../$path').copySync('${root.path}/$path');
  }
  final env = {
    'SERVER_NAME': 'https://dev.lvh.me:9443',
    'IMAGE_SERVER': 'https://dev.lvh.me:9443/images',
    ...settings,
  };
  File('${root.path}/.env').writeAsStringSync(
    env.entries.map((e) => '${e.key}=${e.value}\n').join(),
  );
  final result = await Process.run(
    'bash',
    ['${root.path}/scripts/sync-landing-local-config.sh'],
    environment: {'PATH': Platform.environment['PATH']!, ...variables},
    includeParentEnvironment: false,
  ).timeout(const Duration(seconds: 15));
  expect(result.exitCode, 0, reason: '${result.stderr}');
  final written = File('${root.path}/packages/landing/config.local.js');
  return (result, written.readAsStringSync());
}

/// The level of the Markdown heading on each line, or 0; `#` comments inside
/// code fences are not headings.
List<int> _headingLevels(List<String> lines) {
  var fenced = false;
  final levels = <int>[];
  for (final line in lines) {
    final fence = line.trimLeft().startsWith('```');
    if (fence) fenced = !fenced;
    final marks = fence || fenced ? null : RegExp(r'^(#+)\s').firstMatch(line);
    levels.add(marks?[1]?.length ?? 0);
  }
  return levels;
}

/// The guide's Telegram section, heading and subsections included.
String _telegramSection() {
  final lines = _repoFile(_guidePath).split('\n');
  final levels = _headingLevels(lines);
  var start = -1;
  for (var i = 0; i < lines.length; i++) {
    if (levels[i] > 0 &&
        lines[i].contains('Telegram') &&
        (start == -1 || levels[i] < levels[start])) {
      start = i;
    }
  }
  expect(start, isNot(-1), reason: 'no Telegram heading in $_guidePath');
  var end = start + 1;
  while (end < lines.length &&
      (levels[end] == 0 || levels[end] > levels[start])) {
    end++;
  }
  return lines.sublist(start, end).join('\n');
}

/// The part of the Telegram section introduced by a subheading or bold lead-in
/// matching [title], up to the next one, with whitespace collapsed.
String _telegramPart(String title) {
  final lines = _telegramSection().split('\n');
  final levels = _headingLevels(lines);
  final bold = RegExp(r'^\s*(?:(?:[-*]|\d+\.)\s+)?\*\*(.+?)\*\*');
  final wanted = RegExp(title, caseSensitive: false);
  for (var i = 1; i < lines.length; i++) {
    final lead = levels[i] > 0 ? lines[i] : bold.firstMatch(lines[i])?[1];
    if (lead == null || !wanted.hasMatch(lead)) continue;
    var end = i + 1;
    while (end < lines.length &&
        levels[end] == 0 &&
        (levels[i] > 0 || !bold.hasMatch(lines[end]))) {
      end++;
    }
    return _collapse(lines.sublist(i, end).join(' '));
  }
  fail('no Telegram subheading or bold lead-in matching /$title/');
}

String _collapse(String text) => text.replaceAll(RegExp(r'\s+'), ' ');

/// Wordings that say a setting is left as it was.
const _unchanged =
    r'stay|unchanged|\bkeep|\bsame\b|as (it is|they are)|(not|no need to|need not|don.t) (be )?chang';

/// What may stand between two names listed together.
const _and = r'\s*(?:,\s*and|,|and|&|\+|/)\s*(?:the\s+)?';

Match? _first(String text, String pattern, [int from = 0]) =>
    RegExp(pattern, caseSensitive: false).allMatches(text, from).firstOrNull;

/// Asserts that [patterns] each occur in [text], one after another.
void _expectInOrder(String text, List<String> patterns) {
  var from = 0;
  for (final pattern in patterns) {
    final match = _first(text, pattern, from);
    expect(match, isNotNull, reason: '/$pattern/ expected later in: $text');
    from = match!.end;
  }
}

void main() {
  test('compose.prod.yaml passes both Telegram settings to tentura', () {
    final service = RegExp(
      r'^  tentura:\n((?:(?:    .*)?\n)*)',
      multiLine: true,
    ).firstMatch(_repoFile('compose.prod.yaml'))?[1];
    expect(service, isNotNull, reason: 'tentura service not found');
    for (final name in [_idName, _secretName]) {
      expect(
        service,
        matches(
          RegExp(
            '^      - [\'"]?$name(=\\\$\\{$name(:?-)?\\})?[\'"]?\\s*\$',
            multiLine: true,
          ),
        ),
      );
    }
  });

  test('.env.example documents both Telegram settings without a value', () {
    final lines = _repoFile('.env.example').split('\n');
    for (final name in [_idName, _secretName]) {
      final assignments = lines.where(
        RegExp('^[#\\s]*$name\\s*=').hasMatch,
      );
      expect(assignments, hasLength(1), reason: name);
      expect(
        assignments.single.trimRight(),
        matches(RegExp('^#\\s*$name=\$')),
      );
    }
  });

  test('.env.example gives the local Telegram redirect URI', () {
    final lines = _repoFile('.env.example').split('\n');
    final first = lines.indexWhere(
      RegExp('^#\\s*($_idName|$_secretName)=').hasMatch,
    );
    expect(first, isNot(-1), reason: 'no commented Telegram settings');
    final commentAbove = lines
        .sublist(0, first)
        .reversed
        .takeWhile((line) => line.startsWith('#'));
    expect(
      commentAbove.join('\n'),
      contains('https://dev.lvh.me:9443/api/auth/telegram/callback'),
    );
  });

  group('resolve_local_web_config.sh', () {
    for (final (label, settings) in [
      ('neither Telegram setting', <String, String>{}),
      ('both Telegram settings', {_idName: _id, _secretName: _secret}),
    ]) {
      test('accepts $label', () async {
        final result = await _resolveConfig('--check-only', settings);
        expect(result.exitCode, 0, reason: '${result.stderr}');
      });
    }

    for (final (present, value, missing) in [
      (_idName, _id, _secretName),
      (_secretName, _secret, _idName),
    ]) {
      for (final mode in ['--check-only', '--export']) {
        test('$mode fails naming $missing when it alone is unset', () async {
          final result = await _resolveConfig(mode, {present: value});
          expect(result.exitCode, isNot(0));
          final errors = (result.stderr as String)
              .split('\n')
              .where((line) => line.startsWith('::error::'))
              .join('\n');
          expect(errors, contains('$missing is required'));
          expect('${result.stdout}${result.stderr}', isNot(contains(value)));
        });
      }
    }

    test(
      '--export prints the Telegram client id and never the secret',
      () async {
        final result = await _resolveConfig('--export', {
          _idName: _id,
          _secretName: _secret,
        });
        expect(result.exitCode, 0, reason: '${result.stderr}');
        expect(
          (result.stdout as String).split('\n'),
          contains("export $_idName='$_id'"),
        );
        final output = '${result.stdout}${result.stderr}';
        expect(output, isNot(contains(_secretName)));
        expect(output, isNot(contains(_secret)));
      },
    );

    test('--export prints an empty Telegram client id when unset', () async {
      final result = await _resolveConfig('--export', {});
      expect(result.exitCode, 0, reason: '${result.stderr}');
      expect(
        (result.stdout as String).split('\n'),
        contains("export $_idName=''"),
      );
      expect(result.stdout, isNot(contains(_secretName)));
    });
  });

  for (final file in ['Caddyfile', 'Caddyfile.local']) {
    test('$file serves Telegram sign-in through the /api/auth/* route', () {
      final directives = _repoFile(file)
          .split('\n')
          .map((line) => line.trim())
          .where((line) => !line.startsWith('#'))
          .toList();
      expect(
        directives.where((line) => line.contains('/api/auth/telegram')),
        isEmpty,
      );
      expect(directives, contains('handle /api/auth/* {'));
    });
  }

  for (final workflow in _workflows) {
    group(workflow, () {
      test('hands the Telegram landing variable to the packaging step', () {
        final step = _packagingStep(workflow);
        final env = step
            .skipWhile((line) => line.trim() != 'env:')
            .takeWhile((line) => !line.trim().startsWith('run:'))
            .map((line) => line.trim());
        expect(env, contains('$_landingName: \${{ vars.$_landingName }}'));
      });

      test(
        'packages each sign-in flag on only when its own variable is true',
        () async {
          // null leaves the variable out of the environment altogether.
          for (final (google, telegram) in <(String?, String?)>[
            (null, 'true'),
            ('true', 'true'),
            ('true', null),
            (null, null),
            (null, ''),
            ('true', ''),
            ('true', 'false'),
            (null, 'TRUE'),
            (null, '1'),
            ('false', 'true'),
          ]) {
            final config = await _packagedConfig(workflow, {
              'LANDING_GOOGLE_ENABLED': ?google,
              _landingName: ?telegram,
            });
            final reason = 'google=$google telegram=$telegram';
            expect(
              _flag(config, 'telegramEnabled'),
              telegram == 'true',
              reason: reason,
            );
            expect(
              _flag(config, 'googleEnabled'),
              google == 'true',
              reason: reason,
            );
          }
        },
      );
    });
  }

  group('sync-landing-local-config.sh', () {
    const googleSettings = {
      'GOOGLE_CLIENT_ID': 'google-id-51be',
      'GOOGLE_CLIENT_SECRET': 'google-secret-90aa',
    };
    const telegramSettings = {_idName: _id, _secretName: _secret};

    test(
      'turns Telegram on only for a configured client id, '
      'leaving the other settings alone',
      () async {
        for (final (label, settings, google, telegram) in [
          ('Telegram only', telegramSettings, false, true),
          (
            'both providers',
            {...googleSettings, ...telegramSettings},
            true,
            true,
          ),
          ('neither provider', <String, String>{}, false, false),
          ('Google only', googleSettings, true, false),
          (
            'blank Telegram settings',
            {_idName: '  ', _secretName: ''},
            false,
            false,
          ),
        ]) {
          final (_, config) = await _syncLandingConfig(settings);
          expect(
            _flag(config, 'telegramEnabled'),
            telegram,
            reason: label,
          );
          expect(_flag(config, 'googleEnabled'), google, reason: label);
          expect(_flag(config, 'emailOnlyQa'), isFalse, reason: label);
          expect(_flag(config, 'qaTestLogin'), isFalse, reason: label);
        }
      },
    );

    test(
      'enables Telegram without ever printing or writing the secret',
      () async {
        final (result, config) = await _syncLandingConfig(
          telegramSettings,
          variables: {
            'LANDING_EMAIL_ONLY_QA': 'true',
            'QA_SIMPLE_LOGIN_MODE': 'true',
          },
        );
        expect(_flag(config, 'telegramEnabled'), isTrue);
        expect(_flag(config, 'emailOnlyQa'), isTrue);
        expect(_flag(config, 'qaTestLogin'), isTrue);
        expect(
          '${result.stdout}${result.stderr}$config',
          isNot(contains(_secret)),
        );
      },
    );
  });

  group('the Telegram section of the deploy guide', () {
    test('names both server variables, the landing variable and the '
        'callback path', () {
      final section = _telegramSection();
      for (final text in [
        _idName,
        _secretName,
        _landingName,
        '/api/auth/telegram/callback',
      ]) {
        expect(section, contains(text));
      }
    });

    test('walks through creating and configuring the bot in @BotFather', () {
      final section = _collapse(_telegramSection());
      for (final pattern in [
        '@BotFather',
        r'/newbot|\bcreat\w*[^.]{0,40}\bbot\b',
        r'\bname\b',
        'picture|photo|avatar|userpic',
        r'\bTentura\b',
        'Login Widget',
        'Allowed URLs',
        'Client ID',
        'Client Secret',
        'RS256',
      ]) {
        expect(_first(section, pattern), isNotNull, reason: '/$pattern/');
      }

      // Both entries belong to the list that follows "Allowed URLs"; the bare
      // origin is an entry of its own, not just the start of the callback.
      final entries = RegExp('Allowed URLs', caseSensitive: false)
          .allMatches(section)
          .map(
            (m) => section.substring(m.end, min(m.end + 300, section.length)),
          );
      expect(
        entries,
        contains(
          allOf(
            matches(RegExp(r'https://YOUR_DOMAIN(?![\w-]|/\w)')),
            contains('https://YOUR_DOMAIN/api/auth/telegram/callback'),
          ),
        ),
      );
    });

    test('says where each setting goes', () {
      final section = _collapse(_telegramSection());
      for (final pattern in [
        _idName,
        _secretName,
        r'\.env\b',
        r'together|\bboth\b',
        'GitHub[^.]{0,40}Environment',
        '$_landingName\\b',
        r'\btrue\b',
        r'unset[^.]{0,60}\boff\b|\boff\b[^.]{0,60}unset',
      ]) {
        expect(_first(section, pattern), isNotNull, reason: '/$pattern/');
      }
    });

    test('turns the server on and restarts it before the landing flag', () {
      final part = _telegramPart(r'turn\w*\b.*\bon\b|enabl(e|ing)\b|\border\b');
      final flag = part.indexOf(_landingName);
      expect(flag, isNot(-1), reason: part);
      final before = part.substring(0, flag);
      expect(before, contains(_idName));
      expect(before, contains(_secretName));
      expect(_first(before, 'restart'), isNotNull, reason: part);
      expect(_first(part, 'deploy', flag), isNotNull, reason: part);
    });

    test('turns the landing flag off before removing the server settings', () {
      final part = _telegramPart(r'turn\w*\b.*\boff\b|disabl');
      // One sentence or list item removes the two settings together.
      final steps = part.split(
        RegExp(r'(?<=[.!?;])\s+|\s+(?=(?:\d+\.|[-*])\s)'),
      );
      const bothNames =
          r'TELEGRAM_LOGIN_\*|'
          '$_idName`?$_and`?$_secretName|$_secretName`?$_and`?$_idName';
      final removal = steps.indexWhere(
        (step) =>
            _first(step, 'remov|delet|unset|comment') != null &&
            _first(step, bothNames) != null,
      );
      expect(
        removal,
        isNot(-1),
        reason: 'no step removes both server settings: $part',
      );
      _expectInOrder(steps.take(removal).join(' '), [_landingName, 'deploy']);
      _expectInOrder(steps.skip(removal).join(' '), [bothNames, 'restart']);
    });

    test('rotates the secret without touching the other settings', () {
      final part = _telegramPart('rotat');
      _expectInOrder(part, ['@BotFather', _secretName, 'restart']);
      for (final pattern in [
        r'\.env\b',
        'Client ID',
        'landing|LANDING_TELEGRAM_ENABLED',
        _unchanged,
      ]) {
        expect(_first(part, pattern), isNotNull, reason: '/$pattern/ $part');
      }
    });

    test('holds placeholders only', () {
      final section = _telegramSection();
      final urls = RegExp('https?://[^\\s`)<>"\']+');
      for (final url in urls.allMatches(section).map((m) => m[0]!)) {
        final host = url.split('/')[2].replaceAll(RegExp(r'[.,;:]+$'), '');
        expect(
          host,
          anyOf(
            'YOUR_DOMAIN',
            'core.telegram.org',
            'oauth.telegram.org',
            't.me',
            'github.com',
          ),
          reason: 'deployment URLs must use YOUR_DOMAIN, not $url',
        );
      }
      // Any wording will do for a placeholder value, as long as it does not
      // look like a real id or secret.
      final values = RegExp(
        '(?:$_idName|$_secretName)[ \\t]*=[ \\t]*([^\\s`]+)',
      );
      final realLooking = RegExp(
        r'\d{5,}|(?=[\w-]*\d)(?=[\w-]*[A-Za-z])[\w-]{16,}',
      );
      for (final match in values.allMatches(section)) {
        expect(
          realLooking.hasMatch(match[1]!),
          isFalse,
          reason: 'not an obvious placeholder: ${match[0]}',
        );
      }
      final prose = section.replaceAll(urls, ' ');
      for (final secretLike in [
        // A numeric client id, a bot token, a long mixed-character key.
        r'\b\d{6,}\b',
        r'\d+:[A-Za-z0-9_-]{20,}',
        r'(?<![\w-])(?=[\w-]*\d)(?=[\w-]*[a-z])[\w-]{24,}',
      ]) {
        expect(RegExp(secretLike).firstMatch(prose)?[0], isNull);
      }
    });
  });

  test('the CI/CD variable table lists the Telegram landing variable', () {
    final lines = _repoFile(_guidePath).split('\n');
    final levels = _headingLevels(lines);
    final start = lines.indexWhere(
      (line) => line.startsWith('## ') && line.contains('CI/CD'),
    );
    expect(start, isNot(-1), reason: 'no CI/CD section');
    var end = start + 1;
    while (end < lines.length && (levels[end] == 0 || levels[end] > 2)) {
      end++;
    }
    expect(
      lines.sublist(start, end),
      contains(matches(RegExp('^\\|[^|]*`$_landingName`[^|]*\\|'))),
    );
  });
}
