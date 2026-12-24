import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';

import 'profile_help_evidence_copy.dart';

/// The profile feature owns the sheet. Include other UI files that render the
/// localized event copy too, without prescribing a new widget or file name.
/// The package-wide custom lint gate remains a separate check.
Iterable<String> rawEvidenceStyles() sync* {
  final catalog = readEvidenceArb('en');
  final eventKeys = [
    for (final copy in [
      EvidenceCopy.outcome,
      EvidenceCopy.forward,
      EvidenceCopy.seed,
      EvidenceCopy.hiddenActor,
      EvidenceCopy.hiddenRequest,
    ])
      ...copy.entries(catalog).map((entry) => RegExp.escape(entry.key)),
  ];
  final eventCopy = eventKeys.isEmpty
      ? null
      : RegExp('\\b(?:${eventKeys.join('|')})\\b');
  for (final directory in ['lib/features', 'lib/ui']) {
    for (final file in Directory(directory).listSync(recursive: true)) {
      if (file is! File || !file.path.endsWith('.dart')) continue;
      if (!file.path.contains('/ui/') || file.path.contains('/l10n/')) {
        continue;
      }
      final source = file.readAsStringSync();
      if (!file.path.startsWith('lib/features/profile_view/ui/') &&
          !(eventCopy?.hasMatch(source) ?? false)) {
        continue;
      }
      final unit = parseString(content: source, path: file.path).unit;
      final visitor = _RawEvidenceStyleVisitor();
      unit.accept(visitor);
      for (final node in visitor.findings) {
        final line = unit.lineInfo.getLocation(node.offset).lineNumber;
        yield '${file.path}:$line: ${node.toSource()}';
      }
    }
  }
}

class _RawEvidenceStyleVisitor extends RecursiveAstVisitor<void> {
  final findings = <AstNode>[];

  static const _geometry = {
    'EdgeInsets',
    'EdgeInsetsDirectional',
    'BorderRadius',
    'BorderRadiusDirectional',
    'Radius',
    'Gap',
    'SizedBox',
  };

  void _check(String type, ArgumentList arguments) {
    if (type == 'Color' ||
        (type == 'TextStyle' && arguments.arguments.isNotEmpty)) {
      findings.add(arguments.parent!);
    }
    for (final argument in arguments.arguments) {
      if (!_geometry.contains(type) &&
          !(argument is NamedArgument && argument.name.lexeme == 'fontSize')) {
        continue;
      }
      final value = argument.argumentExpression;
      if (value is IntegerLiteral || value is DoubleLiteral) {
        findings.add(argument);
      }
    }
  }

  @override
  void visitInstanceCreationExpression(InstanceCreationExpression node) {
    _check(node.constructorName.type.name.lexeme, node.argumentList);
    super.visitInstanceCreationExpression(node);
  }

  @override
  void visitMethodInvocation(MethodInvocation node) {
    final type = switch (node.target) {
      final SimpleIdentifier target => target.name,
      final PrefixedIdentifier target => target.identifier.name,
      null => node.methodName.name,
      _ => '',
    };
    _check(type, node.argumentList);
    super.visitMethodInvocation(node);
  }

  @override
  void visitPropertyAccess(PropertyAccess node) {
    if (node.target case final PrefixedIdentifier target
        when target.identifier.name == 'Colors' &&
            node.propertyName.name != 'transparent') {
      findings.add(node);
    }
    super.visitPropertyAccess(node);
  }

  @override
  void visitPrefixedIdentifier(PrefixedIdentifier node) {
    if (node.prefix.name == 'Colors' && node.identifier.name != 'transparent') {
      findings.add(node);
    }
    super.visitPrefixedIdentifier(node);
  }
}
