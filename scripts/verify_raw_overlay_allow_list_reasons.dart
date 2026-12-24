// One-off verifier for the source-level requirement to document every exemption.
import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';

void main() {
  final rule = File(
    'packages/tentura_lints/lib/src/rules/no_raw_overlay_in_features.dart',
  );
  if (!rule.existsSync()) {
    stderr.writeln(
      'The raw overlay rule and its allow-list have not been added.',
    );
    exitCode = 1;
    return;
  }

  final unit = parseString(
    content: rule.readAsStringSync(),
    path: rule.path,
  ).unit;
  final visitor = _AllowListVisitor();
  unit.accept(visitor);
  if (!visitor.found) {
    stderr.writeln('No allow-list map contains the emoji picker exemption.');
    exitCode = 1;
  }
}

class _AllowListVisitor extends RecursiveAstVisitor<void> {
  static const _picker = 'features/emoji/ui/widget/emoji_picker_button.dart';
  bool found = false;

  @override
  void visitSetOrMapLiteral(SetOrMapLiteral node) {
    final isAllowList = node.elements.whereType<MapLiteralEntry>().any(
      (entry) {
        final key = entry.key;
        return key is StringLiteral &&
            (key.stringValue?.endsWith(_picker) ?? false);
      },
    );
    if (isAllowList) {
      found = true;
      for (final element in node.elements) {
        final reason = element is MapLiteralEntry ? element.value : null;
        final text = reason is StringLiteral ? reason.stringValue : null;
        if (text == null ||
            text.trim().isEmpty ||
            text.contains(RegExp(r'[\r\n]'))) {
          final entry = element is MapLiteralEntry ? element.key : element;
          stderr.writeln(
            'Expected a non-empty, one-line reason for ${entry.toSource()}.',
          );
          exitCode = 1;
        }
      }
    }
    super.visitSetOrMapLiteral(node);
  }
}
