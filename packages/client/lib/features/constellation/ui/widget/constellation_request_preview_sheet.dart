import 'package:flutter/material.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/capability/capability_tag.dart';
import 'package:tentura/features/beacon/ui/widget/coordination_ui.dart';
import 'package:tentura/features/constellation/domain/entity/constellation_field.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/util/capability_tag_presenter.dart';
import '../../domain/entity/constellation_field_target_kind.dart';
import 'constellation_field_item_actions.dart';
import 'constellation_field_preview_people_rows.dart';
import 'constellation_pin_placeholder_sheet.dart';
import 'constellation_request_label.dart';
import 'constellation_request_status_marker.dart';

import 'package:tentura_root/domain/constellation/constellation_anchor.dart';
import '../bloc/constellation_cubit.dart';
import 'constellation_preview_sheet_frame.dart';

/// In-stack request preview card for Constellation (adaptive overlay child).
class ConstellationRequestPreviewSheet extends StatelessWidget {
  const ConstellationRequestPreviewSheet({
    required this.request,
    required this.authorDisplayName,
    this.connectionThroughName,
    this.onOpen,
    this.onShowForwardTreeOnField,
    this.onOpenParticipants,
    this.onOpenForwardedThrough,
    this.onClose,
    this.now,
    super.key,
  });

  final ConstellationRequest request;
  final String authorDisplayName;
  final String? connectionThroughName;
  final VoidCallback? onOpen;
  final VoidCallback? onShowForwardTreeOnField;
  final VoidCallback? onOpenParticipants;
  final VoidCallback? onOpenForwardedThrough;
  final VoidCallback? onClose;
  final DateTime? now;

  @override
  Widget build(BuildContext context) {
    if (request.isPlaceholder) {
      return ConstellationPinPlaceholderSheet(
        target: ConstellationAnchorTarget.beacon(request.id),
        pinState: request.pinState,
        onClose: onClose,
      );
    }
    final l10n = L10n.of(context)!;
    final theme = Theme.of(context);
    final tt = context.tt;
    final scheme = theme.colorScheme;
    final clock = now ?? DateTime.now();
    final status = BeaconStatus.fromSmallint(request.status);
    final heldAnnotation = constellationHeldAnnotation(l10n, request);
    final connectionLabel = constellationConnectionLabelText(
      l10n,
      throughPeerName: connectionThroughName,
    );
    final timing = constellationTimingSnippet(l10n, request, now: clock);
    final showForwardTree = onShowForwardTreeOnField != null;

    final footer = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (onOpen != null)
          FilledButton(
            key: const Key('constellation.request_preview.primary'),
            onPressed: onOpen,
            child: Text(l10n.openBeacon),
          ),
        if (showForwardTree) ...[
          SizedBox(height: tt.rowGap),
          OutlinedButton(
            key: const Key('constellation.request_preview.forward_tree'),
            onPressed: onShowForwardTreeOnField,
            child: Text(l10n.constellationPreviewShowForwardTreeOnField),
          ),
        ],
        SizedBox(height: tt.rowGap),
        ConstellationFieldItemFooterActions(
          targetKind: ConstellationFieldTargetKind.request,
          beaconId: request.id,
        ),
      ],
    );

    final body = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        TenturaSheetHeader(
          title: _titleLine(l10n),
          titleMaxLines: 2,
          subtitle: l10n.constellationPreviewAuthorLine(authorDisplayName),
          leading: ConstellationPreviewSheetFrame.authorAvatar(
            context,
            request.authorId,
            authorDisplayName,
          ),
          padding: EdgeInsets.zero,
          crossAxisAlignment: CrossAxisAlignment.start,
          showClose: onClose != null,
          onClose: onClose,
          trailing: BlocBuilder<ConstellationCubit, ConstellationState>(
            buildWhen: (previous, current) =>
                previous.graphRevision != current.graphRevision ||
                previous.field != current.field,
            builder: (context, _) {
              final cubit = context.read<ConstellationCubit>();
              return ConstellationRequestStatusMarker(
                rawStatus: request.status,
                isPinned: cubit.isAnchored(
                  ConstellationAnchorTarget.beacon(request.id),
                ),
              );
            },
          ),
        ),
        if (heldAnnotation != null) ...[
          SizedBox(height: tt.tightGap),
          TenturaStatusText(
            heldAnnotation,
            tone: TenturaTone.info,
          ),
        ],
        if (request.coverThumb case final image?) ...[
          SizedBox(height: tt.rowGap),
          ConstellationPreviewSheetFrame.thumbnail(context, image),
        ],
        if (timing != null) ...[
          SizedBox(height: tt.rowGap),
          _PreviewSection(
            title: l10n.constellationPreviewWhenTitle,
            body: timing,
          ),
        ],
        if (_locationLine(l10n) != null) ...[
          SizedBox(height: tt.rowGap),
          _PreviewSection(
            title: l10n.constellationPreviewWhereTitle,
            body: _locationLine(l10n)!,
          ),
        ],
        SizedBox(height: tt.rowGap),
        _PreviewSection(
          title: l10n.constellationPreviewCoverageTitle,
          body: [
            ?_needsLine(l10n),
            if (status == BeaconStatus.open)
              l10n.constellationRequestStatusOpen
            else
              coordinationStatusLabel(l10n, status),
          ].join('\n'),
        ),
        if (connectionLabel != null) ...[
          SizedBox(height: tt.sectionGap),
          Text(
            connectionLabel,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
          SizedBox(height: tt.tightGap),
          Text(
            l10n.constellationNotReferral,
            style: theme.textTheme.bodySmall?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
        ],
        SizedBox(height: tt.sectionGap),
        ConstellationFieldPreviewPeopleRows(
          beaconId: request.id,
          isPost: false,
          onOpenParticipants: onOpenParticipants,
          onOpenForwardedThrough: onOpenForwardedThrough,
        ),
      ],
    );

    return ConstellationPreviewSheetFrame(
      surfaceKey: const Key('constellation.request_preview'),
      body: body,
      footer: footer,
    );
  }

  /// The title leads, as on the request itself (#355); the need text only
  /// stands in when there is no title.
  String _titleLine(L10n l10n) {
    final title = request.title.trim();
    return title.isNotEmpty ? title : constellationNeedText(l10n, request);
  }

  /// The requested capabilities, in the author's order (#355).
  String? _needsLine(L10n l10n) {
    final labels = [
      for (final slug in request.needs)
        ?CapabilityTag.fromSlug(slug)?.labelOf(l10n),
    ];
    return labels.isEmpty ? null : labels.join(', ');
  }

  String? _locationLine(L10n l10n) {
    final label = request.addressLabel?.trim();
    if (label != null && label.isNotEmpty) {
      return label;
    }
    if (request.hasCoordinates) {
      return l10n.constellationLocationPinned;
    }
    return null;
  }
}

class _PreviewSection extends StatelessWidget {
  const _PreviewSection({
    required this.title,
    required this.body,
  });

  final String title;
  final String body;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tt = context.tt;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TenturaTypeLabel(title),
        SizedBox(height: tt.tightGap),
        Text(
          body,
          style: theme.textTheme.bodyMedium,
        ),
      ],
    );
  }
}
