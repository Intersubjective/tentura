import 'package:flutter/material.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/util/relative_time.dart';
import 'package:tentura/ui/util/ui_utils.dart';
import 'package:tentura/ui/widget/relative_timestamp_ticker.dart';

/// One entry of Activity, whatever its kind: an outcome, a Post, a connection
/// or a prompt. [TenturaListRow] with the columns all of them share, so that
/// avatars, text, ages and × stand under each other down the whole list:
///
/// * the row inset is that of the card around it, not of the screen;
/// * the age ([ActivityRowMeta]) leads the last line of the text column;
/// * the × keeps its place at the end, also in a row that has none: it goes
///   when a row is read, and the text must not wrap anew under the pointer.
class ActivityRow extends StatelessWidget {
  const ActivityRow({
    required this.leading,
    required this.title,
    required this.meta,
    this.subtitle,
    this.action,
    this.photo,
    this.end = const SizedBox.square(dimension: kMinInteractiveDimension),
    this.onTap,
    this.padded = true,
    super.key,
  });

  final Widget leading;
  final Widget title;
  final Widget? subtitle;

  /// An [ActivityRowMeta], or what stands in its place.
  final Widget meta;

  /// A button under the text.
  final Widget? action;

  /// A picture before the [end] column.
  final Widget? photo;

  /// The [TenturaDismissButton] or another 48 px control. Null gives its
  /// place to the text, for cards that never have one.
  final Widget? end;
  final VoidCallback? onTap;

  /// False for the head of a card, which has the padding already.
  final bool padded;

  /// Where the [end] column starts, from the end edge of the row, for what
  /// lies over the text.
  static double endInset(BuildContext context, {required bool hasPhoto}) {
    final tt = context.tt;
    return tt.cardPadding.right +
        kMinInteractiveDimension +
        tt.tightGap +
        (hasPhoto ? tt.activityRowThumbnailSize : 0);
  }

  @override
  Widget build(BuildContext context) {
    final tt = context.tt;
    final end = this.end;
    // The 48 px button is taller than the avatar: centre it on the avatar and
    // keep the text level with the avatar's top.
    final overhang = (kMinInteractiveDimension - tt.avatarSize) / 2;
    return TenturaListRow(
      onTap: onTap,
      inset: padded ? TenturaListRowInset.card : TenturaListRowInset.none,
      verticalPadding: padded ? tt.iconTextGap : 0,
      crossAxisAlignment: CrossAxisAlignment.start,
      leading: Padding(
        padding: EdgeInsets.symmetric(vertical: overhang),
        // One width for a face or a glyph, so the text after it starts in one
        // column. The 48 px touch target of a tappable face reaches past it.
        child: SizedBox.square(
          dimension: tt.avatarSize,
          child: OverflowBox(
            minWidth: 0,
            minHeight: 0,
            maxWidth: kMinInteractiveDimension,
            maxHeight: kMinInteractiveDimension,
            child: leading,
          ),
        ),
      ),
      title: Padding(
        padding: EdgeInsets.only(top: overhang),
        child: title,
      ),
      subtitle: subtitle,
      supporting: Padding(
        padding: EdgeInsets.only(bottom: overhang),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [meta, ?action],
        ),
      ),
      trailing: photo == null && end == null
          ? null
          : Padding(
              padding: EdgeInsetsDirectional.only(start: tt.tightGap),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [?photo, ?end],
              ),
            ),
    );
  }
}

/// The age of an Activity entry, then the detail it belongs to:
/// «20h · Set what Ivan can see». The age counts on the shared clock (#532).
class ActivityRowMeta extends StatelessWidget {
  const ActivityRowMeta({
    required this.when,
    this.detail = '',
    this.spoken = true,
    super.key,
  });

  /// The line that starts with the age, in the same column in every row.
  static const ageKey = Key('activity-row-age');

  final DateTime when;
  final String detail;

  /// False when the row's own label leaves the age out.
  final bool spoken;

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final local = when.toLocal();
    return Tooltip(
      message:
          '${dateFormatDay(local, locale: l10n.localeName)} '
          '${timeFormatHm(local, locale: l10n.localeName)}',
      excludeFromSemantics: true,
      child: RelativeTimestampTicker(
        builder: (_) {
          final now = RelativeTimestampTicker.now();
          final age = relativeOrDate(when: when, now: now, l10n: l10n);
          // One paragraph: a long detail wraps under the age instead of being
          // squeezed beside it.
          return Text(
            [age, if (detail.isNotEmpty) detail].join(' · '),
            key: ageKey,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: TenturaText.withTabular(
              TenturaText.bodySmall(context.tt.textMuted),
            ),
            semanticsLabel: [
              if (spoken)
                cardRelativeAgeSpoken(when: when, now: now, l10n: l10n),
              if (detail.isNotEmpty) detail,
            ].join('. '),
          );
        },
      ),
    );
  }
}
