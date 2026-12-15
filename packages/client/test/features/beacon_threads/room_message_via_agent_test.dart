import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon_room_consts.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/entity/room_message.dart';
import 'package:tentura/features/beacon_threads/ui/widget/beacon_hierarchy_notice.dart';
import 'package:tentura/features/beacon_threads/ui/widget/room_message_text_body.dart';
import 'package:tentura/features/beacon_threads/ui/widget/room_message_tile.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/ui/bloc/presence_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/l10n/l10n_en.dart';

import '../../support/phone_surface.dart';
import 'room_cubit_fakes.dart';
import 'support/room_body_harness.dart';
import 'support/room_message_provenance_wire.dart';

const _viewer = Profile(id: 'Uviewer000001', displayName: 'Viewer');
const _catalogKey = 'beaconRoomMessageViaAssistant';
const _probeLabel = 'Localization probe: assistant provenance';

class _ProvenanceCopyProbe extends L10nEn {
  // This overrides the generated getter when the catalog entry is added.
  String get beaconRoomMessageViaAssistant => _probeLabel;
}

class _ProvenanceCopyDelegate extends LocalizationsDelegate<L10n> {
  const _ProvenanceCopyDelegate();

  @override
  bool isSupported(Locale locale) => locale.languageCode == 'en';

  @override
  Future<L10n> load(Locale locale) => SynchronousFuture(_ProvenanceCopyProbe());

  @override
  bool shouldReload(_ProvenanceCopyDelegate old) => false;
}

Future<List<RoomMessage>> _loadMessages(
  WidgetTester tester,
  List<Map<String, dynamic>> rows,
) async {
  final repository = provenanceRepository(
    RoomMessageProvenanceLink({
      'RoomMessageList': {'RoomMessageList': rows},
    }),
  );
  return (await tester.runAsync(
    () => repository.fetchMessages(
      beaconId: kRoomCubitFakeBeaconId,
    ),
  ))!;
}

Future<void> _pumpTiles(
  WidgetTester tester,
  List<RoomMessage> messages, {
  Locale locale = const Locale('en'),
  LocalizationsDelegate<L10n>? l10nOverride,
}) async {
  await tester.pumpWidget(
    MultiBlocProvider(
      providers: [
        BlocProvider<ProfileCubit>.value(
          value: RoomBodyHarnessProfileCubit(_viewer),
        ),
        BlocProvider<PresenceCubit>.value(
          value: RoomBodyHarnessPresenceCubit(),
        ),
      ],
      child: MaterialApp(
        locale: locale,
        theme: TenturaTheme.light(),
        localizationsDelegates: [?l10nOverride, ...L10n.localizationsDelegates],
        supportedLocales: L10n.supportedLocales,
        home: TenturaResponsiveScope(
          child: Scaffold(
            body: SingleChildScrollView(
              reverse: true,
              child: Column(
                children: [
                  for (final message in messages)
                    RoomMessageTile(
                      key: ValueKey(message.id),
                      message: message,
                      myProfile: _viewer,
                      onToggleReaction: (_, _) async {},
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'only the assistant-posted tile has the English label next to its send time',
    (
      tester,
    ) async {
      final messages = await _loadMessages(tester, [
        assistantMessageRow(sentAt: DateTime(2026, 10, 5, 9, 28).toUtc()),
        manualMessageRow(),
      ]);
      await _pumpTiles(tester, messages);

      final assistant = find.byKey(const ValueKey(assistantMessageId));
      final manual = find.byKey(const ValueKey(manualMessageId));
      final label = messageMetaText(assistantLabelEn);
      expect(assistant, findsOneWidget);
      expect(manual, findsOneWidget);
      expect(find.descendant(of: manual, matching: label), findsNothing);

      final textBody = find.descendant(
        of: assistant,
        matching: find.byType(RoomMessageTextBody),
      );
      final sendTime = find.descendant(
        of: textBody,
        matching: messageMetaText('09:28'),
      );
      expect(sendTime, findsOneWidget);

      // room_message_trailing_meta_layout.dart provides layout helpers, not a
      // widget type. The rendered metadata slot is the bottom-end overlay or
      // the end-aligned row below the paragraph. Anchor it to the send time so
      // a label elsewhere in RoomMessageTextBody cannot satisfy the check.
      final metaSlot = find.ancestor(
        of: sendTime,
        matching: find.descendant(
          of: textBody,
          matching: find.byWidgetPredicate(
            (widget) => switch (widget) {
              PositionedDirectional(end: 0, bottom: 0) => true,
              Align(alignment: AlignmentDirectional.centerEnd) => true,
              _ => false,
            },
            description: 'the trailing metadata slot',
          ),
        ),
      );
      expect(metaSlot, findsOneWidget);
      expect(find.descendant(of: metaSlot, matching: label), findsOneWidget);
      expect(label, findsOneWidget);
    },
  );

  testWidgets('only the assistant-posted tile has the Russian label', (
    tester,
  ) async {
    await usePhoneSurface(tester);
    final messages = await _loadMessages(tester, [
      assistantMessageRow(body: 'Я принесу всё к встрече'),
      manualMessageRow(),
    ]);
    await _pumpTiles(tester, messages, locale: const Locale('ru'));

    final assistant = find.byKey(const ValueKey(assistantMessageId));
    final manual = find.byKey(const ValueKey(manualMessageId));
    final label = messageMetaText(assistantLabelRu);
    expect(assistant, findsOneWidget);
    expect(manual, findsOneWidget);
    expect(find.descendant(of: manual, matching: label), findsNothing);
    expect(messageMetaText(assistantLabelEn), findsNothing);
    expect(find.descendant(of: assistant, matching: label), findsOneWidget);
    expect(label, findsOneWidget);
  });

  testWidgets(
    'a long Russian message and its full assistant label fit at phone width',
    (
      tester,
    ) async {
      await usePhoneSurface(tester);
      const sentence = 'Я принесу всё необходимое для встречи. ';
      final longBody = (sentence * 100).trimRight();
      final messages = await _loadMessages(tester, [
        assistantMessageRow(body: longBody),
      ]);
      await _pumpTiles(tester, messages, locale: const Locale('ru'));

      expect(tester.takeException(), isNull);
      final label = messageMetaText(assistantLabelRu);
      expect(label, findsOneWidget);
      final labelBounds = tester.getRect(label);
      final viewport = Offset.zero & kPhoneSurface;
      expect(viewport.intersect(labelBounds), labelBounds);
    },
  );

  testWidgets(
    'my edited assistant message shows the send time, Edited, and its label once each',
    (
      tester,
    ) async {
      final messages = await _loadMessages(tester, [
        assistantMessageRow(
          authorId: _viewer.id,
          sentAt: DateTime(2026, 10, 5, 21, 28).toUtc(),
          editedAt: DateTime(2026, 10, 5, 21, 52).toUtc(),
        ),
      ]);
      await _pumpTiles(tester, messages);

      final edited = lookupL10n(const Locale('en')).beaconRoomMessageEdited;
      expect(messageMetaText('21:28'), findsOneWidget);
      expect(messageMetaText('21:52'), findsNothing);
      expect(messageMetaText(edited), findsOneWidget);
      expect(messageMetaText(assistantLabelEn), findsOneWidget);
    },
  );

  testWidgets(
    'an optimistic local send defaults to manual and has no assistant label',
    (
      tester,
    ) async {
      final local = RoomMessage(
        id: 'local:pending-send',
        beaconId: kRoomCubitFakeBeaconId,
        authorId: _viewer.id,
        author: _viewer,
        body: 'I can bring the supplies',
        createdAt: DateTime(2026, 10, 5, 21, 28),
      );
      await _pumpTiles(tester, [local]);

      expect(find.text(local.body, findRichText: true), findsOneWidget);
      expect(messageMetaText(assistantLabelEn), findsNothing);
      expect(messageViaAgent(local), isFalse);
    },
  );

  testWidgets('a hierarchy system notice has no assistant label by default', (
    tester,
  ) async {
    final year = DateTime.now().year;
    final notice = RoomMessage(
      id: 'notice-child-closed',
      beaconId: kRoomCubitFakeBeaconId,
      authorId: _viewer.id,
      author: _viewer,
      body: 'Child request closed',
      createdAt: DateTime.utc(year, 3, 15, 12),
      systemMessageKind: BeaconRoomSystemMessageKind.hierarchyLifecycle,
      systemPayloadJson: jsonEncode({
        'version': 1,
        'kind': 'hierarchyLifecycle',
        'eventId': 'event-child-closed',
        'targetBeaconId': 'child-request',
        'direction': 'child',
        'toStatus': 'closed',
        'occurredAt': '$year-03-15T12:00:00Z',
        'sourceDeleted': false,
      }),
    );
    await _pumpTiles(tester, [notice]);

    final systemLine = find.byType(BeaconHierarchyNotice);
    expect(systemLine, findsOneWidget);
    expect(
      find.descendant(
        of: systemLine,
        matching: find.text('A child request was closed on Mar 15'),
      ),
      findsOneWidget,
    );
    expect(messageMetaText(assistantLabelEn), findsNothing);
    expect(messageViaAgent(notice), isFalse);
  });

  for (final (language, copy) in [
    ('en', assistantLabelEn),
    ('ru', assistantLabelRu),
  ]) {
    test('the $language catalog supplies the exact assistant label', () {
      final catalog =
          jsonDecode(File('l10n/app_$language.arb').readAsStringSync())
              as Map<String, Object?>;
      expect(catalog[_catalogKey], copy);
      final l10n = lookupL10n(Locale(language));
      // Bind at runtime until the generated catalog exposes the new getter.
      // ignore: avoid_dynamic_calls
      expect((l10n as dynamic).beaconRoomMessageViaAssistant as Object?, copy);
    });
  }

  testWidgets(
    'the tile takes its assistant label from the active localization delegate',
    (
      tester,
    ) async {
      final messages = await _loadMessages(tester, [assistantMessageRow()]);
      await _pumpTiles(
        tester,
        messages,
        l10nOverride: const _ProvenanceCopyDelegate(),
      );

      expect(messageMetaText(assistantLabelEn), findsNothing);
      expect(messageMetaText(_probeLabel), findsOneWidget);
    },
  );
}
