// The Dart AST parser is only available as a transitive dependency.
// ignore_for_file: depend_on_referenced_packages

import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:test/test.dart';

void main() {
  test('OAuth controllers declare no imports from the MCP layer', () {
    final directory = Directory('lib/api/controllers/oauth');
    final files = directory
        .listSync(recursive: true)
        .whereType<File>()
        .where((file) => file.path.endsWith('.dart'));
    expect(files, isNotEmpty);

    final mcpImportPath = RegExp('(?:^|[:/])mcp/');
    final imports = <String>[];
    for (final file in files) {
      final unit = parseString(
        path: file.path,
        content: file.readAsStringSync(),
      ).unit;
      for (final directive in unit.directives.whereType<ImportDirective>()) {
        final uris = [
          directive.uri,
          for (final config in directive.configurations) config.uri,
        ];
        for (final uri in uris) {
          final path = uri.stringValue;
          if (path != null && mcpImportPath.hasMatch(path)) {
            imports.add('${file.path} imports $path');
          }
        }
      }
    }
    expect(imports, isEmpty);
  });
}
