import 'package:flutter/material.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';

/// The decision card for a pending author invitation to help on a Request.
/// Activity frames the card. Request detail embeds its contents in the page.
///
/// It replaces the pinned Request card for a row that carries a pending
/// invite; accepting is the viewer's own confirmation, so there is no
/// «Предложить помощь» here.
class ActivityInviteCard extends StatelessWidget {
  const ActivityInviteCard({
    required this.beaconId,
    required this.onAccept,
    required this.onDecline,
    this.onOpen,
    this.onDismiss,
    this.requestTitle,
    this.inviter,
    this.note = '',
    this.framed = true,
    this.busy = false,
    this.acceptKey = const Key('ActivityInviteCard.Accept'),
    this.declineKey = const Key('ActivityInviteCard.Decline'),
    super.key,
  });

  final String beaconId;
  final String? requestTitle;

  /// Null until the inviter's profile has loaded.
  final Profile? inviter;
  final String note;
  final VoidCallback onAccept;
  final VoidCallback onDecline;
  final VoidCallback? onOpen;

  /// The × of the framed card: declines at once, without the note [onDecline]
  /// asks for.
  final VoidCallback? onDismiss;
  final bool framed;
  final bool busy;
  final Key acceptKey;
  final Key declineKey;

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final tt = context.tt;
    final profile = inviter;
    final name = profile?.shownName.trim() ?? '';
    final title = l10n.inviteCardTitle(
      name.isNotEmpty ? name : l10n.unknownPerson,
    );
    final trimmedNote = note.trim();
    final trimmedRequestTitle = requestTitle?.trim() ?? '';

    final noteText = Text(
      trimmedNote,
      maxLines: 3,
      overflow: TextOverflow.ellipsis,
      style: framed
          ? TenturaText.bodyLarge(tt.text)
          : TenturaText.bodySmall(tt.textMuted),
    );
    final requestPreview = Text(
      trimmedRequestTitle,
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      style: framed
          ? TenturaText.cardTitle(tt.text)
          : TenturaText.bodyMedium(tt.text),
    );

    final content = Column(
      crossAxisAlignment: framed
          ? CrossAxisAlignment.start
          : CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            if (profile != null) ...[
              ExcludeSemantics(
                child: TenturaAvatar.small(
                  profile: profile,
                  // In Activity as every other row there.
                  size: framed ? tt.avatarSize : null,
                ),
              ),
              SizedBox(width: tt.avatarTextGap),
            ],
            Expanded(
              child: Text(
                title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TenturaText.titleSmall(tt.text),
              ),
            ),
            if (onDismiss case final onDismiss? when framed)
              TenturaDismissButton(
                label: l10n.inviteDecline,
                onPressed: busy ? null : onDismiss,
              ),
          ],
        ),
        if (trimmedNote.isNotEmpty) ...[
          SizedBox(height: framed ? tt.rowGap : tt.tightGap),
          if (framed)
            SizedBox(
              width: double.infinity,
              child: TenturaInsetBox(child: noteText),
            )
          else
            noteText,
        ],
        if (trimmedRequestTitle.isNotEmpty) ...[
          SizedBox(height: tt.rowGap),
          if (framed)
            SizedBox(
              width: double.infinity,
              child: TenturaInsetBox(child: requestPreview),
            )
          else
            requestPreview,
        ],
        SizedBox(height: framed ? tt.rowGap : tt.tightGap),
        // Wraps on narrow widths and large text instead of overflowing.
        OverflowBar(
          alignment: MainAxisAlignment.end,
          overflowAlignment: OverflowBarAlignment.end,
          spacing: tt.tightGap,
          overflowSpacing: tt.tightGap,
          children: [
            TextButton(
              key: declineKey,
              onPressed: busy ? null : onDecline,
              child: Text(l10n.inviteDecline),
            ),
            FilledButton(
              key: acceptKey,
              onPressed: busy ? null : onAccept,
              child: Text(l10n.inviteJoinAsHelper),
            ),
          ],
        ),
      ],
    );

    if (!framed) return content;
    return Semantics(
      identifier: TestIds.activityOffer(beaconId),
      child: TenturaTechCard(
        key: ValueKey('ActivityInviteCard.$beaconId'),
        onTap: onOpen,
        child: content,
      ),
    );
  }
}
