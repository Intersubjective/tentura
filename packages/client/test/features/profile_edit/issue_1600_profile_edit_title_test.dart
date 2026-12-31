import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../support/phone_surface.dart';
import 'profile_edit_test_support.dart';

void main() {
  for (final size in [kPhoneSurface, kNarrowPhoneSurface]) {
    for (final locale in const [Locale('ru'), Locale('en')]) {
      testWidgets(
        '${locale.languageCode} ${size.width.toInt()}×${size.height.toInt()} '
        'app bar shows the whole edit title beside Save (#1600)',
        (tester) async {
          final l10n = lookupL10n(locale);
          await pumpProfileEdit(tester, size: size, locale: locale);
          final bar = find.byType(TenturaTopBar);

          final title = find.descendant(
            of: bar,
            matching: find.text(l10n.profileEditScreenTitle),
          );
          expect(title, findsOneWidget);
          expect(
            tester.renderObject<RenderParagraph>(title).didExceedMaxLines,
            isFalse,
            reason: '«${l10n.profileEditScreenTitle}» is cut',
          );

          // Save is a label, or an icon named by its tooltip.
          final save = find.descendant(
            of: bar,
            matching: find.byTooltip(l10n.buttonSave),
          );
          expect(save, findsOneWidget);
          final button = find.descendant(
            of: bar,
            matching: find.bySubtype<ButtonStyleButton>(),
          );
          bool saveEnabled() =>
              tester.widgetList<ButtonStyleButton>(button).last.enabled;
          expect(saveEnabled(), isFalse);
          expect(
            tester.getRect(title).right,
            lessThanOrEqualTo(tester.getRect(save).left + 0.5),
          );
          expect(
            tester.getRect(save).right,
            lessThanOrEqualTo(size.width + 0.5),
          );
          await tester.enterText(
            find.byType(TextFormField).first,
            'Alice Cooper',
          );
          await tester.pump();
          expect(saveEnabled(), isTrue);
          expect(save.hitTestable(), findsOneWidget);
          expect(
            tester.getRect(title).right,
            lessThanOrEqualTo(tester.getRect(save).left + 0.5),
          );
          expect(
            tester.getRect(save).right,
            lessThanOrEqualTo(size.width + 0.5),
          );
          expect(tester.takeException(), isNull);
        },
      );
    }
  }
}
