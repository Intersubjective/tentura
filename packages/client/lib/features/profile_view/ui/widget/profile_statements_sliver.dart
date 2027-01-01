import 'dart:async';

import 'package:flutter/material.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/statement/ui/widget/managed_statement_card.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/widget/linear_pi_active.dart';

import '../bloc/profile_statements_cubit.dart';
import '../bloc/profile_view_cubit.dart';
import 'statement_detail_sheet.dart';

/// What people wrote about the subject, each quote with its author.
///
/// The viewer's own statements are split into what they wrote themselves and
/// what others say; that layout needs no [ProfileViewCubit].
class ProfileStatementsSliver extends StatelessWidget {
  const ProfileStatementsSliver({
    required this.viewerId,
    this.actions = const [],
    this.detailAction,
    super.key,
  });

  final String viewerId;

  /// Shown once below the statements, also when there are none.
  final List<Widget> actions;

  /// Shown in the detail of a statement.
  final Widget? detailAction;

  @override
  Widget build(BuildContext context) => SliverToBoxAdapter(
    child: TenturaAnimatedHeight(
      child: BlocBuilder<ProfileStatementsCubit, ProfileStatementsState>(
        builder: (context, state) {
          final l10n = L10n.of(context)!;
          final cubit = context.read<ProfileStatementsCubit>();
          final sections = <Widget>[];
          final ownIds = state.written.map((s) => s.statementId).toSet();
          // ownList keeps the historical approval even after removal. Only a
          // successful, current profile read can say what is still published.
          final visibleRevisions = state.hasError || state.isLoading
              ? null
              : state.statements.map((row) => row.statement.revisionId).toSet();
          final published = state.statements
              .where((row) => !ownIds.contains(row.statement.statementId))
              .toList();
          if (state.written.isNotEmpty && viewerId != cubit.subjectId) {
            final subject = context.select<ProfileViewCubit, Profile>(
              (c) => c.state.profile,
            );
            for (final statement in state.written) {
              sections.add(
                ManagedStatementCard.written(
                  context,
                  statement: statement,
                  subject: subject,
                  enabled: true,
                  onProfile: true,
                  published: visibleRevisions?.contains(statement.revisionId),
                ),
              );
            }
          }
          if (state.hasError) {
            sections.add(
              TenturaNotice.card(
                icon: Icons.error_outline,
                message: l10n.profileStatementsLoadFailed,
                actionLabel: l10n.myWorkRetry,
                onAction: cubit.fetch,
              ),
            );
          } else if (published.isEmpty) {
            if (state.isLoading) sections.add(const LinearPiActive());
          } else if (state.statements.first.statement.subjectId == viewerId) {
            for (final (title, self) in [
              (l10n.profileStatementsOwnTitle, true),
              (l10n.profileStatementsOthersTitle, false),
            ]) {
              final rows = [
                for (final row in state.statements)
                  if (row.statement.isSelfDescription == self) row,
              ];
              if (rows.isNotEmpty) sections.add(_card(title, rows));
            }
          } else {
            final subjectName = context.select<ProfileViewCubit, String>(
              (cubit) => cubit.state.profile.shownName,
            );
            sections.add(
              _card(
                l10n.profileStatementsTitle(subjectName),
                published,
              ),
            );
          }
          sections.addAll(actions);
          if (sections.isEmpty) {
            return const SizedBox.shrink();
          }
          return Padding(
            padding: EdgeInsets.symmetric(
              horizontal: context.tt.screenHPadding,
              vertical: context.tt.sectionGap / 2,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: context.tt.rowGap,
              children: sections,
            ),
          );
        },
      ),
    ),
  );

  Widget _card(String title, List<AttributedStatement> rows) => _StatementsCard(
    title: title,
    statements: rows,
    viewerId: viewerId,
    detailAction: detailAction,
  );
}

/// Composes [TenturaTechCardStatic]. The existing quote widgets (attention
/// card, offer and forward notes) cut long text and carry no author, while a
/// statement is always shown in full and attributed.
class _StatementsCard extends StatelessWidget {
  const _StatementsCard({
    required this.title,
    required this.statements,
    required this.viewerId,
    required this.detailAction,
  });

  final String title;
  final List<AttributedStatement> statements;
  final String viewerId;
  final Widget? detailAction;

  @override
  Widget build(BuildContext context) {
    final tt = context.tt;
    return TenturaTechCardStatic(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: TenturaText.titleSmall(tt.text)),
          for (final (:statement, :author) in statements) ...[
            SizedBox(height: tt.rowGap),
            Semantics(
              container: true,
              button: true,
              child: InkWell(
                onTap: () => unawaited(
                  showStatementDetailSheet(
                    context,
                    revisionId: statement.revisionId,
                    viewerId: viewerId,
                    action: detailAction,
                  ),
                ),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(
                    minHeight: kMinInteractiveDimension,
                  ),
                  child: Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: Text(
                      statement.text,
                      style: TenturaText.body(tt.text),
                    ),
                  ),
                ),
              ),
            ),
            if (statement.isSelfDescription || author.id == viewerId)
              Text(
                statement.isSelfDescription
                    ? statementSelfLabel(L10n.of(context)!, author, viewerId)
                    : L10n.of(context)!.statementByViewer,
                style: TenturaText.meta(tt.textMuted),
              )
            else
              TenturaTextAction(
                label: author.shownName,
                tone: TenturaTone.emphasis,
                flushStart: true,
                inActionRow: true,
                onPressed: () =>
                    context.read<ScreenCubit>().showProfile(author.id),
              ),
            if (statement.request case final request?)
              TenturaTextAction(
                label: request.title,
                icon: Icon(Icons.link, size: tt.iconSize),
                flushStart: true,
                inActionRow: true,
                onPressed: () =>
                    context.read<ScreenCubit>().showBeacon(request.id),
              ),
          ],
        ],
      ),
    );
  }
}
