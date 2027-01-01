import 'package:flutter/material.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/util/date_format.dart';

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
    final (icon, label) = switch (beacon.status) {
      BeaconStatus.closed => (
        Icons.check_circle_outline,
        l10n.beaconOutcomeClosed,
      ),
      BeaconStatus.cancelled => (
        Icons.cancel_outlined,
        l10n.beaconOutcomeCancelled,
      ),
      BeaconStatus.deleted => (Icons.delete_outline, l10n.beaconOutcomeDeleted),
      _ => (null, null),
    };
    if (icon == null || label == null) return const SizedBox.shrink();
    final completed = beacon.status == BeaconStatus.closed;
    final foreground = completed ? tt.onGoodContainer : tt.textMuted;
    final contributors = beacon.admittedHelperUsers;
    final helperOverflow = (beacon.admittedHelperCount - contributors.length)
        .clamp(0, 999);
    final contributorNames = contributors.map((p) => p.shownName).join(', ');
    final contributorLabel = helperOverflow > 0
        ? '$contributorNames, +$helperOverflow'
        : contributorNames;
    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        TenturaSectionHeader(
          label: l10n.beaconOutcomeSection,
          spacing: SectionSpacing.flushTop,
        ),
        Row(
          children: [
            Icon(icon, size: tt.iconSize, color: foreground),
            SizedBox(width: tt.iconTextGap),
            Expanded(
              child: completed
                  ? Wrap(
                      spacing: tt.iconTextGap,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(label, style: TenturaText.status(foreground)),
                        if (beacon.statusChangedAt case final at?)
                          Text(
                            timeFormatHm(at, locale: l10n.localeName),
                            style: TenturaText.bodySmall(foreground),
                          ),
                      ],
                    )
                  : TenturaStatusText(label),
            ),
          ],
        ),
        if (completed && contributors.isNotEmpty) ...[
          SizedBox(height: tt.tightGap),
          Row(
            children: [
              TenturaAvatarStack(
                profiles: contributors,
                sizeBucket: TenturaAvatarSize.tiny,
                overflowCount: helperOverflow > 0 ? helperOverflow : 0,
              ),
              SizedBox(width: tt.avatarTextGap),
              Expanded(
                child: Text(
                  contributorLabel,
                  style: TenturaText.bodySmall(foreground),
                ),
              ),
            ],
          ),
        ],
        if (beacon.status != BeaconStatus.deleted) ...[
          SizedBox(height: tt.tightGap),
          Text(
            l10n.beaconOutcomeReadOnlyNote,
            style: TenturaText.bodySmall(foreground),
          ),
        ],
      ],
    );
    return completed
        ? TenturaTechCardStatic(
            surfaceOverride: tt.goodContainer,
            child: content,
          )
        : content;
  }
}

/// The Request description, with an inline fold when the preview overflows.
class BeaconHudEssenceSection extends StatefulWidget {
  const BeaconHudEssenceSection({
    required this.beacon,
    this.descriptionBody,
    super.key,
  });

  final Beacon beacon;

  /// Lets the showcase keep its selectable, link-aware description in the
  /// same About card as the insider view.
  final Widget? descriptionBody;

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
    return Semantics(
      container: true,
      label: l10n.beaconHudEssenceLabel,
      explicitChildNodes: true,
      child: TenturaTechCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            widget.descriptionBody ??
              LayoutBuilder(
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
          ],
        ),
      ),
    );
  }
}
