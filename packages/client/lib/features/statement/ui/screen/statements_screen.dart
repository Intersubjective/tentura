import 'dart:async';

import 'package:flutter/material.dart';

import 'package:tentura/app/router/root_router.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/auth/ui/bloc/auth_cubit.dart';
import 'package:tentura/features/home/ui/widget/home_rail_frame.dart';
import 'package:tentura/ui/widget/auto_leading_with_fallback.dart';
import 'package:tentura/consts.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/util/ui_utils.dart';

import '../../domain/entity/statement.dart';
import '../bloc/statements_cubit.dart';
import '../widget/managed_statement_card.dart';
import '../widget/statement_composer_sheet.dart';

enum _StatementList { aboutMe, written }

/// Where the account edits, takes down and reports statements by and about it.
@RoutePage()
class StatementsScreen extends StatefulWidget implements AutoRouteWrapper {
  const StatementsScreen({super.key});

  @override
  Widget wrappedRoute(BuildContext context) =>
      BlocSelector<AuthCubit, AuthState, String>(
        bloc: GetIt.I<AuthCubit>(),
        selector: (state) => state.currentAccountId,
        // Keyed by account: nothing of the previous one outlives a switch.
        builder: (context, accountId) => accountId.isEmpty
            ? const SizedBox.shrink()
            : BlocProvider(
                key: ValueKey(accountId),
                create: (_) => StatementsCubit(accountId: accountId),
                child: this,
              ),
      );

  @override
  State<StatementsScreen> createState() => _StatementsScreenState();
}

class _StatementsScreenState extends State<StatementsScreen> {
  _StatementList _list = _StatementList.aboutMe;
  bool _isAsking = false;

  /// Runs [action] only after the person has agreed to it, with the exact
  /// [text] in front of them.
  Future<void> _takeDown({
    required String text,
    required String question,
    required String confirmLabel,
    required String doneMessage,
    required Future<StatementActionResult> Function() action,
  }) async {
    final l10n = L10n.of(context)!;
    _isAsking = true;
    final confirmed = await TenturaConfirmDialog.show(
      context: context,
      title: question,
      content: text,
      cancelLabel: l10n.buttonCancel,
      confirmLabel: confirmLabel,
      destructive: true,
    );
    _isAsking = false;
    if (confirmed != true || !mounted) return;
    await _act(
      action,
      doneMessage: doneMessage,
      failedMessage: l10n.statementsActionFailed,
    );
  }

  Future<void> _act(
    Future<StatementActionResult> Function() action, {
    required String doneMessage,
    required String failedMessage,
  }) async {
    final result = await action();
    if (!mounted) return;
    showSnackBar(
      context,
      isError: result != StatementActionResult.done,
      text: switch (result) {
        StatementActionResult.done => doneMessage,
        StatementActionResult.gone => L10n.of(context)!.statementsGone,
        StatementActionResult.failed => failedMessage,
      },
    );
  }

  /// Edit and Withdraw, for what the account wrote itself.
  List<ManagedStatementAction> _ownActions(
    OwnStatement statement, {
    Profile? subject,
  }) {
    final l10n = L10n.of(context)!;
    final cubit = context.read<StatementsCubit>();
    return [
      if (subject == null)
        (
          label: l10n.statementsEdit,
          onPressed: () =>
              showStatementComposer(context, subject: subject, base: statement),
        ),
      (
        label: l10n.statementsWithdraw,
        onPressed: () => _takeDown(
          text: statement.text,
          question: l10n.statementsWithdrawQuestion,
          confirmLabel: l10n.statementsWithdraw,
          doneMessage: l10n.statementsWithdrawn,
          action: () => cubit.withdraw(statement.statementId),
        ),
      ),
    ];
  }

  List<Widget> _aboutMe(StatementsAboutMe lists, {required bool enabled}) {
    final l10n = L10n.of(context)!;
    final cubit = context.read<StatementsCubit>();
    return [
      for (final statement in lists.self)
        ManagedStatementCard(
          text: statement.text,
          enabled: enabled,
          actions: _ownActions(statement),
        ),
      if (lists.others.isNotEmpty)
        TenturaSectionHeader(
          spacing: SectionSpacing.separated,
          label: l10n.statementsApproved,
        ),
      for (final (:statement, :author) in lists.others)
        ManagedStatementCard(
          person: author.shownName,
          text: statement.text,
          enabled: enabled,
          actions: [
            (
              label: l10n.statementsRemove,
              onPressed: () => _takeDown(
                text: statement.text,
                question: l10n.statementsRemoveQuestion,
                confirmLabel: l10n.statementsRemove,
                doneMessage: l10n.statementsRemoved,
                action: () => cubit.remove(statement.revisionId),
              ),
            ),
            (
              label: l10n.statementsReport,
              onPressed: () => _act(
                () => cubit.report(statement.revisionId),
                doneMessage: l10n.profileStatementReportSent,
                failedMessage: l10n.profileStatementReportFailed,
              ),
            ),
          ],
        ),
    ];
  }

  List<Widget> _written(List<WrittenStatement> rows, {required bool enabled}) {
    final l10n = L10n.of(context)!;
    return [
      for (final (:statement, :subject) in rows)
        // The same for a person who cannot be shown: only the name differs.
        if (subject ??
                Profile(
                  id: statement.subjectId,
                  displayName: l10n.statementsUnnamedPerson,
                )
            case final person)
          ManagedStatementCard.written(
            context,
            statement: statement,
            subject: person,
            enabled: enabled,
            actions: _ownActions(statement, subject: person),
          ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final tt = context.tt;
    return HomeRailFrame(
      selectedTab: HomeTab.me,
      child: Scaffold(
        appBar: TenturaTopBar.of(
          context,
          leading: const AutoLeadingWithFallback(fallbackPath: kPathSettings),
          title: Text(l10n.statementsTitle),
        ),
        body: BlocConsumer<StatementsCubit, StatementsState>(
          listenWhen: (previous, current) =>
              current.isAbandoned && !previous.isAbandoned,
          // An open composer closes itself.
          listener: (context, state) {
            if (_isAsking) Navigator.of(context).pop(false);
          },
          builder: (context, state) {
            final enabled = !state.isActing;
            final cards = switch (_list) {
              _StatementList.aboutMe => switch (state.aboutMe) {
                final lists? => _aboutMe(lists, enabled: enabled),
                null => null,
              },
              _StatementList.written => switch (state.written) {
                final rows? => _written(rows, enabled: enabled),
                null => null,
              },
            };
            return TenturaContentColumn(
              child: Column(
                children: [
                  TenturaUnderlineTabs(
                    tabs: [l10n.statementsAboutMe, l10n.statementsWritten],
                    selectedIndex: _list.index,
                    onChanged: (index) =>
                        setState(() => _list = _StatementList.values[index]),
                  ),
                  Expanded(
                    child: state.isLoading
                        ? const Center(child: TenturaCircularProgress())
                        : ListView(
                            key: ValueKey(_list),
                            padding: EdgeInsets.symmetric(
                              horizontal: tt.screenHPadding,
                              vertical: tt.sectionGap,
                            ),
                            children: [
                              if (cards == null)
                                TenturaNotice.card(
                                  icon: Icons.error_outline,
                                  message: l10n.statementsLoadFailed,
                                  actionLabel: l10n.myWorkRetry,
                                  onAction: context
                                      .read<StatementsCubit>()
                                      .retry,
                                )
                              else if (cards.isEmpty)
                                TenturaEmptyState(
                                  icon: Icons.format_quote_outlined,
                                  title: switch (_list) {
                                    _StatementList.aboutMe =>
                                      l10n.statementsAboutMeEmpty,
                                    _StatementList.written =>
                                      l10n.statementsWrittenEmpty,
                                  },
                                  inline: true,
                                )
                              else
                                for (final card in cards)
                                  Padding(
                                    padding: EdgeInsets.only(
                                      bottom: tt.cardGap,
                                    ),
                                    child: card,
                                  ),
                            ],
                          ),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}
