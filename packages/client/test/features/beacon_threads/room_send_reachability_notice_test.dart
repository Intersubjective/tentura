import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'package:tentura/features/beacon_threads/domain/room_host.dart';
import 'package:tentura/features/beacon_threads/ui/widget/room_message_tile.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/widget/pending_attachments.dart';

import '../../support/phone_surface.dart';
import 'support/room_hint_wire_harness.dart';
import 'support/room_send_harness.dart';
import 'support/room_send_wire.dart';

// A web fetch rejection does not expose the socket error (e.g. a reset) to
// the app. Keep it at the HTTP boundary so Ferry classifies the failed write.
http.ClientException _failedFetch() => http.ClientException('Failed to fetch');

void main() {
  const viewer = roomHintWireViewerId;
  for (final (description, photo, dropsOffline) in [
    (
      'a failed Post reply fetch while online offers neutral Retry',
      false,
      false,
    ),
    (
      'an interrupted Discussion photo upload while online offers neutral Retry',
      true,
      false,
    ),
    (
      'a Discussion photo still unsent after reconnect offers neutral Retry',
      true,
      true,
    ),
  ]) {
    testWidgets(description, (tester) async {
      if (photo) await usePhoneSurface(tester);
      final locale = Locale(photo ? 'ru' : 'en');
      final copy = lookupL10n(locale);
      final upload = photo ? Completer<void>() : null;
      final server = RoomSendWire()
        ..beforeUploadCommit = upload
        ..createMessageError = photo ? null : _failedFetch();
      await server.run(tester, (repo) async {
        final session = RoomSendHarness(repo);
        await session.register(userId: viewer);
        final room = session.newRoom(
          capabilities: photo
              ? const RoomCapabilities.request()
              : const RoomCapabilities.post(),
        );
        try {
          await session.mount(tester, room, locale: locale);
          final offline = inSendComposer(
            find.text(copy.beaconRoomSendFailedOffline),
          );
          final neutral = inSendComposer(
            find.textContaining(
              photo ? RegExp(r'^Не отправлено\.?$') : RegExp(r'^Not sent\.?$'),
            ),
          );
          final retry = inSendComposer(find.text(copy.beaconRoomSendRetry));
          expect(retry, findsNothing);
          if (photo) {
            await attachSendTestPhoto(tester);
            expect(find.byType(PendingAttachmentPreview), findsOneWidget);
          }
          final body = photo ? 'Карта встречи' : 'I can bring the map';
          await enterRoomSend(tester, body);
          await pumpUntilSendState(tester, () => server.writes.isNotEmpty);
          expect(server.writes.single.variables['body'], body);
          final key = server.writes.single.variables['clientMessageId'];
          expect(
            key,
            isA<String>().having((s) => s.isNotEmpty, 'nonempty', isTrue),
          );
          if (upload != null) {
            expect(server.uploadedFiles, [sendTestPhoto]);
            expect(sendComposerProgress, findsOneWidget);
            if (dropsOffline) {
              session.disconnect(userId: viewer);
              await tester.pump();
            }
            server.beforeUploadCommit = null;
            upload.completeError(_failedFetch());
          }
          await pumpUntilSendState(tester, () => retry.evaluate().isNotEmpty);
          await pumpSendFrames(tester);
          expect(server.writes, hasLength(1));
          expect(server.committedIds, isEmpty);
          if (dropsOffline) {
            expect(offline, findsOneWidget);
            expect(neutral, findsNothing);
            expect(retry.hitTestable(), findsOneWidget);
            // Reachability recovers, but RoomMessageCreate still fails.
            server.createMessageError = _failedFetch();
            session.reconnect(userId: viewer);
            await pumpUntilSendState(tester, () => server.writes.length >= 2);
            await pumpSendFrames(tester);
            expect(server.writes, hasLength(2));
            expect(server.committedIds, isEmpty);
          }

          expect(tester.takeException(), isNull);
          expect(offline, findsNothing, reason: 'reachability now says online');
          expect(neutral.hitTestable(), findsOneWidget);
          expect(retry.hitTestable(), findsOneWidget);
          for (final label in [neutral, retry]) {
            expect(
              tester.renderObject<RenderParagraph>(label).didExceedMaxLines,
              isFalse,
            );
          }

          // A quick second tap cannot write a duplicate, even if the first
          // Retry hasn't yet removed the action from the rendered composer.
          server.createMessageError = null;
          final retryTarget = tester.getCenter(retry);
          await tester.tapAt(retryTarget);
          await tester.tapAt(retryTarget);
          await pumpSendFrames(tester);
          expect(
            server.writes.map(
              (write) => (
                write.variables['body'],
                write.variables['clientMessageId'],
              ),
            ),
            List.filled(dropsOffline ? 3 : 2, (body, key)),
          );
          if (photo) {
            expect(server.uploadedFiles, [sendTestPhoto, sendTestPhoto]);
          }
          expect(server.committedIds, [sentOnWireId]);
          final row = find.byWidgetPredicate(
            (w) => w is RoomMessageTile && w.message.body == body,
          );
          expect(row, findsOneWidget);
          expect(tester.widget<RoomMessageTile>(row).message.id, sentOnWireId);
          expect(neutral, findsNothing);
          expect(offline, findsNothing);
          expect(retry, findsNothing);
          expect(tester.takeException(), isNull);
        } finally {
          if (upload != null && !upload.isCompleted) upload.complete();
          await tester.pumpWidget(const SizedBox.shrink());
          await room.close();
        }
      });
    });
  }
}
