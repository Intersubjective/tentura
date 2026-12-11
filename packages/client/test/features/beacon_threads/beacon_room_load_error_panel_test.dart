import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/data/service/remote_api_client/exception.dart';
import 'package:tentura/domain/exception/generic_exception.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/widget/screen_load_error_panel.dart';

import '../../support/screen_load_error_diagnostics.dart';
import 'support/room_hint_wire_harness.dart';
import 'support/wire_room_widget.dart';

const _fetchRoomMessagesLabel = 'FetchRoomMessages';
const _noData = {'data': null, 'errors': <Object>[]};
const _busyDiagnostic = 'Internal admission guard refused the read';
const _busyResponse = {
  'data': null,
  'errors': [
    {
      'message': _busyDiagnostic,
      'extensions': {'code': '1704', 'retryAfterMs': 10},
    },
  ],
};

void main() {
  testWidgets(
    'An empty room response gets safe localized copy and a copyable reference',
    (
      tester,
    ) async {
      final server = RoomHintWireServer()..messageListFailure = _noData;
      final (:cubit, wire: _) = await pumpWireRoom(tester, server);
      expect(server.queried, contains('RoomMessageList'));
      expect(cubit.state.messages, isEmpty);
      expect(cubit.state.loadError, isA<GraphQLNoDataException>());
      final error = cubit.state.loadError! as GraphQLNoDataException;
      final l10n = lookupL10n(const Locale('ru'));
      expect(error.label, _fetchRoomMessagesLabel);
      expect(
        find.textContaining('OperationResponse has no data'),
        findsNothing,
      );
      expect(find.textContaining('RoomMessageList'), findsNothing);
      expect(find.text(l10n.myWorkRetry), findsOneWidget);
      await expectPrivateLoadErrorDiagnostics(
        tester,
        l10n: l10n,
        title: l10n.screenLoadErrorUnknownTitle,
        message: l10n.screenLoadErrorUnknownBody,
        exceptionText: error.toString(),
        operationLabel: _fetchRoomMessagesLabel,
      );
    },
  );

  testWidgets(
    'Retry on the shared error panel reloads and shows the room messages',
    (tester) async {
      final server = RoomHintWireServer()..messageListFailure = _noData;
      final (:cubit, wire: _) = await pumpWireRoom(tester, server);
      final l10n = lookupL10n(const Locale('ru'));
      expect(cubit.state.loadError, isA<GraphQLNoDataException>());
      int messageReads() =>
          server.queried.where((q) => q == 'RoomMessageList').length;
      final beforeRetry = messageReads();
      expect(beforeRetry, greaterThan(0));
      final panel = find.byType(ScreenLoadErrorPanel);
      expect(panel, findsOneWidget);
      expect(find.text(cubit.state.loadError.toString()), findsNothing);
      const body = 'Встречаемся завтра';
      expect(find.textContaining(body, findRichText: true), findsNothing);
      server
        ..messageListFailure = null
        ..messageRows = [
          roomHintWireMessageRow(
            id: 'Mretry000001',
            authorId: 'Uauthor000001',
            authorTitle: 'Анна',
            createdAt: '2026-06-30T12:00:00Z',
            body: body,
          ),
        ];

      await tester.tap(
        find.descendant(of: panel, matching: find.text(l10n.myWorkRetry)),
      );
      final message = find.textContaining(body, findRichText: true);
      for (var i = 0; i < 50 && message.evaluate().isEmpty; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(milliseconds: 20));
      }
      expect(messageReads(), beforeRetry + 1);
      expect(panel, findsNothing);
      expect(message, findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  for (final (language, copy) in [
    ('en', 'Busy right now. Try again in a few seconds.'),
    ('ru', 'Сервер занят. Попробуйте ещё раз через несколько секунд.'),
  ]) {
    testWidgets(
      'A room read still refused after admission retries offers localized Retry ($language)',
      (
        tester,
      ) async {
        final server = RoomHintWireServer()..messageListFailure = _busyResponse;
        final locale = Locale(language);
        final (:cubit, wire: _) = await pumpWireRoom(
          tester,
          server,
          locale: locale,
        );
        expect(
          server.queried.where((q) => q == 'RoomMessageList').length,
          greaterThan(1),
        );
        final error = cubit.state.loadError;
        expect(
          error,
          anyOf(
            isA<RemoteApiRetryLaterException>(),
            isA<GraphQLException>().having(
              (failure) => failure.error,
              'typed busy cause',
              isA<RemoteApiRetryLaterException>(),
            ),
          ),
        );
        final l10n = lookupL10n(locale);
        expect(find.text(l10n.myWorkRetry), findsOneWidget);
        expect(find.textContaining(_busyDiagnostic), findsNothing);
        expect(find.textContaining('RoomMessageList'), findsNothing);
        await expectPrivateLoadErrorDiagnostics(
          tester,
          l10n: l10n,
          title: l10n.screenLoadErrorServerTitle,
          message: copy,
          exceptionText: error.toString(),
          operationLabel: _fetchRoomMessagesLabel,
        );
      },
    );
  }

  testWidgets(
    'A busy participant read among parallel room loads offers localized Retry',
    (tester) async {
      final server = RoomHintWireServer()
        ..participantListResponse = _busyResponse;
      final (:cubit, wire: _) = await pumpWireRoom(
        tester,
        server,
        participantsOverWire: true,
      );
      expect(
        server.queried,
        containsAllInOrder(['RoomMessageList', 'BeaconParticipantList']),
      );
      expect(
        server.queried.where((q) => q == 'BeaconParticipantList').length,
        greaterThan(1),
      );

      final error = cubit.state.loadError;
      expect(
        error,
        anyOf(
          isA<ParallelWaitError<Object?, Object?>>(),
          isA<RemoteApiRetryLaterException>(),
        ),
      );
      final l10n = lookupL10n(const Locale('ru'));
      expect(find.text(l10n.myWorkRetry), findsOneWidget);
      expect(find.textContaining('ParallelWaitError'), findsNothing);
      expect(find.textContaining(_busyDiagnostic), findsNothing);
      await expectPrivateLoadErrorDiagnostics(
        tester,
        l10n: l10n,
        title: l10n.screenLoadErrorServerTitle,
        message: 'Сервер занят. Попробуйте ещё раз через несколько секунд.',
        exceptionText: error.toString(),
        operationLabel: 'BeaconParticipantList',
      );
    },
  );
}
