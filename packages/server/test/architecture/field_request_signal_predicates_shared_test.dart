@Tags(['repo-files'])
library;

import 'dart:io';

import 'package:test/test.dart';

import 'package:tentura_server/api/controllers/graphql/custom_types.dart';

// These tests look only for a second copy of a rule in the source. That each
// rule gives the right answer in the Field is proven on real rows in
// test/data/repository/constellation_field_pending_offers_pg_test.dart.

/// "This backup offer still waits for the author": both conditions in one
/// WHERE clause, in either order and with any table alias.
final _unsettledBackupOffer = () {
  const unsettled = r'settlement_kind\s+IS\s+NULL';
  const aboutSomeone = r'target_entity_id\s+IS\s+NOT\s+NULL';
  const between = "[^;()']{0,200}?";
  return RegExp(
    '$unsettled$between$aboutSomeone|$aboutSomeone$between$unsettled',
  );
}();

/// Any lookup of an unexpired mute, up to the end of its subquery.
final _activeMute = RegExp(
  r'FROM\s+public\.notification_beacon_mute\b[^;]{0,300}?muted_until\s*>\s*now\(\)\)?[^;()]{0,120}',
);

/// The mute is looked up for a Field item: alias `b` or a Dart parameter.
final _forFieldItem = RegExp(
  r'beacon_id\s*=\s*(b\.id|\$)|(\bb\.id|\$\{?\w+\}?(\.id)?)\s*=\s*(\w+\.)?beacon_id',
);

/// Every place in the server's hand-written code that spells out a rule.
/// Migrations are frozen history, so they are left out.
List<String> _definitions(RegExp rule, {RegExp? about}) => [
  for (final file in Directory('lib').listSync(recursive: true))
    if (file is File &&
        file.path.endsWith('.dart') &&
        !file.path.endsWith('.g.dart') &&
        !file.path.contains('/migration/'))
      for (final match in rule.allMatches(file.readAsStringSync()))
        if (about == null || about.hasMatch(match[0]!)) file.path,
];

Iterable<String> get _publishedFields =>
    gqlTypeConstellationRequest.fields.map((field) => field.name);

void main() {
  test(
    'the Field lists waiting offerers without a second copy of the backup offer rule',
    () {
      expect(_publishedFields, contains('pendingHelpOfferUserIds'));
      final definitions = _definitions(_unsettledBackupOffer);
      expect(
        definitions.length,
        lessThanOrEqualTo(1),
        reason: 'the rule must be written once, found in $definitions',
      );
    },
  );

  test(
    'the Field muted flag and unread flag rely on the only copy of the mute rule',
    () {
      expect(_publishedFields, contains('viewerMuted'));
      expect(
        File(
          'lib/data/repository/constellation_field_repository.dart',
        ).readAsStringSync(),
        isNot(contains('notification_beacon_mute')),
        reason: 'the Field repository must use the shared rule, not restate it',
      );
      expect(
        _definitions(_activeMute, about: _forFieldItem),
        hasLength(1),
        reason: 'the rule must exist, and be written once',
      );
    },
  );
}
