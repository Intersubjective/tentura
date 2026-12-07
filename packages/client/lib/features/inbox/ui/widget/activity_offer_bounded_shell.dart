import 'package:flutter/material.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';
import 'package:tentura/ui/util/relative_time.dart';
import 'package:tentura/ui/util/ui_utils.dart';
import 'package:tentura/ui/widget/relative_timestamp_ticker.dart';

import 'attention_mini_card.dart' show kMiniCardAgeWidthShare;

/// Shared bounded offer-card chrome (design §5.1): avatar, headline, why, age, ✕.
class ActivityOfferBoundedShell extends StatelessWidget {
  const ActivityOfferBoundedShell({
    required this.leading,
    required this.headline,
    required this.whyLine,
    required this.createdAt,
    required this.showUnseenDot,
    required this.onBodyTap,
    this.onDismiss,
    this.footer,
    super.key,
  });

  final Widget leading;
  final String headline;
  final String whyLine;
  final DateTime createdAt;
  final bool showUnseenDot;
  final VoidCallback onBodyTap;
  final VoidCallback? onDismiss;
  final Widget? footer;

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final scheme = Theme.of(context).colorScheme;
    final tt = context.tt;
    final localCreatedAt = createdAt.toLocal();
    // #476: the card's short age («1d»), as every other Activity row reads;
    // it follows the shared clock, so it keeps counting (#532).
    final absoluteTime =
        '${dateFormatDay(localCreatedAt, locale: l10n.localeName)} '
        '${timeFormatHm(localCreatedAt, locale: l10n.localeName)}';

    return Material(
      color: scheme.surfaceContainerLow,
      borderRadius: BorderRadius.circular(tt.cardRadius),
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          tt.rowGap,
          tt.tightGap,
          tt.tightGap,
          tt.tightGap,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (onDismiss != null)
                  Semantics(
                    button: true,
                    label: l10n.inboxDismissTooltip,
                    child: IconButton(
                      key: TestIds.key(TestIds.inboxDismiss),
                      onPressed: onDismiss,
                      tooltip: l10n.inboxDismissTooltip,
                      icon: Icon(Icons.close, size: tt.iconSize),
                      style: IconButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        minimumSize: Size(tt.buttonHeight, tt.buttonHeight),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                    ),
                  ),
                Padding(
                  padding: EdgeInsets.only(top: tt.tightGap),
                  child: leading,
                ),
                SizedBox(width: tt.avatarTextGap),
                Expanded(
                  child: InkWell(
                    onTap: onBodyTap,
                    borderRadius: BorderRadius.circular(tt.cardRadius),
                    child: Padding(
                      padding: EdgeInsets.only(
                        top: tt.tightGap,
                        right: tt.tightGap,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          LayoutBuilder(
                            builder: (context, rowConstraints) => Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    headline,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style:
                                        TenturaText.titleSmall(
                                          scheme.onSurface,
                                        ).copyWith(
                                          fontWeight: showUnseenDot
                                              ? FontWeight.w600
                                              : FontWeight.w500,
                                        ),
                                  ),
                                ),
                                if (showUnseenDot) ...[
                                  SizedBox(width: tt.iconTextGap),
                                  DecoratedBox(
                                    decoration: BoxDecoration(
                                      color: tt.onNeutralCounter,
                                      shape: BoxShape.circle,
                                      border: Border.all(
                                        color: scheme.surfaceContainerLow,
                                        width: tt.tightGap,
                                      ),
                                    ),
                                    child: SizedBox.square(
                                      dimension: tt.unreadDotSize,
                                    ),
                                  ),
                                ],
                                SizedBox(width: tt.iconTextGap),
                                // #609: a dated age at 2x text is wider than a
                                // 360 dp row; capped like the mini card's age,
                                // and wraps past the cap rather than losing
                                // the year.
                                ConstrainedBox(
                                  constraints: BoxConstraints(
                                    maxWidth:
                                        rowConstraints.maxWidth *
                                        kMiniCardAgeWidthShare,
                                  ),
                                  child: Tooltip(
                                    message: absoluteTime,
                                    child: RelativeTimestampTicker(
                                      builder: (_) {
                                        final now =
                                            RelativeTimestampTicker.now();
                                        return Text(
                                          cardRelativeAge(
                                            when: createdAt,
                                            now: now,
                                            l10n: l10n,
                                          ),
                                          maxLines: 2,
                                          overflow: TextOverflow.ellipsis,
                                          style: TenturaText.withTabular(
                                            TenturaText.bodySmall(tt.textFaint),
                                          ),
                                          semanticsLabel: cardRelativeAgeSpoken(
                                            when: createdAt,
                                            now: now,
                                            l10n: l10n,
                                          ),
                                        );
                                      },
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          if (whyLine.isNotEmpty) ...[
                            SizedBox(height: tt.tightGap),
                            Text(
                              whyLine,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TenturaText.bodySmall(tt.textMuted),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
            if (footer != null) ...[
              SizedBox(height: tt.tightGap),
              footer!,
            ],
          ],
        ),
      ),
    );
  }
}
