import 'package:analyzer/analysis_rule/analysis_rule.dart';
import 'package:analyzer/analysis_rule/rule_context.dart';
import 'package:analyzer/analysis_rule/rule_visitor_registry.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/error/error.dart';

/// Directs feature and shared UI to the canonical photo and avatar components.
final class NoRawImageOrAvatarInFeatures extends AnalysisRule {
  NoRawImageOrAvatarInFeatures()
    : super(
        name: 'no_raw_image_or_avatar_in_features',
        description: 'Use the shared photo and avatar components.',
      );

  static const LintCode code = LintCode(
    'no_raw_image_or_avatar_in_features',
    'Use {0}.',
  );

  @override
  LintCode get diagnosticCode => code;

  @override
  void registerNodeProcessors(
    RuleVisitorRegistry registry,
    RuleContext context,
  ) {
    registry.addInstanceCreationExpression(this, _Visitor(this, context));
  }
}

final _clientUiPath = RegExp(
  r'(?:^|/)packages/client/lib/((?:ui/|(?:[^/]+/)*features/).+)$',
);
final _beaconImages = RegExp(r'^ui/widget/beacon_image[^/]*\.dart$');

const _sharedRenderers = {
  'ui/widget/tentura_fullscreen_image_viewer.dart',
  'features/phantoms/ui/widget/private_person_avatar.dart',
};

// These declarations draw canvas node art or a swatch of the same art.
// Keep their geometry, and keep the exemption local to the avatar artwork.
const _fieldCanvasArt = {
  'features/graph/ui/widget/graph_node_widget.dart': 'GraphNodeWidget',
  'features/constellation/ui/widget/constellation_presence_halo_layer.dart':
      'ConstellationPresenceHaloSwatch',
  'features/constellation/ui/widget/constellation_field_new_ring_layer.dart':
      'ConstellationFieldNewRingSwatch',
  'features/constellation/ui/widget/constellation_node_ring_layer.dart':
      'ConstellationTrustBadgeSwatch',
};

final class _Visitor extends SimpleAstVisitor<void> {
  _Visitor(this.rule, this.context);

  final NoRawImageOrAvatarInFeatures rule;
  final RuleContext context;

  @override
  void visitInstanceCreationExpression(InstanceCreationExpression node) {
    final path = context.currentUnit?.file.path.replaceAll(r'\', '/');
    final relative = path == null
        ? null
        : _clientUiPath.firstMatch(path)?.group(1);
    if (relative == null ||
        '/$relative'.contains('/design_system/') ||
        _beaconImages.hasMatch(relative) ||
        _sharedRenderers.contains(relative)) {
      return;
    }

    final constructor = node.constructorName.element;
    if (constructor == null) return;

    final type = constructor.enclosingElement;
    if (_isFlutterType(type, 'NetworkImage')) {
      _report(node, 'BeaconImage or TenturaPhoto for network images');
      return;
    }

    final supertypes = type.allSupertypes.map((type) => type.element);
    if (!supertypes.any((type) => _isFlutterType(type, 'Widget'))) return;

    if (_isFlutterType(type, 'CircleAvatar') ||
        supertypes.any((type) => _isFlutterType(type, 'CircleAvatar'))) {
      final enclosingClass = node.thisOrAncestorOfType<ClassDeclaration>();
      final declarationName = enclosingClass?.namePart.typeName.lexeme;
      if (declarationName != null &&
          declarationName == _fieldCanvasArt[relative]) {
        return;
      }
      _report(node, 'TenturaAvatar or PrivatePersonAvatar for avatars');
    } else if (_usesNetworkImageConstructor(constructor)) {
      _report(node, 'BeaconImage or TenturaPhoto for network images');
    }
  }

  void _report(InstanceCreationExpression node, String replacement) {
    rule.reportAtNode(node.constructorName, arguments: [replacement]);
  }
}

bool _usesNetworkImageConstructor(ConstructorElement constructor) {
  // A subclass can forward a differently named constructor to a network
  // constructor. Follow the resolved chain so asset constructors stay valid.
  final seen = <ConstructorElement>{};
  for (
    ConstructorElement? current = constructor;
    current != null && seen.add(current);
    current = current.redirectedConstructor ?? current.superConstructor
  ) {
    final type = current.enclosingElement;
    if ((_isFlutterType(type, 'Image') && current.name == 'network') ||
        (_isFlutterType(type, 'FadeInImage') &&
            (current.name == 'assetNetwork' ||
                current.name == 'memoryNetwork'))) {
      return true;
    }
  }
  return false;
}

bool _isFlutterType(InterfaceElement type, String name) {
  final uri = type.library.uri;
  return type.name == name &&
      uri.scheme == 'package' &&
      uri.path.startsWith('flutter/');
}
