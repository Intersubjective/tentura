import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

Map<String, String> readGeneratedLocalizations(String root) => {
  for (final file in Directory(
    '$root/lib/ui/l10n',
  ).listSync().whereType<File>())
    if (file.path.endsWith('.dart'))
      file.uri.pathSegments.last: file.readAsStringSync(),
};

Future<Map<String, String>> regenerateLocalizations() async {
  final temp = Directory.systemTemp.createTempSync('client-l10n-');
  try {
    for (final path in [
      'pubspec.yaml',
      'analysis_options.yaml',
      'l10n.yaml',
      'l10n/app_en.arb',
      'l10n/app_ru.arb',
    ]) {
      final destination = File('${temp.path}/$path');
      destination.parent.createSync(recursive: true);
      File(path).copySync(destination.path);
    }

    // The generator runs dart format. Keep the client's package language
    // version and resolve its formatter includes in the isolated project.
    final workspaceConfig = File('../../.dart_tool/package_config.json');
    final config =
        jsonDecode(workspaceConfig.readAsStringSync()) as Map<String, dynamic>;
    for (final entry in config['packages'] as List<dynamic>) {
      final package = entry as Map<String, dynamic>;
      package['rootUri'] = package['name'] == 'tentura'
          ? '../'
          : workspaceConfig.absolute.uri
                .resolve(package['rootUri'] as String)
                .toString();
    }
    final configCopy = File('${temp.path}/.dart_tool/package_config.json');
    configCopy.parent.createSync(recursive: true);
    configCopy.writeAsStringSync(jsonEncode(config));

    final result = await Process.run(
      'timeout',
      ['--kill-after=5s', '35s', 'flutter', 'gen-l10n'],
      workingDirectory: temp.path,
    );
    expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
    return readGeneratedLocalizations(temp.path);
  } finally {
    temp.deleteSync(recursive: true);
  }
}
