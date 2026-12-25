import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';
import 'package:mockito/mockito.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/image_entity.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/port/platform_repository_port.dart';
import 'package:tentura/env.dart';
import 'package:tentura/features/auth/domain/use_case/account_case.dart';
import 'package:tentura/features/profile/data/repository/profile_repository.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/widget/self_aware_profile_avatar.dart';

import '../../features/auth/auth_test_helpers.dart';
import '../../support/avatar_ring_matchers.dart';
import '../../support/phone_surface.dart';
import '../../support/remote_wire_harness.dart';
import '../../support/test_realtime_sync.dart';
import '../../support/users_fetch_by_ids_wire.dart';
import '../../ui/effect/fake_ui_effect_port.dart';

const _initials = Profile(id: 'Uavatar000001', displayName: 'Мария Миронова');
const _photo = Profile(
  id: 'Uavatar000002',
  displayName: 'Анна Волкова',
  image: ImageEntity(id: 'avatar-photo'),
);
const _photoKey = ValueKey('avatar image');

Widget _photoImage(double size, Widget fallback) =>
    const ColoredBox(key: _photoKey, color: Colors.blue);

Future<void> _pumpAvatar(
  WidgetTester tester,
  Widget child, {
  Brightness brightness = Brightness.light,
}) => tester.pumpWidget(
  MaterialApp(
    theme: switch (brightness) {
      Brightness.light => TenturaTheme.light(),
      Brightness.dark => TenturaTheme.dark(),
    },
    locale: const Locale('ru'),
    localizationsDelegates: L10n.localizationsDelegates,
    supportedLocales: L10n.supportedLocales,
    home: TenturaResponsiveScope(child: Center(child: child)),
  ),
);

void _usePhoneViewport(WidgetTester tester) {
  tester.view
    ..devicePixelRatio = 1
    ..physicalSize = kPhoneSurface;
  addTearDown(tester.view.reset);
}

void main() {
  testWidgets('photo and initials fill a circular clip through the hero size', (
    tester,
  ) async {
    _usePhoneViewport(tester);
    final heroSizes = <Size>[];
    for (final (profile, imageBuilder, content) in [
      (_photo, _photoImage, find.byKey(_photoKey)),
      (_initials, null, find.text('ММ')),
    ]) {
      for (final diameter in [24.0, 32.0, 40.0, 104.0]) {
        await _pumpAvatar(
          tester,
          TenturaAvatar(
            profile: profile,
            size: diameter,
            imageBuilder: imageBuilder,
          ),
        );
        _expectCircularClip(tester, content, Size.square(diameter));
      }

      await _pumpAvatar(
        tester,
        TenturaAvatar.big(profile: profile, imageBuilder: imageBuilder),
      );
      final heroSize = tester.getSize(find.byType(TenturaAvatar));
      _expectCircularClip(tester, content, heroSize);
      heroSizes.add(heroSize);
    }
    expect(heroSizes, [const Size.square(104), const Size.square(104)]);
  });

  for (final scale in [1.3, 2.0]) {
    testWidgets('long and Cyrillic initials fit token circles at $scale×', (
      tester,
    ) async {
      await usePhoneSurface(tester);
      for (final (profile, initials) in const [
        (_initials, 'ММ'),
        (
          Profile(id: 'long', displayName: 'W\u0301\u0323ide W\u0301\u0323ord'),
          'W\u0301\u0323W\u0301\u0323',
        ),
      ]) {
        for (final bucket in [TenturaAvatarSize.small, TenturaAvatarSize.big]) {
          await _pumpAvatar(
            tester,
            Builder(
              builder: (context) => MediaQuery(
                data: MediaQuery.of(context).copyWith(
                  textScaler: TextScaler.linear(scale),
                ),
                child: TenturaAvatar(profile: profile, sizeBucket: bucket),
              ),
            ),
          );
          final avatar = find.byType(TenturaAvatar);
          expect(
            tester.getSize(avatar),
            Size.square(
              TenturaAvatar.resolveSize(tester.element(avatar), bucket),
            ),
          );
          _expectInitialsInsideCircle(tester, avatar, find.text(initials));
          expect(tester.takeException(), isNull);
        }
      }
    });
  }

  testWidgets(
    'profile avatars use the responsive hero, medium and small sizes',
    (
      tester,
    ) async {
      _usePhoneViewport(tester);
      final cubit = (await tester.runAsync(() => _loadProfile(tester)))!;
      final sizes = <String, List<Size>>{};
      for (final (label, surface, window, heroOverride) in [
        ('compact', kPhoneSurface, WindowClass.compact, null),
        ('regular', const Size(720, 667), WindowClass.regular, null),
        ('expanded', const Size(1024, 667), WindowClass.expanded, null),
        ('custom compact', kPhoneSurface, WindowClass.compact, 112.0),
      ]) {
        tester.view.physicalSize = surface;
        await _pumpAvatar(
          tester,
          BlocProvider.value(
            value: cubit,
            child: BlocBuilder<ProfileCubit, ProfileState>(
              builder: (context, state) {
                final avatars = Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TenturaAvatar.big(profile: state.profile),
                    TenturaAvatar.medium(profile: state.profile),
                    TenturaAvatar.small(profile: state.profile),
                  ],
                );
                if (heroOverride == null) return avatars;
                final theme = Theme.of(context);
                return Theme(
                  data: theme.copyWith(
                    extensions: [
                      for (final extension in theme.extensions.values)
                        if (extension is TenturaTokens)
                          extension.copyWith(avatarBigSize: heroOverride)
                        else
                          extension,
                    ],
                  ),
                  child: avatars,
                );
              },
            ),
          ),
        );
        expect(find.text('ММ'), findsNWidgets(3));
        final avatars = find.byType(TenturaAvatar);
        expect(tester.element(avatars.first).windowClass, window);
        sizes[label] = [
          for (var index = 0; index < 3; index++)
            tester.getSize(avatars.at(index)),
        ];
      }

      expect(sizes, {
        for (final (label, hero) in [
          ('compact', 104.0),
          ('regular', 120.0),
          ('expanded', 120.0),
          ('custom compact', 112.0),
        ])
          label: [
            Size.square(hero),
            const Size.square(40),
            const Size.square(24),
          ],
      });
    },
  );

  testWidgets(
    'RU phone: tappable medium avatar keeps a 40 dp face in a 48 dp hit',
    (tester) async {
      await usePhoneSurface(tester);
      var taps = 0;
      const profile = Profile(id: 'Utap', displayName: 'Иван Иванов');
      await _pumpAvatar(
        tester,
        TenturaAvatar.medium(profile: profile, onTap: () => taps++),
      );
      final avatar = find.byType(TenturaAvatar);
      expect(
        tester.getSize(avatar),
        const Size.square(kMinInteractiveDimension),
      );
      final paintedFace = find.descendant(
        of: avatar,
        matching: find.byType(ClipOval),
      );
      expect(tester.getSize(paintedFace), const Size.square(40));
      await tester.tapAt(
        tester.getRect(avatar).topCenter + const Offset(0, 1),
      );
      await tester.pump();
      expect(taps, 1);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('signed-in profile avatar has one 2 px circular primary ring', (
    tester,
  ) async {
    _usePhoneViewport(tester);
    final cubit = (await tester.runAsync(() => _loadProfile(tester)))!;
    await _pumpAvatar(
      tester,
      BlocProvider.value(
        value: cubit,
        child: SelfAwareAvatar.medium(profile: cubit.state.profile),
      ),
    );

    final avatar = find.byType(TenturaAvatar);
    expect(
      find.descendant(of: avatar, matching: find.text('ММ')),
      findsOneWidget,
    );
    expect(
      avatar,
      paintsCircularAvatarRing(
        tester.getSize(avatar),
        color: Theme.of(tester.element(avatar)).colorScheme.primary,
        stroke: 2,
        inset: 0,
      ),
    );
    expect(avatarRingsIn(avatar), findsOneWidget);
  });

  for (final brightness in Brightness.values) {
    testWidgets(
      '${brightness.name} initials use profile swatches and scale their type',
      (tester) async {
        _usePhoneViewport(tester);
        final rowStyles = <(double?, double?, FontWeight?)>[];
        for (final avatar in const [
          TenturaAvatar(profile: _initials, size: 32),
          TenturaAvatar.medium(profile: _initials),
          TenturaAvatar.big(profile: _initials),
        ]) {
          await _pumpAvatar(tester, avatar, brightness: brightness);
          final avatarFinder = find.byType(TenturaAvatar);
          final text = find.text('ММ');
          final fill = find.descendant(
            of: avatarFinder,
            matching: find.byType(ColoredBox),
          );
          final swatch = tester
              .element(avatarFinder)
              .palette
              .avatarHueFor(_initials.id);
          final style = tester.widget<Text>(text).style!;
          expect(tester.widget<ColoredBox>(fill).color, swatch.container);
          expect(style.color, swatch.onContainer);

          if (avatar.sizeBucket == TenturaAvatarSize.big) {
            expect(style.fontSize, greaterThan(14));
            expect(style.fontWeight, FontWeight.w600);
            _expectInitialsInsideCircle(tester, avatarFinder, text);
            expect(tester.takeException(), isNull);
          } else {
            rowStyles.add((style.fontSize, style.height, style.fontWeight));
          }
        }
        expect(rowStyles, List.filled(2, (14.0, 20 / 14, FontWeight.w600)));
      },
    );

    testWidgets(
      '${brightness.name} avatars draw a 1 px photo stroke only on opt-in photos',
      (tester) async {
        _usePhoneViewport(tester);
        final expectedColor = switch (brightness) {
          Brightness.light => const Color(0x0F000000),
          Brightness.dark => const Color(0x14FFFFFF),
        };
        final strokes = <String, List<(BoxShape, double)>>{};
        for (final (label, profile, optIn) in [
          ('default photo', _photo, false),
          ('opt-in initials', _initials, true),
          ('opt-in photo', _photo, true),
        ]) {
          await _pumpAvatar(
            tester,
            _avatarWithOptionalHairline(profile, optIn: optIn),
            brightness: brightness,
          );
          final avatar = find.byType(TenturaAvatar);
          expect(tester.element(avatar).tt.photoHairline, expectedColor);
          expect(
            profile.hasAvatar ? find.byKey(_photoKey) : find.text('ММ'),
            findsOneWidget,
          );
          strokes[label] = [
            for (final widget in tester.widgetList<DecoratedBox>(
              find.descendant(of: avatar, matching: find.byType(DecoratedBox)),
            ))
              if (widget.decoration
                  case BoxDecoration(
                    :final shape,
                    border: Border(top: final side),
                  )
                  when side.color == expectedColor &&
                      side.style == BorderStyle.solid)
                (shape, side.width),
          ];
        }
        expect(strokes, <String, List<(BoxShape, double)>>{
          'default photo': [],
          'opt-in initials': [],
          'opt-in photo': [(BoxShape.circle, 1.0)],
        });
      },
    );
  }
}

void _expectInitialsInsideCircle(
  WidgetTester tester,
  Finder avatar,
  Finder text,
) {
  final paragraph = tester.renderObject<RenderParagraph>(
    find.descendant(of: text, matching: find.byType(RichText)),
  );
  expect(paragraph.didExceedMaxLines, isFalse);
  final initials = tester.widget<Text>(text).data!;
  final glyphRuns = paragraph.getBoxesForSelection(
    TextSelection(baseOffset: 0, extentOffset: initials.length),
  );
  expect(glyphRuns, isNotEmpty);

  final disc = tester.getRect(avatar);
  final radius = disc.shortestSide / 2;
  for (final run in glyphRuns) {
    final box = run.toRect();
    for (final corner in [
      box.topLeft,
      box.topRight,
      box.bottomLeft,
      box.bottomRight,
    ]) {
      expect(
        (paragraph.localToGlobal(corner) - disc.center).distance,
        lessThanOrEqualTo(radius + 0.01),
        reason: 'The circular clip must leave room for the rendered initials.',
      );
    }
  }
}

void _expectCircularClip(WidgetTester tester, Finder content, Size size) {
  expect(content, findsOneWidget);
  expect(tester.getSize(find.byType(TenturaAvatar)), size);
  final clips = find.ancestor(
    of: content,
    matching: find.byWidgetPredicate(
      (widget) =>
          widget is ClipOval ||
          widget is ClipRRect ||
          widget is ClipRect ||
          widget is ClipPath ||
          widget is PhysicalModel ||
          widget is PhysicalShape,
    ),
  );
  expect(clips, findsOneWidget);
  final clip = tester.widget(clips);
  expect(
    switch (clip) {
      ClipOval(:final clipBehavior) => clipBehavior != Clip.none,
      ClipPath(
        clipper: ShapeBorderClipper(shape: CircleBorder()),
        :final clipBehavior,
      ) =>
        clipBehavior != Clip.none,
      PhysicalModel(shape: BoxShape.circle, :final clipBehavior) =>
        clipBehavior != Clip.none,
      PhysicalShape(
        clipper: ShapeBorderClipper(shape: CircleBorder()),
        :final clipBehavior,
      ) =>
        clipBehavior != Clip.none,
      _ => false,
    },
    isTrue,
    reason: 'Avatar content must be clipped to the disc.',
  );
  expect(tester.getRect(clips), tester.getRect(find.byType(TenturaAvatar)));
}

TenturaAvatar _avatarWithOptionalHairline(
  Profile profile, {
  required bool optIn,
}) {
  final imageBuilder = profile.hasAvatar ? _photoImage : null;
  if (optIn) {
    return TenturaAvatar(
      profile: profile,
      imageBuilder: imageBuilder,
      showPhotoHairline: true,
    );
  }
  return TenturaAvatar(profile: profile, imageBuilder: imageBuilder);
}

class _SignedInAuthLocal extends EmptyAuthLocal {
  @override
  Stream<String> currentAccountChanges() => Stream.value(_initials.id);
}

class _PlatformRepository extends Mock implements PlatformRepositoryPort {}

Future<ProfileCubit> _loadProfile(WidgetTester tester) async {
  final sent = <WireSent>[];
  late ProfileCubit cubit;
  await withRemoteWire(
    {
      'UserFetchById': {
        '__typename': 'query_root',
        'user_by_pk': {
          ...wireUserRow(_initials.id),
          'display_name': _initials.displayName,
        },
      },
    },
    sent,
    (remote) async {
      final profiles = ProfileRepository(remote);
      final authLocal = _SignedInAuthLocal();
      final authRemote = EmptyAuthRemote();
      final realtime = buildTestRealtimeSync();
      cubit = ProfileCubit(
        accountCase: AccountCase(
          authLocal,
          authRemote,
          _PlatformRepository(),
          profiles,
          env: const Env(),
          logger: Logger('avatar profile'),
        ),
        authCase: buildTestAuthCase(authLocal, authRemote),
        profileRepository: profiles,
        realtimeSyncCase: realtime.case_,
        effects: FakeUiEffectPort(),
      );
      addTearDown(
        () => tester.runAsync(() async {
          await cubit.dispose();
          await profiles.dispose();
          await realtime.port.dispose();
        }),
      );
      await cubit.stream
          .firstWhere(
            (state) => state.profile.displayName == _initials.displayName,
          )
          .timeout(const Duration(seconds: 5));
    },
  );
  expect(sent.single.operationName, 'UserFetchById');
  return cubit;
}
