import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon_room_consts.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/entity/room_message.dart';
import 'package:tentura/features/beacon_threads/ui/widget/room_message_tile.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../../../support/phone_surface.dart';
import '../../../../support/semantic_color_test_theme.dart';

const _viewer = Profile(id: 'viewer', displayName: 'Анна');

class _ViewerProfileCubit extends Mock implements ProfileCubit {
  @override
  ProfileState get state => const ProfileState(profile: _viewer);

  @override
  Stream<ProfileState> get stream => Stream<ProfileState>.value(state);
}

void main() {
  testWidgets('a reaction shows three 16 px faces in the shared avatar pile', (
    tester,
  ) async {
    await usePhoneSurface(tester);
    const reactors = [
      Profile(id: 'a', displayName: 'Аня'),
      Profile(id: 'b', displayName: 'Борис'),
      Profile(id: 'c', displayName: 'Вера'),
    ];
    await pumpSemanticColorSurface(
      tester,
      TenturaTheme.light(),
      BlocProvider<ProfileCubit>.value(
        value: _ViewerProfileCubit(),
        child: RoomMessageTile(
          message: RoomMessage(
            id: 'reacted-message',
            beaconId: 'request',
            authorId: _viewer.id,
            author: _viewer,
            body: 'Лестница на месте',
            createdAt: DateTime.utc(2026, 6, 30, 12),
            reactionCounts: const {'👍': 3},
            reactors: const {'👍': reactors},
          ),
          myProfile: _viewer,
        ),
      ),
    );
    final reaction = find.byKey(const ValueKey('reacted-message-re-👍'));
    final faces = find.descendant(
      of: reaction,
      matching: find.byType(TenturaAvatar),
    );
    expect(
      tester.widgetList<TenturaAvatar>(faces).map((face) => face.profile.id),
      reactors.map((profile) => profile.id),
    );
    for (final face in faces.evaluate()) {
      expect(tester.getSize(find.byWidget(face.widget)), const Size(16, 16));
    }
    expect(
      find.descendant(of: reaction, matching: find.byType(TenturaAvatarStack)),
      findsOneWidget,
    );
  });

  group('Existing semantic colors', () {
    testWidgets('a completed message keeps its green icon and label', (
      tester,
    ) async {
      await usePhoneSurface(tester);
      final l10n = lookupL10n(const Locale('ru'));
      final body = BlocProvider<ProfileCubit>.value(
        value: _ViewerProfileCubit(),
        child: RoomMessageTile(
          message: RoomMessage(
            id: 'completed-message',
            beaconId: 'request',
            authorId: _viewer.id,
            author: _viewer,
            body: 'Лестница на месте',
            createdAt: DateTime.utc(2026, 6, 30, 12),
            semanticMarker: BeaconRoomSemanticMarker.done,
            systemPayloadJson: '{"semanticActorId":"viewer"}',
          ),
          myProfile: _viewer,
        ),
      );

      for (final (theme, color) in [
        (TenturaTheme.light(), const Color(0xFF047857)),
        (TenturaTheme.dark(), const Color(0xFF7DDB9E)),
      ]) {
        for (final variant in [theme, withRemappedSemanticColors(theme)]) {
          await pumpSemanticColorSurface(tester, variant, body);
          final label = find.text(l10n.beaconRoomSemanticDone);
          final icon = find.byIcon(Icons.task_alt);
          expect(label, findsOneWidget);
          expect(icon, findsOneWidget);
          expect(tester.widget<Text>(label).style?.color, color);
          expect(tester.widget<Icon>(icon).color, color);
          expectNoSemanticColorSentinel(find.byType(RoomMessageTile));
          expect(tester.takeException(), isNull);
        }
      }
    });
  });
}
