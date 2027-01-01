import 'dart:async';

import 'package:auto_route/auto_route.dart';
import 'package:flutter/material.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/home/ui/widget/home_rail_layout.dart';
import 'package:tentura/features/profile_view/ui/bloc/profile_statements_cubit.dart';
import 'package:tentura/features/profile_view/ui/widget/profile_statements_sliver.dart';
import 'package:tentura/features/profile_view/ui/widget/write_statement_action.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/navigation/app_navigator.dart';
import 'package:tentura/ui/util/ui_utils.dart';

import '../bloc/profile_cubit.dart';
import '../widget/profile_name_nudge.dart';
import '../widget/profile_app_bar.dart';
import '../widget/profile_body.dart';

@RoutePage()
class ProfileScreen extends StatefulWidget implements AutoRouteWrapper {
  const ProfileScreen({
    this.statementsAction,
    this.statementDetailAction,
    super.key,
  });

  /// Added to the statement section.
  final Widget? statementsAction;

  /// Added to the detail of a statement.
  final Widget? statementDetailAction;

  @override
  Widget wrappedRoute(BuildContext context) => localScreenCubitScope(
    child: BlocSelector<ProfileCubit, ProfileState, String>(
      bloc: GetIt.I<ProfileCubit>(),
      selector: (state) => state.profile.id,
      // Keyed by account: nothing of the previous one outlives a switch.
      builder: (context, id) => BlocProvider(
        key: ValueKey(id),
        create: (_) => ProfileStatementsCubit(subjectId: id),
        child: this,
      ),
    ),
  );

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  final _identityKey = GlobalKey();
  bool _identityScrolledOff = false;

  @override
  Widget build(BuildContext context) =>
      BlocSelector<ProfileCubit, ProfileState, Profile>(
        bloc: GetIt.I<ProfileCubit>(),
        selector: (state) => state.profile,
        builder: (context, profile) => TenturaSupportingPaneScope(
          splitContentMaxWidth: TenturaSpacing.ownProfileContentMaxWidth,
          builder: (context) => Scaffold(
            appBar: HomeRailLayout.usesExtendedRail(context)
                ? null
                : buildProfileAppBar(
                    context,
                    profile: profile,
                    showTitle: _identityScrolledOff,
                  ),
            body: SafeArea(
              child: TenturaSupportingPaneLayout(
                onRefresh: () => Future.wait([
                  GetIt.I<ProfileCubit>().fetch(),
                  ?context.read<ProfileStatementsCubit?>()?.fetch(),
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
                header: SliverMainAxisGroup(
                  slivers: [
                    SliverPadding(
                      padding: context.tt.cardPadding,
                      sliver: SliverToBoxAdapter(
                        child: TenturaAnimatedHeight(
                          child: ProfileNameNudge(profile: profile),
                        ),
                      ),
                    ),
                    SliverPadding(
                      padding: context.tt.cardPadding,
                      sliver: ProfileBody(
                        key: Key('ProfileBody:${profile.id}'),
                        profile: profile,
                        profileCubit: GetIt.I<ProfileCubit>(),
                        part: ProfileBodyPart.hero,
                        identityKey: _identityKey,
                      ),
                    ),
                  ],
                ),
                primarySlivers: [
                  SliverPadding(
                    padding: context.tt.cardPadding,
                    sliver: ProfileBody(
                      key: Key('ProfileBody.availability:${profile.id}'),
                      profile: profile,
                      profileCubit: GetIt.I<ProfileCubit>(),
                      part: ProfileBodyPart.availability,
                    ),
                  ),
                  // Provided by the route, like the screen's other state.
                  if (context.read<ProfileStatementsCubit?>() != null)
                    ProfileStatementsSliver(
                      viewerId: profile.id,
                      actions: [
                        ?widget.statementsAction,
                        const WriteStatementAction(),
                        TenturaTextAction(
                          label: L10n.of(context)!.statementsManage,
                          flushStart: true,
                          inActionRow: true,
                          onPressed: () => unawaited(
                            GetIt.I<AppNavigator>().openStatements(),
                          ),
                        ),
                      ],
                      detailAction: widget.statementDetailAction,
                    ),
                ],
                supportingSlivers: [
                  SliverPadding(
                    padding: context.tt.cardPadding,
                    sliver: ProfileBody(
                      key: Key('ProfileBody.menus:${profile.id}'),
                      profile: profile,
                      profileCubit: GetIt.I<ProfileCubit>(),
                      part: ProfileBodyPart.menus,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
}
