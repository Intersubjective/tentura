import 'package:flutter/material.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/ui/l10n/l10n.dart';

/// Quiet guidance beside a populated list, without an illustration or CTA.
const peopleDetailHint = Builder(builder: _buildPeopleDetailHint);

Widget _buildPeopleDetailHint(BuildContext context) {
  final l10n = L10n.of(context)!;
  final tt = context.tt;
  return Center(
    child: DefaultTextStyle(
      style: TenturaText.bodySmall(tt.textMuted),
      textAlign: TextAlign.center,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(l10n.peopleDetailHintTitle),
          SizedBox(height: tt.tightGap),
          Text(l10n.peopleDetailHintBody),
        ],
      ),
    ),
  );
}
