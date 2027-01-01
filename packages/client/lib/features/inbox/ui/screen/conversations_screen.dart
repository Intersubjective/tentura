import 'dart:async';

import 'package:flutter/material.dart';

import 'package:tentura/app/router/root_router.dart';
import 'package:tentura/consts.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/home/ui/bloc/home_tab_reselect_cubit.dart';
import 'package:tentura/features/home/ui/widget/home_rail_layout.dart';
import 'package:tentura/features/home/ui/widget/own_paused_chip.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../widget/posts_tab_view.dart';

/// The viewer's Posts. Home keeps the feed mounted below each Post route.
@RoutePage()
class ConversationsScreen extends StatefulWidget {
  const ConversationsScreen({
    this.canCreatePost,
    super.key,
  });

  /// Whether the top bar offers starting a Post; defaults to [kPostsEnabled].
  final bool? canCreatePost;

  @override
  State<ConversationsScreen> createState() => _ConversationsScreenState();
}

class _ConversationsScreenState extends State<ConversationsScreen> {
  final _scrollController = ScrollController();

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  void _scrollToTop() {
    if (!_scrollController.hasClients) return;
    unawaited(
      _scrollController.animateTo(
        0,
        duration: const Duration(milliseconds: 250),
        curve: Curves.easeOut,
      ),
    );
  }

  @override
  Widget build(BuildContext context) =>
      BlocListener<HomeTabReselectCubit, HomeTabReselectState>(
        listenWhen: (prev, curr) =>
            prev.conversationsReselectCount != curr.conversationsReselectCount,
        listener: (_, _) => _scrollToTop(),
        child: TenturaReadingScope(child: LayoutBuilder(builder: _buildList)),
      );

  Widget _buildList(BuildContext context, BoxConstraints constraints) {
    final hasFilterPane = TenturaFilterPaneLayout.fits(
      context,
      constraints.maxWidth,
    );
    final scheme = Theme.of(context).colorScheme;
    final l10n = L10n.of(context)!;
    final canCreatePost = widget.canCreatePost ?? kPostsEnabled;
    return Scaffold(
      backgroundColor: scheme.surface,
      appBar: HomeRailLayout.usesExtendedRail(context)
          ? null
          : TenturaTopBar.of(
              context,
              title: const SizedBox.shrink(),
              tone: TenturaTopBarTone.primary,
              alignment: hasFilterPane
                  ? TenturaTopBarAlignment.besideFilterPane
                  : TenturaTopBarAlignment.content,
              actions: [
                if (canCreatePost)
                  IconButton(
                    icon: const Icon(Icons.edit_square),
                    tooltip: l10n.postsTabNewPost,
                    onPressed: () =>
                        context.read<ScreenCubit>().showPostCreate(),
                  ),
              ],
              account: OwnPausedChip.compactToolbar(context),
            ),
      body: SafeArea(
        minimum: TenturaFilterPaneLayout.screenPadding(
          context,
          besidePane: hasFilterPane,
        ),
        child: TenturaFilterPaneLayout(
          pane: hasFilterPane ? const PostsFilterPane() : null,
          content: PostsTabView(
            showHeader: !hasFilterPane,
            canCreatePost: canCreatePost,
            onCreatePost: () => context.read<ScreenCubit>().showPostCreate(),
            onOpenPost: (id) => context.router.push(PostViewRoute(id: id)),
            scrollController: _scrollController,
          ),
        ),
      ),
    );
  }
}
