import 'package:auto_route/auto_route.dart';
import 'package:flutter/material.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/profile.dart';

import '../bloc/profile_cubit.dart';
import '../widget/profile_name_nudge.dart';
import '../widget/profile_app_bar.dart';
import '../widget/profile_body.dart';

@RoutePage()
class ProfileScreen extends StatefulWidget {
  const ProfileScreen({super.key});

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
            appBar: buildProfileAppBar(
              context,
              profile: profile,
              showTitle: _identityScrolledOff,
            ),
            body: SafeArea(
              child: TenturaSupportingPaneLayout(
                onRefresh: GetIt.I<ProfileCubit>().fetch,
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
                        child: ProfileNameNudge(profile: profile),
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
