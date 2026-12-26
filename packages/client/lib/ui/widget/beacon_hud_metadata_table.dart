import 'package:flutter/material.dart';

import 'package:tentura/ui/widget/beacon_hud_row_lead.dart';
import 'package:tentura/ui/widget/tentura_focus_semantics.dart';

/// One row in [BeaconHudMetadataTable]: lead icon metadata + body (+ optional trailing).
@immutable
class BeaconHudMetadataEntry {
  const BeaconHudMetadataEntry({
    required this.icon,
    required this.semanticsLabel,
    required this.body,
    this.onTap,
    this.trailing,
    this.semanticsValue,
    this.iconTooltip,
  });

  final IconData icon;
  final String semanticsLabel;
  final Widget body;
  final VoidCallback? onTap;
  final Widget? trailing;

  /// Combined label for tappable rows (a11y button on icon+body region).
  final String? semanticsValue;

  /// Names the row's icon on long-press / hover (#487: the NOW flag on a
  /// Requests card says "Next step"). Null shows no tooltip.
  final String? iconTooltip;
}

/// Resolves the width used for responsive metadata decisions (YOU collapse, etc.).
///
/// Prefer [BoxConstraints.maxWidth] from [LayoutBuilder]; fall back to window
/// width when the parent passes unbounded horizontal constraints.
double beaconHudMetadataRowWidth(
  BoxConstraints constraints,
  BuildContext context,
) {
  final width = constraints.maxWidth;
  if (width.isFinite && width > 0) {
    return width;
  }
  return MediaQuery.sizeOf(context).width;
}

/// Two-column metadata block: fixed icon column + expanded body.
///
/// Pass [buildEntries] so row visibility uses the same allocated width as layout.
class BeaconHudMetadataTable extends StatelessWidget {
  const BeaconHudMetadataTable({
    required this.buildEntries,
    this.header,
    this.topGap = 0,
    this.bottomGap = 0,
    this.startInset = 0,
    this.leadWidth = kBeaconHudRowLeadWidth,
    this.leadIconExtent,
    super.key,
  });

  final List<BeaconHudMetadataEntry> Function(double rowWidth) buildEntries;

  /// Optional logistics row and spacing above the non-empty group.
  final Widget? header;
  final double topGap;

  /// Spacing below a non-empty block.
  final double bottomGap;

  /// Insets the whole block from the card content start (title keyline).
  final double startInset;

  /// Width of the icon slot and the gap before the text.
  final double leadWidth;

  /// Width the icon is centered in. Defaults to the entire [leadWidth].
  final double? leadIconExtent;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final rowWidth = beaconHudMetadataRowWidth(constraints, context);
        final entries = buildEntries(rowWidth);
        if (entries.isEmpty && header == null) {
          return const SizedBox.shrink();
        }

        final scheme = Theme.of(context).colorScheme;
        return Padding(
          padding: EdgeInsets.only(top: topGap, bottom: bottomGap),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            spacing: kBeaconHudRowGap,
            children: [
              if (header != null)
                Padding(
                  padding: EdgeInsetsDirectional.only(start: startInset),
                  child: header,
                ),
              for (final entry in entries)
                Padding(
                  padding: EdgeInsetsDirectional.only(start: startInset),
                  child: _MetadataTableRow(
                    entry: entry,
                    iconColor: scheme.onSurfaceVariant,
                    leadWidth: leadWidth,
                    leadIconExtent: leadIconExtent ?? leadWidth,
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

class _MetadataTableRow extends StatelessWidget {
  const _MetadataTableRow({
    required this.entry,
    required this.iconColor,
    required this.leadWidth,
    required this.leadIconExtent,
  });

  final BeaconHudMetadataEntry entry;
  final double leadWidth;
  final double leadIconExtent;
  final Color iconColor;

  @override
  Widget build(BuildContext context) {
    final tooltip = entry.iconTooltip;
    final Widget icon = Icon(
      entry.icon,
      size: kBeaconHudRowIconSize,
      color: iconColor,
    );
    final iconColumn = SizedBox(
      width: leadWidth,
      child: Align(
        alignment: AlignmentDirectional.centerStart,
        child: SizedBox(
          width: leadIconExtent,
          child: Center(
            child: ExcludeSemantics(
              excluding: entry.onTap != null,
              child: Semantics(
                label: entry.semanticsLabel,
                child: tooltip == null || tooltip.isEmpty
                    ? icon
                    : Tooltip(message: tooltip, child: icon),
              ),
            ),
          ),
        ),
      ),
    );

    final bodyContent = Align(
      alignment: Alignment.centerLeft,
      child: ClipRect(
        clipBehavior: Clip.none,
        child: entry.body,
      ),
    );

    final trailing = entry.trailing;

    if (entry.onTap != null) {
      return Row(
        children: [
          Expanded(
            child: Material(
              color: Colors.transparent,
              // #415: the row names itself, so it carries the focus state.
              child: TenturaFocusSemantics(
                builder: (_, focused) => Semantics(
                  button: true,
                  label: entry.semanticsValue ?? entry.semanticsLabel,
                  focused: focused,
                  // Body Text/icons keep default semantics; exclude so the
                  // merged button label does not leave parentDataDirty on web.
                  child: ExcludeSemantics(
                    child: InkWell(
                      onTap: entry.onTap,
                      borderRadius: BorderRadius.circular(8),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(minHeight: 44),
                        child: Row(
                          children: [
                            iconColumn,
                            Expanded(child: bodyContent),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          if (trailing != null) trailing,
        ],
      );
    }

    return ClipRect(
      clipBehavior: Clip.none,
      child: Row(
        children: [
          iconColumn,
          Expanded(child: bodyContent),
          if (trailing != null) trailing,
        ],
      ),
    );
  }
}
