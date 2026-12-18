@TestOn('vm')
library;

import 'dart:convert';
import 'dart:io';

import 'package:analyzer/dart/analysis/analysis_context_collection.dart';
import 'package:analyzer/dart/analysis/results.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/analyzer_sdk.dart';

const _designSystem =
    'package:tentura/design_system/tentura_design_system.dart';

void main() {
  group('Floating Field chrome', () {
    test(
      'exports the floating shadow token with separate light and dark recipes',
      () async {
        final path = File(
          'test/design_system/tentura_shadows_test.dart',
        ).absolute.path;
        // Resolve the public export, as in tentura_component_api_test.dart.
        // The baseline can then fail an API assertion without failing to load.
        final contexts = AnalysisContextCollection(
          includedPaths: [path],
          sdkPath: analyzerSdkPath,
        );
        try {
          final result = await contexts
              .contextFor(path)
              .currentSession
              .getLibraryByUri(_designSystem);
          if (result is! LibraryElementResult) {
            fail('The design-system library could not be resolved: $result');
          }
          final shadows = result.element.exportNamespace.get2('TenturaShadows');
          expect(
            shadows,
            isA<ClassElement>(),
            reason: 'Export TenturaShadows from the design system.',
          );
          expect(
            (shadows as ClassElement).getMethod('floating')?.isStatic,
            isTrue,
            reason: 'Expose TenturaShadows.floating as a shared token.',
          );
        } finally {
          await contexts.dispose();
        }

        // Compile the actual call only once the public API is available.
        final scratch = Directory.systemTemp.createTempSync('tentura-shadows-');
        addTearDown(() => scratch.deleteSync(recursive: true));
        final fixture = File(
          'test/design_system/fixtures/tentura_floating_shadow_probe.dart',
        ).absolute;
        final launcher =
            File.fromUri(scratch.uri.resolve('floating_shadow_test.dart'))
              ..writeAsStringSync('''
import '$_designSystem';
import '${fixture.uri}';

void main() => registerFloatingShadowProbe(TenturaShadows.floating);
''');
        // Use the same Flutter installation as the outer test runner, not
        // a launcher shim on PATH.
        final flutterRoot = Platform.environment['FLUTTER_ROOT'];
        if (flutterRoot == null || flutterRoot.isEmpty) {
          fail('Run the floating shadow test with flutter test.');
        }
        final executable = Platform.isWindows ? 'flutter.bat' : 'flutter';
        final flutter = File.fromUri(
          Directory(flutterRoot).absolute.uri.resolve('bin/$executable'),
        );
        final process = await Process.start(flutter.path, [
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
            fail('The floating shadow probe did not finish in 90 seconds');
          },
        );
        expect(exitCode, 0, reason: '${await stdout}\n${await stderr}');
      },
      timeout: const Timeout(Duration(minutes: 2)),
    );
  });
}
