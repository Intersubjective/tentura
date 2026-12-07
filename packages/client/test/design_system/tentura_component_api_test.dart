import 'dart:convert';
import 'dart:io';

import 'package:analyzer/dart/analysis/analysis_context_collection.dart';
import 'package:analyzer/dart/analysis/results.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:flutter_test/flutter_test.dart';

const _designSystem =
    'package:tentura/design_system/tentura_design_system.dart';

void main() {
  group('Component styling', () {
    const styleTypes = ['TenturaButtonStyles', 'TenturaBadgeStyles'];
    late Set<String> attentionStyles;
    late Set<String> countVariants;
    late List<String?> colorArguments;

    setUpAll(() async {
      final flutter = await Process.run('which', ['flutter']);
      expect(flutter.exitCode, 0, reason: flutter.stderr.toString());
      final executable = File((flutter.stdout as String).trim());
      final bin = File(executable.resolveSymbolicLinksSync()).parent;
      final path = File(
        'test/design_system/tentura_component_api_test.dart',
      ).absolute.path;
      final contexts = AnalysisContextCollection(
        includedPaths: [path],
        sdkPath: '${bin.path}/cache/dart-sdk',
      );
      try {
        final result = await contexts
            .contextFor(path)
            .currentSession
            .getLibraryByUri(_designSystem);
        if (result is! LibraryElementResult) {
          fail('The design-system library could not be resolved: $result');
        }
        final exports = result.element.exportNamespace;
        attentionStyles = {
          for (final name in styleTypes)
            if (exports.get2(name) case final InstanceElement style)
              if (style.getMethod('attention')?.isStatic == true) name,
        };
        final countBadge = exports.get2('TenturaCountBadge');
        if (countBadge is! ClassElement) {
          fail('The design-system library must export TenturaCountBadge');
        }
        final constructors = countBadge.constructors.where(
          (ctor) => !ctor.isPrivate,
        );
        countVariants = {for (final ctor in constructors) ctor.name ?? 'new'};
        colorArguments = [
          for (final ctor in constructors)
            for (final parameter in ctor.formalParameters)
              if (parameter.name == 'backgroundColor' ||
                  parameter.type.element?.name == 'Color')
                parameter.name,
        ];
      } finally {
        await contexts.dispose();
      }
    });

    test(
      'count badges expose only semantic constructors without a color argument',
      () {
        expect(
          {'constructors': countVariants, 'color arguments': colorArguments},
          {
            'constructors': {'neutral', 'attention'},
            'color arguments': isEmpty,
          },
        );
      },
    );

    test(
      'attention styles and named count badge variants render their colors and sizes',
      () async {
        String attentionStyle(String name) =>
            attentionStyles.contains(name) ? '$name.attention' : '(_) => null';

        String badgeVariant(String name) => countVariants.contains(name)
            ? '(count) => TenturaCountBadge.$name(count: count)'
            : '(_) => null';

        final fixture = File(
          'test/design_system/fixtures/tentura_component_styles_probe.dart',
        ).absolute;
        final scratch = Directory.systemTemp.createTempSync(
          'tentura-component-styles-',
        );
        addTearDown(() => scratch.deleteSync(recursive: true));
        // Compile ordinary calls for APIs exported by the package. Until an API
        // exists, render the control without its opt-in so the widget assertion
        // can show the missing behavior without a compiler error.
        final launcher =
            File.fromUri(scratch.uri.resolve('component_styles_test.dart'))
              ..writeAsStringSync('''
import '$_designSystem';
import '${fixture.uri}';

void main() => registerComponentStyles(
  buttonStyle: ${attentionStyle('TenturaButtonStyles')},
  badgeStyle: ${attentionStyle('TenturaBadgeStyles')},
  neutralCount: ${badgeVariant('neutral')},
  attentionCount: ${badgeVariant('attention')},
);
''');
        // This subprocess is part of the invoking test run and uses its
        // package configuration without running pub or rebuilding test assets.
        final process = await Process.start('flutter', [
          'test',
          '--no-pub',
          '--no-test-assets',
          '--reporter=expanded',
          launcher.path,
        ]);
        final stdout = process.stdout.transform(utf8.decoder).join();
        final stderr = process.stderr.transform(utf8.decoder).join();
        final exitCode = await process.exitCode.timeout(
          const Duration(seconds: 90),
          onTimeout: () {
            process.kill(ProcessSignal.sigkill);
            fail('The component widget tests did not finish in 90 seconds');
          },
        );
        expect(exitCode, 0, reason: '${await stdout}\n${await stderr}');
      },
      timeout: const Timeout(Duration(minutes: 2)),
    );
  });
}
