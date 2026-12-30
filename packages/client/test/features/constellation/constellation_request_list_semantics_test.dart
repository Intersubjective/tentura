import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/constellation/domain/entity/constellation_field.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_request_label.dart';
import 'package:tentura/ui/l10n/l10n.dart';

void main() {
  final l10n = lookupL10n(const Locale('en'));
  final tt = TenturaTheme.light().extension<TenturaTokens>()!;

  test('status 7 list semantics does not repeat Needs more help', () {
    const request = ConstellationRequest(
      id: 'req-7',
      authorId: 'a',
      title: 'Move a couch',
      status: 7,
    );
    final label = constellationRequestFieldListSemanticsLabel(
      l10n,
      tt,
      request,
      isPinned: false,
    );
    expect(label, 'Move a couch. Needs more help');
    expect(
      'Needs more help'.allMatches(label).length,
      1,
      reason: label,
    );
  });
}
