@Tags(['repo-files'])
library;

import 'dart:io';

import 'package:test/test.dart';

/// The settings of search by meaning that `lib/env.dart` reads from the process
/// environment.
const _settings = [
  'SEMANTIC_SEARCH_ENABLED',
  'SEMANTIC_SEARCH_TIMEOUT_MS',
  'SEMANTIC_HEALTH_TOKEN',
  'SEARCH_INDEX_RETRY_DELAY_MS',
  'TENTURA_ENCODER_LIBRARY',
  'TENTURA_ENCODER_DIR',
];

void main() {
  test('compose.prod.yaml passes the semantic search settings to tentura', () {
    final service = RegExp(
      r'^  tentura:\n((?:(?:    .*)?\n)*)',
      multiLine: true,
    ).firstMatch(File('../../compose.prod.yaml').readAsStringSync())?[1];
    expect(service, isNotNull, reason: 'tentura service not found');

    // A bare name forwards the deployment value and leaves an unset one unset,
    // so the server keeps its own default. The encoder paths need a default:
    // a bare passthrough of an unset variable erases the image's ENV.
    final passed = RegExp(
      r'^      - ([A-Z0-9_]+)(?:=\$\{\1:-[^}]+\})?\s*$',
      multiLine: true,
    ).allMatches(service!).map((m) => m[1]).toSet();

    expect(passed, containsAll(_settings));
    expect(
      service,
      contains(
        r'TENTURA_ENCODER_LIBRARY=${TENTURA_ENCODER_LIBRARY:-/lib/libstatement_encoder.so}',
      ),
    );
  });
}
