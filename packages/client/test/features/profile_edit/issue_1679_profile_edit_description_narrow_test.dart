import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/ui/l10n/l10n.dart';

import '../../support/phone_surface.dart';
import 'profile_edit_test_support.dart';

const _description = 'Проверка описания';

final Finder _field = find.ancestor(
  of: find.text(_description),
  matching: find.byType(TextFormField),
);

final Finder _editable = find.descendant(
  of: _field,
  matching: find.byType(EditableText),
);

void main() {
  for (final (size, locale) in const [
    (kNarrowPhoneSurface, Locale('ru')),
    (kNarrowPhoneSurface, Locale('en')),
    (kPhoneSurface, Locale('ru')),
    (Size(667, 375), Locale('ru')),
  ]) {
    testWidgets(
      '${locale.languageCode} ${size.width.toInt()}×${size.height.toInt()} '
      'Description is a text area that shows its text (#1679)',
      (tester) async {
        await pumpProfileEdit(
          tester,
          size: size,
          locale: locale,
          description: _description,
        );
        final editable = tester.widget<EditableText>(_editable);
        final line = editable.style.fontSize! * editable.style.height!;
        expect(
          tester.getSize(_editable).height,
          greaterThanOrEqualTo(3 * line - 1),
          reason: 'room for three lines',
        );

        // The whole field, helper included, can be scrolled on screen.
        final helper = find.text(lookupL10n(locale).profileDescriptionHelper);
        await tester.ensureVisible(helper);
        await tester.pumpAndSettle();
        expect(helper.hitTestable(), findsOneWidget);
        expect(tester.getRect(helper).bottom, lessThanOrEqualTo(size.height));
        expect(find.text(_description).hitTestable(), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'ru 320×568 typing in Description keeps the text above the keyboard '
    '(#1679)',
    (tester) async {
      const keyboard = 260.0;
      await pumpProfileEdit(
        tester,
        size: kNarrowPhoneSurface,
        locale: const Locale('ru'),
        description: _description,
      );
      await tester.showKeyboard(_field);
      tester.view.viewInsets = const FakeViewPadding(bottom: keyboard);
      await tester.pumpAndSettle();

      final text = tester.getRect(_editable);
      expect(text.top, greaterThanOrEqualTo(0));
      expect(
        text.top + 20,
        lessThanOrEqualTo(kNarrowPhoneSurface.height - keyboard),
        reason: 'the first line is not under the keyboard',
      );
      expect(tester.takeException(), isNull);
    },
  );
}
