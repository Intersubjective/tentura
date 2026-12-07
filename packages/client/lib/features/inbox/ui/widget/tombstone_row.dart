import 'package:flutter/material.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/attention/attention_dismissible_membership.dart';
import 'package:tentura/domain/attention/entity/attention_receipt.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/util/relative_time.dart';
import 'package:tentura/ui/util/ui_utils.dart';
import 'package:tentura/ui/widget/relative_timestamp_ticker.dart';

import 'activity_forward_outcome_copy.dart';
import 'attention_mini_card.dart' show kMiniCardAgeWidthShare;

/// A tombstone: one compact row saying *something was here* (card spec §8).
///
/// It is deliberately **not** a card. It is a memory of an act the viewer or
/// somebody else performed — so it speaks in the past tense, carries no
/// relation chip and no sub-cards and is excluded from grouping (E2 as
/// amended by A1/A2). Its one dot is the outcome tick (#601-a): somebody
/// else relabelled the forward and the viewer has not seen it yet
/// ([isInUnreadView]). The one gesture it owns is the private ×: a tombstone
/// is already answered, nobody waits on it, so removing it is a private act
/// and never a social one.
class TombstoneRow extends StatelessWidget {
  const TombstoneRow({
    required this.receipt,
    required this.onOpenBeacon,
    required this.onDismiss,
    this.forwarder,
    this.onRestore,
    super.key,
  });

  /// The whole ≥48 dp × target.
  static const dismissKey = Key('tombstone-row-dismiss');

  /// «Вернуть» — a dismissed forward only (#725: not a declined invitation).
  static const restoreKey = Key('tombstone-row-restore');

  /// The outcome tick (#601-a).
  static const unreadDotKey = Key('tombstone-row-unread-dot');

  final AttentionReceipt receipt;

  /// The last forwarder, whose avatar leads the row. The paper-plane glyph the
  /// old row used is a *send* affordance and misread as "I sent this".
  final Profile? forwarder;

  final VoidCallback onOpenBeacon;

  /// E7 semantics — `seen_at` as dismissed. Wired by the surface.
  final VoidCallback onDismiss;

  /// Re-pins the forward. Rendered only for a dismissed forward
  /// (`notInterested`), never for a declined invitation (#725).
  final VoidCallback? onRestore;

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final tt = context.tt;
    final profile = forwarder;
    final name = profile?.shownName.trim() ?? '';
    // Title, then who it came from, then what you did — the order of the
    // Request cards around it, without the quotes they no longer wear.
    final headline = receipt.title;
    // The avatar is the last forwarder, who is not necessarily the author:
    // "By <forwarder>" credited Nina with Tab QA's request (B076).
    final authorId = receipt.beaconAuthorId;
    final forwardedOthersRequest =
        authorId != null &&
        authorId.isNotEmpty &&
        profile != null &&
        profile.id != authorId;
    // #505: keep the real author on the row — "By Tab QA · Forwarded by
    // Nina Mover", as the live card read before the offer.
    final authorName = receipt.beaconAuthorName?.trim() ?? '';
    final authorLine = authorName.isEmpty
        ? null
        : l10n.activityTombstoneAuthorLine(authorName);
    final from = name.isEmpty
        ? authorLine
        : forwardedOthersRequest
        ? [authorLine, l10n.attentionCardForwardedBy(name)].nonNulls.join(' · ')
        : l10n.activityTombstoneFromLine(name);
    final sentence = activityForwardOutcomeLabel(
      l10n,
      receipt.forwardOutcome,
      presentationPayloadJson: receipt.presentationPayloadJson,
      // #367: the one who accepts an offer is the Request's author, unless
      // the payload names someone else (#507: a steward).
      authorName: authorName,
      authorId: authorId,
    );
    // The outcome tick (#601-a): somebody else relabelled the forward and
    // the viewer has not seen it yet.
    final ticked = isInUnreadView(receipt);
    final localCreatedAt = receipt.createdAt.toLocal();
    // #189: the card's short age, so a tombstone and the card beside it
    // read the same way; both follow the shared clock (#532).
    String age() => cardRelativeAge(
      when: receipt.createdAt,
      now: RelativeTimestampTicker.now(),
      l10n: l10n,
    );
    final absoluteTime =
        '${dateFormatDay(localCreatedAt, locale: l10n.localeName)} '
        '${timeFormatHm(localCreatedAt, locale: l10n.localeName)}';

    return Semantics(
      // The whole sentence, so the outcome is never carried by chrome alone
      // (§11).
      label: [
        headline,
        from,
        sentence,
        if (ticked) l10n.activityNavBadgeNewActivity,
      ].nonNulls.join(', '),
      excludeSemantics: false,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onOpenBeacon,
          child: Padding(
            padding: tt.listRowPadding,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // The frame is kept even without a resolved forwarder, so a
                // list of tombstones keeps one text column.
                // A neutral glyph rather than blank space: an empty 36-44 dp
                // square read as a missing picture.
                profile == null
                    ? _NoForwarderGlyph(size: tt.avatarSize)
                    : TenturaAvatar.medium(profile: profile),
                SizedBox(width: tt.avatarTextGap),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      LayoutBuilder(
                        builder: (context, rowConstraints) => Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            // The title keeps the lion's share; the age is
                            // flexible and ellipsises, because an absolute date
                            // at 2x text is wide enough to push the row into
                            // overflow on a 360 dp screen.
                            Expanded(
                              flex: 4,
                              child: Text(
                                headline,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: TenturaText.titleSmall(
                                  tt.text,
                                ).copyWith(fontWeight: FontWeight.w500),
                              ),
                            ),
                            if (ticked) ...[
                              SizedBox(width: tt.iconTextGap),
                              Padding(
                                padding: EdgeInsets.only(top: tt.tightGap),
                                child: DecoratedBox(
                                  key: TombstoneRow.unreadDotKey,
                                  decoration: BoxDecoration(
                                    color: tt.onNeutralCounter,
                                    shape: BoxShape.circle,
                                  ),
                                  child: SizedBox.square(
                                    dimension: tt.unreadDotSize,
                                  ),
                                ),
                              ),
                            ],
                            SizedBox(width: tt.iconTextGap),
                            // The age keeps its own width ("80d ago" was cut to
                            // "80d …" while the title had room), capped so a
                            // long absolute date at 2x text still fits 360 dp;
                            // #609: past the cap it wraps, so an earlier year
                            // («Sun, Nov 1, 2026») is never cut before the year.
                            ConstrainedBox(
                              constraints: BoxConstraints(
                                maxWidth:
                                    rowConstraints.maxWidth *
                                    kMiniCardAgeWidthShare,
                              ),
                              child: Tooltip(
                                message: absoluteTime,
                                excludeFromSemantics: true,
                                child: RelativeTimestampTicker(
                                  builder: (_) => Text(
                                    age(),
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: TenturaText.withTabular(
                                      TenturaText.bodySmall(tt.textMuted),
                                    ),
                                    semanticsLabel: '',
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (from != null)
                        Text(
                          from,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TenturaText.bodySmall(tt.textMuted),
                        ),
                      if (sentence != null) ...[
                        SizedBox(height: tt.tightGap),
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                sentence,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: TenturaText.bodySmall(tt.textMuted),
                              ),
                            ),
                            // #725: a declined invitation has no Undo — it
                            // could only re-pin the row, not bring the
                            // invitation back; the Request page says the
                            // viewer can still offer help.
                            if (receipt.forwardOutcome ==
                                    AttentionForwardOutcome.notInterested &&
                                !activityForwardDeclinedInvite(
                                  receipt.presentationPayloadJson,
                                ))
                              TenturaTextAction(
                                key: TombstoneRow.restoreKey,
                                label: l10n.activityForwardRestore,
                                onPressed: onRestore,
                              ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
                // Beside the whole text block, not inside the title line: a
                // 48 dp target in that line pushed the outcome sentence ~28 dp
                // below its title.
                SizedBox(width: tt.tightGap),
                Transform.translate(
                  offset: Offset(0, -tt.cardPadding.top / 2),
                  child: _DismissControl(
                    label: l10n.attentionEventDismiss,
                    onPressed: onDismiss,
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

class _NoForwarderGlyph extends StatelessWidget {
  const _NoForwarderGlyph({required this.size});

  final double size;

  @override
  Widget build(BuildContext context) {
    final tt = context.tt;
    return ExcludeSemantics(
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: Theme.of(context).colorScheme.surfaceContainerHighest,
        ),
        child: Icon(
          Icons.campaign_outlined,
          size: tt.iconSize * 0.8,
          color: tt.textMuted,
        ),
      ),
    );
  }
}

class _DismissControl extends StatelessWidget {
  const _DismissControl({required this.label, required this.onPressed});

  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final tt = context.tt;
    return SizedBox(
      key: TombstoneRow.dismissKey,
      width: kMinInteractiveDimension,
      height: kMinInteractiveDimension,
      // #416: the icon label is the one announcement; the tooltip is for
      // the mouse only.
      child: Tooltip(
        message: label,
        excludeFromSemantics: true,
        child: IconButton(
          onPressed: onPressed,
          iconSize: tt.iconSize,
          padding: EdgeInsets.zero,
          color: tt.textFaint,
          icon: Icon(Icons.close, semanticLabel: label),
        ),
      ),
    );
  }
}
