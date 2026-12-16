import 'dart:io';

import 'package:test/test.dart';

void main() {
  test(
    'MCP person tag evidence uses the profile projection, not a second reader',
    () {
      final controllers = Directory('lib/api/controllers/mcp')
          .listSync(recursive: true)
          .whereType<File>()
          .where((file) => file.path.endsWith('.dart'));
      final call = RegExp(r'\.tagEvidence\s*\(');
      // Other tools can share this controller. Only reject direct reads of
      // the evidence ledger or its repository, not unrelated queries.
      final bypass = RegExp(
        'capability_tag_evidence_repository|CapabilityTagEvidenceRepository|'
        r'\.fetchTagEvidence\s*\(|'
        r'\b(?:FROM|JOIN)\s+(?:"?public"?\s*\.\s*)?"?person_capability_event\b',
        caseSensitive: false,
      );
      final projectionReaders = <String>[];
      for (final file in controllers) {
        final source = file.readAsStringSync();
        if (call.hasMatch(source) &&
            source.contains('CapabilityProjectionCase')) {
          projectionReaders.add(file.path);
        }
        expect(source, isNot(matches(bypass)), reason: file.path);
      }
      expect(
        projectionReaders,
        isNotEmpty,
        reason:
            'Read through CapabilityProjectionCase.tagEvidence like GraphQL',
      );
    },
  );
}
