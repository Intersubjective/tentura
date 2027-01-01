import 'dart:async';

import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';

import 'package:tentura/consts.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon_kind.dart';
import 'package:tentura/features/beacon/data/repository/beacon_repository.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/effect/ui_effect.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/navigation/app_navigator.dart';
import 'package:tentura/ui/widget/screen_load_error_panel.dart';
import 'package:tentura/ui/widget/shell_banner_slot.dart';

import '../../domain/entity/post_summary.dart';
import '../bloc/posts_cubit.dart';
import 'post_feed_card.dart';

List<TenturaFilterChipItem<PostsFilter>> _postsFilterItems(
  L10n l10n,
  PostsState state,
) => [
  for (final filter in PostsFilter.values)
    (
      value: filter,
      label: postsFilterLabel(l10n, filter),
      count: filter == PostsFilter.drafts ? state.drafts.length : 0,
    ),
];

/// The heading and filters of Posts beside the feed on a wide window.
class PostsFilterPane extends StatelessWidget {
  const PostsFilterPane({super.key});

  static const paneKey = Key('posts-filter-pane');

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    return BlocBuilder<PostsCubit, PostsState>(
      builder: (context, state) => TenturaFilterPane<PostsFilter>(
        key: paneKey,
        panePageTitle: true,
        title: l10n.activityTabConversations,
        subtitle: state.loaded && state.loadError == null
            ? _postsSummary(l10n, state.filter, state.visiblePosts.length)
            : null,
        otherSubtitles: [
          for (final filter in PostsFilter.values)
            _postsSummary(l10n, filter, 99),
        ],
        groups: [(label: null, items: _postsFilterItems(l10n, state))],
        selected: state.filter,
        onSelected: context.read<PostsCubit>().setFilter,
      ),
    );
  }
}

String postsFilterLabel(L10n l10n, PostsFilter filter) => switch (filter) {
  PostsFilter.active => l10n.postsFilterActive,
  PostsFilter.authored => l10n.postsFilterAuthored,
  PostsFilter.drafts => l10n.postsFilterDrafts,
  PostsFilter.archived => l10n.postsTabArchive,
};

String _postsSummary(L10n l10n, PostsFilter filter, int count) =>
    switch (filter) {
      PostsFilter.active => l10n.postsSummaryActive(count),
      PostsFilter.authored => l10n.postsSummaryMine(count),
      PostsFilter.drafts => l10n.postsSummaryDrafts(count),
      PostsFilter.archived => l10n.postsSummaryArchived,
    };

/// The scrollable Posts heading, filters, and feed.
class PostsTabView extends StatefulWidget {
  const PostsTabView({
    this.canCreatePost = kPostsEnabled,
    this.onCreatePost,
    this.onOpenPost,
    this.scrollController,
    this.showHeader = true,
    super.key,
  });

  /// False beside [PostsFilterPane], which has the title and the filters.
  final bool showHeader;

  /// Whether the empty state offers «Новый пост» (a new Post).
  final bool canCreatePost;

  final VoidCallback? onCreatePost;

  /// Opens a Post; defaults to the app navigator.
  final ValueChanged<String>? onOpenPost;

  final ScrollController? scrollController;

  @override
  State<PostsTabView> createState() => _PostsTabViewState();
}

class _PostsTabViewState extends State<PostsTabView> {
  final _filters = TenturaFilterChipRow<PostsFilter>();

  Future<void> _deleteDraft(BuildContext context, String id) async {
    final l10n = L10n.of(context)!;
    final confirmed = await TenturaConfirmDialog.show(
      context: context,
      title: l10n.postCreateDiscardTitle,
      content: l10n.postCreateDiscardBody,
      confirmLabel: l10n.postCreateDiscardConfirm,
      cancelLabel: l10n.buttonCancel,
    );
    if (confirmed != true || !context.mounted) return;
    try {
      await GetIt.I<BeaconRepository>().delete(id);
      if (context.mounted) await context.read<PostsCubit>().fetch();
    } catch (error) {
      if (context.mounted) {
        context.read<ScreenCubit>().effects.emit(ShowError(error));
      }
    }
  }

  Widget _emptyState(L10n l10n, PostsCubit cubit, PostsState state) {
    final (title, body) = switch (state.filter) {
      PostsFilter.active => (
        l10n.postsEmptyActiveTitle,
        l10n.postsEmptyActiveBody,
      ),
      PostsFilter.authored => (l10n.postsEmptyMineTitle, null),
      PostsFilter.drafts => (
        l10n.postsEmptyDraftsTitle,
        l10n.postsEmptyDraftsBody,
      ),
      PostsFilter.archived => (
        l10n.postsEmptyArchivedTitle,
        l10n.postsEmptyArchivedBody,
      ),
    };
    final showDraftsShortcut =
        state.filter == PostsFilter.active && state.drafts.isNotEmpty;
    final canCreate =
        widget.canCreatePost &&
        (state.filter == PostsFilter.active ||
            state.filter == PostsFilter.authored);
    return TenturaEmptyState(
      icon: Icons.forum_outlined,
      title: title,
      body: body,
      actionLabel: canCreate ? l10n.postsTabNewPost : null,
      onAction: canCreate ? widget.onCreatePost : null,
      secondaryActionLabel: showDraftsShortcut
          ? l10n.myWorkEmptyDraftsShortcut(state.drafts.length)
          : null,
      onSecondaryAction: showDraftsShortcut
          ? () => cubit.setFilter(PostsFilter.drafts)
          : null,
      footer: state.filter == PostsFilter.active
          ? const ShellBannerSlot()
          : null,
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    return BlocBuilder<PostsCubit, PostsState>(
      builder: (context, state) {
        final loadError = state.loadError;
        if (!state.loaded && loadError == null) {
          return const Center(child: TenturaCircularProgress());
        }
        final posts = state.visiblePosts;
        final cubit = context.read<PostsCubit>();
        final now = state.now ?? DateTime.now();
        final onOpenPost = widget.onOpenPost;
        Widget row(PostSummary post) => PostFeedCard(
          key: ValueKey(post.id),
          post: post,
          now: now,
          showOwnership: state.filter != PostsFilter.authored,
          onOpen: () => post.isDraft
              ? GetIt.I<AppNavigator>().createPost(draftId: post.id)
              : onOpenPost == null
              ? GetIt.I<AppNavigator>().openBeacon(
                  post.id,
                  kind: BeaconKind.post,
                )
              : onOpenPost(post.id),
          onDeleteDraft: post.isDraft
              ? () => _deleteDraft(context, post.id)
              : null,
        );
        return CustomScrollView(
          controller: widget.scrollController,
          slivers: [
            if (widget.showHeader) ...[
              TenturaPageTitle.sliver(
                title: l10n.activityTabConversations,
                subtitle: loadError == null
                    ? _postsSummary(l10n, state.filter, posts.length)
                    : null,
              ),
              SliverPadding(
                padding: EdgeInsetsDirectional.only(
                  bottom: context.tt.tightGap,
                ),
                sliver: SliverToBoxAdapter(
                  child: _filters.build(
                    context,
                    fadeKeyPrefix: 'posts.filters',
                    items: _postsFilterItems(l10n, state),
                    selected: state.filter,
                    onSelected: cubit.setFilter,
                  ),
                ),
              ),
            ] else
              const SliverToBoxAdapter(
                child: SizedBox(height: TenturaSpacing.topBarToTitle),
              ),
            if (loadError != null)
              SliverFillRemaining(
                hasScrollBody: false,
                child: ScreenLoadErrorPanel(
                  details: describeScreenLoadError(
                    error: loadError,
                    l10n: l10n,
                  ),
                  onRetry: () => unawaited(context.read<PostsCubit>().fetch()),
                ),
              )
            else if (posts.isEmpty)
              SliverFillRemaining(
                hasScrollBody: false,
                child: _emptyState(l10n, cubit, state),
              )
            else
              SliverList.separated(
                itemCount: posts.length,
                itemBuilder: (_, index) => row(posts[index]),
                separatorBuilder: (context, _) =>
                    SizedBox(height: context.tt.cardGap),
              ),
          ],
        );
      },
    );
  }
}
