import 'package:analyzer/analysis_rule/analysis_rule.dart';
import 'package:analyzer/analysis_rule/rule_context.dart';
import 'package:analyzer/analysis_rule/rule_visitor_registry.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/error/error.dart';

/// Directs feature and shared UI widgets to the design-system component for
/// their role.
final class NoParallelDesignSystemWidget extends AnalysisRule {
  NoParallelDesignSystemWidget()
    : super(
        name: 'no_parallel_design_system_widget',
        description: 'Reuse or extend the design-system widget for the role.',
      );

  static const LintCode code = LintCode(
    'no_parallel_design_system_widget',
    '`{0}` looks like a second `{1}`: extend `{1}` '
        '(a parameter, a slot or a named constructor) instead.',
  );

  @override
  LintCode get diagnosticCode => code;

  @override
  void registerNodeProcessors(
    RuleVisitorRegistry registry,
    RuleContext context,
  ) {
    registry.addClassDeclaration(this, _Visitor(this, context));
  }
}

// Keep longer suffixes ahead of shorter ones when they overlap.
const _canonicalBySuffix = {
  'SectionHeader': 'TenturaSectionHeader',
  'CountBadge': 'TenturaCountBadge',
  'Badge': 'TenturaCountBadge',
  'EmptyState': 'TenturaEmptyState',
  'ConfirmDialog': 'TenturaConfirmDialog',
  'AvatarStack': 'TenturaAvatarStack',
  'AvatarStrip': 'TenturaAvatarStack',
  'FacePile': 'TenturaAvatarStack',
  'TopBar': 'TenturaTopBar',
  'AppBar': 'TenturaTopBar',
  'SheetActions': 'TenturaSheetActions',
  'MenuGroup': 'TenturaMenuGroup',
  'MenuTile': 'TenturaMenuTile',
  'ListRow': 'TenturaListRow',
  'MetaText': 'TenturaMetaText',
  'StatusText': 'TenturaStatusText',
  'HairlineDivider': 'TenturaHairlineDivider',
  'PageTitle': 'TenturaPageTitle',
  'InsetBox': 'TenturaInsetBox',
  'StatusPill': 'TenturaStatusPill',
  'LifetimePill': 'TenturaLifetimePill',
  'PhotoCollage': 'TenturaPhotoCollage',
  'SetupChip': 'TenturaSetupChip',
  'FilterChipRow': 'TenturaFilterChipRow',
  'DismissButton': 'TenturaDismissButton',
  'DismissControl': 'TenturaDismissButton',
  'UnreadDot': 'TenturaUnreadDot',
  'ToneChip': 'TenturaToneChip',
  'SystemLine': 'RoomSystemLine',
};

const _allowList = {
  'RoomSystemLine': 'Canonical presentation of room system messages.',
  '_FactSystemLine': 'Adds the fact excerpt and actions to RoomSystemLine.',
  'BeaconInvolvedPeopleFacePile':
      'Selects and orders the people involved in a Request.',
  'OverlappingPeopleAvatars':
      'Adds presence and author markers to TenturaAvatarStack.',
  'ClosedRequestBanner': 'Selects the notice for a closed Request.',
  'RequestAccessReasonBanner': 'Explains access through a related Request.',
  'DeclinedOfferNotice': 'Selects the decline reason and re-offer hint.',
};

final _inScope = RegExp(
  r'(?:^|/)packages/client/lib/(?:ui/|(?:[^/]+/)*features/)',
);

final class _Visitor extends SimpleAstVisitor<void> {
  _Visitor(this.rule, this.context);

  final NoParallelDesignSystemWidget rule;
  final RuleContext context;

  @override
  void visitClassDeclaration(ClassDeclaration node) {
    final path = context.currentUnit?.file.path.replaceAll(r'\', '/');
    if (path == null ||
        !_inScope.hasMatch(path) ||
        path.contains('/design_system/')) {
      return;
    }

    final nameToken = node.namePart.typeName;
    final name = nameToken.lexeme;
    if (_allowList.containsKey(name)) return;

    for (final MapEntry(key: suffix, value: canonical)
        in _canonicalBySuffix.entries) {
      if (!name.endsWith(suffix)) continue;
      final supertypes = node.declaredFragment?.element.allSupertypes;
      final isWidget = supertypes?.any((type) {
        final element = type.element;
        final uri = element.library.uri;
        return element.name == 'Widget' &&
            uri.scheme == 'package' &&
            uri.path.startsWith('flutter/');
      });
      if (isWidget == true) {
        rule.reportAtToken(nameToken, arguments: [name, canonical]);
      }
      return;
    }
  }
}
