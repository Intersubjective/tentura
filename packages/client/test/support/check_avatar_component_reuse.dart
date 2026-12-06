import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';

typedef _ClassDeclaration = ({String name, String superclass});

const _clientSource = 'packages/client/lib';

void main(List<String> args) {
  if (args.length != 1) {
    stderr.writeln(
      'Pass the pre-change client commit from the repository root.',
    );
    exitCode = 64;
    return;
  }
  final baseline = _git([
    'rev-parse',
    '--verify',
    '--end-of-options',
    '${args.single}^{commit}',
  ]).trim();

  final changed = {
    ..._gitPaths([
      'diff',
      '--name-only',
      '--no-renames',
      '-z',
      baseline,
      '--',
      _clientSource,
    ]),
    ..._gitPaths([
      'ls-files',
      '--others',
      '--exclude-standard',
      '-z',
      '--',
      _clientSource,
    ]),
  }.where(_isSourceFile).toList()..sort();
  final previousPaths = _gitPaths([
    'ls-tree',
    '-r',
    '--name-only',
    '-z',
    baseline,
    '--',
    _clientSource,
  ]).toSet();
  final additions = <String>[];
  for (final path in changed) {
    final file = File(path);
    if (!file.existsSync()) continue;
    final previous = previousPaths.contains(path)
        ? _classes(_git(['show', '$baseline:$path']), path)
        : <_ClassDeclaration>{};
    final current = _classes(file.readAsStringSync(), path);
    for (final type in current.difference(previous)) {
      additions.add('$path: ${type.name} extends ${type.superclass}');
    }
  }

  // This inventory is scoped to the avatar change. Listing every introduced
  // class also catches private helpers and policy classes with generic names.
  if (additions.isEmpty) {
    stdout.writeln('New client classes and superclasses: none.');
  } else {
    stderr
      ..writeln('New client classes and superclasses:')
      ..writeln(additions.join('\n'))
      ..writeln('Review these declarations against the avatar reuse contract.');
    exitCode = 1;
  }
}

Set<_ClassDeclaration> _classes(String source, String path) {
  final unit = parseString(content: source, path: path).unit;
  return {
    for (final node in unit.declarations)
      if (node is ClassDeclaration)
        (
          name: node.namePart.typeName.lexeme,
          superclass: node.extendsClause?.superclass.toSource() ?? 'Object',
        )
      else if (node is ClassTypeAlias)
        (name: node.name.lexeme, superclass: node.superclass.toSource()),
  };
}

bool _isSourceFile(String path) =>
    path.endsWith('.dart') &&
    !path.contains('/_g/') &&
    !_generatedDart.hasMatch(path);

final _generatedDart = RegExp(r'\.(?:g|gql|freezed|gr|config|schema)\.dart$');

Iterable<String> _gitPaths(List<String> args) =>
    _git(args).split('\u0000').where((path) => path.isNotEmpty);

String _git(List<String> args) {
  final result = Process.runSync('git', args);
  if (result.exitCode != 0) {
    throw StateError('git ${args.join(' ')} failed: ${result.stderr}');
  }
  return result.stdout as String;
}
