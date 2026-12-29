import 'dart:io';

import 'package:test/test.dart';

void main() {
  test(
    'MCP does not read retired tag evidence through projections or storage',
    () {
      final controllers = Directory('lib/api/controllers/mcp')
          .listSync(recursive: true)
          .whereType<File>()
          .where((file) => file.path.endsWith('.dart'));
      expect(controllers, isNotEmpty);
      // Other tools can share this controller. Only reject direct reads of
      // the evidence ledger or its repository, not unrelated queries.
      final bypass = RegExp(
        r'tentura_person_tag_evidence|CapabilityProjectionCase|\.tagEvidence\s*\(|'
        'capability_tag_evidence_repository|CapabilityTagEvidenceRepository|'
        r'\.fetchTagEvidence\s*\(|'
        r'\b(?:FROM|JOIN)\s+(?:"?public"?\s*\.\s*)?"?person_capability_event\b',
        caseSensitive: false,
      );
      for (final file in controllers) {
        expect(
          file.readAsStringSync(),
          isNot(matches(bypass)),
          reason: file.path,
        );
      }
    },
  );
}
