import 'package:flutter/material.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/features/graph/ui/widget/graph_legend_content.dart';
import 'package:tentura/features/graph/ui/widget/graph_legend_mode.dart';

Future<void> showTrustInfoSheet(BuildContext context) =>
    showTenturaAdaptiveSheet<void>(
      context: context,
      useRootNavigator: true,
      builder: (ctx) {
        final l10n = L10n.of(ctx)!;
        final tt = ctx.tt;
        return TenturaSheetBody(
          header: TenturaSheetHeader(title: l10n.trustInfoTitle),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                l10n.trustInfoBody,
                style: Theme.of(ctx).textTheme.bodyMedium,
              ),
              SizedBox(height: tt.sectionGap),
              const GraphLegendContent(
                mode: GraphLegendMode.constellation,
                showOtherSection: false,
              ),
            ],
          ),
        );
      },
    );
