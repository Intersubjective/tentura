@TestOn('vm')
library;

import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('the phantom panel shares the existing capability picker and controls', () {
    final files = <String, String>{
      for (final file in Directory(
        'lib',
      ).listSync(recursive: true).whereType<File>())
        if (file.path.endsWith('.dart') &&
            !file.path.endsWith('.freezed.dart') &&
            !file.path.endsWith('.g.dart') &&
            !file.path.contains('/_g/'))
          file.path: file.readAsStringSync(),
    };
    const picker = 'EditCapabilitiesDialog';
    for (final name in [picker, 'CapabilityChipSet']) {
      final declaration = RegExp('\\bclass\\s+$name\\b');
      expect(
        files.entries.expand(
          (entry) => declaration.allMatches(entry.value).map((_) => entry.key),
        ),
        hasLength(1),
        reason: 'There must be one declaration of $name.',
      );
    }

    const phantomFeature = 'lib/features/phantoms/';
    final pickerRole = RegExp(
      r'(?:capabilit\w*(?:picker|dialog|sheet|search|chipset)|'
      r'(?:picker|dialog|sheet|search|chipset)\w*capabilit)',
      caseSensitive: false,
    );
    final widgetClass = RegExp(r'\bclass\s+(\w+)\s+extends\s+\w*Widget\b');
    final alternatePickers = <String>[
      for (final entry in files.entries)
        for (final match in widgetClass.allMatches(entry.value))
          if (match.group(1) case final name?)
            if (pickerRole.hasMatch(name) &&
                !const {picker, 'CapabilityChipSet'}.contains(name))
              '${entry.key}: $name',
    ];
    expect(
      alternatePickers,
      isEmpty,
      reason:
          'Capability editing must not introduce a parallel picker, dialog, search, or chip set.',
    );

    const panel = '${phantomFeature}ui/widget/phantom_context_panel.dart';
    expect(files, contains(panel));
    for (final entry in files.entries.where(
      (entry) => entry.key.startsWith('${phantomFeature}ui/'),
    )) {
      final names = _Names();
      parseString(
        content: entry.value,
        path: entry.key,
        throwIfDiagnostics: false,
      ).unit.accept(names);
      // Neither a helper widget with an unrelated name nor an inline picker
      // should render the capability catalog or manipulate its chip selection.
      // Generic controls such as FilterChip are valid for unrelated UI.
      expect(
        names.values.intersection({
          'CapabilityTag',
          'CapabilityGroup',
          'CapabilityChipSet',
          'CapabilityTagFilterChip',
          'CapabilityGroupSection',
          'capabilityChip',
        }),
        isEmpty,
        reason:
            '${entry.key} must delegate capability selection to the shared dialog.',
      );
      if (entry.key == panel) {
        expect(
          names.values,
          contains(picker),
          reason: 'The phantom panel must open the existing picker.',
        );
      }
    }
  });
}

class _Names extends RecursiveAstVisitor<void> {
  final values = <String>{};

  @override
  void visitSimpleIdentifier(SimpleIdentifier node) {
    values.add(node.name);
    super.visitSimpleIdentifier(node);
  }

  @override
  void visitNamedType(NamedType node) {
    values.add(node.name.lexeme);
    super.visitNamedType(node);
  }
}
