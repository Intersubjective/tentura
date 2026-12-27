import 'package:flutter/material.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/profile_view/ui/bloc/statement_detail_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';

/// Reports what a sheet shows, and says how that went.
///
/// Moved out of the statement sheet of a profile for the sheet of a response;
/// it only puts [TenturaTextAction] and [TenturaNotice] together.
class StatementReportAction extends StatelessWidget {
  const StatementReportAction({
    required this.label,
    required this.status,
    required this.onReport,
    super.key,
  });

  final String label;
  final StatementReportStatus status;
  final VoidCallback onReport;

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    if (status == StatementReportStatus.sent) {
      return TenturaNotice(message: l10n.profileStatementReportSent);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: context.tt.rowGap,
      children: [
        if (status == StatementReportStatus.failed)
          TenturaNotice(
            icon: Icons.error_outline,
            message: l10n.profileStatementReportFailed,
          ),
        TenturaTextAction(
          label: label,
          tone: TenturaTone.neutral,
          flushStart: true,
          inActionRow: true,
          onPressed: status == StatementReportStatus.sending ? null : onReport,
        ),
      ],
    );
  }
}
