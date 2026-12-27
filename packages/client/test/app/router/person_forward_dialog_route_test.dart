import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';

import 'package:tentura/app/router/root_router.dart';
import 'package:tentura/consts.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/auth/ui/bloc/auth_cubit.dart';
import 'package:tentura/features/forward/domain/entity/candidate_involvement.dart';
import 'package:tentura/features/forward/domain/entity/person_forward_row.dart';
import 'package:tentura/features/forward/ui/bloc/person_forward_cubit.dart';
import 'package:tentura/features/forward/ui/screen/person_forward_screen.dart';
import 'package:tentura/features/home/ui/bloc/post_join_navigation_cubit.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/features/settings/ui/bloc/settings_cubit.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../support/profile_screen_harness.dart' show LoadedOwnProfile;
import '../../ui/effect/fake_ui_effect_port.dart';

const _personId = 'U2';
const _profileText = 'Profile of U2';
const _dialogPath = '$kPathForwardPerson/$_personId';

final class _Auth extends Fake implements AuthCubit {
  @override
  AuthState get state =>
      AuthState(updatedAt: DateTime(2026), currentAccountId: 'U1');

  @override
  Stream<AuthState> get stream => const Stream.empty();
}

final class _Settings extends Fake implements SettingsCubit {
  @override
  SettingsState get state => const SettingsState(introEnabled: false);

  @override
  Stream<SettingsState> get stream => const Stream.empty();
}

PersonForwardCubit _cubit() =>
    PersonForwardCubit(
      personId: _personId,
      debugSkipInitialLoad: true,
      effects: FakeUiEffectPort(),
    )..emit(
      PersonForwardState(
        personId: _personId,
        person: const Profile(
          id: _personId,
          displayName: 'Ада',
          score: 1,
          rScore: 1,
        ),
        rows: [
          for (final (id, title) in [('B1', 'Перевезти'), ('B2', 'Полить')])
            PersonForwardRow(
              beacon: Beacon.empty.copyWith(
                id: id,
                title: title,
                author: const Profile(id: 'U1'),
              ),
              involvement: CandidateInvolvement.unseen,
            ),
        ],
        status: const StateIsSuccess(),
      ),
    );

void main() {
  final l10n = lookupL10n(const Locale('ru'));
  final page = find.byType(PersonForwardPage);
  final title = find.text(l10n.beaconForwardToPersonTitle('Ада'));
  late RootRouter router;

  setUp(() {
    final originals = (
      HomeRoute.page,
      ProfileViewRoute.page,
      PersonForwardRoute.page,
      ForwardBeaconRoute.page,
    );
    addTearDown(() {
      HomeRoute.page = originals.$1;
      ProfileViewRoute.page = originals.$2;
      PersonForwardRoute.page = originals.$3;
      ForwardBeaconRoute.page = originals.$4;
    });
    HomeRoute.page = PageInfo(
      HomeRoute.name,
      builder: (_) => const Scaffold(body: Text('Home')),
    );
    ProfileViewRoute.page = PageInfo(
      ProfileViewRoute.name,
      builder: (_) => const Scaffold(body: Text(_profileText)),
    );
    PersonForwardRoute.page = PageInfo(
      PersonForwardRoute.name,
      builder: (_) => BlocProvider(
        create: (_) => _cubit(),
        child: const PersonForwardPage(),
      ),
    );
    ForwardBeaconRoute.page = PageInfo(
      ForwardBeaconRoute.name,
      builder: (_) => const Scaffold(body: Text('Whole forward')),
    );
    router = RootRouter(
      Logger('PersonForwardDialogRouteTest'),
      _Auth(),
      _Settings(),
      PostJoinNavigationCubit(),
    );
    addTearDown(router.dispose);
  });

  Future<void> openLink(
    WidgetTester tester, {
    Size size = const Size(1440, 900),
  }) async {
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    tester.binding.platformDispatcher.defaultRouteNameTestValue = _dialogPath;
    addTearDown(
      tester.binding.platformDispatcher.clearDefaultRouteNameTestValue,
    );
    final screen = ScreenCubit(FakeUiEffectPort());
    addTearDown(screen.close);
    await tester.pumpWidget(
      MaterialApp.router(
        theme: TenturaTheme.light(),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        locale: const Locale('ru'),
        builder: (_, child) => TenturaResponsiveScope(
          child: MultiBlocProvider(
            providers: [
              BlocProvider<ScreenCubit>.value(value: screen),
              BlocProvider<ProfileCubit>(
                create: (_) => LoadedOwnProfile(const Profile(id: 'U1')),
              ),
            ],
            child: Scaffold(body: child),
          ),
        ),
        routerConfig: router.config(
          deepLinkBuilder: router.deepLinkBuilder,
          deepLinkTransformer: router.deepLinkTransformer,
          includePrefixMatches: false,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  for (final size in [const Size(1440, 900), const Size(375, 667)]) {
    final phone = size.width < 600;
    testWidgets(
      '${size.width.round()}x${size.height.round()}: a link opens the '
      'dialog over the person, the cross leaves the person',
      (tester) async {
        await openLink(tester, size: size);
        expect(title, findsOneWidget);
        expect(router.stackData.map((route) => route.name), [
          HomeRoute.name,
          ProfileViewRoute.name,
          PersonForwardRoute.name,
        ]);
        final surface = tester.getRect(
          find.descendant(of: page, matching: find.byType(Material)).first,
        );
        if (phone) {
          expect(surface, Offset.zero & size);
        } else {
          expect(surface.width, 480);
          expect(surface.height, lessThanOrEqualTo(size.height * 0.8));
          expect(find.text(_profileText), findsOneWidget);
        }
        final send = tester.getRect(
          find.widgetWithText(FilledButton, l10n.beaconForwardPersonSend),
        );
        final cancel = tester.getRect(
          find.widgetWithText(TextButton, l10n.buttonCancel),
        );
        expect(cancel.center.dy, send.center.dy);
        expect(cancel.right, lessThanOrEqualTo(send.left));
        // The phone's button takes the rest of the row, the dialog's does not.
        expect(send.width, phone ? greaterThan(200) : lessThan(200));

        await tester.tap(find.byTooltip(l10n.buttonClose));
        await tester.pumpAndSettle();
        expect(page, findsNothing);
        expect(find.text(_profileText), findsOneWidget);
        expect(router.current.name, ProfileViewRoute.name);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('Escape and Back ask before a typed note is lost', (
    tester,
  ) async {
    await openLink(tester);
    await tester.tap(find.text('Перевезти'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Возьми ремни');
    await tester.pumpAndSettle();

    final leaves = <Future<void> Function()>[
      () async {
        await tester.tap(title);
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      },
      () async => tester.binding.handlePopRoute(),
      () async => tester.tap(find.byTooltip(l10n.buttonClose)),
    ];
    for (final leave in leaves) {
      await leave();
      await tester.pumpAndSettle();
      expect(find.byType(TenturaConfirmDialog), findsOneWidget);
      await tester.tap(find.text(l10n.composerDiscardKeepEditing));
      await tester.pumpAndSettle();
      expect(page, findsOneWidget);
      expect(find.text('Возьми ремни'), findsOneWidget);
    }

    await tester.tap(find.byTooltip(l10n.buttonClose));
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.composerDiscardConfirm));
    await tester.pumpAndSettle();
    expect(page, findsNothing);
    expect(router.current.name, ProfileViewRoute.name);
  });

  testWidgets('Escape closes it when there is nothing to lose', (tester) async {
    await openLink(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(page, findsNothing);
    expect(router.current.name, ProfileViewRoute.name);
  });

  testWidgets('the choice and the note outlive a visit to the whole forward', (
    tester,
  ) async {
    await openLink(tester);
    await tester.tap(find.text('Полить'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Ключ у соседа');
    router.push(ForwardBeaconRoute(beaconId: 'B1')).ignore();
    await tester.pumpAndSettle();
    expect(find.text('Whole forward'), findsOneWidget);

    await router.maybePop();
    await tester.pumpAndSettle();
    expect(find.text('Ключ у соседа'), findsOneWidget);
    expect(
      tester.element(page).read<PersonForwardCubit>().state.selectedBeaconId,
      'B2',
    );
  });
}
