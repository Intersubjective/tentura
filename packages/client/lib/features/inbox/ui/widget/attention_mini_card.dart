import 'dart:async' show unawaited;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/attention/entity/attention_receipt.dart';
import 'package:tentura/domain/contacts/contact_name_overlay.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/capability/ui/widget/forward_capability_chips.dart';
import 'package:tentura/features/updates/updates_receipt_display_copy.dart';
import 'package:tentura/features/updates/ui/widget/updates_feed_tile.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/util/ui_utils.dart';
import 'package:tentura/ui/util/relative_time.dart';
import 'package:tentura/ui/widget/relative_timestamp_ticker.dart';

/// How many capability chips a mini-card renders before it caps.
///
/// The §9 height ceiling (224 dp at 360 dp / 1.3x text) holds to three chips
/// only: a fourth long RU label wraps to another chip run and measured 251 dp
/// (journal U14a). The remainder is not dropped silently — it is counted in a
/// `+N` marker next to the chips.
const int kMiniCardCapabilityChipCap = 3;

/// The most of the event-line row the age may occupy before it ellipsises.
///
/// The age is supposed to be compact («2 ч», «40 м», §7), and while it is, it
/// keeps its natural width and this share never binds. The RU day form is not
/// compact at all — «92 дн. назад» measures 156 dp at 1x and 312 dp at 2x —
/// and at 2x it overflowed this row inside a card. 0.7 is above the 1x and
/// 1.3x widths of that string and below its 2x width, so the clamp engages
/// exactly where the row would otherwise break.
const double kMiniCardAgeWidthShare = 0.7;

/// Which event a mini-card shows. Kinds differ by leading glyph/avatar and by
/// body — never by layout (issue-171 card spec §7).
enum AttentionMiniCardKind { event, forward }

/// One event under a Request card header: leading avatar or glyph, event line,
/// optional quoted body behind a left rule, capability chips attached to the
/// forwarder, age with the absolute time in a tooltip, and the dismiss ×.
///
/// Promoted out of the private `_EventSubcard` of
/// `activity_event_subcard_block.dart`; that block keeps its own copy until
/// U14b retires it.
class AttentionMiniCard extends StatefulWidget {
  const AttentionMiniCard({
    required this.receipt,
    this.kind = AttentionMiniCardKind.event,
    this.actor,
    this.quotedBody,
    this.requestTitle,
    this.capabilitySlugs = const [],
    this.onTap,
    this.onDismiss,
    this.trailing,
    this.nameOnly = false,
    this.eventLine,
    this.compactAge = false,
    this.dismissLabel,
    this.eventMaxLines = 2,
    this.dismissDuration = const Duration(milliseconds: 180),
    this.viewerUserId,
    this.partnerName,
    super.key,
  });

  /// Whole ≥48 dp dismiss target (tap / hit-test anchor in tests).
  static const dismissKey = Key('attention-mini-card-dismiss');

  /// The [IconButton] itself, which owns the focus node.
  static const dismissButtonKey = Key('attention-mini-card-dismiss-button');

  static const quoteRuleKey = Key('attention-mini-card-quote-rule');

  static const ageTooltipKey = Key('attention-mini-card-age');

  final AttentionReceipt receipt;
  final AttentionMiniCardKind kind;
  final Profile? actor;

  /// Name of the partner a pair «took it» receipt names, when known.
  final String? partnerName;

  /// A forward's note, shown behind the quote rule. Left-aligned (K4).
  ///
  /// Event rows ignore it: their excerpt is derived from the receipt by
  /// [requestScopedEventCopy], which knows what the server's copy repeats.
  final String? quotedBody;

  /// The Request the card header already names. Its title is stripped from
  /// the event line and the quote — receipt copy is written for a push
  /// notification and leads with it.
  final String? requestTitle;

  /// Capability tags the forwarder attached. Rendered under [quotedBody],
  /// inside the mini-card — never in the card header. Capped to
  /// [kMiniCardCapabilityChipCap] on render.
  final List<String> capabilitySlugs;

  final VoidCallback? onTap;

  /// Clears this event. When null, no dismiss control is rendered.
  ///
  /// Called only after the removal animation completes, so the row keeps its
  /// layout height while the pointer is still down (E32).
  final VoidCallback? onDismiss;

  /// A decision CTA sitting at the end of the event line, after the age
  /// (My Desk's «Ответить»). Keeps the row one line tall instead of stacking
  /// the CTA under it.
  final Widget? trailing;

  /// The event is already named by a group header above the row, so the line
  /// is just the actor — saying «предложил помощь» again under «Предложили
  /// помощь · 2» is the repetition this exists to remove.
  final bool nameOnly;

  /// #189 — the whole line, already written by the owner (a «вам» row says
  /// «Ольга: Доски привезу к 10» in the sender's own words). Replaces the
  /// derived event line, and on an event row the quote under it: the words
  /// are on the line itself.
  final String? eventLine;

  /// #189 — the short card age («2 ч», «12 сент.») with the long form spoken,
  /// instead of the shared «2 ч. назад».
  final bool compactAge;

  /// Spoken and shown as the ×'s tooltip; defaults to the generic «Убрать».
  final String? dismissLabel;

  final int eventMaxLines;

  final Duration dismissDuration;

  /// Hop on the frozen help path that reads as «You» / «Вы» (#774).
  final String? viewerUserId;

  @override
  State<AttentionMiniCard> createState() => _AttentionMiniCardState();
}

class _AttentionMiniCardState extends State<AttentionMiniCard>
    with SingleTickerProviderStateMixin {
  static const _pointerDevices = {
    PointerDeviceKind.mouse,
    PointerDeviceKind.trackpad,
    PointerDeviceKind.stylus,
  };

  late final AnimationController _collapse = AnimationController(
    vsync: this,
    duration: widget.dismissDuration,
    value: 1,
  );
  final FocusNode _dismissFocus = FocusNode(debugLabel: 'miniCardDismiss');
  bool _dismissing = false;
  bool _hovering = false;

  @override
  void dispose() {
    _collapse.dispose();
    _dismissFocus.dispose();
    super.dispose();
  }

  void _dismiss() {
    if (_dismissing || widget.onDismiss == null) return;
    setState(() => _dismissing = true);
    final announcement = L10n.of(context)!.attentionEventDismissed;
    final direction = Directionality.of(context);
    final view = View.of(context);
    unawaited(
      _collapse.reverse().whenComplete(() {
        if (!mounted) return;
        // Keep the reading position: hand focus to the next row before this one
        // leaves the tree, so it cannot fall back to the top of the list.
        if (_dismissFocus.hasFocus) {
          _dismissFocus.nextFocus();
        }
        unawaited(
          SemanticsService.sendAnnouncement(view, announcement, direction),
        );
        widget.onDismiss?.call();
      }),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final tt = context.tt;
    final profile = widget.actor == null
        ? null
        : profileWithContactOverlay(widget.actor!);
    var shownName = profile?.shownName.trim() ?? '';
    if (shownName.isEmpty && isQuestionsAttentionReceipt(widget.receipt)) {
      shownName =
          questionsActorName(
            title: widget.receipt.title,
            presentationPayloadJson: widget.receipt.presentationPayloadJson,
          ) ??
          '';
    }
    final scoped = requestScopedEventCopy(
      title: widget.receipt.title,
      body: widget.receipt.body,
      presentationKey: widget.receipt.presentationKey,
      presentationPayloadJson: widget.receipt.presentationPayloadJson,
      requestTitle: widget.requestTitle,
      actorName: shownName,
      l10n: l10n,
      viewerUserId: widget.viewerUserId,
      collapsedCount: widget.receipt.collapsedCount,
      partnerName: widget.partnerName,
    );
    // A Post's row speaks the shared Updates Post copy (label with its
    // opening words); no Request-scoped excerpt rules apply to it.
    final postCopy = widget.receipt.beaconKind == 1
        ? resolveUpdatesFeedRowCopy(
            title: widget.receipt.title,
            body: widget.receipt.body,
            presentationKey: widget.receipt.presentationKey,
            presentationPayloadJson: widget.receipt.presentationPayloadJson,
            l10n: l10n,
            actorName: shownName.isEmpty ? null : shownName,
            isPost: true,
            postRootExcerpt: widget.receipt.postRootExcerpt,
            partnerName: widget.partnerName,
          )
        : null;
    final isBaton =
        batonReceiptDisplayCopy(
          title: widget.receipt.title,
          presentationKey: widget.receipt.presentationKey,
          presentationPayloadJson: widget.receipt.presentationPayloadJson,
          l10n: l10n,
        ) !=
        null;
    // The U10 headline, when it names the actor, is the event: one copy for
    // every surface instead of «Name · generic label».
    // Help offers and events with their own canned line keep theirs.
    final hasCannedLine =
        widget.receipt.presentationKey == 'help_offer_submitted' ||
        cannedAttentionEventLine(
              title: widget.receipt.title,
              body: widget.receipt.body,
              presentationKey: widget.receipt.presentationKey,
              presentationPayloadJson: widget.receipt.presentationPayloadJson,
              l10n: l10n,
            ) !=
            null;
    final named = shownName.isEmpty || hasCannedLine
        ? null
        : resolveUpdatesFeedRowCopy(
            title: widget.receipt.title,
            body: widget.receipt.body,
            presentationKey: widget.receipt.presentationKey,
            presentationPayloadJson: widget.receipt.presentationPayloadJson,
            l10n: l10n,
            actorName: shownName,
            collapsedCount: widget.receipt.collapsedCount,
            viewerUserId: widget.viewerUserId,
          ).headline;
    final scopedEvent = named != null && named.startsWith(shownName)
        ? named
        : scoped.event;
    final eventLine = widget.eventLine != null
        ? widget.eventLine!
        : isBaton
        ? scoped.event
        : postCopy != null
        ? postCopy.headline
        : widget.nameOnly && shownName.isNotEmpty
        ? shownName
        : _eventLine(l10n, scopedEvent, shownName);
    final localCreatedAt = widget.receipt.createdAt.toLocal();
    final absoluteTime =
        '${dateFormatDay(localCreatedAt, locale: l10n.localeName)} '
        '${timeFormatHm(localCreatedAt, locale: l10n.localeName)}';
    // A forward's note comes from provenance, not the receipt; every other
    // row quotes only what its receipt carries beyond the event.
    final quoted = widget.kind == AttentionMiniCardKind.forward
        ? widget.quotedBody?.trim() ?? ''
        : widget.eventLine != null
        ? ''
        : postCopy?.body ?? scoped.excerpt;
    // The Request this event is about, when the card header does not already
    // say so (a title the viewer cannot read arrives as null and is skipped).
    final entityTitle = widget.receipt.beaconTitle?.trim() ?? '';
    final entityLine =
        entityTitle.isEmpty ||
            entityTitle == widget.requestTitle?.trim() ||
            eventLine.contains(entityTitle)
        ? ''
        : entityTitle;

    final leading = profile != null
        ? TenturaAvatar.medium(
            profile: profile,
            onTap: () => context.read<ScreenCubit>().showProfile(profile.id),
          )
        : SizedBox.square(
            dimension: tt.avatarSize,
            child: Builder(
              builder: (context) {
                final glyph = updatesFeedGlyphFor(widget.receipt, tt);
                return Icon(
                  glyph.icon,
                  size: tt.iconSize,
                  color: glyph.color,
                );
              },
            ),
          );

    // A one-line row centres on its avatar and its CTA; a row with a quote
    // under it hangs from the top, so the quote reads as the line's own.
    final hasQuote = quoted.isNotEmpty || widget.capabilitySlugs.isNotEmpty;
    // An obligation is what the card is asking of you: full-strength text.
    // An optional update stays quiet next to it.
    final eventStyle = widget.receipt.isLiveObligation
        ? TenturaText.bodyMedium(tt.text)
        : TenturaText.bodySmall(tt.textMuted);
    final content = Padding(
      padding: hasQuote
          ? EdgeInsets.zero
          : EdgeInsets.symmetric(vertical: tt.tightGap),
      child: Row(
        crossAxisAlignment: hasQuote
            ? CrossAxisAlignment.start
            : CrossAxisAlignment.center,
        children: [
          leading,
          SizedBox(width: tt.avatarTextGap),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                LayoutBuilder(
                  builder: (context, rowConstraints) {
                    final stackFieldAction =
                        widget.trailing != null &&
                        widget.onDismiss != null &&
                        rowConstraints.maxWidth < 380;
                    if (stackFieldAction) {
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    _eventText(eventLine, eventStyle),
                                    _ageText(tt, absoluteTime),
                                  ],
                                ),
                              ),
                              _DismissControl(
                                focusNode: _dismissFocus,
                                label:
                                    widget.dismissLabel ??
                                    l10n.attentionEventDismiss,
                                emphasised: _hovering,
                                onPressed: _dismiss,
                              ),
                            ],
                          ),
                          widget.trailing!,
                        ],
                      );
                    }
                    return Row(
                      children: [
                        Expanded(
                          // With a CTA on the line the age moves under the
                          // event: beside it, it took the width the event
                          // needed and «Закройте цикл» broke over two lines.
                          child: widget.trailing == null
                              ? _eventText(eventLine, eventStyle)
                              : Column(
                                  mainAxisSize: MainAxisSize.min,
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    _eventText(eventLine, eventStyle),
                                    _ageText(tt, absoluteTime),
                                  ],
                                ),
                        ),
                        if (widget.trailing == null) ...[
                          SizedBox(width: tt.iconTextGap),
                          ConstrainedBox(
                            constraints: BoxConstraints(
                              maxWidth:
                                  rowConstraints.maxWidth *
                                  kMiniCardAgeWidthShare,
                            ),
                            child: _ageText(tt, absoluteTime),
                          ),
                        ],
                        if (widget.trailing case final trailing?) ...[
                          SizedBox(width: tt.tightGap),
                          Flexible(child: trailing),
                        ],
                        if (widget.onDismiss != null) ...[
                          SizedBox(width: tt.tightGap),
                          _DismissControl(
                            focusNode: _dismissFocus,
                            label:
                                widget.dismissLabel ??
                                l10n.attentionEventDismiss,
                            emphasised: _hovering,
                            onPressed: _dismiss,
                          ),
                        ],
                      ],
                    );
                  },
                ),
                if (entityLine.isNotEmpty)
                  Text(
                    entityLine,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TenturaText.bodySmall(tt.textMuted),
                  ),
                if (quoted.isNotEmpty || widget.capabilitySlugs.isNotEmpty)
                  Padding(
                    padding: EdgeInsets.only(top: tt.tightGap),
                    child: _QuotedBody(
                      body: quoted,
                      capabilitySlugs: widget.capabilitySlugs,
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );

    Widget interactive = content;
    if (widget.onTap != null) {
      interactive = InkWell(
        onTap: widget.onTap,
        borderRadius: BorderRadius.circular(TenturaRadii.cardDense),
        child: interactive,
      );
    }
    if (widget.onDismiss != null) {
      // Secondary tap is a second path to the same ×; long-press is never a
      // dismiss path at all (standing cross-platform rule).
      interactive = GestureDetector(
        behavior: HitTestBehavior.deferToChild,
        supportedDevices: _pointerDevices,
        onSecondaryTap: _dismiss,
        child: MouseRegion(
          onEnter: (_) => _setHovering(true),
          onExit: (_) => _setHovering(false),
          child: interactive,
        ),
      );
    }

    return SizeTransition(
      sizeFactor: _collapse,
      alignment: Alignment.topCenter,
      child: FadeTransition(
        opacity: _collapse,
        child: Material(
          color: Colors.transparent,
          child: interactive,
        ),
      ),
    );
  }

  // Only the age and the phrase that speaks it tick (U092): the rest of the
  // card (avatar, payload copy, quote) is not rebuilt every 30 s.
  Widget _eventText(String eventLine, TextStyle style) {
    // Questions headlines are long in RU; a two-line cap ellipsised «вопросах»
    // on a phone while EN still fit (#656).
    final maxLines = isQuestionsAttentionReceipt(widget.receipt)
        ? null
        : widget.eventMaxLines;
    return RelativeTimestampTicker(
      builder: (context) => Semantics(
        // Spoken as one phrase: actor + event + age.
        label: _semanticsLabel(eventLine, _spokenAge(L10n.of(context)!)),
        excludeSemantics: true,
        child: Text(
          eventLine,
          style: style,
          maxLines: maxLines,
          overflow: maxLines == null
              ? TextOverflow.clip
              : TextOverflow.ellipsis,
        ),
      ),
    );
  }

  Widget _ageText(TenturaTokens tt, String absoluteTime) =>
      RelativeTimestampTicker(
        builder: (context) => Tooltip(
          key: AttentionMiniCard.ageTooltipKey,
          message: absoluteTime,
          excludeFromSemantics: true,
          child: Text(
            _age(L10n.of(context)!),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TenturaText.withTabular(
              TenturaText.bodySmall(tt.textMuted),
            ),
            semanticsLabel: '',
          ),
        ),
      );

  String _age(L10n l10n) => cardRelativeAge(
    when: widget.receipt.createdAt,
    now: RelativeTimestampTicker.now(),
    l10n: l10n,
  );

  String _spokenAge(L10n l10n) => cardRelativeAgeSpoken(
    when: widget.receipt.createdAt,
    now: RelativeTimestampTicker.now(),
    l10n: l10n,
  );

  void _setHovering(bool value) {
    if (_hovering != value) setState(() => _hovering = value);
  }

  String _semanticsLabel(String eventLine, String age) =>
      [eventLine, age].where((p) => p.isNotEmpty).join(' · ');

  String _eventLine(L10n l10n, String event, String shownName) {
    if (widget.kind == AttentionMiniCardKind.forward && shownName.isNotEmpty) {
      return l10n.attentionMiniCardForwarded(shownName);
    }
    if (shownName.isEmpty) return event;
    if (event.isEmpty || event == shownName) return shownName;
    // «alonso offered help» already names the actor; prefixing it again is
    // how one name ended up on a row three times.
    if (event.startsWith(shownName)) return event;
    return '$shownName · $event';
  }
}

class _QuotedBody extends StatelessWidget {
  const _QuotedBody({required this.body, required this.capabilitySlugs});

  final String body;
  final List<String> capabilitySlugs;

  @override
  Widget build(BuildContext context) {
    final tt = context.tt;
    return Container(
      key: AttentionMiniCard.quoteRuleKey,
      // The rule is a left border, so it always spans the whole quoted
      // block — note plus chips — without an intrinsic-height pass.
      decoration: BoxDecoration(
        border: Border(
          left: BorderSide(color: tt.border, width: TenturaSpacing.tight),
        ),
      ),
      padding: EdgeInsets.only(left: tt.iconTextGap),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (body.isNotEmpty)
            Text(
              body,
              textAlign: TextAlign.start,
              style: TenturaText.bodySmall(tt.textMuted),
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
            ),
          if (capabilitySlugs.isNotEmpty)
            Padding(
              padding: EdgeInsets.only(top: tt.tightGap),
              child: _CappedCapabilityChips(slugs: capabilitySlugs),
            ),
        ],
      ),
    );
  }
}

/// [ForwardCapabilityChips] under the card's height ceiling: the first
/// [kMiniCardCapabilityChipCap] chips plus a `+N` for whatever is left, so the
/// cap is visible rather than a silent truncation.
class _CappedCapabilityChips extends StatelessWidget {
  const _CappedCapabilityChips({required this.slugs});

  final List<String> slugs;

  @override
  Widget build(BuildContext context) {
    final tt = context.tt;
    final shown = slugs.take(kMiniCardCapabilityChipCap).toList();
    final hidden = slugs.length - shown.length;
    final chips = ForwardCapabilityChips(slugs: shown);
    if (hidden <= 0) return chips;
    return Row(
      children: [
        Flexible(child: chips),
        SizedBox(width: tt.tightGap),
        Text('+$hidden', style: TenturaText.labelSmall(tt.textFaint)),
      ],
    );
  }
}

class _DismissControl extends StatelessWidget {
  const _DismissControl({
    required this.focusNode,
    required this.label,
    required this.emphasised,
    required this.onPressed,
  });

  final FocusNode focusNode;
  final String label;
  final bool emphasised;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final tt = context.tt;
    return SizedBox(
      key: AttentionMiniCard.dismissKey,
      width: kMinInteractiveDimension,
      height: kMinInteractiveDimension,
      // #416: the icon label is the one announcement; the tooltip is for
      // the mouse only.
      child: Tooltip(
        message: label,
        excludeFromSemantics: true,
        child: IconButton(
          key: AttentionMiniCard.dismissButtonKey,
          focusNode: focusNode,
          onPressed: onPressed,
          iconSize: tt.iconSize,
          padding: EdgeInsets.zero,
          color: emphasised ? tt.text : tt.textFaint,
          icon: Icon(Icons.close, semanticLabel: label),
        ),
      ),
    );
  }
}
