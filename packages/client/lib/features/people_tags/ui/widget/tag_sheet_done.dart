import 'package:flutter/material.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/ui/l10n/l10n.dart';

/// Pinned footer of the tag membership sheets, a [TenturaSheetActions] without
/// Cancel: every way of closing them applies the ticks.
class TagSheetDone extends StatelessWidget {
  const TagSheetDone({super.key});

  @override
  Widget build(BuildContext context) {
    final tt = context.tt;
    return Padding(
      padding: EdgeInsets.symmetric(
        horizontal: tt.screenHPadding,
        vertical: tt.rowGap,
      ),
      child: TenturaSheetActions(
        primaryLabel: L10n.of(context)!.peopleTagsFilterDone,
        onPrimary: () => Navigator.of(context).maybePop(),
      ),
    );
  }
}
