import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final index = File('web/index.html').readAsStringSync();
  final scripts = RegExp(
    r'<script\b([^>]*)>([\s\S]*?)</script>',
    caseSensitive: false,
  ).allMatches(index).toList();

  test('the web shell keeps app bootstrap without loading Google Maps', () {
    expect(
      scripts.map((script) => script[1]),
      contains(contains('flutter_bootstrap.js')),
    );
    final inlineLoaders = scripts
        .map((script) => script[2]!)
        .where(
          (body) =>
              body.contains('maps.googleapis.com') &&
              RegExp(
                r'''createElement\s*\(\s*['"]script['"]''',
              ).hasMatch(body) &&
              RegExp(r'\.append(?:Child)?\s*\(').hasMatch(body),
        );
    expect(
      inlineLoaders,
      isEmpty,
      reason: 'No startup IIFE may append a Maps script',
    );
    expect(
      scripts.map((script) => script[1]),
      everyElement(isNot(contains('maps.googleapis.com'))),
    );
  });

  test('the web shell keeps the app cache worker without starting push', () {
    final inline = scripts.map((script) => script[2]!);
    expect(
      inline,
      contains(
        matches(
          r'''serviceWorker\s*\.\s*register\s*\(\s*['"]/tentura-app-cache-sw\.js['"]''',
        ),
      ),
    );
    final onLoad = RegExp(
      r'''window\s*\.\s*addEventListener\s*\(\s*['"]load['"]''',
    );
    final registersMessaging = RegExp(
      r'''serviceWorker\s*\.\s*register\s*\(\s*['"]/?firebase-messaging-sw\.js['"]''',
    );
    expect(
      inline.where(
        (body) => onLoad.hasMatch(body) && registersMessaging.hasMatch(body),
      ),
      isEmpty,
      reason: 'Window load must not register the messaging service worker',
    );
    expect(
      inline,
      everyElement(isNot(matches(registersMessaging))),
      reason:
          'The shell must not register messaging through another startup handler either',
    );
  });
}
