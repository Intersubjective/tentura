import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/domain/entity/beacon_room_consts.dart';
import 'package:tentura/domain/entity/image_entity.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/entity/room_baton_data.dart';
import 'package:tentura/domain/entity/room_message.dart';
import 'package:tentura/domain/entity/room_message_mention_span.dart';
import 'package:tentura/domain/entity/room_read_watermark.dart';
import 'package:tentura/features/beacon_threads/ui/widget/room_baton_card.dart';
import 'package:tentura/features/beacon_threads/ui/widget/room_message_text_body.dart';
import 'package:tentura/features/beacon_threads/ui/widget/room_message_tile.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../support/participant_photo_finder.dart';
import '../../support/phone_surface.dart';
import 'support/room_body_harness.dart';

const _viewer = Profile(id: 'me', displayName: 'Я');
const _author = Profile(
  id: 'author1',
  displayName: 'Автор',
  image: ImageEntity(id: 'author-photo'),
);
const _peer = Profile(id: 'peer', displayName: 'Анна');
const _locale = Locale('ru');
final _l10n = lookupL10n(_locale);
final _time = DateTime.utc(2026, 10);

RoomMessage _message(String id, String body) => RoomMessage(
  id: id,
  beaconId: 'b1',
  authorId: _viewer.id,
  author: _viewer,
  body: body,
  createdAt: _time,
);

void main() {
  for (final visible in [true, false]) {
    testWidgets(
      visible
          ? 'Read by names and pictures the visible author without a participant row'
          : 'Read by uses a localized label without a visible author profile',
      (tester) async {
        await usePhoneSurface(tester);
        final message = _message('own', 'Встречаемся завтра?');
        await pumpBeaconRoomBody(
          tester,
          viewer: _viewer,
          width: 375,
          height: 667,
          locale: _locale,
          enableComposer: false,
          beaconAuthorId: _author.id,
          beaconAuthor: visible ? _author : null,
          roomState: roomBodyStateForSenderReceipts(
            myUserId: _viewer.id,
            viewer: _viewer,
            admittedPeer: _peer,
            messages: [message],
            readWatermarksLoaded: true,
            readWatermarks: {
              for (final id in [_author.id, 'x9'])
                id: RoomReadWatermark(userId: id, lastSeenAt: _time),
              'old-reader': RoomReadWatermark(
                userId: 'old-reader',
                lastSeenAt: _time.subtract(const Duration(minutes: 1)),
              ),
            },
          ),
        );
        await tester.pumpAndSettle();
        final body = find.byType(RoomMessageTextBody);
        expect(body, findsOneWidget);
        await tester.longPressAt(tester.getTopLeft(body) + const Offset(8, 8));
        await tester.pumpAndSettle();
        final readBy = find.text(_l10n.beaconRoomReadByTitle);
        expect(readBy, findsOneWidget);
        await tester.tap(readBy);
        await tester.pumpAndSettle();
        expect(readBy, findsOneWidget);
        expect(participantAvatar('x9'), findsOneWidget);
        expect(participantAvatar('old-reader'), findsNothing);
        expect(find.text(_author.id), findsNothing);
        expect(find.text('x9'), findsNothing);
        expect(tester.takeException(), isNull);
        if (visible) {
          expect(find.text(_author.displayName), findsOneWidget);
          expect(participantPhoto(_author.id), findsOneWidget);
          expect(find.text(_l10n.unknownPerson), findsOneWidget);
        } else {
          expect(find.text(_author.displayName), findsNothing);
          expect(participantPhoto(_author.id), findsNothing);
          expect(find.text(_l10n.unknownPerson), findsNWidgets(2));
        }
      },
    );
  }

  testWidgets('a typing author is named before their participant row arrives', (
    tester,
  ) async {
    await usePhoneSurface(tester);
    final cubit = await pumpBeaconRoomBody(
      tester,
      width: 375,
      height: 667,
      locale: _locale,
      beaconAuthorId: _author.id,
      beaconAuthor: _author,
      roomState: roomBodyState().copyWith(
        participantsLoaded: true,
        typingUserIds: [_author.id],
        participants: [
          roomBodyAdmittedParticipant(
            beaconId: 'b1',
            profile: _author.copyWith(displayName: 'Свежая запись'),
          ),
        ],
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.text(_l10n.beaconRoomTypingOne('Свежая запись')),
      findsOneWidget,
    );
    cubit.emitHarnessState(cubit.state.copyWith(participants: []));
    await tester.pumpAndSettle();
    expect(
      cubit.state.participants.map((p) => p.userId),
      isNot(contains(_author.id)),
    );
    expect(cubit.state.typingUserIds, [_author.id]);
    expect(
      find.text(_l10n.beaconRoomTypingOne(_author.displayName)),
      findsOneWidget,
    );
    expect(find.text(_l10n.beaconRoomTypingMany(1)), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a baton answer names and pictures the visible Request author', (
    tester,
  ) async {
    await pumpBeaconRoomBody(
      tester,
      beaconAuthorId: _author.id,
      beaconAuthor: _author,
      roomState: roomBodyState(
        messages: [
          _message('baton', 'Can you help?').copyWith(
            baton: const RoomBatonAuthorData(
              id: 'baton-1',
              status: RoomBatonStatus.collecting,
              candidates: [
                RoomBatonCandidate(
                  userId: 'author1',
                  title: '',
                  tier: 1,
                  response: RoomBatonResponse.canHelp,
                ),
              ],
              allAnswered: true,
              eligibleCount: 1,
            ),
          ),
        ],
      ),
    );
    await tester.pumpAndSettle();
    final card = find.byType(RoomBatonCard);
    expect(card, findsOneWidget);
    expect(
      find.descendant(of: card, matching: find.text(_author.displayName)),
      findsOneWidget,
    );
    expect(
      find.descendant(of: card, matching: participantPhoto(_author.id)),
      findsOneWidget,
    );
  });

  testWidgets(
    'explicit mentions show the visible author without a roster row',
    (
      tester,
    ) async {
      await pumpBeaconRoomBody(
        tester,
        beaconAuthorId: _author.id,
        beaconAuthor: _author,
        roomState: roomBodyState(
          messages: [
            _message('mention', 'Ask @oldname please').copyWith(
              mentions: [_author.id],
              mentionSpans: const [
                RoomMessageMentionSpan(userId: 'author1', offset: 4, length: 8),
              ],
            ),
          ],
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('Ask ', findRichText: true), findsWidgets);
      expect(
        find.textContaining(_author.displayName, findRichText: true),
        findsWidgets,
      );
      expect(find.textContaining(_author.id, findRichText: true), findsNothing);
    },
  );

  testWidgets(
    'room message tiles show participant titles or localized unknown labels, never IDs',
    (tester) async {
      RoomMessage tick(String id, String title) =>
          _message('tick-$id', '').copyWith(
            semanticMarker: BeaconRoomSemanticMarker.planStepsDone,
            systemMessageKind: BeaconRoomSystemMessageKind.plan,
            systemPayloadJson: jsonEncode({
              'ticks': [
                {
                  'stepId': 'step-$id',
                  'title': title,
                  'assigneeId': id,
                  'actorId': id,
                  'at': _time.toIso8601String(),
                },
              ],
            }),
          );
      await pumpBeaconRoomBody(
        tester,
        locale: _locale,
        beaconAuthorId: _author.id,
        beaconAuthor: _author,
        roomState:
            roomBodyState(
              messages: [
                tick(_peer.id, 'Открыть зал'),
                tick('x9', 'Включить свет'),
                tick(_author.id, 'Принести ключ'),
              ],
            ).copyWith(
              participants: [
                roomBodyAdmittedParticipant(
                  beaconId: 'b1',
                  profile: _peer,
                ).copyWith(
                  userTitle: 'Анна из списка',
                  handle: 'different-handle',
                ),
              ],
            ),
      );
      await tester.pumpAndSettle();
      final tiles = find.byType(RoomMessageTile);
      expect(tiles, findsNWidgets(3));
      Finder tileText(String text) => find.descendant(
        of: tiles,
        matching: find.text(text, findRichText: true),
      );
      expect(
        tileText(_l10n.planLineDoneOwn('Анна из списка', 'Открыть зал')),
        findsOneWidget,
      );
      expect(
        tileText(
          _l10n.planLineDoneOwn(
            _l10n.beaconRoomUnknownParticipant,
            'Включить свет',
          ),
        ),
        findsOneWidget,
      );
      for (final value in [_peer.id, 'x9', _author.id, 'different-handle']) {
        expect(
          find.descendant(
            of: tiles,
            matching: find.textContaining(value, findRichText: true),
          ),
          findsNothing,
        );
      }
      expect(
        tileText(_l10n.planLineDoneOwn(_author.displayName, 'Принести ключ')),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'admission notices name known people and never expose unknown IDs',
    (
      tester,
    ) async {
      RoomMessage admission(String id) => _message('admitted-$id', '').copyWith(
        semanticMarker: BeaconRoomSemanticMarker.participantJoined,
        systemPayloadJson: '{"joinedUserId":"$id","actorUserId":"me"}',
      );
      await pumpBeaconRoomBody(
        tester,
        locale: _locale,
        beaconAuthorId: _author.id,
        beaconAuthor: _author,
        roomState:
            roomBodyState(
              messages: [
                admission(_peer.id),
                admission('x9'),
                admission(_author.id),
              ],
            ).copyWith(
              participants: [
                roomBodyAdmittedParticipant(beaconId: 'b1', profile: _peer),
              ],
            ),
      );
      await tester.pumpAndSettle();
      expect(
        find.text(_l10n.beaconRoomParticipantJoinedBySelf(_peer.displayName)),
        findsOneWidget,
      );
      expect(find.textContaining('x9', findRichText: true), findsNothing);
      expect(
        find.text(_l10n.beaconRoomParticipantJoinedBySelf(_author.displayName)),
        findsOneWidget,
      );
      expect(
        find.text(_l10n.beaconRoomParticipantJoinedBySelfUnknown),
        findsOneWidget,
      );
    },
  );
}
