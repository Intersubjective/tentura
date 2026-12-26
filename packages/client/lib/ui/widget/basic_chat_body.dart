import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderAbstractViewport;
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

import 'package:tentura/app/platform/text_input_focus.dart';
import 'package:tentura/app/platform/web_safe_text_field_enabled.dart';
import 'package:tentura/data/repository/clipboard_image_repository.dart';
import 'package:tentura/data/repository/image_repository.dart';
import 'package:tentura/design_system/components/room_message_bubble_shape.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/coordination_item.dart';
import 'package:tentura/domain/entity/beacon_room_consts.dart';
import 'package:tentura/domain/entity/beacon_participant.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/entity/room_message.dart';
import 'package:tentura/domain/entity/room_message_attachment.dart';
import 'package:tentura/domain/entity/room_message_hierarchy_payload.dart';
import 'package:tentura/domain/entity/room_pending_upload.dart';
import 'package:tentura/features/beacon_threads/domain/use_case/room_send_outbox.dart';
import 'package:tentura/features/beacon_threads/ui/util/room_reply_excerpt.dart';
import 'package:tentura/features/beacon_threads/ui/widget/mention_suggestions_overlay.dart';
import 'package:tentura/features/beacon_threads/ui/widget/mention_text_controller.dart';
import 'package:tentura/features/beacon_threads/ui/widget/participants_matching_mention_query.dart';
import 'package:tentura/features/beacon_threads/ui/widget/room_date_separator.dart';
import 'package:tentura/features/emoji/domain/emoji_catalog.dart';
import 'package:tentura/features/emoji/ui/widget/emoji_picker_button.dart';
import 'package:tentura/domain/entity/beacon_fact_card.dart';
import 'package:tentura/features/beacon_threads/domain/room_host.dart';
import 'package:tentura/features/beacon_threads/domain/room_message_receipt.dart';
import 'package:tentura/features/beacon_threads/ui/widget/room_message_tile.dart';
import 'package:tentura/features/beacon_threads/ui/widget/room_attachment_widgets.dart';
import 'package:tentura/features/beacon_threads/ui/widget/room_pinned_fact_visibility_mark.dart';
import 'package:tentura/features/beacon_threads/ui/widget/room_unread_divider.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/widget/chat_reading_anchor.dart';
import 'package:tentura/ui/widget/one_node_button.dart';
import 'package:tentura/ui/widget/pending_attachments.dart';
import 'package:tentura/ui/test_ids.dart';
import 'package:tentura/ui/util/copy_text_to_clipboard.dart';
import 'package:tentura/ui/util/snack_bar_clearance.dart';
import 'package:tentura/ui/util/ui_utils.dart';

/// Projection of the session outbox and the room actions exposed to the composer.
typedef RoomComposerSends = ({
  RoomOutboxView view,
  Future<bool>? Function(
    String,
    List<RoomPendingUpload>,
    List<CommittedMention>,
  )
  submit,
  ValueChanged<String> retry,
  ValueChanged<String> cancel,
  ValueChanged<String> restored,
});

/// True when [message] is a `childCreated` notice whose promotion source is
/// already in [loadedMessageIds] — the source bubble owns the preview card.
/// A Post bud notice is the only link to that Request in Post Chat.
bool isRedundantChildCreatedNotice(
  RoomMessage message,
  Set<String> loadedMessageIds,
) {
  final payload = message.hierarchyPayload;
  if (payload is! RoomMessageHierarchyChildCreated) return false;
  if (payload.isPostBud) return false;
  final sourceMessageId = payload.sourceMessageId;
  return sourceMessageId != null && loadedMessageIds.contains(sourceMessageId);
}

/// Shared chat surface: scroll + message list + composer. Cubit-agnostic;
/// callers supply data and callbacks.
class BasicChatBody extends StatefulWidget {
  const BasicChatBody({
    required this.messages,
    required this.myProfile,
    required this.participants,
    required this.isLoading,
    this.onSend,
    this.onSendWithMentions,
    this.hasError = false,
    this.errorText = '',
    this.firstUnreadIndex = -1,
    this.firstUnreadMessageId,
    this.unreadCount = 0,
    this.unreadBandMessageId,
    this.unreadBandCount,
    this.onMarkSeenNearBottom,
    this.onMessageActions,
    this.onReply,
    this.onJumpToReply,
    this.replyTarget,
    this.onCancelReply,
    this.onPickFact,
    this.onCreatePoll,
    this.onCreateBaton,
    this.pendingQuotedFact,
    this.onCancelQuotedFact,
    this.composerPrefill,
    this.composerPrefillSeq = 0,
    this.onComposerPrefillApplied,
    this.onToggleReaction,
    this.onOpenFileAttachment,
    this.onVotePoll,
    this.onBatonRespond,
    this.onBatonPartnerRespond,
    this.onBatonSelect,
    this.onBatonCancel,
    this.header,
    this.headerBuilder,
    this.emptyPlaceholder,
    this.imageRepository,
    this.clipboardImageRepository,
    this.enableComposerAttachments = true,
    this.enableParticipantMentions = true,
    this.composerReadOnlyHint,
    this.composerReplacement,
    this.composerSendEnabled = true,
    this.composerSendFailedOffline = false,
    this.composerSendUnconfirmed = false,
    this.composerSends,
    this.onComposerContentChanged,
    this.onComposerTextChanged,
    this.aboveComposer,
    this.jumpFabHeroTag = 'basic_chat_jump_latest',
    this.onScrollToPromoteSource,
    this.onOpenCoordinationItem,
    this.hideCoordinationLifecycleFooter = false,
    this.pinnedFactForMessage,
    this.pendingJumpMessageId,
    this.receiptIndex,
    this.capabilities = const RoomCapabilities.request(),
    this.requestAuthorId = '',
    this.requestAuthor,
    this.pollsClosed = false,
    this.hideUntilViewportPositioned = false,
    this.onReadingAnchorChanged,
    this.messageListHeader,
    this.composerWriteHint,
    this.onListScrollPixelsChanged,
    super.key,
  });

  final List<RoomMessage> messages;

  final Profile myProfile;

  final List<BeaconParticipant> participants;

  final bool isLoading;

  final bool hasError;

  final String errorText;

  /// Logical unread-list position (see `RoomState.firstUnreadIndex`); retained for
  /// callers that still key off an index. Divider placement uses
  /// [firstUnreadMessageId], not this value.
  final int firstUnreadIndex;

  /// When set with [unreadCount] > 0, the unread divider is rendered immediately
  /// before this message id in the physical [messages] list (pins may precede it).
  final String? firstUnreadMessageId;

  /// Live unread count (jump button badge).
  final int unreadCount;

  /// The «Unread · N» band when it is kept apart from the live unread state
  /// (the room keeps it for the visit, #528). With [unreadBandCount] null the
  /// band follows [firstUnreadMessageId] and [unreadCount].
  final String? unreadBandMessageId;

  final int? unreadBandCount;

  final Future<void> Function()? onMarkSeenNearBottom;

  final void Function(RoomMessage message, {required bool hasPromotedChild})?
  onMessageActions;

  final void Function(RoomMessage message)? onReply;

  final void Function(String messageId)? onJumpToReply;

  final RoomMessage? replyTarget;

  final VoidCallback? onCancelReply;

  /// Invoked when the composer's attach-menu "Fact" item is tapped; hidden
  /// from the menu when null.
  final VoidCallback? onPickFact;

  /// Attach-menu "Poll" item; hidden when null.
  final VoidCallback? onCreatePoll;

  /// Attach-menu "Who'll take it?" item; hidden when null.
  final VoidCallback? onCreateBaton;

  /// Fact quoted into the composer, pending send.
  final BeaconFactCard? pendingQuotedFact;

  final VoidCallback? onCancelQuotedFact;

  /// Text another surface asked to put into the composer; applied once per
  /// [composerPrefillSeq], then [onComposerPrefillApplied] is called.
  final String? composerPrefill;

  final int composerPrefillSeq;

  final VoidCallback? onComposerPrefillApplied;

  final Future<void> Function(String messageId, String emoji)? onToggleReaction;

  final Future<void> Function(RoomMessageAttachment attachment)?
  onOpenFileAttachment;

  final Future<void> Function(
    String messageId,
    String pollingId,
    List<String> variantIds, {
    int? score,
  })?
  onVotePoll;

  final void Function(
    String messageId,
    String batonId,
    bool canHelp, {
    String? partnerUserId,
  })?
  onBatonRespond;

  final void Function(
    String messageId,
    String batonId,
    String inviterUserId, {
    required bool accept,
  })?
  onBatonPartnerRespond;

  final void Function(String messageId, String batonId, String? userId)?
  onBatonSelect;

  final void Function(String messageId, String batonId)? onBatonCancel;

  final Future<bool> Function(String body, List<RoomPendingUpload> uploads)?
  onSend;

  final Future<bool> Function(
    String body,
    List<RoomPendingUpload> uploads,
    List<CommittedMention> mentions,
  )?
  onSendWithMentions;

  final Widget? header;

  /// Builds a scrollable header that can listen for the same flash as a
  /// message tile. A short header keeps its natural height.
  final Widget Function(ValueListenable<String?> highlightedMessageId)?
  headerBuilder;

  /// Inserted as the first row of the message list (below [header]).
  final Widget? messageListHeader;

  /// When the composer is writable, replaces the default room composer hint.
  final String? composerWriteHint;

  /// Notified when the message [ScrollController] pixel offset changes.
  final ValueChanged<double>? onListScrollPixelsChanged;

  final Widget? emptyPlaceholder;

  final ImageRepository? imageRepository;

  final ClipboardImageRepository? clipboardImageRepository;

  final bool enableComposerAttachments;

  final bool enableParticipantMentions;

  /// When non-null, the composer is visible but disabled and shows this hint.
  final String? composerReadOnlyHint;

  /// When non-null, replaces an empty composer or sits above its locked draft.
  final Widget? composerReplacement;

  /// Host gate on top of the composer's own rules: false disables Send.
  final bool composerSendEnabled;

  /// The last send failed for lack of a connection (#513): the composer
  /// shows «Not sent» with Retry while it still holds that text.
  final bool composerSendFailedOffline;

  /// The last send timed out unconfirmed (#654): «Not confirmed» with Retry.
  final bool composerSendUnconfirmed;

  final RoomComposerSends? composerSends;

  /// Reports whether the composer holds text or an attachment, on change.
  final ValueChanged<bool>? onComposerContentChanged;

  /// The composer's text on every edit (typing indicator).
  final ValueChanged<String>? onComposerTextChanged;

  /// A line shown right above the composer (e.g. who is typing). It has its
  /// place under the last message, so the messages do not move when it comes
  /// and goes.
  final Widget? aboveComposer;

  /// Distinct [FloatingActionButton.small] hero tag when multiple chat bodies
  /// might exist in the same navigator context.
  final String jumpFabHeroTag;

  /// Telegram-style promote pin row → scrolls to the linked source message.
  final void Function(String messageId)? onScrollToPromoteSource;

  final void Function(CoordinationItem item)? onOpenCoordinationItem;

  final bool hideCoordinationLifecycleFooter;

  /// Active pinned fact originating from a message, if any.
  final BeaconFactCard? Function(RoomMessage message)? pinnedFactForMessage;

  /// When non-null, suppresses pruning of that message's [GlobalKey] during
  /// an in-flight jump scroll.
  final String? pendingJumpMessageId;

  /// Per-emission sender receipt lookup for own messages (discussion read watermarks).
  final RoomReceiptIndex? receiptIndex;

  /// Request-only features passed down to each [RoomMessageTile].
  final RoomCapabilities capabilities;

  /// The Request author, for the "Author" mark of rooms that show it.
  final String requestAuthorId;
  final Profile? requestAuthor;

  /// The Request is final (read-only): polls show their results to
  /// everyone and take no votes (#609).
  final bool pollsClosed;

  /// Keeps the message list invisible until [BasicChatBodyState.
  /// onRoomDataChangedForViewport] has placed it (first unread or bottom), so
  /// the top of the history never flashes before the jump.
  final bool hideUntilViewportPositioned;

  /// The message the reader is at, each time the list comes to rest; hand it
  /// back to [BasicChatBodyState.onRoomDataChangedForViewport] to reopen there.
  /// Null while the reader is at the end: they follow the conversation, so
  /// the list reopens at the first unread or latest message, including
  /// messages that arrived while it was closed.
  final ValueChanged<ChatReadingAnchor?>? onReadingAnchorChanged;

  @override
  State<BasicChatBody> createState() => BasicChatBodyState();
}

class _ChatMessageRowKey extends ValueKey<String> {
  const _ChatMessageRowKey(super.value);
}

class BasicChatBodyState extends State<BasicChatBody> {
  final Map<String, GlobalKey> _messageKeys = {};
  final ScrollController _scrollController = ScrollController();
  final ValueNotifier<String?> _highlightedMessageId = ValueNotifier<String?>(
    null,
  );

  static const _highlightDuration = Duration(milliseconds: 1200);

  Timer? _highlightTimer;

  bool _showJumpFab = false;
  bool _viewportScrollDone = false;

  /// Exposed for tests verifying per-tile highlight without list [setState].
  /// The row that has, or had, the unread band: when the band goes, the
  /// messages under it ease up instead of jumping.
  String? _bandSlotMessageId;

  ValueListenable<String?> get highlightedMessageId => _highlightedMessageId;

  @visibleForTesting
  bool debugHasMessageKey(String id) => _messageKeys.containsKey(id);

  final GlobalKey<_BeaconRoomComposerState> _composerKey =
      GlobalKey<_BeaconRoomComposerState>();

  /// Last [KeyEventResult] returned for Escape while the composer is focused.
  @visibleForTesting
  KeyEventResult? get debugLastComposerEscapeKeyResult =>
      _composerKey.currentState?.debugLastComposerEscapeKeyResult;

  GlobalKey _messageKey(String id) =>
      _messageKeys.putIfAbsent(id, GlobalKey.new);

  bool get isViewportScrollDone => _viewportScrollDone;

  bool get _listHidden =>
      widget.hideUntilViewportPositioned && !_viewportScrollDone;

  /// Initial viewport scroll: back to [readingAnchor] when its message is
  /// loaded, else first unread or bottom. Used by beacon room.
  void onRoomDataChangedForViewport({
    required String? firstUnreadMessageId,
    required bool messagesEmpty,
    ChatReadingAnchor? readingAnchor,
  }) {
    if (_viewportScrollDone) return;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      if (readingAnchor != null &&
          widget.messages.any((m) => m.id == readingAnchor.messageId)) {
        _restoreReadingAnchor(readingAnchor, 0);
        return;
      }
      await _viewportScrollAttempt(firstUnreadMessageId, messagesEmpty, 0);
    });
  }

  /// The row of message [id] and its top in viewport coordinates, when built.
  ({RenderBox row, double offset})? _rowInViewport(String id) {
    final row = _messageKeys[id]?.currentContext?.findRenderObject();
    if (row is! RenderBox || !row.attached || !_scrollController.hasClients) {
      return null;
    }
    final top = RenderAbstractViewport.of(row).getOffsetToReveal(row, 0).offset;
    return (row: row, offset: top - _scrollController.position.pixels);
  }

  /// Puts the anchor's row back at its offset. Lazy-list extents are
  /// estimates, so re-check across frames until the position holds.
  void _restoreReadingAnchor(ChatReadingAnchor anchor, int pass) {
    if (!mounted || _viewportScrollDone) return;
    final offset = _rowInViewport(anchor.messageId)?.offset;
    if (offset == null) {
      _jumpTowardsMessage(anchor.messageId);
    } else {
      final pos = _scrollController.position;
      final target = (pos.pixels + offset - anchor.offset).clamp(
        pos.minScrollExtent,
        pos.maxScrollExtent,
      );
      if ((pos.pixels - target).abs() < 0.5) {
        _onMessageListScroll();
        _markViewportScrollDone();
        return;
      }
      _scrollController.jumpTo(target);
    }
    if (pass >= 24) {
      _markViewportScrollDone();
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _restoreReadingAnchor(anchor, pass + 1),
    );
  }

  /// The reader came to rest at the very end of the list.
  bool _restingAtEnd = false;

  bool get _atEnd {
    final pos = _scrollController.position;
    return pos.maxScrollExtent - pos.pixels < 0.5;
  }

  void _onScrollRest() {
    if (_scrollController.hasClients) _restingAtEnd = _atEnd;
    _reportReadingAnchor();
  }

  /// Lazy-list extents are estimates: when rows laid out at the end grow the
  /// list under a reader resting there, keep them at the end (the newest
  /// message in full) rather than short of it.
  void _keepRestingAtEnd() {
    // Same rule as the auto-follow: the first positioning and a pending jump
    // own the viewport.
    if (!_restingAtEnd ||
        !_viewportScrollDone ||
        widget.pendingJumpMessageId != null ||
        !_scrollController.hasClients) {
      return;
    }
    final pos = _scrollController.position;
    if (pos.isScrollingNotifier.value || _atEnd) return;
    _scrollController.jumpTo(pos.maxScrollExtent);
    _onMessageListScroll();
  }

  /// Reports the first message row reaching into the viewport, or null at
  /// the end of the list.
  void _reportReadingAnchor() {
    final report = widget.onReadingAnchorChanged;
    if (report == null || !_viewportScrollDone) return;
    if (_scrollController.hasClients && _atEnd) {
      report(null);
      return;
    }
    for (final message in widget.messages) {
      if (_rowInViewport(message.id) case (
        :final row,
        :final offset,
      ) when offset + row.size.height > 0) {
        report((messageId: message.id, offset: offset));
        return;
      }
    }
  }

  static const int _kScrollToMessageMaxPasses = 48;

  /// Scrolls so the row with the given message id is on screen. Off-screen rows may not be
  /// built yet, so we jump `ScrollController` to an estimated offset and
  /// retry across frames (same idea as `_viewportScrollAttempt`).
  /// Returns keyboard focus to the discussion composer (e.g. after an edit
  /// sheet closes) so the user can keep typing without clicking.
  void focusComposer() => _composerKey.currentState?.requestComposerFocus();

  /// Reveals the top of the chat, optionally flashing its pinned message.
  void scrollToTop({String? highlightMessageId}) {
    if (_scrollController.hasClients) {
      _scrollController.jumpTo(_scrollController.position.minScrollExtent);
    }
    if (highlightMessageId != null) {
      // The explicit jump owns the viewport even during the first load.
      if (!_viewportScrollDone) _markViewportScrollDone();
      _highlightMessage(highlightMessageId);
    }
  }

  void _highlightMessage(String id) {
    _highlightTimer?.cancel();
    _highlightedMessageId.value = id;
    _highlightTimer = Timer(_highlightDuration, () {
      _highlightedMessageId.value = null;
    });
  }

  Future<bool> scrollToMessage(String id) async {
    for (var pass = 0; pass < _kScrollToMessageMaxPasses; pass++) {
      if (!mounted) {
        return false;
      }
      final ctx = _messageKeys[id]?.currentContext;
      if (ctx != null && ctx.mounted) {
        await Scrollable.ensureVisible(
          ctx,
          duration: const Duration(milliseconds: 280),
          curve: Curves.easeOut,
          alignment: 0.12,
        );
        _highlightMessage(id);
        return true;
      }

      final idx = widget.messages.indexWhere((m) => m.id == id);
      if (idx < 0) {
        return false;
      }

      if (!_scrollController.hasClients) {
        await WidgetsBinding.instance.endOfFrame;
        continue;
      }

      final pos = _scrollController.position;
      final n = widget.messages.length;
      final denom = n <= 1 ? 1.0 : (n - 1).toDouble();
      final targetPx = ((idx / denom) * pos.maxScrollExtent).clamp(
        pos.minScrollExtent,
        pos.maxScrollExtent,
      );

      if ((pos.pixels - targetPx).abs() > 6) {
        _scrollController.jumpTo(targetPx);
      } else {
        final up = (pos.pixels - pos.viewportDimension * 0.2).clamp(
          pos.minScrollExtent,
          pos.maxScrollExtent,
        );
        if (up < pos.pixels - 1) {
          _scrollController.jumpTo(up);
        }
      }
      await WidgetsBinding.instance.endOfFrame;
    }
    return false;
  }

  void _onMessageListScroll() {
    if (!mounted || !_scrollController.hasClients) return;
    final pos = _scrollController.position;
    widget.onListScrollPixelsChanged?.call(pos.pixels);
    final fromBottom = pos.maxScrollExtent - pos.pixels;
    final showJump = fromBottom > 56;
    if (showJump != _showJumpFab) {
      setState(() => _showJumpFab = showJump);
    }
    if (fromBottom <= 12) {
      final fn = widget.onMarkSeenNearBottom;
      if (fn != null) {
        unawaited(fn());
      }
    }
  }

  Future<void> _viewportScrollAttempt(
    String? firstUnreadMessageId,
    bool messagesEmpty,
    int pass,
  ) async {
    if (!mounted || _viewportScrollDone) return;
    // A linked message owns the viewport (see [scrollToTop]).
    if (widget.pendingJumpMessageId != null) {
      _markViewportScrollDone();
      return;
    }

    if (firstUnreadMessageId != null) {
      final target = _messageKeys[firstUnreadMessageId]?.currentContext;
      if (target != null) {
        // Instant: the list may still be hidden, and an animated scroll from
        // the top reads as a flash of old history.
        await Scrollable.ensureVisible(target, alignment: 0.12);
        _onMessageListScroll();
        _markViewportScrollDone();
        return;
      }
      // Lazy list: the target row isn't built until we're near it.
      _jumpTowardsMessage(firstUnreadMessageId);
      if (pass < 24) {
        WidgetsBinding.instance.addPostFrameCallback((_) async {
          if (!mounted) return;
          await _viewportScrollAttempt(
            firstUnreadMessageId,
            messagesEmpty,
            pass + 1,
          );
        });
      } else {
        _markViewportScrollDone();
      }
      return;
    }

    if (messagesEmpty) {
      _markViewportScrollDone();
      return;
    }

    if (_scrollController.hasClients) {
      final pos = _scrollController.position;
      // Lazy-list extents are estimates: jumping builds the tail and moves
      // maxScrollExtent, so re-check next frame until the jump sticks.
      if ((pos.pixels - pos.maxScrollExtent).abs() >= 0.5 && pass < 24) {
        _scrollController.jumpTo(pos.maxScrollExtent);
        WidgetsBinding.instance.addPostFrameCallback((_) async {
          if (!mounted) return;
          await _viewportScrollAttempt(
            firstUnreadMessageId,
            messagesEmpty,
            pass + 1,
          );
        });
        return;
      }
      _onMessageListScroll();
      _markViewportScrollDone();
      await _invokeMarkSeenNearBottom();
      return;
    }

    if (pass < 24) {
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        if (!mounted) return;
        await _viewportScrollAttempt(
          firstUnreadMessageId,
          messagesEmpty,
          pass + 1,
        );
      });
    } else {
      _markViewportScrollDone();
    }
  }

  void _markViewportScrollDone() {
    if (mounted && !_viewportScrollDone) {
      setState(() => _viewportScrollDone = true);
      _reportReadingAnchor();
    }
  }

  /// Jumps to an index-proportional offset so a not-yet-built row gets laid
  /// out; [_viewportScrollAttempt] then finishes with `ensureVisible`.
  void _jumpTowardsMessage(String id) {
    if (!_scrollController.hasClients) return;
    final idx = widget.messages.indexWhere((m) => m.id == id);
    if (idx < 0) return;
    final pos = _scrollController.position;
    final n = widget.messages.length;
    final denom = n <= 1 ? 1.0 : (n - 1).toDouble();
    final targetPx = ((idx / denom) * pos.maxScrollExtent).clamp(
      pos.minScrollExtent,
      pos.maxScrollExtent,
    );
    if ((pos.pixels - targetPx).abs() > 6) {
      _scrollController.jumpTo(targetPx);
    }
  }

  Future<void> _invokeMarkSeenNearBottom() async {
    final fn = widget.onMarkSeenNearBottom;
    if (fn != null) {
      await fn();
    }
  }

  Future<void> _jumpToLatest() async {
    if (!_scrollController.hasClients) return;
    await _scrollController.animateTo(
      _scrollController.position.maxScrollExtent,
      duration: const Duration(milliseconds: 280),
      curve: Curves.easeOut,
    );
    _onMessageListScroll();
    await _invokeMarkSeenNearBottom();
  }

  /// After the list grows (own send, or inbound while near bottom) or the
  /// newest row changes near the bottom, pin to the new max extent once layout
  /// has applied. Jump — not animate — so we don't undershoot a
  /// maxScrollExtent that updates mid-animation.
  void _followLatestAfterLayout() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scrollController.hasClients) return;
      _scrollController.jumpTo(_scrollController.position.maxScrollExtent);
      _onMessageListScroll();
      unawaited(_invokeMarkSeenNearBottom());
    });
  }

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onMessageListScroll);
    WidgetsBinding.instance.addPostFrameCallback((_) => _onMessageListScroll());
  }

  @override
  void didUpdateWidget(covariant BasicChatBody oldWidget) {
    super.didUpdateWidget(oldWidget);

    final currentIds = widget.messages.map((m) => m.id).toSet();
    final pending = widget.pendingJumpMessageId;
    _messageKeys.removeWhere(
      (id, _) => !currentIds.contains(id) && id != pending,
    );

    // Initial viewport (first unread / bottom) owns the first scroll; only
    // auto-follow after that so we don't fight unread targeting.
    if (!_viewportScrollDone) return;
    if (pending != null) return;
    final oldLen = oldWidget.messages.length;
    final newLen = widget.messages.length;
    if (newLen < oldLen || newLen == 0) return;

    final newest = widget.messages.last;
    // Same length but the newest row changed: e.g. an own send's images arrive
    // with the server row after the caption-only optimistic row was shown.
    final newestChanged = newLen == oldLen && newest != oldWidget.messages.last;
    if (newLen == oldLen && !newestChanged) return;

    final mine = newest.authorId == widget.myProfile.id;
    final nearBottom =
        !_scrollController.hasClients ||
        (_scrollController.position.maxScrollExtent -
                _scrollController.position.pixels) <=
            56;
    if (!nearBottom && (newLen == oldLen || !mine)) return;
    _followLatestAfterLayout();
  }

  @override
  void dispose() {
    _highlightTimer?.cancel();
    _highlightedMessageId.dispose();
    _scrollController
      ..removeListener(_onMessageListScroll)
      ..dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final messages = widget.messages;
    final showListContent = !widget.hasError || messages.isNotEmpty;

    final childIdFromNoticeBySource = <String, String>{};
    final loadedMessageIds = <String>{};
    for (final m in messages) {
      loadedMessageIds.add(m.id);
      final payload = m.hierarchyPayload;
      if (payload is RoomMessageHierarchyChildCreated) {
        final sourceMessageId = payload.sourceMessageId;
        if (sourceMessageId != null) {
          childIdFromNoticeBySource[sourceMessageId] = payload.childBeaconId;
        }
      }
    }

    String? promotedChildFor(RoomMessage message) =>
        message.promotedChildBeaconId ?? childIdFromNoticeBySource[message.id];

    // Hide redundant notices after collecting their child IDs for the footer.
    final visibleMessages = [
      for (final m in messages)
        if (!isRedundantChildCreatedNotice(m, loadedMessageIds)) m,
    ];

    // If the unread band targeted a skipped notice, attach it to the next
    // visible row so we do not drop the band entirely.
    final bandCount = widget.unreadBandCount ?? widget.unreadCount;
    var unreadBandMessageId = widget.unreadBandCount == null
        ? widget.firstUnreadMessageId
        : widget.unreadBandMessageId;
    if (unreadBandMessageId != null) {
      final unreadIdx = messages.indexWhere((m) => m.id == unreadBandMessageId);
      if (unreadIdx >= 0 &&
          isRedundantChildCreatedNotice(
            messages[unreadIdx],
            loadedMessageIds,
          )) {
        unreadBandMessageId = null;
        for (var j = unreadIdx + 1; j < messages.length; j++) {
          if (!isRedundantChildCreatedNotice(
            messages[j],
            loadedMessageIds,
          )) {
            unreadBandMessageId = messages[j].id;
            break;
          }
        }
      }
    }

    if (unreadBandMessageId != null && bandCount > 0) {
      _bandSlotMessageId = unreadBandMessageId;
    }

    final listHeader = widget.messageListHeader;
    final emptyPlaceholder = widget.emptyPlaceholder;
    final listHeaderCount = listHeader == null ? 0 : 1;
    final messageRowIndices = {
      for (final (index, message) in visibleMessages.indexed)
        message.id: index + listHeaderCount,
    };
    final onMessageActions = widget.onMessageActions;
    final scrollableHeader = widget.headerBuilder?.call(_highlightedMessageId);

    return TenturaChatColumn(
      child: LayoutBuilder(
        builder: (context, constraints) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (scrollableHeader == null) ?widget.header,
            _expandTimeline(
              scrollableHeader,
              child: !showListContent
                  ? Center(child: Text(widget.errorText))
                  : widget.isLoading && messages.isEmpty
                  ? const Center(
                      child: TenturaCircularProgress(adaptive: true),
                    )
                  : messages.isEmpty && emptyPlaceholder != null
                  ? listHeader == null
                        ? emptyPlaceholder
                        : CustomScrollView(
                            primary: false,
                            slivers: [
                              SliverToBoxAdapter(child: listHeader),
                              SliverFillRemaining(
                                hasScrollBody: false,
                                child: emptyPlaceholder,
                              ),
                            ],
                          )
                  : Stack(
                      clipBehavior: Clip.none,
                      children: [
                        // Laid out but unpainted until positioned, so row
                        // keys resolve for the unread jump.
                        Opacity(
                          opacity: _listHidden ? 0 : 1,
                          child: NotificationListener<ScrollMetricsNotification>(
                            onNotification: (notification) {
                              if (notification.depth == 0) _keepRestingAtEnd();
                              return false;
                            },
                            child: NotificationListener<ScrollEndNotification>(
                              onNotification: (notification) {
                                if (notification.depth == 0) {
                                  _onScrollRest();
                                }
                                return false;
                              },
                              child: ListView.builder(
                                controller: _scrollController,
                                // Small gap so the last bubble (notably a full-width
                                // poll) doesn't sit flush against the composer, which
                                // made its tap target compete with the text field.
                                // Where typing is reported, the line has its
                                // place here.
                                padding: EdgeInsets.only(
                                  bottom: widget.onComposerTextChanged == null
                                      ? kSpacingSmall
                                      : _lineAboveComposerHeight(context),
                                ),
                                itemCount:
                                    visibleMessages.length + listHeaderCount,
                                // Move surviving rows with their overlay semantics
                                // when a refresh changes their positions.
                                findChildIndexCallback: (key) => switch (key) {
                                  _ChatMessageRowKey(:final value) =>
                                    messageRowIndices[value],
                                  _ when key == listHeader?.key => 0,
                                  _ => null,
                                },
                                itemBuilder: (context, i) {
                                  if (listHeader != null && i == 0) {
                                    return listHeader;
                                  }
                                  final msgIndex = i - listHeaderCount;
                                  final m = visibleMessages[msgIndex];
                                  final prev = msgIndex == 0
                                      ? null
                                      : visibleMessages[msgIndex - 1];
                                  final next =
                                      msgIndex + 1 >= visibleMessages.length
                                      ? null
                                      : visibleMessages[msgIndex + 1];
                                  final dateChanged =
                                      prev == null ||
                                      !isSameLocalDay(
                                        prev.createdAt,
                                        m.createdAt,
                                      );
                                  final unreads = bandCount;
                                  final showUnreadBand =
                                      unreads > 0 &&
                                      unreadBandMessageId != null &&
                                      m.id == unreadBandMessageId;
                                  final hasBandSlot =
                                      m.id == _bandSlotMessageId;

                                  final toggle = widget.onToggleReaction;
                                  final vote = widget.onVotePoll;
                                  final promotedChildBeaconId =
                                      widget.capabilities.childPromotion
                                      ? promotedChildFor(m)
                                      : null;
                                  final pinnedFact = widget.pinnedFactForMessage
                                      ?.call(
                                        m,
                                      );
                                  final messageTile = RoomMessageTile(
                                    key: _messageKey(m.id),
                                    message: m,
                                    myProfile: widget.myProfile,
                                    previousMessage: prev,
                                    nextMessage: next,
                                    promotedChildBeaconId:
                                        promotedChildBeaconId,
                                    breakGroupAbove:
                                        dateChanged ||
                                        hasBandSlot ||
                                        (widget.capabilities.childPromotion &&
                                            promotedChildFor(prev) != null),
                                    onActionsPressed: onMessageActions == null
                                        ? null
                                        : (message) => onMessageActions(
                                            message,
                                            hasPromotedChild:
                                                promotedChildBeaconId != null,
                                          ),
                                    onReplyPressed: widget.onReply,
                                    onJumpToReply: widget.onJumpToReply,
                                    onToggleReaction: toggle,
                                    onOpenFileAttachment:
                                        widget.onOpenFileAttachment,
                                    participants: widget.participants,
                                    onVotePoll: vote == null
                                        ? null
                                        : (pollingId, variantIds, {score}) =>
                                              vote(
                                                m.id,
                                                pollingId,
                                                variantIds,
                                                score: score,
                                              ),
                                    onBatonRespond:
                                        widget.onBatonRespond == null
                                        ? null
                                        : (batonId, canHelp, {partnerUserId}) =>
                                              widget.onBatonRespond!(
                                                m.id,
                                                batonId,
                                                canHelp,
                                                partnerUserId: partnerUserId,
                                              ),
                                    onBatonPartnerRespond:
                                        widget.onBatonPartnerRespond == null
                                        ? null
                                        : (
                                            batonId,
                                            inviterUserId, {
                                            required accept,
                                          }) => widget.onBatonPartnerRespond!(
                                            m.id,
                                            batonId,
                                            inviterUserId,
                                            accept: accept,
                                          ),
                                    onBatonSelect: widget.onBatonSelect == null
                                        ? null
                                        : (batonId, userId) =>
                                              widget.onBatonSelect!(
                                                m.id,
                                                batonId,
                                                userId,
                                              ),
                                    onBatonCancel: widget.onBatonCancel == null
                                        ? null
                                        : (batonId) => widget.onBatonCancel!(
                                            m.id,
                                            batonId,
                                          ),
                                    onScrollToPromoteSource:
                                        widget.onScrollToPromoteSource,
                                    onOpenCoordinationItem:
                                        widget.onOpenCoordinationItem,
                                    hideCoordinationLifecycleFooter:
                                        widget.hideCoordinationLifecycleFooter,
                                    pinnedFact:
                                        pinnedFact != null &&
                                            roomPinnedFactIsVisible(pinnedFact)
                                        ? pinnedFact
                                        : null,
                                    highlightedMessageId: _highlightedMessageId,
                                    receipt: widget.receiptIndex?.receiptFor(m),
                                    capabilities: widget.capabilities,
                                    requestAuthorId: widget.requestAuthorId,
                                    requestAuthor: widget.requestAuthor,
                                    pollsClosed: widget.pollsClosed,
                                  );

                                  return Column(
                                    key: _ChatMessageRowKey(m.id),
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      if (dateChanged)
                                        RoomDateSeparator(date: m.createdAt),
                                      if (hasBandSlot)
                                        TenturaAnimatedHeight(
                                          child: showUnreadBand
                                              ? Padding(
                                                  padding:
                                                      const EdgeInsets.symmetric(
                                                        horizontal:
                                                            TenturaSpacing
                                                                .rowGap,
                                                      ),
                                                  child: RoomUnreadDivider(
                                                    unreadCount: unreads,
                                                  ),
                                                )
                                              : const SizedBox.shrink(),
                                        ),
                                      messageTile,
                                    ],
                                  );
                                },
                              ),
                            ),
                          ),
                        ),
                        if (_showJumpFab && !_listHidden)
                          // Over the photo column: at the other edge it would
                          // cover the time and the counts of the messages.
                          PositionedDirectional(
                            start: TenturaSpacing.cardGap,
                            bottom: TenturaSpacing.tight,
                            child: Badge(
                              isLabelVisible: widget.unreadCount > 0,
                              label: Text('${widget.unreadCount}'),
                              child: FloatingActionButton.small(
                                heroTag: widget.jumpFabHeroTag,
                                tooltip: l10n.beaconRoomScrollToLatestTooltip,
                                onPressed: () => unawaited(_jumpToLatest()),
                                child: const Icon(
                                  Icons.arrow_downward_rounded,
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
            ),
            // The composer is the room's primary action at the body bottom:
            // notice bars float above it instead of covering it, also when it
            // grows or comes in after the bar is up (#605, from #406).
            // A long draft scrolls inside the input instead of pushing the
            // messages (and the tabs above them) out of a keyboard-short body.
            ConstrainedBox(
              constraints: BoxConstraints(maxHeight: constraints.maxHeight / 2),
              child: SnackBarClearance(
                child: _buildComposerRow(context),
              ),
            ),
          ],
        ),
      ),
    );
  }

  double _lineAboveComposerHeight(BuildContext context) {
    final style = TenturaText.bodySmall(context.tt.textMuted);
    return MediaQuery.textScalerOf(
      context,
    ).scale(style.fontSize! * style.height!);
  }

  Expanded _expandTimeline(Widget? header, {required Widget child}) {
    final line = widget.aboveComposer;
    final timeline = Stack(
      fit: StackFit.expand,
      children: [
        child,
        if (line != null)
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            // Someone reading older messages has a message behind the line.
            child: ColoredBox(
              color: TenturaChatOnCard.of(context)
                  ? context.tt.surface
                  : context.tt.bg,
              child: line,
            ),
          ),
      ],
    );
    if (header == null) return Expanded(child: timeline);
    return Expanded(
      child: LayoutBuilder(
        builder: (context, constraints) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // This space is measured after the composer and its notices. Leave
            // part of it for the timeline even when the header has a large Post.
            ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: constraints.maxHeight * 2 / 3,
              ),
              child: SingleChildScrollView(primary: false, child: header),
            ),
            Expanded(child: timeline),
          ],
        ),
      ),
    );
  }

  Widget _buildComposerRow(BuildContext context) {
    final repo = widget.imageRepository;
    final clipboardRepo = widget.clipboardImageRepository;
    final onSend = widget.onSend;
    final canCompose = repo != null && clipboardRepo != null && onSend != null;
    final replacement = widget.composerReplacement;
    if (!canCompose && replacement != null) return replacement;
    final initialLoadInProgress = widget.isLoading && widget.messages.isEmpty;

    return SafeArea(
      child: Material(
        type: MaterialType.transparency,
        child: Padding(
          padding: kPaddingH.add(kPaddingSmallV),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                child: canCompose
                    ? BeaconRoomComposer(
                        key: _composerKey,
                        imageRepository: repo,
                        clipboardImageRepository: clipboardRepo,
                        isSending: initialLoadInProgress,
                        onSend: onSend,
                        onSendWithMentions: widget.onSendWithMentions,
                        participants: widget.participants,
                        enableAttachments: widget.enableComposerAttachments,
                        enableParticipantMentions:
                            widget.enableParticipantMentions,
                        readOnlyHint: widget.composerReadOnlyHint,
                        readOnlyNotice: replacement,
                        writeHint: widget.composerWriteHint,
                        sendEnabled: widget.composerSendEnabled,
                        sendFailedOffline: widget.composerSendFailedOffline,
                        sendUnconfirmed: widget.composerSendUnconfirmed,
                        sends: widget.composerSends,
                        onContentChanged: widget.onComposerContentChanged,
                        onTextChanged: widget.onComposerTextChanged,
                        replyTarget: widget.replyTarget,
                        onCancelReply: widget.onCancelReply,
                        onPickFact: widget.onPickFact,
                        onCreatePoll: widget.onCreatePoll,
                        onCreateBaton: widget.onCreateBaton,
                        pendingQuotedFact: widget.pendingQuotedFact,
                        onCancelQuotedFact: widget.onCancelQuotedFact,
                        prefill: widget.composerPrefill,
                        prefillSeq: widget.composerPrefillSeq,
                        onPrefillApplied: widget.onComposerPrefillApplied,
                      )
                    : const SizedBox.shrink(),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Room composer: mentions, optional attachments, send.
class BeaconRoomComposer extends StatefulWidget {
  const BeaconRoomComposer({
    required this.imageRepository,
    required this.clipboardImageRepository,
    required this.isSending,
    required this.onSend,
    required this.participants,
    this.onSendWithMentions,
    this.enableAttachments = true,
    this.enableParticipantMentions = true,
    this.readOnlyHint,
    this.readOnlyNotice,
    this.writeHint,
    this.sendEnabled = true,
    this.sendFailedOffline = false,
    this.sendUnconfirmed = false,
    this.sends,
    this.onContentChanged,
    this.onTextChanged,
    this.replyTarget,
    this.onCancelReply,
    this.onPickFact,
    this.onCreatePoll,
    this.onCreateBaton,
    this.pendingQuotedFact,
    this.onCancelQuotedFact,
    this.prefill,
    this.prefillSeq = 0,
    this.onPrefillApplied,
    super.key,
  });

  final ImageRepository imageRepository;

  final ClipboardImageRepository clipboardImageRepository;

  final bool isSending;

  final Future<bool> Function(String body, List<RoomPendingUpload> uploads)
  onSend;

  final Future<bool> Function(
    String body,
    List<RoomPendingUpload> uploads,
    List<CommittedMention> mentions,
  )?
  onSendWithMentions;

  final List<BeaconParticipant> participants;

  final bool enableAttachments;

  final bool enableParticipantMentions;

  /// Non-null ⇒ composer is locked; also used as the disabled field hint.
  final String? readOnlyHint;

  /// Replaces the empty editor without disposing its draft controller.
  final Widget? readOnlyNotice;

  /// Writable composer hint; defaults to [L10n.beaconRoomMessageHint].
  final String? writeHint;

  /// Host gate: false disables Send (and the Enter key) without locking the
  /// field.
  final bool sendEnabled;

  /// The host's last send failed for lack of a connection (#513). Shown as
  /// «Not sent» with Retry only while the field holds the text that failed.
  final bool sendFailedOffline;

  /// The host's last send timed out, so it may or may not be saved (#654).
  /// Shown as «Not confirmed» with Retry, like [sendFailedOffline]; the host
  /// retries with the same idempotency key.
  final bool sendUnconfirmed;

  final RoomComposerSends? sends;

  /// Called when the composer starts or stops holding text or an attachment.
  final ValueChanged<bool>? onContentChanged;

  /// Called with the field's text on every edit.
  final ValueChanged<String>? onTextChanged;

  final RoomMessage? replyTarget;

  final VoidCallback? onCancelReply;

  /// Invoked when the attach-menu "Fact" item is tapped; hidden from the
  /// menu when null.
  final VoidCallback? onPickFact;

  /// Attach-menu "Poll" item; hidden when null.
  final VoidCallback? onCreatePoll;

  /// Attach-menu "Who'll take it?" item; hidden when null.
  final VoidCallback? onCreateBaton;

  /// Fact quoted into the composer, pending send.
  final BeaconFactCard? pendingQuotedFact;

  final VoidCallback? onCancelQuotedFact;

  /// Text put into the field (replacing what it held), cursor at the end;
  /// applied once per [prefillSeq].
  final String? prefill;

  final int prefillSeq;

  /// Called after [prefill] went into the field.
  final VoidCallback? onPrefillApplied;

  @override
  State<BeaconRoomComposer> createState() => _BeaconRoomComposerState();
}

/// Lets a widget test say whether the browser focus is still on the field
/// after a suggestion click; null asks the platform.
@visibleForTesting
bool Function()? debugComposerTextInputHasPlatformFocus;

class _BeaconRoomComposerState extends State<BeaconRoomComposer>
    with PendingAttachmentsMixin {
  static final _composerBorder = OutlineInputBorder(
    borderRadius: BorderRadius.circular(TenturaRadii.searchBar),
    borderSide: BorderSide.none,
  );

  static const _counterThreshold = kMaxRoomMessageBodyLength * 4 ~/ 5;
  static final _bodyFormatter = TextInputFormatter.withFunction((_, edit) {
    if (edit.isComposingRangeValid && !edit.composing.isCollapsed) return edit;

    final body = edit.text.trim();
    if (body.length <= kMaxRoomMessageBodyLength) return edit;
    final capped = body.characters.take(kMaxRoomMessageBodyLength).string;
    if (capped.length == body.length) return edit;

    final start = edit.text.length - edit.text.trimLeft().length;
    final end = start + body.length;
    final cut = start + capped.length;
    int adjustOffset(int offset) =>
        offset <= cut ? offset : math.max(cut, offset - (end - cut));
    return edit.copyWith(
      text: edit.text.replaceRange(cut, end, ''),
      selection: edit.selection.copyWith(
        baseOffset: adjustOffset(edit.selection.baseOffset),
        extentOffset: adjustOffset(edit.selection.extentOffset),
      ),
      composing: TextRange.empty,
    );
  });

  @visibleForTesting
  KeyEventResult? debugLastComposerEscapeKeyResult;

  KeyEventResult _recordComposerEscapeResult(KeyEventResult result) {
    debugLastComposerEscapeKeyResult = result;
    return result;
  }

  final _text = MentionTextController(
    emojiForShortcode: EmojiCatalog.emojiForShortcode,
  );
  late final FocusNode _composerFocus;
  final _composerAnchorKey = GlobalKey();
  OverlayEntry? _overlayEntry;
  List<BeaconParticipant> _overlaySuggestions = const [];
  List<EmojiMatch> _emojiSuggestions = const [];
  var _overlaySelectedIndex = 0;
  var _overlaySyncScheduled = false;
  var _bodyLength = 0;
  var _reportedContent = false;
  var _submitting = false;

  /// Text of the last send that came back unsent; cleared once the field
  /// holds anything else (#513).
  String? _unsentText;

  @override
  ImageRepository get attachmentImageRepository => widget.imageRepository;

  @override
  ClipboardImageRepository get attachmentClipboardRepository =>
      widget.clipboardImageRepository;

  @override
  void onPendingUploadsChanged() => _reportContent();

  @override
  void initState() {
    super.initState();
    _composerFocus = FocusNode(onKeyEvent: _handleComposerKeyEvent);
    _text.addListener(_onTextChanged);
    _composerFocus.addListener(_onComposerFocusChange);
    // A click on a suggestion row must not take the browser focus off the
    // field, or the keys typed right after it are lost (#688). The rows are
    // matched by these identifier prefixes, so they must stay the ones the
    // rows are tagged with.
    keepTextInputFocusOnPress(const [
      TestIds.roomMentionSuggestionPrefix,
      TestIds.roomEmojiSuggestionPrefix,
    ]);
    _maybeApplyPrefill();
    _maybeRestoreSend();
  }

  int _appliedPrefillSeq = 0;

  void _maybeApplyPrefill() {
    final text = widget.prefill;
    if (text == null ||
        text.isEmpty ||
        widget.prefillSeq == _appliedPrefillSeq ||
        widget.readOnlyHint != null) {
      return;
    }
    _appliedPrefillSeq = widget.prefillSeq;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _text.value = TextEditingValue(
        text: text,
        selection: TextSelection.collapsed(offset: text.length),
      );
      _composerFocus.requestFocus();
      widget.onPrefillApplied?.call();
    });
  }

  KeyEventResult _handleComposerKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.escape) {
      if (_suggestionCount > 0) {
        _removeOverlay();
        return _recordComposerEscapeResult(KeyEventResult.handled);
      }
      if (widget.replyTarget != null && widget.onCancelReply != null) {
        widget.onCancelReply!();
        return _recordComposerEscapeResult(KeyEventResult.handled);
      }
      return _recordComposerEscapeResult(KeyEventResult.ignored);
    }
    if (key == LogicalKeyboardKey.keyV && isPasteShortcutPressed()) {
      final readOnly = widget.readOnlyHint != null;
      if (widget.enableAttachments &&
          !readOnly &&
          !widget.isSending &&
          !_submitting) {
        unawaited(pasteImageAttachment(fromKeyboard: true));
      }
      // Let the text field's own paste run too, so text clipboards still work.
      return KeyEventResult.ignored;
    }
    if (_suggestionCount == 0) {
      final keyboard = HardwareKeyboard.instance;
      final isEnter =
          key == LogicalKeyboardKey.enter ||
          key == LogicalKeyboardKey.numpadEnter;
      if (isEnter &&
          !keyboard.isControlPressed &&
          !keyboard.isAltPressed &&
          !keyboard.isMetaPressed &&
          _text.value.composing.isCollapsed) {
        if (keyboard.isShiftPressed) {
          if (widget.readOnlyHint == null &&
              !widget.isSending &&
              !_submitting) {
            final selection = _text.selection;
            _text.value = _text.value.replaced(
              selection.isValid
                  ? selection
                  : TextRange.collapsed(_text.text.length),
              '\n',
            );
          }
        } else {
          unawaited(_submit());
        }
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }
    if (key == LogicalKeyboardKey.arrowDown) {
      _moveMentionHighlight(1);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp) {
      _moveMentionHighlight(-1);
      return KeyEventResult.handled;
    }
    final isCommit =
        key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter ||
        key == LogicalKeyboardKey.tab;
    if (!isCommit) {
      return KeyEventResult.ignored;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) {
        return;
      }
      _acceptSelectedSuggestion();
    });
    return KeyEventResult.handled;
  }

  /// Rows in whichever suggestion list (`@` or `:`) is open; 0 when none.
  int get _suggestionCount => math.min(
    _emojiSuggestions.isNotEmpty
        ? _emojiSuggestions.length
        : _overlaySuggestions.length,
    kComposerSuggestionsMaxRows,
  );

  void _moveMentionHighlight(int delta) {
    if (_suggestionCount == 0) {
      return;
    }
    final max = _suggestionCount;
    final next = (_overlaySelectedIndex + delta).clamp(0, max - 1);
    if (next == _overlaySelectedIndex) {
      return;
    }
    _overlaySelectedIndex = next;
    _overlayEntry?.markNeedsBuild();
  }

  @override
  void dispose() {
    _text.removeListener(_onTextChanged);
    _composerFocus.removeListener(_onComposerFocusChange);
    _overlaySyncScheduled = false;
    _removeOverlay();
    _composerFocus.unfocus();
    _text.dispose();
    _composerFocus.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant BeaconRoomComposer oldWidget) {
    super.didUpdateWidget(oldWidget);
    unfocusBeforeReadOnlyFieldLock(
      focusNode: _composerFocus,
      wasReadOnly: oldWidget.readOnlyHint != null,
      isReadOnly: widget.readOnlyHint != null,
    );
    if (oldWidget.participants != widget.participants ||
        oldWidget.enableParticipantMentions !=
            widget.enableParticipantMentions) {
      _scheduleOverlaySync();
    }
    // Picking a reply target (overflow menu, hover button) means the user is
    // about to type; put the caret in the field.
    final target = widget.replyTarget;
    if (target != null &&
        target.id != oldWidget.replyTarget?.id &&
        widget.readOnlyHint == null) {
      requestComposerFocus();
    }
    _maybeApplyPrefill();
    _maybeRestoreSend();
  }

  void _maybeRestoreSend() {
    final restore = widget.sends?.view.restore;
    if (restore == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          widget.sends?.view.restore?.key != restore.key ||
          _text.text.isNotEmpty ||
          pendingUploads.isNotEmpty) {
        return;
      }
      _restoreSend(restore);
    });
  }

  void _restoreSend(RoomSend restore) {
    final body = restore.submittedBody;
    final leading = body.length - body.trimLeft().length;
    _text.restoreDraft(body, [
      for (final mention in restore.mentions)
        (
          userId: mention.userId,
          start: mention.start + leading,
          end: mention.end + leading,
        ),
    ]);
    restore.uploads.forEach(addPendingUpload);
    widget.sends?.restored(restore.key);
  }

  void _onTextChanged() {
    if (!mounted) return;
    final length = _text.text.trim().characters.length;
    if (length != _bodyLength) {
      setState(() => _bodyLength = length);
    }
    if (_unsentText != null && _text.text != _unsentText) {
      setState(() => _unsentText = null);
    }
    _reportContent();
    widget.onTextChanged?.call(_text.text);
    _scheduleOverlaySync();
    if (length == 0) _maybeRestoreSend();
  }

  void _reportContent() {
    final hasContent = _bodyLength > 0 || pendingUploads.isNotEmpty;
    if (hasContent == _reportedContent) return;
    _reportedContent = hasContent;
    widget.onContentChanged?.call(hasContent);
  }

  void _scheduleOverlaySync() {
    if (_overlaySyncScheduled) return;
    _overlaySyncScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _overlaySyncScheduled = false;
      if (!mounted) return;
      _syncMentionOverlay();
    });
  }

  void _syncMentionOverlay() {
    final emojiToken = _text.activeEmojiToken;
    if (emojiToken != null) {
      final matches = EmojiCatalog.search(
        emojiToken.query,
        limit: kComposerSuggestionsMaxRows,
      );
      if (matches.isEmpty) {
        _removeOverlay();
      } else {
        _showOverlay(emoji: matches);
      }
      return;
    }
    if (!widget.enableParticipantMentions) {
      _removeOverlay();
      return;
    }
    final query = _text.activeMentionQuery;
    if (query == null) {
      _removeOverlay();
      return;
    }
    final suggestions = participantsMatchingMentionQuery(
      participants: widget.participants,
      query: query,
    ).take(5).toList(growable: false);
    if (suggestions.isEmpty) {
      _removeOverlay();
      return;
    }
    _showOverlay(mentions: suggestions);
  }

  void _removeOverlay() {
    _overlaySuggestions = const [];
    _emojiSuggestions = const [];
    _overlaySelectedIndex = 0;
    _overlayEntry?.remove();
    _overlayEntry = null;
  }

  Rect? _composerAnchorRect() {
    final overlay = Overlay.maybeOf(context, rootOverlay: true);
    final overlayRender = overlay?.context.findRenderObject();
    final targetRender = _composerAnchorKey.currentContext?.findRenderObject();
    if (overlayRender is! RenderBox || targetRender is! RenderBox) {
      return null;
    }
    if (!overlayRender.attached || !targetRender.attached) {
      return null;
    }

    final topLeft = targetRender.localToGlobal(
      Offset.zero,
      ancestor: overlayRender,
    );
    return topLeft & targetRender.size;
  }

  bool _acceptMentionSuggestion(
    BeaconParticipant participant, {
    PointerDeviceKind? pointerKind,
  }) {
    final inserted = participant.handle.isNotEmpty
        ? _text.insertMention(participant.handle.toLowerCase())
        : _text.insertLiteralMentionText(
            '@${participant.userTitle.trim()}',
            userId: participant.userId,
          );
    _removeOverlay();
    if (inserted) {
      _refocusAfterSuggestionPick(pointerKind);
    }
    return inserted;
  }

  bool _acceptEmojiSuggestion(
    EmojiMatch match, {
    PointerDeviceKind? pointerKind,
  }) {
    final inserted = _text.insertEmoji(match.entry.emoji);
    _removeOverlay();
    if (inserted) {
      _refocusAfterSuggestionPick(pointerKind);
    }
    return inserted;
  }

  /// Keeps typing in the field after a suggestion was picked; [pointerKind]
  /// is null for a keyboard pick.
  ///
  /// The field keeps its focus and its keyboard connection: closing and
  /// reopening the connection dropped the keys typed in between, which an
  /// instant tap-to-click made likely (#688). Only if the browser focus has
  /// left the field anyway (the click still moved it, #624, #630) is the
  /// field re-attached, as clicking into it does.
  void _refocusAfterSuggestionPick(PointerDeviceKind? pointerKind) {
    final hasPlatformFocus =
        (debugComposerTextInputHasPlatformFocus ?? textInputHasPlatformFocus)();
    if (pointerKind != null && _composerFocus.hasFocus && !hasPlatformFocus) {
      _composerFocus.unfocus();
      requestComposerFocus();
    } else if (!_composerFocus.hasFocus) {
      _composerFocus.requestFocus();
    }
  }

  bool _acceptSelectedSuggestion() {
    final count = _suggestionCount;
    if (count == 0) {
      return false;
    }
    final index = _overlaySelectedIndex.clamp(0, count - 1);
    return _emojiSuggestions.isNotEmpty
        ? _acceptEmojiSuggestion(_emojiSuggestions[index])
        : _acceptMentionSuggestion(_overlaySuggestions[index]);
  }

  /// Opens (or refreshes) the suggestion list: [mentions] for `@`, [emoji]
  /// for `:`. Only one kind is non-empty at a time.
  void _showOverlay({
    List<BeaconParticipant> mentions = const [],
    List<EmojiMatch> emoji = const [],
  }) {
    final sameItems =
        mentions.length == _overlaySuggestions.length &&
        emoji.length == _emojiSuggestions.length &&
        [
          for (var i = 0; i < mentions.length; i++)
            mentions[i].userId == _overlaySuggestions[i].userId,
          for (var i = 0; i < emoji.length; i++)
            emoji[i].entry.emoji == _emojiSuggestions[i].entry.emoji,
        ].every((ok) => ok);
    _overlaySuggestions = mentions;
    _emojiSuggestions = emoji;
    final count = mentions.length + emoji.length;
    if (!sameItems) {
      _overlaySelectedIndex = 0;
    } else if (_overlaySelectedIndex >= count) {
      _overlaySelectedIndex = count - 1;
    }
    if (_overlayEntry != null) {
      if (SchedulerBinding.instance.schedulerPhase ==
          SchedulerPhase.persistentCallbacks) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          _overlayEntry?.markNeedsBuild();
        });
      } else {
        _overlayEntry!.markNeedsBuild();
      }
      return;
    }
    _overlayEntry = OverlayEntry(
      builder: (_) {
        final list = _overlaySuggestions;
        final emojiList = _emojiSuggestions;
        if (list.isEmpty && emojiList.isEmpty) return const SizedBox.shrink();
        final anchor = _composerAnchorRect();
        if (anchor == null) return const SizedBox.shrink();
        void highlight(int index) {
          _overlaySelectedIndex = index;
          _overlayEntry?.markNeedsBuild();
        }

        if (emojiList.isNotEmpty) {
          return EmojiSuggestionsOverlay(
            suggestions: emojiList,
            anchor: anchor,
            selectedIndex: _overlaySelectedIndex,
            onDismiss: _removeOverlay,
            onSelect: _acceptEmojiSuggestion,
            onHighlight: highlight,
          );
        }
        return MentionSuggestionsOverlay(
          suggestions: list,
          anchor: anchor,
          selectedIndex: _overlaySelectedIndex,
          onDismiss: _removeOverlay,
          onSelect: _acceptMentionSuggestion,
          onHighlight: (index) {
            _overlaySelectedIndex = index;
            _overlayEntry?.markNeedsBuild();
          },
        );
      },
    );
    final overlay = Overlay.maybeOf(context, rootOverlay: true);
    if (overlay == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _overlayEntry == null) return;
      overlay.insert(_overlayEntry!);
    });
  }

  /// True when the composer holds something the server can send, the host
  /// allows send, and the field is not locked.
  bool get _composerCanSend {
    if (widget.readOnlyHint != null ||
        widget.isSending ||
        _submitting ||
        !widget.sendEnabled ||
        _bodyLength > kMaxRoomMessageBodyLength) {
      return false;
    }
    return _bodyLength > 0 ||
        pendingUploads.isNotEmpty ||
        widget.pendingQuotedFact != null;
  }

  Future<void> _submit() async {
    if (!_composerCanSend) {
      return;
    }
    final body = _text.text;
    final uploads = List<RoomPendingUpload>.from(pendingUploads);
    final mentions = _text.committedMentions;
    if (widget.sends case final sends?) {
      final delivery = sends.submit(body, uploads, mentions);
      if (delivery == null) return;
      // The outbox owns this snapshot. A completion cannot erase a later edit.
      _clearSubmittedDraft();
      await delivery;
      return;
    }
    setState(() => _submitting = true);
    try {
      final sent =
          await (widget.onSendWithMentions?.call(body, uploads, mentions) ??
              widget.onSend(body, uploads));
      if (!mounted) return;
      if (!sent) {
        _unsentText = body;
        return;
      }
      _clearSubmittedDraft();
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  void _clearSubmittedDraft() {
    _unsentText = null;
    _removeOverlay();
    _text.clear();
    clearPendingUploads();
    requestComposerFocus();
  }

  /// Requests composer focus after the next frame, once the field is enabled
  /// again and any closing route has released focus.
  void requestComposerFocus() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _composerFocus.hasFocus) {
        return;
      }
      _composerFocus.requestFocus();
    });
  }

  /// Once the composer gains focus on native platforms, ensure the platform
  /// text input connection opens on the next frame (after layout). Poll voting
  /// controls must not keep primary focus after interaction; `ExcludeFocus` on
  /// `RoomPollCard` handles that, and this covers any remaining
  /// focus->connection timing gap (EditableText #126312).
  void _onComposerFocusChange() {
    if (!_composerFocus.hasFocus) {
      // A locked field is held enabled while focused (#862); rebuild so it
      // takes its locked state once focus has left.
      if (mounted &&
          (widget.readOnlyHint != null || widget.isSending || _submitting)) {
        setState(() {});
      }
      return;
    }
    if (kIsWeb) return;
    _scheduleComposerKeyboardRequest();
  }

  void _scheduleComposerKeyboardRequest() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _requestComposerKeyboard();
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _requestComposerKeyboard(),
      );
    });
  }

  void _requestComposerKeyboardFromTap() {
    if (!_composerFocus.hasFocus) {
      _composerFocus.requestFocus();
    }
    _requestComposerKeyboard();
    if (!kIsWeb) {
      _scheduleComposerKeyboardRequest();
    }
  }

  void _requestComposerKeyboard() {
    if (kIsWeb || !mounted || !_composerFocus.hasFocus) {
      return;
    }
    _composerEditableText()?.requestKeyboard();
  }

  /// Locates the [EditableTextState] rendered under [_composerFocus].
  EditableTextState? _composerEditableText() {
    final focusContext = _composerFocus.context;
    if (focusContext == null) {
      return null;
    }
    EditableTextState? editable;
    void walk(Element element) {
      if (editable != null) {
        return;
      }
      if (element is StatefulElement && element.state is EditableTextState) {
        editable = element.state as EditableTextState;
        return;
      }
      element.visitChildElements(walk);
    }

    focusContext.visitChildElements(walk);
    return editable;
  }

  Widget _attachMenuButton(L10n l10n, ThemeData theme, bool busy) {
    final readOnly = widget.readOnlyHint != null;
    final onPickFact = widget.onPickFact;
    final onCreatePoll = widget.onCreatePoll;
    final onCreateBaton = widget.onCreateBaton;
    final hasSlots = remainingAttachmentSlots > 0;
    final pasteSupported = supportsImagePaste;
    final canPaste = hasSlots && pasteSupported;
    final pasteHint = pasteSupported
        ? null
        : l10n.beaconRoomAttachPasteImageUnsupported;
    return PopupMenuButton<String>(
      key: const ValueKey('attach'),
      tooltip: l10n.beaconRoomAttachMenuTooltip,
      enabled: !busy && !readOnly,
      onSelected: (v) async {
        if (busy || readOnly) {
          return;
        }
        if (v == 'img') {
          await pickImageAttachments();
          // Back to the field, or a typed caption is lost and Space reopens
          // this menu (#369).
          requestComposerFocus();
        } else if (v == 'file') {
          await pickFileAttachments();
          requestComposerFocus();
        } else if (v == 'paste') {
          await pasteImageAttachment();
          requestComposerFocus();
        } else if (v == 'fact') {
          onPickFact?.call();
        } else if (v == 'poll') {
          onCreatePoll?.call();
        } else if (v == 'baton') {
          onCreateBaton?.call();
        }
      },
      itemBuilder: (ctx) => [
        PopupMenuItem(
          value: 'img',
          enabled: hasSlots,
          child: Text(l10n.beaconRoomAttachPickImages),
        ),
        PopupMenuItem(
          value: 'file',
          enabled: hasSlots,
          child: Text(l10n.beaconRoomAttachPickFiles),
        ),
        PopupMenuItem(
          value: 'paste',
          enabled: canPaste,
          child: Semantics(
            identifier: TestIds.roomMessagePaste,
            hint: pasteHint,
            child: pasteHint == null
                ? Text(l10n.beaconRoomAttachPasteImage)
                : Tooltip(
                    message: pasteHint,
                    excludeFromSemantics: true,
                    child: Text(l10n.beaconRoomAttachPasteImage),
                  ),
          ),
        ),
        if (onPickFact != null)
          PopupMenuItem(
            value: 'fact',
            child: Text(l10n.beaconRoomAttachPickFact),
          ),
        if (onCreatePoll != null)
          PopupMenuItem(
            value: 'poll',
            // A full name for screen readers, not a bare «Poll» (#737).
            child: Text(
              l10n.beaconRoomAttachCreatePoll,
              semanticsLabel: l10n.beaconRoomCreatePoll,
            ),
          ),
        if (onCreateBaton != null)
          PopupMenuItem(
            value: 'baton',
            child: Text(l10n.beaconRoomAttachCreateBaton),
          ),
      ],
      icon: Icon(
        Icons.attach_file_rounded,
        color: theme.colorScheme.onSurfaceVariant,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final theme = Theme.of(context);
    final readOnly = widget.readOnlyHint != null;
    final hint =
        widget.readOnlyHint ?? widget.writeHint ?? l10n.beaconRoomMessageHint;
    final readOnlyNotice = widget.readOnlyNotice;
    if (readOnlyNotice != null && _bodyLength == 0) return readOnlyNotice;
    final busy = widget.isSending || _submitting;
    final locked = busy || readOnly;
    final onSend = _composerCanSend ? () => unawaited(_submit()) : null;
    final sends = widget.sends;
    final pending = sends?.view;
    final failed = pending?.failures.firstOrNull;
    final showUnsent =
        sends == null &&
        (widget.sendFailedOffline || widget.sendUnconfirmed) &&
        !readOnly &&
        _unsentText != null &&
        _text.text == _unsentText;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        ?readOnlyNotice,
        if (readOnlyNotice != null)
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TenturaTextAction(
              label: l10n.beaconRoomActionCopyText,
              onPressed: () => unawaited(copyTextToClipboard(_text.text)),
            ),
          ),
        if (sends != null && pending != null && pending.uploading)
          Padding(
            padding: EdgeInsets.only(bottom: context.tt.rowGap),
            child: TenturaNotice.inset(
              message: l10n.beaconRoomSendUploading,
              actionLabel: l10n.buttonCancel,
              onAction: switch (pending.cancelKey) {
                final key? => () => sends.cancel(key),
                null => null,
              },
              child: const LinearProgressIndicator(),
            ),
          ),
        if (sends != null && failed != null)
          Padding(
            padding: EdgeInsets.only(bottom: context.tt.rowGap),
            child: TenturaNotice.inset(
              tone: failed.reason == RoomSendFailure.offline
                  ? TenturaTone.warn
                  : TenturaTone.neutral,
              icon: failed.reason == RoomSendFailure.offline
                  ? Icons.cloud_off_outlined
                  : Icons.sync_problem_outlined,
              message: switch (failed.reason) {
                RoomSendFailure.offline => l10n.beaconRoomSendFailedOffline,
                RoomSendFailure.unconfirmed => l10n.beaconRoomSendUnconfirmed,
                RoomSendFailure.attachments =>
                  l10n.beaconRoomSendAttachmentsIncomplete,
                _ => l10n.beaconRoomSendFailed,
              },
              actionLabel: l10n.beaconRoomSendRetry,
              onAction: readOnly ? null : () => sends.retry(failed.send.key),
            ),
          ),
        // Keep the reason and Retry above the field that still holds the text.
        if (showUnsent)
          Padding(
            padding: EdgeInsets.only(bottom: context.tt.rowGap),
            child: TenturaNotice.inset(
              tone: TenturaTone.warn,
              icon: widget.sendFailedOffline
                  ? Icons.cloud_off_outlined
                  : Icons.sync_problem_outlined,
              message: widget.sendFailedOffline
                  ? l10n.beaconRoomSendFailedOffline
                  : l10n.beaconRoomSendUnconfirmed,
              actionLabel: l10n.beaconRoomSendRetry,
              onAction: onSend,
              child: onSend == null
                  ? TenturaTextAction(
                      label: l10n.beaconRoomSendRetry,
                      flushStart: true,
                      minInteractive: true,
                    )
                  : null,
            ),
          ),
        if (widget.replyTarget != null)
          _ComposerReplyBanner(
            target: widget.replyTarget!,
            onCancelReply: widget.onCancelReply,
          ),
        if (widget.pendingQuotedFact != null)
          _ComposerQuotedFactBanner(
            fact: widget.pendingQuotedFact!,
            onCancelQuotedFact: widget.onCancelQuotedFact,
          ),
        if (widget.enableAttachments && !readOnly && pendingUploads.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: kSpacingSmall),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (var i = 0; i < pendingUploads.length; i++)
                    Padding(
                      padding: const EdgeInsets.only(right: kSpacingSmall),
                      child: PendingAttachmentPreview(
                        upload: pendingUploads[i],
                        onRemove: busy ? null : () => removePendingUpload(i),
                      ),
                    ),
                ],
              ),
            ),
          ),
        Flexible(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              if (widget.enableAttachments && !readOnly)
                _attachMenuButton(l10n, theme, busy),
              Expanded(
                child: KeyedSubtree(
                  key: _composerAnchorKey,
                  child: Semantics(
                    identifier: TestIds.roomMessageInput,
                    textField: true,
                    // The hint disappears once a draft exists; keep a name.
                    label: hint,
                    child: TextField(
                      key: TestIds.key(TestIds.roomMessageInput),
                      controller: _text,
                      focusNode: _composerFocus,
                      // Filled, rounded composer (UI review #204) instead of
                      // the bare underline field.
                      decoration: InputDecoration(
                        hintText: hint,
                        filled: true,
                        fillColor: context.tt.inset,
                        constraints: const BoxConstraints(
                          minHeight: kMinInteractiveDimension,
                        ),
                        isDense: true,
                        contentPadding: EdgeInsets.symmetric(
                          horizontal: context.tt.cardGap + context.tt.tightGap,
                          vertical: context.tt.iconTextGap,
                        ),
                        border: _composerBorder,
                        enabledBorder: _composerBorder,
                        disabledBorder: _composerBorder,
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(
                            TenturaRadii.searchBar,
                          ),
                          borderSide: BorderSide(
                            color: theme.colorScheme.primary,
                          ),
                        ),
                        suffixIcon: readOnly
                            ? null
                            : EmojiPickerButton(
                                controller: _text,
                                enabled: !locked,
                                onClosed: _requestComposerKeyboardFromTap,
                              ),
                      ),
                      minLines: 1,
                      maxLines: 6,
                      textInputAction: TextInputAction.send,
                      inputFormatters: [_bodyFormatter],
                      enabled: webSafeTextFieldEnabled(
                        targetEnabled: !locked,
                        hasFocus: _composerFocus.hasFocus,
                      ),
                      onTapAlwaysCalled: true,
                      onTap: _requestComposerKeyboardFromTap,
                      onSubmitted: (_) {
                        if (_acceptSelectedSuggestion()) {
                          return;
                        }
                        unawaited(_submit());
                      },
                      onTapOutside: (_) {
                        _removeOverlay();
                        // Only dismiss our own keyboard; don't yank focus from
                        // poll interactives (sliders/buttons) elsewhere on screen.
                        if (_composerFocus.hasFocus) {
                          _composerFocus.unfocus();
                        }
                      },
                    ),
                  ),
                ),
              ),
              SizedBox(width: context.tt.tightGap),
              // Part of the field's tap region so tapping Send does not count
              // as a tap outside the composer (which would unfocus it).
              TextFieldTapRegion(
                // One node with name, tap and identifier: a wrapper that only
                // added `button` showed «Send» twice, nested (#723).
                child: OneNodeButton(
                  identifier: TestIds.roomMessageSend,
                  enabled: onSend != null,
                  label: l10n.tooltipSendMessage,
                  onTap: onSend,
                  child: IconButton.filled(
                    key: TestIds.key(TestIds.roomMessageSend),
                    style: IconButton.styleFrom(
                      fixedSize: const Size.square(kMinInteractiveDimension),
                      shape: const CircleBorder(),
                    ),
                    icon: const Icon(Icons.send_rounded),
                    tooltip: l10n.tooltipSendMessage,
                    onPressed: onSend,
                  ),
                ),
              ),
            ],
          ),
        ),
        if (_bodyLength >= _counterThreshold)
          Align(
            alignment: AlignmentDirectional.centerEnd,
            child: Text(
              '$_bodyLength/$kMaxRoomMessageBodyLength',
              style: TenturaText.labelSmall(context.tt.textMuted),
            ),
          ),
        if (pending?.refusedReadOnly ?? false)
          Padding(
            padding: EdgeInsets.only(top: context.tt.rowGap),
            child: TenturaNotice.inset(
              message: l10n.beaconRoomMessageReadOnlyHint,
            ),
          ),
      ],
    );
  }
}

class _ComposerReplyBanner extends StatelessWidget {
  const _ComposerReplyBanner({
    required this.target,
    this.onCancelReply,
  });

  final RoomMessage target;

  final VoidCallback? onCancelReply;

  static const _accentWidth = 3.0;

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final tt = context.tt;
    final authorName = target.author.shownName;
    final excerpt = roomReplyExcerptFor(
      excerpt: roomReplyExcerpt(target),
      hasAttachments: target.attachments.isNotEmpty,
      l10n: l10n,
    );

    return Padding(
      padding: const EdgeInsets.only(bottom: kSpacingSmall),
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            DecoratedBox(
              decoration: BoxDecoration(
                color: scheme.primary,
                borderRadius: BorderRadius.circular(TenturaRadii.accentBar),
              ),
              child: const SizedBox(width: _accentWidth),
            ),
            SizedBox(width: tt.iconTextGap),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    l10n.beaconRoomReplyingTo(authorName),
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: scheme.primary,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  Text(
                    excerpt,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
            if (onCancelReply != null)
              IconButton(
                icon: const Icon(Icons.close),
                tooltip: MaterialLocalizations.of(context).cancelButtonLabel,
                onPressed: onCancelReply,
              ),
          ],
        ),
      ),
    );
  }
}

class _ComposerQuotedFactBanner extends StatelessWidget {
  const _ComposerQuotedFactBanner({
    required this.fact,
    this.onCancelQuotedFact,
  });

  final BeaconFactCard fact;

  final VoidCallback? onCancelQuotedFact;

  static const _accentWidth = 3.0;

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final tt = context.tt;

    return Padding(
      key: const ValueKey('quoted-fact-banner'),
      padding: const EdgeInsets.only(bottom: kSpacingSmall),
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            DecoratedBox(
              decoration: BoxDecoration(
                color: tt.good,
                borderRadius: BorderRadius.circular(TenturaRadii.accentBar),
              ),
              child: const SizedBox(width: _accentWidth),
            ),
            SizedBox(width: tt.iconTextGap),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    l10n.beaconRoomQuotedFactFrom(fact.pinnedByTitle),
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: tt.good,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  if (fact.attachments.any(
                    (a) => a.isImage && a.imageId.isNotEmpty,
                  )) ...[
                    SizedBox(height: tt.tightGap),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(
                        TenturaRadii.cardDense,
                      ),
                      child: SizedBox(
                        width: tt.avatarSize,
                        height: tt.avatarSize,
                        child: roomAttachmentAlbumThumbnail(
                          context,
                          fact.attachments.firstWhere(
                            (a) => a.isImage && a.imageId.isNotEmpty,
                          ),
                        ),
                      ),
                    ),
                  ],
                  if (fact.factText.trim().isNotEmpty)
                    Text(
                      fact.factText,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                ],
              ),
            ),
            if (onCancelQuotedFact != null)
              IconButton(
                key: const ValueKey('quoted-fact-close'),
                icon: const Icon(Icons.close),
                tooltip: MaterialLocalizations.of(context).cancelButtonLabel,
                onPressed: onCancelQuotedFact,
              ),
          ],
        ),
      ),
    );
  }
}
