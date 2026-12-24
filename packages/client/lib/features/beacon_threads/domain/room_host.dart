import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import 'package:tentura/domain/entity/profile.dart';

/// Which strip is pinned above the room messages.
enum RoomPinnedStrip {
  /// Request rooms: only an open blocker. The next step lives on the Now
  /// tab, where it is edited; pinned over the chat it took too much room.
  requestBlocker,

  /// Post rooms: the root message.
  postRoot,
}

/// Request-only room features a [RoomHost] turns on or off.
@immutable
class RoomCapabilities {
  const RoomCapabilities({
    required this.facts,
    required this.blocker,
    required this.plan,
    required this.coordinationItems,
    required this.childPromotion,
    required this.commitmentSheet,
    required this.closure,
    required this.pinnedStrip,
    this.childPromotionOwnOnly = false,
    this.composerTools = true,
    this.threadOwnMessageEdit = false,
    this.authorMark = false,
  });

  /// Every Request feature on.
  const RoomCapabilities.request()
    : facts = true,
      blocker = true,
      plan = true,
      coordinationItems = true,
      childPromotion = true,
      commitmentSheet = true,
      closure = true,
      pinnedStrip = RoomPinnedStrip.requestBlocker,
      childPromotionOwnOnly = false,
      composerTools = true,
      threadOwnMessageEdit = false,
      authorMark = false;

  /// Every Request-only feature off, except facts (plan D17).
  const RoomCapabilities.post()
    : facts = true,
      blocker = false,
      plan = false,
      coordinationItems = false,
      childPromotion = false,
      commitmentSheet = false,
      closure = false,
      pinnedStrip = RoomPinnedStrip.postRoot,
      childPromotionOwnOnly = true,
      composerTools = true,
      threadOwnMessageEdit = false,
      authorMark = false;

  /// A Questions thread: a plain reply thread. Everything limited to
  /// admitted people is off, and so are the composer's attach, fact, poll and
  /// baton tools and the mention suggestions; own messages stay editable.
  const RoomCapabilities.questions()
    : facts = false,
      blocker = false,
      plan = false,
      coordinationItems = false,
      childPromotion = false,
      commitmentSheet = false,
      closure = false,
      pinnedStrip = RoomPinnedStrip.requestBlocker,
      childPromotionOwnOnly = false,
      composerTools = false,
      threadOwnMessageEdit = true,
      authorMark = true;

  /// The Questions preset allows editing one’s own messages in the thread.
  bool get isQuestions => this == const RoomCapabilities.questions();

  final bool facts;
  final bool blocker;
  final bool plan;
  final bool coordinationItems;
  final bool childPromotion;
  final bool commitmentSheet;
  final bool closure;
  final RoomPinnedStrip pinnedStrip;

  /// A Post room: its strip pins the root message.
  bool get isPost => pinnedStrip == RoomPinnedStrip.postRoot;

  /// A Request may be budded from the viewer's own messages only (Post rooms,
  /// «Оформить запрос»). The message actions evaluate ownership; the client
  /// gate `kPostBuddingEnabled` still decides whether the action shows.
  final bool childPromotionOwnOnly;

  /// The composer offers attach, fact, poll and baton, and mention suggestions.
  final bool composerTools;

  /// Own messages can be edited and deleted inside a thread (Questions).
  final bool threadOwnMessageEdit;

  /// The Request author's messages carry an "Author" mark by their name
  /// (Questions, where readers tell answers from questions without the
  /// participant list's role labels).
  final bool authorMark;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is RoomCapabilities &&
          facts == other.facts &&
          blocker == other.blocker &&
          plan == other.plan &&
          coordinationItems == other.coordinationItems &&
          childPromotion == other.childPromotion &&
          commitmentSheet == other.commitmentSheet &&
          closure == other.closure &&
          pinnedStrip == other.pinnedStrip &&
          childPromotionOwnOnly == other.childPromotionOwnOnly &&
          composerTools == other.composerTools &&
          threadOwnMessageEdit == other.threadOwnMessageEdit &&
          authorMark == other.authorMark;

  @override
  int get hashCode => Object.hash(
    facts,
    blocker,
    plan,
    coordinationItems,
    childPromotion,
    commitmentSheet,
    closure,
    pinnedStrip,
    childPromotionOwnOnly,
    composerTools,
    threadOwnMessageEdit,
    authorMark,
  );
}

/// What the pinned strip of a Post room shows: the root message and, for a
/// recipient the Post was forwarded to, who forwarded it and their note. When
/// the author sent the Post to the viewer themself, [startedBy] names them
/// instead (#667): that is starting a chat, not a forward. [forwardNote] is
/// then the author's own note on that send.
@immutable
class RoomPostRootPin {
  const RoomPostRootPin({
    required this.messageId,
    required this.excerpt,
    this.replyCount,
    this.forwardedBy = '',
    this.forwardNote = '',
    this.startedBy = '',
  });

  final String messageId;
  final String excerpt;

  /// The server total used by the Posts list, when the summary is loaded.
  final int? replyCount;
  final String forwardedBy;
  final String forwardNote;
  final String startedBy;

  /// #248: the root card is shown for every Post with a root message id; excerpt
  /// and forward lines are optional (inbox summary may not be loaded yet).
  bool get hasStrip =>
      messageId.isNotEmpty ||
      excerpt.isNotEmpty ||
      forwardedBy.isNotEmpty ||
      startedBy.isNotEmpty;
}

/// What the room surface reads from the screen that hosts it.
abstract interface class RoomHost {
  String get beaconId;

  Profile get author;

  BeaconStatus get status;

  bool get isAdmissionBlocked;

  bool get coordinationDeniesAdmission;

  RoomCapabilities get capabilities;

  Stream<void> get changes;
}
