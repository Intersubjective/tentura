import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart' show SchedulerBinding, SchedulerPhase;
import 'package:flutter/services.dart';
import 'package:readmore/readmore.dart' show Annotation;

import 'package:tentura/consts.dart';
import 'package:tentura/design_system/components/room_message_bubble_shape.dart';
import 'package:tentura/design_system/components/tentura_avatar.dart';
import 'package:tentura/design_system/components/tentura_focus_ring.dart';
import 'package:tentura/design_system/components/tentura_type_label.dart';
import 'package:tentura/design_system/tentura_radii.dart';
import 'package:tentura/design_system/tentura_spacing.dart';
import 'package:tentura/design_system/tentura_text.dart';
import 'package:tentura/design_system/tentura_tokens.dart';
import 'package:tentura/design_system/tentura_window_class.dart';
import 'package:tentura/domain/entity/beacon_fact_card.dart';
import 'package:tentura/domain/entity/beacon_participant.dart';
import 'package:tentura/domain/entity/beacon_room_consts.dart';
import 'package:tentura/domain/entity/coordination_item.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/entity/room_baton_data.dart';
import 'package:tentura/domain/entity/room_message.dart';
import 'package:tentura/domain/entity/room_message_attachment.dart';
import 'package:tentura/domain/entity/room_poll_data.dart';
import 'package:tentura/domain/entity/room_request_edit.dart';
import 'package:tentura/domain/entity/room_status_change.dart';
import 'package:tentura/features/beacon_threads/domain/room_host.dart';
import 'package:tentura/features/beacon_threads/domain/room_message_receipt.dart';
import 'package:tentura/features/beacon_threads/ui/bloc/room_cubit.dart';
import 'package:tentura/features/beacon_threads/ui/coordination_room_navigation.dart';
import 'package:tentura/features/beacon_threads/ui/sheet/author_commitment_sheet.dart';
import 'package:tentura/features/beacon_threads/ui/widget/beacon_child_promotion_footer.dart';
import 'package:tentura/features/beacon_threads/ui/widget/beacon_hierarchy_notice.dart';
import 'package:tentura/features/beacon_threads/ui/widget/fact_actions_sheet.dart';
import 'package:tentura/features/beacon_threads/ui/widget/fact_history_sheet.dart';
import 'package:tentura/features/beacon_threads/ui/widget/reaction_senders_sheet.dart';
import 'package:tentura/features/beacon_threads/ui/widget/reaction_quick_picker.dart';
import 'package:tentura/features/beacon_threads/ui/widget/room_attachment_widgets.dart';
import 'package:tentura/features/beacon_threads/ui/widget/room_baton_card.dart';
import 'package:tentura/features/beacon_threads/ui/widget/room_closure_story_card.dart';
import 'package:tentura/features/beacon_threads/ui/widget/room_message_bubble_measure.dart';
import 'package:tentura/features/beacon_threads/ui/widget/room_message_date_line.dart';
import 'package:tentura/features/beacon_threads/ui/widget/room_message_fact_quote.dart';
import 'package:tentura/features/beacon_threads/ui/widget/room_message_link_focus.dart';
import 'package:tentura/features/beacon_threads/ui/widget/room_message_receipt_glyph.dart';
import 'package:tentura/features/beacon_threads/ui/widget/room_message_reply_quote.dart';
import 'package:tentura/features/beacon_threads/ui/widget/room_message_text_body.dart';
import 'package:tentura/features/beacon_threads/ui/widget/room_message_trailing_meta_layout.dart';
import 'package:tentura/features/beacon_threads/ui/widget/room_pinned_fact_visibility_mark.dart';
import 'package:tentura/features/beacon_threads/ui/widget/room_plan_line.dart';
import 'package:tentura/features/beacon_threads/ui/widget/room_poll_card.dart';
import 'package:tentura/features/people_tags/ui/widget/person_menu.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/util/withdraw_reason_label.dart';
import 'package:tentura/ui/test_ids.dart';
import 'package:tentura/ui/util/ui_utils.dart';
import 'package:tentura/ui/widget/coordination_item_card_chrome.dart';
import 'package:tentura/ui/widget/coordination_item_presenter.dart';
import 'package:tentura/ui/widget/coordination_log_row_chrome.dart';
import 'package:tentura/ui/widget/coordination_participant_lookup.dart';
import 'package:tentura/ui/widget/presence_avatar.dart';
import 'package:tentura/ui/widget/self_user_highlight.dart';
import 'package:tentura/ui/widget/show_more_text.dart';
import 'package:tentura/ui/widget/tentura_selection_area.dart';
import 'package:tentura/ui/widget/url_link_annotations.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

VoidCallback? _linkedCoordinationItemOnTap(
  BuildContext context,
  CoordinationItem item,
) {
  if (planItemSuppressesItemDiscussion(item)) {
    return () {
      final cubit = context.read<RoomCubit>();
      if (cubit.state.threadItemId != null) return;
      cubit.prepareThreadScroll(
        messageId: item.threadAnchorMessageId,
        coordinationItemId: item.id,
      );
    };
  }
  return () => unawaited(
    openCoordinationItemFromRoom(context, item: item),
  );
}

class RoomMessageTile extends StatelessWidget {
  const RoomMessageTile({
    required this.message,
    required this.myProfile,
    this.onToggleReaction,
    this.onActionsPressed,
    this.onReplyPressed,
    this.onJumpToReply,
    this.onOpenFileAttachment,
    this.onVotePoll,
    this.onBatonRespond,
    this.onBatonPartnerRespond,
    this.onBatonSelect,
    this.onBatonCancel,
    this.previousMessage,
    this.nextMessage,
    this.breakGroupAbove = false,
    this.participants = const [],
    this.onScrollToPromoteSource,
    this.onOpenCoordinationItem,
    this.hideCoordinationLifecycleFooter = false,
    this.pinnedFact,
    this.highlightedMessageId,
    this.promotedChildBeaconId,
    this.receipt,
    this.capabilities = const RoomCapabilities.request(),
    this.pollsClosed = false,
    this.peopleTagsEnabled = kPeopleTagsEnabled,
    this.requestAuthorId = '',
    super.key,
  });

  final RoomMessage message;

  /// The Request author: their messages carry the "Author" mark when the
  /// room's capabilities ask for it ([RoomCapabilities.authorMark]).
  final String requestAuthorId;

  /// Offers the author menu (Profile, "Add to tag…") on other people's
  /// messages; off with the feature gate.
  final bool peopleTagsEnabled;

  /// The hosting Request is final (read-only): a poll on this message shows
  /// its results to everyone and takes no votes (#609).
  final bool pollsClosed;

  /// Request-only features the hosting room offers.
  final RoomCapabilities capabilities;

  /// Sender read/delivery state for the viewer's own messages; ignored for others.
  final RoomMessageReceipt? receipt;

  /// The source message's published child ID, with a loaded `childCreated`
  /// notice as a fallback. Enables [BeaconChildPromotionFooter] below the
  /// bubble in rooms that support child promotion.
  final String? promotedChildBeaconId;

  final RoomMessage? previousMessage;

  final RoomMessage? nextMessage;

  /// True when a date pill, unread band, or promoted child ends the group above.
  final bool breakGroupAbove;

  /// Current user (for aligning / styling mine vs others').
  final Profile myProfile;

  /// Open actions for this message (tap / secondary tap on bubble).
  final void Function(RoomMessage message)? onActionsPressed;

  /// Starts composer reply mode for this message.
  final void Function(RoomMessage message)? onReplyPressed;

  /// Scrolls to the original message referenced by a reply quote.
  final void Function(String messageId)? onJumpToReply;

  /// Jumps the chat viewport to the source message (promote pin bar).
  final void Function(String messageId)? onScrollToPromoteSource;

  /// Opens item thread or scrolls to plan anchor from footer / inline card.
  final void Function(CoordinationItem item)? onOpenCoordinationItem;

  /// True in item discussion thread (no lifecycle footer rows).
  final bool hideCoordinationLifecycleFooter;

  /// Active pinned fact card for this message, when present.
  final BeaconFactCard? pinnedFact;

  /// When set, only this tile's bubble rebuilds for jump-target highlight.
  final ValueListenable<String?>? highlightedMessageId;

  /// Member-only file attachments (download + share flow).
  final Future<void> Function(RoomMessageAttachment attachment)?
  onOpenFileAttachment;

  final Future<void> Function(String messageId, String emoji)? onToggleReaction;

  final Future<void> Function(
    String pollingId,
    List<String> variantIds, {
    int? score,
  })?
  onVotePoll;

  /// Answers the «Who'll take it?» baton under this message.
  final void Function(
    String batonId,
    bool canHelp, {
    String? partnerUserId,
  })?
  onBatonRespond;

  /// Partner only: answers an invitation to take the baton together.
  final void Function(
    String batonId,
    String inviterUserId, {
    required bool accept,
  })?
  onBatonPartnerRespond;

  /// Author only: picks who takes the baton (`null` user id = server picks).
  final void Function(String batonId, String? userId)? onBatonSelect;

  /// Author only: cancels the baton under this message.
  final void Function(String batonId)? onBatonCancel;

  final List<BeaconParticipant> participants;

  /// Fact-pin notify row: semantic fact marker + scroll target in payload.
  static bool isFactPinNotification(RoomMessage m) {
    final marker = m.semanticMarker;
    if (marker != BeaconRoomSemanticMarker.pinFactPublic &&
        marker != BeaconRoomSemanticMarker.pinFactPrivate) {
      return false;
    }
    final src = m.sourceMessageId;
    return src != null && src.trim().isNotEmpty;
  }

  /// One line of the baton message [sourceId] when it is loaded in the room
  /// and has text; null otherwise (then the plain «{name} took it.» shows).
  static String? _batonAskExcerpt(BuildContext context, String sourceId) {
    final RoomCubit cubit;
    try {
      cubit = context.read<RoomCubit>();
    } on Exception {
      return null;
    }
    for (final m in cubit.state.messages) {
      if (m.id != sourceId) continue;
      final line = m.body.trim().replaceAll(RegExp(r'\s+'), ' ');
      if (line.isEmpty) return null;
      final runes = line.runes;
      return runes.length <= _batonAskExcerptMaxChars
          ? line
          : '${String.fromCharCodes(runes.take(_batonAskExcerptMaxChars))}…';
    }
    return null;
  }

  static const _batonAskExcerptMaxChars = 80;

  /// Taker of a «{name} took it.» system line; null without a usable payload.
  static String? batonTakerUserId(RoomMessage m) => _batonTaken(m)?.taker;

  /// Co-taker on a «{A} and {X} took it.» system line; null when solo.
  static String? batonCoTakerUserId(RoomMessage m) => _batonTaken(m)?.coTaker;

  static ({String? taker, String? coTaker, bool displayCoTakerFirst})?
  _batonTaken(RoomMessage message) {
    final raw = message.systemPayloadJson;
    if (raw == null || raw.trim().isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return null;
      String? userId(Object? value) =>
          value is String && value.trim().isNotEmpty ? value.trim() : null;
      return (
        taker: userId(decoded['takerUserId']),
        coTaker: userId(decoded['coTakerUserId']),
        displayCoTakerFirst: decoded['displayCoTakerFirst'] == true,
      );
    } on FormatException {
      return null;
    }
  }

  static bool isParticipantJoinedNotification(RoomMessage m) =>
      m.semanticMarker == BeaconRoomSemanticMarker.participantJoined;

  static Map<String, String>? participantJoinedPayload(RoomMessage m) {
    final raw = m.systemPayloadJson;
    if (raw == null || raw.trim().isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return null;
      final joinedUserId = decoded['joinedUserId'];
      if (joinedUserId is! String || joinedUserId.trim().isEmpty) {
        return null;
      }
      final reason = decoded['admissionReason'];
      final offerNote = decoded['offerNote'];
      return {
        'joinedUserId': joinedUserId.trim(),
        'admissionReason': reason is String ? reason.trim() : '',
        'offerNote': offerNote is String ? offerNote.trim() : '',
      };
    } on Object {
      return null;
    }
  }

  /// The words of a `requestEdited` line (#528): who set the next step or
  /// renamed the Request, and to what. [isSelf] reads «You …»; an empty
  /// [actorName] is an account deleted since.
  @visibleForTesting
  static String requestEditLine(
    L10n l10n,
    RoomRequestEdit edit, {
    required String actorName,
    required bool isSelf,
  }) => switch (edit.field) {
    RoomRequestEditField.nextStep =>
      isSelf
          ? l10n.roomNextStepSetBySelf(edit.to)
          : actorName.isNotEmpty
          ? l10n.roomNextStepSetByActor(actorName, edit.to)
          : l10n.roomNextStepSetByFormerMember(edit.to),
    RoomRequestEditField.title =>
      isSelf
          ? l10n.roomTitleChangedBySelf(edit.from, edit.to)
          : actorName.isNotEmpty
          ? l10n.roomTitleChangedByActor(actorName, edit.from, edit.to)
          : l10n.roomTitleChangedByFormerMember(edit.from, edit.to),
  };

  /// `participantLeft` system payload (server contract, B084):
  /// `leftUserId`, `withdrawReason` (key) and an optional `note`.
  @visibleForTesting
  static ({String leftUserId, String withdrawReason, String note})?
  participantLeftPayload(RoomMessage m) {
    if (m.semanticMarker != BeaconRoomSemanticMarker.participantLeft) {
      return null;
    }
    final raw = m.systemPayloadJson;
    if (raw == null || raw.trim().isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return null;
      final leftUserId = decoded['leftUserId'];
      if (leftUserId is! String || leftUserId.trim().isEmpty) return null;
      final reason = decoded['withdrawReason'];
      final note = decoded['note'];
      return (
        leftUserId: leftUserId.trim(),
        withdrawReason: reason is String ? reason.trim() : '',
        note: note is String ? note.trim() : '',
      );
    } on Object {
      return null;
    }
  }

  /// `participantRemoved` system payload (server contract, #489): only
  /// `removedUserId`. Anything else in the payload is ignored (U41).
  @visibleForTesting
  static String? participantRemovedUserId(RoomMessage m) {
    if (m.semanticMarker != BeaconRoomSemanticMarker.participantRemoved) {
      return null;
    }
    final raw = m.systemPayloadJson;
    if (raw == null || raw.trim().isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return null;
      final removedUserId = decoded['removedUserId'];
      if (removedUserId is! String || removedUserId.trim().isEmpty) {
        return null;
      }
      return removedUserId.trim();
    } on Object {
      return null;
    }
  }

  /// Status names as the status sheet shows them.
  @visibleForTesting
  static String roomLogStatusLabel(L10n l10n, BeaconStatus status) =>
      _statusLineLabel(l10n, status);

  static String _statusLineLabel(L10n l10n, BeaconStatus status) =>
      switch (status) {
        BeaconStatus.draft => l10n.beaconStatusRowDraft,
        BeaconStatus.open => l10n.beaconStatusRowOpen,
        BeaconStatus.needsMoreHelp => l10n.coordinationMoreHelpNeeded,
        BeaconStatus.enoughHelp => l10n.coordinationEnoughHelp,
        BeaconStatus.reviewOpen => l10n.beaconStatusRowWrappingUp,
        BeaconStatus.closed => l10n.beaconStatusRowClosed,
        BeaconStatus.cancelled => l10n.beaconStatusRowCancelled,
        BeaconStatus.deleted => l10n.beaconLifecycleDeleted,
      };

  static bool isFactEditOrUnpinLine(RoomMessage m) =>
      m.semanticMarker == BeaconRoomSemanticMarker.factEdited ||
      m.semanticMarker == BeaconRoomSemanticMarker.factUnpinned;

  /// Fact edit / unpin system payload (server contract): `factCardId`,
  /// `pinnedBy`, `factText`, and `revisionSeq` on edits.
  @visibleForTesting
  static ({
    String factCardId,
    String pinnedBy,
    String factText,
    int? revisionSeq,
  })?
  factSystemPayload(RoomMessage m) {
    final raw = m.systemPayloadJson;
    if (raw == null || raw.trim().isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return null;
      final factCardId = decoded['factCardId'];
      if (factCardId is! String || factCardId.trim().isEmpty) return null;
      final pinnedBy = decoded['pinnedBy'];
      final factText = decoded['factText'];
      final revisionSeq = decoded['revisionSeq'];
      return (
        factCardId: factCardId.trim(),
        pinnedBy: pinnedBy is String ? pinnedBy.trim() : '',
        factText: factText is String ? factText.trim() : '',
        revisionSeq: revisionSeq is num ? revisionSeq.toInt() : null,
      );
    } on Object {
      return null;
    }
  }

  /// «Brought facts» system payload (server contract): `factCardIds`,
  /// `count`, `originBeaconKind` (0 Request, 1 Post, absent when mixed) and
  /// `factText` only when `count` is 1.
  @visibleForTesting
  static ({
    List<String> factCardIds,
    int count,
    int? originBeaconKind,
    String factText,
  })?
  factsBroughtPayload(RoomMessage m) {
    final raw = m.systemPayloadJson;
    if (raw == null || raw.trim().isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return null;
      final ids = decoded['factCardIds'];
      final count = decoded['count'];
      final kind = decoded['originBeaconKind'];
      final text = decoded['factText'];
      if (ids is! List || count is! num) return null;
      return (
        factCardIds: [
          for (final id in ids)
            if (id is String) id,
        ],
        count: count.toInt(),
        originBeaconKind: kind is num ? kind.toInt() : null,
        factText: text is String ? text.trim() : '',
      );
    } on Object {
      return null;
    }
  }

  static const _factExcerptMaxChars = 140;

  static String _factExcerpt(String text) => text.length <= _factExcerptMaxChars
      ? text
      : '${text.substring(0, _factExcerptMaxChars).trimRight()}…';

  static String _participantDisplayName({
    required List<BeaconParticipant> participants,
    required String userId,
    required Profile viewer,
    required L10n l10n,
  }) {
    final row = participants.where((p) => p.userId == userId).firstOrNull;
    if (row != null && row.userTitle.trim().isNotEmpty) {
      return SelfUserHighlight.displayName(
        l10n,
        profileFromBeaconParticipant(row),
        viewer.id,
      );
    }
    if (userId == viewer.id) {
      return l10n.labelYou;
    }
    // #742: no participant row yet (a live admission line lands before the
    // list refreshes). Never show the raw user ID.
    return l10n.beaconRoomUnknownParticipant;
  }

  /// Centered coordination timeline row pointing at a source message.
  @visibleForTesting
  static bool isCoordinationTimelineNotifyRow(RoomMessage m) {
    if (isFactPinNotification(m)) return false;
    if (isPlanAnnounceBar(m)) return false;
    final lid = m.linkedItemId;
    final ev = m.linkedEventKind;
    if (lid == null || lid.trim().isEmpty || ev == null) return false;

    final src = m.sourceMessageId?.trim();
    if (src != null && src.isNotEmpty) {
      return m.id != src;
    }

    final anchor = m.linkedItemLinkedMessageId?.trim();
    if (anchor != null && anchor.isNotEmpty) {
      if (m.id == anchor) return false;
      return ev != CoordinationItemEventKind.created.value;
    }

    if (ev == CoordinationItemEventKind.created.value) return false;
    if (m.semanticMarker != null) return false;
    return m.body.trim().isEmpty;
  }

  /// Scroll target for [isCoordinationTimelineNotifyRow] (payload or enrichment).
  @visibleForTesting
  static String? coordinationTimelineAnchorMessageId(RoomMessage m) {
    final src = m.sourceMessageId?.trim();
    if (src != null && src.isNotEmpty) return src;
    final anchor = m.linkedItemLinkedMessageId?.trim();
    if (anchor != null && anchor.isNotEmpty) return anchor;
    return null;
  }

  /// Plan updated from room menu (no linked chat message).
  static bool isPlanAnnounceBar(RoomMessage m) {
    if (m.linkedItemKind != CoordinationItemKind.plan.value) return false;
    if (m.linkedEventKind != CoordinationItemEventKind.created.value) {
      return false;
    }
    if (m.sourceMessageId != null) return false;
    if (m.semanticMarker != null) return false;
    return m.body.trim().isEmpty;
  }

  static bool showMarkDoneFooter(RoomMessage m) =>
      m.semanticMarker == BeaconRoomSemanticMarker.done;

  /// Bottom-row coordination indicator (replaces inline coordination plaques).
  @visibleForTesting
  static bool showCoordinationItemFooter(RoomMessage m) {
    if (isPlanAnnounceBar(m)) return false;
    if (isCoordinationTimelineNotifyRow(m)) return false;
    if (isFactPinNotification(m)) return false;
    final ev = m.linkedEventKind;
    if (m.linkedItemId == null || m.linkedItemId!.trim().isEmpty) {
      return false;
    }
    if (ev == null) return false;
    return m.linkedCoordinationItem != null;
  }

  /// @deprecated Use [showCoordinationItemFooter].
  static bool showLifecycleFooter(RoomMessage m) =>
      showCoordinationItemFooter(m) && m.isPromotedSourceMessage;

  @visibleForTesting
  static bool isThreadEntryKind(CoordinationItemKind kind) =>
      kind.hasDirectedParties;

  /// Ask / promise / blocker marks stay vivid on cards so thread access matches open items.
  @visibleForTesting
  static Color threadMarkAccent(TenturaTokens tt, CoordinationItemKind kind) =>
      coordinationItemColor(tt, kind, CoordinationItemStatus.open);

  static Profile? profileForUserId(
    String userId,
    List<BeaconParticipant> participants, {
    Profile? viewerProfile,
  }) {
    if (userId.isEmpty) return null;
    return profileForParticipant(
      participants,
      userId,
      viewerProfile: viewerProfile,
    );
  }

  static String _coordKindShortLabel(L10n l10n, CoordinationItemKind? k) =>
      switch (k) {
        CoordinationItemKind.plan => l10n.coordinationPlanCardLabel,
        CoordinationItemKind.ask => l10n.coordinationAskCardLabel,
        CoordinationItemKind.promise => l10n.coordinationPromiseCardLabel,
        CoordinationItemKind.blocker => l10n.coordinationBlockerCardLabel,
        null => l10n.coordinationItemCardTitle,
      };

  static bool _isLinkedCoordSemantic(RoomMessage m) =>
      m.linkedItemId != null && m.linkedItemId!.trim().isNotEmpty;

  /// True when [a] and [b] must not share a Telegram-style avatar group.
  static bool _groupBreak(RoomMessage? a, RoomMessage? b) {
    if (a == null || b == null) return true;
    if (a.authorId != b.authorId) return true;
    if (_isLinkedCoordSemantic(a) || _isLinkedCoordSemantic(b)) return true;
    final delta = b.createdAt.difference(a.createdAt).inSeconds;
    if (delta < 0 || delta >= 900) return true;
    return false;
  }

  String _semanticShortLabel(L10n l10n, int? marker) => switch (marker) {
    BeaconRoomSemanticMarker.updatePlan => l10n.beaconRoomSemanticPlan,
    BeaconRoomSemanticMarker.pinFactPublic => l10n.beaconRoomSemanticPublicFact,
    BeaconRoomSemanticMarker.pinFactPrivate => l10n.beaconRoomSemanticRoomFact,
    BeaconRoomSemanticMarker.participantStatusChanged =>
      l10n.beaconRoomSemanticParticipantStatus,
    BeaconRoomSemanticMarker.blocker => l10n.beaconRoomSemanticBlocker,
    BeaconRoomSemanticMarker.needInfo => l10n.beaconRoomSemanticNeedInfo,
    BeaconRoomSemanticMarker.done => l10n.beaconRoomSemanticDone,
    BeaconRoomSemanticMarker.poll => l10n.beaconRoomSemanticPoll,
    BeaconRoomSemanticMarker.baton => l10n.beaconRoomSemanticBaton,
    BeaconRoomSemanticMarker.participantJoined =>
      l10n.beaconRoomSemanticParticipantJoined,
    BeaconRoomSemanticMarker.participantLeft =>
      l10n.beaconRoomSemanticParticipantLeft,
    BeaconRoomSemanticMarker.participantRemoved =>
      l10n.beaconRoomSemanticParticipantStatus,
    _ => marker == null ? '' : l10n.beaconRoomSemanticSystem,
  };

  static bool _isBatonMessage(RoomMessage m) =>
      m.semanticMarker == BeaconRoomSemanticMarker.baton;

  static String _bodyForDisplay(RoomMessage message) {
    final raw = message.body.trim();
    if (raw.isNotEmpty) return raw;
    final sp = message.systemPayloadJson;
    if (sp == null || sp.isEmpty) return '';
    try {
      final map = jsonDecode(sp);
      if (map is! Map<String, dynamic>) return '';
      final line = map['currentLine'] ?? map['currentPlan'];
      if (line is String && line.trim().isNotEmpty) return line.trim();
      final fact = map['factText'];
      if (fact is String && fact.trim().isNotEmpty) return fact.trim();
      final req = map['requestText'];
      if (req is String && req.trim().isNotEmpty) return req.trim();
    } on Object catch (_) {}
    return '';
  }

  static Set<String> _viewerReactionEmojiSet(RoomMessage m) {
    final raw = m.myReaction;
    if (raw == null || raw.trim().isEmpty) return {};
    return raw
        .split(',')
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toSet();
  }

  static List<MapEntry<String, int>> _sortedReactionEntries(RoomMessage m) {
    final entries = m.reactionCounts.entries.toList()
      ..sort((a, b) {
        final countCmp = -a.value.compareTo(b.value);
        if (countCmp != 0) return countCmp;
        return a.key.compareTo(b.key);
      });
    return entries;
  }

  static String _formatAttachmentSize(int bytes) =>
      formatRoomAttachmentSize(bytes);

  static String _formatTime(DateTime t) {
    final l = t.toLocal();
    return '${l.hour.toString().padLeft(2, '0')}:'
        '${l.minute.toString().padLeft(2, '0')}';
  }

  static String _formatMessageTime(DateTime t) => _formatTime(t);

  VoidCallback? _coordinationItemTap(
    BuildContext context,
    CoordinationItem item,
  ) {
    final open = onOpenCoordinationItem;
    if (open != null) {
      return () => open(item);
    }
    return _linkedCoordinationItemOnTap(context, item);
  }

  /// Card inside the bubble (like the poll card): the viewer's answer card,
  /// the author's list of answers, or the status everyone else sees. The
  /// message body is the ask and is shown as the card's title.
  Widget? _batonCard() {
    final baton = message.baton;
    if (baton == null) return null;
    final respond = onBatonRespond;
    final select = onBatonSelect;
    final partnerRespond = onBatonPartnerRespond;
    final cancel = onBatonCancel;
    return RoomBatonCard(
      baton: baton,
      title: _isBatonMessage(message) ? message.body : '',
      participants: participants,
      viewerUserId: myProfile.id,
      batonAuthorUserId: message.authorId,
      onPartnerRespond: partnerRespond == null
          ? null
          : (inviterUserId, {required accept}) =>
                partnerRespond(baton.id, inviterUserId, accept: accept),
      onSelect: select == null ? null : (userId) => select(baton.id, userId),
      onCancel: cancel == null ? null : () => cancel(baton.id),
      onRespond: respond == null
          ? null
          : (canHelp, {partnerUserId}) => respond(
              baton.id,
              canHelp,
              partnerUserId: partnerUserId,
            ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final tt =
        theme.extension<TenturaTokens>() ??
        (theme.brightness == Brightness.dark
            ? TenturaTokens.dark
            : TenturaTokens.light);
    final isMine = message.authorId == myProfile.id;
    final authorMark =
        capabilities.authorMark &&
            requestAuthorId.isNotEmpty &&
            message.authorId == requestAuthorId
        ? l10n.beaconLobbyAuthorBadge
        : null;
    final semantic = _semanticShortLabel(l10n, message.semanticMarker);
    // A baton message's body is the ask, shown as the baton card's title.
    final display = _isBatonMessage(message) && message.baton != null
        ? ''
        : _bodyForDisplay(message);
    final linkedCoord = message.linkedCoordinationItem;
    final linkedEv = message.linkedEventKind;
    final linkedEventKind = linkedEv != null && linkedCoord != null
        ? CoordinationItemEventKind.fromInt(linkedEv)
        : null;
    final isGroupStart =
        breakGroupAbove || _groupBreak(previousMessage, message);
    // A promoted-source footer ends the visual cluster so the next same-author
    // message (if any) starts fresh rather than merging through the footer.
    final childBeaconId = capabilities.childPromotion
        ? promotedChildBeaconId
        : null;
    final batonCard = _batonCard();
    final isGroupEnd =
        childBeaconId != null || _groupBreak(message, nextMessage);

    final topPad = isGroupStart ? tt.bubbleRowTop : 0.0;
    final bottomPad = tt.tightGap;
    final showCoordinationFooter =
        !hideCoordinationLifecycleFooter && showCoordinationItemFooter(message);
    final showMarkDone = showMarkDoneFooter(message);

    if (BeaconHierarchyNotice.isHierarchyNoticeRow(message)) {
      final authorName = message.author.shownName.trim();
      return BeaconHierarchyNotice(
        message: message,
        actorName: authorName.isNotEmpty
            ? authorName
            : _participantDisplayName(
                participants: participants,
                userId: message.authorId,
                viewer: myProfile,
                l10n: l10n,
              ),
      );
    }

    if (capabilities.closure &&
        RoomClosureStoryCard.isClosureStoryRow(message)) {
      return RoomClosureStoryCard(message: message);
    }

    if (message.systemMessageKind == BeaconRoomSystemMessageKind.plan) {
      String planNameOf(String? userId) {
        if (userId == null) return l10n.planNoAssignee;
        final name = _participantDisplayName(
          participants: participants,
          userId: userId,
          viewer: myProfile,
          l10n: l10n,
        );
        return name == userId ? l10n.planDeletedUser : name;
      }

      final authorName = SelfUserHighlight.displayName(
        l10n,
        message.author,
        myProfile.id,
      ).trim();
      return RoomPlanLine(
        message: message,
        actorName: authorName.isNotEmpty
            ? authorName
            : planNameOf(message.authorId.isEmpty ? null : message.authorId),
        nameOf: planNameOf,
      );
    }

    if (message.systemMessageKind ==
        BeaconRoomSystemMessageKind.convertedToRequest) {
      final authorName = message.author.shownName.trim();
      return _CenteredSystemNotice(
        text: l10n.roomConvertedToRequestNotice(
          authorName.isNotEmpty
              ? authorName
              : _participantDisplayName(
                  participants: participants,
                  userId: message.authorId,
                  viewer: myProfile,
                  l10n: l10n,
                ),
        ),
      );
    }

    if (message.systemMessageKind ==
        BeaconRoomSystemMessageKind.statusChanged) {
      final change = RoomStatusChange.fromMessage(message);
      if (change == null) return const SizedBox.shrink();
      final from = _statusLineLabel(l10n, change.from);
      final to = _statusLineLabel(l10n, change.to);
      if (message.authorId.isNotEmpty && message.authorId == myProfile.id) {
        // Own change: a dedicated string, so RU reads «Вы изменили», not
        // «Вы изменил(а)».
        return _CenteredSystemNotice(
          text: l10n.roomStatusChangedBySelf(from, to),
        );
      }
      final actorName = message.authorId.isEmpty
          ? ''
          : SelfUserHighlight.displayName(
              l10n,
              message.author,
              myProfile.id,
            ).trim();
      final actor = actorName.isNotEmpty || message.authorId.isEmpty
          ? actorName
          : _participantDisplayName(
              participants: participants,
              userId: message.authorId,
              viewer: myProfile,
              l10n: l10n,
            );
      return _CenteredSystemNotice(
        text: actor.isNotEmpty
            ? l10n.roomStatusChangedByActor(actor, from, to)
            : change.isAutomatic
            ? l10n.roomStatusChangedAutomatic(from, to)
            // No author on a person's change: their account was deleted.
            : l10n.roomStatusChangedByFormerMember(from, to),
      );
    }

    if (message.systemMessageKind ==
        BeaconRoomSystemMessageKind.requestEdited) {
      final edit = RoomRequestEdit.fromMessage(message);
      if (edit == null) return const SizedBox.shrink();
      final shown = message.authorId.isEmpty
          ? ''
          : SelfUserHighlight.displayName(
              l10n,
              message.author,
              myProfile.id,
            ).trim();
      return _CenteredSystemNotice(
        text: requestEditLine(
          l10n,
          edit,
          actorName: shown.isNotEmpty || message.authorId.isEmpty
              ? shown
              : _participantDisplayName(
                  participants: participants,
                  userId: message.authorId,
                  viewer: myProfile,
                  l10n: l10n,
                ),
          isSelf:
              message.authorId.isNotEmpty && message.authorId == myProfile.id,
        ),
      );
    }

    if (message.semanticMarker == BeaconRoomSemanticMarker.batonTaken) {
      final outcome = _batonTaken(message);
      final takerId = outcome?.taker;
      if (outcome == null || takerId == null) {
        return const SizedBox.shrink();
      }
      final coTakerId = outcome.coTaker;
      final (first, second) = outcome.displayCoTakerFirst && coTakerId != null
          ? (coTakerId, takerId)
          : (takerId, coTakerId);
      // The baton card right above already says «{name} took it.» (#479):
      // the line would only repeat it.
      final sourceId = message.sourceMessageId;
      if (sourceId != null && previousMessage?.id == sourceId) {
        return const SizedBox.shrink();
      }
      final name = _participantDisplayName(
        participants: participants,
        userId: first,
        viewer: myProfile,
        l10n: l10n,
      );
      // Further down the room, say what was taken.
      final ask = sourceId == null ? null : _batonAskExcerpt(context, sourceId);
      final coName = second == null
          ? null
          : _participantDisplayName(
              participants: participants,
              userId: second,
              viewer: myProfile,
              l10n: l10n,
            );
      return _CenteredSystemNotice(
        text: coName != null
            ? (ask == null
                  ? l10n.batonTookItPair(name, coName)
                  : l10n.batonTookItPairAsk(name, coName, ask))
            : (ask == null
                  ? l10n.batonTookIt(name)
                  : l10n.batonTookItAsk(name, ask)),
      );
    }

    if (isParticipantJoinedNotification(message)) {
      final payload = participantJoinedPayload(message);
      if (payload != null) {
        final joinedId = payload['joinedUserId']!;
        final reason = payload['admissionReason'] ?? '';
        final joinedName = _participantDisplayName(
          participants: participants,
          userId: joinedId,
          viewer: myProfile,
          l10n: l10n,
        );
        final actorName = SelfUserHighlight.displayName(
          l10n,
          message.author,
          myProfile.id,
        );
        // The viewer gets second-person copy ("You were admitted…"), not
        // the third-person template with "You" substituted (UI review #200).
        final viewerJoined = joinedId == myProfile.id;
        final viewerAdmitted = message.authorId == myProfile.id;
        final line = reason == 'autoAdmit'
            ? (viewerJoined
                  ? l10n.beaconRoomViewerJoinedAutoAdmit
                  : l10n.beaconRoomParticipantJoinedAutoAdmit(joinedName))
            : (viewerJoined
                  ? l10n.beaconRoomViewerAdmittedByActor(actorName)
                  : viewerAdmitted
                  ? (joinedName == l10n.beaconRoomUnknownParticipant
                        ? l10n.beaconRoomParticipantJoinedBySelfUnknown
                        : l10n.beaconRoomParticipantJoinedBySelf(joinedName))
                  : l10n.beaconRoomParticipantJoinedByActor(
                      joinedName,
                      actorName,
                    ));
        // #527: what the helper offered, quoted under the line that says
        // they joined. A snapshot the server stored in the line at admission,
        // so it neither depends on the live participant list nor changes when
        // the offer is edited or withdrawn.
        final offerNote = payload['offerNote'] ?? '';
        final joinedRow = Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              Icons.person_add_alt_1_outlined,
              size: 14,
              color: scheme.onSurfaceVariant,
            ),
            SizedBox(width: tt.iconTextGap / 2),
            Flexible(
              child: Text(
                line,
                textAlign: TextAlign.center,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                  fontWeight: FontWeight.w500,
                  height: 1.15,
                ),
              ),
            ),
          ],
        );
        return Padding(
          padding: EdgeInsets.fromLTRB(
            tt.screenHPadding,
            topPad / 2,
            tt.screenHPadding,
            bottomPad / 2,
          ),
          child: offerNote.isEmpty
              ? joinedRow
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    joinedRow,
                    SizedBox(height: tt.tightGap),
                    _FoldableOfferQuote(
                      text: l10n.beaconRoomParticipantJoinedOfferQuote(
                        offerNote,
                      ),
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                        fontStyle: FontStyle.italic,
                        height: 1.15,
                      ),
                    ),
                  ],
                ),
        );
      }
    }

    final leftPayload = participantLeftPayload(message);
    if (leftPayload != null) {
      // The helper who left writes the line, so the author carries their
      // name even when they are no longer in the participant list.
      final name = message.authorId == leftPayload.leftUserId
          ? SelfUserHighlight.displayName(l10n, message.author, myProfile.id)
          : _participantDisplayName(
              participants: participants,
              userId: leftPayload.leftUserId,
              viewer: myProfile,
              l10n: l10n,
            );
      final reason =
          withdrawReasonLabel(l10n, leftPayload.withdrawReason) ??
          l10n.withdrawOther;
      final viewerLeft = leftPayload.leftUserId == myProfile.id;
      final line = leftPayload.note.isEmpty
          ? (viewerLeft
                ? l10n.beaconRoomParticipantLeftBySelf(reason)
                : l10n.beaconRoomParticipantLeft(name, reason))
          : (viewerLeft
                ? l10n.beaconRoomParticipantLeftBySelfWithNote(
                    reason,
                    leftPayload.note,
                  )
                : l10n.beaconRoomParticipantLeftWithNote(
                    name,
                    reason,
                    leftPayload.note,
                  ));
      return Padding(
        padding: EdgeInsets.fromLTRB(
          tt.screenHPadding,
          topPad / 2,
          tt.screenHPadding,
          bottomPad / 2,
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              Icons.person_remove_outlined,
              size: 14,
              color: scheme.onSurfaceVariant,
            ),
            SizedBox(width: tt.iconTextGap / 2),
            Flexible(
              child: Text(
                line,
                textAlign: TextAlign.center,
                maxLines: 4,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                  fontWeight: FontWeight.w500,
                  height: 1.15,
                ),
              ),
            ),
          ],
        ),
      );
    }

    final removedUserId = participantRemovedUserId(message);
    if (removedUserId != null) {
      // Neutral line (U41): names the removed helper only, never who removed
      // them (the message author may be the author) or why.
      final name = message.authorId == removedUserId
          ? SelfUserHighlight.displayName(l10n, message.author, myProfile.id)
          : _participantDisplayName(
              participants: participants,
              userId: removedUserId,
              viewer: myProfile,
              l10n: l10n,
            );
      return Padding(
        padding: EdgeInsets.fromLTRB(
          tt.screenHPadding,
          topPad / 2,
          tt.screenHPadding,
          bottomPad / 2,
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              Icons.person_remove_outlined,
              size: 14,
              color: scheme.onSurfaceVariant,
            ),
            SizedBox(width: tt.iconTextGap / 2),
            Flexible(
              child: Text(
                l10n.beaconRoomParticipantRemoved(name),
                textAlign: TextAlign.center,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                  fontWeight: FontWeight.w500,
                  height: 1.15,
                ),
              ),
            ),
          ],
        ),
      );
    }

    if (message.semanticMarker == BeaconRoomSemanticMarker.factsBrought) {
      final brought = factsBroughtPayload(message);
      if (brought != null) {
        final actorName = SelfUserHighlight.displayName(
          l10n,
          message.author,
          myProfile.id,
        );
        final n = brought.count;
        final line = switch ((n == 1, brought.originBeaconKind)) {
          (true, 0) => l10n.beaconRoomFactsBroughtOneFromRequest(actorName),
          (true, 1) => l10n.beaconRoomFactsBroughtOneFromPost(actorName),
          (true, _) => l10n.beaconRoomFactsBroughtOneNoOrigin(actorName),
          (false, 0) => l10n.beaconRoomFactsBroughtManyFromRequest(
            actorName,
            n,
          ),
          (false, 1) => l10n.beaconRoomFactsBroughtManyFromPost(actorName, n),
          (false, _) => l10n.beaconRoomFactsBroughtManyNoOrigin(
            actorName,
            n,
          ),
        };
        final openId = n == 1 ? brought.factCardIds.firstOrNull : null;
        final roomCubit = context.read<RoomCubit?>();
        final fact = openId == null
            ? null
            : roomCubit?.state.factCards
                  .where((f) => f.id == openId)
                  .firstOrNull;
        return _FactSystemLine(
          padding: EdgeInsets.fromLTRB(
            tt.screenHPadding,
            topPad / 2,
            tt.screenHPadding,
            bottomPad / 2,
          ),
          icon: Icons.fact_check_outlined,
          line: line,
          excerpt: n == 1 ? _factExcerpt(brought.factText) : '',
          onWhatChanged: null,
          onOpen: fact == null
              ? null
              : (ctx) => unawaited(
                  showFactActionsSheet(
                    ctx,
                    cubit: roomCubit!,
                    fact: fact,
                    isPost: capabilities.isPost,
                  ),
                ),
        );
      }
    }

    if (isFactEditOrUnpinLine(message)) {
      final payload = factSystemPayload(message);
      if (payload != null) {
        final isEdit =
            message.semanticMarker == BeaconRoomSemanticMarker.factEdited;
        final actorName = SelfUserHighlight.displayName(
          l10n,
          message.author,
          myProfile.id,
        );
        final ownFact =
            payload.pinnedBy.isEmpty || payload.pinnedBy == message.authorId;
        final pinnerName = ownFact
            ? ''
            : _participantDisplayName(
                participants: participants,
                userId: payload.pinnedBy,
                viewer: myProfile,
                l10n: l10n,
              );
        final line = switch ((isEdit, ownFact)) {
          (true, true) => l10n.beaconRoomFactEditedOwnLine(actorName),
          (true, false) => l10n.beaconRoomFactEditedOtherLine(
            actorName,
            pinnerName,
          ),
          (false, true) => l10n.beaconRoomFactUnpinnedOwnLine(actorName),
          (false, false) => l10n.beaconRoomFactUnpinnedOtherLine(
            actorName,
            pinnerName,
          ),
        };
        final revisionSeq = payload.revisionSeq;
        return _FactSystemLine(
          padding: EdgeInsets.fromLTRB(
            tt.screenHPadding,
            topPad / 2,
            tt.screenHPadding,
            bottomPad / 2,
          ),
          icon: isEdit ? Icons.edit_outlined : Icons.push_pin_outlined,
          line: line,
          excerpt: _factExcerpt(payload.factText),
          onWhatChanged:
              capabilities.facts &&
                  isEdit &&
                  revisionSeq != null &&
                  revisionSeq > 1
              ? (ctx) => unawaited(
                  showFactHistorySheet(
                    ctx,
                    beaconId: message.beaconId,
                    factCardId: payload.factCardId,
                    baseRevisionSeq: revisionSeq,
                    canMutate:
                        ctx.read<RoomCubit?>()?.state.canWriteDiscussion ??
                        false,
                  ),
                )
              : null,
        );
      }
    }

    if (isFactPinNotification(message)) {
      final srcId = message.sourceMessageId!;
      final visibilityLabel =
          message.semanticMarker == BeaconRoomSemanticMarker.pinFactPublic
          ? l10n.beaconRoomSemanticPublicFact
          : l10n.beaconRoomSemanticRoomFact;
      return _CenteredTimelineBar(
        padding: EdgeInsets.fromLTRB(
          tt.screenHPadding,
          topPad / 2,
          tt.screenHPadding,
          bottomPad / 2,
        ),
        icon: message.semanticMarker == BeaconRoomSemanticMarker.pinFactPublic
            ? Icons.public_outlined
            : Icons.fact_check_outlined,
        lineBuilder: (authorName) =>
            l10n.beaconRoomFactPinLine(authorName, visibilityLabel),
        author: message.author,
        onTap: onScrollToPromoteSource == null
            ? null
            : () => onScrollToPromoteSource!(srcId),
        accessibilityHint: l10n.beaconRoomPromotePinAccessibilityHint,
        borderRadius: tt.cardRadius,
        scheme: scheme,
        theme: theme,
        iconTextGap: tt.iconTextGap,
      );
    }

    if (isCoordinationTimelineNotifyRow(message)) {
      final srcId = coordinationTimelineAnchorMessageId(message);
      final kind =
          message.linkedCoordinationItem?.kind ??
          (message.linkedItemKind != null
              ? CoordinationItemKind.fromInt(message.linkedItemKind!)
              : null);
      final eventKind = message.linkedEventKind != null
          ? CoordinationItemEventKind.fromInt(message.linkedEventKind!)
          : null;
      if (eventKind == null) {
        return const SizedBox.shrink();
      }
      final isPlanStep = message.linkedCoordinationItem?.isPlanStep ?? false;
      final isCreated = eventKind == CoordinationItemEventKind.created;
      // A plan update promoted from a message announces the new plan text
      // (like a standalone plan update), not a generic "promoted" line — the
      // pinned plan/status updates alongside it.
      if (kind == CoordinationItemKind.plan && isCreated) {
        final title = (message.linkedItemTitle ?? '').trim();
        return _CenteredTimelineBar(
          padding: EdgeInsets.fromLTRB(
            tt.screenHPadding,
            topPad / 2,
            tt.screenHPadding,
            bottomPad / 2,
          ),
          icon: Icons.edit_note_outlined,
          lineBuilder: (authorName) => title.isEmpty
              ? l10n.beaconRoomPlanAnnounceLine(authorName)
              : l10n.beaconRoomPlanAnnounceLineWithTitle(authorName, title),
          author: message.author,
          onTap: srcId == null || onScrollToPromoteSource == null
              ? null
              : () => onScrollToPromoteSource!(srcId),
          accessibilityHint: srcId == null
              ? null
              : l10n.beaconRoomPromotePinAccessibilityHint,
          borderRadius: tt.cardRadius,
          scheme: scheme,
          theme: theme,
          iconTextGap: tt.iconTextGap,
        );
      }
      return _CenteredTimelineBar(
        padding: EdgeInsets.fromLTRB(
          tt.screenHPadding,
          topPad / 2,
          tt.screenHPadding,
          bottomPad / 2,
        ),
        icon: Icons.push_pin_outlined,
        leadingAvatarTrail: kind != null && kind.hasDirectedParties
            ? coordinationDirectedAvatarTrailForItem(
                creatorId: message.linkedItemCreatorId ?? '',
                targetPersonId:
                    message.linkedItemTargetPersonId ??
                    message.linkedCoordinationItem?.targetPersonId,
                participants: participants,
              )
            : null,
        leading: isCreated
            ? null
            : coordinationCompoundEventIcon(
                kind: kind ?? CoordinationItemKind.ask,
                eventKind: eventKind,
                isPlanStep: isPlanStep,
                tt: tt,
                size: 14,
              ),
        lineBuilder: (authorName) {
          if (eventKind == CoordinationItemEventKind.created) {
            return l10n.beaconRoomPromotePinLine(
              authorName,
              _coordKindShortLabel(l10n, kind),
            );
          }
          if (kind == null) return authorName;
          return '$authorName · ${coordinationEventTimelineLabel(l10n, kind, eventKind, isPlanStep: isPlanStep)}';
        },
        author: message.author,
        onTap: srcId == null || onScrollToPromoteSource == null
            ? null
            : () => onScrollToPromoteSource!(srcId),
        accessibilityHint: srcId == null
            ? null
            : l10n.beaconRoomPromotePinAccessibilityHint,
        borderRadius: tt.cardRadius,
        scheme: scheme,
        theme: theme,
        iconTextGap: tt.iconTextGap,
      );
    }

    if (isPlanAnnounceBar(message)) {
      final title = (message.linkedItemTitle ?? '').trim();
      return _CenteredTimelineBar(
        padding: EdgeInsets.fromLTRB(
          tt.screenHPadding,
          topPad / 2,
          tt.screenHPadding,
          bottomPad / 2,
        ),
        icon: Icons.edit_note_outlined,
        lineBuilder: (authorName) => title.isEmpty
            ? l10n.beaconRoomPlanAnnounceLine(authorName)
            : l10n.beaconRoomPlanAnnounceLineWithTitle(authorName, title),
        author: message.author,
        onTap: null,
        accessibilityHint: null,
        borderRadius: tt.cardRadius,
        scheme: scheme,
        theme: theme,
        iconTextGap: tt.iconTextGap,
      );
    }

    final viewerReactions = _viewerReactionEmojiSet(message);

    BeaconParticipant? authorParticipant;
    for (final p in participants) {
      if (p.userId == message.authorId) {
        authorParticipant = p;
        break;
      }
    }
    final authorRoleLabel = authorParticipant?.roleLabel;

    final imageAttachments = message.attachments
        .where((a) => a.isImage && a.imageId.isNotEmpty)
        .toList();
    final fileAttachments = message.attachments.where((a) => a.isFile).toList();

    final handleToUserId = <String, String>{};
    for (final p in participants) {
      final h = p.handle.trim().toLowerCase();
      if (h.isNotEmpty) {
        handleToUserId[h] = p.userId;
      }
    }
    final mentionedIds = message.mentions.toSet();
    // focusedUrl: the link holding keyboard focus is drawn highlighted (#617).
    List<Annotation> annotationsFor(String? focusedUrl) => [
      ...buildUrlAnnotations(linkColor: tt.info, focusedUrl: focusedUrl),
      ...buildRoomMessageMentionAnnotations(
        handleToUserId: handleToUserId,
        mentionedIds: mentionedIds,
        selfUserId: myProfile.id,
        mentionColor: scheme.primary,
        selfMentionBackground: scheme.primaryContainer.withValues(alpha: 0.8),
      ),
    ];
    final mentionAnnotations = annotationsFor(null);
    final explicitMentionSpans = usableRoomMessageMentionSpans(
      spans: message.mentionSpans,
      body: display,
    );

    final editedSuffix = message.editedAt != null
        ? l10n.beaconRoomMessageEdited
        : null;
    final dateLine = [
      _formatMessageTime(message.createdAt),
      ?editedSuffix,
    ].join(' · ');
    final editedAt = message.editedAt;
    final dateLineWidget = editedAt == null
        ? null
        : RoomMessageEditedDateLine(
            time: _formatMessageTime(message.createdAt),
            suffix: l10n.beaconRoomMessageEdited,
            tooltip: l10n.beaconRoomMessageEditedAt(
              _formatMessageTime(editedAt),
            ),
            style: theme.textTheme.labelSmall,
          );
    // Name, priority label and answer per row (and a pair's two avatars) need
    // more than the 75% bubble.
    final needsFullWidthCard = switch (message.baton) {
      final RoomBatonAuthorData a => a.showsTiers || a.pairs.isNotEmpty,
      _ => false,
    };
    final hasMediaOrPoll =
        imageAttachments.isNotEmpty ||
        (message.quotedFact?.attachments.any(
              (a) => a.isImage && a.imageId.isNotEmpty,
            ) ??
            false) ||
        fileAttachments.isNotEmpty ||
        message.linkedPollingId != null ||
        needsFullWidthCard;
    final useInlineMeta = shouldUseInlineTrailingMeta(
      hasDisplayText: display.isNotEmpty,
      hasMediaOrPoll: hasMediaOrPoll,
      reactionCounts: message.reactionCounts,
    );
    double? mediaContentWidth;
    for (final attachment in imageAttachments) {
      if (attachment.width > 0 &&
          (mediaContentWidth == null || attachment.width > mediaContentWidth)) {
        mediaContentWidth = attachment.width.toDouble();
      }
    }
    final bodyStyle = ShowMoreText.buildTextStyle(context).copyWith(
      height: theme.textTheme.bodyMedium?.height,
    );
    TextStyle? explicitMentionStyle(String userId) =>
        roomMessageMentionTextStyle(
          textStyle: bodyStyle,
          isSelfMention: userId == myProfile.id,
          mentionColor: scheme.primary,
          selfMentionBackground: scheme.primaryContainer.withValues(
            alpha: 0.8,
          ),
        );
    final metaStyle = theme.textTheme.labelSmall ?? const TextStyle();
    const trailingGapH = 12.0;
    final trailingGapV = tt.iconTextGap / 2;
    final textDirection = Directionality.of(context);
    final textScaler = MediaQuery.textScalerOf(context);
    final ownReceipt = isMine ? receipt : null;
    final trailingMetrics = useInlineMeta
        ? computeTrailingMetaMetrics(
            dateLine: dateLine,
            metaStyle: metaStyle,
            trailingGapH: trailingGapH,
            trailingGapV: trailingGapV,
            textDirection: textDirection,
            textScaler: textScaler,
            trailingGlyphWidth: ownReceipt != null
                ? kLifecycleFooterIconSize
                : 0,
            glyphGap: ownReceipt != null ? tt.tightGap : 0,
          )
        : null;
    final inlineReceiptGlyph = ownReceipt != null
        ? RoomMessageReceiptGlyph(receipt: ownReceipt)
        : null;

    Widget reactionsAndTime() => _MessageLifecycleFooter(
      message: message,
      participants: participants,
      linkedCoord: linkedCoord,
      viewerReactions: viewerReactions,
      tokens: tt,
      scheme: scheme,
      textTheme: theme.textTheme,
      l10n: l10n,
      showCoordinationFooter: showCoordinationFooter,
      linkedEventKind: linkedEventKind,
      showMarkDone: showMarkDone,
      onToggleReaction: onToggleReaction,
      onOpenItem: linkedCoord == null
          ? null
          : _coordinationItemTap(context, linkedCoord),
      editedSuffix: editedSuffix,
      dateLineWidget: dateLineWidget,
      hideTimestamp: useInlineMeta,
      receipt: ownReceipt,
    );

    Widget coreColumn({required bool showNameHeader}) => Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (showNameHeader)
          BlocBuilder<ProfileCubit, ProfileState>(
            buildWhen: (p, c) => p.profile.id != c.profile.id,
            builder: (context, state) {
              final isSelf = SelfUserHighlight.profileIsSelf(
                message.author,
                state.profile.id,
              );
              final name = Text(
                SelfUserHighlight.displayName(
                  l10n,
                  message.author,
                  state.profile.id,
                ),
                textAlign: TextAlign.start,
                style: SelfUserHighlight.nameStyle(
                  theme,
                  theme.textTheme.labelMedium,
                  isSelf,
                ),
              );
              if (authorMark == null) return name;
              return Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(child: name),
                  SizedBox(width: tt.iconTextGap),
                  TenturaTypeLabel(authorMark),
                ],
              );
            },
          ),
        // A Post's facts have one visibility (plan D5): no ribbon.
        if (pinnedFact != null && !capabilities.isPost) ...[
          Padding(
            padding: EdgeInsets.only(
              top: showNameHeader ? tt.rowGap / 2 : 0,
            ),
            child: RoomPinnedFactVisibilityMark(
              visibility: pinnedFact!.visibility,
            ),
          ),
        ],
        if (message.isReply) ...[
          Padding(
            padding: EdgeInsets.only(
              top: (showNameHeader || pinnedFact != null) ? tt.rowGap / 2 : 0,
            ),
            child: Builder(
              builder: (context) {
                final fields = roomReplyQuoteFields(
                  replyToAuthorTitle: message.replyToAuthorTitle,
                  replyToBodyExcerpt: message.replyToBodyExcerpt,
                  replyToHasAttachments: message.replyToHasAttachments,
                  replyTargetUnavailable: message.replyTargetUnavailable,
                  l10n: l10n,
                );
                return RoomMessageReplyQuote(
                  authorName: fields.authorName,
                  excerpt: fields.excerpt,
                  unavailable: fields.unavailable,
                  replyToMessageId: message.replyToMessageId,
                  onJumpToReply: onJumpToReply,
                );
              },
            ),
          ),
        ],
        if (message.quotedFact case final quoted?) ...[
          Padding(
            padding: EdgeInsets.only(
              top: (showNameHeader || pinnedFact != null || message.isReply)
                  ? tt.rowGap / 2
                  : 0,
            ),
            child: Builder(
              builder: (context) {
                final cubit = context.read<RoomCubit?>();
                final liveFact = cubit?.state.factCards
                    .where((f) => f.id == quoted.factCardId)
                    .firstOrNull;
                return RoomMessageFactQuote(
                  quotedFact: quoted,
                  currentFact: liveFact,
                  onOpen: liveFact == null
                      ? null
                      : () => unawaited(
                          showFactActionsSheet(
                            context,
                            cubit: cubit!,
                            fact: liveFact,
                            isPost: capabilities.isPost,
                          ),
                        ),
                  onOpenHistory: capabilities.facts
                      ? () => unawaited(
                          showFactHistorySheet(
                            context,
                            beaconId: message.beaconId,
                            factCardId: quoted.factCardId,
                            baseRevisionSeq: quoted.currentSeq,
                            canMutate: cubit?.state.canWriteDiscussion ?? false,
                          ),
                        )
                      : null,
                );
              },
            ),
          ),
        ],
        if (semantic.isNotEmpty &&
            !showCoordinationFooter &&
            message.semanticMarker != BeaconRoomSemanticMarker.done)
          Padding(
            padding: EdgeInsets.only(top: tt.iconTextGap / 2),
            child: Text(
              semantic,
              textAlign: TextAlign.start,
              // Fact markers use the brand label color (UI review #199).
              style: theme.textTheme.labelMedium?.copyWith(
                color: scheme.primary,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        if (display.isNotEmpty)
          Padding(
            padding: EdgeInsets.only(top: tt.rowGap / 2),
            // Links in the text are Tab stops that open on Enter (#617).
            child: RoomMessageLinkFocus(
              text: display,
              builder: (context, focusedUrl) {
                final annotations = focusedUrl == null
                    ? mentionAnnotations
                    : annotationsFor(focusedUrl);
                return useInlineMeta && trailingMetrics != null
                    ? RoomMessageTextBody(
                        display: display,
                        dateLine: dateLine,
                        bodyStyle: bodyStyle,
                        metaStyle: metaStyle,
                        metrics: trailingMetrics,
                        mentionAnnotations: annotations,
                        explicitSpans: explicitMentionSpans,
                        explicitMentionStyle: explicitMentionStyle,
                        trailingGlyph: inlineReceiptGlyph,
                        dateLineWidget: dateLineWidget,
                      )
                    // Full body either way: a reaction row must not
                    // fold the text into "read more" (#351).
                    : TenturaSelectionArea(
                        child: Text.rich(
                          buildRoomMessageBodySpanWithExplicitMentions(
                            data: display,
                            textStyle: bodyStyle,
                            plainTextAnnotations: annotations,
                            explicitSpans: explicitMentionSpans,
                            explicitMentionStyle: explicitMentionStyle,
                          ),
                          textAlign: TextAlign.start,
                        ),
                      );
              },
            ),
          ),
        if (imageAttachments.isNotEmpty)
          Padding(
            padding: EdgeInsets.only(top: tt.rowGap / 2),
            child: RoomMessageInlineImageAlbum(
              attachments: imageAttachments,
            ),
          ),
        if (fileAttachments.isNotEmpty)
          Padding(
            padding: EdgeInsets.only(top: tt.rowGap / 2),
            child: Wrap(
              spacing: kSpacingSmall,
              runSpacing: kSpacingSmall,
              children: [
                for (final a in fileAttachments)
                  ActionChip(
                    avatar: const Icon(
                      Icons.insert_drive_file_outlined,
                      size: 22,
                    ),
                    // The name gives way, the size does not: as one string
                    // a long name clipped the size and left a stray "·".
                    label: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Flexible(
                          child: Text(
                            a.fileName.trim().isNotEmpty
                                ? a.fileName
                                : l10n.beaconRoomAttachmentUntitled,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        if (_formatAttachmentSize(a.sizeBytes).isNotEmpty)
                          Text(
                            ' · ${_formatAttachmentSize(a.sizeBytes)}',
                            maxLines: 1,
                          ),
                      ],
                    ),
                    onPressed: onOpenFileAttachment == null
                        ? null
                        : () => unawaited(onOpenFileAttachment!(a)),
                  ),
              ],
            ),
          ),
        if (message.linkedPollingId != null)
          Padding(
            padding: EdgeInsets.only(top: tt.rowGap / 2),
            child: RoomPollCard(
              poll:
                  RoomPollData.tryParse(message.pollDataJson) ??
                  RoomPollData(
                    id: message.linkedPollingId!,
                    question: '',
                    variants: const [],
                    totalVotes: 0,
                    myVariantIds: const [],
                  ),
              participants: participants,
              isAuthor: isMine,
              isClosed: pollsClosed,
              onVote: onVotePoll == null
                  ? null
                  : (variantIds, {score}) => unawaited(
                      onVotePoll!(
                        message.linkedPollingId!,
                        variantIds,
                        score: score,
                      ),
                    ),
            ),
          ),
        if (batonCard != null)
          Padding(
            padding: EdgeInsets.only(top: tt.rowGap / 2),
            child: batonCard,
          ),
        reactionsAndTime(),
      ],
    );

    Widget bubbleShell({
      required Widget child,
      required Color background,
      required Color borderColor,
      required bool attachPrev,
      required bool attachNext,
    }) => Material(
      color: background,
      shape: RoomMessageBubbleShape(
        topLeft: attachPrev ? tt.bubbleRadiusSmall : tt.bubbleRadiusLarge,
        topRight: attachPrev ? tt.bubbleRadiusSmall : tt.bubbleRadiusLarge,
        bottomLeft: attachNext ? tt.bubbleRadiusSmall : tt.bubbleRadiusLarge,
        bottomRight: attachNext ? tt.bubbleRadiusSmall : tt.bubbleRadiusLarge,
        side: BorderSide(color: borderColor),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: tt.cardPadding,
        child: child,
      ),
    );

    final actionsCb = onActionsPressed == null
        ? null
        : () => onActionsPressed!(message);
    final replyCb = onReplyPressed != null && RoomCubit.canReplyTo(message)
        ? () => onReplyPressed!(message)
        : null;
    // Plain tap opens the linked item/thread, else the action sheet (touch
    // only, see [_MessageBubbleInteraction]); double-tap quick-react toggles
    // the heart emoji; the desktop heart button opens the reaction picker.
    final openItemCb = linkedCoord == null
        ? null
        : _coordinationItemTap(context, linkedCoord);
    void Function()? quickReactCb;
    ValueChanged<String>? pickReactionCb;
    final toggleReaction = onToggleReaction;
    // A baton bubble is an interactive card (like a poll): its buttons take
    // their own taps, a tap elsewhere opens the baton-specific menu, and emoji
    // reactions are not offered on it.
    final isBatonBubble = _isBatonMessage(message) && message.baton != null;
    if (toggleReaction != null && !isBatonBubble) {
      quickReactCb = () => unawaited(
        toggleReaction(
          message.id,
          BeaconRoomMessageReaction.quickPickerEmojis.first,
        ),
      );
      pickReactionCb = (emoji) => unawaited(toggleReaction(message.id, emoji));
    }

    // Same shape language in both modes (UI review #204): outgoing is a
    // solid brand container with no outline; incoming is the card surface
    // with the card border so it separates from the scaffold.
    final bubbleBg = isMine ? scheme.primaryContainer : tt.surface;
    final bubbleBorder = isMine ? scheme.primaryContainer : tt.border;

    final replyQuoteFields = message.isReply
        ? roomReplyQuoteFields(
            replyToAuthorTitle: message.replyToAuthorTitle,
            replyToBodyExcerpt: message.replyToBodyExcerpt,
            replyToHasAttachments: message.replyToHasAttachments,
            replyTargetUnavailable: message.replyTargetUnavailable,
            l10n: l10n,
          )
        : null;
    final replyQuoteNameStyle = theme.textTheme.labelSmall?.copyWith(
      fontWeight: FontWeight.w600,
    );
    final replyQuoteExcerptStyle = theme.textTheme.bodySmall?.copyWith(
      color: message.replyTargetUnavailable ? scheme.onSurfaceVariant : null,
    );

    Widget wrapBubbleHighlight(Widget bubble) {
      final listenable = highlightedMessageId;
      if (listenable == null) {
        return bubble;
      }
      return ValueListenableBuilder<String?>(
        valueListenable: listenable,
        builder: (context, highlightedId, child) {
          final active = highlightedId == message.id;
          final disableAnimations = MediaQuery.disableAnimationsOf(context);
          return AnimatedContainer(
            duration: disableAnimations
                ? Duration.zero
                : const Duration(milliseconds: 180),
            curve: Curves.easeOut,
            decoration: active
                ? ShapeDecoration(
                    shape: RoomMessageBubbleShape(
                      topLeft: isGroupStart
                          ? tt.bubbleRadiusLarge
                          : tt.bubbleRadiusSmall,
                      topRight: isGroupStart
                          ? tt.bubbleRadiusLarge
                          : tt.bubbleRadiusSmall,
                      bottomLeft: isGroupEnd
                          ? tt.bubbleRadiusLarge
                          : tt.bubbleRadiusSmall,
                      bottomRight: isGroupEnd
                          ? tt.bubbleRadiusLarge
                          : tt.bubbleRadiusSmall,
                      side: BorderSide(
                        color: tt.attentionHighlight,
                        width: 2,
                      ),
                    ),
                    color: tt.attentionHighlight.withValues(alpha: 0.08),
                  )
                : null,
            child: child,
          );
        },
        child: bubble,
      );
    }

    final bubbleChild = wrapBubbleHighlight(
      bubbleShell(
        background: bubbleBg,
        borderColor: bubbleBorder,
        attachPrev: !isGroupStart,
        attachNext: !isGroupEnd,
        child: coreColumn(
          showNameHeader: !isMine && isGroupStart,
        ),
      ),
    );

    final hasReactions = message.reactionCounts.isNotEmpty;
    final hasFooterContent =
        (showCoordinationFooter && linkedCoord != null) || showMarkDone;
    final shouldHug = shouldHugBubbleWidth(
      hasMediaOrPoll: hasMediaOrPoll,
      hasDisplayText: display.isNotEmpty,
      hasReactions: hasReactions,
      hasFooterContent: hasFooterContent,
    );

    final measuredBubble = LayoutBuilder(
      builder: (context, constraints) {
        final proportionalCap =
            constraints.maxWidth * kRoomMessageBubbleMaxWidthFraction;
        final readableCap = switch (windowClassForWidth(constraints.maxWidth)) {
          WindowClass.compact => proportionalCap,
          WindowClass.regular =>
            proportionalCap < 520 ? proportionalCap : 520.0,
          WindowClass.expanded =>
            proportionalCap < 640 ? proportionalCap : 640.0,
        };
        final mediaCap = readableCap < tt.mediaMaxWidth
            ? readableCap
            : tt.mediaMaxWidth;
        final contentCap = shouldHug
            ? needsFullWidthCard
                  ? constraints.maxWidth
                  : hasMediaOrPoll
                  ? mediaCap
                  : readableCap
            : constraints.maxWidth;
        final cardPaddingH = tt.cardPadding.horizontal;

        double? tightTextWidth;
        if (shouldHug) {
          if (display.isNotEmpty) {
            final bodySpan = explicitMentionSpans.isEmpty
                ? buildRoomMessageAnnotatedBodySpan(
                    data: display,
                    textStyle: bodyStyle,
                    annotations: mentionAnnotations,
                  )
                : buildRoomMessageBodySpanWithExplicitMentions(
                    data: display,
                    textStyle: bodyStyle,
                    plainTextAnnotations: mentionAnnotations,
                    explicitSpans: explicitMentionSpans,
                    explicitMentionStyle: explicitMentionStyle,
                  );
            if (useInlineMeta && trailingMetrics != null) {
              tightTextWidth = measureTightBodyWidthWithTrailingReserve(
                bodySpan: bodySpan,
                trailingReserveWidth: trailingMetrics.reserveWidth,
                maxWidth: contentCap,
                textDirection: textDirection,
                textScaler: textScaler,
              );
            } else {
              tightTextWidth = measureTightTextWidth(
                span: bodySpan,
                maxWidth: contentCap,
                textDirection: textDirection,
                textScaler: textScaler,
              );
            }
          } else {
            tightTextWidth = 0;
          }

          if (!isMine && isGroupStart) {
            final namePainter = TextPainter(
              text: TextSpan(
                text: message.author.shownName,
                style: theme.textTheme.labelMedium,
              ),
              textDirection: textDirection,
              textScaler: textScaler,
            )..layout();
            var nameWidth = namePainter.width;
            if (authorMark != null) {
              final markPainter = TextPainter(
                text: TextSpan(
                  text: authorMark.toUpperCase(),
                  style: TenturaText.eyebrow(tt.textMuted),
                ),
                textDirection: textDirection,
                textScaler: textScaler,
              )..layout();
              nameWidth += tt.iconTextGap + markPainter.width;
              markPainter.dispose();
            }
            if (nameWidth > tightTextWidth) {
              tightTextWidth = nameWidth;
            }
          }

          if (replyQuoteFields != null) {
            final quoteWidth = measureRoomReplyQuoteMinContentWidth(
              authorName: replyQuoteFields.authorName,
              excerpt: replyQuoteFields.excerpt,
              availableWidth: contentCap,
              nameStyle: replyQuoteNameStyle,
              excerptStyle: replyQuoteExcerptStyle,
              textDirection: textDirection,
              textScaler: textScaler,
              tt: tt,
              showAuthor: !replyQuoteFields.unavailable,
            );
            if (quoteWidth > tightTextWidth) {
              tightTextWidth = quoteWidth;
            }
          }

          final footerGap = tt.iconTextGap / 4;
          final lifecycleLabelStyle = theme.textTheme.labelSmall?.copyWith(
            fontWeight: FontWeight.w600,
          );
          final lifecycleTimeStyle = theme.textTheme.labelSmall?.copyWith(
            color: scheme.onSurfaceVariant,
          );
          final hasItemTap = linkedCoord != null;
          final threadMarkExtra =
              (linkedCoord != null &&
                  RoomMessageTile.isThreadEntryKind(linkedCoord.kind))
              ? measureLifecycleThreadMarkWidth(
                  count: linkedCoord.messageCount,
                  hasUnread: linkedCoord.hasUnread,
                  countStyle: lifecycleTimeStyle ?? const TextStyle(),
                  itemGap: footerGap,
                  textDirection: textDirection,
                  textScaler: textScaler,
                )
              : 0.0;
          var footerMinWidth = 0.0;

          if (showCoordinationFooter && linkedCoord != null) {
            final promotionDate =
                message.linkedItemUpdatedAt ?? message.linkedItemCreatedAt;
            if (message.isPromotedSourceMessage &&
                promotionDate != null &&
                lifecycleLabelStyle != null &&
                lifecycleTimeStyle != null) {
              footerMinWidth = measureLifecycleTapRowMinWidth(
                label: _coordKindShortLabel(l10n, linkedCoord.kind),
                time: _formatMessageTime(promotionDate),
                labelStyle: lifecycleLabelStyle,
                timeStyle: lifecycleTimeStyle,
                itemGap: footerGap,
                showChevron: hasItemTap,
                trailingExtraWidth: threadMarkExtra,
                textDirection: textDirection,
                textScaler: textScaler,
              );
            } else if (!message.isPromotedSourceMessage &&
                linkedEventKind != null &&
                lifecycleLabelStyle != null &&
                lifecycleTimeStyle != null) {
              final at = promotionDate ?? message.createdAt;
              footerMinWidth = measureLifecycleTapRowMinWidth(
                label: coordinationEventTimelineLabel(
                  l10n,
                  linkedCoord.kind,
                  linkedEventKind,
                  isPlanStep: linkedCoord.isPlanStep,
                ),
                time: _formatMessageTime(at),
                labelStyle: lifecycleLabelStyle,
                timeStyle: lifecycleTimeStyle,
                itemGap: footerGap,
                showChevron: hasItemTap,
                trailingExtraWidth: threadMarkExtra,
                textDirection: textDirection,
                textScaler: textScaler,
              );
            }

            final status = message.linkedItemStatus;
            final isTerminal =
                status == CoordinationItemStatus.resolved.value ||
                status == CoordinationItemStatus.cancelled.value ||
                status == CoordinationItemStatus.superseded.value;
            final skipResolutionWidth =
                message.isPromotedSourceMessage &&
                promotionDate != null &&
                RoomMessageTile.isThreadEntryKind(linkedCoord.kind);
            if (message.isPromotedSourceMessage &&
                isTerminal &&
                !skipResolutionWidth &&
                lifecycleLabelStyle != null &&
                lifecycleTimeStyle != null) {
              final last = message.lastStatusEvent;
              final eventKind = last != null
                  ? CoordinationItemEventKind.fromInt(last.eventKind)
                  : null;
              final at =
                  last?.at ??
                  message.linkedItemResolvedAt ??
                  message.linkedItemUpdatedAt;
              if (eventKind != null && at != null) {
                final resolutionWidth = measureLifecycleTapRowMinWidth(
                  label: coordinationEventTimelineLabel(
                    l10n,
                    linkedCoord.kind,
                    eventKind,
                    isPlanStep: linkedCoord.isPlanStep,
                  ),
                  time: _formatMessageTime(at),
                  labelStyle: lifecycleLabelStyle,
                  timeStyle: lifecycleTimeStyle,
                  itemGap: footerGap,
                  showChevron: hasItemTap,
                  trailingExtraWidth: threadMarkExtra,
                  textDirection: textDirection,
                  textScaler: textScaler,
                );
                if (resolutionWidth > footerMinWidth) {
                  footerMinWidth = resolutionWidth;
                }
              }
            }
          }

          if (showMarkDone && lifecycleLabelStyle != null) {
            final markDoneWidth = measureMarkDoneRowMinWidth(
              label: l10n.beaconRoomSemanticDone,
              labelStyle: lifecycleLabelStyle.copyWith(color: tt.good),
              itemGap: footerGap,
              textDirection: textDirection,
              textScaler: textScaler,
            );
            if (markDoneWidth > footerMinWidth) {
              footerMinWidth = markDoneWidth;
            }
          }

          if (footerMinWidth > tightTextWidth) {
            tightTextWidth = footerMinWidth;
          }

          if (hasReactions) {
            final emojiStyle =
                theme.textTheme.titleMedium?.copyWith(height: 1) ??
                const TextStyle();
            final countStyle =
                theme.textTheme.labelMedium?.copyWith(height: 1) ??
                const TextStyle();
            final reactorCountsByEmoji = {
              for (final entry in message.reactionCounts.entries)
                entry.key: message.reactors[entry.key]?.length ?? 0,
            };
            tightTextWidth = ensureHugWidthFitsReactionFooter(
              contentWidth: tightTextWidth,
              reactionEntries: _sortedReactionEntries(message),
              reactorCountsByEmoji: reactorCountsByEmoji,
              dateLine: dateLine,
              emojiStyle: emojiStyle,
              countStyle: countStyle,
              timeStyle: metaStyle,
              chipSpacing: kSpacingSmall,
              trailingGapH: trailingGapH,
              textDirection: textDirection,
              textScaler: textScaler,
              trailingGlyphWidth: ownReceipt != null
                  ? kLifecycleFooterIconSize
                  : 0,
              glyphGap: ownReceipt != null ? tt.iconTextGap / 2 : 0,
            );
          }
        }

        var hugContentCap = contentCap;
        if (shouldHug &&
            tightTextWidth != null &&
            tightTextWidth > hugContentCap) {
          hugContentCap = tightTextWidth.clamp(0, constraints.maxWidth);
        }

        final bubbleWidth = measureBubble(
          contentMaxWidth: hugContentCap,
          cardPaddingH: cardPaddingH,
          tightTextWidth: shouldHug ? tightTextWidth : null,
          hasMediaOrPoll: hasMediaOrPoll,
          mediaContentWidth: mediaContentWidth,
          bubbleMinWidth: tt.bubbleMinWidth,
        ).innerWidth;

        return Align(
          alignment: isMine ? Alignment.centerRight : Alignment.centerLeft,
          child: SizedBox(
            width: bubbleWidth,
            child: _MessageBubbleInteraction(
              isMine: isMine,
              onActions: actionsCb,
              onReply: replyCb,
              onOpenItem: openItemCb,
              onQuickReact: quickReactCb,
              onPickReaction: pickReactionCb,
              selectedReactions: _viewerReactionEmojiSet(message),
              toolbarClearanceBelow: childBeaconId != null
                  ? tt.tightGap + TenturaSpacing.hoverActionTarget
                  : 0,
              child: bubbleChild,
            ),
          ),
        );
      },
    );

    final hasAuthorMenu = peopleTagsEnabled && !isMine && isGroupEnd;
    final authorMenuLeading = <PopupMenuEntry<void>>[
      PopupMenuItem<void>(
        onTap: () => context.read<ScreenCubit>().showProfile(message.author.id),
        child: Text(l10n.profile),
      ),
    ];
    final row = isMine
        ? Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                child: Align(
                  alignment: Alignment.centerRight,
                  child: measuredBubble,
                ),
              ),
            ],
          )
        : Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              SizedBox(
                width: tt.avatarGutter,
                child: isGroupEnd
                    ? Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          PersonMenuGestures(
                            enabled: hasAuthorMenu,
                            personId: message.author.id,
                            leading: authorMenuLeading,
                            child: PresenceAvatar.medium(
                              profile: message.author,
                              userId: message.author.id,
                              size: tt.avatarGutter,
                              onTap: () =>
                                  context.read<ScreenCubit>().showProfile(
                                    message.author.id,
                                  ),
                            ),
                          ),
                          if (capabilities.commitmentSheet &&
                              authorParticipant != null &&
                              authorRoleLabel != null) ...[
                            SizedBox(height: tt.tightGap),
                            _AuthorRoleLabel(
                              roleLabel: authorRoleLabel,
                              author: message.author,
                              participant: authorParticipant,
                              avatarGutter: tt.avatarGutter,
                              screenHPadding: tt.screenHPadding,
                            ),
                          ],
                        ],
                      )
                    : const SizedBox.shrink(),
              ),
              Expanded(child: measuredBubble),
              if (hasAuthorMenu)
                PersonMenuButton(
                  personId: message.author.id,
                  leading: authorMenuLeading,
                ),
            ],
          );

    final underBubble = [
      if (childBeaconId != null)
        BeaconChildPromotionFooter(childBeaconId: childBeaconId),
    ];
    return Padding(
      padding: EdgeInsets.fromLTRB(
        isMine ? tt.bubbleFarGutter : tt.screenHPadding,
        topPad,
        tt.screenHPadding,
        bottomPad,
      ),
      child: underBubble.isEmpty
          ? row
          : Column(
              crossAxisAlignment: isMine
                  ? CrossAxisAlignment.end
                  : CrossAxisAlignment.start,
              children: [
                row,
                for (final footer in underBubble) ...[
                  SizedBox(height: tt.tightGap),
                  if (isMine)
                    footer
                  else
                    Row(
                      children: [
                        SizedBox(width: tt.avatarGutter),
                        Flexible(child: footer),
                      ],
                    ),
                ],
              ],
            ),
    );
  }
}

/// Centered fact edit / unpin line: headline, clamped fact excerpt and an
/// optional 'What changed' link that opens the fact history sheet.
class _FactSystemLine extends StatelessWidget {
  const _FactSystemLine({
    required this.padding,
    required this.icon,
    required this.line,
    required this.excerpt,
    required this.onWhatChanged,
    this.onOpen,
  });

  final EdgeInsets padding;
  final IconData icon;
  final String line;
  final String excerpt;
  final void Function(BuildContext context)? onWhatChanged;

  /// Tap on the line / excerpt (e.g. open the fact it names).
  final void Function(BuildContext context)? onOpen;

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final tt = context.tt;
    final labelStyle = theme.textTheme.labelSmall?.copyWith(
      color: scheme.onSurfaceVariant,
      fontWeight: FontWeight.w500,
      height: 1.15,
    );
    final body = Padding(
      padding: padding,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 14, color: scheme.onSurfaceVariant),
              SizedBox(width: tt.iconTextGap / 2),
              Flexible(
                child: Text(
                  line,
                  textAlign: TextAlign.center,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: labelStyle,
                ),
              ),
            ],
          ),
          if (excerpt.isNotEmpty) ...[
            SizedBox(height: tt.tightGap),
            Text(
              excerpt,
              textAlign: TextAlign.center,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
                fontStyle: FontStyle.italic,
              ),
            ),
          ],
          if (onWhatChanged != null)
            TextButton(
              onPressed: () => onWhatChanged!(context),
              child: Text(l10n.beaconRoomFactWhatChanged),
            ),
        ],
      ),
    );
    final open = onOpen;
    return open == null
        ? body
        : InkWell(onTap: () => open(context), child: body);
  }
}

/// Centered in-chat system / promote / fact / plan announce bar.
class _CenteredTimelineBar extends StatelessWidget {
  const _CenteredTimelineBar({
    required this.padding,
    required this.icon,
    required this.lineBuilder,
    required this.author,
    required this.onTap,
    required this.accessibilityHint,
    required this.borderRadius,
    required this.scheme,
    required this.theme,
    required this.iconTextGap,
    this.leading,
    this.leadingAvatarTrail,
  });

  final EdgeInsets padding;
  final IconData icon;
  final Widget? leading;
  final Widget? leadingAvatarTrail;
  final String Function(String authorName) lineBuilder;
  final Profile author;
  final VoidCallback? onTap;
  final String? accessibilityHint;
  final double borderRadius;
  final ColorScheme scheme;
  final ThemeData theme;
  final double iconTextGap;

  static const double _innerV = 4;
  static const double _innerH = 8;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: padding,
      child: BlocBuilder<ProfileCubit, ProfileState>(
        buildWhen: (p, c) => p.profile.id != c.profile.id,
        builder: (context, state) {
          final l10n = L10n.of(context)!;
          final authorName = SelfUserHighlight.displayName(
            l10n,
            author,
            state.profile.id,
          );
          final line = lineBuilder(authorName);
          final content = Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: _innerH,
              vertical: _innerV,
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (leadingAvatarTrail != null) ...[
                  leadingAvatarTrail!,
                  SizedBox(width: iconTextGap / 2),
                ],
                leading ??
                    Icon(
                      icon,
                      size: 14,
                      color: scheme.onSurfaceVariant,
                    ),
                SizedBox(width: iconTextGap / 2),
                Flexible(
                  child: Text(
                    line,
                    textAlign: TextAlign.center,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                      fontWeight: FontWeight.w500,
                      height: 1.15,
                    ),
                  ),
                ),
              ],
            ),
          );
          if (onTap == null) {
            return Semantics(
              label: line,
              child: ExcludeSemantics(child: content),
            );
          }
          return Material(
            color: Colors.transparent,
            child: InkWell(
              onTap: onTap,
              borderRadius: BorderRadius.circular(borderRadius),
              child: Semantics(
                button: true,
                label: line,
                hint: accessibilityHint,
                child: ExcludeSemantics(child: content),
              ),
            ),
          );
        },
      ),
    );
  }
}

/// Emoji bar + right-aligned dates + optional promotion / resolution rows.
class _MessageLifecycleFooter extends StatelessWidget {
  const _MessageLifecycleFooter({
    required this.message,
    required this.participants,
    required this.linkedCoord,
    required this.viewerReactions,
    required this.tokens,
    required this.scheme,
    required this.textTheme,
    required this.l10n,
    required this.showCoordinationFooter,
    required this.linkedEventKind,
    required this.showMarkDone,
    required this.onToggleReaction,
    required this.onOpenItem,
    required this.editedSuffix,
    required this.dateLineWidget,
    this.hideTimestamp = false,
    this.receipt,
  });

  final RoomMessage message;
  final List<BeaconParticipant> participants;
  final CoordinationItem? linkedCoord;
  final CoordinationItemEventKind? linkedEventKind;
  final Set<String> viewerReactions;
  final TenturaTokens tokens;
  final ColorScheme scheme;
  final TextTheme textTheme;
  final L10n l10n;
  final bool showCoordinationFooter;
  final bool showMarkDone;
  final Future<void> Function(String messageId, String emoji)? onToggleReaction;
  final VoidCallback? onOpenItem;
  final String? editedSuffix;
  final Widget? dateLineWidget;
  final bool hideTimestamp;
  final RoomMessageReceipt? receipt;

  static const double _avatarSize = 16;
  static const double _iconSize = 12;
  static const double _minTapHeight = 44;

  static bool _isTerminalStatus(int? status) =>
      status == CoordinationItemStatus.resolved.value ||
      status == CoordinationItemStatus.cancelled.value ||
      status == CoordinationItemStatus.superseded.value;

  @override
  Widget build(BuildContext context) {
    final viewerProfile = context.read<ProfileCubit>().state.profile;
    final reactionEntries = RoomMessageTile._sortedReactionEntries(message);
    final showReactionTimeRow = reactionEntries.isNotEmpty || !hideTimestamp;

    final promotionDate =
        message.linkedItemUpdatedAt ?? message.linkedItemCreatedAt;
    final showPromotionRow =
        showCoordinationFooter &&
        message.isPromotedSourceMessage &&
        linkedCoord != null &&
        promotionDate != null;
    final keepThreadMarkInsteadOfResolution =
        showPromotionRow &&
        linkedCoord != null &&
        RoomMessageTile.isThreadEntryKind(linkedCoord!.kind);

    Widget? resolutionRow;
    if (showCoordinationFooter &&
        message.isPromotedSourceMessage &&
        linkedCoord != null &&
        _isTerminalStatus(message.linkedItemStatus) &&
        !keepThreadMarkInsteadOfResolution) {
      final last = message.lastStatusEvent;
      final eventKind = last != null
          ? CoordinationItemEventKind.fromInt(last.eventKind)
          : null;
      final actorId = last?.actorId ?? '';
      final at =
          last?.at ??
          message.linkedItemResolvedAt ??
          message.linkedItemUpdatedAt;
      if (eventKind != null && at != null) {
        resolutionRow = _lifecycleTapRow(
          context: context,
          profile:
              RoomMessageTile.profileForUserId(
                actorId,
                participants,
                viewerProfile: viewerProfile,
              ) ??
              const Profile(),
          viewerProfile: viewerProfile,
          leading: coordinationCompoundEventIcon(
            kind: linkedCoord!.kind,
            eventKind: eventKind,
            isPlanStep: linkedCoord!.isPlanStep,
            tt: tokens,
            size: _iconSize,
          ),
          accent: coordinationItemEventColor(
            tokens,
            linkedCoord!.kind,
            eventKind,
          ),
          label: coordinationEventTimelineLabel(
            l10n,
            linkedCoord!.kind,
            eventKind,
            isPlanStep: linkedCoord!.isPlanStep,
          ),
          time: RoomMessageTile._formatMessageTime(at),
          onTap: onOpenItem,
          kind: linkedCoord!.kind,
          messageCount: linkedCoord!.messageCount,
          hasUnread: linkedCoord!.hasUnread,
        );
      }
    }

    Widget? promotionRow;
    if (showPromotionRow) {
      final kind = linkedCoord!.kind;
      final promotionAccent = RoomMessageTile.isThreadEntryKind(kind)
          ? RoomMessageTile.threadMarkAccent(tokens, kind)
          : coordinationItemEventColor(
              tokens,
              kind,
              CoordinationItemEventKind.created,
            );
      final targetId =
          message.linkedItemTargetPersonId ?? linkedCoord!.targetPersonId;
      final targetProfile = targetId != null && targetId.trim().isNotEmpty
          ? profileForParticipant(
              participants,
              targetId.trim(),
              viewerProfile: viewerProfile,
            )
          : null;
      promotionRow = _lifecycleTapRow(
        context: context,
        profile:
            RoomMessageTile.profileForUserId(
              message.linkedItemCreatorId ?? '',
              participants,
              viewerProfile: viewerProfile,
            ) ??
            const Profile(),
        targetProfile: targetProfile,
        viewerProfile: viewerProfile,
        leading: coordinationCompoundEventIcon(
          kind: kind,
          eventKind: CoordinationItemEventKind.created,
          isPlanStep: linkedCoord!.isPlanStep,
          tt: tokens,
          size: _iconSize,
          accentOverride: promotionAccent,
        ),
        accent: promotionAccent,
        label: RoomMessageTile._coordKindShortLabel(l10n, kind),
        time: RoomMessageTile._formatMessageTime(promotionDate),
        onTap: onOpenItem,
        kind: kind,
        messageCount: linkedCoord!.messageCount,
        hasUnread: linkedCoord!.hasUnread,
      );
    }

    Widget? eventRow;
    if (showCoordinationFooter &&
        !message.isPromotedSourceMessage &&
        linkedCoord != null &&
        linkedEventKind != null) {
      final at =
          message.linkedItemUpdatedAt ??
          message.linkedItemCreatedAt ??
          message.createdAt;
      final kind = linkedCoord!.kind;
      final useThreadMarkAccent = RoomMessageTile.isThreadEntryKind(kind);
      final eventAccent = useThreadMarkAccent
          ? RoomMessageTile.threadMarkAccent(tokens, kind)
          : coordinationItemEventColor(
              tokens,
              kind,
              linkedEventKind!,
            );
      eventRow = _lifecycleTapRow(
        context: context,
        profile:
            RoomMessageTile.profileForUserId(
              message.authorId,
              participants,
              viewerProfile: viewerProfile,
            ) ??
            message.author,
        viewerProfile: viewerProfile,
        leading: coordinationCompoundEventIcon(
          kind: kind,
          eventKind: linkedEventKind!,
          isPlanStep: linkedCoord!.isPlanStep,
          tt: tokens,
          size: _iconSize,
          accentOverride: useThreadMarkAccent ? eventAccent : null,
        ),
        accent: eventAccent,
        label: coordinationEventTimelineLabel(
          l10n,
          kind,
          linkedEventKind!,
          isPlanStep: linkedCoord!.isPlanStep,
        ),
        time: RoomMessageTile._formatMessageTime(at),
        onTap: onOpenItem,
        kind: kind,
        messageCount: linkedCoord!.messageCount,
        hasUnread: linkedCoord!.hasUnread,
      );
    }

    Widget? markDoneRow;
    if (showMarkDone) {
      final actorProfile =
          RoomMessageTile.profileForUserId(
            message.semanticActorId ?? '',
            participants,
          ) ??
          const Profile();
      markDoneRow = Align(
        alignment: Alignment.centerRight,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            TenturaAvatar.tiny(profile: actorProfile, size: _avatarSize),
            SizedBox(width: tokens.iconTextGap / 4),
            Icon(Icons.task_alt, size: _iconSize, color: tokens.good),
            SizedBox(width: tokens.iconTextGap / 4),
            Text(
              l10n.beaconRoomSemanticDone,
              style: textTheme.labelSmall?.copyWith(
                color: tokens.good,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      );
    }

    final dateLine = hideTimestamp
        ? null
        : [
            RoomMessageTile._formatMessageTime(message.createdAt),
            if (editedSuffix != null) editedSuffix,
          ].join(' · ');

    if (!showReactionTimeRow &&
        promotionRow == null &&
        resolutionRow == null &&
        eventRow == null &&
        markDoneRow == null) {
      return const SizedBox.shrink();
    }

    return Padding(
      padding: EdgeInsets.only(top: tokens.rowGap / 2),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (showReactionTimeRow)
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(
                  child: Wrap(
                    spacing: kSpacingSmall,
                    runSpacing: kSpacingSmall / 2,
                    children: [
                      for (final entry in reactionEntries)
                        UnconstrainedBox(
                          key: ValueKey('${message.id}-re-${entry.key}'),
                          constrainedAxis: Axis.vertical,
                          alignment: Alignment.centerLeft,
                          child: InkWell(
                            onTap: onToggleReaction == null
                                ? null
                                : () => unawaited(
                                    onToggleReaction!(
                                      message.id,
                                      entry.key,
                                    ),
                                  ),
                            onLongPress:
                                (message.reactors[entry.key]?.isNotEmpty ??
                                    false)
                                ? () => unawaited(
                                    showReactionSendersSheet(
                                      context,
                                      reactors: message.reactors,
                                      reactionCounts: message.reactionCounts,
                                      initialEmoji: entry.key,
                                    ),
                                  )
                                : null,
                            borderRadius: BorderRadius.circular(
                              TenturaRadii.avatar,
                            ),
                            child: ConstrainedBox(
                              constraints:
                                  TenturaSpacing.interactiveMinConstraints,
                              child: Center(
                                widthFactor: 1,
                                heightFactor: 1,
                                child: Padding(
                                  padding: kPaddingSmallH.add(
                                    EdgeInsets.symmetric(
                                      vertical: tokens.iconTextGap,
                                    ),
                                  ),
                                  child: DecoratedBox(
                                    decoration: BoxDecoration(
                                      color: viewerReactions.contains(entry.key)
                                          ? scheme.primaryContainer
                                          : scheme.surfaceContainerHighest
                                                .withValues(alpha: 0.75),
                                      borderRadius: BorderRadius.circular(
                                        TenturaRadii.avatar,
                                      ),
                                      border:
                                          viewerReactions.contains(entry.key)
                                          ? Border.all(color: scheme.primary)
                                          : null,
                                    ),
                                    child: Padding(
                                      padding: EdgeInsets.symmetric(
                                        horizontal: kSpacingSmall,
                                        vertical: tokens.tightGap,
                                      ),
                                      child: _RoomReactionChipPill(
                                        emoji: entry.key,
                                        count: entry.value,
                                        reactors:
                                            message.reactors[entry.key] ??
                                            const [],
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                if (dateLine != null)
                  Padding(
                    padding: EdgeInsets.only(left: tokens.iconTextGap / 2),
                    child: receipt == null
                        ? dateLineWidget ??
                              Text(
                                dateLine,
                                style: textTheme.labelSmall,
                              )
                        : Row(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              dateLineWidget ??
                                  Text(
                                    dateLine,
                                    style: textTheme.labelSmall,
                                  ),
                              SizedBox(width: tokens.iconTextGap / 2),
                              RoomMessageReceiptGlyph(receipt: receipt!),
                            ],
                          ),
                  ),
              ],
            ),
          if (promotionRow != null) ...[
            SizedBox(height: tokens.rowGap / 4),
            promotionRow,
          ],
          if (resolutionRow != null) ...[
            SizedBox(height: tokens.rowGap / 4),
            resolutionRow,
          ],
          if (eventRow != null) ...[
            SizedBox(height: tokens.rowGap / 4),
            eventRow,
          ],
          if (markDoneRow != null) ...[
            SizedBox(height: tokens.rowGap / 4),
            markDoneRow,
          ],
        ],
      ),
    );
  }

  Widget _lifecycleTapRow({
    required BuildContext context,
    required Profile profile,
    required Profile viewerProfile,
    required Widget leading,
    required Color accent,
    required String label,
    required String time,
    required VoidCallback? onTap,
    CoordinationItemKind? kind,
    Profile? targetProfile,
    int messageCount = 0,
    bool hasUnread = false,
  }) {
    // Ask/promise/blocker open a real sub-thread → forum mark (+ reply count /
    // unread dot) and a chevron. Plan only scrolls to its anchor → jump glyph.
    final isThread = kind != null && kind.hasDirectedParties;
    final avatarLeading = isThread
        ? coordinationItemProfileAvatarTrail(
            source: profile,
            target: targetProfile,
            avatarSize: _avatarSize,
            viewerProfile: viewerProfile,
          )
        : TenturaAvatar.tiny(profile: profile, size: _avatarSize);
    final row = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        avatarLeading,
        SizedBox(width: tokens.iconTextGap / 4),
        leading,
        SizedBox(width: tokens.iconTextGap / 4),
        Flexible(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: textTheme.labelSmall?.copyWith(
              color: accent,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        SizedBox(width: tokens.iconTextGap / 4),
        Text(
          time,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: textTheme.labelSmall?.copyWith(
            color: scheme.onSurfaceVariant,
          ),
        ),
        if (onTap != null && isThread) ...[
          SizedBox(width: tokens.iconTextGap / 4),
          Icon(
            Icons.forum_outlined,
            size: _iconSize,
            color: scheme.onSurfaceVariant,
          ),
          if (messageCount > 0) ...[
            SizedBox(width: tokens.iconTextGap / 4),
            Text(
              '$messageCount',
              maxLines: 1,
              style: textTheme.labelSmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
          ],
          if (hasUnread) ...[
            SizedBox(width: tokens.iconTextGap / 4),
            Container(
              width: kLifecycleUnreadDotSize,
              height: kLifecycleUnreadDotSize,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: tokens.info,
              ),
            ),
          ],
          SizedBox(width: tokens.iconTextGap / 4),
          Icon(
            Icons.chevron_right,
            size: _iconSize,
            color: scheme.onSurfaceVariant,
          ),
        ] else if (onTap != null) ...[
          SizedBox(width: tokens.iconTextGap / 4),
          Icon(
            Icons.subdirectory_arrow_left,
            size: _iconSize,
            color: scheme.onSurfaceVariant,
          ),
        ],
      ],
    );

    final content = ConstrainedBox(
      constraints: const BoxConstraints(minHeight: _minTapHeight),
      child: Align(
        alignment: Alignment.centerRight,
        child: row,
      ),
    );

    if (onTap == null) return content;
    return Align(
      alignment: Alignment.centerRight,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(tokens.cardRadius / 2),
          child: Semantics(
            button: true,
            label: label,
            child: ExcludeSemantics(child: content),
          ),
        ),
      ),
    );
  }
}

/// Emoji + overlapping reactor avatars (Telegram-style), or count fallback.
class _RoomReactionChipPill extends StatelessWidget {
  const _RoomReactionChipPill({
    required this.emoji,
    required this.count,
    required this.reactors,
  });

  final String emoji;

  final int count;

  final List<Profile> reactors;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          emoji,
          style: theme.textTheme.titleMedium?.copyWith(height: 1),
        ),
        const SizedBox(width: 4),
        if (reactors.isNotEmpty)
          _ReactorAvatarStrip(profiles: reactors)
        else
          Text(
            '$count',
            style: theme.textTheme.labelMedium?.copyWith(height: 1),
          ),
      ],
    );
  }
}

class _ReactorAvatarStrip extends StatelessWidget {
  const _ReactorAvatarStrip({required this.profiles});

  final List<Profile> profiles;

  static const double _size = 16;

  static const double _overlap = 4;

  static const int _maxVisible = 3;

  static const double _step = _size - _overlap;

  /// Stack height: room for `AvatarRated` plus up to 2px ring (self highlight).
  static const double _stackCross = _size + 4;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final n = profiles.length;
    if (n == 0) {
      return const SizedBox.shrink();
    }

    final overflow = n > _maxVisible ? n - _maxVisible : 0;
    final visible = profiles.take(_maxVisible).toList();
    final extraSlots = overflow > 0 ? 1 : 0;
    final width = _size + (visible.length + extraSlots - 1) * _step;

    return BlocBuilder<ProfileCubit, ProfileState>(
      buildWhen: (p, c) => p.profile.id != c.profile.id,
      builder: (context, state) {
        final theme = Theme.of(context);
        final ringColor = scheme.surfaceContainerLowest;

        return SizedBox(
          width: width,
          height: _stackCross,
          child: Stack(
            alignment: Alignment.centerLeft,
            clipBehavior: Clip.none,
            children: [
              for (var i = 0; i < visible.length; i++)
                Positioned(
                  left: i * _step,
                  top: 0,
                  bottom: 0,
                  child: Align(
                    child: TenturaAvatar.tiny(
                      profile: visible[i],
                      size: _size,
                      isSelf: SelfUserHighlight.profileIsSelf(
                        visible[i],
                        state.profile.id,
                      ),
                    ),
                  ),
                ),
              if (overflow > 0)
                Positioned(
                  left: visible.length * _step,
                  top: 0,
                  bottom: 0,
                  child: Align(
                    child: Container(
                      width: _size,
                      height: _size,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: scheme.surfaceContainerHigh,
                        border: Border.all(color: ringColor),
                      ),
                      alignment: Alignment.center,
                      child: Text(
                        '+$overflow',
                        style: theme.textTheme.labelMedium!.copyWith(
                          fontWeight: FontWeight.w700,
                          color: scheme.onSurfaceVariant,
                          height: 1,
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

/// The helper's quoted offer under an admission line: folded to two lines,
/// a tap shows all of it and another folds it again.
class _FoldableOfferQuote extends StatefulWidget {
  const _FoldableOfferQuote({required this.text, required this.style});

  final String text;
  final TextStyle? style;

  @override
  State<_FoldableOfferQuote> createState() => _FoldableOfferQuoteState();
}

class _FoldableOfferQuoteState extends State<_FoldableOfferQuote> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) => GestureDetector(
    behavior: HitTestBehavior.opaque,
    onTap: () => setState(() => _expanded = !_expanded),
    child: Text(
      widget.text,
      key: const Key('room-participant-joined-offer-quote'),
      textAlign: TextAlign.center,
      maxLines: _expanded ? null : 2,
      overflow: _expanded ? TextOverflow.visible : TextOverflow.ellipsis,
      style: widget.style,
    ),
  );
}

/// Pointer-adaptive interaction wrapper for a message bubble.
///
/// Touch: a plain tap opens the action sheet like Telegram (or the linked item,
/// when the message has one); long-press grows the bubble ~4% during the hold,
/// confirms with a haptic and opens the sheet too; double-tap quick-reacts.
/// Desktop/mouse/trackpad: secondary-tap (right-click / Mac ctrl-click /
/// two-finger) anywhere on the bubble, its selectable text included, opens the
/// sheet and a hover toolbar exposes reply, the reaction picker (heart) and
/// more. Keyboard: Tab focuses the bubble, and Enter, the Menu key or
/// Shift+F10 open the sheet (#456). Tap / long-press / double-tap are filtered to touch
/// pointers so a mouse can't trigger them and a left click stays free for text
/// selection.
class _MessageBubbleInteraction extends StatefulWidget {
  const _MessageBubbleInteraction({
    required this.child,
    required this.isMine,
    required this.onActions,
    required this.onOpenItem,
    required this.onQuickReact,
    required this.onPickReaction,
    required this.selectedReactions,
    this.onReply,
    this.toolbarClearanceBelow = 0,
  });

  final Widget child;
  final bool isMine;
  final double toolbarClearanceBelow;
  final VoidCallback? onActions;

  final VoidCallback? onReply;
  final VoidCallback? onOpenItem;
  final VoidCallback? onQuickReact;
  final ValueChanged<String>? onPickReaction;
  final Set<String> selectedReactions;

  @override
  State<_MessageBubbleInteraction> createState() =>
      _MessageBubbleInteractionState();
}

class _MessageBubbleInteractionState extends State<_MessageBubbleInteraction>
    with SingleTickerProviderStateMixin {
  static const _touchOnly = {PointerDeviceKind.touch};
  static const _touchOrStylus = {
    PointerDeviceKind.touch,
    PointerDeviceKind.stylus,
  };

  /// Tops out just before [kLongPressTimeout] (500ms) so the peak is on screen
  /// the frame the action sheet is requested.
  static const _growDuration = Duration(milliseconds: 440);
  static const _settleDuration = Duration(milliseconds: 120);

  /// Nothing moves for the first ~110ms: onLongPressDown fires on every
  /// touch-down, so plain taps and scroll starts must cancel before any
  /// visible growth.
  static const _growCurve = Interval(0.25, 1, curve: Curves.easeOutCubic);
  static const _pressedScale = 1.04;

  late final AnimationController _pressController = AnimationController(
    vsync: this,
    duration: _growDuration,
    reverseDuration: _settleDuration,
  );

  late final Animation<double> _pressScale = _pressController.drive(
    Tween<double>(
      begin: 1,
      end: _pressedScale,
    ).chain(CurveTween(curve: _growCurve)),
  );

  /// How far the hover toolbar dips into the bubble's top padding (or its
  /// bottom padding, when flipped below), so the pointer crosses straight
  /// from the bubble onto it. Must stay below the bubble's padding (12) so
  /// the toolbar never covers text (#478).
  static const _toolbarOverlap = 4.0;

  /// The toolbar floats above the bubble's top edge in the overlay (below its
  /// bottom edge when there is no room above): drawn inside the bubble it hid
  /// the first line of the text / caption (#478).
  final _toolbarController = OverlayPortalController();

  bool _hovering = false;

  /// The pointer is on the toolbar itself (it sits outside the bubble).
  bool _hoveringToolbar = false;

  /// The picker popover lives in an overlay outside the [MouseRegion], so the
  /// toolbar must stay mounted while it is open even after the pointer leaves.
  bool _pickerOpen = false;
  bool _reduceMotion = false;

  /// Keyboard focus for the bubble itself, so Tab reaches the message and
  /// Enter / Menu / Shift+F10 open its actions (#456).
  final _focusNode = FocusNode(debugLabel: 'RoomMessageBubble');

  /// The secondary-button pointer currently pressed on the bubble.
  int? _secondaryPointer;

  @override
  void initState() {
    super.initState();
    _focusNode.addListener(_onFocusChanged);
  }

  @override
  void dispose() {
    _focusNode
      ..removeListener(_onFocusChanged)
      ..dispose();
    _pressController.dispose();
    super.dispose();
  }

  void _onFocusChanged() {
    if (mounted) setState(() {});
  }

  /// A raw listener rather than a secondary-tap recognizer: the selectable
  /// text's own recognizers win the gesture arena on right-click, so the
  /// menu never opened over the text (#456). Fires once, on release.
  void _onPointerDown(PointerDownEvent event) {
    _secondaryPointer = event.buttons & kSecondaryMouseButton != 0
        ? event.pointer
        : null;
  }

  void _onPointerUp(PointerUpEvent event) {
    if (_secondaryPointer != event.pointer) return;
    _secondaryPointer = null;
    widget.onActions?.call();
  }

  void _onPointerCancel(PointerCancelEvent event) {
    if (_secondaryPointer == event.pointer) _secondaryPointer = null;
  }

  KeyEventResult _onKeyEvent(FocusNode node, KeyEvent event) {
    final onActions = widget.onActions;
    if (onActions == null || event is! KeyDownEvent) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    final opens =
        key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter ||
        key == LogicalKeyboardKey.contextMenu ||
        (key == LogicalKeyboardKey.f10 &&
            HardwareKeyboard.instance.isShiftPressed);
    if (!opens) return KeyEventResult.ignored;
    onActions();
    return KeyEventResult.handled;
  }

  /// Leaving the bubble for the toolbar delivers the bubble's exit and the
  /// toolbar's hover in the same pointer event, so the toolbar stays up.
  void _syncToolbar() {
    if (!mounted) return;
    final show = _hovering || _hoveringToolbar || _pickerOpen;
    if (show == _toolbarController.isShowing) return;
    final binding = SchedulerBinding.instance;
    if (binding.schedulerPhase == SchedulerPhase.persistentCallbacks) {
      binding.addPostFrameCallback((_) => _syncToolbar());
      return;
    }
    if (show) {
      _toolbarController.show();
    } else {
      _toolbarController.hide();
    }
  }

  void _handlePressDown(LongPressDownDetails details) {
    if (_reduceMotion) return;
    _pressController.forward();
  }

  void _settlePress() {
    if (_pressController.value != 0) _pressController.reverse();
  }

  /// Recognition point: confirm with haptic and let the bubble settle while the
  /// sheet animates in. Actions stay on `onLongPress` so they fire exactly once.
  void _handlePressStart(LongPressStartDetails details) {
    unawaited(HapticFeedback.selectionClick());
    _settlePress();
  }

  /// The part of the overlay the hover toolbar may occupy: the enclosing
  /// scroll view (so it never lands on the app bar above the chat) within the
  /// overlay's safe area (so it never goes off-screen) (#478).
  Rect _toolbarBounds(
    BuildContext overlayContext,
    OverlayChildLayoutInfo info,
    ScrollableState? scrollable,
  ) {
    var bounds = MediaQuery.paddingOf(
      overlayContext,
    ).deflateRect(Offset.zero & info.overlaySize);
    final viewport = scrollable?.context.findRenderObject();
    final self = mounted ? context.findRenderObject() : null;
    if (viewport is RenderBox &&
        viewport.hasSize &&
        self is RenderBox &&
        viewport.attached &&
        self.attached) {
      final toOverlay = info.childPaintTransform.clone()
        ..multiply(viewport.getTransformTo(self));
      final visible = MatrixUtils.transformRect(
        toOverlay,
        Offset.zero & viewport.size,
      );
      if (visible.overlaps(bounds)) bounds = bounds.intersect(visible);
    }
    return bounds;
  }

  @override
  Widget build(BuildContext context) {
    final onActions = widget.onActions;
    final onReply = widget.onReply;
    final onOpenItem = widget.onOpenItem;
    final onQuickReact = widget.onQuickReact;
    final onPickReaction = widget.onPickReaction;
    final onTap = onOpenItem ?? onActions;

    _reduceMotion = MediaQuery.disableAnimationsOf(context);

    Widget content = RawGestureDetector(
      behavior: HitTestBehavior.opaque,
      gestures: <Type, GestureRecognizerFactory>{
        if (onActions != null)
          LongPressGestureRecognizer:
              GestureRecognizerFactoryWithHandlers<LongPressGestureRecognizer>(
                () => LongPressGestureRecognizer(
                  supportedDevices: _touchOrStylus,
                ),
                (r) => r
                  ..onLongPressDown = _handlePressDown
                  ..onLongPressCancel = _settlePress
                  ..onLongPressStart = _handlePressStart
                  ..onLongPress = onActions
                  ..onLongPressEnd = ((_) => _settlePress()),
              ),
        if (onTap != null)
          TapGestureRecognizer:
              GestureRecognizerFactoryWithHandlers<TapGestureRecognizer>(
                () => TapGestureRecognizer(supportedDevices: _touchOnly),
                (r) => r.onTap = onTap,
              ),
        if (onQuickReact != null)
          DoubleTapGestureRecognizer:
              GestureRecognizerFactoryWithHandlers<DoubleTapGestureRecognizer>(
                () => DoubleTapGestureRecognizer(supportedDevices: _touchOnly),
                (r) => r.onDoubleTap = onQuickReact,
              ),
      },
      child: AnimatedBuilder(
        animation: _pressScale,
        builder: (context, child) => Transform.scale(
          key: TestIds.key(TestIds.roomMessageBubblePressScale),
          scale: _pressScale.value,
          alignment: widget.isMine
              ? Alignment.centerRight
              : Alignment.centerLeft,
          child: child,
        ),
        child: widget.child,
      ),
    );

    if (onActions != null) {
      final ring = _focusNode.hasPrimaryFocus
          ? BoxDecoration(
              borderRadius: BorderRadius.circular(context.tt.bubbleRadiusLarge),
              border: Border.all(
                color: Theme.of(context).colorScheme.primary,
                width: TenturaSpacing.focusRing,
                strokeAlign: BorderSide.strokeAlignOutside,
              ),
            )
          : const BoxDecoration();
      // The bubble draws its own keyboard ring (#456); skip the app-level one.
      content = TenturaFocusRing.exclude(
        child: Focus(
          focusNode: _focusNode,
          includeSemantics: false,
          onKeyEvent: _onKeyEvent,
          // #415: the bubble is its own semantics node and says when it has
          // keyboard focus. Without it a Tab onto the bubble focused no
          // node, so on the web the browser's focus stayed on the control
          // before it, and that control seemed to take two presses.
          child: Semantics(
            container: true,
            focused: _focusNode.hasPrimaryFocus,
            onFocus: _focusNode.requestFocus,
            child: Listener(
              onPointerDown: _onPointerDown,
              onPointerUp: _onPointerUp,
              onPointerCancel: _onPointerCancel,
              child: DecoratedBox(
                position: DecorationPosition.foreground,
                decoration: ring,
                child: content,
              ),
            ),
          ),
        ),
      );
    }

    if (onActions == null && onPickReaction == null && onReply == null) {
      return content;
    }

    // Read in build (not in the overlay's layout callback) to keep the
    // dependency on the enclosing scroll view a normal one.
    final scrollable = Scrollable.maybeOf(context);

    // MouseRegion hover fires only for pointer devices, so the toolbar never
    // appears on touch (where tap / long-press / double-tap already cover it).
    // The portal's child is an empty box laid exactly over the bubble (so
    // childPaintTransform/childSize still describe the bubble rect) rather
    // than the bubble itself: wrapping the bubble would add a semantics node
    // and change how its labels merge. The toolbar is laid out and hit-tested
    // by the Overlay, so the IgnorePointer only affects the placeholder.
    return MouseRegion(
      onEnter: (_) {
        _hovering = true;
        _syncToolbar();
      },
      onExit: (_) {
        _hovering = false;
        _syncToolbar();
      },
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          content,
          Positioned.fill(
            child: IgnorePointer(
              child: OverlayPortal.overlayChildLayoutBuilder(
                controller: _toolbarController,
                overlayChildBuilder: (context, info) {
                  final bubble = MatrixUtils.transformRect(
                    info.childPaintTransform,
                    Offset.zero & info.childSize,
                  );
                  return Positioned.fill(
                    child: CustomSingleChildLayout(
                      delegate: HoverToolbarLayout(
                        bubble: bubble,
                        bounds: _toolbarBounds(context, info, scrollable),
                        alignLeft: widget.isMine,
                        overlap: _toolbarOverlap,
                        clearanceBelowBubble: widget.toolbarClearanceBelow,
                      ),
                      // Its own region keeps the toolbar up while the pointer
                      // is on it; onHover (not onEnter) so the bubble's region
                      // stays the only enter/exit one.
                      child: MouseRegion(
                        onHover: (_) {
                          if (_hoveringToolbar) return;
                          _hoveringToolbar = true;
                          _syncToolbar();
                        },
                        onExit: (_) {
                          _hoveringToolbar = false;
                          _syncToolbar();
                        },
                        child: _HoverActionToolbar(
                          onReply: onReply,
                          onPickReaction: onPickReaction,
                          selectedReactions: widget.selectedReactions,
                          onPickerOpenChanged: (open) {
                            _pickerOpen = open;
                            _syncToolbar();
                          },
                          onMore: onActions,
                        ),
                      ),
                    ),
                  );
                },
                child: const SizedBox.expand(),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Places the hover toolbar over the bubble's top edge, pinned to its near
/// side, or flips it under the bubble when there is no room above inside
/// [bounds] (the bubble is at the top of the chat) (#478). It never leaves
/// [bounds] sideways either: on a narrow window a short bubble would
/// otherwise push the strip past the edge.
@visibleForTesting
class HoverToolbarLayout extends SingleChildLayoutDelegate {
  const HoverToolbarLayout({
    required this.bubble,
    required this.bounds,
    required this.alignLeft,
    required this.overlap,
    this.clearanceBelowBubble = 0,
  });

  /// The bubble, in overlay coordinates.
  final Rect bubble;

  /// Where the toolbar may go, in overlay coordinates.
  final Rect bounds;

  /// Pinned to the bubble's left edge (own messages) or its right edge.
  final bool alignLeft;

  /// How far the toolbar dips into the bubble's padding.
  final double overlap;

  /// When a child-request footer sits under the bubble, keep the toolbar
  /// below that strip instead of overlapping it (#809).
  final double clearanceBelowBubble;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      constraints.loosen();

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    final pinned = alignLeft
        ? bubble.left + 4
        : bubble.right - 4 - childSize.width;
    // Clamped to [bounds]; a strip wider than them starts at their left edge.
    final x = pinned
        .clamp(
          bounds.left,
          math.max(bounds.left, bounds.right - childSize.width),
        )
        .toDouble();
    final above = bubble.top + overlap - childSize.height;
    final belowStart = clearanceBelowBubble > 0
        ? bubble.bottom + clearanceBelowBubble
        : bubble.bottom - overlap;
    final double y;
    if (above >= bounds.top) {
      y = above;
    } else if (belowStart + childSize.height <= bounds.bottom) {
      y = belowStart;
    } else {
      // Neither side fits (a bubble taller than the view): keep it in view.
      y = bounds.top;
    }
    return Offset(x, y);
  }

  @override
  bool shouldRelayout(HoverToolbarLayout oldDelegate) =>
      bubble != oldDelegate.bubble ||
      bounds != oldDelegate.bounds ||
      alignLeft != oldDelegate.alignLeft ||
      overlap != oldDelegate.overlap ||
      clearanceBelowBubble != oldDelegate.clearanceBelowBubble;
}

/// Desktop hover toolbar: reply + reaction picker + more, mirroring
/// Slack/Discord chat rows.
class _HoverActionToolbar extends StatelessWidget {
  const _HoverActionToolbar({
    required this.onPickReaction,
    required this.selectedReactions,
    required this.onPickerOpenChanged,
    required this.onMore,
    this.onReply,
  });

  /// Wide enough for two rows of the 16-emoji grid.
  static const _pickerWidth = 320.0;

  /// Pointer target of each strip button: 40 px on every platform. The
  /// compact desktop density would shrink them to 32 (#456); the padded tap
  /// target would grow them to 48 and widen the strip into the picker's way.
  static final _targetStyle = IconButton.styleFrom(
    visualDensity: VisualDensity.standard,
    minimumSize: const Size.square(TenturaSpacing.hoverActionTarget),
    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
  );

  final VoidCallback? onReply;
  final ValueChanged<String>? onPickReaction;
  final Set<String> selectedReactions;
  final ValueChanged<bool> onPickerOpenChanged;
  final VoidCallback? onMore;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final tt = context.tt;
    final l10n = L10n.of(context)!;
    final onPickReaction = this.onPickReaction;
    return Material(
      elevation: 2,
      color: scheme.surfaceContainerHigh,
      shape: const StadiumBorder(),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (onReply != null)
            IconButton(
              style: _targetStyle,
              iconSize: 18,
              tooltip: l10n.beaconRoomActionReply,
              icon: const Icon(Icons.reply_outlined),
              onPressed: onReply,
            ),
          if (onPickReaction != null)
            MenuAnchor(
              onOpen: () => onPickerOpenChanged(true),
              onClose: () => onPickerOpenChanged(false),
              menuChildren: [
                SizedBox(
                  width: _pickerWidth,
                  child: Padding(
                    padding: EdgeInsets.all(tt.rowGap),
                    child: Builder(
                      builder: (menuContext) => ReactionQuickPicker(
                        selected: selectedReactions,
                        onPick: (emoji) {
                          MenuController.maybeOf(menuContext)?.close();
                          onPickReaction(emoji);
                        },
                      ),
                    ),
                  ),
                ),
              ],
              builder: (context, controller, _) => IconButton(
                key: TestIds.key(TestIds.roomMessageReactionPickerButton),
                style: _targetStyle,
                iconSize: 18,
                tooltip: l10n.beaconRoomReactionAddTooltip,
                icon: const Icon(Icons.favorite_border),
                onPressed: () =>
                    controller.isOpen ? controller.close() : controller.open(),
              ),
            ),
          if (onMore != null)
            IconButton(
              style: _targetStyle,
              iconSize: 18,
              tooltip: l10n.beaconRoomMessageActionsTitle,
              icon: const Icon(Icons.more_horiz),
              onPressed: onMore,
            ),
        ],
      ),
    );
  }
}

/// Short role label under a chat avatar; opens commitment sheet.
class _AuthorRoleLabel extends StatelessWidget {
  const _AuthorRoleLabel({
    required this.roleLabel,
    required this.author,
    required this.participant,
    required this.avatarGutter,
    required this.screenHPadding,
  });

  final String roleLabel;
  final Profile author;
  final BeaconParticipant participant;
  final double avatarGutter;
  final double screenHPadding;

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final scheme = Theme.of(context).colorScheme;
    final display = roleLabel.trim().isEmpty
        ? l10n.helpOfferRoleLabelPlaceholder
        : roleLabel.trim();
    final name = author.shownName.trim().isEmpty
        ? participant.displayLabel(l10n.unknownPerson)
        : author.shownName;
    final semanticLabel = l10n.roomAuthorRoleLabelSemantic(name, display);

    return Tooltip(
      message: semanticLabel,
      child: Semantics(
        button: true,
        label: semanticLabel,
        identifier: TestIds.roomAuthorCommitmentGlyphs,
        child: KeyedSubtree(
          key: TestIds.key(TestIds.roomAuthorCommitmentGlyphs),
          child: SizedBox(
            width: avatarGutter,
            height: kMinInteractiveDimension,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Positioned(
                  left: -screenHPadding,
                  right: 0,
                  top: 0,
                  bottom: 0,
                  child: GestureDetector(
                    behavior: HitTestBehavior.translucent,
                    onTap: () => unawaited(
                      showAuthorCommitmentSheet(
                        context,
                        author: author,
                        participant: participant,
                      ),
                    ),
                    child: Align(
                      alignment: Alignment.topCenter,
                      child: Text(
                        display,
                        textAlign: TextAlign.center,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TenturaText.status(scheme.onSurfaceVariant),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// One-line centered system notice (Post turned into a Request, a status
/// change, …).
class _CenteredSystemNotice extends StatelessWidget {
  const _CenteredSystemNotice({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final tt = context.tt;
    return Padding(
      padding: EdgeInsets.symmetric(
        horizontal: tt.screenHPadding,
        vertical: tt.tightGap,
      ),
      // excludeSemantics: the Text would add its own copy of the line, and a
      // screen reader announced it twice (#702).
      child: Semantics(
        label: text,
        excludeSemantics: true,
        child: Text(
          text,
          textAlign: TextAlign.center,
          maxLines: 3,
          overflow: TextOverflow.ellipsis,
          style: TenturaText.bodySmall(tt.textMuted),
        ),
      ),
    );
  }
}
