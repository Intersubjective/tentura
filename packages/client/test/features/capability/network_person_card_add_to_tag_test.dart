import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:logging/logging.dart';

import 'package:tentura/consts.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/auth/ui/bloc/auth_cubit.dart';
import 'package:tentura/features/capability/ui/widget/network_person_card.dart';
import 'package:tentura/features/constellation/domain/entity/constellation_field.dart';
import 'package:tentura/features/constellation/domain/port/constellation_field_hide_port.dart';
import 'package:tentura/features/constellation/domain/use_case/constellation_field_hide_case.dart';
import 'package:tentura/features/people_tags/domain/use_case/people_tags_case.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/ui/bloc/presence_cubit.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/effect/ui_effect.dart';
import 'package:tentura/ui/effect/ui_effect_bus.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura_root/domain/enums.dart';

import '../../support/add_to_tag_sheet_probe.dart';
import '../../support/fake_people_tags_repository.dart';
import '../../support/optional_gate_call.dart';
import '../../support/phone_surface.dart';
import '../../support/popup_menu_geometry.dart';
import '../constellation/fixtures/constellation_case_builders.dart';
import '../constellation/fixtures/constellation_reference_fixture.dart';

const _viewer = Profile(id: 'ego', displayName: 'Ego');

ConstellationField _peopleRowField() => ConstellationField(
  loadedAt: DateTime.utc(2026, 11, 1),
  context: '',
  peers: const [
    ConstellationPerson(id: 'ego', displayName: 'Ego'),
    ConstellationPerson(id: 'U-peer', displayName: 'Peer'),
  ],
  edges: const [
    ConstellationTrustEdgeEntity(src: 'ego', dst: 'U-peer', tier: 1),
  ],
  directContactIds: const ['U-peer'],
);

class _FakeAuthCubit extends Fake implements AuthCubit {
  _FakeAuthCubit(String id)
    : _state = AuthState(updatedAt: DateTime.utc(2026, 1, 1), currentAccountId: id);

  final AuthState _state;

  @override
  AuthState get state => _state;

  @override
  Stream<AuthState> get stream => Stream.value(_state);
}
const _peer = Profile(
  id: 'U-peer',
  displayName: 'Peer Person',
  myVote: 1,
  subjectExplicitlyTrustsViewer: true,
);

class _FakeProfileCubit implements ProfileCubit {
  _FakeProfileCubit(Profile profile) : _state = ProfileState(profile: profile);

  final ProfileState _state;

  @override
  ProfileState get state => _state;

  @override
  Stream<ProfileState> get stream => Stream.value(_state);

  @override
  Future<void> close() async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakePresenceCubit implements PresenceCubit {
  @override
  Map<String, UserPresenceStatus> get state => const {};

  @override
  Stream<Map<String, UserPresenceStatus>> get stream => Stream.value(state);

  @override
  Future<void> close() async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late PeopleTagsTestRig rig;

  setUp(() async {
    rig = await PeopleTagsTestRig.create(addToTagProbeRepository(_peer.id));
    GetIt.I.registerSingleton<PeopleTagsCase>(rig.peopleTags);
  });

  tearDown(() async {
    await GetIt.I.reset();
    await rig.dispose();
  });

  /// [peopleTagsEnabled] null leaves the card's own default (the gate).
  Future<void> pumpCard(
    WidgetTester tester, {
    Profile profile = _peer,
    bool? peopleTagsEnabled,
    Size surface = const Size(400, 800),
    Locale locale = const Locale('en'),
    UiEffectBus? effects,
  }) async {
    final screenCubit = ScreenCubit.local(effects);
    addTearDown(screenCubit.close);
    await tester.pumpWidget(
      MaterialApp(
        locale: locale,
        theme: TenturaTheme.light(),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: MediaQuery(
          data: MediaQueryData(size: surface),
          child: TenturaResponsiveScope(
            child: MultiBlocProvider(
              providers: [
                BlocProvider<ProfileCubit>.value(
                  value: _FakeProfileCubit(_viewer),
                ),
                BlocProvider<PresenceCubit>.value(value: _FakePresenceCubit()),
                BlocProvider<ScreenCubit>.value(value: screenCubit),
              ],
              child: Scaffold(
                body:
                    callWithPeopleTagsGate(
                          NetworkPersonCard.new,
                          gate: peopleTagsEnabled,
                          named: {#profile: profile},
                        )!
                        as Widget,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  final overflowButton = find.byIcon(Icons.more_vert);

  group('Friends card: add to tag', () {
    testWidgets('the overflow button opens a menu with "Add to tag…"', (
      tester,
    ) async {
      await pumpCard(tester, peopleTagsEnabled: true);
      expect(find.text('Add to tag…'), findsNothing);

      await tester.tap(overflowButton);
      await tester.pumpAndSettle();

      expect(find.text('Add to tag…'), findsOneWidget);
    });

    testWidgets('a touch long press opens the same menu', (tester) async {
      await pumpCard(tester, peopleTagsEnabled: true);

      await tester.longPress(find.text('Peer Person'));
      await tester.pumpAndSettle();

      expect(find.text('Add to tag…'), findsOneWidget);
    });

    testWidgets('a mouse secondary tap opens the same menu', (tester) async {
      await pumpCard(tester, peopleTagsEnabled: true);

      final gesture = await tester.startGesture(
        tester.getCenter(find.text('Peer Person')),
        kind: PointerDeviceKind.mouse,
        buttons: kSecondaryMouseButton,
      );
      await gesture.up();
      await tester.pumpAndSettle();

      expect(find.text('Add to tag…'), findsOneWidget);
    });

    testWidgets('a plain tap on the card opens no menu', (tester) async {
      await pumpCard(tester, peopleTagsEnabled: true);

      await tester.tap(find.text('Peer Person'));
      await tester.pumpAndSettle();

      expect(find.text('Add to tag…'), findsNothing);
    });

    for (final way in _OpenWay.values) {
      testWidgets(
        '"Add to tag…" opened by ${way.name} opens the sheet for the card '
        'person',
        (tester) async {
          await pumpCard(tester, peopleTagsEnabled: true);

          await way.open(tester, overflowButton, find.text('Peer Person'));
          await tester.tap(find.text('Add to tag…'));

          await expectAddToTagSheetIsForPerson(
            tester,
            rig.repository,
            _peer.id,
          );
        },
      );
    }

    for (final (label, longPress) in [
      ('right-click', false),
      ('long-press', true),
    ]) {
      testWidgets('a People card $label opens tagging at the pointer', (
        tester,
      ) async {
        const surface = Size(1440, 900);
        await tester.binding.setSurfaceSize(surface);
        addTearDown(() => tester.binding.setSurfaceSize(null));
        await pumpCard(tester, peopleTagsEnabled: true, surface: surface);

        final bounds = tester.getRect(find.byType(NetworkPersonCard));
        final pointer = Offset(surface.width / 2 + 60, bounds.center.dy);
        expect(bounds.contains(pointer), isTrue);
        if (longPress) {
          await tester.longPressAt(pointer);
        } else {
          await tester.tapAt(
            pointer,
            kind: PointerDeviceKind.mouse,
            buttons: kSecondaryMouseButton,
          );
        }
        await tester.pumpAndSettle();
        final item = find.text('Add to tag…');
        final menu = popupMenuRect(tester, item);
        await tester.tap(item);
        await expectAddToTagSheetIsForPerson(tester, rig.repository, _peer.id);
        expectPopupAtPointer(menu, pointer);
      });
    }

    testWidgets('a self row has no overflow button and no long-press menu', (
      tester,
    ) async {
      await pumpCard(
        tester,
        profile: _viewer,
        peopleTagsEnabled: true,
      );

      expect(overflowButton, findsNothing);
      await tester.longPress(find.text('You'));
      await tester.pumpAndSettle();
      expect(find.text('Add to tag…'), findsNothing);
    });

    testWidgets('is absent when the feature is switched off', (tester) async {
      await pumpCard(tester, peopleTagsEnabled: false);

      expect(overflowButton, findsNothing);
      await tester.longPress(find.text('Peer Person'));
      await tester.pumpAndSettle();
      expect(find.text('Add to tag…'), findsNothing);
    });

    testWidgets('is absent when phase 1 is explicitly disabled', (
      tester,
    ) async {
      await pumpCard(tester, peopleTagsEnabled: false);

      expect(overflowButton, findsNothing);
      await tester.longPress(find.text('Peer Person'));
      await tester.pumpAndSettle();
      expect(find.text('Add to tag…'), findsNothing);
    });

    group('RU 375×667 row menu', () {
      final l10n = lookupL10n(const Locale('ru'));
      late _MenuHidePort port;
      late UiEffectBus effects;

      Future<void> pumpRow(WidgetTester tester) async {
        await usePhoneSurface(tester);
        port = _MenuHidePort();
        effects = UiEffectBus();
        GetIt.I
          ..registerSingleton<Logger>(Logger('people-row-menu'))
          ..registerSingleton<AuthCubit>(_FakeAuthCubit('ego'))
          ..registerSingleton<ConstellationFieldHideCase>(
            buildTestFieldHideCase(
              port,
              constellationCaseForField(_peopleRowField()),
            ),
          );
        await pumpCard(
          tester,
          peopleTagsEnabled: true,
          surface: kPhoneSurface,
          locale: const Locale('ru'),
          effects: effects,
        );
      }

      Future<void> choose(WidgetTester tester, String label) async {
        await tester.tap(overflowButton);
        await tester.pumpAndSettle();
        await tester.tap(find.text(label));
        await tester.pumpAndSettle();
      }

      for (final way in [_OpenWay.overflowTap, _OpenWay.touchLongPress]) {
        testWidgets('${way.name} lists all three entries in a sheet', (
          tester,
        ) async {
          await pumpRow(tester);
          await way.open(tester, overflowButton, find.text('Peer Person'));
          expect(find.byType(TenturaSheetBody), findsOneWidget);
          expect(openOverflowMenuLabels(tester), [
            l10n.peopleTagsAddToTag,
            l10n.profileSendRequestTo,
            l10n.constellationHideFromField,
          ]);
          expect(tester.takeException(), isNull);
        });
      }

      testWidgets('the Request entry opens the person-forward picker', (
        tester,
      ) async {
        await pumpRow(tester);
        final pushed = <String>[];
        final sub = effects.effects.listen((effect) {
          if (effect is NavigatePush) pushed.add(effect.path);
        });
        addTearDown(sub.cancel);
        await choose(tester, l10n.profileSendRequestTo);
        expect(pushed, ['$kPathForwardPerson/${_peer.id}']);
      });

      testWidgets('Hide hides the person and Undo shows them again', (
        tester,
      ) async {
        await pumpRow(tester);
        await choose(tester, l10n.constellationHideFromField);
        expect(port.calls, ['hide 2 U-peer']);
        expect(find.text(l10n.constellationHiddenFromFieldSnack), findsOne);

        await tester.tap(find.text(l10n.peopleTagsUndo));
        await tester.pumpAndSettle();
        expect(port.calls, ['hide 2 U-peer', 'unhide 2 U-peer']);
      });

      testWidgets('a refused hide shows an error and offers no Undo', (
        tester,
      ) async {
        await pumpRow(tester);
        port.refuse = true;
        await choose(tester, l10n.constellationHideFromField);
        expect(find.text(l10n.errorGenericAction), findsOne);
        expect(find.text(l10n.constellationHiddenFromFieldSnack), findsNothing);
        expect(find.text(l10n.peopleTagsUndo), findsNothing);
        expect(find.text('Peer Person'), findsOneWidget);
      });
    });
  });
}

final class _MenuHidePort extends Fake implements ConstellationFieldHidePort {
  final calls = <String>[];
  bool refuse = false;

  @override
  Future<void> hide({required int targetKind, required String targetId}) async {
    if (refuse) throw StateError('refused');
    calls.add('hide $targetKind $targetId');
  }

  @override
  Future<void> unhide({
    required int targetKind,
    required String targetId,
  }) async => calls.add('unhide $targetKind $targetId');
}

/// The three ways a person opens a Friends card's menu.
enum _OpenWay {
  overflowTap,
  touchLongPress,
  mouseSecondaryTap;

  Future<void> open(WidgetTester tester, Finder overflow, Finder card) async {
    switch (this) {
      case overflowTap:
        await tester.tap(overflow);
      case touchLongPress:
        await tester.longPress(card);
      case mouseSecondaryTap:
        final gesture = await tester.startGesture(
          tester.getCenter(card),
          kind: PointerDeviceKind.mouse,
          buttons: kSecondaryMouseButton,
        );
        await gesture.up();
    }
    await tester.pumpAndSettle();
  }
}
