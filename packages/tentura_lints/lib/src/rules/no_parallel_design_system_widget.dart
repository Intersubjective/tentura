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
  'AvatarRing': 'TenturaAvatarRing',
  'MenuItemLabel': 'TenturaMenuItemLabel',
  'SearchField': 'TenturaSearchField',
  'SheetHeader': 'TenturaSheetHeader',
  'SheetBody': 'TenturaSheetBody',
  'TextPromptDialog': 'TenturaTextPromptDialog',
  'InviteCard': 'ActivityInviteCard',
  'ParentLinkRow': 'BeaconParentLinkRow',
  'CapabilityGroupSection': 'CapabilityGroupSection',
  'BookmarkToggle': 'ClosureBookmarkToggle',
  'ClosurePersonRow': 'ClosurePersonRow',
  'PreviewSheetFrame': 'ConstellationPreviewSheetFrame',
  'HiddenItemsSheetFrame': 'FieldHiddenItemsSheetFrame',
  'HiddenItemRow': 'HiddenItemRow',
  'AvailabilityLine': 'OtherProfileAvailabilityLine',
  'AttachmentPreview': 'PendingAttachmentPreview',
  'FileAttachmentChips': 'RoomFileAttachmentChips',
  'SystemLine': 'RoomSystemLine',
  'FullscreenImageViewer': 'TenturaFullscreenImageViewer',
  'FullscreenGallery': 'TenturaFullscreenImageViewer',
  'FeedDayHeader': 'UpdatesFeedDayHeader',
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
  'ActivityInviteCard': 'Canonical invitation decision card.',
  'BeaconParentLinkRow': 'Canonical lineage and hierarchy parent reference.',
  'CapabilityGroupSection': 'Canonical collapsible capability group.',
  'ClosureBookmarkToggle': 'Canonical bookmark control for closure marks.',
  'ClosurePersonRow': 'Canonical person row with closure controls.',
  'ConstellationPreviewSheetFrame': 'Canonical Field preview sheet layout.',
  'FieldHiddenItemsSheetFrame': 'Canonical hidden-items sheet layout.',
  'HiddenItemRow': 'Canonical Field hidden-items row and Show action.',
  'OtherProfileAvailabilityLine': 'Canonical localized availability status.',
  'PendingAttachmentPreview': 'Canonical removable attachment thumbnail.',
  'RoomFileAttachmentChips': 'Canonical file chips for room attachments.',
  'TenturaFullscreenImageViewer': 'Canonical full-screen media viewer.',
  'UpdatesFeedDayHeader': 'Canonical localized feed day heading.',
  '_PinnedInviteCard': 'Binds pinned Activity data to ActivityInviteCard.',
  'UnfocusSheetBody': 'Wraps sheet content with tap-to-unfocus behavior.',
  '_BeaconActivitySheetBody': 'Binds activity state to TenturaSheetBody.',
  '_BeaconCurrentLineSheetBody':
      'Binds the working-line form to TenturaSheetBody.',
  '_BeaconPinnedFactsSheetBody':
      'Binds pinned facts and focus to TenturaSheetBody.',
  '_SharedPhantomHiddenSheetBody':
      'Loads phantom data for FieldHiddenItemsSheetFrame.',
  'ConstellationFieldHiddenSheetBody':
      'Pages Field data for FieldHiddenItemsSheetFrame.',
  'AvailabilitySheetBody':
      'Profile availability editor, not generic sheet layout.',
  'BlockUserSheetBody':
      'Block settings and confirmation, not generic sheet layout.',
  '_AuthorCommitmentSheetBody': 'Read-only content about an author commitment.',
  '_HelpOfferTileSheetBody': 'State-driven help offer details and actions.',
};

// These feature content widgets share a generic private name. Exempt the
// exact declarations, not other `_SheetBody` classes or the rest of the file.
const _featureSheetContentFiles = {
  'features/constellation/ui/widget/constellation_composer_sheet.dart',
  'features/forward_candidate_context/ui/widget/forward_candidate_context_sheet.dart',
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
    if (_allowList.containsKey(name) ||
        (name == '_SheetBody' &&
            _featureSheetContentFiles.contains(
              path.split('packages/client/lib/').last,
            ))) {
      return;
    }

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
