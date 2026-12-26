@Tags(['repo-files'])
library;

import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:test/test.dart';

/// `beacon_forward_edge.contact_outcome` is written by SQL triggers and read by
/// Dart. The codes are stored, so each one keeps its number for ever, and
/// Dart spells them out in one place only.
void main() {
  late _OutcomeDefinitions found;

  setUpAll(() {
    found = _OutcomeDefinitions();
    final sources = Directory('lib')
        .listSync(recursive: true)
        .whereType<File>()
        .where(
          (f) =>
              f.path.endsWith('.dart') &&
              !f.path.endsWith('.g.dart') &&
              !f.path.endsWith('.freezed.dart') &&
              !f.path.contains('/database/migration/'),
        );
    for (final file in sources) {
      final text = file.readAsStringSync();
      if (!_outcomeName.hasMatch(text)) continue;
      parseString(content: text).unit.accept(found);
    }
  });

  test('one enum names every contact outcome with its stored code', () {
    expect(
      found.enums,
      hasLength(1),
      reason: 'lib/ must hold exactly one contact outcome enum',
    );
    expect(found.enums.values.single, {
      1: 'engaged',
      2: 'canthelp',
      3: 'ignored',
      4: 'removed',
      5: 'notforme',
      6: allOf(contains('opened'), contains('silent')),
      7: 'passedover',
      8: 'noevidence',
    });
  });

  test('no constant repeats a contact outcome code next to the enum', () {
    expect(found.enums, isNotEmpty, reason: 'the enum is the definition');
    expect(found.looseConstants, isEmpty);
  });
}

final _outcomeName = RegExp('contact_?outcome', caseSensitive: false);

class _OutcomeDefinitions extends RecursiveAstVisitor<void> {
  /// Enum name → (code → lower-case constant name).
  final enums = <String, Map<int, String>>{};
  final looseConstants = <String>[];

  @override
  void visitEnumDeclaration(EnumDeclaration node) {
    final source = node.toSource();
    final name = RegExp(r'enum\s+(\w+)').firstMatch(source)!.group(1)!;
    if (_outcomeName.hasMatch(name)) {
      enums[name] = {
        for (final m in RegExp(
          r'(\w+)\((?:\w+:\s*)?(\d+)\)',
        ).allMatches(source.split(';').first))
          int.parse(m.group(2)!): m.group(1)!.toLowerCase(),
      };
    }
    super.visitEnumDeclaration(node);
  }

  @override
  void visitVariableDeclaration(VariableDeclaration node) {
    if (_outcomeName.hasMatch(node.name.lexeme) &&
        node.initializer is IntegerLiteral) {
      looseConstants.add(node.toSource());
    }
    super.visitVariableDeclaration(node);
  }
}
