import 'dart:async';

import 'package:flutter/material.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';
import 'package:tentura/data/repository/clipboard_image_repository.dart';
import 'package:tentura/ui/navigation/app_navigator.dart';
import 'package:tentura/ui/util/code_unit_length_formatter.dart';
import 'package:tentura/ui/util/copy_text_to_clipboard.dart';
import 'package:tentura/ui/util/ui_utils.dart';
import 'package:tentura/data/repository/image_repository.dart';
import 'package:tentura/domain/entity/beacon_room_consts.dart';
import 'package:tentura/domain/entity/coordination_item.dart';
import 'package:tentura/domain/entity/beacon_fact_card.dart';
import 'package:tentura/domain/entity/beacon_fact_card_consts.dart';
import 'package:tentura/domain/entity/room_baton_data.dart';
import 'package:tentura/domain/entity/room_message.dart';
import 'package:tentura/domain/entity/room_message_hierarchy_payload.dart';
import 'package:tentura/domain/entity/room_status_change.dart';
import 'package:tentura/domain/entity/room_read_watermark.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/features/beacon_threads/ui/widget/reaction_quick_picker.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/widget/basic_chat_body.dart';
import 'package:tentura/ui/widget/coordination_participant_lookup.dart';
import 'package:tentura/ui/widget/screen_load_error_panel.dart';

import 'package:tentura/ui/bloc/state_base.dart';

import 'package:tentura/domain/util/beacon_pinned_facts.dart';
import 'package:tentura/ui/util/beacon_hud_now_display.dart';
import 'package:tentura/ui/widget/hud_labeled_multiline.dart';
import 'package:tentura/ui/widget/beacon_hud_row_lead.dart';
import 'package:tentura/consts.dart';

import 'package:tentura/features/beacon_threads/domain/room_host.dart';
import 'package:tentura/features/beacon_threads/domain/room_message_receipt.dart';

import '../bloc/room_cubit.dart';
import '../bloc/thread_host_cubit.dart';
import '../util/room_reply_excerpt.dart';
import '../coordination_room_navigation.dart';
import '../room_fact_authoring.dart';
import 'fact_actions_sheet.dart';
import 'beacon_room_poll_sheet.dart';
import 'fact_picker_sheet.dart';
import 'room_baton_card.dart';
import 'room_baton_create_sheet.dart';
import 'room_baton_plan_step_sheet.dart';
import 'room_file_attachment_open.dart';
import 'room_readers_sheet.dart';
import 'post_root_pin_card.dart';

/// Body-only room UI (message list + composer); expects [RoomCubit] above.
class BeaconRoomBody extends StatefulWidget {
  const BeaconRoomBody({
    super.key,
    this.enableComposer = true,
    this.beaconAuthorId = '',
    this.beaconAuthor,
    this.onCoordinationSaved,
    this.onOpenCoordinationItem,
    this.capabilities = const RoomCapabilities.request(),
    this.postRoot,
    this.batonEnabled = kBatonEnabled,
    this.postBuddingEnabled = kPostBuddingEnabled,
    this.postArchived = false,
    this.postExpiresAt,
    this.postForwardPolicyOpen = true,
    this.postNow,
    this.postMuted = false,
    this.postPinned = false,
    this.onOpenPostPeople,
    this.header,
    this.readOnlyHint,
    this.onRemoveAuthor,
    this.closureHadNoFinalCheck,
  });

  final bool enableComposer;

  /// Pinned above the messages when the room pins nothing of its own (the
  /// Questions copy).
  final Widget? header;

  /// The composer's hint when the viewer may not write, instead of the
  /// room's own (the Questions read-only reason).
  final String? readOnlyHint;

  /// Offered on other people's messages: the host removes their author from
  /// the room (the Questions author removes someone). Null hides it.
  final ValueChanged<RoomMessage>? onRemoveAuthor;

  /// Post rooms only: the host's Post is closed or past its `expiresAt`. The
  /// room is read-only and offers «Оформить запрос» instead of the composer.
  final bool postArchived;

  /// Post rooms: deadline for [PostRootPinCard] lifetime label.
  final DateTime? postExpiresAt;

  /// Post rooms: whether the meta line says the Post can be shared.
  final bool postForwardPolicyOpen;

  /// Wall clock for the Post card lifetime; defaults to [DateTime.now].
  final DateTime Function()? postNow;
  final bool postMuted;
  final bool postPinned;
  final VoidCallback? onOpenPostPeople;

  /// Offers «Оформить запрос» on the viewer's own messages in a room whose
  /// capabilities allow own-message promotion; defaults to
  /// [kPostBuddingEnabled].
  final bool postBuddingEnabled;

  /// Offers «Who'll take it?» on the viewer's own messages; defaults to
  /// [kBatonEnabled].
  final bool batonEnabled;

  /// Request-only features the hosting screen offers in this room.
  final RoomCapabilities capabilities;

  /// Post rooms only: root message pinned above the messages.
  final RoomPostRootPin? postRoot;

  /// Beacon author id for coordination target lists (from beacon view shell).
  final String beaconAuthorId;

  /// Beacon author profile for reader display resolution (from beacon view shell).
  final Profile? beaconAuthor;

  /// Called after a coordination item is created from the room (e.g. refresh Items tab).
  final VoidCallback? onCoordinationSaved;

  /// Opens an item thread or scrolls to a plan anchor; host-owned when nested.
  final ValueChanged<CoordinationItem>? onOpenCoordinationItem;

  /// When true, lifecycle status lines that only exist because Final check was
  /// skipped are hidden (#825). Null keeps every line (no Request detail host).
  final bool? closureHadNoFinalCheck;

  @override
  State<BeaconRoomBody> createState() => _BeaconRoomBodyState();
}

String _readWatermarksFingerprint(Map<String, RoomReadWatermark> watermarks) {
  return watermarks.entries
      .map(
        (e) => '${e.key}|${e.value.lastSeenAt.toIso8601String()}',
      )
      .join(',');
}

class _BeaconRoomBodyState extends State<BeaconRoomBody> {
  final _basicChatKey = GlobalKey<BasicChatBodyState>();
  var _postRootCollapsed = false;

  static const _postRootCollapseScrollThreshold = 12.0;

  DateTime _postClock() => widget.postNow?.call() ?? DateTime.now();

  void _onPostListScroll(double pixels) {
    if (!_isPostRoom) return;
    final collapsed = pixels > _postRootCollapseScrollThreshold;
    if (collapsed != _postRootCollapsed && mounted) {
      setState(() => _postRootCollapsed = collapsed);
    }
  }

  void _expandPostRootCard({String? highlightMessageId}) {
    setState(() => _postRootCollapsed = false);
    _basicChatKey.currentState?.scrollToTop(
      highlightMessageId: highlightMessageId,
    );
  }

  RoomMessage? _rootMessage(RoomState state, String rootId) {
    if (rootId.isEmpty) return null;
    for (final m in state.messages) {
      if (m.id == rootId) return m;
    }
    return null;
  }

  List<RoomMessage> _visibleDiscussionMessages(RoomState state) {
    final base = _filterDiscussionMessages(state.messages);
    if (!_isPostRoom) return base;
    final rootId = widget.postRoot?.messageId;
    if (rootId == null || rootId.isEmpty) return base;
    return base.where((m) => m.id != rootId).toList();
  }

  List<Profile>? _postParticipants(RoomState state, Profile viewer) {
    if (!state.participantsLoaded) return null;
    final author = widget.beaconAuthor;
    final profiles = <String, Profile>{
      if (widget.beaconAuthorId.isNotEmpty)
        widget.beaconAuthorId: author ?? Profile(id: widget.beaconAuthorId),
    };
    for (final p in state.participants) {
      if (p.roomAccess != RoomAccessBits.admitted) continue;
      profiles.putIfAbsent(
        p.userId,
        () => profileForBeaconParticipant(p, viewerProfile: viewer),
      );
    }
    return profiles.values.toList();
  }

  Widget? _postRepliesHeader(L10n l10n, List<RoomMessage> messages) {
    final root = widget.postRoot;
    if (!_isPostRoom || root == null || !root.hasStrip) return null;
    // While the summary is unavailable, count only the replies we can see.
    // The pinned root is already excluded from this list.
    final replyCount = root.replyCount ?? messages.where(_isPostReply).length;
    return TenturaSectionHeader(
      key: const Key('PostRoom.RepliesHeader'),
      label: l10n.postRepliesSection,
      uppercase: false,
      count: replyCount == 0 ? null : replyCount,
      inset: true,
    );
  }

  // Same exclusions as the Posts summary's reply_count.
  static bool _isPostReply(RoomMessage message) =>
      message.threadItemId == null &&
      message.systemMessageKind == null &&
      switch (message.semanticMarker) {
        BeaconRoomSemanticMarker.pinFactPublic ||
        BeaconRoomSemanticMarker.pinFactPrivate ||
        BeaconRoomSemanticMarker.factEdited ||
        BeaconRoomSemanticMarker.factUnpinned ||
        BeaconRoomSemanticMarker.factsBrought => false,
        _ => true,
      };

  Widget _postRootHeader(
    BuildContext context,
    RoomCubit cubit,
    L10n l10n,
    Profile myProfile,
    RoomState state,
    RoomPostRootPin pin, {
    required String? highlightedMessageId,
  }) {
    final root = _rootMessage(state, pin.messageId);
    return PostRootPinCard(
      pin: pin,
      collapsed: _postRootCollapsed,
      presentation: PostRootPresentation.page,
      onTap: _expandPostRootCard,
      now: _postClock(),
      rootMessage: root,
      highlighted: pin.messageId == highlightedMessageId,
      author: widget.beaconAuthor ?? root?.author,
      expiresAt: widget.postExpiresAt,
      archived: widget.postArchived,
      participants: _postParticipants(state, myProfile),
      isAuthor:
          widget.beaconAuthorId.isNotEmpty &&
          widget.beaconAuthorId == myProfile.id,
      muted: widget.postMuted,
      pinned: widget.postPinned,
      onOpenPeople: widget.onOpenPostPeople,
      clock: widget.postNow,
      forwardPolicyOpen: widget.postForwardPolicyOpen,
      onRootMessageActions: root == null
          ? null
          : () => _onMessageActionsPressed(
              context,
              cubit,
              l10n,
              myProfile,
              root,
            ),
    );
  }

  /// «Ben is typing…» / «N people are typing…» above the composer; null when
  /// nobody is typing. A typist without a visible name counts as a person.
  Widget? _typingLine(BuildContext context, RoomState state, L10n l10n) {
    final ids = state.typingUserIds;
    if (ids.isEmpty) return null;
    String? name;
    if (ids.length == 1) {
      final label = participantDisplayLabel(
        state.participants,
        ids.single,
        '',
        authorProfile: widget.beaconAuthor,
      );
      if (label.isNotEmpty) name = label;
      if (name == null) {
        for (final m in state.messages) {
          if (m.authorId == ids.single && m.author.shownName.isNotEmpty) {
            name = m.author.shownName;
          }
        }
      }
    }
    final text = name != null
        ? l10n.beaconRoomTypingOne(name)
        : l10n.beaconRoomTypingMany(ids.length);
    return Padding(
      padding: kPaddingH,
      child: Align(
        alignment: AlignmentDirectional.centerStart,
        // A live region, so screen readers announce who started typing.
        child: Semantics(
          liveRegion: true,
          child: Text(
            text,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      ),
    );
  }

  /// Opens the «Who'll take it?» sheet; the baton is posted as a new message
  /// at the end of the room, replying to [replyTo] when given.
  Future<void> _showBatonCreateSheet(
    BuildContext context,
    RoomCubit cubit,
    L10n l10n,
    Profile viewer, {
    RoomMessage? replyTo,
  }) => showRoomBatonCreateSheet(
    context,
    participants: [
      for (final p in cubit.state.participants)
        if (p.userId != viewer.id && p.roomAccess == RoomAccessBits.admitted) p,
    ],
    replyTo: replyTo == null
        ? null
        : (
            authorName: replyTo.author.shownName,
            excerpt: roomReplyExcerptFor(
              excerpt: roomReplyExcerpt(replyTo),
              hasAttachments: replyTo.attachments.isNotEmpty,
              l10n: l10n,
            ),
          ),
    onAsk: (text, candidates) => unawaited(
      cubit.batonCreate(
        text: text,
        candidates: candidates,
        replyToMessageId: replyTo?.id,
      ),
    ),
  );

  /// The author picks who takes a baton; on a Request whose plan they may
  /// edit, they are then offered a plan step for it, once (#479, D9).
  Future<void> _selectBatonTaker(
    RoomCubit cubit,
    String batonId,
    String? userId,
  ) async {
    final result = await cubit.batonSelect(batonId: batonId, userId: userId);
    if (!mounted) return;
    if (result case BatonSelected(:final planStepOffer?)) {
      await RoomBatonPlanStepSheet.show(
        context,
        offer: planStepOffer,
        onCreate: (title) =>
            cubit.createBatonPlanStep(planStepOffer, title: title),
      );
    }
  }

  bool get _isPostRoom => widget.capabilities.isPost;

  /// Ordinary writes: the room's lifecycle allows them and the host's Post
  /// is not archived.
  bool _canWrite(RoomState state) =>
      state.canWriteDiscussion && !widget.postArchived;

  /// A Post that is closed or past its `expiresAt`: read-only, but deleting
  /// one's own message and budding a Request stay (personal actions, D1).
  bool _isArchivedPost(RoomState state) =>
      _isPostRoom &&
      (widget.postArchived ||
          state.beaconExpired ||
          state.beaconStatus == BeaconStatus.closed);

  bool _isExpiredPost(RoomState state) {
    // All three close paths shorten expiresAt. After closure, only the
    // notice distinguishes natural expiry from an author close or bud.
    for (final message in state.messages) {
      final closed = message.postClosedPayload;
      if (closed != null) {
        return closed.reason == RoomMessagePostClosedReason.expired;
      }
    }
    return state.beaconStatus != BeaconStatus.closed;
  }

  /// The room's «Оформить запрос»: the same form as the Post's ⋮ entry (the
  /// author starts from the root; others start blank).
  void _openChildRequestComposerFromPost(BuildContext context, RoomState s) {
    final viewerIsAuthor =
        widget.beaconAuthorId.isNotEmpty && widget.beaconAuthorId == s.myUserId;
    unawaited(
      GetIt.I<AppNavigator>().createBeacon(
        parentBeaconId: s.beaconId,
        sourceMessageId: viewerIsAuthor
            ? (widget.postRoot?.messageId ?? '')
            : '',
      ),
    );
  }

  bool _suppressesRichMessageActions(RoomMessage message) =>
      message.semanticMarker == BeaconRoomSemanticMarker.blocker ||
      message.semanticMarker == BeaconRoomSemanticMarker.needInfo ||
      message.semanticMarker == BeaconRoomSemanticMarker.done;

  /// Non-empty text for [BeaconFactCard]; attachments use names or [L10n.beaconRoomPinFactAttachmentBodyFallback].
  String _pinFactTextForMessage(RoomMessage message, L10n l10n) {
    return pinFactTextForPin(
      body: message.body,
      attachmentCount: message.attachments.length,
      attachmentFileNames: [
        for (final a in message.attachments)
          if (a.fileName.trim().isNotEmpty) a.fileName.trim(),
      ],
      attachmentFallback: l10n.beaconRoomPinFactAttachmentBodyFallback,
    );
  }

  @override
  void initState() {
    super.initState();
    // The viewport listener only sees transitions; a room cubit that already
    // finished loading would otherwise leave the hidden list unpositioned.
    final s = context.read<RoomCubit>().state;
    if (s.status == const StateIsSuccess()) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _positionViewport(context.read<RoomCubit>().state);
      });
    }
    // The room can resolve a linked message before this body is mounted.
    final messageId = s.scrollToMessageId;
    if (messageId != null) _scheduleMessageJump(messageId);
    // Same for a fact focus set before this body mounted (focus_fact).
    if (s.pendingFactsFocusFactId != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_openPendingFactsFocus(context));
      });
    }
  }

  /// The Request host keeping the General room's reading position across
  /// Chat visits; Post rooms have none.
  ThreadHostCubit? get _readingHost =>
      context.read<RoomCubit>().state.threadItemId == null
      ? context.read<ThreadHostCubit?>()
      : null;

  /// The General room reopens where the reader left it; a linked message
  /// takes over from that.
  void _positionViewport(RoomState s) {
    _basicChatKey.currentState?.onRoomDataChangedForViewport(
      firstUnreadMessageId: s.firstUnreadMessageId,
      messagesEmpty: s.messages.isEmpty,
      readingAnchor: s.scrollToMessageId == null
          ? _readingHost?.readingAnchor
          : null,
    );
  }

  void _scheduleMessageJump(String id) {
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      final cubit = context.read<RoomCubit>();
      if (cubit.state.scrollToMessageId != id) return;
      if (_isPostRoom &&
          cubit.state.threadItemId == null &&
          widget.postRoot?.messageId == id) {
        _expandPostRootCard(highlightMessageId: id);
      } else {
        await _basicChatKey.currentState?.scrollToMessage(id);
      }
      if (mounted &&
          identical(context.read<RoomCubit>(), cubit) &&
          cubit.state.scrollToMessageId == id) {
        cubit.clearScrollToMessageTarget();
      }
    });
  }

  /// Opens the actions of the fact the room was asked to focus, once.
  Future<void> _openPendingFactsFocus(BuildContext ctx) async {
    final cub = ctx.read<RoomCubit>();
    final state = cub.state;
    final fid = state.pendingFactsFocusFactId;
    if (fid == null) return;
    cub.clearPendingFactsFocus();
    final focused = state.factCards.where((f) => f.id == fid).firstOrNull;
    if (focused != null && ctx.mounted) {
      await showFactActionsSheet(
        ctx,
        cubit: cub,
        fact: focused,
        onQuoteInChat: (f) => _quoteFactInChat(cub, f),
        isPost: _isPostRoom,
        copyArrival: cub.factArrival(fid),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final myProfile = GetIt.I<ProfileCubit>().state.profile;

    return MultiBlocListener(
      listeners: [
        BlocListener<RoomCubit, RoomState>(
          listenWhen: (p, c) =>
              c.scrollToMessageId != null &&
              c.scrollToMessageId != p.scrollToMessageId,
          listener: (_, state) {
            final id = state.scrollToMessageId;
            if (id != null) _scheduleMessageJump(id);
          },
        ),
        BlocListener<RoomCubit, RoomState>(
          listenWhen: (p, c) =>
              c.pendingFactsFocusFactId != null &&
              c.pendingFactsFocusFactId != p.pendingFactsFocusFactId,
          listener: (ctx, _) => _openPendingFactsFocus(ctx),
        ),
        BlocListener<RoomCubit, RoomState>(
          listenWhen: (p, c) =>
              c.status == const StateIsSuccess() &&
              (p.messages != c.messages || p.status != c.status),
          listener: (_, s) => _positionViewport(s),
        ),
      ],
      child: BlocBuilder<RoomCubit, RoomState>(
        buildWhen: (p, c) =>
            p.messages != c.messages ||
            p.scrollToMessageId != c.scrollToMessageId ||
            p.factCards
                    .map(
                      (e) =>
                          '${e.id}|${e.pinnedBy}|${e.pinnedByTitle}|${e.status}|${e.visibility}|${e.factText}',
                    )
                    .join() !=
                c.factCards
                    .map(
                      (e) =>
                          '${e.id}|${e.pinnedBy}|${e.pinnedByTitle}|${e.status}|${e.visibility}|${e.factText}',
                    )
                    .join() ||
            p.roomState?.currentLine != c.roomState?.currentLine ||
            p.roomState?.lastRoomMeaningfulChange !=
                c.roomState?.lastRoomMeaningfulChange ||
            p.roomState?.openBlockerId != c.roomState?.openBlockerId ||
            p.roomState?.openBlockerTitle != c.roomState?.openBlockerTitle ||
            p.openCoordinationBlocker?.id != c.openCoordinationBlocker?.id ||
            p.openCoordinationBlocker?.title !=
                c.openCoordinationBlocker?.title ||
            p.openCoordinationBlocker?.status !=
                c.openCoordinationBlocker?.status ||
            p.participants.length != c.participants.length ||
            p.participants
                    .map(
                      (e) =>
                          '${e.userId}|${e.userTitle}|${e.handle}|${e.roomAccess}|${e.nextMoveText}|${e.lastSeenRoomAt?.toIso8601String() ?? ''}',
                    )
                    .join() !=
                c.participants
                    .map(
                      (e) =>
                          '${e.userId}|${e.userTitle}|${e.handle}|${e.roomAccess}|${e.nextMoveText}|${e.lastSeenRoomAt?.toIso8601String() ?? ''}',
                    )
                    .join() ||
            p.unreadAnchorAt != c.unreadAnchorAt ||
            p.unreadBandMessageId != c.unreadBandMessageId ||
            p.unreadBandCount != c.unreadBandCount ||
            p.pendingMarkSeen != c.pendingMarkSeen ||
            p.status != c.status ||
            p.loadError != c.loadError ||
            p.replyTarget?.id != c.replyTarget?.id ||
            p.pendingQuotedFact?.factCardId !=
                c.pendingQuotedFact?.factCardId ||
            p.composerPrefillSeq != c.composerPrefillSeq ||
            p.composerPrefill != c.composerPrefill ||
            p.sendFailedOffline != c.sendFailedOffline ||
            p.sendUnconfirmed != c.sendUnconfirmed ||
            p.outbox != c.outbox ||
            !listEquals(p.typingUserIds, c.typingUserIds) ||
            p.beaconStatus != c.beaconStatus ||
            p.beaconExpired != c.beaconExpired ||
            p.myUserId != c.myUserId ||
            p.readWatermarksLoaded != c.readWatermarksLoaded ||
            _readWatermarksFingerprint(p.readWatermarks) !=
                _readWatermarksFingerprint(c.readWatermarks),
        builder: (context, state) {
          final cubit = context.read<RoomCubit>();
          final loadError = state.loadError;
          if (!state.isLoading && loadError != null && state.messages.isEmpty) {
            return ScreenLoadErrorPanel(
              details: describeScreenLoadError(error: loadError, l10n: l10n),
              onRetry: () => unawaited(cubit.load()),
            );
          }
          final isThreadMode = state.threadItemId != null;
          final canWrite = _canWrite(state);
          final archivedPost = _isArchivedPost(state);
          // The next step stays on the Now tab; the chat pins only an open
          // blocker.
          final showPinnedBlocker =
              !isThreadMode &&
              widget.capabilities.pinnedStrip ==
                  RoomPinnedStrip.requestBlocker &&
              beaconRoomBlockerText(
                    l10n,
                    roomState: state.roomState,
                    openBlocker: state.openCoordinationBlocker,
                  ) !=
                  null;
          final postRoot = widget.postRoot;
          final showPostRoot =
              !isThreadMode &&
              _isPostRoom &&
              postRoot != null &&
              postRoot.hasStrip;
          final receiptIndex = RoomReceiptIndex(
            myUserId: state.myUserId,
            watermarks: {
              for (final e in state.readWatermarks.entries)
                e.key: e.value.lastSeenAt,
            },
            pendingLocalIds: const {},
            hasOtherAdmittedDiscussionMember: _hasOtherAdmittedDiscussionMember(
              state,
            ),
          );
          final messages = _visibleDiscussionMessages(state);
          return BasicChatBody(
            key: _basicChatKey,
            receiptIndex: receiptIndex,
            header: showPinnedBlocker
                ? _PinnedBlockerRow(state: state)
                : widget.header,
            headerBuilder: showPostRoot
                ? (highlightedMessageId) => ValueListenableBuilder<String?>(
                    valueListenable: highlightedMessageId,
                    builder: (context, highlightedId, _) => Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _postRootHeader(
                          context,
                          cubit,
                          l10n,
                          myProfile,
                          state,
                          postRoot,
                          highlightedMessageId: highlightedId,
                        ),
                        if (!_postRootCollapsed) const Divider(),
                      ],
                    ),
                  )
                : null,
            emptyPlaceholder: widget.postRoot == null
                ? TenturaEmptyState(
                    key: const Key('beaconRoomEmptyState'),
                    icon: TenturaIcons.comments,
                    title: widget.capabilities.isQuestions
                        ? l10n.requestQuestionsEmptyTitle
                        : l10n.beaconRoomEmptyTitle,
                    body: widget.capabilities.isQuestions
                        ? l10n.requestQuestionsEmptyBody
                        : l10n.beaconRoomEmptyBody,
                  )
                : Center(
                    child: Padding(
                      padding: EdgeInsets.all(context.tt.screenHPadding),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            l10n.postRoomEmptyReplies,
                            textAlign: TextAlign.center,
                            style: TenturaText.bodyMedium(context.tt.textMuted),
                          ),
                          if (canWrite) ...[
                            SizedBox(height: context.tt.tightGap),
                            Text(
                              l10n.postRoomEmptyRepliesHint,
                              textAlign: TextAlign.center,
                              style: TenturaText.bodySmall(
                                context.tt.textMuted,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
            messages: messages,
            messageListHeader: _postRepliesHeader(l10n, messages),
            onListScrollPixelsChanged: showPostRoot ? _onPostListScroll : null,
            composerWriteHint: showPostRoot && canWrite
                ? l10n.postComposerReplyHint
                : null,
            myProfile: myProfile,
            participants: state.participants,
            isLoading: state.isLoading,
            firstUnreadIndex: state.firstUnreadIndex,
            firstUnreadMessageId: state.firstUnreadMessageId,
            unreadCount: state.unreadCount,
            unreadBandMessageId: state.unreadBandMessageId,
            unreadBandCount: state.unreadBandCount,
            onMarkSeenNearBottom: cubit.markReadToBottom,
            onMessageActions: (msg, {required hasPromotedChild}) =>
                _onMessageActionsPressed(
                  context,
                  cubit,
                  l10n,
                  myProfile,
                  msg,
                  isThreadMode: isThreadMode,
                  hasPromotedChild: hasPromotedChild,
                ),
            onReply: canWrite ? cubit.startReplyTo : null,
            onJumpToReply: (id) => unawaited(cubit.jumpToRepliedMessage(id)),
            replyTarget: state.replyTarget,
            onCancelReply: cubit.cancelReply,
            pendingQuotedFact: _pendingQuotedFactCard(state),
            onCancelQuotedFact: cubit.clearPendingQuotedFact,
            composerPrefill: state.composerPrefill,
            composerPrefillSeq: state.composerPrefillSeq,
            onComposerPrefillApplied: cubit.clearComposerPrefill,
            onToggleReaction: canWrite
                ? (messageId, emoji) => cubit.toggleReaction(
                    messageId: messageId,
                    emoji: emoji,
                  )
                : null,
            onOpenFileAttachment: (a) => openRoomFileAttachment(
              context,
              l10n,
              a,
            ),
            onVotePoll: canWrite
                ? (messageId, pollingId, variantIds, {score}) => cubit.votePoll(
                    messageId: messageId,
                    pollingId: pollingId,
                    variantIds: variantIds,
                    score: score,
                  )
                : null,
            onBatonRespond: canWrite
                ? (messageId, batonId, canHelp, {partnerUserId}) =>
                      cubit.batonRespond(
                        messageId: messageId,
                        batonId: batonId,
                        canHelp: canHelp,
                        partnerUserId: partnerUserId,
                      )
                : null,
            onBatonPartnerRespond: canWrite
                ? (messageId, batonId, inviterUserId, {required accept}) =>
                      cubit.batonPartnerRespond(
                        messageId: messageId,
                        batonId: batonId,
                        inviterUserId: inviterUserId,
                        accept: accept,
                      )
                : null,
            onBatonSelect: canWrite
                ? (_, batonId, userId) =>
                      unawaited(_selectBatonTaker(cubit, batonId, userId))
                : null,
            onBatonCancel: canWrite
                ? (_, batonId) => cubit.batonCancel(batonId: batonId)
                : null,
            onSend: widget.enableComposer
                ? (body, uploads) => cubit.sendMessage(
                    body: body,
                    uploads: uploads,
                  )
                : null,
            onSendWithMentions: widget.enableComposer
                ? (body, uploads, mentions) => cubit.sendMessage(
                    body: body,
                    uploads: uploads,
                    explicitMentions: mentions,
                  )
                : null,
            onComposerTextChanged: widget.enableComposer
                ? cubit.composerTextChanged
                : null,
            aboveComposer: archivedPost
                ? null
                : _typingLine(context, state, l10n),
            composerReplacement: archivedPost
                ? _ArchivedPostComposerBar(
                    expired: _isExpiredPost(state),
                    onBudRequest: widget.postBuddingEnabled
                        ? () =>
                              _openChildRequestComposerFromPost(context, state)
                        : null,
                  )
                : null,
            composerReadOnlyHint: canWrite
                ? null
                : widget.readOnlyHint ??
                      (widget.capabilities.pinnedStrip ==
                              RoomPinnedStrip.postRoot
                          // A Post's conversation is its chat (#501, D8).
                          ? l10n.postChatReadOnlyHint
                          : l10n.beaconRoomMessageReadOnlyHint),
            composerSendFailedOffline: state.sendFailedOffline,
            composerSendUnconfirmed: state.sendUnconfirmed,
            composerSends: switch (state.outbox) {
              final view? => (
                view: view,
                submit: cubit.enqueueMessage,
                retry: cubit.retrySend,
                cancel: cubit.cancelUpload,
                restored: cubit.acknowledgeSendRestore,
              ),
              null => null,
            },
            enableComposerAttachments: widget.capabilities.composerTools,
            enableParticipantMentions: widget.capabilities.composerTools,
            onPickFact: canWrite && widget.capabilities.composerTools
                ? () async {
                    // #481: an empty picker hands off to the Add-fact form
                    // the host provides (RoomFactAuthoring).
                    final authoring = context.read<RoomFactAuthoring?>();
                    final canAddFact =
                        authoring != null &&
                        widget.capabilities.facts &&
                        authoring.canAddFact;
                    await showFactPickerSheet(
                      context,
                      cubit: cubit,
                      isPost: _isPostRoom,
                      onAddFact: canAddFact
                          ? () => unawaited(
                              _addFactThenRefresh(context, authoring, cubit),
                            )
                          : null,
                    );
                    if (!context.mounted) return;
                    if (cubit.state.pendingQuotedFact != null) {
                      _basicChatKey.currentState?.focusComposer();
                    }
                  }
                : null,
            onCreatePoll: canWrite && widget.capabilities.composerTools
                ? () =>
                      unawaited(showBeaconRoomPollSheet(context, cubit: cubit))
                : null,
            onCreateBaton:
                canWrite &&
                    widget.batonEnabled &&
                    widget.capabilities.composerTools
                ? () => unawaited(
                    _showBatonCreateSheet(context, cubit, l10n, myProfile),
                  )
                : null,
            imageRepository: GetIt.I<ImageRepository>(),
            clipboardImageRepository: GetIt.I<ClipboardImageRepository>(),
            jumpFabHeroTag: 'beacon_room_jump_latest',
            onScrollToPromoteSource: cubit.requestScrollToMessage,
            onOpenCoordinationItem:
                widget.onOpenCoordinationItem ??
                (isThreadMode
                    ? null
                    : (item) => unawaited(
                        openCoordinationItemFromRoom(
                          context,
                          item: item,
                          roomCubit: cubit,
                        ),
                      )),
            pinnedFactForMessage: state.factForRoomMessage,
            pendingJumpMessageId: state.scrollToMessageId,
            capabilities: widget.capabilities,
            requestAuthorId: widget.beaconAuthorId,
            requestAuthor: widget.beaconAuthor,
            // Final (read-only) Request; unknown status is not "closed".
            pollsClosed:
                state.beaconStatus?.allowsDiscussionWrites == false ||
                state.beaconExpired ||
                widget.postArchived,
            hideUntilViewportPositioned: true,
            onReadingAnchorChanged: switch (_readingHost) {
              final host? => (anchor) => host.readingAnchor = anchor,
              null => null,
            },
          );
        },
      ),
    );
  }

  /// #481: a fact pinned through the host's Add-fact form shows in this
  /// room's fact cards without waiting for a realtime echo. A cancelled form
  /// changed nothing, so nothing is re-read.
  Future<void> _addFactThenRefresh(
    BuildContext context,
    RoomFactAuthoring authoring,
    RoomCubit cubit,
  ) async {
    final saved = await authoring.openAddFact(context);
    if (!saved) return;
    // A closed cubit ignores the refresh.
    await cubit.refreshFactCards();
  }

  BeaconFactCard? _pendingQuotedFactCard(RoomState state) {
    final quoted = state.pendingQuotedFact;
    if (quoted == null) return null;
    for (final card in state.factCards) {
      if (card.id == quoted.factCardId) return card;
    }
    return BeaconFactCard(
      id: quoted.factCardId,
      beaconId: state.beaconId,
      factText: quoted.factText,
      visibility: quoted.visibility,
      pinnedBy: quoted.pinnedById ?? '',
      pinnedByTitle: quoted.pinnedByTitle,
      createdAt: DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
      status: quoted.status,
      revisionSeq: quoted.currentSeq,
      attachments: quoted.attachments,
    );
  }

  void _quoteFactInChat(RoomCubit cubit, BeaconFactCard fact) {
    cubit.setPendingQuotedFact(fact);
    _basicChatKey.currentState?.focusComposer();
  }

  Future<void> _pinOrManageFactForMessage(
    BuildContext context,
    RoomCubit cubit,
    L10n l10n,
    RoomMessage message,
    BeaconFactCard? pf,
  ) async {
    if (pf != null) {
      await showFactActionsSheet(
        context,
        cubit: cubit,
        fact: pf,
        onQuoteInChat: (f) => _quoteFactInChat(cubit, f),
        isPost: _isPostRoom,
      );
      return;
    }
    final text = _pinFactTextForMessage(message, l10n);
    if (text.isEmpty) {
      if (!context.mounted) return;
      showSnackBar(context, text: l10n.beaconRoomPinFactDisabledEmpty);
      return;
    }
    if (_isPostRoom) {
      // A Post's facts have one visibility (plan D5): nothing to choose.
      await cubit.pinFactFromMessage(
        sourceMessageId: message.id,
        factText: text,
        visibility: BeaconFactCardVisibilityBits.post,
      );
      return;
    }
    await _showPinFactChoices(context, cubit, l10n, message, text);
  }

  RoomReceiptIndex _receiptIndexFor(RoomState state) => RoomReceiptIndex(
    myUserId: state.myUserId,
    watermarks: {
      for (final e in state.readWatermarks.entries) e.key: e.value.lastSeenAt,
    },
    pendingLocalIds: const {},
    hasOtherAdmittedDiscussionMember: _hasOtherAdmittedDiscussionMember(state),
  );

  bool _hasOtherAdmittedDiscussionMember(RoomState state) {
    if (!state.participantsLoaded) {
      return false;
    }
    return state.participants.any(
      (p) =>
          p.userId != state.myUserId && p.roomAccess == RoomAccessBits.admitted,
    );
  }

  String _readBySubtitle(
    L10n l10n,
    List<Profile> readers,
  ) {
    const maxNames = 3;
    final names = readers
        .take(maxNames)
        .map(
          (profile) => profile.displayLabel(l10n.unknownPerson),
        );
    final joined = names.join(', ');
    final extra = readers.length - maxNames;
    if (extra > 0) {
      return '$joined, ${l10n.beaconRoomReadByMore(extra)}';
    }
    return joined;
  }

  /// Read-by rows of an own message's actions sheet, built from [state] so
  /// the open sheet follows reads that arrive live (#738).
  List<Widget> _messageActionsReadByRows({
    required BuildContext sheetContext,
    required BuildContext hostContext,
    required RoomState state,
    required L10n l10n,
    required Profile viewer,
    required RoomMessage message,
  }) {
    final receiptIndex = _receiptIndexFor(state);
    final receipt = receiptIndex.receiptFor(message);
    if (receipt == null || receipt.state == RoomMessageReceiptState.pending) {
      return const [];
    }

    final theme = Theme.of(sheetContext);
    final tt = sheetContext.tt;
    final participants = state.participants;

    if (receipt.state == RoomMessageReceiptState.sent) {
      return [
        ListTile(
          title: Text(l10n.beaconRoomReadByTitle),
          subtitle: Text(
            l10n.beaconRoomReadByNobodyYet,
            style: theme.textTheme.bodyMedium?.copyWith(color: tt.textMuted),
          ),
        ),
      ];
    }

    final readerIds = receipt.readerIds;
    final readerProfiles = [
      for (final id in readerIds)
        profileForParticipant(
          participants,
          id,
          viewerProfile: viewer,
          authorProfile: widget.beaconAuthor,
        ),
    ];

    return [
      ListTile(
        leading: Icon(Icons.done_all, color: tt.info),
        title: Text(l10n.beaconRoomReadByTitle),
        subtitle: Text(
          _readBySubtitle(l10n, readerProfiles),
        ),
        trailing: TenturaAvatarStack(
          profiles: readerProfiles.take(3).toList(growable: false),
        ),
        onTap: () {
          final readers = [
            for (final profile in readerProfiles)
              if (receiptIndex.readerLastSeenAt(profile.id, message.createdAt)
                  case final readAt?)
                RoomReaderEntry(profile: profile, readAt: readAt),
          ];
          Navigator.pop(sheetContext);
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!hostContext.mounted) {
              return;
            }
            unawaited(showRoomReadersSheet(hostContext, readers: readers));
          });
        },
      ),
    ];
  }

  static Set<String> _viewerReactionEmojis(RoomMessage m) {
    final raw = m.myReaction;
    if (raw == null || raw.trim().isEmpty) return {};
    return raw
        .split(',')
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toSet();
  }

  void _onMessageActionsPressed(
    BuildContext context,
    RoomCubit cubit,
    L10n l10n,
    Profile viewer,
    RoomMessage message, {
    bool isThreadMode = false,
    bool hasPromotedChild = false,
  }) {
    final baton = message.baton;
    if (message.semanticMarker == BeaconRoomSemanticMarker.baton &&
        baton != null) {
      _onBatonMessageActionsPressed(
        context,
        cubit,
        l10n,
        viewer,
        message,
        baton,
      );
      return;
    }
    final canWrite = _canWrite(cubit.state);
    // An archived Post keeps the personal actions: delete own, bud (D1).
    final keepsPersonalActions = canWrite || _isArchivedPost(cubit.state);
    final pf = cubit.state.factForRoomMessage(message);
    final caps = widget.capabilities;
    final marker = message.semanticMarker;
    // A poll has no text to edit, pin or lift into the plan (#375).
    final isPoll = marker == BeaconRoomSemanticMarker.poll;
    final showFactInMenu =
        caps.facts &&
        !isThreadMode &&
        !isPoll &&
        !_suppressesRichMessageActions(message);
    final isOwnMessage = message.authorId == viewer.id;
    final viewerReactions = _viewerReactionEmojis(message);
    // Already-linked messages can be opened/resolved but never re-promoted;
    // only plain, non-system messages offer the "Turn into…" verbs.
    final linkedItem = message.linkedCoordinationItem;
    final showTurnInto =
        caps.coordinationItems &&
        canWrite &&
        !isThreadMode &&
        linkedItem == null &&
        !_suppressesRichMessageActions(message);
    // A source message can have only one promoted child Request.
    final showCreateChild =
        showTurnInto &&
        message.promotedChildBeaconId == null &&
        !hasPromotedChild &&
        message.isPromotionEligible();
    final hasBodyText = message.body.trim().isNotEmpty;
    // Starts a new baton message that replies to this one (anyone's plain or
    // poll message; not system lines — baton messages have their own menu).
    final showBud =
        widget.postBuddingEnabled &&
        caps.childPromotionOwnOnly &&
        keepsPersonalActions &&
        isOwnMessage &&
        !isThreadMode &&
        message.isPromotionEligible(allowLinkedFact: _isPostRoom);
    final showBatonStart =
        widget.batonEnabled &&
        caps.composerTools &&
        canWrite &&
        RoomCubit.canReplyTo(message) &&
        message.systemMessageKind == null &&
        (marker == null || marker == BeaconRoomSemanticMarker.poll);
    unawaited(
      showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        showDragHandle: true,
        // useRootNavigator: true is required on Web.
        //
        // BeaconViewScreen PopScope on non-NOW surfaces intercepts browser
        // back until the user returns to NOW. Flutter Web implements this by
        // injecting a sentinel history entry via
        // SystemNavigator. When showModalBottomSheet opens under the *same*
        // Navigator as that PopScope (the default, useRootNavigator: false),
        // the sentinel and the modal's route lifecycle interact: after the
        // sheet is dismissed the Web platform's hit-test / gesture-delivery
        // machinery stops forwarding taps to the AppBar back button, making
        // exit unreachable even though the room UI is still visible.
        //
        // Opening the sheet under the root Navigator places it above the
        // PopScope's scope, decoupling its lifecycle from the sentinel and
        // restoring normal tap delivery once the sheet closes.
        useRootNavigator: true,
        builder: (ctx) {
          final theme = Theme.of(ctx);
          final tt = ctx.tt;
          return _boundedRoomActionSheet(
            context: ctx,
            children: [
              TenturaSheetHeader(title: l10n.beaconRoomMessageActionsTitle),
              if (canWrite)
                Padding(
                  padding: EdgeInsets.symmetric(
                    horizontal: tt.screenHPadding,
                  ),
                  child: ReactionQuickPicker(
                    selected: viewerReactions,
                    onPick: (emoji) {
                      Navigator.pop(ctx);
                      unawaited(
                        cubit.toggleReaction(
                          messageId: message.id,
                          emoji: emoji,
                        ),
                      );
                    },
                  ),
                ),
              if (isOwnMessage)
                // The sheet sits under the root navigator, outside the
                // room's providers, so it listens to the cubit directly.
                BlocBuilder<RoomCubit, RoomState>(
                  bloc: cubit,
                  builder: (ctx, state) => Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: _messageActionsReadByRows(
                      sheetContext: ctx,
                      hostContext: context,
                      state: state,
                      l10n: l10n,
                      viewer: viewer,
                      message: message,
                    ),
                  ),
                ),
              if (showBatonStart)
                ListTile(
                  leading: const Icon(Icons.pan_tool_alt_outlined),
                  title: Text(l10n.batonActionStart),
                  onTap: () {
                    Navigator.pop(ctx);
                    unawaited(
                      _showBatonCreateSheet(
                        context,
                        cubit,
                        l10n,
                        viewer,
                        replyTo: message,
                      ),
                    );
                  },
                ),
              if (showBud)
                ListTile(
                  key: const Key('Room.BudRequestAction'),
                  leading: const Icon(
                    Icons.subdirectory_arrow_right_outlined,
                  ),
                  title: Text(l10n.postBudAction),
                  onTap: () {
                    Navigator.pop(ctx);
                    _openChildRequestComposerFromMessage(
                      context,
                      cubit,
                      message,
                    );
                  },
                ),
              if (canWrite && RoomCubit.canReplyTo(message))
                ListTile(
                  leading: const Icon(Icons.reply_outlined),
                  title: Text(l10n.beaconRoomActionReply),
                  onTap: () {
                    Navigator.pop(ctx);
                    cubit.startReplyTo(message);
                  },
                ),
              // ── Coordination: turn a plain message into an item … ──
              if (showTurnInto) ...[
                Padding(
                  padding: EdgeInsets.only(
                    left: tt.screenHPadding,
                    right: tt.screenHPadding,
                    top: tt.rowGap,
                  ),
                  child: Text(
                    l10n.beaconRoomActionTurnInto,
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
                if (showCreateChild)
                  ListTile(
                    leading: const Icon(
                      Icons.subdirectory_arrow_right_outlined,
                    ),
                    title: Text(l10n.beaconCreateChildRequest),
                    onTap: () {
                      Navigator.pop(ctx);
                      _openChildRequestComposerFromMessage(
                        context,
                        cubit,
                        message,
                      );
                    },
                  ),
                // Same gate as the plan strip / app-bar (#379):
                // plan editor AND allowsCoordination.
                if (caps.plan && !isPoll && cubit.state.canUpdatePlan)
                  ListTile(
                    leading: const Icon(Icons.edit_note_outlined),
                    title: Text(
                      l10n.beaconRoomActionUpdatePlanFromMessage,
                    ),
                    onTap: () {
                      Navigator.pop(ctx);
                      unawaited(
                        _showUpdatePlanFromMessageSheet(
                          context,
                          cubit,
                          l10n,
                          message,
                        ),
                      );
                    },
                  ),
              ],
              // ── …or open / resolve an already-linked item. ──
              if (caps.plan &&
                  linkedItem != null &&
                  linkedItem.kind == CoordinationItemKind.plan &&
                  (!isThreadMode || widget.onOpenCoordinationItem != null)) ...[
                ListTile(
                  leading: const Icon(
                    Icons.subdirectory_arrow_left_outlined,
                  ),
                  title: Text(l10n.beaconRoomActionJumpToPlan),
                  onTap: () {
                    Navigator.pop(ctx);
                    final open = widget.onOpenCoordinationItem;
                    if (open != null) {
                      open(linkedItem);
                      return;
                    }
                    unawaited(
                      openCoordinationItemFromRoom(
                        context,
                        item: linkedItem,
                        roomCubit: cubit,
                      ),
                    );
                  },
                ),
              ],
              // ── Fact pin (state-aware). ──
              if (canWrite && showFactInMenu && pf == null)
                ListTile(
                  leading: const Icon(Icons.fact_check_outlined),
                  title: Text(l10n.beaconRoomActionPinFact),
                  onTap: () {
                    Navigator.pop(ctx);
                    unawaited(
                      _pinOrManageFactForMessage(
                        context,
                        cubit,
                        l10n,
                        message,
                        null,
                      ),
                    );
                  },
                ),
              if (showFactInMenu && pf != null)
                ListTile(
                  leading: const Icon(Icons.fact_check_outlined),
                  title: Text(l10n.beaconRoomActionViewPinnedFact),
                  onTap: () {
                    Navigator.pop(ctx);
                    unawaited(
                      showFactActionsSheet(
                        context,
                        cubit: cubit,
                        fact: pf,
                        onQuoteInChat: (f) => _quoteFactInChat(cubit, f),
                        isPost: _isPostRoom,
                      ),
                    );
                  },
                ),
              if (canWrite && showFactInMenu && pf != null)
                ListTile(
                  leading: Icon(
                    Icons.push_pin_outlined,
                    color: theme.colorScheme.error,
                  ),
                  title: Text(
                    l10n.beaconRoomFactCardActionRemove,
                    style: TextStyle(color: theme.colorScheme.error),
                  ),
                  onTap: () {
                    Navigator.pop(ctx);
                    unawaited(
                      _confirmUnpinFactFromMessage(
                        context,
                        cubit,
                        l10n,
                        pf,
                      ),
                    );
                  },
                ),
              // ── Generic utilities. ──
              if (hasBodyText)
                ListTile(
                  leading: const Icon(Icons.copy_outlined),
                  title: Text(l10n.beaconRoomActionCopyText),
                  onTap: () {
                    Navigator.pop(ctx);
                    unawaited(_copyMessageText(context, l10n, message));
                  },
                ),
              if (widget.onRemoveAuthor case final removeAuthor?
                  when !isOwnMessage) ...[
                const Divider(height: 1),
                ListTile(
                  leading: Icon(
                    Icons.person_remove_outlined,
                    color: theme.colorScheme.error,
                  ),
                  title: Text(
                    l10n.beaconLobbyBanAction,
                    style: TextStyle(color: theme.colorScheme.error),
                  ),
                  onTap: () {
                    Navigator.pop(ctx);
                    removeAuthor(message);
                  },
                ),
              ],
              // ── Destructive (own message), divided off and last. ──
              if (keepsPersonalActions &&
                  isOwnMessage &&
                  (!isThreadMode || caps.threadOwnMessageEdit) &&
                  !_suppressesRichMessageActions(message)) ...[
                const Divider(height: 1),
                if (canWrite && !isPoll)
                  ListTile(
                    leading: const Icon(Icons.edit_outlined),
                    title: Text(l10n.beaconRoomActionEditMessage),
                    onTap: () {
                      Navigator.pop(ctx);
                      unawaited(
                        _showEditMessageSheet(
                          context,
                          cubit,
                          l10n,
                          message,
                        ),
                      );
                    },
                  ),
                TenturaMenuTile(
                  icon: Icons.delete_outline,
                  title: l10n.beaconRoomActionDeleteMessage,
                  destructive: true,
                  onTap: () {
                    Navigator.pop(ctx);
                    unawaited(
                      _confirmDeleteMessage(
                        context,
                        cubit,
                        l10n,
                        message,
                      ),
                    );
                  },
                ),
              ],
            ],
          );
        },
      ),
    );
  }

  /// Actions for a «Who'll take it?» message: only what makes sense for the
  /// baton (no reactions, plain-text edit, facts or «Turn into…»). The author
  /// can edit or cancel it while answers are being collected.
  void _onBatonMessageActionsPressed(
    BuildContext context,
    RoomCubit cubit,
    L10n l10n,
    Profile viewer,
    RoomMessage message,
    RoomBatonData baton,
  ) {
    final canWrite = _canWrite(cubit.state);
    final authorView = baton is RoomBatonAuthorData ? baton : null;
    final canManage =
        canWrite &&
        authorView != null &&
        authorView.status == RoomBatonStatus.collecting;
    final canReply = canWrite && RoomCubit.canReplyTo(message);
    // An archived Post keeps deleting one's own message.
    final canDelete =
        (canWrite || _isArchivedPost(cubit.state)) && authorView != null;
    if (!canManage && !canReply && !canDelete) return;

    unawaited(
      showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        showDragHandle: true,
        // Root navigator for the same Web PopScope reason as the message
        // actions sheet above.
        useRootNavigator: true,
        builder: (ctx) {
          final error = Theme.of(ctx).colorScheme.error;
          return _boundedRoomActionSheet(
            context: ctx,
            children: [
              if (canManage)
                ListTile(
                  leading: const Icon(Icons.edit_outlined),
                  title: Text(l10n.batonActionEdit),
                  onTap: () {
                    Navigator.pop(ctx);
                    unawaited(
                      _showBatonEditSheet(
                        context,
                        cubit,
                        l10n,
                        viewer,
                        message,
                        authorView,
                      ),
                    );
                  },
                ),
              if (canReply)
                ListTile(
                  leading: const Icon(Icons.reply_outlined),
                  title: Text(l10n.beaconRoomActionReply),
                  onTap: () {
                    Navigator.pop(ctx);
                    cubit.startReplyTo(message);
                  },
                ),
              if (canManage)
                ListTile(
                  leading: const Icon(Icons.cancel_outlined),
                  title: Text(l10n.batonCancel),
                  onTap: () async {
                    Navigator.pop(ctx);
                    if (await confirmRoomBatonCancel(context)) {
                      await cubit.batonCancel(batonId: baton.id);
                    }
                  },
                ),
              if (canDelete) ...[
                const Divider(height: 1),
                ListTile(
                  leading: Icon(Icons.delete_outline, color: error),
                  title: Text(
                    l10n.beaconRoomActionDeleteMessage,
                    style: TextStyle(color: error),
                  ),
                  onTap: () {
                    Navigator.pop(ctx);
                    unawaited(
                      _confirmDeleteMessage(
                        context,
                        cubit,
                        l10n,
                        message,
                      ),
                    );
                  },
                ),
              ],
            ],
          );
        },
      ),
    );
  }

  /// The author's edit of a collecting baton: the same sheet, filled in.
  Future<void> _showBatonEditSheet(
    BuildContext context,
    RoomCubit cubit,
    L10n l10n,
    Profile viewer,
    RoomMessage message,
    RoomBatonAuthorData baton,
  ) => showRoomBatonCreateSheet(
    context,
    participants: [
      for (final p in cubit.state.participants)
        if (p.userId != viewer.id && p.roomAccess == RoomAccessBits.admitted) p,
    ],
    replyTo: message.isReply
        ? (
            authorName: message.replyToAuthorTitle ?? '',
            excerpt: roomReplyExcerptFor(
              excerpt: message.replyToBodyExcerpt,
              hasAttachments: message.replyToHasAttachments,
              l10n: l10n,
            ),
          )
        : null,
    initial: (
      text: message.body,
      tiers: {for (final c in baton.candidates) c.userId: c.tier},
    ),
    onAsk: (text, candidates) => unawaited(
      cubit.batonUpdate(
        batonId: baton.id,
        text: text,
        candidates: candidates,
      ),
    ),
  );

  Future<void> _confirmUnpinFactFromMessage(
    BuildContext context,
    RoomCubit cubit,
    L10n l10n,
    BeaconFactCard fact,
  ) async {
    final ok = await confirmRemoveRoomFact(context, l10n);
    if (ok == true && context.mounted) {
      await cubit.removeFact(factCardId: fact.id);
    }
  }

  Future<void> _confirmDeleteMessage(
    BuildContext context,
    RoomCubit cubit,
    L10n l10n,
    RoomMessage message,
  ) async {
    final isPostRoot = widget.postRoot?.messageId == message.id;
    final ok = await TenturaConfirmDialog.show(
      context: context,
      title: isPostRoot
          ? l10n.postDeleteConfirmTitle
          : l10n.beaconRoomDeleteMessageConfirmTitle,
      content: isPostRoot
          ? l10n.postDeleteConfirmBody
          : l10n.beaconRoomDeleteMessageConfirmBody,
      confirmLabel: l10n.beaconRoomDeleteMessageConfirmAction,
      destructive: true,
      adaptive: false,
      useRootNavigator: true,
    );
    if (ok == true && context.mounted) {
      await cubit.deleteMessage(messageId: message.id);
    }
  }

  Future<void> _showEditMessageSheet(
    BuildContext context,
    RoomCubit cubit,
    L10n l10n,
    RoomMessage message,
  ) async {
    final newBody = await showTenturaAdaptiveSheet<String>(
      context: context,
      useRootNavigator: true,
      enableDrag: false,
      builder: (ctx) => _BeaconRoomTextBottomSheet(
        title: l10n.beaconRoomActionEditMessage,
        hintText: l10n.beaconRoomMessageHint,
        initialText: message.body,
        requireChange: true,
        allowEmpty: false,
      ),
    );
    if (newBody == null || !context.mounted) return;
    _basicChatKey.currentState?.focusComposer();
    if (newBody.isEmpty) return;
    if (newBody == message.body) return;
    await cubit.editMessage(
      messageId: message.id,
      newBody: newBody,
    );
  }

  Future<void> _showPinFactChoices(
    BuildContext context,
    RoomCubit cubit,
    L10n l10n,
    RoomMessage message,
    String text,
  ) async {
    await showTenturaAdaptiveSheet<void>(
      context: context,
      useRootNavigator: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: EdgeInsets.only(
                left: ctx.tt.screenHPadding,
                right: ctx.tt.screenHPadding,
                top: ctx.tt.rowGap,
              ),
              // Says what is being chosen (#737).
              child: Text(
                l10n.beaconRoomPinFactTitle,
                style: Theme.of(ctx).textTheme.titleMedium,
              ),
            ),
            ListTile(
              title: Text(l10n.beaconRoomPinFactPublic),
              onTap: () {
                Navigator.pop(ctx);
                unawaited(
                  cubit.pinFactFromMessage(
                    sourceMessageId: message.id,
                    factText: text,
                    visibility: BeaconFactCardVisibilityBits.public,
                  ),
                );
              },
            ),
            ListTile(
              title: Text(l10n.beaconRoomPinFactRoomOnly),
              onTap: () {
                Navigator.pop(ctx);
                unawaited(
                  cubit.pinFactFromMessage(
                    sourceMessageId: message.id,
                    factText: text,
                    visibility: BeaconFactCardVisibilityBits.room,
                  ),
                );
              },
            ),
            Padding(
              padding: EdgeInsets.symmetric(horizontal: ctx.tt.screenHPadding),
              child: Align(
                alignment: AlignmentDirectional.centerEnd,
                child: TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: Text(l10n.buttonCancel),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _openChildRequestComposerFromMessage(
    BuildContext context,
    RoomCubit cubit,
    RoomMessage message,
  ) {
    unawaited(
      GetIt.I<AppNavigator>().createBeacon(
        parentBeaconId: cubit.state.beaconId,
        sourceMessageId: message.id,
      ),
    );
  }

  Future<void> _copyMessageText(
    BuildContext context,
    L10n l10n,
    RoomMessage message,
  ) async {
    final ok = await copyTextToClipboard(message.body.trim());
    if (!ok || !context.mounted) return;
    showSnackBar(context, text: l10n.beaconRoomCopiedToClipboard);
  }

  Future<void> _showUpdatePlanFromMessageSheet(
    BuildContext context,
    RoomCubit cubit,
    L10n l10n,
    RoomMessage message,
  ) async {
    final body = message.body.trim();
    if (body.isEmpty) {
      if (!context.mounted) return;
      showSnackBar(context, text: l10n.beaconRoomPinFactDisabledEmpty);
      return;
    }
    // On a character boundary, never half an emoji (#343).
    final initialText = CodeUnitLengthLimitingTextInputFormatter.truncate(
      body,
      kBeaconRoomCurrentLineMaxLength,
    );
    final saved = await _editPlanLine(
      context,
      cubit,
      l10n,
      initialText: initialText,
    );
    if (saved) widget.onCoordinationSaved?.call();
  }

  /// Chat lines for this Request (#825).
  List<RoomMessage> _filterDiscussionMessages(List<RoomMessage> messages) {
    if (widget.closureHadNoFinalCheck != true) return messages;
    return omitSkippedFinalCheckStatusLines(messages);
  }
}

/// Standalone "Update plan" text sheet, from the beacon app-bar overflow
/// menu.
Future<void> showBeaconRoomUpdatePlanSheet(
  BuildContext context,
  RoomCubit cubit,
  L10n l10n,
) => _editPlanLine(
  context,
  cubit,
  l10n,
  initialText: cubit.state.roomState?.currentLine ?? '',
);

/// Opens the "Update plan" sheet and saves the line on top of the revision
/// it opened with. When someone changed the line meanwhile, the room already
/// shows theirs; the sheet opens again with the person's text and the newer
/// line in a note, and saving re-applies it on top of the newer revision
/// (#517). Returns whether a save went through (false when closed or
/// refused and not re-applied).
Future<bool> _editPlanLine(
  BuildContext context,
  RoomCubit cubit,
  L10n l10n, {
  required String initialText,
  bool allowEmpty = false,
}) async {
  var text = initialText;
  var baseRevision = cubit.state.roomState?.currentLineRevision ?? 0;
  String? notice;
  while (true) {
    final plan = await showTenturaAdaptiveSheet<String>(
      context: context,
      useRootNavigator: true,
      enableDrag: false,
      builder: (ctx) => _BeaconRoomTextBottomSheet(
        title: l10n.beaconRoomActionUpdatePlan,
        hintText: l10n.beaconRoomStripCurrentLineLabel,
        initialText: text,
        maxLength: kBeaconRoomCurrentLineMaxLength,
        allowEmpty: allowEmpty,
        notice: notice,
      ),
    );
    if (plan == null || (!allowEmpty && plan.isEmpty) || !context.mounted) {
      return false;
    }
    final refused = await cubit.updatePlan(plan, baseRevision: baseRevision);
    if (refused == null) return true;
    if (!context.mounted) return false;
    text = plan;
    baseRevision = refused.currentRevision;
    notice = refused.toL10n(l10n.localeName);
  }
}

/// Caps sheet content to the modal height and scrolls inside it (#809).
Widget _boundedRoomActionSheet({
  required BuildContext context,
  required List<Widget> children,
}) {
  final tt = context.tt;
  return Align(
    alignment: Alignment.topCenter,
    child: ConstrainedBox(
      constraints: BoxConstraints(
        maxWidth: tt.contentMaxWidth ?? double.infinity,
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final maxHeight = constraints.maxHeight.isFinite
              ? constraints.maxHeight
              : MediaQuery.sizeOf(context).height * 0.9;
          return ConstrainedBox(
            constraints: BoxConstraints(maxHeight: maxHeight),
            child: SafeArea(
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: children,
                ),
              ),
            ),
          );
        },
      ),
    ),
  );
}

class _BeaconRoomTextBottomSheet extends StatefulWidget {
  const _BeaconRoomTextBottomSheet({
    required this.title,
    required this.hintText,
    this.initialText = '',
    this.maxLength,
    this.requireChange = false,
    this.allowEmpty = true,
    this.notice,
  });

  final String title;
  final String hintText;
  final String initialText;
  final int? maxLength;

  /// Shown under the field until the person edits, e.g. that someone changed
  /// the next step meanwhile (#517).
  final String? notice;

  /// Save stays off until the text differs from [initialText] (#483).
  final bool requireChange;

  /// False keeps Save off for blank text (#483).
  final bool allowEmpty;

  @override
  State<_BeaconRoomTextBottomSheet> createState() =>
      _BeaconRoomTextBottomSheetState();
}

class _BeaconRoomTextBottomSheetState
    extends State<_BeaconRoomTextBottomSheet> {
  late final TextEditingController _controller;

  late String? _notice = widget.notice;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialText)
      // Caret after the text, so typing continues it (#483).
      ..selection = TextSelection.collapsed(offset: widget.initialText.length);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  bool get _isDirty => _controller.text.trim() != widget.initialText.trim();

  bool get _canSave =>
      (!widget.requireChange || _isDirty) &&
      (widget.allowEmpty || _controller.text.trim().isNotEmpty);

  @override
  Widget build(BuildContext context) {
    final tt = context.tt;
    final bottom = MediaQuery.viewInsetsOf(context).bottom;
    return TenturaSheetDismissGuard(
      isDirty: _isDirty,
      useRootNavigator: true,
      child: Padding(
        padding: EdgeInsets.only(
          left: tt.screenHPadding,
          right: tt.screenHPadding,
          top: tt.sectionGap,
          bottom: bottom + tt.sectionGap,
        ),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                widget.title,
                style: Theme.of(context).textTheme.titleMedium,
              ),
              SizedBox(height: tt.rowGap),
              TextField(
                controller: _controller,
                autofocus: true,
                maxLines: widget.maxLength != null ? 2 : 6,
                minLines: widget.maxLength != null ? 1 : 3,
                maxLength: widget.maxLength,
                // Code units, as the server counts the plan line (#343).
                inputFormatters: [
                  if (widget.maxLength != null)
                    CodeUnitLengthLimitingTextInputFormatter(
                      widget.maxLength!,
                    ),
                ],
                buildCounter: widget.maxLength == null
                    ? null
                    : (
                        context, {
                        required currentLength,
                        required isFocused,
                        required maxLength,
                      }) => Text(
                        '${_controller.text.length}/$maxLength',
                        style: TenturaText.withTabular(
                          TenturaText.bodySmall(context.tt.textMuted),
                        ),
                      ),
                decoration: InputDecoration(
                  hintText: widget.hintText,
                  errorText: _notice,
                  errorMaxLines: 4,
                ),
                onChanged: (_) => setState(() => _notice = null),
              ),
              SizedBox(height: tt.sectionGap),
              TenturaSheetActions(
                cancelLabel: L10n.of(context)!.buttonCancel,
                // Same discard check as the scrim and Escape.
                onCancel: () => unawaited(
                  TenturaSheetDismissGuard.requestClose(
                    context,
                    isDirty: _isDirty,
                    useRootNavigator: true,
                  ),
                ),
                primaryLabel: MaterialLocalizations.of(context).saveButtonLabel,
                onPrimary: _canSave
                    ? () => Navigator.of(context).pop(_controller.text.trim())
                    : null,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// An open blocker pinned over the chat.
class _PinnedBlockerRow extends StatelessWidget {
  const _PinnedBlockerRow({required this.state});

  final RoomState state;

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final tt = context.tt;
    final blockerText = beaconRoomBlockerText(
      l10n,
      roomState: state.roomState,
      openBlocker: state.openCoordinationBlocker,
    );

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(
            tt.screenHPadding,
            tt.rowGap,
            tt.screenHPadding,
            tt.rowGap,
          ),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: tt.surface,
              borderRadius: BorderRadius.circular(tt.cardRadius),
              border: Border.all(color: tt.borderSubtle),
            ),
            child: Padding(
              padding: tt.cardPadding,
              child: HudLabeledMultiline(
                leadingIcon: BeaconHudRowIcons.now,
                semanticsLabel: l10n.beaconHudNowLabel,
                text: blockerText ?? '',
                mutedColor: tt.textMuted,
                primaryMaxLines: 1,
                showTruncationHint: false,
              ),
            ),
          ),
        ),
        const TenturaHairlineDivider(),
      ],
    );
  }
}

/// Post rooms: the root excerpt (tap scrolls to the root message) and, for a
/// recipient the Post was forwarded to, who forwarded it and their note; for a
/// recipient the author sent it to, only who started the chat (#667).
/// An archived Post's room in place of the composer: why nothing can be
/// written, and «Оформить запрос» to carry the conversation on in a Request.
class _ArchivedPostComposerBar extends StatelessWidget {
  const _ArchivedPostComposerBar({required this.expired, this.onBudRequest});

  final bool expired;

  /// Null when budding is off.
  final VoidCallback? onBudRequest;

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final tt = context.tt;
    final onBud = onBudRequest;
    return SafeArea(
      top: false,
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: tt.screenHPadding,
          vertical: tt.rowGap,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TenturaInsetBox(
              child: Text(
                expired
                    ? l10n.postExpiredComposerNotice
                    : l10n.postArchivedComposerHint,
                key: const Key('Room.PostArchivedHint'),
                textAlign: TextAlign.center,
                style: TenturaText.bodySmall(tt.textMuted),
              ),
            ),
            if (onBud != null) ...[
              SizedBox(height: tt.tightGap),
              FilledButton.tonalIcon(
                key: const Key('Room.PostArchivedBudAction'),
                onPressed: onBud,
                icon: const Icon(Icons.subdirectory_arrow_right_outlined),
                label: Text(l10n.postBudAction),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
