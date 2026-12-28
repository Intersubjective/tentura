import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_theme.dart';
import 'package:tentura/features/beacon_view/ui/dialog/help_offer_message_dialog.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';

import '../../support/phone_surface.dart';

const _hint = 'How will you help?';

Future<void> _pumpDialog(
  WidgetTester tester, {
  Locale locale = const Locale('en'),
  ValueChanged<HelpOfferDialogOutcome?>? onResult,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      locale: locale,
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      theme: TenturaTheme.light(),
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () async {
              final result = await HelpOfferMessageDialog.show(
                context,
                title: 'Offer Help',
                hintText: _hint,
              );
              onResult?.call(result);
            },
            child: const Text('open'),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
}

L10n _l10n(WidgetTester tester) =>
    L10n.of(tester.element(find.byType(HelpOfferMessageDialog)))!;

/// The one semantics node that carries [identifier].
SemanticsNode _nodeById(String identifier) {
  final found = find.semantics
      .byPredicate((node) => node.identifier == identifier)
      .evaluate();
  expect(found, hasLength(1), reason: 'one node with identifier $identifier');
  return found.single;
}

/// Text-field nodes that a screen reader would announce without a name.
Iterable<SemanticsNode> _unnamedTextFields() => find.semantics
    .byPredicate(
      (node) =>
          node.getSemanticsData().flagsCollection.isTextField &&
          node.label.isEmpty,
    )
    .evaluate();

/// Button nodes that a screen reader would announce without a name.
Iterable<SemanticsNode> _unnamedButtons() => find.semantics
    .byPredicate(
      (node) =>
          node.getSemanticsData().flagsCollection.isButton &&
          node.label.isEmpty &&
          node.tooltip.isEmpty,
    )
    .evaluate();

/// On web a `button` (or text-field) node hides everything inside it from
/// assistive tech, so no ancestor of a control may be one.
void _expectNoButtonOrFieldAncestor(SemanticsNode node, String what) {
  for (var p = node.parent; p != null; p = p.parent) {
    final flags = p.getSemanticsData().flagsCollection;
    expect(
      flags.isButton || flags.isTextField,
      isFalse,
      reason: '$what sits inside a button/text-field node "${p.label}"',
    );
  }
}

void _expectNamedTextField(String identifier, String label) {
  final node = _nodeById(identifier);
  expect(
    node.label,
    contains(label),
    reason: 'the $identifier node is the field and carries its label',
  );
  expect(
    node,
    isSemantics(isTextField: true, isFocusable: true, hasTapAction: true),
  );
  _expectNoButtonOrFieldAncestor(node, identifier);
}

/// #360 (residual of B024) — on the helper side, the "Offer help" sheet's
/// text field and actions must be present in the semantics tree as
/// labelled controls, not hidden behind an unnamed wrapper node.
void main() {
  testWidgets('message field is one labelled text field', (tester) async {
    final handle = tester.ensureSemantics();
    await _pumpDialog(tester);

    _expectNamedTextField(TestIds.helpOfferMessage, _hint);
    expect(_unnamedTextFields(), isEmpty);
    handle.dispose();
  });

  testWidgets('Cancel and Submit are named buttons', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await _pumpDialog(tester);
    final l10n = _l10n(tester);

    // Submit starts disabled (empty message), so it is not focusable yet.
    final focusable = {
      l10n.buttonCancel: true,
      l10n.helpOfferSubmitAction: false,
    };
    for (final MapEntry(key: label, value: isFocusable) in focusable.entries) {
      expect(
        find.semantics.byLabel(label),
        findsOne,
        reason: '$label should be one semantics node',
      );
      expect(
        find.semantics.byLabel(label).evaluate().single,
        isFocusable
            ? isSemantics(isButton: true, isFocusable: true)
            : isSemantics(isButton: true),
        reason: '$label should be a button',
      );
    }
    expect(_unnamedButtons(), isEmpty);

    expect(
      find.semantics.byLabel('Browse all categories'),
      findsNothing,
    );
    expect(
      find.semantics.byLabel('Ways you can help (optional)'),
      findsNothing,
    );
    expect(find.text(l10n.helpOfferProfileHint), findsOneWidget);
    handle.dispose();
  });

  testWidgets('Submit identifier targets only the primary action on RU phone', (
    tester,
  ) async {
    await usePhoneSurface(tester);
    HelpOfferDialogOutcome? outcome;
    await _pumpDialog(
      tester,
      locale: const Locale('ru'),
      onResult: (result) => outcome = result,
    );
    final l10n = _l10n(tester);
    final submit = find.semantics.byPredicate(
      (node) => node.identifier == TestIds.helpOfferSubmit,
    );
    expect(
      _nodeById(TestIds.helpOfferSubmit),
      isSemantics(
        label: l10n.helpOfferSubmitAction,
        isButton: true,
        hasEnabledState: true,
        isEnabled: false,
        hasTapAction: false,
      ),
    );
    expect(find.text('Предложить помощь'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'Могу помочь');
    await tester.pumpAndSettle();

    expect(
      _nodeById(TestIds.helpOfferSubmit),
      isSemantics(
        label: l10n.helpOfferSubmitAction,
        isButton: true,
        hasEnabledState: true,
        isEnabled: true,
        hasTapAction: true,
      ),
    );
    tester.semantics.tap(submit);
    await tester.pumpAndSettle();

    expect(outcome?.message, 'Могу помочь');
    expect(find.text(l10n.composerDiscardTitle), findsNothing);
    expect(find.byType(HelpOfferMessageDialog), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
