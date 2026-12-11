@Tags(['repo-files'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:analyzer/dart/analysis/analysis_context_collection.dart';
import 'package:analyzer/dart/analysis/results.dart';
import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:flutter_test/flutter_test.dart';

const _badge = 'Badge';
const _eye = 'Eye';
const _tooltip = 'Tooltip';
final _retiredEyeMessages = RegExp(
  '^(?:forwardPickerContactEye$_tooltip\$|profile$_eye)',
);

Iterable<File> _dartFiles(String directory) => Directory(directory)
    .listSync(recursive: true)
    .whereType<File>()
    .where((file) => file.path.endsWith('.dart'));

class _LocalizationReferences extends RecursiveAstVisitor<void> {
  _LocalizationReferences(this.remaining);

  final Set<String> remaining;

  @override
  void visitSimpleIdentifier(SimpleIdentifier node) {
    if (!remaining.contains(node.name)) return;
    final library = node.element?.library?.uri;
    if (library != null && library.path.startsWith('tentura/ui/l10n/l10n')) {
      remaining.remove(node.name);
    }
  }
}

Future<Set<String>> _referencesUsedByApp(
  Iterable<File> sources,
  Set<String> messageKeys,
) async {
  final identifier = RegExp(r'\b[a-zA-Z_]\w*\b');
  final localizationAccess = RegExp(
    r'\b(?:l10n|L10n\.of\([^)]*\))\s*\??\.\s*([a-zA-Z_]\w*)',
  );
  final candidates = <({String path, Set<String> keys, int priority})>[];
  for (final file in sources) {
    final source = file.readAsStringSync();
    final keys = identifier
        .allMatches(source)
        .map((match) => match[0]!)
        .where(messageKeys.contains)
        .toSet();
    if (keys.isEmpty) continue;
    final likelyKeys = localizationAccess
        .allMatches(source)
        .map((match) => match[1]!)
        .where(keys.contains)
        .toSet();
    candidates.add((
      path: file.absolute.path,
      keys: keys,
      priority: likelyKeys.length,
    ));
  }
  // Resolve likely localization users first so common names can be ruled out
  // cheaply in later files. Every candidate can still prove an unseen key.
  candidates.sort((a, b) {
    final priority = b.priority.compareTo(a.priority);
    return priority == 0 ? a.path.compareTo(b.path) : priority;
  });

  final flutter = Process.runSync('which', ['flutter']);
  expect(flutter.exitCode, 0, reason: flutter.stderr.toString());
  final executable = File((flutter.stdout as String).trim());
  final bin = File(executable.resolveSymbolicLinksSync()).parent.path;
  final lib = Directory('lib').absolute.path;
  final collection = AnalysisContextCollection(
    includedPaths: [lib],
    sdkPath: '$bin/cache/dart-sdk',
  );
  try {
    final remaining = {...messageKeys};
    final visitor = _LocalizationReferences(remaining);
    for (final (:path, :keys, priority: _) in candidates) {
      if (!keys.any(remaining.contains)) continue;
      final result = await collection
          .contextFor(path)
          .currentSession
          .getResolvedUnit(path);
      expect(result, isA<ResolvedUnitResult>(), reason: 'Resolve $path');
      (result as ResolvedUnitResult).unit.accept(visitor);
    }
    return messageKeys.difference(remaining);
  } finally {
    await collection.dispose();
  }
}

Map<String, String> _generatedOutput(String root) => {
  for (final file in _dartFiles('$root/lib/ui/l10n'))
    file.uri.pathSegments.last: file.readAsStringSync(),
};

Future<Map<String, String>> _regenerate() async {
  final temp = Directory.systemTemp.createTempSync('badge-l10n-');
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
    return _generatedOutput(temp.path);
  } finally {
    temp.deleteSync(recursive: true);
  }
}

void main() {
  test('retired avatar decorations are absent from client code and tests', () {
    // Split the names so a literal source search can include this test.
    final retired = RegExp(
      [
        'withContact$_badge',
        'overlay$_badge',
        'kTenturaAvatar${_badge}MaxSize',
        'forwardPickerContactEye$_tooltip',
        'profile$_eye',
      ].join('|'),
    );
    final offenders = <String>[];
    for (final file in [..._dartFiles('lib'), ..._dartFiles('test')]) {
      final lines = file.readAsLinesSync();
      for (var index = 0; index < lines.length; index++) {
        if (retired.hasMatch(lines[index])) {
          offenders.add('${file.path}:${index + 1}');
        }
      }
    }
    expect(offenders..sort(), isEmpty);
  });

  test(
    'English and Russian ship matching, current messages used by the app',
    () async {
      final generated = RegExp(
        r'/_g/|\.(?:g|gr|config|freezed|schema)\.dart$'
        r'|^lib/ui/l10n/l10n(?:_\w+)?\.dart$',
      );
      final messages = <String, Set<String>>{};
      final problems = <String, List<String>>{};
      for (final locale in ['en', 'ru']) {
        final arb =
            jsonDecode(
                  File('l10n/app_$locale.arb').readAsStringSync(),
                )
                as Map<String, dynamic>;
        final keys = arb.keys.where((key) => !key.startsWith('@')).toSet();
        messages[locale] = keys;
        problems['retired entries in $locale'] =
            arb.keys
                .where(
                  (key) =>
                      _retiredEyeMessages.hasMatch(key.replaceFirst('@', '')),
                )
                .toList()
              ..sort();
      }
      final appReferences = await _referencesUsedByApp(
        _dartFiles('lib').where((file) => !generated.hasMatch(file.path)),
        {...messages['en']!, ...messages['ru']!},
      );
      // tool/ generators read ARB messages by key (beaconChildCommandConflict).
      final toolSource = [
        for (final file in Directory('tool').listSync().whereType<File>())
          if (file.path.endsWith('.dart')) file.readAsStringSync(),
      ].join('\n');
      final references = {
        ...appReferences,
        for (final key in {...messages['en']!, ...messages['ru']!})
          if (toolSource.contains("'$key'")) key,
      };
      for (final MapEntry(key: locale, value: keys) in messages.entries) {
        problems['unused messages in $locale'] =
            keys.difference(references).toList()..sort();
      }
      problems['English only'] =
          messages['en']!.difference(messages['ru']!).toList()..sort();
      problems['Russian only'] =
          messages['ru']!.difference(messages['en']!).toList()..sort();

      final shipped = _generatedOutput('.');
      final regenerated = await _regenerate();
      expect(
        regenerated.keys,
        containsAll(['l10n.dart', 'l10n_en.dart', 'l10n_ru.dart']),
      );
      problems['stale generated files'] = [
        for (final name in {...shipped.keys, ...regenerated.keys})
          if (shipped[name] != regenerated[name]) name,
      ];
      problems['retired generated accessors'] = [
        for (final MapEntry(key: file, value: source) in shipped.entries)
          for (final declaration in parseString(
            content: source,
          ).unit.declarations.whereType<ClassDeclaration>())
            if (declaration.body case final BlockClassBody body)
              for (final member in body.members.whereType<MethodDeclaration>())
                if (_retiredEyeMessages.hasMatch(member.name.lexeme))
                  '$file: ${member.name.lexeme}',
      ];
      expect(
        problems.entries.where((entry) => entry.value.isNotEmpty).toList(),
        isEmpty,
      );
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
