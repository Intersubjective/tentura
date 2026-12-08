import 'package:flutter/material.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/ui/l10n/l10n.dart';

/// Now-tab notice for a viewer whose help offer the author declined.
///
/// Without it the decline was silent: the offer vanished and "Offer help"
/// came back as if nothing had happened (UI review #216).
class DeclinedOfferNotice extends StatelessWidget {
  const DeclinedOfferNotice({
    required this.reason,
    required this.canOfferAgain,
    super.key,
  });

  /// The author's decline note; hidden when empty.
  final String? reason;

  /// Shows the "you can offer again" hint when Offer help is available.
  final bool canOfferAgain;

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final tt = context.tt;
    final note = reason?.trim() ?? '';
    return TenturaNotice.card(
      icon: Icons.do_not_disturb_on_outlined,
      tone: TenturaTone.danger,
      title: l10n.helpOfferDeclinedNoticeTitle,
      child: note.isEmpty && !canOfferAgain
          ? null
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (note.isNotEmpty) ...[
                  Text(
                    l10n.helpOfferDeclinedNoticeReasonLabel,
                    style: TenturaText.status(tt.textMuted),
                  ),
                  Text(note, style: TenturaText.body(tt.text)),
                ],
                if (canOfferAgain) ...[
                  if (note.isNotEmpty) SizedBox(height: tt.tightGap),
                  Text(
                    l10n.helpOfferDeclinedNoticeHint,
                    style: TenturaText.bodySmall(tt.textMuted),
                  ),
                ],
              ],
            ),
    );
  }
}
