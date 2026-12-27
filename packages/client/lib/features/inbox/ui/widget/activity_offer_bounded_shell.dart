import 'package:flutter/material.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';

import 'activity_row.dart';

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
    final tt = context.tt;

    // The same columns as the rows of the day cards under it, without the ×
    // these prompts never have: a decision waits here.
    return TenturaTechCard(
      padding: EdgeInsets.zero,
      child: ActivityRow(
        onTap: onBodyTap,
        leading: leading,
        title: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Text(
                headline,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TenturaText.titleSmall(tt.text).copyWith(
                  fontWeight: showUnseenDot ? FontWeight.w600 : FontWeight.w500,
                ),
              ),
            ),
            if (showUnseenDot) ...[
              SizedBox(width: tt.iconTextGap),
              const TenturaUnreadDot(),
            ],
          ],
        ),
        // #476: the short age («1d»), as every other Activity row reads.
        meta: ActivityRowMeta(when: createdAt, detail: whyLine),
        action: footer == null
            ? null
            : Padding(
                padding: EdgeInsets.only(top: tt.iconTextGap),
                child: footer,
              ),
        end: switch (onDismiss) {
          null => null,
          final dismiss => TenturaDismissButton(
            key: TestIds.key(TestIds.inboxDismiss),
            label: l10n.inboxDismissTooltip,
            onPressed: dismiss,
          ),
        },
      ),
    );
  }
}
