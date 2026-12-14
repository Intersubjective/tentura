import 'package:flutter/material.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon.dart';
import 'package:tentura/ui/l10n/l10n.dart';

/// OUTCOME: how a finished Request ended (completed, cancelled, deleted).
/// Renders nothing while the Request is still live.
class BeaconHudOutcomeSection extends StatelessWidget {
  const BeaconHudOutcomeSection({
    required this.beacon,
    super.key,
  });

  final Beacon beacon;

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final tt = context.tt;
    final (icon, label, tone) = switch (beacon.status) {
      BeaconStatus.closed => (
        Icons.check_circle_outline,
        l10n.beaconOutcomeClosed,
        TenturaTone.good,
      ),
      BeaconStatus.cancelled => (
        Icons.cancel_outlined,
        l10n.beaconOutcomeCancelled,
        TenturaTone.neutral,
      ),
      BeaconStatus.deleted => (
        Icons.delete_outline,
        l10n.beaconOutcomeDeleted,
        TenturaTone.neutral,
      ),
      _ => (null, null, TenturaTone.neutral),
    };
    if (icon == null || label == null) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        TenturaSectionHeader(label: l10n.beaconOutcomeSection),
        Row(
          children: [
            Icon(icon, size: tt.iconSize, color: tenturaToneColor(tt, tone)),
            SizedBox(width: tt.iconTextGap),
            Expanded(child: TenturaStatusText(label, tone: tone)),
          ],
        ),
        if (beacon.status != BeaconStatus.deleted) ...[
          SizedBox(height: tt.tightGap),
          Text(
            l10n.beaconOutcomeReadOnlyNote,
            style: TenturaText.bodySmall(tt.textMuted),
          ),
        ],
      ],
    );
  }
}

/// The Request description, with an inline fold when the preview overflows.
class BeaconHudEssenceSection extends StatefulWidget {
  const BeaconHudEssenceSection({required this.beacon, super.key});

  final Beacon beacon;

  @override
  State<BeaconHudEssenceSection> createState() =>
      _BeaconHudEssenceSectionState();
}

class _BeaconHudEssenceSectionState extends State<BeaconHudEssenceSection> {
  static const _previewLines = 6;
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final tt = context.tt;
    final description = widget.beacon.description.trim();
    final style = TenturaText.bodyLarge(tt.text);
    return TenturaTechCard(
      child: LayoutBuilder(
        builder: (context, constraints) {
          final painter = TextPainter(
            text: TextSpan(
              text: description,
              style: DefaultTextStyle.of(context).style.merge(style),
            ),
            maxLines: _previewLines,
            textDirection: Directionality.of(context),
            textScaler: MediaQuery.textScalerOf(context),
            locale: Localizations.localeOf(context),
          )..layout(maxWidth: constraints.maxWidth);
          final overflows = painter.didExceedMaxLines;
          painter.dispose();
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              TenturaSectionHeader(label: l10n.beaconHudEssenceLabel),
              Text(
                description,
                maxLines: _expanded ? null : _previewLines,
                overflow: _expanded
                    ? TextOverflow.visible
                    : TextOverflow.ellipsis,
                style: style,
              ),
              if (!_expanded && overflows)
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: TenturaTextAction(
                    label: l10n.beaconHudEssenceMore,
                    onPressed: () => setState(() => _expanded = true),
                    flushStart: true,
                    minInteractive: true,
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}
