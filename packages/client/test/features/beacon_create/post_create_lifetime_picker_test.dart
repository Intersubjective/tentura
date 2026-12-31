// The Post composer lets the author pick how long the Post stays open:
// «6 часов» … «3 дня» (default «3 дня»). The choice is sent to
// `postPublish` as `lifetime`. A row shows the current choice and the hint
// «Потом пост уйдёт в архив. Продлить нельзя, сократить можно.» directly above
// the «Можно пересылать» switch; tapping it opens the choice in a sheet.
// UI copy is asserted verbatim in Russian.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:tentura_root/domain/enums.dart';

import 'package:tentura/app/router/root_router.dart';
import 'package:tentura/data/repository/clipboard_image_repository.dart';
import 'package:tentura/data/repository/image_repository.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon_kind.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/port/post_publish_port.dart';
import 'package:tentura/domain/use_case/post_publish_case.dart';
import 'package:tentura/features/beacon_create/ui/bloc/beacon_create_cubit.dart';
import 'package:tentura/features/beacon_create/ui/screen/post_create_screen.dart';
import 'package:tentura/features/forward/ui/bloc/forward_cubit.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/ui/bloc/presence_cubit.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/effect/ui_effect_port.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../support/beacon_create_case_factory.dart';
import '../../support/phone_surface.dart';
import '../../support/post_lifetime_row.dart';
import '../../ui/effect/fake_ui_effect_port.dart';

const _viewer = Profile(id: 'Uviewer', displayName: 'Олег');

const _hint = 'Потом пост уйдёт в архив. Продлить нельзя, сократить можно.';

class _ProfileCubit extends Mock implements ProfileCubit {
  @override
  ProfileState get state => const ProfileState(profile: _viewer);

  @override
  Stream<ProfileState> get stream => Stream<ProfileState>.value(state);

  @override
  bool get isClosed => false;

  @override
  Future<void> close() async {}
}

class _PresenceCubit extends Mock implements PresenceCubit {
  @override
  Map<String, UserPresenceStatus> get state => const {};

  @override
  Stream<Map<String, UserPresenceStatus>> get stream => const Stream.empty();
}

class _LifetimeRecordingPort implements PostPublishPort {
  /// `lifetime` of every `postPublish` call, in order.
  final lifetimes = <Duration?>[];

  @override
  Future<PostPublishResult> postPublish({
    required String beaconId,
    required String body,
    required List<String> mentionUserIds,
    required List<int> mentionOffsets,
    required List<int> mentionLengths,
    required List<String> recipientIds,
    required Map<String, String> notes,
    required BeaconForwardPolicyValue forwardPolicy,
    List<String> phantomRecipientIds = const [],
    Duration? lifetime,
  }) async {
    lifetimes.add(lifetime);
    return PostPublishResult(beaconId: beaconId, rootMessageId: 'root-1');
  }
}

class _NavRouter extends Fake implements StackRouter {
  @override
  dynamic noSuchMethod(Invocation invocation) => Future<dynamic>.value();

  @override
  PagelessRoutesObserver get pagelessRoutesObserver => PagelessRoutesObserver();

  @override
  bool canPop({
    bool ignoreChildRoutes = false,
    bool ignoreParentRoutes = false,
    bool ignorePagelessRoutes = false,
  }) => true;
}

Future<void> _settle(WidgetTester tester) async {
  await tester.pump();
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

Future<_LifetimeRecordingPort> _pumpPostCreate(
  WidgetTester tester, {
  Size size = const Size(800, 1200),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  final effects = FakeUiEffectPort();
  final getIt = GetIt.I;
  await getIt.reset();
  addTearDown(getIt.reset);
  getIt
    ..registerSingleton<UiEffectPort>(effects)
    ..registerSingleton<ProfileCubit>(_ProfileCubit())
    ..registerSingleton<ImageRepository>(ImageRepository())
    ..registerSingleton<ClipboardImageRepository>(
      ClipboardImageRepository(),
    );

  final port = _LifetimeRecordingPort();
  final cubit = BeaconCreateCubit(
    kind: BeaconKind.post,
    beaconCreateCase: buildBeaconCreateCase(),
    postPublishCase: PostPublishCase(port),
    effects: effects,
  );
  addTearDown(cubit.close);
  final forward = ForwardCubit(
    beaconId: '',
    embedded: true,
    effects: effects,
    debugSkipInitialLoad: true,
    debugInitialState: const ForwardState(
      selectedIds: {'Umaria'},
      candidatesLoad: ForwardCandidatesReady(),
    ),
  );
  addTearDown(forward.close);

  final router = _NavRouter();
  await tester.pumpWidget(
    MaterialApp(
      locale: const Locale('ru'),
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      theme: TenturaTheme.light(),
      home: RouterScope(
        controller: router,
        stateHash: 0,
        inheritableObserversBuilder: () => const [],
        child: StackRouterScope(
          controller: router,
          stateHash: 0,
          child: TenturaResponsiveScope(
            child: MultiBlocProvider(
              providers: [
                BlocProvider<ProfileCubit>.value(
                  value: GetIt.I<ProfileCubit>(),
                ),
                BlocProvider<PresenceCubit>.value(value: _PresenceCubit()),
                BlocProvider<ScreenCubit>(
                  create: (_) => ScreenCubit(effects),
                ),
                BlocProvider<BeaconCreateCubit>.value(value: cubit),
                BlocProvider<ForwardCubit>.value(value: forward),
              ],
              child: const PostCreateScreen(),
            ),
          ),
        ),
      ),
    ),
  );
  await _settle(tester);
  return port;
}

/// Writes the Post, goes to the recipients step and presses «Отправить (1)».
Future<void> _writeAndSend(WidgetTester tester) async {
  await tester.enterText(
    find.byKey(PostCreateScreen.textFieldKey),
    'Кто в субботу на велопрогулку?',
  );
  await _settle(tester);
  await tester.tap(find.byKey(PostCreateScreen.nextButtonKey));
  await _settle(tester);
  await tester.tap(find.text('Отправить (1)'));
  await _settle(tester);
}

void main() {
  group('Post lifetime picker', () {
    testWidgets('publishes with a 72 hour lifetime by default', (tester) async {
      final port = await _pumpPostCreate(tester);

      await _writeAndSend(tester);

      expect(port.lifetimes, [const Duration(hours: 72)]);
    });

    testWidgets('choosing «6 часов» publishes with a 6 hour lifetime', (
      tester,
    ) async {
      final port = await _pumpPostCreate(tester);

      await choosePostLifetime(tester, 6);
      await _writeAndSend(tester);

      expect(port.lifetimes, [const Duration(hours: 6)]);
    });

    testWidgets('explains that the Post then goes to the archive', (
      tester,
    ) async {
      await _pumpPostCreate(tester);

      expect(find.text(_hint), findsOneWidget);
    });

    testWidgets('the sheet offers the three lifetimes above the hint', (
      tester,
    ) async {
      await _pumpPostCreate(tester);

      expect(find.byType(SegmentedButton<int>), findsNothing);
      final picker = await openPostLifetimeSheet(tester);
      for (final label in ['6 часов', '24 часа', '3 дня']) {
        expect(
          find.descendant(of: picker, matching: find.text(label)),
          findsOneWidget,
        );
      }
      expect(tester.widget<SegmentedButton<int>>(picker).selected, {72});
      final hint = find.descendant(
        of: find.byType(TenturaSheetBody),
        matching: find.text(_hint),
      );
      expect(
        tester.getBottomLeft(picker).dy,
        lessThanOrEqualTo(tester.getTopLeft(hint).dy),
      );
    });

    testWidgets('closing the sheet without a choice keeps the lifetime', (
      tester,
    ) async {
      final port = await _pumpPostCreate(tester);

      await openPostLifetimeSheet(tester);
      await tester.tap(
        find.descendant(
          of: find.byType(TenturaSheetHeader),
          matching: find.byType(IconButton),
        ),
      );
      await _settle(tester);
      expect(find.byType(SegmentedButton<int>), findsNothing);
      expect(shownPostLifetime(tester), 72);
      await _writeAndSend(tester);
      expect(port.lifetimes, [const Duration(hours: 72)]);
    });

    for (final scale in [1.0, 1.3, 2.0]) {
      testWidgets('375×667 RU: both conditions fit at $scale× text', (
        tester,
      ) async {
        await usePhoneSurface(tester);
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await _pumpPostCreate(tester);

        await revealPostLifetime(tester);
        expect(find.text(_hint), findsOneWidget);
        expect(tester.takeException(), isNull);
        await openPostLifetimeSheet(tester);
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('a wide window has the settings beside the text', (
      tester,
    ) async {
      final port = await _pumpPostCreate(tester, size: const Size(1440, 900));

      // The choice is right there: no row, no sheet.
      expect(find.byKey(PostCreateScreen.lifetimeRowKey), findsNothing);
      final picker = find.byType(SegmentedButton<int>);
      final editor = tester.getRect(find.byKey(PostCreateScreen.textFieldKey));
      final next = tester.getRect(find.byKey(PostCreateScreen.nextButtonKey));
      expect(tester.getRect(picker).left, greaterThan(editor.right));
      expect(next.left, greaterThan(editor.right));
      expect(
        next.top,
        greaterThan(tester.getRect(find.byType(SwitchListTile)).bottom),
      );
      expect(next.right - editor.left, lessThanOrEqualTo(1000));
      expect((next.right + editor.left) / 2, closeTo(720, 24));

      await tester.tap(
        find.descendant(of: picker, matching: find.text('6 часов')),
      );
      await _settle(tester);
      expect(tester.widget<SegmentedButton<int>>(picker).selected, {6});
      await _writeAndSend(tester);
      expect(port.lifetimes, [const Duration(hours: 6)]);
    });

    testWidgets('a resize between the layouts keeps the text and its focus', (
      tester,
    ) async {
      await _pumpPostCreate(tester, size: const Size(1440, 900));
      await tester.enterText(
        find.byKey(PostCreateScreen.textFieldKey),
        'Кто в субботу?',
      );
      await _settle(tester);

      tester.view.physicalSize = const Size(800, 900);
      await _settle(tester);

      expect(find.byKey(PostCreateScreen.lifetimeRowKey), findsOneWidget);
      expect(find.text('Кто в субботу?'), findsWidgets);
      expect(
        tester
            .state<EditableTextState>(find.byType(EditableText))
            .widget
            .focusNode
            .hasFocus,
        isTrue,
      );
      // The draft saves itself.
      await tester.pump(const Duration(seconds: 2));
    });

    testWidgets('the hint sits directly above the «Можно пересылать» switch', (
      tester,
    ) async {
      await _pumpPostCreate(tester);

      final hint = find.text(_hint);
      final tile = find.ancestor(
        of: find.text('Можно пересылать'),
        matching: find.byType(SwitchListTile),
      );
      expect(hint, findsOneWidget);
      final gap = tester.getTopLeft(tile).dy - tester.getBottomLeft(hint).dy;
      expect(gap, greaterThanOrEqualTo(0), reason: 'the hint is above');
      expect(
        gap,
        lessThanOrEqualTo(16),
        reason: 'no other control sits between the hint and the switch',
      );
    });

    testWidgets(
      '375×667 RU: reply lifetime hint uses segment label, chip stays separate',
      (
        tester,
      ) async {
        await usePhoneSurface(tester);
        await _pumpPostCreate(tester);

        const defaultHint =
            'Все, кому вы отправите, смогут ответить под постом. '
            'Срок жизни: 3 дня.';
        expect(find.text(defaultHint), findsOneWidget);
        expect(find.textContaining('⏳', findRichText: true), findsOneWidget);
        expect(defaultHint, isNot(contains('⏳')));

        await choosePostLifetime(tester, 24);
        expect(
          find.text(
            'Все, кому вы отправите, смогут ответить под постом. '
            'Срок жизни: 24 часа.',
          ),
          findsOneWidget,
        );
      },
    );
  });
}
