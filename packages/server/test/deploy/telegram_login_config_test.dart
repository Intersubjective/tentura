@Tags(['repo-files'])
library;

import 'dart:io';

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
}
