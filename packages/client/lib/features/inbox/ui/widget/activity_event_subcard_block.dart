import 'dart:async';

import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/attention/attention_actor_ids.dart';
import 'package:tentura/domain/attention/attention_actor_profiles_case.dart';
import 'package:tentura/domain/attention/attention_case.dart';
import 'package:tentura/domain/attention/entity/attention_receipt.dart';
import 'package:tentura/domain/contacts/contact_name_overlay.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/inbox/ui/widget/attention_mini_card.dart';
import 'package:tentura/ui/l10n/l10n.dart';

/// What the overflow control does when more events exist than the preview
/// shows.
enum AttentionBlockOverflowPolicy {
  /// «ещё N» opens the Request's Timeline and the block never grows
  /// (D-171-5b) — this is what gives a card a hard maximum height.
  timeline,

  /// The block expands in place and pages through children with a cursor
  /// (D10) — for surfaces that are not height-bound.
  paginate,
}

/// The default: whatever the owner passes `onClearEvent` for gets a ×. This is
/// what the Activity consumers have always done; changing it here would change
/// For You (U16), not this unit.
bool attentionRowAlwaysDismissible(AttentionReceipt receipt) => true;

/// §5 forbids dismissing an obligation privately — it would lie to whoever is
/// waiting. Surfaces that render obligations beside optional events pass this.
bool attentionRowIsDismissible(AttentionReceipt receipt) =>
    !receipt.isLiveObligation;

/// Compact activity-event previews nested under an offer or stream row.
class ActivityEventSubcardBlock extends StatefulWidget {
  const ActivityEventSubcardBlock({
    required this.eventTotal,
    required this.eventsPreview,
    this.onClearEvent,
    this.onEventTap,
    this.canTapEvent,
    this.onOpenTimeline,
    this.actors = const {},
    this.beaconId,
    this.overflowPolicy = AttentionBlockOverflowPolicy.timeline,
    this.pageSize = 20,
    this.ctaBuilder,
    this.trailingBuilder,
    this.requestTitle,
    this.nameOnlyOf,
    this.glyphStartInsetOf,
    this.quotedBodyOf,
    this.canDismiss = attentionRowAlwaysDismissible,
    this.visibleCap,
    super.key,
  });

  /// Expands / loads the next page. Only present under
  /// [AttentionBlockOverflowPolicy.paginate].
  static const loadMoreKey = Key('attention-block-load-more');

  static const collapseKey = Key('attention-block-collapse');

  /// «ещё N» under [AttentionBlockOverflowPolicy.timeline] — opens the
  /// Timeline, never expands.
  static const moreKey = Key('attention-block-more');

  final int eventTotal;
  final List<AttentionReceipt> eventsPreview;

  /// Clears one event (the clear axis, D02/U10b) — never `markSeen`.
  final ValueChanged<String>? onClearEvent;

  final ValueChanged<AttentionReceipt>? onEventTap;

  /// Which rows [onEventTap] applies to; all of them when null. A row it
  /// does not apply to is not tappable at all (no ripple that leads
  /// nowhere).
  final bool Function(AttentionReceipt receipt)? canTapEvent;

  /// Opens the Request's Timeline. Under the `timeline` policy this is what
  /// «ещё N» does (D-171-5b).
  final VoidCallback? onOpenTimeline;

  /// Actor profiles keyed by user id (from owning cubit).
  final Map<String, Profile> actors;

  /// When set, older children load via [AttentionCase.activityAttention].
  final String? beaconId;

  final AttentionBlockOverflowPolicy overflowPolicy;

  /// Rows per cursor page. The old block asked for `min(eventTotal, 100)` in
  /// one request and could never reach the 101st child.
  final int pageSize;

  /// The excerpt shown behind the mini-card's quote rule (§7). Without it a
  /// receipt whose server title is just the actor's name renders as that name
  /// and nothing else, because the mini-card only prefers the body when an
  /// actor **profile** resolved.
  final String? Function(AttentionReceipt receipt)? quotedBodyOf;

  /// Per-kind decision-capturing CTA rendered under a row (D04). Obligation
  /// rows carry one; optional rows do not.
  final Widget? Function(AttentionReceipt receipt)? ctaBuilder;

  /// A compact CTA placed at the end of the row's event line instead of
  /// under it — for CTAs short enough to share the line.
  final Widget? Function(AttentionReceipt receipt)? trailingBuilder;

  /// The Request the owning card is headed by ([AttentionMiniCard.requestTitle]).
  final String? requestTitle;

  /// Rows whose event a group header above the block already names; they
  /// render the actor alone ([AttentionMiniCard.nameOnly]).
  final bool Function(AttentionReceipt receipt)? nameOnlyOf;

  /// Aligns selected system notices to the owning card's content keyline.
  final double? Function(AttentionReceipt receipt)? glyphStartInsetOf;

  /// Which rows own a ×. Defaults to all of them; pass
  /// [attentionRowIsDismissible] on a surface that also renders obligations.
  final bool Function(AttentionReceipt receipt) canDismiss;

  /// Overrides the responsive collapsed preview size. My Desk needs its
  /// obligations **and** one optional line reachable while collapsed, which a
  /// single-row cap cannot express.
  final int? visibleCap;

  @override
  State<ActivityEventSubcardBlock> createState() =>
      _ActivityEventSubcardBlockState();
}

class _ActivityEventSubcardBlockState extends State<ActivityEventSubcardBlock> {
  bool _expanded = false;
  bool _loadingMore = false;
  String? _nextCursor;
  bool _exhausted = false;
  late List<AttentionReceipt> _events = List<AttentionReceipt>.of(
    widget.eventsPreview,
  );
  late Map<String, Profile> _actors = Map<String, Profile>.of(widget.actors);

  @override
  void initState() {
    super.initState();
    unawaited(_resolveMissingActors());
  }

  /// Rows name their actor even when the owning card did not hand over a
  /// profile (an actor who is neither an admitted helper nor an offerer).
  Future<void> _resolveMissingActors() async {
    final missing = attentionActorIds(
      _events,
    ).difference(_actors.keys.toSet());
    if (missing.isEmpty ||
        !GetIt.I.isRegistered<AttentionActorProfilesCase>()) {
      return;
    }
    final resolved = await GetIt.I<AttentionActorProfilesCase>().resolve(
      missing,
    );
    if (!mounted || resolved.isEmpty) return;
    setState(() => _actors = {...resolved, ..._actors});
  }

  @override
  void didUpdateWidget(covariant ActivityEventSubcardBlock oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_expanded &&
        oldWidget.eventsPreview != widget.eventsPreview &&
        !_loadingMore) {
      _events = List<AttentionReceipt>.of(widget.eventsPreview);
      unawaited(_resolveMissingActors());
    }
    if (oldWidget.actors != widget.actors) {
      _actors = {
        ..._actors,
        ...widget.actors,
      };
    }
  }

  /// Obligations first, then the rest in the order the owner supplied (D10).
  /// Stable within each group, so a preview never reshuffles on rebuild.
  List<AttentionReceipt> get _ordered => [
    ..._events.where((e) => e.isLiveObligation),
    ..._events.where((e) => !e.isLiveObligation),
  ];

  @override
  Widget build(BuildContext context) {
    if (_events.isEmpty || widget.eventTotal <= 0) {
      return const SizedBox.shrink();
    }
    final l10n = L10n.of(context)!;
    final tt = context.tt;
    final visibleCap =
        widget.visibleCap ??
        (context.windowClass == WindowClass.compact ? 1 : 3);
    final ordered = _ordered;
    final visible = _expanded
        ? ordered
        : ordered.take(visibleCap).toList(growable: false);
    // Server total, never the loaded-row count: a page that has not arrived
    // must not shrink the number the user reads.
    final moreCount = widget.eventTotal - visible.length;

    return Column(
      // The block hugs its rows: under loose constraints a `max` column ate
      // the whole viewport, which is not a height ceiling at all.
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final receipt in visible)
          Padding(
            key: ValueKey(receipt.id),
            padding: EdgeInsets.only(top: tt.tightGap),
            child: _row(receipt),
          ),
        if (moreCount > 0 || _expanded)
          Padding(
            // On the rows' text column, flush — not on a padding of its own.
            padding: EdgeInsets.only(
              top: tt.tightGap,
              left: tt.avatarSize + tt.avatarTextGap,
            ),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Wrap(
                spacing: tt.rowGap,
                children: [
                  if (moreCount > 0)
                    switch (widget.overflowPolicy) {
                      // D-171-5b: the card's hard maximum height is exactly
                      // this — «ещё N» leaves for the Timeline instead of
                      // growing the block.
                      AttentionBlockOverflowPolicy.timeline =>
                        TenturaTextAction(
                          key: ActivityEventSubcardBlock.moreKey,
                          label: l10n.activityEventMore(moreCount),
                          flushStart: true,
                          onPressed: widget.onOpenTimeline,
                        ),
                      AttentionBlockOverflowPolicy.paginate =>
                        TenturaTextAction(
                          key: ActivityEventSubcardBlock.loadMoreKey,
                          label: l10n.activityEventMore(moreCount),
                          flushStart: true,
                          onPressed: _loadingMore
                              ? null
                              : () => unawaited(_expand()),
                        ),
                    },
                  if (_expanded)
                    TenturaTextAction(
                      key: ActivityEventSubcardBlock.collapseKey,
                      label: l10n.inboxProvenanceCollapse,
                      flushStart: true,
                      onPressed: _collapse,
                    ),
                ],
              ),
            ),
          ),
      ],
    );
  }

  Widget _row(AttentionReceipt receipt) {
    final card = AttentionMiniCard(
      receipt: receipt,
      actor: _actorFor(receipt),
      partnerName: _partnerNameFor(receipt),
      quotedBody: widget.quotedBodyOf?.call(receipt),
      trailing: widget.trailingBuilder?.call(receipt),
      requestTitle: widget.requestTitle,
      nameOnly: widget.nameOnlyOf?.call(receipt) ?? false,
      glyphStartInset: widget.glyphStartInsetOf?.call(receipt),
      onTap:
          widget.onEventTap == null ||
              !(widget.canTapEvent?.call(receipt) ?? true)
          ? null
          : () => widget.onEventTap!(receipt),
      onDismiss: widget.onClearEvent == null || !widget.canDismiss(receipt)
          ? null
          : () => _clear(receipt.id),
    );
    final cta = widget.ctaBuilder?.call(receipt);
    if (cta == null) return card;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [card, cta],
    );
  }

  String? _partnerNameFor(AttentionReceipt receipt) {
    final id = batonPartnerUserId(receipt.presentationPayloadJson);
    final partner = id == null ? null : _actors[id];
    return partner == null
        ? null
        : profileWithContactOverlay(partner).shownName;
  }

  Profile? _actorFor(AttentionReceipt receipt) {
    final id = receipt.actorUserId?.trim() ?? '';
    if (id.isEmpty) return null;
    return _actors[id];
  }

  void _collapse() => setState(() => _expanded = false);

  /// The mini-card has already finished its removal animation (E32), so the
  /// row may leave the tree now.
  void _clear(String receiptId) {
    setState(() => _events.removeWhere((e) => e.id == receiptId));
    widget.onClearEvent?.call(receiptId);
  }

  Future<void> _expand() async {
    if (!_expanded) {
      setState(() => _expanded = true);
      // Everything already in hand: showing it is the whole step.
      if (_events.length >= widget.eventTotal) return;
    }
    await _loadNextPage();
  }

  Future<void> _loadNextPage() async {
    final beaconId = widget.beaconId?.trim() ?? '';
    if (beaconId.isEmpty ||
        _loadingMore ||
        _exhausted ||
        _events.length >= widget.eventTotal) {
      return;
    }
    setState(() => _loadingMore = true);
    try {
      final page = await GetIt.I<AttentionCase>().activityAttention(
        beaconId: beaconId,
        cursor: _nextCursor,
        limit: widget.pageSize,
      );
      if (!mounted) return;
      final seen = {for (final event in _events) event.id};
      final merged = [
        ..._events,
        for (final event in page.events)
          if (!seen.contains(event.id)) event,
      ];
      final missingIds = attentionActorIds(
        merged,
      ).difference(_actors.keys.toSet());
      var actors = _actors;
      if (missingIds.isNotEmpty) {
        final resolved = await GetIt.I<AttentionActorProfilesCase>().resolve(
          missingIds,
        );
        if (!mounted) return;
        actors = {..._actors, ...resolved};
      }
      final cursor = page.nextCursor?.trim() ?? '';
      setState(() {
        _events = merged;
        _actors = actors;
        _nextCursor = cursor.isEmpty ? null : cursor;
        // A page that ends without a cursor is the last one; without this the
        // control would keep asking for a page that can never arrive.
        _exhausted = cursor.isEmpty;
        _loadingMore = false;
      });
    } catch (_) {
      if (mounted) {
        setState(() => _loadingMore = false);
      }
    }
  }
}
