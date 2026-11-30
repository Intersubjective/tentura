import 'package:auto_route/auto_route.dart';
import 'package:flutter/material.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/phantoms/ui/widget/joiner_review_entry_scope.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../bloc/profile_cubit.dart';
import '../widget/profile_name_nudge.dart';
import '../widget/profile_app_bar.dart';
import '../widget/profile_body.dart';

@RoutePage()
class ProfileScreen extends StatelessWidget {
  const ProfileScreen({super.key});

  @override
  Widget build(BuildContext context) =>
      BlocSelector<ProfileCubit, ProfileState, Profile>(
        bloc: GetIt.I<ProfileCubit>(),
        selector: (state) => state.profile,
        builder: (context, profile) => TenturaSupportingPaneScope(
          builder: (context) => Scaffold(
            appBar: buildProfileAppBar(context, profile: profile),
            body: SafeArea(
              minimum: EdgeInsets.symmetric(
                horizontal: context.tt.screenHPadding,
              ),
              // Material 3 supporting pane: identity beside its navigation on
              // a wide window, one column otherwise.
              child: TenturaSupportingPaneLayout(
                onRefresh: GetIt.I<ProfileCubit>().fetch,
                primarySlivers: [
                  if (JoinerReviewEntryScope.openReviewOf(context)
                      case final openReview?)
                    SliverPadding(
                      padding: context.tt.cardPadding,
                      sliver: SliverToBoxAdapter(
                        child: TenturaMenuTile(
                          key: const ValueKey('pending-joiner-review-entry'),
                          icon: Icons.person_search_outlined,
                          title: L10n.of(context)!.joinerReviewOpen,
                          onTap: openReview,
                        ),
                      ),
                    ),
                  SliverPadding(
                    padding: context.tt.cardPadding,
                    sliver: SliverToBoxAdapter(
                      child: ProfileNameNudge(profile: profile),
                    ),
                  ),
                  SliverPadding(
                    padding: context.tt.cardPadding,
                    sliver: ProfileBody(
                      key: Key('ProfileBody:${profile.id}'),
                      profile: profile,
                      profileCubit: GetIt.I<ProfileCubit>(),
                      part: ProfileBodyPart.identity,
                    ),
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
