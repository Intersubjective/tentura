@Tags(['repo-files'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../support/client_l10n_generation.dart';

const _feedKeys = [
  'postDraftEyebrow',
  'postDraftEdited',
  'postDraftUntitled',
  'postDraftContinue',
  'postArchivedTag',
  'postCardEndedOn',
  'postCardView',
  'postsEmptyActiveTitle',
  'postsEmptyActiveBody',
  'postsEmptyMineTitle',
  'postsEmptyDraftsTitle',
  'postsEmptyDraftsBody',
  'postsEmptyArchivedTitle',
  'postsEmptyArchivedBody',
];

void main() {
  test(
    'both Posts catalogs ship the output of a fresh localization generation',
    () async {
      final current = readGeneratedLocalizations('.');
      final fresh = await regenerateLocalizations();
      expect(
        fresh.keys,
        containsAll(['l10n.dart', 'l10n_en.dart', 'l10n_ru.dart']),
      );
      expect(
        [
          for (final name in {...current.keys, ...fresh.keys})
            if (current[name] != fresh[name]) name,
        ],
        isEmpty,
        reason: 'checked-out generated output differs from flutter gen-l10n',
      );
      final missing = <String>[];
      for (final locale in ['en', 'ru']) {
        final arb = File('l10n/app_$locale.arb');
        final catalog =
            jsonDecode(arb.readAsStringSync()) as Map<String, dynamic>;
        for (final key in _feedKeys) {
          final value = catalog[key];
          if (value is! String || value.trim().isEmpty)
            missing.add('${arb.path}: $key');
        }
      }
      expect(missing, isEmpty);
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
