import 'dart:async';

import 'package:collection/collection.dart';
import 'package:flutter/material.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/widget/linear_pi_active.dart';

import '../bloc/profile_statements_cubit.dart';
import '../bloc/statement_detail_cubit.dart';

/// How a self-description is attributed: to "me" for its author.
String statementSelfLabel(L10n l10n, Profile author, String viewerId) =>
    author.id == viewerId
    ? l10n.profileStatementAboutMe
    : l10n.profileStatementSelfDescription(author.shownName);

/// Shows one statement of the list in [context].
Future<void> showStatementDetailSheet(
  BuildContext context, {
  required String revisionId,
  required String viewerId,
  Widget? action,
}) {
  final list = context.read<ProfileStatementsCubit>();
  final screen = context.read<ScreenCubit>();
  return showTenturaAdaptiveSheet<void>(
    context: context,
    builder: (_) => MultiBlocProvider(
      providers: [
        BlocProvider.value(value: list),
        BlocProvider.value(value: screen),
        BlocProvider(
          create: (_) => StatementDetailCubit(
            revisionId: revisionId,
            subjectId: list.subjectId,
            onRefused: () {
              if (!list.isClosed) unawaited(list.fetch(showLoading: false));
            },
          ),
        ),
      ],
      child: _StatementDetail(
        revisionId: revisionId,
        viewerId: viewerId,
        action: action,
      ),
    ),
  );
}

class _StatementDetail extends StatelessWidget {
  const _StatementDetail({
    required this.revisionId,
    required this.viewerId,
    required this.action,
  });

  final String revisionId;
  final String viewerId;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    // The list is re-read whenever access may have changed, so a statement
    // that left it is no longer shown here either.
    final row = context.select<ProfileStatementsCubit, AttributedStatement?>(
      (cubit) => cubit.state.statements.firstWhereOrNull(
        (row) => row.statement.revisionId == revisionId,
      ),
    );
    final state = context.watch<StatementDetailCubit>().state;
    final statement = state.statement;
    return TenturaSheetBody(
      header: TenturaSheetHeader(title: l10n.profileStatementDetailTitle),
      child: row != null && state.isLoading
          ? const LinearPiActive()
          : row == null || statement == null
          ? TenturaNotice(message: l10n.profileStatementUnavailable)
          : _content(context, row, statement.text, state),
    );
  }

  Widget _content(
    BuildContext context,
    AttributedStatement row,
    String text,
    StatementDetailState state,
  ) {
    final l10n = L10n.of(context)!;
    final tt = context.tt;
    final author = row.author;
    final selfDescription = row.statement.isSelfDescription;
    // Either read may have hidden the link since the other one.
    final request = row.statement.request == null
        ? null
        : state.statement?.request;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: tt.rowGap,
      children: [
        Text(text, style: TenturaText.body(tt.text)),
        Text(
          selfDescription
              ? statementSelfLabel(l10n, author, viewerId)
              : author.shownName,
          style: TenturaText.meta(tt.textMuted),
        ),
        if (!selfDescription && author.id != viewerId)
          TenturaTextAction(
            label: l10n.profileStatementViewProfile(author.shownName),
            flushStart: true,
            inActionRow: true,
            onPressed: () => context.read<ScreenCubit>().showProfile(author.id),
          ),
        if (request != null) ...[
          Text(
            l10n.profileStatementRelatedRequests,
            style: TenturaText.titleSmall(tt.text),
          ),
          TenturaTextAction(
            label: request.title,
            icon: Icon(Icons.link, size: tt.iconSize),
            flushStart: true,
            inActionRow: true,
            onPressed: () => context.read<ScreenCubit>().showBeacon(request.id),
          ),
        ],
        if (author.id != viewerId) ...[
          if (state.report == StatementReportStatus.sent)
            TenturaNotice(message: l10n.profileStatementReportSent)
          else ...[
            if (state.report == StatementReportStatus.failed)
              TenturaNotice(
                icon: Icons.error_outline,
                message: l10n.profileStatementReportFailed,
              ),
            TenturaTextAction(
              label: l10n.profileStatementReport,
              tone: TenturaTone.neutral,
              flushStart: true,
              inActionRow: true,
              onPressed: state.report == StatementReportStatus.sending
                  ? null
                  : context.read<StatementDetailCubit>().report,
            ),
          ],
        ],
        ?action,
      ],
    );
  }
}
