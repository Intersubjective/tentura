// The collapsed group of quiet forwards in a real browser: touch and the
// keyboard open and close it, the focus stays on its header, and assistive
// technology meets one button that says whether the group is open.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:web/web.dart' as web;

import 'package:tentura/consts.dart';
import 'package:tentura/features/inbox/ui/widget/request_attention_card.dart';
import 'package:tentura/main.dart' as app;
import 'package:tentura/ui/l10n/l10n.dart';

import '../test/support/quiet_forwards_contract.dart';
import 'support/e2e_test_helpers.dart';

/// The header on screen, in whichever language the browser asks for.
final _header = find.textContaining(
  RegExp(r'^(Quiet|Тихо): .+ · \d+$'),
  findRichText: true,
);

String _headerText(WidgetTester tester) =>
    tester.widget<RichText>(_header).text.toPlainText();

/// A tap by touch, made of the DOM events Chrome sends for a finger. They are
/// synthetic, and go the way of real ones: from the element under the point
/// through the engine's pointer and semantics handling to the widget.
Future<void> _touchTap(WidgetTester tester, Finder target) async {
  await tester.ensureVisible(target);
  await pumpSettleBounded(tester);
  expect(target.hitTestable(), findsOneWidget);
  final point = tester.getCenter(target);
  final binding = tester.binding;
  final bounds = web.document
      .querySelector('flutter-view')!
      .getBoundingClientRect();
  final x = (point.dx + bounds.left).round();
  final y = (point.dy + bounds.top).round();
  final element = web.document.elementFromPoint(x, y)!;
  final previous = binding.shouldPropagateDevicePointerEvents;
  binding.shouldPropagateDevicePointerEvents = true;
  try {
    for (final type in ['pointerdown', 'pointerup', 'click']) {
      element.dispatchEvent(
        web.PointerEvent(
          type,
          web.PointerEventInit(
            bubbles: true,
            cancelable: true,
            composed: true,
            clientX: x,
            clientY: y,
            buttons: type == 'pointerdown' ? 1 : 0,
            pointerId: 7,
            pointerType: 'touch',
            isPrimary: true,
          ),
        ),
      );
    }
    // Past the engine's click debounce.
    await tester.pump(const Duration(milliseconds: 600));
    await pumpSettleBounded(tester);
  } finally {
    binding.shouldPropagateDevicePointerEvents = previous;
  }
}

/// Whether the focused control is the one the header text stands in.
bool _headerHasFocus(WidgetTester tester) {
  final focus = FocusManager.instance.primaryFocus;
  if (focus == null || focus is FocusScopeNode) return false;
  final inside = focus.context!.findRenderObject();
  var header = tester.renderObject(_header) as RenderObject?;
  while (header != null) {
    if (header == inside) return true;
    header = header.parent;
  }
  return false;
}

Future<void> _tabToHeader(WidgetTester tester) async {
  for (var press = 0; press < 40; press++) {
    if (_headerHasFocus(tester)) return;
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await pumpBounded(tester);
  }
  fail('Tab never reaches the header of the group');
}

/// The one element of the browser's accessibility tree about the group.
void _expectOneButton(WidgetTester tester, {required bool expanded}) {
  final name = _headerText(tester);
  final nodes = web.document.querySelectorAll('[aria-expanded]');
  final about = [
    for (var i = 0; i < nodes.length; i++)
      if (nodes.item(i)! as web.Element case final element
          when _nameOf(element).contains(name))
        element,
  ];
  expect(about, hasLength(1), reason: 'one control about «$name»');
  final button = about.single;
  expect(_nameOf(button), name);
  expect(button.getAttribute('role'), 'button');
  expect(button.getAttribute('aria-expanded'), '$expanded');
}

String _nameOf(web.Element element) =>
    (element.getAttribute('aria-label') ?? element.textContent ?? '').trim();

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'Touch and the keyboard open and close the group of quiet forwards',
    (tester) async {
      final semantics = tester.ensureSemantics();
      try {
        await launchApp(app.main);
        await pumpSettleBounded(tester);
        final fixture = await bootstrapFixture(
          runId: uniqueRunId('quiet-group'),
        );
        await logout(tester);
        await loginAs(tester, fixture.authorEmail);
        await runGraphQlAs(
          email: fixture.helperEmail,
          restoreEmail: fixture.authorEmail,
          query: QuietWire.text(QuietWire.quietManually, fixture.authorUserId),
        );
        final id = await createPublishedBeacon(
          title: uniqueRequestTitle('Quietly forwarded'),
        );
        await forwardBeaconTo(
          beaconId: id,
          recipientId: fixture.helperUserId,
        );
        await logout(tester);
        await loginAs(tester, fixture.helperEmail);
        await goToPath(tester, kPathInbox);

        await pumpUntilVisible(tester, _header, label: 'the quiet group');
        final title = _headerText(tester);
        expect(title, endsWith(' · 1'));
        final card = find.byWidgetPredicate(
          (widget) => widget is RequestAttentionCard && widget.beacon.id == id,
          description: 'the card of the quiet Request',
        );

        void expectGroup({required bool open}) {
          expect(card, open ? findsOneWidget : findsNothing);
          expect(_headerText(tester), title);
          _expectOneButton(tester, expanded: open);
        }

        expectGroup(open: false);

        await _touchTap(tester, _header);
        expectGroup(open: true);
        expect(
          find.text(
            L10n.of(tester.element(card))!.peopleShowAsUsual,
            findRichText: true,
          ),
          findsOneWidget,
        );
        await _touchTap(tester, _header);
        expectGroup(open: false);

        await _tabToHeader(tester);
        for (final key in [
          LogicalKeyboardKey.enter,
          LogicalKeyboardKey.space,
        ]) {
          for (final open in [true, false]) {
            await tester.sendKeyEvent(key);
            await pumpSettleBounded(tester);
            expectGroup(open: open);
            expect(
              _headerHasFocus(tester),
              isTrue,
              reason: 'the focus after ${key.keyLabel}',
            );
          }
        }
      } finally {
        semantics.dispose();
      }
    },
  );
}
