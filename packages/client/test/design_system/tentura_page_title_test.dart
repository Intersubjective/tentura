import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'fixtures/tentura_page_title_probe.dart';

const _component = 'design_system/components/tentura_page_title.dart';

void main() {
  group('Page title content and sliver scrolling', () {
    // The public API is absent on the baseline. Run the same widget tests
    // without the new component, so their render assertions report what is
    // missing. Only generate an import once the component library is present.
    if (!File('lib/$_component').existsSync()) {
      registerPageTitleTests(box: null, sliver: null);
      return;
    }

    test(
      'renders the box and sliver through the public constructors',
      () async {
        final fixture = File(
          'test/design_system/fixtures/tentura_page_title_probe.dart',
        ).absolute;
        final scratch = Directory.systemTemp.createTempSync(
          'tentura-page-title-',
        );
        addTearDown(() => scratch.deleteSync(recursive: true));
        final launcher =
            File.fromUri(scratch.uri.resolve('page_title_test.dart'))
              ..writeAsStringSync('''
import 'package:tentura/$_component';
import '${fixture.uri}';

void main() => registerPageTitleTests(
  box: TenturaPageTitle.new,
  sliver: TenturaPageTitle.sliver,
);
''');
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
            fail('The page title widget tests did not finish in 90 seconds');
          },
        );
        expect(exitCode, 0, reason: '${await stdout}\n${await stderr}');
      },
      timeout: const Timeout(Duration(minutes: 2)),
    );
  });
}
