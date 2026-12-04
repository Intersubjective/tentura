import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/features/home/ui/widget/home_bottom_navigation_bar.dart';
import 'package:tentura/features/home/ui/widget/home_nav_destinations.dart';
import 'package:tentura/features/home/ui/widget/home_rail_layout.dart';
import 'package:tentura/features/phantoms/ui/widget/person_notes_block.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/navigation/home_tab.dart';

import 'phone_surface.dart';

const personSheetLocale = Locale('ru');
const personSheetKeyboardInset = 300.0;

Finder get personSheetNav => find.byType(HomeBottomNavigationBar);

/// Uses Home's compact shell and a branch navigator so modal sheets open in
/// the same bounds as the People tab.
Widget personSheetHomeBranch(HomeTab tab, Widget page) => Builder(
  builder: (context) => HomeRailLayout.compact(
    bottomBar: HomeBottomNavigationBar(
      selectedIndex: HomeTabSpec.destinationIndexFor(
        HomeTabSpec.forTab(tab).index,
      ),
      onDestinationSelected: (_) {},
      destinations: [
        for (final item in homeNavDestinations(
          L10n.of(context)!,
          badged: false,
        ))
          HomeNavDestination(
            icon: item.icon,
            selectedIcon: item.selectedIcon,
            label: item.label,
          ),
      ],
    ),
    child: Navigator(
      onGenerateRoute: (_) => MaterialPageRoute<void>(builder: (_) => page),
    ),
  ),
);

Finder get personNoteField {
  final label = lookupL10n(personSheetLocale).personNoteLabel;
  return find.descendant(
    of: find.byType(PersonNotesBlock),
    matching: find.byWidgetPredicate(
      (widget) => widget is TextField && widget.decoration?.labelText == label,
    ),
  );
}

Finder get personNoteSave => find.descendant(
  of: find.byType(PersonNotesBlock),
  matching: find.widgetWithText(
    TextButton,
    lookupL10n(personSheetLocale).buttonSave,
  ),
);

Future<void> settlePersonSheet(WidgetTester tester) async {
  await tester.pumpAndSettle(
    const Duration(milliseconds: 50),
    EnginePhase.sendSemanticsUpdate,
    const Duration(seconds: 5),
  );
  expect(tester.takeException(), isNull);
}

Future<void> scrollPersonSheetTo(WidgetTester tester, Finder target) async {
  final viewport = _noteScrollViewport(target);
  for (var attempt = 0; attempt < 16; attempt++) {
    final visible = tester.getRect(viewport);
    final rect = tester.getRect(target);
    if (rect.top >= visible.top && rect.bottom <= visible.bottom) return;
    await tester.dragFrom(
      visible.center,
      Offset(0, rect.bottom > visible.bottom ? -40 : 40),
    );
    await settlePersonSheet(tester);
  }
}

Finder _noteScrollViewport(Finder control) =>
    find.ancestor(of: control, matching: find.byType(Scrollable)).first;

Future<void> focusPersonNoteWithKeyboard(WidgetTester tester) async {
  expect(personNoteField.hitTestable(), findsOneWidget);
  await tester.tap(personNoteField);
  await tester.pump();
  final editable = find.descendant(
    of: personNoteField,
    matching: find.byType(EditableText),
  );
  expect(tester.widget<EditableText>(editable).focusNode.hasFocus, isTrue);
  tester.view.viewInsets = const FakeViewPadding(
    bottom: personSheetKeyboardInset,
  );
  addTearDown(tester.view.resetViewInsets);
  await settlePersonSheet(tester);
}

void expectPersonControlAboveChrome(
  WidgetTester tester,
  Finder control, {
  required String label,
  bool keyboardOpen = false,
}) {
  final rect = tester.getRect(control);
  final navTop = tester.getTopLeft(personSheetNav).dy;
  expect(
    rect.bottom,
    lessThanOrEqualTo(navTop),
    reason: '$label clears Home navigation',
  );
  if (keyboardOpen) {
    expect(
      rect.bottom,
      lessThanOrEqualTo(kPhoneSurface.height - personSheetKeyboardInset),
      reason: '$label clears the open keyboard',
    );
  }
  final scrollables = find.ancestor(
    of: control,
    matching: find.byType(Scrollable),
  );
  if (scrollables.evaluate().isNotEmpty) {
    final visible = tester.getRect(scrollables.first);
    expect(
      rect.top,
      greaterThanOrEqualTo(visible.top - 0.01),
      reason: 'The top of $label is visible within the sheet',
    );
    expect(
      rect.bottom,
      lessThanOrEqualTo(visible.bottom + 0.01),
      reason: 'The bottom of $label is visible within the sheet',
    );
  }
  // Flutter's caret handle is in a separate overlay and can cover the
  // editor's centre. Probe the focused field away from that handle.
  final hitPoint = keyboardOpen && tester.widget(control) is TextField
      ? const Alignment(-0.75, -0.25)
      : Alignment.center;
  expect(
    control.hitTestable(at: hitPoint),
    findsOneWidget,
    reason: '$label is reachable',
  );
}
