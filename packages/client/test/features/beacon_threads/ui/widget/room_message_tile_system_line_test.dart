import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon_participant.dart';
import 'package:tentura/domain/entity/beacon_room_consts.dart';
import 'package:tentura/domain/entity/coordination_item.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/entity/room_message.dart';
import 'package:tentura/features/beacon_threads/ui/widget/room_message_tile.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../support/room_body_harness.dart';
import '../../support/room_system_line_finder.dart';

const _viewer = Profile(id: 'viewer', displayName: 'Viewer');
const _host = Profile(id: 'host', displayName: 'Sam');
const _helper = Profile(id: 'helper', displayName: 'Ann');
final _date = DateTime.utc(2026, 8);
final _l10n = lookupL10n(const Locale('en'));

RoomMessage _message(
  Map<String, Object?> payload, {
  int? marker,
  int? kind,
  Profile author = _host,
}) => RoomMessage(
  id: 'notice',
  beaconId: 'room',
  authorId: author.id,
  author: author,
  body: '',
  createdAt: _date,
  semanticMarker: marker,
  systemMessageKind: kind,
  systemPayloadJson: jsonEncode(payload),
);

Future<void> _pumpTile(
  WidgetTester tester,
  RoomMessage message, {
  ValueChanged<String>? onScrollToSource,
  Locale locale = const Locale('en'),
}) async {
  await tester.binding.setSurfaceSize(const Size(375, 667));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    BlocProvider<ProfileCubit>.value(
      value: RoomBodyHarnessProfileCubit(_viewer),
      child: MaterialApp(
        locale: locale,
        theme: TenturaTheme.light(),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: TenturaResponsiveScope(
          child: Scaffold(
            body: RoomMessageTile(
              message: message,
              myProfile: _viewer,
              participants: [
                BeaconParticipant(
                  id: 'participant',
                  beaconId: 'room',
                  userId: _helper.id,
                  userTitle: _helper.displayName,
                  role: BeaconParticipantRoleBits.helper,
                  roomAccess: RoomAccessBits.admitted,
                  status: 0,
                  createdAt: _date,
                  updatedAt: _date,
                ),
              ],
              onToggleReaction: (_, _) async {},
              onScrollToPromoteSource: onScrollToSource,
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void _expectSharedLine(
  WidgetTester tester,
  String label, {
  required IconData? icon,
  int? maxLines,
  bool announcedOnce = false,
  bool centered = false,
}) {
  final text = find.text(label);
  expect(text, findsOneWidget);
  if (maxLines != null) expect(tester.widget<Text>(text).maxLines, maxLines);
  if (announcedOnce) {
    // Search for any node containing the line, so a merged node reading it
    // twice cannot hide behind an exact-label match on another node.
    final spoken = find.semantics.byLabel(RegExp(RegExp.escape(label)));
    expect(spoken, findsOne);
    expect(spoken.evaluate().single.label, label);
  }

  final tile = find.byType(RoomMessageTile);
  final line = find.descendant(of: tile, matching: roomSystemLine);
  expect(line, findsOneWidget);
  Finder inLine(Finder matching) =>
      find.descendant(of: line, matching: matching);
  expect(inLine(text), findsOneWidget);
  expect(
    inLine(find.byType(Icon)),
    icon == null ? findsNothing : findsOneWidget,
  );
  final glyph = icon == null ? null : inLine(find.byIcon(icon));
  if (glyph != null) expect(glyph, findsOneWidget);
  if (centered) {
    expect(tester.widget<Text>(text).textAlign, TextAlign.center);
    final textBox = tester.getRect(text);
    final content = glyph == null
        ? textBox
        : textBox.expandToInclude(tester.getRect(glyph));
    expect(content.center.dx, closeTo(tester.getCenter(tile).dx, 1));
    if (glyph != null) {
      expect(tester.getCenter(glyph).dx, lessThan(textBox.center.dx));
      expect(tester.getCenter(glyph).dy, closeTo(textBox.center.dy, 1));
    }
  }
}

void main() => group('room tile system notices', _testSystemNotices);

void _testSystemNotices() {
  for (final (name, message, label, icon, maxLines, centered) in [
    (
      'admission centers the icon before the label and announces the line once',
      _message({
        'joinedUserId': _helper.id,
      }, marker: BeaconRoomSemanticMarker.participantJoined),
      _l10n.beaconRoomParticipantJoinedByActor('Ann', 'Sam'),
      Icons.person_add_alt_1_outlined,
      3,
      true,
    ),
    (
      'a departure names the helper and reason in one spoken line',
      _message(
        {'leftUserId': _helper.id, 'withdrawReason': 'timing'},
        marker: BeaconRoomSemanticMarker.participantLeft,
        author: _helper,
      ),
      _l10n.beaconRoomParticipantLeft('Ann', _l10n.withdrawTimingChanged),
      Icons.person_remove_outlined,
      null,
      false,
    ),
    (
      'removal names the removed helper in one spoken line',
      _message({
        'removedUserId': _helper.id,
      }, marker: BeaconRoomSemanticMarker.participantRemoved),
      _l10n.beaconRoomParticipantRemoved('Ann'),
      Icons.person_remove_outlined,
      3,
      false,
    ),
    (
      'a status change is centered without an icon and announced once',
      _message({
        'version': 1,
        'fromStatus': 0,
        'toStatus': 8,
        'reason': 'enoughHelp',
      }, kind: BeaconRoomSystemMessageKind.statusChanged),
      _l10n.roomStatusChangedByActor('Sam', 'Open', 'Enough help'),
      null,
      3,
      true,
    ),
    (
      'converting a Post to a Request announces one iconless line',
      _message({}, kind: BeaconRoomSystemMessageKind.convertedToRequest),
      _l10n.roomConvertedToRequestNotice('Sam'),
      null,
      3,
      true,
    ),
    (
      'renaming a Request announces both titles in one iconless line',
      _message({
        'version': 1,
        'field': 'title',
        'from': 'Move',
        'to': 'Move on Saturday',
      }, kind: BeaconRoomSystemMessageKind.requestEdited),
      'Sam renamed the request: “Move” → “Move on Saturday”',
      null,
      3,
      true,
    ),
    (
      'taking the baton names the taker in one iconless line',
      _message({
        'batonId': 'baton-1',
        'takerUserId': _helper.id,
      }, marker: BeaconRoomSemanticMarker.batonTaken),
      _l10n.batonTookIt('Ann'),
      null,
      3,
      true,
    ),
  ]) {
    testWidgets(name, (tester) async {
      await _pumpTile(tester, message);
      _expectSharedLine(
        tester,
        label,
        icon: icon,
        maxLines: maxLines,
        announcedOnce: true,
        centered: centered,
      );
    });
  }

  testWidgets('admission with an offer keeps the quote below the shared line', (
    tester,
  ) async {
    await _pumpTile(
      tester,
      _message(
        {'joinedUserId': _helper.id, 'offerNote': 'I can drive'},
        marker: BeaconRoomSemanticMarker.participantJoined,
      ),
    );
    final label = _l10n.beaconRoomParticipantJoinedByActor('Ann', 'Sam');
    final quote = find.byKey(const Key('room-participant-joined-offer-quote'));
    expect(quote, findsOneWidget);
    expect(
      find.text(_l10n.beaconRoomParticipantJoinedOfferQuote('I can drive')),
      findsOneWidget,
    );
    expect(
      tester.getTopLeft(quote).dy,
      greaterThan(tester.getBottomLeft(find.text(label)).dy),
    );
    _expectSharedLine(
      tester,
      label,
      icon: Icons.person_add_alt_1_outlined,
      maxLines: 3,
    );
  });

  testWidgets('a departure with a note allows four lines on a Russian phone', (
    tester,
  ) async {
    const note =
        'Не смогу приехать утром, но могу передать все инструменты соседям '
        'и договориться о том, чтобы в воскресенье они помогли собрать вещи.';
    const locale = Locale('ru');
    final ru = lookupL10n(locale);
    await _pumpTile(
      tester,
      _message(
        {'leftUserId': _helper.id, 'withdrawReason': 'timing', 'note': note},
        marker: BeaconRoomSemanticMarker.participantLeft,
        author: _helper,
      ),
      locale: locale,
    );
    _expectSharedLine(
      tester,
      ru.beaconRoomParticipantLeftWithNote(
        'Ann',
        ru.withdrawTimingChanged,
        note,
      ),
      icon: Icons.person_remove_outlined,
      maxLines: 4,
      announcedOnce: true,
    );
  });

  testWidgets('a fact edit has an edit icon and a compact shared line', (
    tester,
  ) async {
    await _pumpTile(
      tester,
      _message(
        {
          'factCardId': 'fact',
          'pinnedBy': _host.id,
          'factText': 'Use the side gate',
        },
        marker: BeaconRoomSemanticMarker.factEdited,
      ),
    );
    _expectSharedLine(
      tester,
      _l10n.beaconRoomFactEditedOwnLine('Sam'),
      icon: Icons.edit_outlined,
      maxLines: 2,
    );
  });

  testWidgets(
    'a public fact pin opens its timeline source from the shared line',
    (tester) async {
      final jumps = <String>[];
      await _pumpTile(
        tester,
        _message(
          {'sourceMessageId': 'source-note'},
          marker: BeaconRoomSemanticMarker.pinFactPublic,
        ),
        onScrollToSource: jumps.add,
      );
      final label = _l10n.beaconRoomFactPinLine(
        'Sam',
        _l10n.beaconRoomSemanticPublicFact,
      );
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
      expect(jumps, ['source-note']);
      _expectSharedLine(
        tester,
        label,
        icon: Icons.public_outlined,
        maxLines: 2,
      );
    },
  );
  testWidgets('a promoted plan log opens the source message from its line', (
    tester,
  ) async {
    final jumps = <String>[];
    await _pumpTile(
      tester,
      _message({'sourceMessageId': 'plan-source'}).copyWith(
        linkedItemId: 'plan-item',
        linkedItemKind: CoordinationItemKind.plan.value,
        linkedEventKind: CoordinationItemEventKind.created.value,
        linkedItemTitle: 'Bring spare tools',
      ),
      onScrollToSource: jumps.add,
    );
    final label = _l10n.beaconRoomPlanAnnounceLineWithTitle(
      'Sam',
      'Bring spare tools',
    );
    expect(find.text(label), findsOneWidget);
    expect(jumps, isEmpty);
    await tester.tap(find.text(label));
    await tester.pumpAndSettle();
    expect(jumps, ['plan-source']);
    _expectSharedLine(
      tester,
      label,
      icon: Icons.edit_note_outlined,
      maxLines: 2,
    );
  });
}
