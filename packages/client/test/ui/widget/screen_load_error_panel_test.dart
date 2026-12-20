import 'dart:async';
import 'dart:math' as math;

import 'package:ferry/ferry.dart' as gql show ServerException;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/data/service/remote_api_client/exception.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/exception/generic_exception.dart';
import 'package:tentura/features/auth/domain/exception.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/widget/screen_load_error_panel.dart';

import '../../support/phone_surface.dart';
import '../../support/screen_load_error_diagnostics.dart';

Future<void> _pumpPanel(
  WidgetTester tester,
  L10n l10n,
  ScreenLoadErrorDetails details,
  VoidCallback onRetry, {
  ThemeData? theme,
}) async {
  await usePhoneSurface(tester);
  await tester.pumpWidget(
    MaterialApp(
      locale: Locale(l10n.localeName),
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      theme: theme ?? TenturaTheme.light(),
      home: TenturaResponsiveScope(
        child: Scaffold(
          body: ScreenLoadErrorPanel(details: details, onRetry: onRetry),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<Object> _parallelFailure(Object error) async {
  try {
    await [Future<void>.value(), Future<void>.error(error)].wait;
    // ignore: avoid_catching_errors -- use the real Future.wait failure shape.
  } on ParallelWaitError<Object?, Object?> catch (failure) {
    return failure;
  }
  fail('Expected one failed load and one successful sibling');
}

void main() {
  late L10n l10n;

  setUpAll(() async {
    l10n = await L10n.delegate.load(const Locale('en'));
  });

  for (final makeTheme in [TenturaTheme.light, TenturaTheme.dark]) {
    final theme = makeTheme();
    testWidgets(
      'support reference is readable in ${theme.brightness.name} theme',
      (tester) async {
        final details = describeScreenLoadError(
          error: const ConnectionUplinkException(),
          l10n: l10n,
        );
        await _pumpPanel(tester, l10n, details, () {}, theme: theme);
        final reference = find.text(
          l10n.screenLoadErrorSupportRef(details.supportRef),
        );
        expect(reference, findsOneWidget);
        final scheme = Theme.of(
          tester.element(find.byType(Scaffold)),
        ).colorScheme;
        final foreground = tester.widget<Text>(reference).style?.color;
        expect(foreground, scheme.onSurfaceVariant);
        final fg = foreground!.computeLuminance();
        final bg = Theme.of(
          tester.element(find.byType(Scaffold)),
        ).scaffoldBackgroundColor.computeLuminance();
        expect(
          (math.max(fg, bg) + 0.05) / (math.min(fg, bg) + 0.05),
          greaterThanOrEqualTo(4.5),
        );
      },
    );
  }

  testWidgets(
    'Details reveals distinct diagnostics and Copy ends with the support reference',
    (tester) async {
      final copies = <String>[];
      final messenger = tester.binding.defaultBinaryMessenger
        ..setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method == 'Clipboard.setData') {
            final args = call.arguments as Map<Object?, Object?>;
            copies.add(args['text']! as String);
          }
          return null;
        });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );
      const title = 'Could not load the discussion';
      const message = 'Try again';
      const detail = 'Upstream read unavailable';
      const ref = 'E-ROOM';
      ScreenLoadErrorDetails diagnostics(String detail) =>
          ScreenLoadErrorDetails(
            kind: ScreenLoadErrorKind.server,
            title: title,
            message: message,
            detail: detail,
            supportRef: ref,
          );
      await _pumpPanel(tester, l10n, diagnostics(detail), () {});
      expect(find.text(detail), findsNothing);
      await tester.tap(find.text(l10n.copyToClipboard));
      await tester.pump();
      expect(copies, [
        [
          title,
          message,
          detail,
          l10n.screenLoadErrorSupportRef(ref),
        ].join('\n'),
      ]);
      final tile = find.text(l10n.beaconDetailsSection);
      await tester.tap(tile);
      await tester.pumpAndSettle();
      expect(find.text(detail), findsOneWidget);

      await _pumpPanel(tester, l10n, diagnostics(message), () {});
      expect(tile, findsNothing);
    },
  );

  testWidgets(
    'RU connection error shows one localized message, no English (#1503)',
    (
      tester,
    ) async {
      final ru = await L10n.delegate.load(const Locale('ru'));
      final details = describeScreenLoadError(
        error: const ConnectionUplinkException(),
        l10n: ru,
      );
      expect(details.detail, isNull);
      await _pumpPanel(tester, ru, details, () {});
      expect(find.text(ru.screenLoadErrorNetworkTitle), findsOneWidget);
      expect(find.text(details.message), findsOneWidget);
      expect(find.text('No Internet connection'), findsNothing);
      expect(
        find.textContaining('No Internet', findRichText: true),
        findsNothing,
      );
    },
  );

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

  group('Wrapped busy loads offer localized Retry', () {
    const busy = RemoteApiRetryLaterException(Duration(seconds: 2));
    const operation = 'FetchRoomMessages';
    for (final (language, message) in [
      ('en', 'Busy right now. Try again in a few seconds.'),
      ('ru', 'Сервер занят. Попробуйте ещё раз через несколько секунд.'),
    ]) {
      for (final wrapper in [
        'GraphQLException',
        'ServerException',
        'ParallelWaitError',
      ]) {
        testWidgets('$wrapper preserves busy copy ($language)', (tester) async {
          final localized = lookupL10n(Locale(language));
          final error = switch (wrapper) {
            'GraphQLException' => const GraphQLException(
              label: operation,
              error: busy,
            ),
            'ServerException' => const gql.ServerException(
              originalException: busy,
            ),
            _ => await _parallelFailure(busy),
          };
          final bare = describeScreenLoadError(error: busy, l10n: localized);
          final details = describeScreenLoadError(
            error: error,
            l10n: localized,
          );
          var retries = 0;
          await _pumpPanel(tester, localized, details, () => retries++);

          expect(details.kind, bare.kind);
          expect(details.message, bare.message);
          expect(find.text(message), findsOneWidget);
          await expectPrivateLoadErrorDiagnostics(
            tester,
            l10n: localized,
            title: localized.screenLoadErrorServerTitle,
            message: message,
            exceptionText: error.toString(),
            operationLabel: wrapper == 'GraphQLException' ? operation : null,
          );
          final retry = find.text(localized.myWorkRetry);
          expect(retry, findsOneWidget);
          await tester.ensureVisible(retry);
          await tester.tap(retry);
          expect(retries, 1);
          expect(tester.takeException(), isNull);
        });
      }
    }
  });

  testWidgets('No-data diagnostics stay behind Details but are always copied', (
    tester,
  ) async {
    const operation = 'FetchRoomMessages';
    const error = GraphQLNoDataException(label: operation);
    final details = describeScreenLoadError(error: error, l10n: l10n);
    await _pumpPanel(tester, l10n, details, () {});
    expect(find.textContaining('OperationResponse has no data'), findsNothing);
    await expectPrivateLoadErrorDiagnostics(
      tester,
      l10n: l10n,
      title: l10n.screenLoadErrorUnknownTitle,
      message: l10n.screenLoadErrorUnknownBody,
      exceptionText: error.toString(),
      operationLabel: operation,
    );
  });
}
