@TestOn('vm')
@Tags(['repo-files'])
library;

import 'package:flutter_test/flutter_test.dart';

import '../support/profile_help_evidence_copy.dart';

void main() {
  test('every help evidence message has English and distinct Russian copy', () {
    expect(
      missingEvidenceTranslations(),
      isEmpty,
      reason: 'Missing English messages or their Russian translations',
    );
  });
}
