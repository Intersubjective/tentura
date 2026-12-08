import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';

import '../../support/count_badge_expectations.dart';
import '../support/surface_widget_harness.dart';

const _label = 'Участники';
final _theme = TenturaTheme.light();

TenturaSectionHeader _header({
  int? count,
  bool attention = false,
  String? subtitle,
}) {
  if (!attention && subtitle == null) {
    return TenturaSectionHeader(label: _label, count: count);
  }

  try {
    return Function.apply(TenturaSectionHeader.new, const [], {
          #label: _label,
          #count: ?count,
          if (attention) #attentionCount: true,
          #subtitle: ?subtitle,
        })
        as TenturaSectionHeader;
    // Function.apply reports an unavailable named argument this way.
    // ignore: avoid_catching_errors
  } on NoSuchMethodError {
    // Let the current header render with the arguments it accepts so the
    // widget assertions expose the missing appearance.
    return TenturaSectionHeader(label: _label, count: count);
  }
}

void main() {
  for (final (attention, appearance) in [
    (false, 'neutral by default'),
    (true, 'attention on opt-in'),
  ]) {
    testWidgets('a section count has a badge styled $appearance', (
      tester,
    ) async {
      await pumpSurfaceWidget(
        tester,
        _theme,
        _header(count: 4, attention: attention),
      );
      final header = find.byType(TenturaSectionHeader);
      final tt = tester.element(header).tt;
      final badge = find.descendant(
        of: header,
        matching: find.byType(TenturaCountBadge),
      );
      expectCountBadge(
        tester,
        badge: badge,
        count: '4',
        background: attention ? tt.attentionCounter : tt.neutralCounter,
        foreground: attention ? tt.onAttentionCounter : tt.onNeutralCounter,
      );
    });
  }

  testWidgets('an uncounted section shows its full subtitle in muted text', (
    tester,
  ) async {
    const subtitle = 'Только приглашённые';
    await pumpSurfaceWidget(tester, _theme, _header(subtitle: subtitle));

    final header = find.byType(TenturaSectionHeader);
    final text = find.descendant(of: header, matching: find.text(subtitle));
    expect(text, findsOneWidget);
    final paragraph = tester.renderObject<RenderParagraph>(text);
    expect(paragraph.text.style?.color, tester.element(header).tt.textMuted);
    expect(paragraph.didExceedMaxLines, isFalse);
    expect(
      find.descendant(of: header, matching: find.byType(TenturaCountBadge)),
      findsNothing,
    );
  });
}
