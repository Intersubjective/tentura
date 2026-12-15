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

import '../../domain/entity/post_summary.dart';
import '../bloc/posts_cubit.dart';
import 'post_conversation_row.dart';

String postsFilterLabel(L10n l10n, PostsFilter filter) => switch (filter) {
  PostsFilter.active => l10n.postsFilterActive,
  PostsFilter.authored => l10n.postsFilterAuthored,
  PostsFilter.drafts => l10n.postsFilterDrafts,
  PostsFilter.archived => l10n.postsTabArchive,
};

/// The scrollable Posts heading, filters, and feed.
class PostsTabView extends StatefulWidget {
  const PostsTabView({
    this.canCreatePost = kPostsEnabled,
    this.onCreatePost,
    this.onOpenPost,
    this.onOpenPostParticipants,
    this.scrollController,
    super.key,
  });

  /// Whether the empty state offers «Новый пост» (a new Post).
  final bool canCreatePost;

  final VoidCallback? onCreatePost;

  /// Opens a Post; null pushes its route. Inbox's list-detail passes one that
  /// shows the Post beside this list.
  final ValueChanged<String>? onOpenPost;

  /// Opens «О посте» at participants for the given post id (#899).
  final ValueChanged<String>? onOpenPostParticipants;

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

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    return BlocBuilder<PostsCubit, PostsState>(
      builder: (context, state) {
        final loadError = state.loadError;
        if (loadError != null) {
          return ScreenLoadErrorPanel(
            details: describeScreenLoadError(error: loadError, l10n: l10n),
            onRetry: () => unawaited(context.read<PostsCubit>().fetch()),
          );
        }
        if (!state.loaded) {
          return const Center(child: TenturaCircularProgress());
        }
        final posts = state.visiblePosts;
        final summary = switch (state.filter) {
          PostsFilter.active => l10n.postsSummaryActive(posts.length),
          PostsFilter.authored => l10n.postsSummaryMine(posts.length),
          PostsFilter.drafts => l10n.postsSummaryDrafts(posts.length),
          PostsFilter.archived => l10n.postsSummaryArchived,
        };
        final cubit = context.read<PostsCubit>();
        final showDraftsShortcut =
            state.filter == PostsFilter.active && state.drafts.isNotEmpty;
        final now = state.now ?? DateTime.now();
        final selectedId = TenturaListDetailSelection.of(context);
        final onOpenPost = widget.onOpenPost;
        final onOpenPostParticipants = widget.onOpenPostParticipants;
        Widget row(PostSummary post) => PostConversationRow(
          key: ValueKey(post.id),
          post: post,
          now: now,
          selected: post.id == selectedId,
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
          onOpenParticipants: onOpenPostParticipants == null
              ? null
              : () => onOpenPostParticipants(post.id),
        );
        return CustomScrollView(
          controller: widget.scrollController,
          slivers: [
            TenturaPageTitle.sliver(
              title: l10n.activityTabConversations,
              subtitle: summary,
            ),
            SliverPadding(
              padding: EdgeInsetsDirectional.only(bottom: context.tt.tightGap),
              sliver: SliverToBoxAdapter(
                child: _filters.build(
                  context,
                  items: [
                    for (final filter in PostsFilter.values)
                      (
                        value: filter,
                        label: postsFilterLabel(l10n, filter),
                        count: filter == PostsFilter.drafts
                            ? state.drafts.length
                            : 0,
                      ),
                  ],
                  selected: state.filter,
                  onSelected: cubit.setFilter,
                ),
              ),
            ),
            if (posts.isEmpty)
              SliverFillRemaining(
                hasScrollBody: false,
                child: TenturaEmptyState(
                  icon: Icons.forum_outlined,
                  title: l10n.postsTabEmpty,
                  actionLabel: showDraftsShortcut
                      ? l10n.myWorkEmptyDraftsShortcut(state.drafts.length)
                      : widget.canCreatePost
                      ? l10n.postsTabNewPost
                      : null,
                  onAction: showDraftsShortcut
                      ? () => cubit.setFilter(PostsFilter.drafts)
                      : widget.canCreatePost
                      ? widget.onCreatePost
                      : null,
                ),
              )
            else
              SliverList.list(children: [for (final post in posts) row(post)]),
          ],
        );
      },
    );
  }
}
