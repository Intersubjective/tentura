import 'package:flutter/material.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../domain/entity/statement.dart';
import '../bloc/statement_activity_cubit.dart';
import 'statement_report_action.dart';
import 'statement_review_steps.dart';

/// The name for [person], whose profile may be out of reach.
String statementPersonName(L10n l10n, Profile? person) =>
    person?.shownName ?? l10n.statementsUnnamedPerson;

/// Shows what [cubit] has open, until it is closed on either side.
Future<void> showStatementActivitySheet(
  BuildContext context,
  StatementActivityCubit cubit,
) => showTenturaAdaptiveSheet<void>(
  context: context,
  // Above the navigation bar: another tab must not hide an open note.
  useRootNavigator: true,
  builder: (_) => BlocProvider.value(
    value: cubit,
    child: const _StatementActivitySheet(),
  ),
);

/// Closes itself, and shows nothing more, once the cubit drops what is open.
class _StatementActivitySheet extends StatelessWidget {
  const _StatementActivitySheet();

  @override
  Widget build(BuildContext context) =>
      BlocConsumer<StatementActivityCubit, StatementActivityState>(
        listenWhen: (previous, current) =>
            previous.opened != null && current.opened == null,
        listener: (context, _) {
          final route = ModalRoute.of(context);
          if (route != null && route.isActive) {
            Navigator.of(context)
              // The question whether to discard a note goes as well, but not
              // a page opened from here.
              ..popUntil((other) => other == route || other is PageRoute)
              ..removeRoute(route);
          }
        },
        builder: (context, state) => switch (state.opened) {
          null => const SizedBox.shrink(),
          OpenedStatementReview(:final notice, :final person, :final review) =>
            StatementReviewSteps(
              // Another wording starts from the top of the full review.
              key: ValueKey(notice),
              author: statementPersonName(L10n.of(context)!, person),
              review: review,
            ),
          OpenedStatementResponse(:final person, :final response) => _response(
            context,
            person,
            response,
            state.report,
          ),
        },
      );

  Widget _response(
    BuildContext context,
    Profile? subject,
    StatementResponse response,
    StatementReportStatus report,
  ) {
    final l10n = L10n.of(context)!;
    final tt = context.tt;
    return TenturaSheetBody(
      header: TenturaSheetHeader(
        title: l10n.statementResponseTitle(statementPersonName(l10n, subject)),
        subtitle: response.note.isEmpty
            ? (response.decision == StatementDecision.approved
                  ? l10n.statementsAccepted
                  : l10n.statementsDeclined)
            : response.decision == StatementDecision.approved
            ? l10n.statementResponseApproved
            : l10n.statementResponseDeclined,
      ),
      footerMode: TenturaSheetFooterMode.scrolling,
      footer: TenturaSheetActions(
        primaryLabel: l10n.buttonClose,
        onPrimary: () => Navigator.maybePop(context),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: tt.rowGap,
        children: [
          if (response.note.isNotEmpty)
            Text(response.note, style: TenturaText.body(tt.text)),
          Text(
            l10n.statementResponseWritten,
            style: TenturaText.titleSmall(tt.text),
          ),
          Text(response.text, style: TenturaText.body(tt.text)),
          if (response.note.isNotEmpty)
            StatementReportAction(
              label: l10n.statementResponseReport,
              status: report,
              onReport: context.read<StatementActivityCubit>().report,
            ),
        ],
      ),
    );
  }
}
