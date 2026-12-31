import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/friends/ui/widget/people_list_pane.dart';
import 'package:tentura/features/profile/data/repository/profile_repository.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/features/profile/ui/widget/profile_identity_header.dart';
import 'package:tentura/features/profile_view/data/repository/mutual_friends_repository.dart';
import 'package:tentura/features/profile_view/ui/bloc/profile_shared_beacons_cubit.dart';
import 'package:tentura/features/profile_view/ui/bloc/profile_statements_cubit.dart';
import 'package:tentura/features/profile_view/ui/bloc/profile_view_cubit.dart';
import 'package:tentura/features/profile_view/ui/screen/profile_view_screen.dart';
import 'package:tentura/features/profile_view/ui/widget/mutual_friends_button.dart';
import 'package:tentura/features/profile_view/ui/widget/profile_view_body.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../../support/mock_stack_router_scope.dart';
import '../../../support/people_tags_widget_harness.dart';
import '../../../support/phone_surface.dart';
import '../../../support/profile_reach_wire.dart';
import '../../../support/profile_screen_harness.dart';
import '../../../support/remote_wire_harness.dart';
import '../../../support/typography_expectations.dart';

const _person = Profile(
  id: 'Upeer00000001',
  displayName: 'Alex from GraphQL',
  myVote: 1,
  subjectExplicitlyTrustsViewer: true,
  isMutualFriend: true,
);
const _viewerId = 'Uviewer000001';
const _desktop = Size(1440, 900);
const _phone = Size(390, 844);
const _requestTitle = 'Repair the community garden gate';
const _wireTimeout = Duration(seconds: 5);

final _hero = find.byType(ProfileIdentityHeader);
final _relationship = _cardContaining(find.byType(Switch));
final _network = find.byType(ProfileViewNetworkGroup);
final _mutual = find.byType(MutualFriendsButton);
final _columns = find.byType(SliverCrossAxisGroup);

Finder _cardContaining(Finder content) =>
    find.ancestor(of: content, matching: find.byType(TenturaTechCard));
Finder _tags(L10n l10n) =>
    _cardContaining(find.text(l10n.profilePrivateTagsTitle));
Finder _workingTogether(L10n l10n) =>
    find.text(l10n.profileSharedBeaconsCoHelpOfferedSection);

void main() {
  for (final width in [760.0, 1280.0]) {
    testWidgets(
      'Profile navigation: another person selects Profile on the $width rail',
      (tester) async {
        useProfileViewport(tester, Size(width, 900));
        await _openWireProfile(tester);
        expect(tester.takeException(), isNull);
        expect(find.byType(NavigationRail), findsOneWidget);
        final rail = tester.widget<NavigationRail>(find.byType(NavigationRail));
        expect(rail.selectedIndex, 4);
        expect((rail.destinations[4].label as Text).data, 'Profile');
      },
    );
  }
  setUpAll(initializeDateFormatting);

  for (final dark in [false, true]) {
    testWidgets(
      'another profile stacks on a phone and spans two balanced desktop columns in ${dark ? 'dark' : 'light'} mode',
      (tester) async {
        useProfileViewport(tester, _phone);
        final l10n = await _openWireProfile(tester, dark: dark);
        expect(tester.takeException(), isNull);
        expect(
          inside(_hero, find.text(_person.displayName)).hitTestable(),
          findsOneWidget,
        );
        expect(_columns, findsNothing);

        tester.view.physicalSize = _desktop;
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.byType(PeopleListPane), findsNothing);
        expect(find.text(_requestTitle), findsOneWidget);
        final detail = tester.getRect(find.byType(Scaffold));
        final hero = tester.getRect(_hero);
        final relationship = tester.getRect(_relationship);
        final tags = tester.getRect(_tags(l10n));
        final mutual = tester.getRect(_mutual);
        final network = tester.getRect(_network);
        final shared = tester.getRect(_workingTogether(l10n));
        expect(tags.left, greaterThan(relationship.right));
        expect(shared.right, lessThanOrEqualTo(tags.left));
        expect(shared.top, greaterThanOrEqualTo(relationship.bottom));
        expect(mutual.left, greaterThan(relationship.right));
        expect(network.left, greaterThan(relationship.right));
        expect(hero.bottom, lessThanOrEqualTo(relationship.top));
        expect(hero.bottom, lessThanOrEqualTo(tags.top));
        final cards = relationship
            .expandToInclude(tags)
            .expandToInclude(mutual)
            .expandToInclude(network);
        final content = hero.expandToInclude(cards);
        final inset = tester.element(_relationship).tt.cardPadding.horizontal;
        expect(hero.left, closeTo(cards.left, inset));
        expect(hero.right, closeTo(cards.right, inset));
        expect(content.center.dx, closeTo(detail.center.dx, inset));
        expect(content.width, lessThanOrEqualTo(1040));
        expect(_columns, findsOneWidget);
        final group = tester.renderObject<RenderSliverCrossAxisGroup>(_columns);
        final mainWidth = _columnWidth(tester, group, _relationship);
        final supportingWidth = _columnWidth(tester, group, _tags(l10n));
        expect(group.constraints.crossAxisExtent, lessThanOrEqualTo(1040));
        expect(supportingWidth, greaterThanOrEqualTo(320));
        expect(mainWidth / supportingWidth, inInclusiveRange(1.8, 2.2));
      },
    );
  }

  for (final (width, scale) in [(1440.0, 1.5), (900.0, 1.0)]) {
    testWidgets(
      'another profile keeps the viewer-only card right after trust at $width px and $scale text scale',
      (tester) async {
        useProfileViewport(tester, Size(width, 900), scale: scale);
        final l10n = await _openWireProfile(tester);
        expect(tester.takeException(), isNull);
        final workingTogether = _workingTogether(l10n);
        expect(
          tester.getTopLeft(_relationship).dy,
          lessThan(tester.getTopLeft(_tags(l10n)).dy),
        );
        expect(
          tester.getTopLeft(_tags(l10n)).dy,
          lessThan(tester.getTopLeft(workingTogether).dy),
        );
        await tester.scrollUntilVisible(
          _network,
          50,
          scrollable: inside(
            find.byType(CustomScrollView),
            find.byType(Scrollable),
          ).first,
        );
        expect(
          tester.getTopLeft(workingTogether).dy,
          lessThan(tester.getTopLeft(_network).dy),
        );
        expect(_columns, findsNothing);
        expect(find.byType(CustomScrollView), findsOneWidget);
      },
    );
  }

  testWidgets(
    'another profile fits a small Russian phone before expanding to desktop',
    (
      tester,
    ) async {
      await tester.runAsync(loadBundledBodyFont);
      useProfileViewport(tester, kPhoneSurface, scale: 1.3);
      const name = 'Александр Александрович Константиновский';
      final l10n = await _openWireProfile(
        tester,
        locale: const Locale('ru'),
        person: _person.copyWith(displayName: name),
      );
      expect(tester.takeException(), isNull);
      expect(inside(_hero, find.text(name)).hitTestable(), findsOneWidget);
      expect(
        inside(_relationship, find.byType(Switch)).hitTestable(),
        findsOneWidget,
      );
      expect(_columns, findsNothing);

      tester.view.physicalSize = _desktop;
      tester.platformDispatcher.textScaleFactorTestValue = 1;
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(
        tester.getRect(_tags(l10n)).left,
        greaterThan(tester.getRect(_relationship).right),
      );
    },
  );

  testWidgets(
    'pulling down the shared desktop scroll reloads identity and shared Requests once',
    (
      tester,
    ) async {
      useProfileViewport(tester, _desktop);
      final profile = _RefreshCountingPerson(_person);
      addTearDown(profile.close);
      final shared = _SharedRequests();
      await _mount(tester, profile: profile, shared: shared);
      expect(tester.takeException(), isNull);
      final main = find.ancestor(
        of: _relationship,
        matching: find.byType(CustomScrollView),
      );
      final scroll = inside(main, find.byType(Scrollable));
      expect(tester.state<ScrollableState>(scroll).position.pixels, 0);
      final initialProfileFetches = profile.fetches;
      final initialSharedFetches = shared.fetches;
      await tester.fling(main, const Offset(0, 320), 1000);
      await tester.pumpAndSettle();
      expect(profile.fetches - initialProfileFetches, 1);
      expect(shared.fetches - initialSharedFetches, 1);
      expect(find.byType(CustomScrollView), findsOneWidget);
      expect(inside(main, _columns), findsOneWidget);
    },
  );
}

// Card padding is not part of the split ratio; measure the sliver that owns
// each card, immediately inside the cross-axis group.
double _columnWidth(
  WidgetTester tester,
  RenderSliverCrossAxisGroup group,
  Finder card,
) {
  RenderObject? column = tester.renderObject<RenderBox>(card);
  while (column != null && column.parent != group) {
    column = column.parent;
  }
  expect(column, isA<RenderSliver>(), reason: 'The card belongs to a column');
  final sliver = column! as RenderSliver;
  return sliver.geometry!.crossAxisExtent ?? sliver.constraints.crossAxisExtent;
}

Future<L10n> _openWireProfile(
  WidgetTester tester, {
  bool dark = false,
  Locale locale = const Locale('en'),
  Profile person = _person,
}) async {
  final sent = <WireSent>[];
  final profile = await tester.runAsync(() async {
    late ProfileViewCubit cubit;
    await withRemoteWire(
      {'UserFetchById': profileReachWire(person)},
      sent,
      (remote) async {
        final repository = ProfileRepository(remote);
        addTearDown(repository.dispose);
        cubit = createWireProfileCubit(person.id, repository);
        await cubit.stream
            .firstWhere((s) => s.hasLoadedIdentity)
            .timeout(_wireTimeout);
      },
      useSeedAuth: true,
      deferClose: addTearDown,
    );
    return cubit;
  });
  expect(
    sent
        .where((r) => r.operationName == 'UserFetchById')
        .map((r) => r.variables['id']),
    contains(person.id),
  );
  await _mount(
    tester,
    profile: profile!,
    shared: _SharedRequests(),
    locale: locale,
    dark: dark,
  );
  return lookupL10n(locale);
}

Future<void> _mount(
  WidgetTester tester, {
  required ProfileViewCubit profile,
  required _SharedRequests shared,
  Locale locale = const Locale('en'),
  bool dark = false,
}) async {
  final viewer = LoadedOwnProfile(const Profile(id: _viewerId));
  addTearDown(viewer.close);
  addTearDown(shared.close);
  GetIt.I.pushNewScope(
    init: (scope) => scope
      ..registerSingleton<ProfileCubit>(viewer)
      ..registerSingleton<MutualFriendsRepository>(_EmptyMutualTrust()),
  );
  addTearDown(GetIt.I.popScope);
  registerEmptyPeopleTags();
  await tester.pumpWidget(
    profileTestApp(
      viewer: viewer,
      locale: locale,
      dark: dark,
      home: wrapWithMockStackRouter(
        MultiBlocProvider(
          providers: [
            BlocProvider<ProfileViewCubit>.value(value: profile),
            BlocProvider<ProfileStatementsCubit>(create: (_) => NoStatements()),
            BlocProvider<ProfileSharedBeaconsCubit>.value(value: shared),
          ],
          child: ProfileViewScreen(id: _person.id),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

class _SharedRequests extends Cubit<ProfileSharedBeaconsState>
    implements ProfileSharedBeaconsCubit {
  _SharedRequests()
    : super(
        ProfileSharedBeaconsState(
          data: (
            forwarded: const [],
            coHelpOffered: [
              (
                beacon: Beacon(
                  id: 'Bshared000001',
                  title: _requestTitle,
                  author: const Profile(id: _viewerId, displayName: 'Viewer'),
                  createdAt: DateTime.utc(2026, 12, 17),
                  updatedAt: DateTime.utc(2026, 12, 17),
                ),
                targetOfferHelpMessage: '',
              ),
            ],
          ),
        ),
      );

  int fetches = 0;

  @override
  String get targetId => _person.id;

  @override
  Future<void> fetch({bool showLoading = true}) async {
    fetches++;
  }
}

class _RefreshCountingPerson extends LoadedOtherProfile {
  _RefreshCountingPerson(super.profile);

  int fetches = 0;

  @override
  Future<void> fetch({bool showLoading = true, bool showError = true}) async {
    fetches++;
  }
}

class _EmptyMutualTrust extends Fake implements MutualFriendsRepository {
  @override
  Future<List<Profile>> fetchMutualFriends(String userId) async => [];
}
