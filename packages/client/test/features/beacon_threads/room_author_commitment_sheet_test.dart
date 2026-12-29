import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon_participant.dart';
import 'package:tentura/domain/entity/beacon_room_consts.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/entity/room_message.dart';
import 'package:tentura/features/beacon_threads/ui/widget/room_message_tile.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/ui/bloc/presence_cubit.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/effect/ui_effect.dart';
import 'package:tentura/ui/effect/ui_effect_port.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';
import 'package:tentura/ui/widget/presence_avatar.dart';
import 'package:tentura_root/domain/enums.dart';

class _RecordingEffects implements UiEffectPort {
  final List<UiEffect> emitted = [];

  @override
  void emit(UiEffect effect) => emitted.add(effect);

  @override
  Stream<UiEffect> get effects => const Stream.empty();
}

class _MockProfileCubit extends Mock implements ProfileCubit {
  @override
  ProfileState get state => const ProfileState(
    profile: Profile(id: 'me', displayName: 'Me'),
  );

  @override
  Stream<ProfileState> get stream => Stream<ProfileState>.value(state);
}

class _MockPresenceCubit extends Mock implements PresenceCubit {
  @override
  Map<String, UserPresenceStatus> get state => const {};

  @override
  Stream<Map<String, UserPresenceStatus>> get stream =>
      Stream<Map<String, UserPresenceStatus>>.value(state);
}

const _logicalSize = Size(360, 600);
const _me = Profile(id: 'me', displayName: 'Me');
const _other = Profile(id: 'other', displayName: 'Alex River');

BeaconParticipant _participant({
  required String helpType,
  String? roleLabel = '',
  String offerNote = '',
  String? nextMoveText,
}) => BeaconParticipant(
  id: 'p-other',
  beaconId: 'b1',
  userId: 'other',
  role: BeaconParticipantRoleBits.helper,
  status: BeaconParticipantStatusBits.offeredHelp,
  roomAccess: RoomAccessBits.admitted,
  createdAt: DateTime.utc(2026),
  updatedAt: DateTime.utc(2026),
  userTitle: 'Alex River',
  handle: 'alex',
  roleLabel: roleLabel,
  offerNote: offerNote,
  nextMoveText: nextMoveText,
);

RoomMessage _otherMessage() => RoomMessage(
  id: 'm1',
  beaconId: 'b1',
  authorId: 'other',
  author: _other,
  body: 'I can pick this up tomorrow.',
  createdAt: DateTime.utc(2026, 5, 22, 12, 34),
);

void main() {
  late _RecordingEffects effects;
  late ScreenCubit screenCubit;

  setUp(() {
    effects = _RecordingEffects();
    screenCubit = ScreenCubit.local(effects);
  });

  tearDown(() async {
    await screenCubit.close();
  });

  Future<void> pumpTile(
    WidgetTester tester, {
    required List<BeaconParticipant> participants,
    RoomMessage? message,
    Profile myProfile = _me,
    Size size = _logicalSize,
    Locale locale = const Locale('en'),
    void Function(RoomMessage message)? onActionsPressed,
  }) async {
    await tester.pumpWidget(
      MultiBlocProvider(
        providers: [
          BlocProvider<ProfileCubit>.value(value: _MockProfileCubit()),
          BlocProvider<PresenceCubit>.value(value: _MockPresenceCubit()),
          BlocProvider<ScreenCubit>.value(value: screenCubit),
        ],
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          locale: locale,
          theme: TenturaTheme.light(),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: MediaQuery(
            data: MediaQueryData(size: size),
            child: TenturaResponsiveScope(
              child: Scaffold(
                body: SizedBox(
                  width: size.width,
                  child: RoomMessageTile(
                    message: message ?? _otherMessage(),
                    myProfile: myProfile,
                    participants: participants,
                    onToggleReaction: (_, _) async {},
                    onActionsPressed: onActionsPressed,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('Refs #1657a: role label stays inside avatar gutter', (
    tester,
  ) async {
    await pumpTile(
      tester,
      participants: [
        _participant(
          helpType: '["transport"]',
          roleLabel: 'Transportation coordinator',
        ),
      ],
    );
    // The painted text, not the fixed-width box around it.
    final text = tester.getRect(
      find.descendant(
        of: find.byKey(TestIds.key(TestIds.roomAuthorCommitmentGlyphs)),
        matching: find.byType(Text),
      ),
    );
    final avatar = tester.getRect(find.byType(TenturaAvatar).first);
    expect(text.left, greaterThanOrEqualTo(avatar.left));
    expect(text.right, lessThanOrEqualTo(avatar.right));
  });

  testWidgets(
    'group-end incoming tile without a role shows no label and no glyphs',
    (tester) async {
      await pumpTile(
        tester,
        participants: [
          _participant(
            helpType: '["transport","storage","tools","money"]',
            offerNote: 'I can store the parts.',
          ),
        ],
      );

      expect(
        find.byWidgetPredicate(
          (w) => w.runtimeType.toString() == 'TenturaCapabilityGlyph',
        ),
        findsNothing,
      );
      expect(find.text('Transport'), findsNothing);
      expect(find.text('Storage'), findsNothing);
      expect(find.text('No role yet'), findsNothing);
      expect(
        find.byKey(TestIds.key(TestIds.roomAuthorCommitmentGlyphs)),
        findsNothing,
      );
    },
  );

  testWidgets('role label tap shows commitment details without categories', (
    tester,
  ) async {
    await pumpTile(
      tester,
      participants: [
        _participant(
          helpType: '["transport","storage","tools","money"]',
          roleLabel: 'Pickup lead',
          offerNote: 'I can store the parts.',
          nextMoveText: 'Confirm pickup window',
        ),
      ],
    );

    await tester.tap(
      find.byKey(TestIds.key(TestIds.roomAuthorCommitmentGlyphs)),
    );
    await tester.pumpAndSettle();

    expect(find.text('Alex River'), findsWidgets);
    expect(find.text('Role'), findsOneWidget);
    expect(find.text('Pickup lead'), findsWidgets);
    expect(find.text('Transport'), findsNothing);
    expect(find.text('Storage'), findsNothing);
    expect(find.text('Tools'), findsNothing);
    expect(find.text('Money'), findsNothing);
    expect(
      find.byWidgetPredicate(
        (w) => w.runtimeType.toString() == 'TenturaCapabilityGlyph',
      ),
      findsNothing,
    );
    expect(find.text('I can store the parts.'), findsOneWidget);
    expect(find.text('Confirm pickup window'), findsOneWidget);
    expect(effects.emitted, isEmpty);
  });

  testWidgets('avatar tap opens profile and does not open sheet', (
    tester,
  ) async {
    await pumpTile(
      tester,
      participants: [
        _participant(helpType: '["transport","storage"]', roleLabel: 'nav'),
      ],
    );

    await tester.tap(find.byType(PresenceAvatar));
    await tester.pumpAndSettle();

    expect(find.text('Transport'), findsNothing);
    expect(
      effects.emitted.whereType<NavigatePush>().map((e) => e.path),
      contains('/profile/view/other'),
    );
  });

  testWidgets('role label hidden for mine messages', (tester) async {
    await pumpTile(
      tester,
      myProfile: _other,
      message: RoomMessage(
        id: 'm1',
        beaconId: 'b1',
        authorId: 'other',
        author: _other,
        body: 'mine',
        createdAt: DateTime.utc(2026),
      ),
      participants: [
        _participant(helpType: '["transport"]', roleLabel: 'driver'),
      ],
    );

    expect(find.text('driver'), findsNothing);
    expect(
      find.byWidgetPredicate(
        (w) => w.runtimeType.toString() == 'TenturaCapabilityGlyph',
      ),
      findsNothing,
    );
  });

  testWidgets('no role slot when participant has no active offer', (
    tester,
  ) async {
    await pumpTile(
      tester,
      participants: [
        _participant(helpType: '["transport"]', roleLabel: null),
      ],
    );

    expect(find.text('No role yet'), findsNothing);
    expect(
      find.byWidgetPredicate(
        (w) => w.runtimeType.toString() == 'TenturaCapabilityGlyph',
      ),
      findsNothing,
    );
  });

  // One dp inside the middle of each side of a 48x48 box centred on the
  // painted avatar.
  const inset = kMinInteractiveDimension / 2 - 1;
  for (final (side, fromCentre) in const [
    ('left', Offset(-inset, 0)),
    ('right', Offset(inset, 0)),
    ('top', Offset(0, -inset)),
    ('bottom', Offset(0, inset)),
  ]) {
    testWidgets(
      'RU phone: a tap at the $side edge of the 48 dp box around the author '
      'avatar opens only the profile',
      (tester) async {
        const phone = Size(375, 667);
        await tester.binding.setSurfaceSize(phone);
        addTearDown(() => tester.binding.setSurfaceSize(null));
        final actions = <RoomMessage>[];
        await pumpTile(
          tester,
          size: phone,
          locale: const Locale('ru'),
          onActionsPressed: actions.add,
          participants: [
            _participant(
              helpType: '["transport"]',
              roleLabel: 'Водитель',
              offerNote: 'I can store the parts.',
            ),
          ],
        );
        expect(find.text('Водитель'), findsOneWidget);
        final face = find.descendant(
          of: find.byType(PresenceAvatar),
          matching: find.byType(ClipOval),
        );
        expect(tester.getSize(face), const Size.square(40));

        await tester.tapAt(tester.getCenter(face) + fromCentre);
        // Past the bubble's double-tap window.
        await tester.pump(const Duration(milliseconds: 400));
        await tester.pumpAndSettle();

        expect(effects.emitted.whereType<NavigatePush>().map((e) => e.path), [
          '/profile/view/other',
        ]);
        expect(actions, isEmpty, reason: 'no message actions');
        expect(find.byType(TenturaSheetHeader), findsNothing);
        expect(find.text('I can store the parts.'), findsNothing);
      },
    );
  }
}
