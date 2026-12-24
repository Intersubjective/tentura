import 'package:analyzer/analysis_rule/analysis_rule.dart';
import 'package:analyzer/analysis_rule/rule_context.dart';
import 'package:analyzer/analysis_rule/rule_visitor_registry.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/error/error.dart';

/// Directs client feature and shared UI to the design-system overlay helpers.
final class NoRawOverlayInFeatures extends AnalysisRule {
  NoRawOverlayInFeatures()
    : super(
        name: 'no_raw_overlay_in_features',
        description: 'Use design-system sheets, dialogs, and menus.',
      );

  static const LintCode code = LintCode(
    'no_raw_overlay_in_features',
    'Use {0} for this overlay.',
  );

  @override
  LintCode get diagnosticCode => code;

  @override
  void registerNodeProcessors(
    RuleVisitorRegistry registry,
    RuleContext context,
  ) {
    final visitor = _Visitor(this, context);
    registry
      ..addMethodInvocation(this, visitor)
      ..addInstanceCreationExpression(this, visitor);
  }
}

const _sheets =
    'showTenturaAdaptiveSheet with TenturaSheetHeader and TenturaSheetActions';
const _dialogs = 'TenturaConfirmDialog.show or TenturaTextPromptDialog';
const _menus = 'showAnchoredPopupMenu or showPointerPopupMenu';

const _allowList = {
  'features/emoji/ui/widget/emoji_picker_button.dart':
      'The picker switches between a compact sheet and an anchored popover.',
};

final _clientUiPath = RegExp(
  r'(?:^|/)packages/client/lib/((?:ui/|(?:[^/]+/)*features/).+)$',
);

final class _Visitor extends SimpleAstVisitor<void> {
  _Visitor(this.rule, this.context);

  final NoRawOverlayInFeatures rule;
  final RuleContext context;

  @override
  void visitMethodInvocation(MethodInvocation node) {
    final element = node.methodName.element;
    if (element is! TopLevelFunctionElement || !_isFlutter(element)) return;

    final replacement = switch (element.name) {
      'showModalBottomSheet' || 'showBottomSheet' => _sheets,
      'showMenu' => _menus,
      _ => null,
    };
    if (replacement != null && _inScope) {
      rule.reportAtNode(node.methodName, arguments: [replacement]);
    }
  }

  @override
  void visitInstanceCreationExpression(InstanceCreationExpression node) {
    final type = node.constructorName.element?.enclosingElement;
    if (type == null || !_inScope) return;

    final supertypes = type.allSupertypes.map((type) => type.element);
    if (!supertypes.any((type) => type.name == 'Widget' && _isFlutter(type))) {
      return;
    }

    for (final candidate in [type, ...supertypes]) {
      if (!_isFlutter(candidate)) continue;
      final replacement = switch (candidate.name) {
        'AlertDialog' || 'SimpleDialog' => _dialogs,
        'PopupMenuButton'
            when node.argumentList.arguments.whereType<NamedArgument>().any(
              (argument) => argument.name.lexeme == 'child',
            ) =>
          _menus,
        _ => null,
      };
      if (replacement != null) {
        rule.reportAtNode(node.constructorName, arguments: [replacement]);
        return;
      }
    }
  }

  bool get _inScope {
    final path = context.currentUnit?.file.path.replaceAll(r'\', '/');
    final relative = path == null
        ? null
        : _clientUiPath.firstMatch(path)?.group(1);
    return relative != null &&
        !'/$relative'.contains('/design_system/') &&
        !_allowList.containsKey(relative);
  }
}

bool _isFlutter(Element element) {
  final uri = element.library?.uri;
  return uri != null &&
      uri.scheme == 'package' &&
      uri.path.startsWith('flutter/');
}
