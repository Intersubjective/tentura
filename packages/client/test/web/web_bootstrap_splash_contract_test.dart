import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/design_system/tentura_colors.dart';
import 'package:tentura/ui/l10n/l10n_en.dart' show L10nEn;
import 'package:tentura/ui/l10n/l10n_ru.dart' show L10nRu;

/// Pre-Flutter web shell loading UI in [File('web/index.html')], #1487.
void main() {
  final index = File('web/index.html').readAsStringSync();
  final en = L10nEn();
  final ru = L10nRu();

  test('index.html keeps build bootstrap placeholders intact', () {
    expect(index, contains(r'<base href="$FLUTTER_BASE_HREF">'));
    expect(
      index,
      contains('flutter_bootstrap.js?v=0.0.0-dev'),
    );
    expect(
      'flutter_bootstrap.js?v=0.0.0-dev'.allMatches(index),
      hasLength(1),
    );
    expect(index, contains('id="splash-screen-style"'));
    expect(index, contains('id="splash"'));
  });

  test('bootstrap copy matches canonical l10n strings (EN + RU)', () {
    expect(index, contains(en.webBootstrapLoadingStatus));
    expect(index, contains(en.webBootstrapSlowConnectionHint));
    expect(index, contains(ru.webBootstrapLoadingStatus));
    expect(index, contains(ru.webBootstrapSlowConnectionHint));
  });

  test('shell colours use approved palette bg and textMuted (B2 surface)', () {
    String hex(Color c) =>
        '#${c.toARGB32().toRadixString(16).padLeft(8, '0').substring(2).toUpperCase()}';

    final lightBg = hex(TenturaColorPalette.light.bg);
    final lightMuted = hex(TenturaColorPalette.light.textMuted);
    final darkBg = hex(TenturaColorPalette.dark.bg);
    final darkMuted = hex(TenturaColorPalette.dark.textMuted);

    expect(index, contains('--tentura-shell-surface: $lightBg'));
    expect(index, contains('--tentura-shell-text-muted: $lightMuted'));
    expect(index, contains('--tentura-shell-surface: $darkBg'));
    expect(index, contains('--tentura-shell-text-muted: $darkMuted'));
  });

  test('removeSplashFromWeb disposes bootstrap status and timers', () {
    final script = RegExp(
      r'<script id="splash-screen-script">([\s\S]*?)</script>',
    ).firstMatch(index)?.group(1);
    expect(script, isNotNull);
    expect(script, contains('function disposeWebBootstrapStatus'));
    expect(script, contains('clearTimeout(webBootstrapHintTimer)'));
    expect(script, contains('disposeWebBootstrapStatus();'));
    expect(script, contains('web-bootstrap-status'));
  });

  test('delayed hint, reduced motion, and immediate indicator markup', () {
    expect(index, contains('HINT_DELAY_MS = 5000'));
    expect(index, contains('web-bootstrap-spinner'));
    expect(index, contains('prefers-reduced-motion: reduce'));
    expect(index, contains('web-bootstrap-status-text'));
    expect(index, contains('web-bootstrap-hint-visible'));
    expect(index, contains('id="web-bootstrap-status-script"'));
  });

  test('web bootstrap status script behaves (node)', () async {
    final script = File('test/web/web_bootstrap_splash_test.mjs');
    if (!script.existsSync()) {
      fail('run from packages/client');
    }
    try {
      final nodeVersion = await Process.run('node', ['--version']);
      if (nodeVersion.exitCode != 0) {
        markTestSkipped('node is not usable');
        return;
      }
    } on ProcessException {
      markTestSkipped('node is not installed');
      return;
    }
    final result = await Process.run('node', ['--test', script.path]);
    expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
  });

  test('ARB locales define web bootstrap keys', () {
    final enArb =
        jsonDecode(File('l10n/app_en.arb').readAsStringSync())
            as Map<String, dynamic>;
    final ruArb =
        jsonDecode(File('l10n/app_ru.arb').readAsStringSync())
            as Map<String, dynamic>;
    for (final key in [
      'webBootstrapLoadingStatus',
      'webBootstrapSlowConnectionHint',
    ]) {
      expect(enArb[key], isA<String>(), reason: 'en $key');
      expect(ruArb[key], isA<String>(), reason: 'ru $key');
    }
    expect(en.webBootstrapLoadingStatus, enArb['webBootstrapLoadingStatus']);
    expect(
      ru.webBootstrapSlowConnectionHint,
      ruArb['webBootstrapSlowConnectionHint'],
    );
  });
}
