import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:integration_test/integration_test.dart';
import 'package:web/web.dart' as web;

import 'package:tentura/env.dart';
import 'package:tentura/features/notification/ui/widget/notification_permission_device_tile.dart';
import 'package:tentura/features/settings/ui/bloc/settings_cubit.dart';
import 'package:tentura/main.dart' as app;
import 'package:tentura/ui/l10n/l10n.dart';

import 'support/e2e_test_helpers.dart';

/// Notification help reads the permission and the browser from the real web
/// platform, and never asks for the permission.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'a browser that already refused gets the site settings steps without '
    'being asked',
    (tester) async {
      final spy = _PermissionSpy();
      final original = _describe(_notification, 'permission');
      addTearDown(() {
        _restore(_notification, 'permission', original);
        spy.restore();
      });
      _override(_notification, 'permission', 'denied'.toJS);

      await _openNotificationSettings(tester);

      _expectRowText(tester, ['site settings', 'Allow']);
      final l10n = L10n.of(tester.element(_row))!;
      expect(
        find.text(l10n.notificationPermissionBlocked),
        findsNothing,
        reason: 'the steps replace the general paragraph',
      );
      expect(
        find.descendant(
          of: _row,
          matching: find.text(l10n.notificationPromptAllow),
        ),
        findsNothing,
      );
      _expectAtMostThreeSteps(tester, l10n);
      expect(spy.requests, 0);
    },
  );

  testWidgets(
    'iPhone Safari without a Notification global gets the Home Screen steps',
    (tester) async {
      final spy = _PermissionSpy();
      final navigator = web.window.navigator as JSObject;
      final global = _describe(globalContext, 'Notification');
      final agent = _describe(navigator, 'userAgent');
      addTearDown(() {
        _restore(globalContext, 'Notification', global);
        _restore(navigator, 'userAgent', agent);
        spy.restore();
      });
      _override(
        navigator,
        'userAgent',
        'Mozilla/5.0 (iPhone; CPU iPhone OS 17_4 like Mac OS X) '
                'AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.4 '
                'Mobile/15E148 Safari/604.1'
            .toJS,
      );
      globalContext.delete('Notification'.toJS);

      await _openNotificationSettings(tester);

      expect(globalContext.has('Notification'), isFalse);
      _expectRowText(tester, ['Share', 'Add to Home Screen', 'open']);
      expect(spy.requests, 0);
    },
  );
}

final _row = find.byType(NotificationPermissionDeviceTile);

Future<void> _openNotificationSettings(WidgetTester tester) async {
  expect(kIsWeb, isTrue);
  await launchApp(() async {
    // Synthetic configuration enables the shipped Firebase/FlutterFire stack
    // without credentials.
    final getIt = GetIt.I
      ..registerSingleton<Env>(
        const Env(
          firebaseApiKey: 'AIza-test-only',
          firebaseAppId: '1:123456789:web:0123456789abcdef',
          firebaseProjectId: 'tentura-local-e2e',
          firebaseMessagingSenderId: '123456789',
        ),
      )
      ..skipDoubleRegistration = true;
    try {
      await app.main();
    } finally {
      getIt.skipDoubleRegistration = false;
    }
  });
  await pumpSettleBounded(tester);
  final fixture = await bootstrapFixture(
    runId: uniqueRunId('permission-help'),
  );
  await logout(tester);
  await loginAs(tester, fixture.authorEmail);
  await goToPath(tester, kPathNotificationSettings);
  await GetIt.I<SettingsCubit>().setLocalePreference('en');
  await pumpUntilVisible(
    tester,
    find.descendant(of: _row, matching: find.byType(ListTile)),
  );
  await pumpSettleBounded(tester);
}

String _rowText(WidgetTester tester) => tester
    .widgetList<RichText>(
      find.descendant(of: _row, matching: find.byType(RichText)),
    )
    .map((w) => w.text.toPlainText())
    .join('\n');

/// A first line ending with a colon introduces the steps and is not one.
void _expectAtMostThreeSteps(WidgetTester tester, L10n l10n) {
  final lines = _rowText(tester)
      .split('\n')
      .map((line) => line.trim())
      // Skips icon glyphs, bare step numbers and the row title.
      .where(
        (line) =>
            RegExp(r'\p{L}', unicode: true).hasMatch(line) &&
            line != l10n.notificationPermissionDeviceTitle,
      )
      .toList();
  final lead = lines.isNotEmpty && lines.first.endsWith(':') ? 1 : 0;
  expect(lines.length - lead, inInclusiveRange(2, 3), reason: '$lines');
}

void _expectRowText(WidgetTester tester, List<String> inOrder) {
  final text = _rowText(tester);
  var from = 0;
  for (final phrase in inOrder) {
    final at = text.toLowerCase().indexOf(phrase.toLowerCase(), from);
    expect(at, isNonNegative, reason: '"$phrase" in: $text');
    from = at + phrase.length;
  }
}

@JS('Notification')
external JSObject get _notification;

@JS('Object.getOwnPropertyDescriptor')
external JSObject? _describe(JSObject target, String name);

@JS('Object.defineProperty')
external void _defineProperty(JSObject target, String name, JSObject value);

@JS('Reflect.deleteProperty')
external bool _deleteProperty(JSObject target, String name);

/// Makes [name] on [target] read as [value].
void _override(JSObject target, String name, JSAny value) => _defineProperty(
  target,
  name,
  JSObject()
    ..['configurable'] = true.toJS
    ..['value'] = value,
);

void _restore(JSObject target, String name, JSObject? original) {
  if (original == null) {
    _deleteProperty(target, name);
  } else {
    _defineProperty(target, name, original);
  }
}

/// Counts permission requests without opening a native prompt.
class _PermissionSpy {
  _PermissionSpy() : _global = _notification {
    _original = _global['requestPermission'];
    _global['requestPermission'] = (() {
      requests++;
      return Future.value('default'.toJS).toJS;
    }).toJS;
  }

  // Held so it can be restored even while the global is removed.
  final JSObject _global;
  late final JSAny? _original;
  int requests = 0;

  void restore() => _global['requestPermission'] = _original;
}
