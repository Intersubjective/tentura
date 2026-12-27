// Real app, real local stack, real browser: the keys are trusted WebDriver
// keystrokes, because tester.enterText sets the value directly and cannot lose
// browser focus.
//
// Each semantics mode needs its own test file: the web engine picks its text
// editing strategy once per page, at the first use of a text field.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:web/web.dart' as web;

import 'package:tentura/app/platform/text_input_focus.dart';
import 'package:tentura/consts.dart';
import 'package:tentura/features/beacon_create/ui/bloc/beacon_create_cubit.dart';
import 'package:tentura/features/beacon_create/ui/screen/post_create_screen.dart';
import 'package:tentura/main.dart' as app;
import 'package:tentura/ui/l10n/l10n.dart';

import 'e2e_test_helpers.dart';

const _phrase = 'Отдаю коляску';

web.Element? _focusedElement() {
  var element = web.document.activeElement;
  var nested = element?.shadowRoot?.activeElement;
  while (nested != null) {
    element = nested;
    nested = element.shadowRoot?.activeElement;
  }
  return element;
}

void postComposerTypingJourneys({required bool semantics}) {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized()
    ..framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.onlyPumps;

  for (final size in const [Size(375, 667), Size(1440, 900)]) {
    testWidgets(
      'every keystroke lands in the New Post text field at '
      '${size.width.toInt()}x${size.height.toInt()}, semantics '
      '${semantics ? 'on' : 'off'}',
      (tester) async {
        binding.platformDispatcher
          ..localeTestValue = const Locale('ru')
          ..localesTestValue = const [Locale('ru')];
        addTearDown(() {
          binding.platformDispatcher
            ..clearLocaleTestValue()
            ..clearLocalesTestValue();
        });
        await launchApp(app.main);
        if (semantics) {
          // The app installs this next to ensureSemantics, which it skips in
          // integration-test mode.
          restoreTextInputFocusAfterSemanticsBlur();
        }
        await binding.takeScreenshot('set-composer-viewport', {
          'width': size.width.toInt(),
          'height': size.height.toInt(),
        });
        await pumpUntil(
          tester,
          () =>
              web.window.innerWidth == size.width &&
              web.window.innerHeight == size.height,
          label: 'browser viewport $size',
        );
        final fixture = await bootstrapFixture(
          runId: uniqueRunId('post-typing'),
        );
        await loginAs(tester, fixture.authorEmail);
        await goToPath(tester, kPathPostNew);
        final field = find.byKey(PostCreateScreen.textFieldKey);
        await pumpUntilVisible(tester, field);
        await pumpSettleBounded(tester);
        expect(L10n.of(tester.element(field))!.localeName, 'ru');
        expect(MediaQuery.sizeOf(tester.element(field)), size);
        TextField textField() => tester.widget<TextField>(field);
        expect(textField().controller!.text, isEmpty);

        EditableTextState editableState() => tester.state<EditableTextState>(
          find.descendant(of: field, matching: find.byType(EditableText)),
        );
        final liveField = editableState();

        // The only tap: nothing below focuses the field again.
        await tester.tap(field);
        await pumpUntil(
          tester,
          () => _focusedElement()?.localName == 'textarea',
          label: 'browser focus in the text editor',
        );
        expect(
          _focusedElement()!.getAttribute('data-semantics-role'),
          semantics ? 'text-field' : isNull,
          reason: 'the run must really be in the named semantics mode',
        );

        binding.framePolicy =
            LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;
        try {
          await binding.takeScreenshot('type-composer-text', {
            'text': _phrase,
          });
        } finally {
          binding.framePolicy =
              LiveTestWidgetsFlutterBindingFramePolicy.onlyPumps;
        }
        for (var i = 0; i < 5; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }

        expect(textField().controller!.text, _phrase);
        expect(textField().focusNode!.hasFocus, isTrue);
        expect(_focusedElement()?.localName, 'textarea');
        expect(
          editableState(),
          same(liveField),
          reason: 'the text field was recreated while typing',
        );

        await tester.element(field).read<BeaconCreateCubit>().discardPost();
        await pumpSettleBounded(tester);
      },
      semanticsEnabled: semantics,
    );
  }
}
