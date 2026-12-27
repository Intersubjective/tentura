import 'package:flutter/material.dart';
import 'package:tentura_root/domain/plan/plan.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../util/plan_presenter.dart';

/// The changes of a plan revision, one row each: the mark («+», «–», «~») in
/// its own column, so long steps wrap under their own text.
class PlanChangeLines extends StatelessWidget {
  const PlanChangeLines({
    required this.changes,
    required this.nameOf,
    required this.color,
    this.maxLines,
    super.key,
  });

  final List<PlanChange> changes;
  final String Function(String? userId) nameOf;
  final Color color;

  /// Per change; null shows it whole.
  final int? maxLines;

  @override
  Widget build(BuildContext context) {
    final tt = context.tt;
    final style = TenturaText.bodySmall(color);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      spacing: tt.tightGap,
      children: [
        for (final line in planChangeLines(
          changes: changes,
          nameOf: nameOf,
          l10n: L10n.of(context)!,
        ))
          MergeSemantics(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ConstrainedBox(
                  constraints: BoxConstraints(minWidth: tt.cardGap),
                  child: Text(line.mark, style: style),
                ),
                SizedBox(width: tt.tightGap),
                Flexible(
                  child: Text(
                    line.text,
                    style: style,
                    maxLines: maxLines,
                    overflow: maxLines == null ? null : TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}
