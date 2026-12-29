import 'package:flutter/material.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/features/post_view/ui/post_remaining_label.dart';
import 'package:tentura/ui/widget/relative_timestamp_ticker.dart';

import '../../domain/constellation_post_fade.dart';
import '../../domain/entity/constellation_field.dart';
import '../../domain/entity/constellation_field_target_kind.dart';
import 'constellation_field_item_actions.dart';
import 'constellation_field_preview_people_rows.dart';
import 'constellation_preview_sheet_frame.dart';

/// Post context card on the map, sharing the adaptive preview placement.
class ConstellationPostPreviewSheet extends StatelessWidget {
  const ConstellationPostPreviewSheet({
    required this.post,
    required this.authorDisplayName,
    required this.onOpen,
    required this.onClose,
    this.stackSecondaryActions = false,
    this.onOpenParticipants,
    this.onOpenForwardedThrough,
    super.key,
  });

  final ConstellationPost post;
  final String authorDisplayName;
  final VoidCallback onOpen;
  final VoidCallback onClose;
  final bool stackSecondaryActions;
  final VoidCallback? onOpenParticipants;
  final VoidCallback? onOpenForwardedThrough;

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final tt = context.tt;
    final theme = Theme.of(context);
    final footer = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        FilledButton(
          onPressed: onOpen,
          child: Text(l10n.constellationOpenPost),
        ),
        SizedBox(height: tt.rowGap),
        ConstellationFieldItemFooterActions(
          targetKind: ConstellationFieldTargetKind.post,
          beaconId: post.id,
          stack: stackSecondaryActions,
        ),
      ],
    );
    final body = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TenturaSheetHeader(
          title: l10n.postCreateMenuPost,
          subtitle: l10n.constellationPreviewAuthorLine(authorDisplayName),
          leading: ConstellationPreviewSheetFrame.authorAvatar(
            context,
            post.authorId,
            authorDisplayName,
          ),
          padding: EdgeInsets.zero,
          onClose: onClose,
        ),
        if (post.rootExcerpt.trim().isNotEmpty) ...[
          SizedBox(height: tt.sectionGap),
          Text(
            post.rootExcerpt,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodyMedium,
          ),
        ],
        if (post.coverThumb case final image?) ...[
          SizedBox(height: tt.rowGap),
          ConstellationPreviewSheetFrame.thumbnail(context, image),
        ],
        if (post.expiresAt != null) ...[
          SizedBox(height: tt.tightGap),
          PostLifetimeTicker(
            expiresAt: post.expiresAt,
            archived: !constellationPostActive(
              post,
              RelativeTimestampTicker.now(),
            ),
            builder: (context, metadata) {
              if (metadata.isEmpty) return const SizedBox.shrink();
              return TenturaStatusText(
                metadata.label,
                key: const Key('constellation.post_preview.lifetime'),
                tone: metadata.tone,
              );
            },
          ),
        ],
        SizedBox(height: tt.sectionGap),
        ConstellationFieldPreviewPeopleRows(
          beaconId: post.id,
          isPost: true,
          hiddenReachCount: post.hiddenReachCount,
          onOpenParticipants: onOpenParticipants,
          onOpenForwardedThrough: onOpenForwardedThrough,
        ),
      ],
    );

    return ConstellationPreviewSheetFrame(
      surfaceKey: const Key('constellation.post_preview'),
      body: body,
      footer: footer,
    );
  }
}
