import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/room_poll_data.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/widget/one_node_button.dart';

/// The bar of a poll option. [RoomPollRatingBar.editable] is the range poll's
/// scale of numbered segments, each a separate action, which no progress
/// indicator offers. [RoomPollRatingBar.result] is the result bar of every poll
/// type, growing from empty when it first appears.
class RoomPollRatingBar extends StatelessWidget {
  const RoomPollRatingBar.editable({
    required this.variant,
    required this.selected,
    required ValueChanged<int?> this._onChanged,
    super.key,
  }) : _fraction = 0,
       _isOwn = false;

  const RoomPollRatingBar.result({
    required this._fraction,
    required this._isOwn,
    super.key,
  }) : _onChanged = null,
       variant = '',
       selected = null;

  static const _kResultBarHeight = 6.0;

  final String variant;
  final int? selected;
  final double _fraction;
  final bool _isOwn;
  final ValueChanged<int?>? _onChanged;

  @override
  Widget build(BuildContext context) => switch (_onChanged) {
    final change? => _buildScale(context, change),
    null => _buildResult(context),
  };

  Widget _buildResult(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return TweenAnimationBuilder<double>(
      tween: Tween(
        begin: MediaQuery.disableAnimationsOf(context) ? _fraction : 0,
        end: _fraction,
      ),
      duration: Durations.medium2,
      curve: Curves.easeOut,
      builder: (context, value, _) => LinearProgressIndicator(
        value: value,
        minHeight: _kResultBarHeight,
        borderRadius: BorderRadius.circular(TenturaRadii.accentBar),
        backgroundColor: colors.surfaceContainerHighest,
        color: _isOwn ? colors.primary : colors.secondary,
      ),
    );
  }

  Widget _buildScale(BuildContext context, ValueChanged<int?> change) {
    final l10n = L10n.of(context)!;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final tokens = context.tt;
    final fill = selected ?? 0;

    final track = Row(
      children: [
        for (var value = 1; value <= pollRatingMax; value++)
          Expanded(
            child: Builder(
              builder: (context) {
                final paint = Center(
                  child: Container(
                    height: tokens.iconSize,
                    alignment: Alignment.center,
                    foregroundDecoration: value == pollRatingMax
                        ? null
                        : BoxDecoration(
                            border: BorderDirectional(
                              end: BorderSide(color: colors.outlineVariant),
                            ),
                          ),
                    color: value <= fill
                        ? colors.primary
                        : colors.surfaceContainerHighest,
                    child: Text(
                      '$value',
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: value <= fill
                            ? colors.onPrimary
                            : colors.onSurface,
                      ),
                    ),
                  ),
                );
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
