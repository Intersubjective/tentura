import 'package:flutter/material.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/ui/util/ui_utils.dart';

import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/features/profile/ui/widget/profile_unavailable.dart';
import 'package:tentura/app/router/root_router.dart';
import 'package:tentura/consts.dart';
import 'package:tentura/features/friends/ui/widget/people_list_pane.dart';
import 'package:tentura/features/home/ui/widget/home_rail_frame.dart';

import '../bloc/profile_shared_beacons_cubit.dart';
import '../bloc/profile_statements_cubit.dart';
import '../bloc/profile_view_cubit.dart';
import '../widget/blocked_profile_view_body.dart';
import '../widget/profile_shared_beacons_sliver.dart';
import '../widget/profile_statements_sliver.dart';
import '../widget/profile_view_app_bar.dart';
import '../widget/profile_view_body.dart';
import '../widget/write_statement_action.dart';

@RoutePage()
class ProfileViewScreen extends StatefulWidget implements AutoRouteWrapper {
  const ProfileViewScreen({
    @PathParam('id') this.id = '',
    @QueryParam(kQueryProfileEntry) this.entry,
    this.statementsAction,
    this.statementDetailAction,
    super.key,
  });

  final String id;

  /// [kProfileEntryPeople] when opened from My people: a wide window then
  /// shows the people list beside the profile.
  final String? entry;

  /// Added to the statement section.
  final Widget? statementsAction;

  /// Added to the detail of a statement.
  final Widget? statementDetailAction;

  @override
  Widget wrappedRoute(BuildContext context) => localScreenCubitScope(
    child: MultiBlocProvider(
      providers: [
        BlocProvider(
          create: (_) => ProfileViewCubit(id: id),
        ),
        BlocProvider(
          create: (_) => ProfileSharedBeaconsCubit(
            meId: GetIt.I<ProfileCubit>().state.profile.id,
            targetId: id,
          ),
        ),
        BlocProvider(
          create: (_) => ProfileStatementsCubit(subjectId: id),
        ),
      ],
      child: this,
    ),
  );

  @override
  State<ProfileViewScreen> createState() => _ProfileViewScreenState();
}

class _ProfileViewScreenState extends State<ProfileViewScreen> {
  // The rail appears around the page at regular widths. Keep the mounted scroll view.
  final _pageKey = GlobalKey();
  final _identityKey = GlobalKey();

  /// Keeps a note draft when a resize moves the card between the columns.
  final _onlyForYouKey = GlobalKey();
  bool _identityScrolledOff = false;

  @override
  Widget build(BuildContext context) => HomeRailFrame(
    selectedTab: HomeTab.network,
    // Material 3 list-detail: opened from My people, a wide window keeps
    // the people list beside the profile; the profile keeps its own URL.
    child: LayoutBuilder(
      key: _pageKey,
      builder: (context, constraints) {
        final showPeople =
            widget.entry == kProfileEntryPeople &&
            TenturaListDetailLayout.fits(constraints);
        return TenturaListDetailLayout(
          roomyListPaneWidth: TenturaSpacing.peopleListPaneWidth,
          list: showPeople
              ? TenturaListDetailSelection(
                  selectedId: widget.id,
                  child: const PeopleListPane(),
                )
              : null,
          detail: _detail(showBack: !showPeople),
        );
      },
    ),
  );

  Widget _detail({required bool showBack}) => TenturaSupportingPaneScope(
    builder: (context) => Scaffold(
      appBar: buildProfileViewAppBar(
        context,
        showTitle: _identityScrolledOff,
        showBack: showBack,
      ),
      body: BlocBuilder<ProfileViewCubit, ProfileViewState>(
        buildWhen: (previous, current) =>
            previous.blockedProfile != current.blockedProfile ||
            previous.hasLoadedIdentity != current.hasLoadedIdentity ||
            previous.loadError != current.loadError,
        builder: (context, state) {
          if (state.isBlockedFallback) {
            return TenturaContentColumn(
              child: CustomScrollView(
                slivers: [
                  SliverPadding(
                    padding: EdgeInsets.symmetric(
                      // Screen gutter, like every other page (#210).
                      horizontal: context.tt.screenHPadding,
                      vertical: context.tt.cardGap,
                    ),
                    sliver: BlockedProfileViewBody(
                      profile: state.blockedProfile!,
                    ),
                  ),
                ],
              ),
            );
          }
          if (!state.hasLoadedIdentity) {
            final error = state.loadError;
            if (error == null) return const SizedBox.shrink();
            return buildProfileUnavailable(
              context,
              error: error,
              onRetry: context.read<ProfileViewCubit>().fetch,
            );
          }
          final sectionPadding = EdgeInsets.symmetric(
            horizontal: context.tt.screenHPadding,
            vertical: context.tt.sectionGap / 2,
          );
          final onlyForYou = SliverPadding(
            key: _onlyForYouKey,
            padding: sectionPadding,
            sliver: const ProfileViewBody(
              part: ProfileViewBodyPart.onlyForYou,
            ),
          );
          // Material 3 supporting pane: who they are and what you can do
          // with them beside your shared network with them.
          return LayoutBuilder(
            builder: (context, constraints) {
              final split = tenturaSharedPanesFit(
                context,
                constraints.maxWidth,
              );
              return TenturaSupportingPaneLayout(
                onRefresh: () => Future.wait([
                  context.read<ProfileViewCubit>().fetch(),
                  context.read<ProfileSharedBeaconsCubit>().fetch(),
                  context.read<ProfileStatementsCubit>().fetch(),
                ]),
                wrapPrimaryScroll: (scroll) => TenturaPageTitle.watchScroll(
                  context,
                  titleKey: _identityKey,
                  onScrolledOff: (scrolled) {
                    if (scrolled != _identityScrolledOff) {
                      setState(() => _identityScrolledOff = scrolled);
                    }
                  },
                  child: scroll,
                ),
                header: SliverPadding(
                  padding: sectionPadding,
                  sliver: ProfileViewBody(
                    part: ProfileViewBodyPart.hero,
                    identityKey: _identityKey,
                  ),
                ),
                primarySlivers: [
                  SliverPadding(
                    padding: sectionPadding,
                    sliver: const ProfileViewBody(
                      part: ProfileViewBodyPart.relationship,
                    ),
                  ),
                  if (!split) onlyForYou,
                  ProfileStatementsSliver(
                    viewerId: context.read<ProfileCubit>().state.profile.id,
                    actions: [
                      ?widget.statementsAction,
                      BlocSelector<ProfileViewCubit, ProfileViewState, Profile>(
                        selector: (state) => state.profile,
                        builder: (context, profile) => WriteStatementAction(
                          subject:
                              profile.id ==
                                  context.read<ProfileCubit>().state.profile.id
                              ? null
                              : profile,
                        ),
                      ),
                    ],
                    detailAction: widget.statementDetailAction,
                  ),
                  const ProfileSharedBeaconsSliver(),
                ],
                supportingSlivers: [
                  if (split) onlyForYou,
                  SliverPadding(
                    padding: sectionPadding,
                    sliver: const ProfileViewBody(
                      part: ProfileViewBodyPart.supporting,
                    ),
                  ),
                ],
              );
            },
          );
        },
      ),
    ),
  );
}
