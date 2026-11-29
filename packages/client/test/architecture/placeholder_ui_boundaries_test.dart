@Tags(['repo-files'])
@TestOn('vm')
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('the standard QA browser run needs no dedicated placeholder override', () {
    final overrides = <String>[];
    for (final path in [
      '../../scripts/run_client_integration_web_local.sh',
      'lib/features/constellation/domain/use_case/constellation_field_store_case.dart',
    ]) {
      if (File(path).readAsStringSync().contains('QA_PHANTOMS_ENABLED')) {
        overrides.add(path);
      }
    }
    expect(overrides, isEmpty);
  });

  test('placeholder widgets use application actions for reads and writes', () {
    final forbidden = RegExp(
      r'GetIt\.(?:I|instance)\s*(?:\.\w+\s*)?<\s*'
      r'(?:\w*Repository(?:Port)?|ConstellationFieldStoreCase)\s*>'
      r'|\bPhantomCreationCase\s*\(',
    );
    final violations = <String>[];
    for (final path in [
      'friends/ui/screen/friends_screen.dart',
      'friends/ui/widget/people_without_accounts.dart',
      'constellation/ui/widget/constellation_link_notices.dart',
      'phantoms/ui/widget/phantom_context_panel.dart',
      'phantoms/ui/widget/phantom_create_sheet.dart',
      'phantoms/ui/widget/phantom_field_builder.dart',
      'phantoms/ui/widget/phantom_invite_presentation.dart',
    ]) {
      final lines = File('lib/features/$path').readAsLinesSync();
      for (final (index, line) in lines.indexed) {
        if (forbidden.hasMatch(line)) {
          violations.add('$path:${index + 1} ${line.trim()}');
        }
      }
    }
    expect(violations, isEmpty);
  });
}
