import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/capability/person_capability_cues.dart';
import 'package:tentura/domain/capability/tag_projection.dart';
import 'package:tentura/domain/contacts/contact_name_store.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/port/capability_repository_port.dart';
import 'package:tentura/domain/port/realtime_sync_port.dart';
import 'package:tentura/env.dart';
import 'package:tentura/features/block/domain/entity/user_block.dart';
import 'package:tentura/features/contacts/domain/use_case/contacts_case.dart';
import 'package:tentura/features/profile/domain/port/profile_repository_port.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/features/profile_view/domain/use_case/profile_view_case.dart';
import 'package:tentura/features/profile_view/ui/bloc/profile_shared_beacons_cubit.dart';
import 'package:tentura/features/profile_view/ui/bloc/profile_statements_cubit.dart';
import 'package:tentura/features/profile_view/ui/bloc/profile_view_cubit.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../features/auth/auth_test_helpers.dart';
import '../features/block/support/controllable_block_case.dart';
import '../features/contacts/contacts_case_test.dart';
import '../ui/effect/fake_ui_effect_port.dart';
import 'fake_person_shared_context_port.dart';
import 'graph_trust_write_fixture.dart';
import 'profile_unavailable_catalog.dart';
import 'test_realtime_sync.dart';

// The shared widget does not exist on the baseline. Match the mounted widget
// without importing a file that has yet to be added.
Finder get identityHeader => find.byWidgetPredicate(
  (widget) => widget.runtimeType.toString() == 'ProfileIdentityHeader',
  description: 'ProfileIdentityHeader',
);

Finder inside(Finder parent, Finder child) =>
    find.descendant(of: parent, matching: child);

Finder get unavailablePanel => find.byType(TenturaEmptyState);

void expectLocalizedUnavailablePanel(WidgetTester tester, Locale locale) {
  expect(unavailablePanel, findsOneWidget);
  final catalog = readProfileUnavailableCatalog(locale.languageCode);
  for (final (key, message) in [
    (TenturaEmptyState.titleKey, profileUnavailableTitleKey),
    (TenturaEmptyState.bodyKey, profileUnavailableBodyKey),
  ]) {
    final text = inside(unavailablePanel, find.byKey(key));
    expect(text.hitTestable(), findsOneWidget);
    final copy = tester.widget<Text>(text).data!;
    expect(
      copy,
      catalog[message],
      reason:
          'Rendered $message should match the ${locale.languageCode} catalog.',
    );
  }
  expect(unavailableBack(locale).hitTestable(), findsOneWidget);
  expect(tester.takeException(), isNull);
}

Finder unavailableBack(Locale locale) => inside(
  unavailablePanel,
  find.text(lookupL10n(locale).beaconViewErrorGoBack),
);

void useProfileViewport(WidgetTester tester, Size size, {double scale = 1}) {
  tester.view
    ..devicePixelRatio = 1
    ..physicalSize = size;
  tester.platformDispatcher.textScaleFactorTestValue = scale;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
}

Widget profileTestApp({
  required Widget home,
  required ProfileCubit viewer,
  Locale locale = const Locale('en'),
  bool dark = false,
  LocalizationsDelegate<L10n>? localizationsOverride,
  Map<String, WidgetBuilder> routes = const {},
}) => MaterialApp(
  locale: locale,
  theme: dark ? TenturaTheme.dark() : TenturaTheme.light(),
  localizationsDelegates: [
    ?localizationsOverride,
    ...L10n.localizationsDelegates,
  ],
  supportedLocales: L10n.supportedLocales,
  builder: (_, child) => TenturaResponsiveScope(
    child: MultiBlocProvider(
      providers: [
        BlocProvider<ProfileCubit>.value(value: viewer),
        BlocProvider(create: (_) => ScreenCubit.local(FakeUiEffectPort())),
      ],
      child: child!,
    ),
  ),
  home: home,
  routes: routes,
);

class LoadedOwnProfile extends Cubit<ProfileState> implements ProfileCubit {
  LoadedOwnProfile(Profile profile) : super(ProfileState(profile: profile));

  @override
  Future<void> fetch({bool showLoading = true, bool showError = true}) async {}

  @override
  bool get isAvailabilityResumeInFlight => false;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class LoadedOtherProfile extends Cubit<ProfileViewState>
    implements ProfileViewCubit {
  LoadedOtherProfile(Profile profile)
    : super(ProfileViewState(profile: profile));

  @override
  Future<void> fetch({bool showLoading = true, bool showError = true}) async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class EmptySharedRequests extends Cubit<ProfileSharedBeaconsState>
    implements ProfileSharedBeaconsCubit {
  EmptySharedRequests() : super(const ProfileSharedBeaconsState());

  @override
  String get targetId => '';

  @override
  Future<void> fetch({bool showLoading = true}) async {}
}

class NoStatements extends Cubit<ProfileStatementsState>
    implements ProfileStatementsCubit {
  NoStatements() : super(const ProfileStatementsState());

  @override
  String get subjectId => '';

  @override
  Future<void> fetch({bool showLoading = true}) async {}
}

ProfileViewCubit createWireProfileCubit(
  String id,
  ProfileRepositoryPort profiles, {
  List<BlockIntent> Function()? blockList,
  CapabilityRepositoryPort Function(RealtimeSyncPort)? createCapabilities,
}) {
  final auth = StreamingAuthLocal();
  final sync = buildTestRealtimeSync();
  final names = ContactNameStore();
  final contacts = ContactsCase(
    FakeContactsRepository(),
    buildTestAuthCase(auth, EmptyAuthRemote()),
    names,
    sync.case_,
    env: const Env(),
    logger: Logger('ProfileScreenTest'),
  );
  final blocks = _ProfileBlocks(blockList);
  final cubit = ProfileViewCubit(
    id: id,
    profileViewCase: ProfileViewCase(
      profiles,
      TrustLikeRepository(),
      createCapabilities?.call(sync.port) ?? _EmptyCapabilities(),
      contacts,
      sync.case_,
      FakePersonSharedContextPort(),
      env: const Env(),
      logger: Logger('ProfileScreenTest'),
    ),
    blockCase: blocks,
    effects: FakeUiEffectPort(),
  );
  addTearDown(() async {
    await cubit.close();
    await blocks.dispose();
    await contacts.dispose();
    await sync.port.dispose();
    await names.dispose();
    await auth.dispose();
  });
  return cubit;
}

class _ProfileBlocks extends ControllableBlockCase {
  _ProfileBlocks(this.blockList);

  final List<BlockIntent> Function()? blockList;

  @override
  Future<List<BlockIntent>> fetchMyBlocks() async => blockList?.call() ?? [];
}

class _EmptyCapabilities extends Fake implements CapabilityRepositoryPort {
  @override
  Stream<void> get changes => const Stream.empty();

  @override
  Future<PersonCapabilityCues> fetchCues(String subjectId) async =>
      PersonCapabilityCues.empty;

  @override
  Future<List<TagProjection>> fetchSubjectiveTags(String targetId) async => [];
}
