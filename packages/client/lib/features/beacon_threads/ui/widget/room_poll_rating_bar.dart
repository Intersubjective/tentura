import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/room_poll_data.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/widget/one_node_button.dart';

/// Shared range-poll scale for editing and results. Neither LinearPiActive
/// (indeterminate progress) nor the responsibility-line segment chips support
/// fractional results and separate actions on the same scale.
class RoomPollRatingBar extends StatelessWidget {
  const RoomPollRatingBar.editable({
    required this.variant,
    required this.selected,
    required ValueChanged<int?> this._onChanged,
    super.key,
  }) : _average = null,
       _ownScore = null;

  const RoomPollRatingBar.result({
    required this.variant,
    required this._average,
    required this._ownScore,
    super.key,
  }) : _onChanged = null,
       selected = null;

  final String variant;
  final int? selected;
  final double? _average;
  final int? _ownScore;
  final ValueChanged<int?>? _onChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final colors = Theme.of(context).colorScheme;
    final tokens = context.tt;
    final change = _onChanged;
    final fill = _average ?? selected?.toDouble() ?? 0;

    final track = Row(
      children: [
        for (var value = 1; value <= pollRatingMax; value++)
          Expanded(
            child: Builder(
              builder: (context) {
                final paint = Center(
                  child: Container(
                    height: tokens.iconSize,
                    foregroundDecoration: value == pollRatingMax
                        ? null
                        : BoxDecoration(
                            border: BorderDirectional(
                              end: BorderSide(color: colors.outlineVariant),
                            ),
                          ),
                    color: colors.surfaceContainerHighest,
                    child: Stack(
                      alignment: AlignmentDirectional.centerStart,
                      fit: StackFit.expand,
                      children: [
                        FractionallySizedBox(
                          alignment: AlignmentDirectional.centerStart,
                          widthFactor: (fill - (value - 1)).clamp(0.0, 1.0),
                          child: ColoredBox(color: colors.primary),
                        ),
                        if (_ownScore == value)
                          Center(
                            child: Container(
                              width: tokens.iconTextGap,
                              height: tokens.iconTextGap,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: colors.surface,
                                border: Border.all(color: colors.onSurface),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                );
                if (change == null) return paint;
                void tap() => change(selected == value ? null : value);
                return OneNodeButton(
                  enabled: true,
                  selected: selected == value,
                  label: l10n.beaconRoomPollRatingSegment(variant, value),
                  onTap: tap,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    excludeFromSemantics: true,
                    onTap: tap,
                    child: SizedBox(
                      height:
                          TenturaSpacing.interactiveMinConstraints.minHeight,
                      child: paint,
                    ),
                  ),
                );
              },
            ),
          ),
      ],
    );

    if (change == null) return SizedBox(height: tokens.iconSize, child: track);
    // Unlike Slider, these nodes only cover the bar, not the composer on web.
    // A horizontal recognizer lets the room's vertical scroll win its axis.
    // The bar is not an outside tap that should dismiss the composer keyboard.
    return TextFieldTapRegion(
      child: LayoutBuilder(
        builder: (context, constraints) {
          final rtl = Directionality.of(context) == TextDirection.rtl;
          void rateAt(Offset position) {
            final x = rtl ? constraints.maxWidth - position.dx : position.dx;
            final fraction = (x / constraints.maxWidth).clamp(0.0, 1.0);
            change(
              (fraction * pollRatingMax).floor().clamp(0, pollRatingMax - 1) +
                  1,
            );
          }

          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            excludeFromSemantics: true,
            dragStartBehavior: DragStartBehavior.down,
            onHorizontalDragStart: (details) => rateAt(details.localPosition),
            onHorizontalDragUpdate: (details) => rateAt(details.localPosition),
            child: track,
          );
        },
      ),
    );
  }
}
