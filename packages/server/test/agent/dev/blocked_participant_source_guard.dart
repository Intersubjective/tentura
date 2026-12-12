import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

final _blockedStatus = RegExp(
  r'\bBeaconParticipantStatusBits\s*\.\s*blocked\b',
);
final _fixtureModule = RegExp(
  r'/dev_(?:beacon_)?participant_blocked(?:_\w+)?\.dart$',
);
final _participantStatusArgument = RegExp(
  r'\bparticipantStatus\s*:\s*7\b',
);
final _driftParticipantStatus = RegExp(
  r'\bstatus\s*:\s*(?:const\s+)?(?:Value(?:<int>)?\(\s*)?7\b',
);
final _participantDml = RegExp(
  r'\b(?:UPDATE\s+|INSERT\s+INTO\s+)(?:"?public"?\s*\.\s*)?'
  r'"?beacon_participant"?\b[^;]*',
  caseSensitive: false,
);
final _blockedLiteral = RegExp(r'\b7\b');

/// The runtime discovery check covers the MCP routes; this guard also covers
/// direct status writers, which need not have an MCP schema at all.
void expectNoProductionParticipantBlockedWriter() {
  final violations = <String>[];
  for (final entity in [
    ...Directory('lib').listSync(recursive: true),
    ...Directory('../../sql').listSync(recursive: true),
  ]) {
    if (entity is! File ||
        !RegExp(r'\.(?:dart|sql)$').hasMatch(entity.path) ||
        RegExp(r'\.(?:g|config|freezed)\.dart$').hasMatch(entity.path)) {
      continue;
    }
    if (_fixtureModule.hasMatch(entity.path)) continue;
    var source = entity.readAsStringSync();
    if (entity.path == 'lib/api/root_router.dart') {
      // Direct wiring inside the dev-only registry builder is also valid.
      source = source.replaceFirst(
        RegExp(r'  McpDeveloperAccess _developerAccess\([\s\S]*?\n  \}'),
        '',
      );
    }
    // SQL runs in both runtime repositories and migration/trigger sources.
    // Join adjacent Dart string fragments before checking the statements.
    final sql = source.replaceAll(RegExp(r'''['"]\s*r?['"]'''), ' ');
    if (_blockedStatus.hasMatch(source) ||
        _participantStatusArgument.hasMatch(source) ||
        (source.contains('beaconParticipants') &&
            _driftParticipantStatus.hasMatch(source)) ||
        _participantDml.allMatches(sql).any((match) {
          final statement = match[0]!;
          return RegExp(
                r'\bstatus\b',
                caseSensitive: false,
              ).hasMatch(statement) &&
              _blockedLiteral.hasMatch(statement);
        })) {
      violations.add(entity.path);
    }
  }
  expect(
    violations,
    isEmpty,
    reason: 'Only developer fixture code may write participant status 7.',
  );

  final document = jsonDecode(
    File('../../hasura/metadata.json').readAsStringSync(),
  );
  final sources = switch (document) {
    {'metadata': {'sources': final List<Object?> sources}} => sources,
    _ => fail('Hasura metadata must declare its sources.'),
  };
  final participants = [
    for (final source in sources.cast<Map<String, Object?>>())
      for (final table
          in (source['tables'] as List<Object?>? ?? const [])
              .cast<Map<String, Object?>>())
        if (table['table'] case {
          'schema': 'public',
          'name': 'beacon_participant',
        })
          table,
  ];
  expect(participants, isNotEmpty);
  for (final table in participants) {
    expect(table['insert_permissions'] as List<Object?>? ?? const [], isEmpty);
    expect(table['update_permissions'] as List<Object?>? ?? const [], isEmpty);
  }
}
