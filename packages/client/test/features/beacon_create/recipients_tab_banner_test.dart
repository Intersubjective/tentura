import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:tentura_root/domain/entity/beacon_creation_context.dart';

import 'package:tentura/design_system/tentura_theme.dart';
import 'package:tentura/domain/entity/beacon.dart';
import 'package:tentura/domain/entity/invitation_entity.dart';
import 'package:tentura/features/beacon_create/ui/bloc/beacon_create_cubit.dart';
import 'package:tentura/features/beacon_create/ui/widget/recipients_tab.dart';
import 'package:tentura/features/forward/ui/bloc/forward_cubit.dart';
import 'package:tentura/features/invitation/data/repository/invitation_repository.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/ui/effect/ui_effect_port.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../support/beacon_create_case_factory.dart';
import '../../support/phone_surface.dart';
import '../../ui/effect/fake_ui_effect_port.dart';

class _MockProfileCubit extends Mock implements ProfileCubit {
  @override
  ProfileState get state => const ProfileState();

  @override
  Stream<ProfileState> get stream => Stream<ProfileState>.value(state);
}

class _FakeInvitationRepository extends Fake implements InvitationRepository {
  @override
  Stream<void> get changes => const Stream<void>.empty();

  @override
  Future<InvitationsFetchResult> fetchMine({
    int pendingOffset = 0,
    int pendingLimit = 0,
    int acceptedOffset = 0,
    int acceptedLimit = 0,
  }) async => (
    pending: <InvitationEntity>[],
    accepted: <InvitationEntity>[],
    pendingCount: 0,
  );

  @override
  Future<InvitationFetchByIdResult?> fetchById(String id) async => null;

  @override
  Future<InvitationEntity> create({
    required String addresseeName,
    String? beaconId,
  }) => throw UnimplementedError();

  @override
  Future<void> deleteById(String id) async {}

  @override
  Future<void> dispose() async {}
}

Future<void> _pumpRecipientsTab(
  WidgetTester tester, {
  required ForwardCubit forwardCubit,
  required BeaconCreateCubit createCubit,
  Locale locale = const Locale('en'),
  Size viewportSize = const Size(800, 900),
}) async {
  await tester.pumpWidget(
    MaterialApp(
      locale: locale,
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      theme: TenturaTheme.light(),
      home: MediaQuery(
        data: MediaQueryData(size: viewportSize),
        child: MultiBlocProvider(
          providers: [
            BlocProvider<BeaconCreateCubit>.value(value: createCubit),
            BlocProvider<ForwardCubit>.value(value: forwardCubit),
            BlocProvider<ProfileCubit>.value(value: _MockProfileCubit()),
          ],
          child: Scaffold(
            body: BeaconRecipientsTab(
              beaconId: 'draft-1',
              onSendRequest: () {},
            ),
          ),
        ),
      ),
    ),
  );
}

void main() {
  // A new Request is discoverable by default, so the banner must not claim
  // that nobody sees it until it is sent (#440).
  const bannerText =
      'Choose who gets this request. People who can see you may also find '
      'it in the Field.';
  const hiddenBannerText =
      'Nobody will see this request until you send it to someone.';

  setUp(() {
    if (!GetIt.I.isRegistered<UiEffectPort>()) {
      GetIt.I.registerSingleton<UiEffectPort>(FakeUiEffectPort());
    }
    if (!GetIt.I.isRegistered<InvitationRepository>()) {
      GetIt.I.registerSingleton<InvitationRepository>(
        _FakeInvitationRepository(),
      );
    }
  });

  tearDown(() async {
    if (GetIt.I.isRegistered<InvitationRepository>()) {
      await GetIt.I.unregister<InvitationRepository>();
    }
    if (GetIt.I.isRegistered<UiEffectPort>()) {
      await GetIt.I.unregister<UiEffectPort>();
    }
  });

  testWidgets('routing banner hidden while candidatesLoad is loading', (
    tester,
  ) async {
    final createCubit = BeaconCreateCubit(
      beaconCreateCase: buildBeaconCreateCase(),
      effects: FakeUiEffectPort(),
    );
    addTearDown(createCubit.close);
    final cubit = ForwardCubit(
      beaconId: 'draft-1',
      debugSkipInitialLoad: true,
      embedded: true,
      effects: FakeUiEffectPort(),
    );
    addTearDown(cubit.close);
    cubit.emit(
      ForwardState(
        beaconId: 'draft-1',
        beacon: Beacon.empty.copyWith(id: 'draft-1'),
        candidatesLoad: const ForwardCandidatesLoading(),
      ),
    );

    await _pumpRecipientsTab(
      tester,
      forwardCubit: cubit,
      createCubit: createCubit,
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.text(bannerText), findsNothing);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
  });

  testWidgets('routing banner hidden while candidatesLoad is error', (
    tester,
  ) async {
    final createCubit = BeaconCreateCubit(
      beaconCreateCase: buildBeaconCreateCase(),
      effects: FakeUiEffectPort(),
    );
    addTearDown(createCubit.close);
    final cubit = ForwardCubit(
      beaconId: 'draft-1',
      debugSkipInitialLoad: true,
      embedded: true,
      effects: FakeUiEffectPort(),
    );
    addTearDown(cubit.close);
    cubit.emit(
      ForwardState(
        beaconId: 'draft-1',
        beacon: Beacon.empty.copyWith(id: 'draft-1'),
        candidatesLoad: ForwardCandidatesError(Exception('network down')),
      ),
    );

    await _pumpRecipientsTab(
      tester,
      forwardCubit: cubit,
      createCubit: createCubit,
    );
    await tester.pumpAndSettle();

    expect(find.text(bannerText), findsNothing);
    expect(find.text('Try again'), findsOneWidget);
  });

  testWidgets('375x667 RU routing banner scrolls with the ready picker', (
    tester,
  ) async {
    await usePhoneSurface(tester);
    const locale = Locale('ru');
    final createCubit = BeaconCreateCubit(
      beaconCreateCase: buildBeaconCreateCase(),
      effects: FakeUiEffectPort(),
    );
    addTearDown(createCubit.close);
    final cubit = ForwardCubit(
      beaconId: 'draft-1',
      debugSkipInitialLoad: true,
      embedded: true,
      effects: FakeUiEffectPort(),
    );
    addTearDown(cubit.close);
    cubit.emit(
      ForwardState(
        beaconId: 'draft-1',
        beacon: Beacon.empty.copyWith(id: 'draft-1', title: 'Draft'),
        candidatesLoad: const ForwardCandidatesReady(),
      ),
    );

    await _pumpRecipientsTab(
      tester,
      forwardCubit: cubit,
      createCubit: createCubit,
      locale: locale,
      viewportSize: kPhoneSurface,
    );
    await tester.pumpAndSettle();

    final banner = find.text(
      lookupL10n(locale).beaconRoutingBannerDiscoverable,
    );
    expect(banner, findsOneWidget);
    expect(
      find.ancestor(of: banner, matching: find.byType(CustomScrollView)),
      findsOneWidget,
      reason: 'The banner must scroll away to make room for recipient rows',
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('routing banner shown when candidatesLoad is empty', (
    tester,
  ) async {
    final createCubit = BeaconCreateCubit(
      beaconCreateCase: buildBeaconCreateCase(),
      effects: FakeUiEffectPort(),
    );
    addTearDown(createCubit.close);
    final cubit = ForwardCubit(
      beaconId: 'draft-1',
      debugSkipInitialLoad: true,
      embedded: true,
      effects: FakeUiEffectPort(),
    );
    addTearDown(cubit.close);
    cubit.emit(
      ForwardState(
        beaconId: 'draft-1',
        beacon: Beacon.empty.copyWith(id: 'draft-1', title: 'Draft'),
        candidatesLoad: const ForwardCandidatesEmpty(),
      ),
    );

    await _pumpRecipientsTab(
      tester,
      forwardCubit: cubit,
      createCubit: createCubit,
    );
    await tester.pumpAndSettle();

    expect(find.text(bannerText), findsOneWidget);
    expect(
      find.text(
        lookupL10n(const Locale('en')).forwardEmptyNoContactsTitle,
      ),
      findsOneWidget,
    );
  });

  // #442: the banner still said nobody would see the request behind the
  // "Request sent" dialog.
  testWidgets('routing banner hidden once the request is live', (
    tester,
  ) async {
    final createCubit = BeaconCreateCubit(
      beaconCreateCase: buildBeaconCreateCase(),
      effects: FakeUiEffectPort(),
    );
    addTearDown(createCubit.close);
    final cubit = ForwardCubit(
      beaconId: 'draft-1',
      debugSkipInitialLoad: true,
      embedded: true,
      effects: FakeUiEffectPort(),
    );
    addTearDown(cubit.close);
    cubit.emit(
      ForwardState(
        beaconId: 'draft-1',
        beacon: Beacon.empty.copyWith(id: 'draft-1', title: 'Draft'),
        candidatesLoad: const ForwardCandidatesReady(),
      ),
    );

    await _pumpRecipientsTab(
      tester,
      forwardCubit: cubit,
      createCubit: createCubit,
    );
    await tester.pumpAndSettle();
    expect(find.text(bannerText), findsOneWidget);

    createCubit.emit(createCubit.state.copyWith(isLive: true));
    await tester.pumpAndSettle();

    expect(find.text(bannerText), findsNothing);
  });

  testWidgets('a Request hidden from the Field keeps the nobody-sees-it '
      'banner (#440)', (tester) async {
    final createCubit = BeaconCreateCubit(
      beaconCreateCase: buildBeaconCreateCase(),
      effects: FakeUiEffectPort(),
    );
    addTearDown(createCubit.close);
    final cubit = ForwardCubit(
      beaconId: 'draft-1',
      debugSkipInitialLoad: true,
      embedded: true,
      effects: FakeUiEffectPort(),
    );
    addTearDown(cubit.close);
    cubit.emit(
      ForwardState(
        beaconId: 'draft-1',
        beacon: Beacon.empty.copyWith(id: 'draft-1', title: 'Draft'),
        candidatesLoad: const ForwardCandidatesReady(),
      ),
    );

    await _pumpRecipientsTab(
      tester,
      forwardCubit: cubit,
      createCubit: createCubit,
    );
    await tester.pumpAndSettle();
    expect(find.text(bannerText), findsOneWidget);
    expect(find.text(hiddenBannerText), findsNothing);

    createCubit.emit(createCubit.state.copyWith(isDiscoverable: false));
    await tester.pumpAndSettle();

    expect(find.text(hiddenBannerText), findsOneWidget);
    expect(find.text(bannerText), findsNothing);

    // A hidden child Request is readable by the parent Request's members.
    createCubit.emit(
      createCubit.state.copyWith(
        creationContext: const BeaconCreationContextChild(
          parentBeaconId: 'parent-1',
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text(hiddenBannerText), findsNothing);
    expect(
      find.text(
        'Until you send it, only people in the request it belongs to will '
        'see this request.',
      ),
      findsOneWidget,
    );
  });
}
