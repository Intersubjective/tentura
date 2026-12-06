@Tags(['repo-files'])
library;

import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:flutter_test/flutter_test.dart';

const _clientLib = 'packages/client/lib/';
const _lastBadgeCommit = 'cd306a807a02ed42412364244f0540036f0cf575';

String _git(List<String> args) {
  final result = Process.runSync('git', ['-C', '../..', ...args]);
  expect(result.exitCode, 0, reason: 'git ${args.join(' ')}: ${result.stderr}');
  return result.stdout as String;
}

String _sourceAt(String rev, String path) {
  final result = Process.runSync('git', ['-C', '../..', 'show', '$rev:$path']);
  return result.exitCode == 0 ? result.stdout as String : '';
}

typedef _Declaration = ({String name, String parent, String path});

Set<_Declaration> _classes(String path, String source) => {
  for (final node in parseString(
    content: source,
    throwIfDiagnostics: false,
  ).unit.declarations.whereType<ClassDeclaration>())
    if (node.extendsClause case final clause?)
      (
        name: node.namePart.typeName.lexeme,
        parent: clause.superclass.name.lexeme,
        path: path,
      ),
};

class _PhysicalPositions extends RecursiveAstVisitor<void> {
  final calls = <String>[];

  void _record(AstNode node, ArgumentList arguments) {
    if (arguments.arguments.whereType<NamedArgument>().any(
      (arg) => arg.name.lexeme == 'left' || arg.name.lexeme == 'right',
    )) {
      calls.add(node.toSource());
    }
  }

  @override
  void visitInstanceCreationExpression(InstanceCreationExpression node) {
    if (node.constructorName.type.name.lexeme == 'Positioned') {
      _record(node, node.argumentList);
    }
    super.visitInstanceCreationExpression(node);
  }

  @override
  void visitMethodInvocation(MethodInvocation node) {
    // Implicit constructor calls can parse as invocations without resolution.
    if (node.methodName.name == 'Positioned' ||
        node.target?.toSource().split('.').last == 'Positioned') {
      _record(node, node.argumentList);
    }
    super.visitMethodInvocation(node);
  }
}

List<String> _positions(String source) {
  final visitor = _PhysicalPositions();
  parseString(content: source, throwIfDiagnostics: false).unit.accept(visitor);
  return visitor.calls;
}

List<String> _lines(String output) => output
    .split('\n')
    .where(
      (line) => line.isNotEmpty,
    )
    .toList();

bool _sourceFile(String path) =>
    path.startsWith(_clientLib) &&
    path.endsWith('.dart') &&
    !RegExp(r'/_g/|\.(g|gr|config|freezed|schema)\.dart$').hasMatch(path);

Set<String> _widgetTypes(Iterable<_Declaration> classes) {
  final widgets = {
    'Widget',
    'StatelessWidget',
    'StatefulWidget',
    'RenderObjectWidget',
    'SingleChildRenderObjectWidget',
    'MultiChildRenderObjectWidget',
    'LeafRenderObjectWidget',
    'InheritedWidget',
    'InheritedModel',
    'InheritedNotifier',
    'ProxyWidget',
    'ParentDataWidget',
    'PreferredSize',
    'AutoRouter',
    'HookWidget',
    'ConsumerWidget',
  };
  final pending = classes.toList();
  bool changed;
  do {
    final count = widgets.length;
    pending.removeWhere((declaration) {
      if (!widgets.contains(declaration.parent)) return false;
      widgets.add(declaration.name);
      return true;
    });
    changed = widgets.length != count;
  } while (changed);
  return widgets;
}

void main() {
  test(
    'the badge audit accounts for widget additions and directional placement',
    () {
      // Landing verification has the epic history. CI can use a shallow clone.
      final shallow = _git(['rev-parse', '--is-shallow-repository']).trim();
      if (shallow == 'true' &&
          Process.runSync('git', [
                '-C',
                '../..',
                'cat-file',
                '-e',
                '$_lastBadgeCommit~8^{commit}',
              ]).exitCode !=
              0) {
        markTestSkipped('Widget audit verification requires the epic history');
        return;
      }
      final commits = _lines(
        _git([
          'log',
          '--reverse',
          '--format=%H%x09%s',
          r'--grep=^tentura-1brc\.[1-7]:',
          _lastBadgeCommit,
        ]),
      );
      expect(
        commits,
        hasLength(7),
        reason: 'The audit covers all epic commits',
      );

      final landed = _git([
        'log',
        '-1',
        '--format=%H',
        r'--grep=^tentura-1brc\.8:',
      ]).trim();
      final base = landed.isEmpty ? _lastBadgeCommit : '$landed^';
      final epicChanges = <String, Set<_Declaration>>{};
      final baseTypes = <_Declaration>{};
      for (final commit in commits) {
        final revision = commit.split('\t').first;
        final unit = commit.split('\t').last.split(':').first;
        final paths = _lines(
          _git([
            'diff',
            '--name-only',
            '$revision^',
            revision,
            '--',
            _clientLib,
          ]),
        ).where(_sourceFile);
        final previous = <_Declaration>{};
        final next = <_Declaration>{};
        for (final path in paths) {
          previous.addAll(_classes(path, _sourceAt('$revision^', path)));
          next.addAll(_classes(path, _sourceAt(revision, path)));
        }
        final existing = {
          for (final item in previous) (item.path, item.name),
        };
        epicChanges[unit] = next
            .where((item) => !existing.contains((item.path, item.name)))
            .toSet();
        baseTypes
          ..addAll(previous)
          ..addAll(next);
      }
      for (final file in Directory(
        'lib',
      ).listSync(recursive: true).whereType<File>()) {
        final path = 'packages/client/${file.path}';
        if (_sourceFile(path)) {
          baseTypes.addAll(_classes(path, file.readAsStringSync()));
        }
      }
      final widgets = _widgetTypes(baseTypes);
      final patchPaths = {
        ..._lines(
          _git([
            'diff',
            '--name-only',
            base,
            if (landed.isNotEmpty) landed,
            '--',
            _clientLib,
          ]),
        ),
        if (landed.isEmpty)
          ..._lines(
            _git([
              'ls-files',
              '--others',
              '--exclude-standard',
              '--',
              _clientLib,
            ]),
          ),
      }.where(_sourceFile);
      final patchViolations = <String>[];
      for (final path in patchPaths) {
        final file = File('../../$path');
        final before = _sourceAt(base, path);
        final after = landed.isNotEmpty
            ? _sourceAt(landed, path)
            : file.existsSync()
            ? file.readAsStringSync()
            : '';
        final existingNames = _classes(
          path,
          before,
        ).map((item) => item.name).toSet();
        for (final item in _classes(path, after)) {
          if (widgets.contains(item.parent) &&
              !existingNames.contains(item.name)) {
            patchViolations.add(
              '$path adds ${item.name} extends ${item.parent}',
            );
          }
        }
        final previous = _positions(before);
        for (final call in _positions(after)) {
          if (!previous.remove(call)) patchViolations.add('$path adds $call');
        }
      }
      expect(patchViolations, isEmpty);

      final expected = <String, Set<String>>{
        for (final entry in epicChanges.entries)
          entry.key: {
            for (final item in entry.value)
              if (widgets.contains(item.parent))
                '${item.name} | ${item.path} | ${item.parent}',
          },
      };
      final audit = File('../../docs/plans/badge-consistency-widget-audit.md');
      expect(
        audit.existsSync(),
        isTrue,
        reason:
            'Missing ${audit.path}. Widget additions by commit: '
            '${expected.map((unit, entries) => MapEntry(unit, entries.isEmpty ? "none" : entries))}',
      );
      final rows = <String, Set<String>>{};
      for (final line in audit.readAsLinesSync()) {
        if (!line.startsWith('|')) continue;
        final cells = line
            .split('|')
            .skip(1)
            .map(
              (cell) => cell.replaceAll('`', '').trim(),
            )
            .toList();
        if (!epicChanges.containsKey(cells.first)) continue;
        rows
            .putIfAbsent(cells.first, () => {})
            .add(cells.skip(1).take(4).join(' | '));
      }
      for (final entry in expected.entries) {
        final reported = rows[entry.key] ?? {};
        if (entry.value.isEmpty) {
          expect(reported, {'none | — | — | none'}, reason: entry.key);
        } else {
          expect(
            reported.map((row) => row.split(' | ').take(3).join(' | ')),
            unorderedEquals(entry.value),
            reason: entry.key,
          );
          for (final row in reported) {
            expect(
              row.split(' | ').last,
              matches(
                r'^(?:none|TenturaAvatar|SelfAwareAvatar|PresenceAvatar|ContactBadgeLegend|ForwardRecipientLine2|ProfileFactRow|GraphPersonContextPanel|ConstellationMarkerBadge|TenturaCountBadge|PersonActionPolicy)$',
              ),
              reason:
                  'Record which reuse-contract widget is duplicated, or none',
            );
          }
        }
      }
    },
  );
}
