import 'dart:ui' show SemanticsAction, Tristate;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'package:tentura/consts.dart';
import 'package:tentura/data/service/remote_api_service.dart';
import 'package:tentura/domain/entity/image_entity.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/util/display_name_prompt.dart';
import 'package:tentura/features/home/ui/widget/account_nav_bar_avatar.dart';
import 'package:tentura/features/home/ui/widget/home_bottom_navigation_bar.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/features/profile/ui/screen/profile_screen.dart';
import 'package:tentura/features/profile_view/domain/use_case/profile_statements_case.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../support/no_profile_statements.dart';
import '../../support/remote_wire_harness.dart';
import '../../support/profile_screen_harness.dart';
import '../../support/profile_navigation_finders.dart';
import '../beacon_create/fake_beacon_ports.dart' show kTinyPng;
import 'home_cold_deep_link_tab_traversal_test.dart'
    show startProfileAndNetworkHome;
import 'ui/rail_expectations.dart';

class _SwitchingProfile extends LoadedOwnProfile {
  _SwitchingProfile(super.profile);

  void switchAccount(Profile profile) => emit(ProfileState(profile: profile));
}

void main() {
  const ru = Locale('ru');
  setUp(
    () => setNewMemberDisplayNameLabel(lookupL10n(ru).newMemberDisplayName),
  );
  tearDown(() => setNewMemberDisplayNameLabel(kNewMemberDisplayName));
  for (final size in const [Size(375, 667), regularWindow, expandedWindow]) {
    testWidgets(
      'Profile destination replaces the previous account photo with localized initials at $size',
      (tester) async {
        useProfileViewport(tester, size);
        const first = Profile(
          id: 'Ufirst000001',
          displayName: 'Олег Петров',
          image: ImageEntity(id: 'old-photo'),
        );
        final viewer = _SwitchingProfile(first);
        await tester.runAsync(
          () => withRemoteWire(
            const {},
            [],
            (remote) async {
              GetIt.I
                ..registerSingleton<RemoteApiService>(remote)
                ..registerSingleton<ProfileCubit>(viewer)
                ..registerSingleton<ProfileStatementsCase>(
                  noProfileStatements(),
                );
              addTearDown(viewer.close);
              await startProfileAndNetworkHome(
                tester,
                path: kPathMyWork,
                locale: ru,
              );
              final nav = size.width < 600
                  ? find.byType(HomeBottomNavigationBar)
                  : rail;
              final label = profileDestination(tester, nav);
              Finder avatarInDestination() {
                final button = find
                    .ancestor(
                      of: profileDestination(tester, nav),
                      matching: find.bySubtype<InkResponse>(),
                    )
                    .first;
                return inside(button, find.byType(AccountNavBarAvatar));
              }

              expect(label, findsOneWidget);
              final avatar = avatarInDestination();
              expect(avatar, findsOneWidget);
              final painted = inside(
                avatar,
                find.byWidgetPredicate((w) => w is RawImage && w.image != null),
              );
              for (var i = 0; i < 20 && painted.evaluate().isEmpty; i++) {
                await Future<void>.delayed(const Duration(milliseconds: 15));
                await tester.pump(const Duration(milliseconds: 50));
              }
              expect(painted, findsOneWidget);
              final node = tester.getSemantics(label);
              final flags = node.getSemanticsData().flagsCollection;
              expect(flags.isButton, isTrue);
              expect(flags.isSelected, Tristate.isFalse);
              expect(
                node.getSemanticsData().hasAction(SemanticsAction.tap),
                isTrue,
              );
              expect(node.label, startsWith('Профиль'));
              expect(node.label, isNot(contains(first.shownName)));
              await tester.tap(label.hitTestable());
              await tester.pumpAndSettle();
              final profile = find.byType(ProfileScreen);
              expect(
                inside(profile, find.text(first.shownName)),
                findsOneWidget,
              );

              viewer.switchAccount(
                const Profile(id: 'Usecond00001', displayName: 'New member'),
              );
              await tester.pumpAndSettle();
              final updatedAvatar = avatarInDestination();
              expect(inside(updatedAvatar, find.byType(Image)), findsNothing);
              expect(inside(updatedAvatar, find.text('НУ')), findsOneWidget);
              expect(inside(updatedAvatar, find.text('NM')), findsNothing);
              expect(
                inside(profile, find.text('Новый участник')),
                findsWidgets,
              );
              expect(find.text(first.shownName), findsNothing);
              final spoken = tester.semantics
                  .simulatedAccessibilityTraversal()
                  .map((node) => node.getSemanticsData())
                  .expand(
                    (data) => [data.label, data.tooltip, data.value, data.hint],
                  )
                  .join('\n');
              expect(spoken, isNot(contains('New member')));
              expect(spoken, isNot(contains(first.shownName)));
              final selected = tester
                  .getSemantics(profileDestination(tester, nav))
                  .getSemanticsData();
              expect(selected.label.split('\n'), contains('Профиль'));
              expect(
                selected.label.split('\n'),
                isNot(contains('НУ')),
                reason: 'The decoration is not part of the button name.',
              );
              expect(selected.flagsCollection.isSelected, Tristate.isTrue);
              expect(
                inside(nav, find.byType(AccountNavBarAvatar)),
                findsOneWidget,
              );
              expect(tester.takeException(), isNull);
            },
            downloadFor: (uri) async {
              expect(uri.path, contains('old-photo'));
              return http.Response.bytes(kTinyPng, 200);
            },
          ),
        );
      },
    );
  }
}
