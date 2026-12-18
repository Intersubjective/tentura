@Tags(['repo-files'])
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

const _surfaces = [
  'requests list',
  'request detail',
  'activity',
  'posts list',
  'post detail',
  'people',
  'profile',
  'field list',
  'field sheets',
  'app bar',
  'bottom bar',
  'side rail',
  'request cards',
  'person rows',
  'post cards',
  'section card groups',
];

// Read either a long-form results table (Surface, Width, Theme, Locale,
// Result) or one with a column per combination (e.g. "375 light EN").
Iterable<Map<String, String>> _rows(List<String> lines) sync* {
  var columns = <String>[];
  for (final line in lines) {
    if (!line.trim().startsWith('|')) {
      columns = [];
      continue;
    }
    final cells = line
        .trim()
        .split('|')
        .skip(1)
        .map((s) => s.replaceAll(RegExp('[*`]'), '').trim().toLowerCase())
        .toList();
    if (cells.contains('surface')) {
      columns = cells;
      continue;
    }
    if (columns.isEmpty || cells.first.startsWith(RegExp(':?-{2,}'))) continue;
    if (columns.last.isEmpty) columns.removeLast();
    expect(cells.length, greaterThanOrEqualTo(columns.length), reason: line);
    yield Map.fromIterables(columns, cells.take(columns.length));
  }
}

void main() {
  test(
    'Every surface has a measured outcome or explained chrome absence and each finding has a disposition',
    () {
      final audit = File('../../docs/plans/redesign-b2-alignment-audit.md');
      expect(
        audit.existsSync(),
        isTrue,
        reason:
            'The cross-app alignment audit must publish results for all 256 cells.',
      );
      final rows = _rows(audit.readAsLinesSync()).toList();
      final findings = rows.where((r) => r.containsKey('cause')).toList();
      expect(
        findings,
        isNotEmpty,
        reason:
            'Document measured divergences, including the Request menu and offer.',
      );
      final referenced = <Map<String, String>>{};
      for (final surface in _surfaces) {
        for (final width in ['375', '390', '768', '1440']) {
          for (final theme in ['light', 'dark']) {
            for (final locale in ['en', 'ru']) {
              final key = '$surface $width $theme $locale';
              bool matches(String description) => [
                width,
                theme,
                locale,
              ].every((part) => RegExp('\\b$part\\b').hasMatch(description));
              final cells = [
                for (final row in rows)
                  if (row['surface'] == surface && !row.containsKey('cause'))
                    for (final entry in row.entries)
                      if (matches(
                            "${row['width']} ${row['theme']} ${row['locale']} ${entry.key}",
                          ) &&
                          (entry.key == 'result' || !row.containsKey('result')))
                        entry.value,
              ];
              expect(cells, hasLength(1), reason: key);
              final value = cells.single;
              if (RegExp('^(absent|n/a|not rendered)').hasMatch(value)) {
                expect(
                  ['app bar', 'bottom bar', 'side rail'],
                  contains(surface),
                  reason: key,
                );
                expect(value, matchesAbsentReason, reason: key);
              } else if (!RegExp(r'^(ok|pass|aligned)\b').hasMatch(value)) {
                final linked = findings.where(
                  (row) =>
                      row['surface'] == surface &&
                      matches(
                        "${row['width']} ${row['theme']} ${row['locale']}",
                      ) &&
                      (row['id'] == null || value.contains(row['id']!)),
                );
                expect(
                  linked,
                  isNotEmpty,
                  reason: '$key: $value needs a measured finding',
                );
                referenced.addAll(linked);
              }
            }
          }
        }
      }
      final owners = <String, String>{};
      for (final finding in findings) {
        expect(
          referenced.contains(finding),
          isTrue,
          reason: 'Unreferenced finding: $finding',
        );
        for (final measurement in ['before', 'after']) {
          expect(
            finding[measurement],
            matches(RegExp(r'\d')),
            reason: '$measurement: $finding',
          );
        }
        expect(
          finding['cause'],
          matches(RegExp('[a-zа-я]{3,}')),
          reason: '$finding',
        );
        final disposition = [
          finding['fix'],
          finding['disposition'],
          finding['follow-up'],
        ].whereType<String>().join(' ');
        final ids = RegExp(
          r'\btentura-[a-z0-9]+(?:\.\d+)*\b',
        ).allMatches(disposition).map((m) => m[0]!).toSet();
        if (ids.isNotEmpty || disposition.contains('defer')) {
          expect(ids, hasLength(1), reason: '$finding');
          final block = finding['block'];
          expect(block, isNotNull, reason: '$finding');
          expect(block, isNotEmpty, reason: '$finding');
          expect(
            owners.putIfAbsent(ids.single, () => block!),
            block,
            reason: '$finding',
          );
        } else {
          expect(
            disposition,
            matches(RegExp('[a-zа-я]{3,}')),
            reason: 'Missing fix: $finding',
          );
        }
      }
    },
  );
}

final matchesAbsentReason = matches(
  RegExp(r'^(absent|n/a|not rendered)\W+.*[a-zа-я]{3,}'),
);
