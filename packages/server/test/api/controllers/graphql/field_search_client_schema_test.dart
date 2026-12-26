@Tags(['repo-files'])
library;

import 'dart:io';

import 'package:test/test.dart';

void main() {
  test(
    'client codegen can query Field search and select its three result groups',
    () {
      final schema = File(
        '../client/lib/data/gql/schema.graphql',
      ).readAsStringSync();
      // The checked-in SDL uses one field per line, as emitted by codegen.
      final root = schema.split('type query_root {');
      expect(root, hasLength(2));
      final search = root.last
          .split('\n}')
          .first
          .split('\n')
          .where(
            (line) => line.trimLeft().startsWith('fieldSearch('),
          );
      expect(
        search,
        hasLength(1),
        reason: 'The client schema must expose the Field search operation',
      );
      final field = search.single;
      expect(field, matches(r'\bquery\s*:\s*String!'));
      expect(field, matches(r'\bcontext\s*:\s*String!?'));
      final resultName = field
          .substring(field.lastIndexOf(':') + 1)
          .trim()
          .replaceAll('!', '');
      final result = schema.split('type $resultName {');
      expect(
        result,
        hasLength(2),
        reason: 'The search result must be selectable by codegen',
      );
      final resultBody = result.last.split('\n}').first;
      for (final group in ['people', 'requests', 'posts']) {
        expect(
          resultBody,
          matches('\\b$group\\s*:\\s*\\['),
          reason: '$group must be a selectable result list',
        );
      }
    },
  );

  // That nothing was taken away is checked in statement_client_schema_test.dart
  // against the recorded baselines.
  test(
    'client codegen can page Field search and select why each result matched',
    () {
      final schema = File(
        '../client/lib/data/gql/schema.graphql',
      ).readAsStringSync();
      expect(
        RegExp(
          r'^  fieldSearch\(([^)]*)\)',
          multiLine: true,
        ).firstMatch(schema)?.group(1),
        matches(r'\bcursor\s*:\s*String(?!!)'),
        reason: 'An older client sends no cursor',
      );
      for (final (type, fields) in [
        (
          'v2_FieldSearchResult',
          ['availability', 'emptyReason', 'nextCursor'],
        ),
        ('v2_FieldSearchPerson', ['reason', 'quote']),
        ('v2_FieldSearchRequest', ['reason']),
        ('v2_FieldSearchPost', ['reason']),
      ]) {
        final body = schema.split('type $type {').last.split('\n}').first;
        for (final field in fields) {
          expect(
            body,
            contains(RegExp('^  $field: ', multiLine: true)),
            reason: '$type.$field',
          );
        }
      }
    },
  );
}
