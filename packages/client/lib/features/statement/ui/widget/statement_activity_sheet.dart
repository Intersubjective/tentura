import 'package:flutter/material.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../domain/entity/statement.dart';
import '../bloc/statement_activity_cubit.dart';
import 'statement_report_action.dart';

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
            Navigator.of(context).removeRoute(route);
          }
        },
        builder: (context, state) => switch (state.opened) {
          null => const SizedBox.shrink(),
          OpenedStatementReview(:final person, :final review) => _review(
            context,
            person,
            review,
          ),
          OpenedStatementResponse(:final person, :final response) => _response(
            context,
            person,
            response,
            state.report,
          ),
        },
      );

  /// To read only: the decision is not taken here yet.
  Widget _review(
    BuildContext context,
    Profile? author,
    StatementReview review,
  ) {
    final l10n = L10n.of(context)!;
    return TenturaSheetBody(
      header: TenturaSheetHeader(
        title: statementPersonName(l10n, author),
        subtitle: l10n.activityStatementWroteAboutYou,
      ),
      child: Text(review.text, style: TenturaText.body(context.tt.text)),
    );
  }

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
        subtitle: response.decision == StatementDecision.approved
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
          Text(response.note, style: TenturaText.body(tt.text)),
          Text(
            l10n.statementResponseWritten,
            style: TenturaText.titleSmall(tt.text),
          ),
          Text(response.text, style: TenturaText.body(tt.text)),
          StatementReportAction(
            label: l10n.statementResponseReport,
            status: report,
            onReport: context.read<StatementActivityCubit>().reportNote,
          ),
        ],
      ),
    );
  }
}
