import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/ui/l10n/l10n.dart';

const overlaySheetTitle = 'Packing instructions';
const overlaySheetCloseKey = Key('packing-sheet-close');
const _sheetSurface = Key('packing-sheet-surface');
const _nestedTitle = 'Packing material';
const _openNestedKey = Key('choose-packing-material');
const _draftKey = Key('packing-draft');
const _draft = 'Fragile: keep upright';

Finder sheetHeading(String title) => find.descendant(
  of: find.byType(TenturaSheetHeader),
  matching: find.text(title),
);

Future<String?> openBackTestSheet(
  BuildContext opener, {
  bool canOpenNested = false,
  bool editDraft = false,
}) => showTenturaAdaptiveSheet<String>(
  context: opener,
  surfaceKey: _sheetSurface,
  builder: (context) {
    final sheet = TenturaSheetBody(
      header: const TenturaSheetHeader(
        title: overlaySheetTitle,
        closeKey: overlaySheetCloseKey,
      ),
      child: editDraft
          ? const TextField(key: _draftKey)
          : canOpenNested
          ? TextButton(
              key: _openNestedKey,
              onPressed: () => unawaited(
                showTenturaAdaptiveSheet<void>(
                  context: context,
                  builder: (_) => const TenturaSheetBody(
                    header: TenturaSheetHeader(title: _nestedTitle),
                    child: Text('Use cardboard dividers'),
                  ),
                ),
              ),
              child: const Text('Choose packing material'),
            )
          : const Text('Pack books separately'),
    );
    return editDraft
        ? TenturaSheetDismissGuard(isDirty: true, child: sheet)
        : sheet;
  },
);

Future<void> checkAdaptiveSheetBack(
  WidgetTester tester,
  BuildContext opener, {
  required bool bottomSheet,
  required Future<void> Function() settle,
  required Future<void> Function() back,
  required void Function() expectPageUnchanged,
  required void Function() expectPreviousPage,
}) async {
  final results = <String?>[];
  unawaited(openBackTestSheet(opener).then(results.add));
  await settle();
  expect(sheetHeading(overlaySheetTitle).hitTestable(), findsOneWidget);
  expect(results, isEmpty);
  // A sheet may be hosted by a nested navigator whose viewport excludes
  // Home's rail or bottom bar. Its barrier spans the actual sheet viewport.
  final barrier = find.byWidgetPredicate(
    (widget) => widget is ModalBarrier && widget.dismissible,
  );
  final viewport = tester.getRect(barrier);
  final surface = tester.getRect(find.byKey(_sheetSurface));
  if (bottomSheet) {
    expect(surface.bottom, closeTo(viewport.bottom, 1));
  } else {
    expect(surface.center.dx, closeTo(viewport.center.dx, 1));
    expect(surface.center.dy, closeTo(viewport.center.dy, 1));
    expect(surface.bottom, lessThan(viewport.bottom));
  }

  await back();
  expectPageUnchanged();
  expect(sheetHeading(overlaySheetTitle), findsNothing);
  expect(results, [null], reason: 'Back dismisses the sheet without a choice');

  await back();
  expectPreviousPage();
}

Future<void> checkStackedSheetBack(
  WidgetTester tester,
  BuildContext opener, {
  required Future<void> Function() settle,
  required Future<void> Function() back,
  required void Function() expectAddressUnchanged,
  required void Function() expectPageUnchanged,
  required void Function() expectPreviousPage,
}) async {
  unawaited(openBackTestSheet(opener, canOpenNested: true));
  await settle();
  final openNested = find.byKey(_openNestedKey);
  expect(openNested.hitTestable(), findsOneWidget);
  await tester.tap(openNested);
  await settle();
  expect(sheetHeading(_nestedTitle).hitTestable(), findsOneWidget);
  expectAddressUnchanged();

  await back();
  expectAddressUnchanged();
  expect(sheetHeading(_nestedTitle), findsNothing);
  expect(openNested.hitTestable(), findsOneWidget);

  await back();
  expectPageUnchanged();
  expect(sheetHeading(_nestedTitle), findsNothing);
  expect(sheetHeading(overlaySheetTitle), findsNothing);

  await back();
  expectPreviousPage();
}

Future<void> checkDirtySheetBack(
  WidgetTester tester,
  BuildContext opener, {
  required Future<void> Function() settle,
  required Future<void> Function() back,
  required void Function() expectAddressUnchanged,
  required void Function() expectPageUnchanged,
}) async {
  final copy = TenturaSheetDiscardCopy.composer(L10n.of(opener)!);
  unawaited(openBackTestSheet(opener, editDraft: true));
  await settle();
  final field = find.byKey(_draftKey);
  expect(field.hitTestable(), findsOneWidget);
  await tester.enterText(field, _draft);
  await settle();

  final confirmation = find.byType(TenturaConfirmDialog);
  void expectDraftRetained() {
    expectAddressUnchanged();
    expect(sheetHeading(overlaySheetTitle), findsOneWidget);
    expect(find.text(_draft), findsOneWidget);
  }

  expectDraftRetained();
  for (final discard in [false, true]) {
    await back();
    expectDraftRetained();
    expect(confirmation, findsOneWidget);
    expect(find.text(copy.title), findsOneWidget);
    final choice = find.text(discard ? copy.confirmLabel : copy.cancelLabel);
    expect(choice.hitTestable(), findsOneWidget);
    await tester.tap(choice);
    await settle();
    expect(confirmation, findsNothing);
    if (!discard) {
      expectDraftRetained();
      expect(field.hitTestable(), findsOneWidget);
    }
  }
  expectPageUnchanged();
  expect(sheetHeading(overlaySheetTitle), findsNothing);
  expect(field, findsNothing);
}
