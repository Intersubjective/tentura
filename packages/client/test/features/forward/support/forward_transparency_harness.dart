import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/forward/domain/entity/candidate_involvement.dart';
import 'package:tentura/features/forward/domain/entity/forward_candidate.dart';
import 'package:tentura/features/forward/domain/entity/person_forward_row.dart';
import 'package:tentura/features/forward/ui/bloc/forward_cubit.dart';
import 'package:tentura/features/forward/ui/bloc/person_forward_cubit.dart';
import 'package:tentura/features/forward/ui/screen/forward_beacon_screen.dart';
import 'package:tentura/features/forward/ui/screen/person_forward_screen.dart';
import 'package:tentura/features/invitation/data/repository/invitation_repository.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/effect/ui_effect_port.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import 'package:tentura/ui/effect/ui_effect_handler.dart';
import 'package:tentura/ui/util/ui_utils.dart' show snackbarKey;

import '../../../support/mock_stack_router_scope.dart';
import '../../../support/people_tags_widget_harness.dart';
import '../../../ui/effect/fake_ui_effect_port.dart';
import '../../beacon_threads/support/room_body_harness.dart';

const forwardRequestId = 'Brequest00001';
const forwardRecipient = Profile(
  id: 'Urecipient001',
  displayName: 'Clara Recipient',
  rScore: 1,
  score: 70,
  sharesActiveContext: true,
);
const _author = Profile(id: 'Uauthor000001', displayName: 'Alex');
const forwardViewer = Profile(id: 'Uviewer000001', displayName: 'Jess');
final _request = Beacon.empty.copyWith(
  id: forwardRequestId,
  title: 'Bring a ladder',
  author: _author,
  viewerCanForward: true,
  status: BeaconStatus.open,
);

class _Invitations extends Fake implements InvitationRepository {
  @override
  Stream<void> get changes => const Stream.empty();
}

void registerForwardTransparencyDependencies() {
  if (!GetIt.I.isRegistered<InvitationRepository>()) {
    GetIt.I.registerSingleton<InvitationRepository>(_Invitations());
    addTearDown(() => GetIt.I.unregister<InvitationRepository>());
  }
  if (!GetIt.I.isRegistered<UiEffectPort>()) {
    GetIt.I.registerSingleton<UiEffectPort>(FakeUiEffectPort());
    addTearDown(() => GetIt.I.unregister<UiEffectPort>());
  }
}

Future<void> _pumpPage(
  WidgetTester tester,
  Widget page, {
  required Locale locale,
  NavigatorObserver? observer,
  UiEffectPort? feedback,
  ThemeData? theme,
}) async {
  registerForwardTransparencyDependencies();
  final profile = RoomBodyHarnessProfileCubit(forwardViewer);
  final screen = ScreenCubit(GetIt.I<UiEffectPort>());
  addTearDown(screen.close);
  // Above the navigator, as in app.dart: sheets on the root one read them too.
  await tester.pumpPeopleTagsWidget(
    MultiBlocProvider(
      providers: [
        BlocProvider<ProfileCubit>.value(value: profile),
        BlocProvider<ScreenCubit>.value(value: screen),
      ],
      child: MaterialApp(
        theme: theme ?? TenturaTheme.light(),
        locale: locale,
        supportedLocales: L10n.supportedLocales,
        localizationsDelegates: L10n.localizationsDelegates,
        navigatorObservers: [?observer],
        scaffoldMessengerKey: feedback == null ? null : snackbarKey,
        builder: (_, child) => TenturaResponsiveScope(
          child: feedback == null
              ? child!
              : UiEffectHandler(effects: feedback, child: child!),
        ),
        home: wrapWithMockStackRouter(page),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> pumpForwardTransparencyPage(
  WidgetTester tester, {
  Locale locale = const Locale('en'),
  NavigatorObserver? observer,
  ForwardCubit? cubit,
  Widget? picker,
  UiEffectPort? feedback,
  ThemeData? theme,
}) async {
  final forward =
      cubit ??
      ForwardCubit(
        beaconId: forwardRequestId,
        debugSkipInitialLoad: true,
        effects: FakeUiEffectPort(),
        debugInitialState: ForwardState(
          beaconId: forwardRequestId,
          beacon: _request,
          candidates: const [ForwardCandidate(profile: forwardRecipient)],
          candidatesLoad: const ForwardCandidatesReady(),
        ),
      );
  if (cubit == null) addTearDown(forward.close);
  await _pumpPage(
    tester,
    BlocProvider<ForwardCubit>.value(
      value: forward,
      child: picker ?? const ForwardBeaconScreen(beaconId: forwardRequestId),
    ),
    locale: locale,
    observer: observer,
    feedback: feedback,
    theme: theme,
  );
}

Future<void> pumpPersonForwardTransparencyPage(
  WidgetTester tester, {
  Locale locale = const Locale('en'),
  NavigatorObserver? observer,
}) async {
  final cubit =
      PersonForwardCubit(
        personId: forwardRecipient.id,
        debugSkipInitialLoad: true,
        effects: FakeUiEffectPort(),
      )..emit(
        PersonForwardState(
          personId: forwardRecipient.id,
          person: forwardRecipient,
          rows: [
            PersonForwardRow(
              beacon: _request,
              involvement: CandidateInvolvement.unseen,
            ),
          ],
          status: const StateIsSuccess(),
        ),
      );
  addTearDown(cubit.close);
  await _pumpPage(
    tester,
    BlocProvider<PersonForwardCubit>.value(
      value: cubit,
      child: PersonForwardScreen(personId: forwardRecipient.id),
    ),
    locale: locale,
    observer: observer,
  );
}

Finder get transparencyRecipientControl => find.byKey(
  TestIds.key(TestIds.forwardRecipientCheckbox(forwardRecipient.id)),
);

Future<void> selectTransparencyRecipient(WidgetTester tester) async {
  final recipient = transparencyRecipientControl;
  expect(recipient, findsOneWidget);
  await tester.ensureVisible(recipient);
  await tester.pumpAndSettle();
  await tester.tap(recipient);
  await tester.pumpAndSettle();
}
