import 'dart:io';
import 'dart:isolate';

import 'package:analysis_server_plugin/registry.dart';
import 'package:analyzer/dart/analysis/analysis_context_collection.dart';
import 'package:analyzer/file_system/physical_file_system.dart';
import 'package:analyzer/src/dart/analysis/analysis_options.dart';
import 'package:analyzer/src/lint/config.dart' show ConfiguredSeverity;
import 'package:analyzer/src/lint/registry.dart' show Registry;
import 'package:analyzer_testing/analysis_rule/analysis_rule.dart';
import 'package:tentura_lints/main.dart';
import 'package:test/test.dart';
import 'package:test_reflective_loader/test_reflective_loader.dart';

const _ruleName = 'no_raw_overlay_in_features';
const _clientPackage = 'packages/client';
const _emojiPicker = 'lib/features/emoji/ui/widget/emoji_picker_button.dart';
const _modalSheet =
    'showModalBottomSheet(context: context, builder: (_) => const SizedBox())';
const _bottomSheet =
    'showBottomSheet(context: context, builder: (_) => const SizedBox())';
const _menu = 'showMenu(context: context, position: position, items: [])';
const _popupWithChild =
    'PopupMenuButton(child: const SizedBox(), itemBuilder: (_) => [])';
const _dialog = 'AlertDialog()';
const _dialogs = [
  _dialog,
  'const AlertDialog()',
  'AlertDialog.adaptive()',
  'SimpleDialog()',
];
const _sheetReplacements = [
  'showTenturaAdaptiveSheet',
  'TenturaSheetHeader',
  'TenturaSheetActions',
];
const _dialogReplacements = [
  'TenturaConfirmDialog.show',
  'TenturaTextPromptDialog',
];
const _menuReplacements = ['showAnchoredPopupMenu', 'showPointerPopupMenu'];

void main() {
  defineReflectiveSuite(() {
    defineReflectiveTests(RawOverlayScopeTest);
  });
  test('the analyzer plugin registers the raw overlay diagnostic', () {
    expect(_registerPlugin().lintRules.keys, contains(_ruleName));
  });
  test(
    'the client enables the raw overlay diagnostic in effective options',
    () async {
      final root = await _repositoryRoot();
      final provider = PhysicalResourceProvider.INSTANCE;
      final feature = provider.getFile(
        root.resolve('$_clientPackage/$_emojiPicker').toFilePath(),
      );
      final collection = AnalysisContextCollection(
        includedPaths: [feature.path],
      );
      addTearDown(collection.dispose);
      final context = collection.contextFor(feature.path);
      final options =
          context.getAnalysisOptionsForFile(feature) as AnalysisOptionsImpl;
      final enabledRules = {
        for (final plugin in options.pluginConfigurations)
          if (plugin.name == 'tentura_lints' && plugin.isEnabled)
            for (final config in plugin.diagnosticConfigs.values)
              if (config.severity != ConfiguredSeverity.disable) config.name,
      };
      expect(enabledRules, contains(_ruleName));
    },
  );
  test(
    'the checked-in client baseline has one count for the raw overlay rule',
    () async {
      final root = await _repositoryRoot();
      final baseline = File.fromUri(
        root.resolve('scripts/custom-lint-baseline.txt'),
      );
      final rows = (await baseline.readAsLines())
          .map((line) => line.trim().split(RegExp(r'\s+')))
          .where(
            (fields) =>
                fields.length >= 2 &&
                fields[0] == _clientPackage &&
                fields[1] == _ruleName,
          );
      expect(rows, hasLength(1));
      expect(rows.single, [_clientPackage, _ruleName, matches(r'^\d+$')]);
    },
  );
}

Future<Uri> _repositoryRoot() async {
  final plugin = await Isolate.resolvePackageUri(
    Uri.parse('package:tentura_lints/main.dart'),
  );
  return plugin!.resolve('../../../');
}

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
class RawOverlayScopeTest extends AnalysisRuleTest {
  @override
  String get testPackageRootPath => '$workspaceRootPath/packages/client';

  @override
  String get testFileName => 'features/example/ui/overlays.dart';

  // Resolve the fixtures even on the baseline, before this rule is registered.
  @override
  String get analysisRule => _ruleName;

  @override
  void setUp() {
    rule = _registerPlugin().lintRules[_ruleName] ?? rule;
    final flutter = newPackage('flutter');
    flutter.addFile('lib/material.dart', '''
export 'src/material/bottom_sheet.dart';
export 'src/material/dialog.dart';
export 'src/material/popup_menu.dart';
export 'src/widgets/framework.dart';
''');
    flutter.addFile('lib/src/widgets/framework.dart', '''
abstract class Widget {
  const Widget();
}

class SizedBox extends Widget {
  const SizedBox();
}

abstract class StatelessWidget extends Widget {
  const StatelessWidget();
}

abstract class StatefulWidget extends Widget {
  const StatefulWidget();
}

class BuildContext {}
typedef WidgetBuilder = Widget Function(BuildContext);
''');
    flutter.addFile('lib/src/material/bottom_sheet.dart', '''
import '../widgets/framework.dart';

class PersistentBottomSheetController {}

Future<T?> showModalBottomSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
}) async => null;

PersistentBottomSheetController showBottomSheet({
  required BuildContext context,
  required WidgetBuilder builder,
}) => PersistentBottomSheetController();
''');
    flutter.addFile('lib/src/material/popup_menu.dart', '''
import '../widgets/framework.dart';

class RelativeRect {}
abstract class PopupMenuEntry<T> extends StatefulWidget {}

Future<T?> showMenu<T>({
  required BuildContext context,
  required RelativeRect position,
  required List<PopupMenuEntry<T>> items,
}) async => null;

class PopupMenuButton<T> extends StatefulWidget {
  const PopupMenuButton({
    Widget? child,
    Widget? icon,
    required List<PopupMenuEntry<T>> Function(BuildContext) itemBuilder,
  });
}
''');
    flutter.addFile('lib/src/material/dialog.dart', '''
import '../widgets/framework.dart';

class AlertDialog extends StatelessWidget {
  const AlertDialog({Widget? title});
  const AlertDialog.adaptive({Widget? title});
}

class SimpleDialog extends StatelessWidget {
  const SimpleDialog();
}
''');
    super.setUp();
  }

  Future<void> test_modal_bottom_sheet_requires_the_sheet_components() async {
    await _expectOverlaysOnlyInFeatures(
      _overlayFixture([_modalSheet]),
      {_modalSheet: _sheetReplacements},
    );
  }

  Future<void>
  test_persistent_bottom_sheet_requires_the_sheet_components() async {
    await _expectOverlaysOnlyInFeatures(
      _overlayFixture([_bottomSheet]),
      {_bottomSheet: _sheetReplacements},
    );
  }

  Future<void> test_show_menu_requires_the_design_system_menu_helpers() async {
    await _expectOverlaysOnlyInFeatures(
      _overlayFixture([_menu]),
      {_menu: _menuReplacements},
    );
  }

  Future<void>
  test_dialog_constructions_each_require_the_dialog_helpers() async {
    await _expectOverlaysOnlyInFeatures(
      _overlayFixture(_dialogs),
      {for (final dialog in _dialogs) dialog: _dialogReplacements},
    );
  }

  Future<void>
  test_popup_menu_button_requires_the_menu_helpers_only_with_child() async {
    final withChild = _overlayFixture([_popupWithChild]);
    await _expectClean('lib/design_system/popup_menu.dart', withChild);
    await _expectClean(_emojiPicker, withChild);
    const allowed = [
      'PopupMenuButton(icon: const SizedBox(), itemBuilder: (_) => [])',
      'PopupMenuButton(itemBuilder: (_) => [])',
    ];
    final allowedSource = _overlayFixture(allowed);
    await _expectClean(
      'lib/features/example/ui/allowed_menus.dart',
      allowedSource,
    );
    await _expectOverlays(
      'lib/$testFileName',
      _overlayFixture([_popupWithChild, ...allowed]),
      {_popupWithChild: _menuReplacements},
    );
  }

  Future<void>
  test_shared_ui_requires_overlay_helpers_but_app_and_tests_are_exempt() async {
    final source = _overlayFixture([_modalSheet]);
    await _expectClean('lib/app/overlay.dart', source);
    await _expectClean('test/overlay_test.dart', source);
    await _expectOverlays('lib/ui/overlay.dart', source, {
      _modalSheet: _sheetReplacements,
    });
  }

  Future<void>
  test_every_raw_overlay_is_exempt_in_emoji_picker_and_reported_in_neighboring_feature() async {
    final overlays = {
      _modalSheet: _sheetReplacements,
      _bottomSheet: _sheetReplacements,
      _menu: _menuReplacements,
      _popupWithChild: _menuReplacements,
      for (final dialog in _dialogs) dialog: _dialogReplacements,
    };
    final source = _overlayFixture(overlays.keys);
    await _expectClean(_emojiPicker, source);
    await _expectOverlays(
      'lib/features/emoji/ui/widget/other_button.dart',
      source,
      overlays,
    );
  }

  Future<void>
  test_prefixed_flutter_imports_still_require_overlay_helpers() async {
    const overlays = {
      _modalSheet: _sheetReplacements,
      _menu: _menuReplacements,
      _dialog: _dialogReplacements,
      _popupWithChild: _menuReplacements,
    };
    final prefixedOverlays = {
      for (final entry in overlays.entries)
        'm.${entry.key.replaceAll('const SizedBox()', 'const m.SizedBox()')}':
            entry.value,
    };
    await _expectOverlays(
      'lib/$testFileName',
      _overlayFixture(prefixedOverlays.keys, prefix: 'm.'),
      prefixedOverlays,
    );
  }

  Future<void>
  test_dialog_subclass_instances_require_the_dialog_helpers() async {
    const creation = '_FeatureDialog(title: const SizedBox())';
    const source =
        '''
import 'package:flutter/material.dart';

class _FeatureDialog extends AlertDialog {
  const _FeatureDialog({super.title});
}

Widget buildDialog() => $creation;
''';
    await _expectOverlays('lib/$testFileName', source, {
      creation: _dialogReplacements,
    });
  }

  Future<void>
  test_local_apis_with_flutter_names_are_allowed_alongside_flutter_apis() async {
    const source =
        '''
import 'package:flutter/material.dart' as m;

void showMenu() {}
void showModalBottomSheet() {}
class AlertDialog extends m.Widget {}
class PopupMenuButton extends m.Widget {
  PopupMenuButton({required m.Widget child});
}

void buildOverlays(m.RelativeRect position, m.BuildContext context) {
  showMenu();
  showModalBottomSheet();
  AlertDialog();
  PopupMenuButton(child: const m.SizedBox());
  m.$_menu;
}
''';
    await _expectOverlays('lib/$testFileName', source, {
      'm.$_menu': _menuReplacements,
    });
  }

  Future<void> _expectOverlaysOnlyInFeatures(
    String source,
    Map<String, List<String>> overlays,
  ) async {
    await _expectClean('lib/design_system/overlays.dart', source);
    await _expectOverlays('lib/$testFileName', source, overlays);
  }

  Future<void> _expectClean(String path, String source) async {
    final file = newFile('$testPackageRootPath/$path', source);
    await assertNoDiagnosticsInFile(file.path);
  }

  Future<void> _expectOverlays(
    String path,
    String source,
    Map<String, List<String>> overlays,
  ) async {
    final file = newFile('$testPackageRootPath/$path', source);
    final result = await resolveFile(file.path);
    expect(
      result.diagnostics.map(
        (diagnostic) => diagnostic.diagnosticCode.lowerCaseName,
      ),
      orderedEquals(List.filled(overlays.length, _ruleName)),
      reason: 'In $path, expected one $_ruleName for each of ${overlays.keys}.',
    );
    for (final MapEntry(key: expression, value: replacements)
        in overlays.entries) {
      final offset = source.indexOf(expression);
      // A diagnostic may point at the callee or highlight the whole call.
      final onExpression = result.diagnostics.where(
        (diagnostic) =>
            diagnostic.offset >= offset &&
            diagnostic.offset + diagnostic.length <= offset + expression.length,
      );
      expect(
        onExpression,
        hasLength(1),
        reason: 'Expected one lint on $expression.',
      );
      expect(
        onExpression.single.message,
        allOf(replacements.map(contains).toList()),
      );
    }
  }
}

String _overlayFixture(Iterable<String> expressions, {String prefix = ''}) {
  final importPrefix = prefix.isEmpty ? '' : ' as ${prefix.split('.').first}';
  return '''
import 'package:flutter/material.dart'$importPrefix;

void buildOverlays(${prefix}BuildContext context, ${prefix}RelativeRect position) {
${expressions.map((expression) => '  $expression;').join('\n')}
}
''';
}
