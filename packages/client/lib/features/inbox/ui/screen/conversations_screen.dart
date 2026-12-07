import 'dart:async';

import 'package:flutter/material.dart';

import 'package:tentura/app/router/root_router.dart';
import 'package:tentura/consts.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/home/ui/bloc/home_tab_reselect_cubit.dart';
import 'package:tentura/features/home/ui/widget/home_account_avatar_button.dart';
import 'package:tentura/features/post_view/ui/screen/post_view_scope.dart';
import 'package:tentura/features/post_view/ui/util/post_participants_sheet_request.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/widget/show_anchored_popup_menu.dart';

import '../bloc/posts_cubit.dart';
import '../widget/posts_tab_view.dart';

/// Conversations: the viewer's Posts, a Home destination of its own.
///
/// Material 3 list-detail: with room, the list sits in a 440 dp pane and the
/// chosen Post's chat opens beside it (Home's rail, the list, the chat);
/// narrower, a Post is pushed full screen. [PostsCubit] comes from Home's
/// shell, which keeps the Conversations nav dot current.
@RoutePage()
class ConversationsScreen extends StatefulWidget {
  const ConversationsScreen({
    this.canCreatePost,
    @visibleForTesting this.postPaneBuilder,
    super.key,
  });

  /// Whether the top bar offers starting a Post; defaults to [kPostsEnabled].
  final bool? canCreatePost;

  /// Builds the chat pane for a Post; defaults to [PostViewScope].
  final Widget Function(String postId, VoidCallback onClose)? postPaneBuilder;

  @override
  State<ConversationsScreen> createState() => _ConversationsScreenState();
}

class _ConversationsScreenState extends State<ConversationsScreen> {
  final _scrollController = ScrollController();
  final _pageTitleKey = GlobalKey();
  var _titleScrolledOff = false;

  /// The Post open in the chat pane beside the list (wide windows only).
  ({String postId, ({String id, Object token})? messageLink})? _selection;
  late final VoidCallback _unregisterPane;

  /// Whether the last layout had room for the list and the chat side by side.
  var _canSplit = false;

  /// Keeps the list's state (scroll) when the chat pane opens or closes.
  final _listKey = GlobalKey(debugLabel: 'conversations-list');

  @override
  void initState() {
    super.initState();
    _unregisterPane = context
        .read<HomeTabReselectCubit>()
        .registerConversationPane(_openMessageInPane);
  }

  @override
  void dispose() {
    _unregisterPane();
    _scrollController.dispose();
    super.dispose();
  }

  void _openPost(String id) {
    if (_canSplit) {
      setState(() => _selection = (postId: id, messageLink: null));
    } else {
      context.router.push(PostViewRoute(id: id));
    }
  }

  bool _openMessageInPane(String postId, String messageId) {
    if (!_canSplit || _selection?.postId != postId) return false;
    setState(
      () => _selection = (
        postId: postId,
        messageLink: (id: messageId, token: Object()),
      ),
    );
    return true;
  }

  void _openPostParticipants(String id) {
    PostParticipantsSheetRequest.instance.pending = id;
    _openPost(id);
  }

  void _closePost() {
    if (_selection == null || !mounted) return;
    setState(() => _selection = null);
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
        child: _SelectedPostPruner(
          selectedPostId: _selection?.postId,
          onGone: _closePost,
          child: LayoutBuilder(
            builder: (context, constraints) {
              _canSplit =
                  constraints.maxWidth >=
                  TenturaSpacing.listPaneWidth +
                      TenturaSpacing.supportingPrimaryMinWidth;
              final selection = _canSplit ? _selection : null;
              final list = KeyedSubtree(
                key: _listKey,
                child: TenturaListDetailSelection(
                  selectedId: selection?.postId ?? '',
                  child: _buildList(context, split: _canSplit),
                ),
              );
              if (!_canSplit) return list;
              return Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SizedBox(
                    key: TenturaListDetailLayout.listPaneKey,
                    width: TenturaSpacing.listPaneWidth,
                    child: list,
                  ),
                  const TenturaVerticalHairline(),
                  Expanded(
                    child: selection == null
                        ? const _NoConversationPane()
                        : _buildPostPane(context, selection),
                  ),
                ],
              );
            },
          ),
        ),
      );

  /// The chat starts at the list's edge rather than floating mid-pane.
  Widget _buildPostPane(
    BuildContext context,
    ({String postId, ({String id, Object token})? messageLink}) selection,
  ) => TenturaChatColumnScope(
    alignment: AlignmentDirectional.topStart,
    child:
        widget.postPaneBuilder?.call(selection.postId, _closePost) ??
        PostViewScope(
          id: selection.postId,
          myProfile: context.read<ProfileCubit>().state.profile,
          onClose: _closePost,
          messageId: selection.messageLink?.id,
          messageLinkToken: selection.messageLink?.token,
        ),
  );

  Future<void> _showFilterMenu(BuildContext context, L10n l10n) async {
    final selected = await showAnchoredPopupMenu<PostsFilter>(
      anchorContext: context,
      items: [
        for (final filter in PostsFilter.values)
          PopupMenuItem(
            value: filter,
            child: Text(postsFilterLabel(l10n, filter)),
          ),
      ],
    );
    if (selected != null && context.mounted) {
      context.read<PostsCubit>().setFilter(selected);
    }
  }

  Widget _buildList(BuildContext context, {required bool split}) {
    final scheme = Theme.of(context).colorScheme;
    final l10n = L10n.of(context)!;
    final canCreatePost = widget.canCreatePost ?? kPostsEnabled;
    return Scaffold(
      backgroundColor: scheme.surface,
      appBar: TenturaTopBar.of(
        context,
        tone: TenturaTopBarTone.primary,
        alignment: !split && context.windowClass == WindowClass.expanded
            ? TenturaTopBarAlignment.fullWidth
            : TenturaTopBarAlignment.content,
        title: BlocSelector<PostsCubit, PostsState, PostsFilter>(
          selector: (state) => state.filter,
          builder: (context, filter) => TenturaTitleFilterControls(
            title: l10n.activityTabConversations,
            showTitle: _titleScrolledOff,
            filterLabel: postsFilterLabel(l10n, filter),
            filterTooltip: l10n.myWorkFilterMenuTooltip,
            onFilterPressed: () => unawaited(_showFilterMenu(context, l10n)),
          ),
        ),
        actions: [
          if (canCreatePost)
            IconButton(
              icon: const Icon(Icons.add),
              tooltip: l10n.postsTabNewPost,
              onPressed: () => context.read<ScreenCubit>().showPostCreate(),
            ),
        ],
        account: homeTopBarAccount(context),
      ),
      body: SafeArea(
        minimum: EdgeInsets.symmetric(horizontal: context.tt.screenHPadding),
        child: TenturaContentColumn(
          child: TenturaPageTitle.watchScroll(
            context,
            titleKey: _pageTitleKey,
            onScrolledOff: (scrolled) {
              if (scrolled != _titleScrolledOff) {
                setState(() => _titleScrolledOff = scrolled);
              }
            },
            child: PostsTabView(
              canCreatePost: canCreatePost,
              onCreatePost: () => context.read<ScreenCubit>().showPostCreate(),
              onOpenPost: _openPost,
              onOpenPostParticipants: _openPostParticipants,
              scrollController: _scrollController,
              pageTitle: TenturaPageTitle(
                key: _pageTitleKey,
                title: l10n.activityTabConversations,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Clears the pane when its Post disappears from the list.
class _SelectedPostPruner extends StatefulWidget {
  const _SelectedPostPruner({
    required this.selectedPostId,
    required this.onGone,
    required this.child,
  });

  final String? selectedPostId;
  final VoidCallback onGone;
  final Widget child;

  @override
  State<_SelectedPostPruner> createState() => _SelectedPostPrunerState();
}

class _SelectedPostPrunerState extends State<_SelectedPostPruner> {
  bool _isListed(PostsState state, String id) => [
    ...state.pinned,
    ...state.active,
    ...state.archive,
    ...state.drafts,
  ].any((post) => post.id == id);

  void _prune(PostsState state) {
    final id = widget.selectedPostId;
    if (id == null || _isListed(state, id)) return;
    widget.onGone();
  }

  @override
  Widget build(BuildContext context) => BlocListener<PostsCubit, PostsState>(
    listenWhen: (_, curr) => curr.loaded,
    listener: (_, state) => _prune(state),
    child: widget.child,
  );
}

/// The chat pane before a conversation is chosen.
class _NoConversationPane extends StatelessWidget {
  const _NoConversationPane();

  @override
  Widget build(BuildContext context) => Scaffold(
    body: TenturaEmptyState(
      icon: Icons.forum_outlined,
      title: L10n.of(context)!.postsTabSelectConversation,
    ),
  );
}
