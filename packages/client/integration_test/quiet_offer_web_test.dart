// The question whether to show somebody's forwards more quietly, in a real
// browser: assistive technology meets four named controls, the keyboard and a
// finger use them, and browser Back leads from the setting to the question.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:integration_test/integration_test.dart';
import 'package:web/web.dart' as web;

import 'package:tentura/consts.dart';
import 'package:tentura/features/contacts/domain/use_case/contacts_case.dart';
import 'package:tentura/features/settings/ui/bloc/settings_cubit.dart';
import 'package:tentura/features/settings/ui/widget/noisy_wall_tile.dart';
import 'package:tentura/main.dart' as app;

import '../test/support/forward_removal_contract.dart';
import '../test/support/quiet_forwards_contract.dart';
import 'support/browser_history.dart';
import 'support/e2e_test_helpers.dart';

final _question = find.textContaining(
  RegExp(r"^You don't respond to forwards from .+\. Show them more quietly\?$"),
);
final _quieter = find.text('Quieter');
final _no = find.text('No');
final _link = find.text('Do this automatically — in Settings');

final _closeName = RegExp('^(close|dismiss)', caseSensitive: false);

/// The close control is an icon, so it is found by what it is called. Rows of
/// Activity can be dismissed as well: this is the one next to the question.
Finder get _close {
  final named = find.byWidgetPredicate(
    (widget) => switch (widget) {
      Tooltip(:final message?) => _closeName.hasMatch(message),
      Semantics(:final properties) => _closeName.hasMatch(
        properties.label ?? '',
      ),
      _ => false,
    },
    description: 'the close control',
  );
  Finder inside(Element? part) => find.descendant(
    of: find.byElementPredicate((element) => element == part),
    matching: named,
  );
  Element? around;
  _question.evaluate().firstOrNull?.visitAncestorElements((ancestor) {
    final holds = inside(ancestor).evaluate().isNotEmpty;
    if (holds) around = ancestor;
    return !holds;
  });
  return inside(around).first;
}

String _asked(WidgetTester tester) {
  final text = tester.widget<Text>(_question);
  return text.data ?? text.textSpan!.toPlainText();
}

/// A tap by touch, made of the DOM events Chrome sends for a finger. They are
/// synthetic, and go the way of real ones: from the element under the point
/// through the engine's pointer and semantics handling to the widget.
Future<void> _touchTap(WidgetTester tester, Finder target) async {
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

/// Whether the focused control is the one [target] belongs to.
bool _hasFocus(WidgetTester tester, Finder target) {
  final focus = FocusManager.instance.primaryFocus;
  if (focus == null || focus is FocusScopeNode) return false;
  final focused = focus.context!.findRenderObject();
  final wanted = tester.renderObject(target);
  bool within(RenderObject? inner, RenderObject? outer) {
    for (var at = inner; at != null; at = at.parent) {
      if (at == outer) return true;
    }
    return false;
  }

  // A name can stand inside its control or around it.
  return within(wanted, focused) || within(focused, wanted);
}

Future<void> _tabTo(WidgetTester tester, Finder target, String name) async {
  for (var press = 0; press < 60; press++) {
    if (_hasFocus(tester, target)) return;
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await pumpBounded(tester);
  }
  fail('Tab never reaches $name');
}

String _nameOf(web.Element element) =>
    (element.getAttribute('aria-label') ?? element.textContent ?? '').trim();

/// How many buttons and links of the browser's accessibility tree are called
/// [name]; with [at], only those that cover this point of the page.
int _controlsNamed(Pattern name, {Offset? at}) {
  final nodes = web.document.querySelectorAll(
    '[role="button"], [role="link"], flt-semantics a[href], '
    'flt-semantics button, a[id^="flt-semantic-node"], '
    'button[id^="flt-semantic-node"]',
  );
  final page = web.document
      .querySelector('flutter-view')!
      .getBoundingClientRect();
  var count = 0;
  for (var i = 0; i < nodes.length; i++) {
    final node = nodes.item(i)! as web.Element;
    if (!_nameOf(node).startsWith(name)) continue;
    if (name is String && _nameOf(node) != name) continue;
    if (at != null) {
      final box = node.getBoundingClientRect();
      final x = at.dx + page.left;
      final y = at.dy + page.top;
      if (x < box.left || x > box.right || y < box.top || y > box.bottom) {
        continue;
      }
    }
    count++;
  }
  return count;
}

Future<void> _untilAsked(WidgetTester tester) async {
  await pumpUntilVisible(
    tester,
    _question.hitTestable(),
    label: 'the question about quiet forwards',
  );
  await pumpSettleBounded(tester);
}

Future<void> _untilNextQuestion(WidgetTester tester, String previous) async {
  await pumpUntil(
    tester,
    () => finderHasMatch(_question) && _asked(tester) != previous,
    label: 'the question about the next person',
  );
  await pumpSettleBounded(tester);
}

/// Settings is open with the whole setting in view.
Future<void> _expectSettingInView(WidgetTester tester) async {
  await pumpUntil(
    tester,
    () => browserRoute().path == kPathSettings,
    label: 'Settings',
  );
  final tile = find.byType(NoisyWallTile);
  await pumpUntilVisible(
    tester,
    find.descendant(of: tile, matching: find.byType(Text)).hitTestable(),
    label: 'the setting on screen',
  );
  await pumpSettleBounded(tester);
  final list =
      Scrollable.of(tester.element(tile)).context.findRenderObject()!
          as RenderBox;
  final view = list.localToGlobal(Offset.zero) & list.size;
  final place = tester.getRect(tile);
  expect(place.top, greaterThanOrEqualTo(view.top));
  expect(place.bottom, lessThanOrEqualTo(view.bottom));
  expect(_question, findsNothing);
}

Future<void> _backToQuestion(WidgetTester tester, String question) async {
  await browserBack(tester);
  await pumpUntil(
    tester,
    () => browserRoute().path == kPathInbox,
    label: 'Activity after browser Back',
  );
  await _untilAsked(tester);
  expect(_asked(tester), question);
}

/// Makes one more person, whom the helper calls [name], and has the helper turn
/// their forwards down until the server offers to quiet them. Returns the
/// helper's e-mail.
Future<String> _createOffer(
  WidgetTester tester,
  String name, {
  String? helperEmail,
}) async {
  final fixture = await bootstrapFixture(
    runId: uniqueRunId('quiet-offer'),
    helperEmail: helperEmail,
  );
  await logout(tester);
  await loginAs(tester, fixture.authorEmail);
  for (var number = 1; number <= 2; number++) {
    final id = await createPublishedBeacon(
      title: uniqueRequestTitle('Turned down $number'),
    );
    await forwardBeaconTo(beaconId: id, recipientId: fixture.helperUserId);
    await runGraphQlAs(
      email: fixture.helperEmail,
      restoreEmail: fixture.authorEmail,
      query: RemovalWire.text(RemovalWire.notForMe, id),
    );
  }
  await logout(tester);
  await loginAs(tester, fixture.helperEmail);
  await GetIt.I<ContactsCase>().rename(
    subjectId: fixture.authorUserId,
    contactName: name,
  );
  return fixture.helperEmail;
}

Future<List<Object?>> _listedOffers(String email) async {
  final data = await runGraphQlAs(
    email: email,
    restoreEmail: email,
    query: QuietWire.text(QuietWire.read),
  );
  return (data[QuietWire.read.operation] as Map)[QuietWire.offers]
      as List<Object?>;
}

Future<void> _openActivityAs(WidgetTester tester, String email) async {
  await logout(tester);
  await loginAs(tester, email);
  await GetIt.I<SettingsCubit>().setLocalePreference(kLocalePreferenceEn);
  await goToPath(tester, kPathInbox);
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'The question about quiet forwards works by assistive technology, '
    'keyboard, touch and browser Back',
    (tester) async {
      final semantics = tester.ensureSemantics();
      try {
        await launchApp(app.main);
        await pumpSettleBounded(tester);
        // Run with --browser-dimension 375x667; Chrome keeps some of the
        // height for itself.
        final page = tester.view.physicalSize / tester.view.devicePixelRatio;
        expect(page.width, 375);
        expect(page.height, lessThanOrEqualTo(667));

        final email = await _createOffer(tester, 'Anna');
        await _createOffer(tester, 'Boris', helperEmail: email);
        await _createOffer(tester, 'Clara', helperEmail: email);
        expect(await _listedOffers(email), hasLength(3));

        await _openActivityAs(tester, email);
        await _untilAsked(tester);
        final first = _asked(tester);

        for (final (name, control) in [
          ('Quieter', _quieter),
          ('No', _no),
          ('Do this automatically — in Settings', _link),
        ]) {
          expect(_controlsNamed(name), 1, reason: 'one control «$name»');
          await _tabTo(tester, control, name);
        }
        expect(
          _controlsNamed(_closeName, at: tester.getCenter(_close)),
          1,
          reason: 'one named close control',
        );
        await _tabTo(tester, _close, 'the close control');

        await _tabTo(tester, _link, 'the link');
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await _expectSettingInView(tester);
        await _backToQuestion(tester, first);

        await _touchTap(tester, _link);
        await _expectSettingInView(tester);
        await _backToQuestion(tester, first);
        expect(await _listedOffers(email), hasLength(3));

        await _tabTo(tester, _no, '«No»');
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await _untilNextQuestion(tester, first);
        expect(await _listedOffers(email), hasLength(2));

        final second = _asked(tester);
        await _tabTo(tester, _quieter, '«Quieter»');
        await tester.sendKeyEvent(LogicalKeyboardKey.space);
        await _untilNextQuestion(tester, second);
        expect(await _listedOffers(email), hasLength(1));

        final third = _asked(tester);
        await _tabTo(tester, _close, 'the close control');
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await pumpUntil(
          tester,
          () => !finderHasMatch(_question),
          label: 'the closed question to go',
        );
        expect(await _listedOffers(email), hasLength(1));

        // A new sign-in asks again.
        await _openActivityAs(tester, email);
        await _untilAsked(tester);
        expect(_asked(tester), third);
        await _touchTap(tester, _quieter);
        await pumpUntil(
          tester,
          () => !finderHasMatch(_question),
          label: 'the answered question to go',
        );
        expect(await _listedOffers(email), isEmpty);

        await _openActivityAs(tester, email);
        for (var look = 0; look < 20; look++) {
          await tester.pump(const Duration(milliseconds: 250));
          expect(_question, findsNothing);
        }
      } finally {
        semantics.dispose();
      }
    },
    timeout: const Timeout(Duration(minutes: 10)),
  );
}
