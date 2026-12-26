import 'package:flutter/material.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/widget/linear_pi_active.dart';

import '../bloc/profile_statements_cubit.dart';
import '../bloc/profile_view_cubit.dart';

/// What people wrote about this person, each quote with its author.
class ProfileStatementsSliver extends StatelessWidget {
  const ProfileStatementsSliver({super.key});

  @override
  Widget build(BuildContext context) =>
      BlocBuilder<ProfileStatementsCubit, ProfileStatementsState>(
        builder: (context, state) {
          final Widget content;
          if (state.hasError) {
            final l10n = L10n.of(context)!;
            content = TenturaNotice.card(
              icon: Icons.error_outline,
              message: l10n.profileStatementsLoadFailed,
              actionLabel: l10n.myWorkRetry,
              onAction: context.read<ProfileStatementsCubit>().fetch,
            );
          } else if (state.statements.isNotEmpty) {
            content = _StatementsCard(statements: state.statements);
          } else if (state.isLoading) {
            content = const LinearPiActive();
          } else {
            return const SliverToBoxAdapter(child: SizedBox.shrink());
          }
          return SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: context.tt.screenHPadding,
                vertical: context.tt.sectionGap / 2,
              ),
              child: content,
            ),
          );
        },
      );
}

/// Composes [TenturaTechCardStatic]. The existing quote widgets (attention
/// card, offer and forward notes) cut long text and carry no author, while a
/// statement is always shown in full and attributed.
class _StatementsCard extends StatelessWidget {
  const _StatementsCard({required this.statements});

  final List<AttributedStatement> statements;

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final tt = context.tt;
    final subjectName = context.select<ProfileViewCubit, String>(
      (cubit) => cubit.state.profile.shownName,
    );
    return TenturaTechCardStatic(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            l10n.profileStatementsTitle(subjectName),
            style: TenturaText.titleSmall(tt.text),
          ),
          for (final (:statement, :author) in statements) ...[
            SizedBox(height: tt.rowGap),
            Text(statement.text, style: TenturaText.body(tt.text)),
            SizedBox(height: tt.tightGap),
            Text(
              statement.isSelfDescription
                  ? l10n.profileStatementSelfDescription(author.shownName)
                  : author.shownName,
              style: TenturaText.meta(tt.textMuted),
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
