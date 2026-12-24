// #470: a LocalizableActionMessage raised through the UI-effect bus was shown
// with a hard-coded 8 s duration and an action (so `persist` defaulted to
// true): the nudge bar never went away on its own. It must be gone within 6 s.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:mockito/mockito.dart';

import 'package:tentura/consts.dart';
import 'package:tentura/design_system/tentura_theme.dart';
import 'package:tentura/features/beacon_create/ui/message/beacon_create_message.dart';
import 'package:tentura/ui/effect/ui_effect.dart';
import 'package:tentura/ui/effect/ui_effect_dispatcher.dart';
import 'package:tentura/ui/message/action_message_base.dart';
import 'package:tentura/ui/navigation/app_navigator.dart';

/// [dispatchUiEffect] resolves the router up front; ShowMessage never uses it.
class _UnusedNavigator extends Mock implements AppNavigator {}

class _PlainMessage extends LocalizableMessage {
  const _PlainMessage(this.toEn, this.toRu);

  @override
  final String toEn;
  @override
  final String toRu;
}

class _UndoMessage extends LocalizableUndoMessage {
  const _UndoMessage(this.onPressed);

  @override
  final VoidCallback onPressed;
  @override
  LocalizableMessage get label =>
      const _PlainMessage('Undo removal', 'Отменить');
  @override
  String get toEn => 'Removed from the list';
  @override
  String get toRu => 'Удалено из списка';
}

Future<void> _dispatchMessage(
  WidgetTester tester,
  BuildContext context,
  LocalizableMessage message, {
  String locale = 'en',
}) async {
  dispatchUiEffect(context, ShowMessage(message), localeName: locale);
  // Dispatch yields a frame and a microtask before starting the animation.
  tester.binding.scheduleFrame();
  await tester.pump();
  await tester.pumpAndSettle();
}

void main() {
  setUp(() {
    GetIt.I.registerSingleton<AppNavigator>(_UnusedNavigator());
  });

  tearDown(GetIt.I.reset);

  testWidgets('an Undo effect replaces feedback and runs once across panes', (
    tester,
  ) async {
    late BuildContext context;
    final split = ValueNotifier(false);
    addTearDown(split.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: TenturaTheme.light(),
        home: Builder(
          builder: (inner) {
            context = inner;
            return ValueListenableBuilder<bool>(
              valueListenable: split,
              builder: (_, twoPanes, _) => Row(
                children: [
                  const Expanded(child: Scaffold()),
                  if (twoPanes) const Expanded(child: Scaffold()),
                ],
              ),
            );
          },
        ),
      ),
    );

    final bar = find.byType(SnackBar);
    final action = find.byType(SnackBarAction);
    await _dispatchMessage(
      tester,
      context,
      BeaconCreatedMessage(onPressed: () {}),
    );
    expect(find.text('View Request'), findsOneWidget);
    await tester.pump(const Duration(seconds: kSnackBarDuration - 1));
    expect(bar, findsOneWidget);
    await tester.pump(const Duration(milliseconds: 1100));
    await tester.pumpAndSettle();
    expect(bar, findsNothing);

    const earlier = _PlainMessage('Earlier feedback', 'Предыдущее сообщение');
    await _dispatchMessage(tester, context, earlier);
    expect(find.text(earlier.toEn, findRichText: true), findsOneWidget);
    expect(action, findsNothing);

    var undone = 0;
    final undo = _UndoMessage(() => undone++);
    await _dispatchMessage(tester, context, undo, locale: 'ru');
    expect(bar, findsOneWidget);
    expect(find.text(earlier.toEn, findRichText: true), findsNothing);
    expect(find.text(undo.toRu, findRichText: true), findsOneWidget);
    expect(
      find.widgetWithText(SnackBarAction, undo.label.toRu),
      findsOneWidget,
    );
    // Let a prematurely expiring bar finish its exit before the 9.9 s check.
    await tester.pump(const Duration(milliseconds: 5100));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 4500));
    expect(bar, findsOneWidget);
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pumpAndSettle();
    expect(bar, findsNothing);
    expect(undone, 0);

    // One messenger can present the same action on two sibling scaffolds.
    // Two taps target separately mounted buttons for the same Undo effect.
    split.value = true;
    await tester.pumpAndSettle();
    await _dispatchMessage(tester, context, undo);
    final buttons = find.widgetWithText(SnackBarAction, undo.label.toEn);
    expect(buttons.hitTestable(), findsNWidgets(2));
    await tester.tap(buttons.first);
    await tester.tap(buttons.last);
    await tester.pumpAndSettle();
    expect(undone, 1);
  });

  testWidgets('action message from the effect bus auto-dismisses within 6 s', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: TenturaTheme.light(),
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () => dispatchUiEffect(
                  context,
                  ShowMessage(BeaconCreatedMessage(onPressed: () {})),
                  localeName: 'en',
                ),
                child: const Text('Show'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Show'));
    // The dispatcher defers action messages to a post-frame callback.
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump();
    expect(
      find.text('Request created successfully!', findRichText: true),
      findsOneWidget,
    );
    expect(find.text('View Request'), findsOneWidget);

    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();

    expect(find.byType(SnackBar), findsNothing);
  });
}
