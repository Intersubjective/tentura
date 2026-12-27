import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';

Future<void> _pump(WidgetTester tester, Widget child) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: TenturaTheme.light(),
      home: TenturaResponsiveScope(child: Scaffold(body: child)),
    ),
  );
  await tester.pumpAndSettle();
}

// A constructor tear-off lets the baseline report missing slots while the
// existing constructor still has its original signature.
Widget _emptyStateWithSlots(Map<Symbol, Object?> slots) {
  try {
    return Function.apply(TenturaEmptyState.new, const [], {
          #icon: Icons.people_outline,
          #title: 'No people yet',
          ...slots,
        })
        as Widget;
  } on NoSuchMethodError {
    fail(
      'TenturaEmptyState does not accept the requested slots: ${slots.keys}',
    );
  }
}

void main() {
  testWidgets('shows icon, title and the full explanation', (tester) async {
    const body =
        'Requests you decline land here. You can bring any of them back.';
    await _pump(
      tester,
      const TenturaEmptyState(
        icon: Icons.archive_outlined,
        title: 'No declined requests',
        body: body,
      ),
    );

    expect(find.byIcon(Icons.archive_outlined), findsOneWidget);
    expect(find.text('No declined requests'), findsOneWidget);
    final bodyText = tester.widget<Text>(find.byKey(TenturaEmptyState.bodyKey));
    expect(bodyText.data, body);
    expect(bodyText.maxLines, isNull, reason: 'the explanation never clips');
    expect(find.byKey(TenturaEmptyState.actionKey), findsNothing);
  });

  testWidgets('action renders only with both label and callback', (
    tester,
  ) async {
    var taps = 0;
    await _pump(
      tester,
      TenturaEmptyState(
        icon: Icons.people_outline,
        title: 'No people yet',
        actionLabel: 'Create invitation',
        onAction: () => taps++,
      ),
    );

    await tester.tap(find.byKey(TenturaEmptyState.actionKey));
    expect(taps, 1);
    expect(
      tester.getSize(find.byKey(TenturaEmptyState.actionKey)).height,
      greaterThanOrEqualTo(40),
    );
  });

  group('Empty state optional slots', () {
    testWidgets('primary action shows its icon only when supplied', (
      tester,
    ) async {
      var taps = 0;
      final action = <Symbol, Object?>{
        #actionLabel: 'Add person',
        #onAction: () => taps++,
      };
      final button = find.byKey(TenturaEmptyState.actionKey);
      Finder inside(Finder matching) =>
          find.descendant(of: button, matching: matching);

      await _pump(tester, _emptyStateWithSlots(action));
      expect(button, findsOneWidget);
      expect(inside(find.byType(Icon)), findsNothing);

      await _pump(
        tester,
        _emptyStateWithSlots({
          ...action,
          #actionIcon: Icons.person_add_alt_1,
        }),
      );
      expect(inside(find.byIcon(Icons.person_add_alt_1)), findsOneWidget);
      await tester.tap(button);
      expect(taps, 1);
    });

    testWidgets('secondary text action calls only its own callback', (
      tester,
    ) async {
      var primaryTaps = 0;
      var secondaryTaps = 0;
      const label = 'Go back';
      final primary = <Symbol, Object?>{
        #actionLabel: 'Retry',
        #onAction: () => primaryTaps++,
      };
      void onSecondary() => secondaryTaps++;

      await _pump(
        tester,
        _emptyStateWithSlots({
          ...primary,
          #secondaryActionLabel: label,
          #onSecondaryAction: onSecondary,
        }),
      );
      final secondary = find.widgetWithText(TenturaTextAction, label);
      expect(secondary, findsOneWidget);
      expect(find.byType(TenturaTextAction), findsOneWidget);
      await tester.tap(secondary);
      expect(secondaryTaps, 1);
      expect(primaryTaps, 0);

      for (final incomplete in <Map<Symbol, Object?>>[
        {#secondaryActionLabel: label, #onSecondaryAction: null},
        {#secondaryActionLabel: null, #onSecondaryAction: onSecondary},
      ]) {
        await _pump(tester, _emptyStateWithSlots({...primary, ...incomplete}));
        expect(find.byType(TenturaTextAction), findsNothing);
        expect(find.byKey(TenturaEmptyState.actionKey), findsOneWidget);
      }
    });

    testWidgets('glyph uses the faint neutral and danger theme colours', (
      tester,
    ) async {
      final glyph = find.byIcon(Icons.people_outline);

      await _pump(tester, _emptyStateWithSlots(const {}));
      expect(
        tester.widget<Icon>(glyph).color,
        tester.element(glyph).tt.textFaint,
      );

      await _pump(
        tester,
        _emptyStateWithSlots({#iconTone: TenturaTone.danger}),
      );
      expect(tester.widget<Icon>(glyph).color, tester.element(glyph).tt.danger);
    });
  });

  testWidgets(
    '667×375 keeps the primary CTA on screen when the viewport is short (#1597)',
    (tester) async {
      tester.view.physicalSize = const Size(667, 375);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      const actionLabel = 'Create invitation';
      await _pump(
        tester,
        TenturaEmptyState(
          icon: Icons.people_outline,
          title: 'No people yet',
          body: 'Invite someone you trust to join your network.',
          actionLabel: actionLabel,
          onAction: () {},
        ),
      );

      expect(find.byIcon(Icons.people_outline), findsNothing);
      final action = find.byKey(TenturaEmptyState.actionKey);
      expect(action, findsOneWidget);
      expect(
        tester.getRect(action).bottom,
        lessThanOrEqualTo(tester.getSize(find.byType(Scaffold)).height),
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('gives up copy, never the action, in a small slot (#1597)', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(375, 667);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    Future<void> pump(double? slot) => _pump(
      tester,
      Align(
        alignment: Alignment.topCenter,
        child: SizedBox(
          height: slot,
          child: TenturaEmptyState(
            slotHeight: slot,
            icon: Icons.people_outline,
            title: 'No people yet',
            body: 'Invite someone you trust to join your network.',
            actionLabel: 'Add person',
            onAction: () {},
          ),
        ),
      ),
    );
    final heading = find.byKey(TenturaEmptyState.titleKey);
    final body = find.byKey(TenturaEmptyState.bodyKey);
    final action = find.byKey(TenturaEmptyState.actionKey);

    await pump(null);
    expect(heading, findsOneWidget);
    expect(body, findsOneWidget);
    final content = tester
        .getRect(find.byIcon(Icons.people_outline))
        .expandToInclude(tester.getRect(action));
    expect(
      content.center.dy,
      moreOrLessEquals(667 / 2, epsilon: 2),
      reason: 'a whole screen centres its empty state',
    );

    await pump(200);
    expect(heading, findsOneWidget);
    expect(body, findsNothing);
    expect(tester.getRect(action).bottom, lessThanOrEqualTo(200));

    await pump(90);
    expect(heading, findsNothing);
    expect(tester.getRect(action).bottom, lessThanOrEqualTo(90));
  });

  testWidgets('the footer follows the main action', (tester) async {
    await _pump(
      tester,
      TenturaEmptyState(
        icon: Icons.people_outline,
        title: 'No people yet',
        actionLabel: 'Add person',
        onAction: () {},
        footer: const Text('Offer'),
      ),
    );

    expect(
      tester.getRect(find.text('Offer')).top,
      greaterThanOrEqualTo(
        tester.getRect(find.byKey(TenturaEmptyState.actionKey)).bottom,
      ),
    );
  });

  testWidgets('keeps a readable measure on wide screens', (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await _pump(
      tester,
      const TenturaEmptyState(
        icon: Icons.visibility_outlined,
        title: 'Nothing to follow yet.',
        body: 'Tap Follow on a Request to keep up with its updates here.',
      ),
    );

    expect(
      tester.getSize(find.byKey(TenturaEmptyState.bodyKey)).width,
      lessThanOrEqualTo(TenturaSpacing.emptyStateMaxWidth),
    );
  });
}
