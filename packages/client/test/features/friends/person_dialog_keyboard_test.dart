import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/friends/ui/dialog/friend_removal_confirmation.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../support/keyboard_focus.dart';
import '../../support/phone_surface.dart';
import '../../support/web_default_shortcuts.dart';

const _opener = Key('person-dialog-opener');

Future<void> _openFromKeyboard(
  WidgetTester tester, {
  required Locale locale,
  required Future<void> Function(BuildContext) open,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      locale: locale,
      shortcuts: webDefaultShortcuts,
      theme: TenturaTheme.light(),
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      home: Scaffold(
        body: Builder(
          builder: (context) => Column(
            children: [
              TextButton(
                key: _opener,
                onPressed: () async => open(context),
                child: const Text('Open'),
              ),
              TextButton(onPressed: () {}, child: const Text('Other action')),
            ],
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  await _press(tester, LogicalKeyboardKey.tab);
  expect(ownsPrimaryFocus(find.byKey(_opener)), isTrue);
  await _press(tester, LogicalKeyboardKey.enter);
}

Future<void> _press(WidgetTester tester, LogicalKeyboardKey key) async {
  await tester.sendKeyEvent(key);
  await tester.pumpAndSettle();
}

/// Returns the index of the focused dialog action at opening, after each Tab,
/// and after each Shift+Tab. Null records focus leaving the action group.
Future<List<int?>> _dialogTabStops(
  WidgetTester tester,
  List<Finder> actions,
) async {
  int? focusedAction() {
    final focused = [
      for (final (i, action) in actions.indexed)
        if (labelHasPrimaryFocus(action)) i,
    ];
    return focused.length == 1 ? focused.single : null;
  }

  final stops = [focusedAction()];
  for (var i = 0; i <= actions.length; i++) {
    await _press(tester, LogicalKeyboardKey.tab);
    stops.add(focusedAction());
  }
  await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
  try {
    for (var i = 0; i <= actions.length; i++) {
      await _press(tester, LogicalKeyboardKey.tab);
      stops.add(focusedAction());
    }
  } finally {
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
  }
  return stops;
}

void main() {
  testWidgets(
    'removal confirmation focuses an action, cycles Tab and cancels on Escape',
    (tester) async {
      await usePhoneSurface(tester);
      const locale = Locale('ru');
      const name = 'Ольга';
      final l10n = lookupL10n(locale);
      final decisions = <bool>[];
      await _openFromKeyboard(
        tester,
        locale: locale,
        open: (context) async {
          decisions.add(
            await showFriendRemovalConfirmation(context, name) == true,
          );
        },
      );
      final prompt = find.text(l10n.confirmFriendRemoval(name));
      expect(prompt.hitTestable(), findsOneWidget);
      final actions = [
        find.text(l10n.buttonCancel).hitTestable(),
        find.text(l10n.removeFromMyField).hitTestable(),
      ];
      for (final action in actions) {
        expect(action, findsOneWidget);
      }
      expect(tester.takeException(), isNull);

      // Escape must work immediately, before the user has to press Tab.
      await _press(tester, LogicalKeyboardKey.escape);
      expect(prompt, findsNothing);
      expect(decisions, [false]);
      expect(ownsPrimaryFocus(find.byKey(_opener)), isTrue);

      await _press(tester, LogicalKeyboardKey.enter);
      expect(prompt.hitTestable(), findsOneWidget);
      final stops = await _dialogTabStops(tester, actions);
      await _press(tester, LogicalKeyboardKey.escape);
      expect(prompt, findsNothing);
      expect(decisions, [false, false]);
      expect(ownsPrimaryFocus(find.byKey(_opener)), isTrue);
      expect(stops.first, isNotNull, reason: 'Opening focuses a dialog action');
      expect(stops, everyElement(isNotNull), reason: 'Tab stays in the dialog');
      final initial = stops.first!;
      expect(stops, [
        initial,
        1 - initial,
        initial,
        1 - initial,
        initial,
        1 - initial,
        initial,
      ]);
    },
  );
}
