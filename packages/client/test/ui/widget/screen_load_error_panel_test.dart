import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/data/service/remote_api_client/exception.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/exception/generic_exception.dart';
import 'package:tentura/features/auth/domain/exception.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/widget/screen_load_error_panel.dart';

import '../../support/phone_surface.dart';

void main() {
  late L10n l10n;

  setUpAll(() async {
    l10n = await L10n.delegate.load(const Locale('en'));
  });

  test('classifies network errors', () {
    final details = describeScreenLoadError(
      error: const ConnectionUplinkException(),
      l10n: l10n,
    );
    expect(details.kind, ScreenLoadErrorKind.network);
    expect(details.title, l10n.screenLoadErrorNetworkTitle);
    expect(details.supportRef, startsWith('E'));
  });

  test('classifies a request timeout as a network error (#513)', () {
    final details = describeScreenLoadError(
      error: const RequestTimeoutException(),
      l10n: l10n,
    );
    expect(details.kind, ScreenLoadErrorKind.network);
  });

  test('classifies session errors', () {
    final details = describeScreenLoadError(
      error: const AuthSessionLostException(),
      l10n: l10n,
    );
    expect(details.kind, ScreenLoadErrorKind.session);
    expect(details.message, contains('session'));
  });

  test('surfaces server message as detail', () {
    final details = describeScreenLoadError(
      error: const RemoteApiException('field "foo" not found'),
      l10n: l10n,
    );
    expect(details.kind, ScreenLoadErrorKind.server);
    expect(details.detail, 'field "foo" not found');
  });

  test('classifies permission-like server messages', () {
    final details = describeScreenLoadError(
      error: const RemoteApiException('permission denied for table beacon'),
      l10n: l10n,
    );
    expect(details.kind, ScreenLoadErrorKind.permissions);
  });

  test('a read still refused after its retries is a server error with '
      'readable text', () {
    final details = describeScreenLoadError(
      error: const RemoteApiRetryLaterException(Duration(seconds: 2)),
      l10n: l10n,
    );
    expect(details.kind, ScreenLoadErrorKind.server);
    expect(details.message, isNot(contains('RETRY_LATER')));
    expect(details.message.toLowerCase(), contains('busy'));
  });

  test('retry-later text is localized in Russian', () {
    const error = RemoteApiRetryLaterException(Duration(seconds: 2));
    expect(error.toRu, isNot(contains('RETRY_LATER')));
    expect(error.toRu, contains('Сервер занят'));
  });

  test('GraphQLNoDataException has no on-screen detail (#1436)', () {
    const error = GraphQLNoDataException(label: 'BeaconFetchById');
    final details = describeScreenLoadError(error: error, l10n: l10n);
    expect(details.detail, isNull);
    expect(details.supportDiagnostic, contains('OperationResponse'));
    final clipboard = screenLoadErrorSupportClipboardText(
      details: details,
      l10n: l10n,
    );
    expect(clipboard, contains('OperationResponse'));
    expect(clipboard, contains('BeaconFetchById'));
  });

  group('GraphQLNoDataException load panel (#1436)', () {
    const error = GraphQLNoDataException(label: 'BeaconFetchById');

    Future<void> pumpPanel(WidgetTester tester, Locale locale) async {
      final panelL10n = await L10n.delegate.load(locale);
      final details = describeScreenLoadError(error: error, l10n: panelL10n);
      await tester.pumpWidget(
        MaterialApp(
          theme: TenturaTheme.light(),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          locale: locale,
          home: Scaffold(
            body: ScreenLoadErrorPanel(
              details: details,
              onRetry: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('hides OperationResponse on a 375×667 phone in English', (
      tester,
    ) async {
      await usePhoneSurface(tester);
      await pumpPanel(tester, const Locale('en'));
      expect(find.textContaining('OperationResponse'), findsNothing);
      expect(find.textContaining('BeaconFetchById'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('hides OperationResponse on a 375×667 phone in Russian', (
      tester,
    ) async {
      await usePhoneSurface(tester);
      await pumpPanel(tester, const Locale('ru'));
      expect(find.textContaining('OperationResponse'), findsNothing);
      expect(find.textContaining('BeaconFetchById'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });
}
