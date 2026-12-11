import 'package:analysis_server_plugin/registry.dart';
import 'package:analyzer/src/lint/registry.dart' show Registry;
import 'package:analyzer_testing/analysis_rule/analysis_rule.dart';
import 'package:tentura_lints/main.dart';
import 'package:test/test.dart' show contains, expect, test;
import 'package:test_reflective_loader/test_reflective_loader.dart';

const _ruleName = 'no_parallel_design_system_widget';
const _flutterImport = "import 'package:flutter/widgets.dart';\n";
const _sectionHeader =
    '$_flutterImport'
    'class _MySectionHeader extends StatelessWidget {}\n';
const _exemptWidgetNames = [
  'RoomSystemLine',
  'BeaconInvolvedPeopleFacePile',
  'OverlappingPeopleAvatars',
  'ClosedRequestBanner',
  'RequestAccessReasonBanner',
  'ActivityInviteCard',
  'BeaconParentLinkRow',
  'CapabilityGroupSection',
  'ClosureBookmarkToggle',
  'ClosurePersonRow',
  'ConstellationPreviewSheetFrame',
  'FieldHiddenItemsSheetFrame',
  'HiddenItemRow',
  'OtherProfileAvailabilityLine',
  'PendingAttachmentPreview',
  'RoomFileAttachmentChips',
  'TenturaFullscreenImageViewer',
  'UpdatesFeedDayHeader',
  '_PinnedInviteCard',
  'UnfocusSheetBody',
  '_BeaconActivitySheetBody',
  '_BeaconCurrentLineSheetBody',
  '_BeaconPinnedFactsSheetBody',
  '_SharedPhantomHiddenSheetBody',
  'ConstellationFieldHiddenSheetBody',
  'AvailabilitySheetBody',
  'BlockUserSheetBody',
  '_AuthorCommitmentSheetBody',
  '_HelpOfferTileSheetBody',
];

_RecordingPluginRegistry _registerPlugin() {
  final registry = _RecordingPluginRegistry();
  TenturaLintsPlugin().register(registry);
  return registry;
}

class _RecordingPluginRegistry extends Registry implements PluginRegistry {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

@reflectiveTest
class DesignSystemWidgetReuseTest extends AnalysisRuleTest {
  @override
  String get testPackageRootPath => '$workspaceRootPath/packages/client';

  @override
  String get testFileName => 'features/foo/ui/widget/foo.dart';

  @override
  bool get dumpAstOnFailures => false;

  // Keep the fixture analyzable before the plugin registers the rule so the
  // baseline failure shows the missing diagnostic at its expected source span.
  @override
  String get analysisRule => _ruleName;

  @override
  void setUp() {
    rule = _registerPlugin().lintRules[_ruleName] ?? rule;
    newPackage('flutter').addFile('lib/widgets.dart', '''
class Key {}

abstract class Widget {
  const Widget({Key? key});
}

class StatelessWidget extends Widget {
  const StatelessWidget({super.key});
}

class StatefulWidget extends Widget {
  const StatefulWidget({super.key});
}
''');
    newPackage('other_widgets').addFile('lib/widgets.dart', '''
class Widget {}
class StatelessWidget extends Widget {}
''');
    super.setUp();
  }

  Future<void> test_reports_feature_class_name_with_reuse_guidance() async {
    const name = '_MySectionHeader';
    await assertDiagnostics(_sectionHeader, [
      lint(
        _sectionHeader.indexOf(name),
        name.length,
        messageContainsAll: [
          RegExp(
            r'_MySectionHeader.*looks like a second.*TenturaSectionHeader'
            r'.*extend.*\(a parameter, a slot or a named constructor\) instead',
          ),
        ],
      ),
    ]);
  }

  Future<void> test_reports_shared_ui_but_allows_other_client_paths() async {
    final sharedUiFile = newFile(
      '$testPackageLibPath/ui/widget/foo.dart',
      _sectionHeader,
    );
    final allowedFiles = [
      for (final path in [
        'lib/design_system/foo.dart',
        'lib/design_system/ui/foo.dart',
        'lib/app/foo.dart',
        'test/features/foo/foo_test.dart',
      ])
        newFile('$testPackageRootPath/$path', _sectionHeader),
    ];

    for (final file in allowedFiles) {
      await assertNoDiagnosticsInFile(file.path);
    }

    const name = '_MySectionHeader';
    await assertDiagnosticsInFile(sharedUiFile.path, [
      lint(
        _sectionHeader.indexOf(name),
        name.length,
        messageContainsAll: ['TenturaSectionHeader'],
      ),
    ]);
  }

  Future<void>
  test_recommends_canonical_widgets_for_every_design_system_role() async {
    const roles = {
      'SectionHeader': 'TenturaSectionHeader',
      'CountBadge': 'TenturaCountBadge',
      'Badge': 'TenturaCountBadge',
      'EmptyState': 'TenturaEmptyState',
      'ConfirmDialog': 'TenturaConfirmDialog',
      'AvatarStack': 'TenturaAvatarStack',
      'FacePile': 'TenturaAvatarStack',
      'TopBar': 'TenturaTopBar',
      'AppBar': 'TenturaTopBar',
      'SheetActions': 'TenturaSheetActions',
      'MenuGroup': 'TenturaMenuGroup',
      'MenuTile': 'TenturaMenuTile',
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
    final source = [
      _flutterImport,
      for (final suffix in roles.keys)
        'class _Foo$suffix extends StatelessWidget {}',
      'class _FooBanner extends StatelessWidget {}',
      'class _FooNotice extends StatefulWidget {}',
      'class FooSectionHeader {}',
      'class FooEmptyState extends Object {}',
    ].join('\n');

    await assertDiagnostics(source, [
      for (final role in roles.entries)
        lint(
          source.indexOf('_Foo${role.key} '),
          '_Foo${role.key}'.length,
          messageContainsAll: [role.value],
        ),
    ]);
  }

  Future<void>
  test_face_pile_roles_use_the_shared_stack_and_allow_adapters() async {
    const duplicates = ['_FooAvatarStack', '_FooFacePile', '_FooAvatarStrip'];
    final source = [
      _flutterImport,
      for (final name in [
        ...duplicates,
        'OverlappingPeopleAvatars',
        'BeaconInvolvedPeopleFacePile',
      ])
        'class $name extends StatelessWidget {}',
    ].join('\n');

    await assertDiagnostics(source, [
      for (final name in duplicates)
        lint(
          source.indexOf(name),
          name.length,
          messageContainsAll: ['TenturaAvatarStack'],
        ),
    ]);
  }

  Future<void> test_reports_duplicate_dismiss_and_unread_widgets() async {
    const roles = {
      '_FooDismissButton': 'TenturaDismissButton',
      '_FooDismissControl': 'TenturaDismissButton',
      '_FooUnreadDot': 'TenturaUnreadDot',
    };
    const source =
        '''
$_flutterImport
import 'package:other_widgets/widgets.dart' as other;

abstract class _ActivityWidget extends StatelessWidget {}
class _FooDismissButton extends StatelessWidget {}
class _FooDismissControl extends _ActivityWidget {}
class _FooUnreadDot extends StatefulWidget {}

class _DismissButton {}
class _DismissControl extends Object {}
class _UnreadDot extends other.StatelessWidget {}
class _DismissButtonLabel extends StatelessWidget {}
class _UnreadDotLegend extends Widget {}
''';

    final designSystemFile = newFile(
      '$testPackageLibPath/design_system/components/activity_controls.dart',
      source,
    );
    await assertNoDiagnosticsInFile(designSystemFile.path);
    await assertDiagnostics(source, [
      for (final MapEntry(key: name, value: canonical) in roles.entries)
        lint(
          source.indexOf(name),
          name.length,
          messageContainsAll: [canonical],
        ),
    ]);
  }

  Future<void>
  test_feature_list_rows_recommend_the_design_system_list_row() async {
    const duplicate =
        '$_flutterImport'
        'class _FooListRow extends StatelessWidget {}';
    final canonical = newFile(
      '$testPackageLibPath/design_system/components/tentura_list_row.dart',
      '$_flutterImport'
          'class TenturaListRow extends StatelessWidget {}',
    );
    final feature = newFile(
      '$testPackageLibPath/features/people/ui/person_list_row.dart',
      duplicate,
    );
    await assertNoDiagnosticsInFile(canonical.path);
    await assertDiagnosticsInFile(feature.path, [
      lint(
        duplicate.indexOf('_FooListRow'),
        '_FooListRow'.length,
        messageContainsAll: [
          '`_FooListRow` looks like a second `TenturaListRow`: '
              'extend `TenturaListRow` (a parameter, a slot or a named '
              'constructor) instead.',
        ],
      ),
    ]);
  }

  Future<void>
  test_generic_sheet_body_exception_is_specific_to_its_declarations() async {
    const name = '_SheetBody';
    const duplicate = '_DuplicateSheetBody';
    const source =
        '$_flutterImport'
        'class $name extends StatelessWidget {}\n'
        'class $duplicate extends StatelessWidget {}';
    final diagnostics = [
      for (final widget in [name, duplicate])
        lint(
          source.indexOf(widget),
          widget.length,
          messageContainsAll: ['TenturaSheetBody'],
        ),
    ];
    await assertDiagnostics(source, diagnostics);
    for (final path in [
      'features/constellation/ui/widget/constellation_composer_sheet.dart',
      'features/forward_candidate_context/ui/widget/forward_candidate_context_sheet.dart',
    ]) {
      final file = newFile('$testPackageLibPath/$path', source);
      await assertDiagnosticsInFile(file.path, [diagnostics.last]);
    }
  }

  Future<void> test_exempt_widgets_can_move_without_exempting_the_file() async {
    final exemptDeclarations = [
      _flutterImport,
      for (final name in _exemptWidgetNames)
        'class $name extends StatelessWidget {}',
    ].join('\n');
    final featureFile = newFile(
      '$testPackageLibPath/features/foo/ui/exempt_widgets.dart',
      exemptDeclarations,
    );
    const name = '_OtherFacePile';
    final source =
        '$exemptDeclarations\nclass $name extends StatelessWidget {}';
    final mixedFiles = [
      for (final path in [
        'features/foo/ui/face_piles.dart',
        'features/other/ui/x.dart',
      ])
        newFile('$testPackageLibPath/$path', source),
    ];

    await assertNoDiagnosticsInFile(featureFile.path);
    for (final file in mixedFiles) {
      await assertDiagnosticsInFile(file.path, [
        lint(
          source.indexOf(name),
          name.length,
          messageContainsAll: ['TenturaAvatarStack'],
        ),
      ]);
    }
  }

  Future<void>
  test_resolves_prefixed_and_indirect_flutter_widget_types() async {
    const source = '''
import 'package:flutter/widgets.dart' as w;
import 'package:other_widgets/widgets.dart' as other;

class StatelessWidget {}
class _LocalSectionHeader extends StatelessWidget {}
class _ExternalSectionHeader extends other.StatelessWidget {}
class _ExternalCountBadge implements other.Widget {}

abstract class _Base extends w.StatelessWidget {}
class _FooEmptyState extends _Base {}
class _FooConfirmDialog extends w.StatefulWidget {}
class _FooTopBar extends w.StatelessWidget {}
''';

    await assertDiagnostics(source, [
      for (final (name, canonical) in [
        ('_FooEmptyState', 'TenturaEmptyState'),
        ('_FooConfirmDialog', 'TenturaConfirmDialog'),
        ('_FooTopBar', 'TenturaTopBar'),
      ])
        lint(
          source.indexOf(name),
          name.length,
          messageContainsAll: [canonical],
        ),
    ]);
  }

  Future<void>
  test_reports_class_once_when_it_has_only_named_constructors() async {
    const source =
        '''
$_flutterImport
class _FooSectionHeader extends StatelessWidget {
  const _FooSectionHeader.compact({super.key});
  _FooSectionHeader.large();
}

Widget sectionHeader(Key key) => _FooSectionHeader.compact(key: key);
''';
    const name = '_FooSectionHeader';

    await assertDiagnostics(source, [
      lint(
        source.indexOf(name),
        name.length,
        messageContainsAll: ['TenturaSectionHeader'],
      ),
    ]);
  }
}

void main() {
  defineReflectiveSuite(() {
    defineReflectiveTests(DesignSystemWidgetReuseTest);
  });
  test('plugin registers the design-system widget reuse lint', () {
    expect(_registerPlugin().lintRules.keys, contains(_ruleName));
  });
}
