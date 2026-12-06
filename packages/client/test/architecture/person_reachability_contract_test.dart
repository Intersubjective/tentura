import 'dart:io';

import 'package:analyzer/dart/analysis/results.dart';
import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:flutter_test/flutter_test.dart';

const _policyPath = 'lib/ui/model/person_action_policy.dart';
const _visibilityPath = 'lib/domain/entity/person_visibility_state.dart';
final _generatedDart = RegExp(
  r'\.(?:g|gql|freezed|gr|config|schema)\.dart$',
);

// Keep legacy eye-badge presentation and reads of policy/painter fields.
const _presentationReads = {
  'lib/design_system/components/tentura_avatar.dart': {
    ('TenturaAvatar', 'profile'),
    ('_AvatarBadgePainter', 'oldDelegate'),
  },
  'lib/features/forward/ui/widget/forward_recipient_row.dart': {
    ('_ForwardPickerContactAvatar', 'profile'),
  },
  'lib/features/profile_view/ui/widget/profile_view_body.dart': {
    ('_ProfileVisibilitySection', 'policy'),
  },
  'lib/features/graph/ui/widget/graph_person_context_panel.dart': {
    ('_VisibilitySection', 'policy'),
  },
  _policyPath: {('PersonActionPolicy', 'base')},
};

void main() {
  group('Request reachability source contract', () {
    test('only the domain declares the person visibility enum', () {
      final owners = [
        for (final (path, parsed) in _sourcesMentioning(
          'PersonVisibilityState',
        ))
          for (final declaration in parsed.unit.declarations)
            if (declaration is EnumDeclaration &&
                declaration.namePart.typeName.lexeme == 'PersonVisibilityState')
              path,
      ];

      expect(owners, [_visibilityPath]);
    });

    test('the person action policy takes the bond only from the profile', () {
      final parsed = _parse(File(_policyPath));
      final policy = parsed.unit.declarations
          .whereType<ClassDeclaration>()
          .singleWhere(
            (declaration) =>
                declaration.namePart.typeName.lexeme == 'PersonActionPolicy',
          );
      final from = policy.body.members
          .whereType<ConstructorDeclaration>()
          .singleWhere((constructor) => constructor.name?.lexeme == 'from');

      expect(
        from.parameters.parameters.map((parameter) => parameter.name?.lexeme),
        isNot(contains('sharesActiveContext')),
        reason: 'a caller must not be able to override the bond on the profile',
      );
    });

    test('send reachability consumers do not read the trust-only getter', () {
      final offenders = <String>[];
      for (final (path, parsed) in _sourcesMentioning('isMutuallyVisible')) {
        if (path.startsWith('lib/features/rating/')) continue;
        final visitor = _TrustOnlyVisibilityReads(path);
        parsed.unit.accept(visitor);
        offenders.addAll([
          for (final offset in visitor.offsets)
            '$path:${parsed.lineInfo.getLocation(offset).lineNumber}',
        ]);
      }

      expect(offenders..sort(), isEmpty);
    });
  });
}

ParseStringResult _parse(File file) =>
    parseString(content: file.readAsStringSync(), path: file.path);

Iterable<(String, ParseStringResult)> _sourcesMentioning(String symbol) sync* {
  for (final file in Directory(
    'lib',
  ).listSync(recursive: true).whereType<File>()) {
    final path = file.path;
    if (!path.endsWith('.dart') || _generatedDart.hasMatch(path)) continue;
    final source = file.readAsStringSync();
    if (source.contains(symbol)) {
      yield (path, parseString(content: source, path: path));
    }
  }
}

class _TrustOnlyVisibilityReads extends RecursiveAstVisitor<void> {
  _TrustOnlyVisibilityReads(this.path);

  final String path;
  final offsets = <int>[];

  @override
  void visitComment(Comment node) {
    // Documentation links do not read the getter.
  }

  @override
  void visitPrefixedIdentifier(PrefixedIdentifier node) {
    _check(node.identifier, node.prefix.name);
    super.visitPrefixedIdentifier(node);
  }

  @override
  void visitPropertyAccess(PropertyAccess node) {
    _check(node.propertyName, node.realTarget.toSource());
    super.visitPropertyAccess(node);
  }

  void _check(SimpleIdentifier identifier, String receiver) {
    if (identifier.name != 'isMutuallyVisible') return;
    final owner = identifier
        .thisOrAncestorOfType<ClassDeclaration>()
        ?.namePart
        .typeName
        .lexeme;
    final function = identifier
        .thisOrAncestorOfType<FunctionDeclaration>()
        ?.name
        .lexeme;
    // The domain producer may reuse the trust-only part of the derivation.
    if (path == _visibilityPath && function == 'personVisibilityStateOf') {
      return;
    }
    if (_presentationReads[path]?.contains((owner, receiver)) ?? false) return;
    offsets.add(identifier.offset);
  }
}
