import 'dart:async';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon_fact_card.dart';
import 'package:tentura/domain/entity/beacon_kind.dart';
import 'package:tentura/domain/entity/beacon_participant.dart';
import 'package:tentura/domain/entity/beacon_room_consts.dart';
import 'package:tentura/domain/entity/post_people.dart';
import 'package:tentura/features/beacon_threads/ui/bloc/room_cubit.dart';
import 'package:tentura/features/beacon_threads/ui/bloc/thread_host_cubit.dart';
import 'package:tentura/features/beacon_threads/ui/widget/fact_actions_sheet.dart';
import 'package:tentura/features/beacon_threads/ui/widget/fact_add_menu_button.dart';
import 'package:tentura/features/beacon_threads/ui/widget/fact_picker_sheet.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_fact_composer_sheet.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_pinned_fact_card.dart';
import 'package:tentura/features/beacon_threads/ui/bloc/thread_host_state.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/util/ui_utils.dart';

import '../bloc/post_view_cubit.dart';
import '../post_remaining_label.dart';
import 'post_action.dart';
import 'post_participants_list.dart';

/// «О посте»: everything about the Post and everything the viewer can do with
/// it, in one place (the ⋮ menu keeps only the shortcuts). Resolves to the
/// [PostAction] picked, which the Post screen runs; null when dismissed.
Future<PostAction?> showPostInfoSheet(
  BuildContext context, {
  required PostViewCubit cubit,
  required ThreadHostCubit host,
  bool scrollToParticipants = false,
}) => showTenturaAdaptiveSheet<PostAction>(
  context: context,
  showSnackBars: true,
  builder: (_) => PostInfoSheet(
    cubit: cubit,
    host: host,
    scrollToParticipants: scrollToParticipants,
  ),
);

class PostInfoSheet extends StatelessWidget {
  const PostInfoSheet({
    required this.cubit,
    required this.host,
    this.scrollToParticipants = false,
    super.key,
  });

  /// Opened from ⋮ «Участники»: the participants are scrolled into view
  /// (#715).
  final bool scrollToParticipants;

  /// The participants block, for tests and for [scrollToParticipants].
  static const participantsKey = Key('PostInfoSheet.participants');

  static const quickActionsKey = Key('PostInfoSheet.quickActions');

  final PostViewCubit cubit;

  /// Watched, not snapshotted: the room may still be opening when the sheet
  /// is, and its participants and the Leave action appear once it has.
  final ThreadHostCubit host;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsetsDirectional.only(
      top: context.windowClass == WindowClass.compact
          ? 0
          : TenturaSpacing.sectionGap,
    ),
    child: TenturaSheetBody(
      padding: EdgeInsetsDirectional.only(bottom: context.tt.sectionGap),
      header: TenturaSheetHeader(title: L10n.of(context)!.postMenuDetails),
      child: PostDetailsContent(
        cubit: cubit,
        host: host,
        participantsRequest: scrollToParticipants ? 1 : null,
        onAction: (action) => Navigator.of(context).pop(action),
      ),
    ),
  );
}

/// Shared by the modal and the persistent pane beside the Post.
class PostDetailsContent extends StatefulWidget {
  const PostDetailsContent({
    required this.cubit,
    required this.host,
    required this.onAction,
    this.showContext = true,
    this.participantsRequest,
    super.key,
  });

  final PostViewCubit cubit;
  final ThreadHostCubit host;
  final ValueChanged<PostAction> onAction;
  final bool showContext;

  /// A new request reveals People again, even if the pane is already open.
  final int? participantsRequest;

  @override
  State<PostDetailsContent> createState() => _PostDetailsContentState();
}

class _PostDetailsContentState extends State<PostDetailsContent> {
  RoomCubit? _refreshedRoom;

  void _refreshParticipants() {
    final room = widget.host.roomCubit;
    if (room != null && !identical(room, _refreshedRoom)) {
      _refreshedRoom = room;
      room.refreshParticipants();
    }
  }

  @override
  void initState() {
    super.initState();
    _refreshParticipants();
  }

  @override
  void didUpdateWidget(PostDetailsContent oldWidget) {
    super.didUpdateWidget(oldWidget);
    _refreshParticipants();
  }

  @override
  Widget build(BuildContext context) =>
      BlocConsumer<ThreadHostCubit, ThreadHostState>(
        bloc: widget.host,
        listener: (_, _) => _refreshParticipants(),
        builder: (context, _) => BlocBuilder<PostViewCubit, PostViewState>(
          bloc: widget.cubit,
          builder: (context, state) {
            final room = widget.host.roomCubit;
            if (room == null) return _body(context, state, const []);
            return BlocBuilder<RoomCubit, RoomState>(
              bloc: room,
              buildWhen: (p, c) => p.participants != c.participants,
              builder: (context, roomState) =>
                  _body(context, state, roomState.participants, room: room),
            );
          },
        ),
      );

  Widget _body(
    BuildContext context,
    PostViewState state,
    List<BeaconParticipant> participants, {
    RoomCubit? room,
  }) {
    final l10n = L10n.of(context)!;
    final tt = context.tt;
    final now = DateTime.now();
    final lifetimeNow = widget.cubit.now();
    final beacon = state.beacon;
    final summary = state.summary;
    final viewerId = widget.cubit.myProfile.id;
    final isAuthor = beacon.author.id == viewerId;
    final isAddressee = participants.any(
      (p) =>
          p.userId == viewerId &&
          p.role == BeaconParticipantRoleBits.addressee &&
          p.roomAccess == RoomAccessBits.admitted,
    );
    final muted = summary?.isMutedAt(now) ?? false;
    final pinned = summary?.isPinned ?? false;
    final canForward = beacon.viewerCanForwardAt(lifetimeNow);
    final pick = widget.onAction;

    final muteLine = summary == null
        ? null
        : postMuteLine(
            l10n,
            mutedForever: summary.mutedForever,
            mutedUntil: summary.mutedUntil,
            now: now,
          );
    final expiresAt = beacon.expiresAt;
    final archived = beacon.isPostArchivedAt(lifetimeNow);
    final remaining = expiresAt?.difference(lifetimeNow);
    final deadline = expiresAt == null
        ? null
        : DateFormat(
            'EEE d MMM, HH:mm',
            l10n.localeName,
          ).format(expiresAt.toLocal());
    final lifetime = archived
        ? deadline != null && remaining != null && remaining <= Duration.zero
              ? l10n.postInfoLifetimeExpired(deadline)
              : l10n.postArchivedMarker
        : deadline != null && remaining != null
        ? l10n.postInfoLifetimeExpires(
            postRemainingLabel(l10n, remaining, spoken: true),
            deadline,
          )
        : null;
    final forwardingOpen =
        beacon.forwardPolicy == BeaconForwardPolicyValue.open;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (widget.showContext) ...[
          Padding(
            padding: EdgeInsets.symmetric(horizontal: tt.screenHPadding),
            child: Row(
              children: [
                ExcludeSemantics(
                  child: TenturaAvatar.medium(profile: beacon.author),
                ),
                SizedBox(width: tt.avatarTextGap),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        beacon.author.shownName,
                        style: TenturaText.titleSmall(tt.text),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      Text(
                        '${dateFormatDay(beacon.createdAt, locale: l10n.localeName)} '
                        '${timeFormatHm(beacon.createdAt, locale: l10n.localeName)}',
                        style: TenturaText.bodySmall(tt.textMuted),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          SizedBox(height: tt.sectionGap),
        ],
        TenturaSectionHeader(
          label: l10n.postInfoAboutHeading,
          uppercase: false,
          inset: true,
        ),
        _Fact(
          icon: forwardingOpen ? Icons.north_east : Icons.lock_outline,
          text: forwardingOpen
              ? l10n.postInfoForwardingOpen
              : l10n.postInfoForwardingClosed,
          action: isAuthor && !forwardingOpen && !archived
              ? TextButton(
                  onPressed: () => pick(PostAction.allowForwarding),
                  child: Text(l10n.postMenuAllowForwarding),
                )
              : null,
        ),
        if (lifetime != null)
          _Fact(
            icon: TenturaLifetimePill.glyph,
            text: lifetime,
            textTone:
                !archived &&
                    remaining != null &&
                    postLifetimeShowsWarn(remaining)
                ? TenturaTone.warn
                : TenturaTone.neutral,
          ),
        if (muteLine != null)
          _Fact(icon: Icons.notifications_off_outlined, text: muteLine),
        SizedBox(height: tt.rowGap),
        Padding(
          key: PostInfoSheet.quickActionsKey,
          padding: EdgeInsets.symmetric(horizontal: tt.screenHPadding),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final largeText =
                  MediaQuery.textScalerOf(context).scale(16) >= 24;
              final tiles = <_QuickAction>[
                if (canForward)
                  _QuickAction(
                    icon: Icons.north_east,
                    label: l10n.postInfoActionForward,
                    onTap: () => pick(PostAction.forward),
                  ),
                _QuickAction(
                  icon: muted
                      ? Icons.notifications_active_outlined
                      : Icons.notifications_off_outlined,
                  label: muted
                      ? l10n.postInfoActionUnmute
                      : l10n.postInfoActionMute,
                  onTap: () =>
                      pick(muted ? PostAction.unmute : PostAction.mute),
                ),
                _QuickAction(
                  icon: pinned ? Icons.push_pin : Icons.push_pin_outlined,
                  label: pinned
                      ? l10n.postInfoActionUnpin
                      : l10n.postInfoActionPin,
                  onTap: () => pick(pinned ? PostAction.unpin : PostAction.pin),
                ),
                _QuickAction(
                  icon: Icons.bubble_chart_outlined,
                  label: l10n.postInfoActionField,
                  hint: l10n.postInfoActionFieldHint,
                  onTap: () => pick(PostAction.showOnField),
                ),
              ];
              if (largeText) {
                const columns = 2;
                final gap = tt.rowGap;
                final width =
                    (constraints.maxWidth - gap * (columns - 1)) / columns;
                return Wrap(
                  spacing: gap,
                  runSpacing: tt.rowGap,
                  children: [
                    for (final tile in tiles)
                      SizedBox(width: width, child: tile),
                  ],
                );
              }
              return Row(
                children: [
                  for (final tile in tiles) Expanded(child: tile),
                ],
              );
            },
          ),
        ),
        SizedBox(height: tt.sectionGap),
        if (room != null)
          BlocBuilder<RoomCubit, RoomState>(
            bloc: room,
            buildWhen: (p, c) =>
                p.factCards != c.factCards ||
                p.canWriteDiscussion != c.canWriteDiscussion,
            builder: (context, roomState) => _Facts(
              facts: roomState.factCards,
              room: room,
              canAdd: roomState.canWriteDiscussion,
            ),
          ),
        SizedBox(height: tt.sectionGap),
        _RevealOnOpen(
          key: PostInfoSheet.participantsKey,
          request: room == null ? null : widget.participantsRequest,
          child: PostParticipantsList(
            viewerId: viewerId,
            participants: withPostAuthor(participants, beacon),
            forwardEdges: state.forwardEdges,
            // «Позвать» opens the invite dialog itself (#715).
            onInvite: canForward ? () => pick(PostAction.invite) : null,
            onForwardsGraph: () => pick(PostAction.forwardsGraph),
          ),
        ),
        const Divider(height: 1),
        SizedBox(height: tt.sectionGap),
        if (!isAuthor)
          _ActionTile(
            icon: Icons.flag_outlined,
            label: l10n.sharedPlaceholderReport,
            color: tt.text,
            onTap: () => pick(PostAction.complain),
          ),
        // Leaving is personal state, so it stays on an archived Post.
        if (isAddressee)
          _ActionTile(
            icon: Icons.logout,
            label: l10n.postMenuLeave,
            color: tt.danger,
            onTap: () => pick(PostAction.leave),
          ),
        if (isAuthor)
          _ActionTile(
            icon: Icons.delete_outline,
            label: l10n.postMenuDelete,
            color: tt.danger,
            onTap: () => pick(PostAction.delete),
          ),
      ],
    );
  }
}

/// The Post’s only fact list, with the shared Add fact menu when writable.
class _Facts extends StatelessWidget {
  const _Facts({
    required this.facts,
    required this.room,
    required this.canAdd,
  });

  final List<BeaconFactCard> facts;
  final RoomCubit room;
  final bool canAdd;

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final tt = context.tt;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TenturaSectionHeader(
          label: l10n.postInfoFactsHeading,
          uppercase: false,
          count: facts.isEmpty ? null : facts.length,
          inset: true,
          trailing: canAdd
              ? BlocProvider<RoomCubit>.value(
                  value: room,
                  child: Builder(
                    builder: (context) => FactAddMenuButton(
                      compact: true,
                      onNewFact: () => unawaited(
                        const PostRoomFactAuthoring()
                            .openAddFact(context)
                            .then((_) => room.refreshFactCards()),
                      ),
                      onPickFromAvailable: () => unawaited(
                        showFactPickFromAvailableSheet(
                          context,
                          beaconId: room.state.beaconId,
                          isPost: true,
                          onBrought: room.refreshFactCards,
                        ),
                      ),
                    ),
                  ),
                )
              : null,
        ),
        if (facts.isEmpty)
          Padding(
            padding: EdgeInsetsDirectional.symmetric(
              horizontal: tt.screenHPadding,
              vertical: tt.tightGap,
            ),
            child: Text(
              l10n.postInfoNoFacts,
              style: TenturaText.bodySmall(tt.textMuted),
            ),
          ),
        for (final fact in facts)
          Padding(
            padding: EdgeInsets.symmetric(
              horizontal: tt.screenHPadding,
              vertical: tt.tightGap,
            ),
            child: BeaconPinnedFactCard(
              fact: fact,
              l10n: l10n,
              onManage: () => unawaited(
                showFactActionsSheet(
                  context,
                  cubit: room,
                  fact: fact,
                  isPost: true,
                ),
              ),
            ),
          ),
        SizedBox(height: tt.rowGap),
      ],
    );
  }
}

/// Reveals [child] once per request, after the room has loaded.
class _RevealOnOpen extends StatefulWidget {
  const _RevealOnOpen({
    required this.request,
    required this.child,
    super.key,
  });

  final int? request;
  final Widget child;

  @override
  State<_RevealOnOpen> createState() => _RevealOnOpenState();
}

class _RevealOnOpenState extends State<_RevealOnOpen> {
  @override
  void initState() {
    super.initState();
    if (widget.request != null) _reveal();
  }

  @override
  void didUpdateWidget(_RevealOnOpen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.request != null && widget.request != oldWidget.request) {
      _reveal();
    }
  }

  void _reveal() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      Scrollable.ensureVisible(context);
    });
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

class _Fact extends StatelessWidget {
  const _Fact({
    required this.icon,
    required this.text,
    this.action,
    this.textTone = TenturaTone.neutral,
  });

  final IconData icon;
  final String text;
  final Widget? action;
  final TenturaTone textTone;

  @override
  Widget build(BuildContext context) {
    final tt = context.tt;
    final action = this.action;
    return Padding(
      padding: EdgeInsets.symmetric(
        horizontal: tt.screenHPadding,
        vertical: tt.tightGap,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Row(
            children: [
              Icon(icon, size: tt.iconSize, color: tt.icon),
              SizedBox(width: tt.iconTextGap),
              Expanded(
                child: TenturaStatusText(text, tone: textTone, maxLines: null),
              ),
            ],
          ),
          ?action,
        ],
      ),
    );
  }
}

/// A Post Details shortcut with an inset glyph and a wrapping label.
class _QuickAction extends StatelessWidget {
  const _QuickAction({
    required this.icon,
    required this.label,
    required this.onTap,
    this.hint,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final String? hint;

  @override
  Widget build(BuildContext context) {
    final tt = context.tt;
    final action = InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(TenturaRadii.inset),
      child: Padding(
        padding: EdgeInsetsDirectional.symmetric(horizontal: tt.tightGap),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox.square(
              dimension: TenturaSpacing.quickActionTile,
              child: TenturaInsetBox(
                padding: EdgeInsets.zero,
                child: Icon(icon, color: tt.icon),
              ),
            ),
            SizedBox(height: tt.tightGap),
            Text(
              label,
              style: TenturaText.labelMedium(tt.text),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
    final help = hint;
    return Semantics(
      button: true,
      child: help == null ? action : Tooltip(message: help, child: action),
    );
  }
}

class _ActionTile extends StatelessWidget {
  const _ActionTile({
    required this.icon,
    required this.label,
    required this.color,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => ListTile(
    leading: Icon(icon, color: color),
    title: Text(label, style: TenturaText.bodyMedium(color)),
    onTap: onTap,
  );
}
