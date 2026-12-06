import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/ui/l10n/l10n.dart';

void main() {
  for (final (language, wording) in [
    ('en', 'Invite someone you trust'),
    ('ru', 'Пригласить того, кому доверяете'),
  ]) {
    test('Empty recipient picker uses trust wording ($language, #1050)', () {
      expect(lookupL10n(Locale(language)).emptyInviteSomeoneAction, wording);
    });
  }
}
