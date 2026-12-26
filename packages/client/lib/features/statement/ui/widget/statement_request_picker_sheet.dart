import 'dart:async';

import 'package:flutter/material.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/widget/linear_pi_active.dart';

import '../../domain/entity/statement.dart';
import '../bloc/statement_shared_requests_cubit.dart';

/// The choice made in the picker; a null `request` is "without a link".
typedef StatementRequestChoice = ({StatementRequest? request});

/// Lets the author link one Request shared with [subject]. Null when closed
/// without a choice.
Future<StatementRequestChoice?> showStatementRequestPicker(
  BuildContext context, {
  required Profile subject,
}) => showTenturaAdaptiveSheet<StatementRequestChoice>(
  context: context,
  useBottomSafeArea: true,
  builder: (_) => BlocProvider(
    create: (_) => StatementSharedRequestsCubit(subjectId: subject.id),
    child: _StatementRequestPicker(subject: subject),
  ),
);

class _StatementRequestPicker extends StatelessWidget {
  const _StatementRequestPicker({required this.subject});

  final Profile subject;

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final tt = context.tt;
    final cubit = context.read<StatementSharedRequestsCubit>();
    final state = context.watch<StatementSharedRequestsCubit>().state;
    final requests = state.requests;
    void choose(StatementRequest? request) =>
        Navigator.pop<StatementRequestChoice>(context, (request: request));
    return TenturaSheetBody(
      header: TenturaSheetHeader(title: l10n.profileStatementRelatedRequests),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: tt.rowGap,
        children: [
          if (state.isLoading)
            const LinearPiActive()
          else if (requests == null)
            TenturaNotice(
              icon: Icons.error_outline,
              message: l10n.statementRequestPickerFailed,
              actionLabel: l10n.myWorkRetry,
              onAction: () => unawaited(cubit.fetch()),
            )
          else if (requests.isEmpty)
            TenturaNotice(
              message: l10n.statementRequestPickerEmpty(subject.shownName),
            )
          else ...[
            Text(
              l10n.statementRequestPickerHint,
              style: TenturaText.bodySmall(tt.textMuted),
            ),
            for (final request in requests)
              TenturaListRow(
                inset: TenturaListRowInset.none,
                title: Text(request.title),
                onTap: () => choose(request),
              ),
          ],
          TenturaTextAction(
            label: l10n.statementRequestPickerNoLink,
            flushStart: true,
            inActionRow: true,
            onPressed: () => choose(null),
          ),
        ],
      ),
    );
  }
}
