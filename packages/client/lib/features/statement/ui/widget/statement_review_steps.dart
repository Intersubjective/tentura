import 'dart:async';

import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/navigation/app_navigator.dart';

import '../../domain/entity/statement.dart';
import '../../domain/statement_exception.dart';
import '../bloc/statement_activity_cubit.dart';
import 'statement_report_action.dart';
import 'statement_request_link.dart';

enum _Step { review, note, approve, decline }

/// The review of one wording in the Activity sheet: all of it with both
/// decisions, the editor of the optional note to [author], and the question
/// before a decision is sent together with that note.
///
/// `ManagedStatementCard` is a card in a list with actions of equal weight;
/// this fills a sheet and leads through steps.
class StatementReviewSteps extends StatefulWidget {
  const StatementReviewSteps({
    required this.author,
    required this.review,
    super.key,
  });

  final String author;
  final StatementReview review;

  @override
  State<StatementReviewSteps> createState() => _StatementReviewStepsState();
}

class _StatementReviewStepsState extends State<StatementReviewSteps> {
  final _title = FocusNode(debugLabel: 'Review title', skipTraversal: true);
  final _noteEntry = FocusNode(debugLabel: 'Note entry');
  final _noteField = FocusNode(debugLabel: 'Note field');
  final _noteText = TextEditingController();
  var _step = _Step.review;

  StatementActivityCubit get _cubit => context.read<StatementActivityCubit>();

  @override
  void initState() {
    super.initState();
    if (_cubit.state.decision == StatementDecisionStatus.changed) {
      _focusNext(_title);
    }
  }

  @override
  void dispose() {
    _title.dispose();
    _noteEntry.dispose();
    _noteField.dispose();
    _noteText.dispose();
    super.dispose();
  }

  /// The control that had the focus leaves with its step.
  void _focusNext(FocusNode node) =>
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) node.requestFocus();
      });

  void _show(_Step step) {
    _cubit.clearFailure();
    setState(() => _step = step);
    _focusNext(switch (step) {
      _Step.review => _noteEntry,
      _Step.note => _noteField,
      _Step.approve || _Step.decline => _title,
    });
  }

  void _editNote() {
    _noteText.text = _cubit.state.note;
    _show(_Step.note);
  }

  void _keepNote() {
    _cubit.setNote(_noteText.text);
    _show(_Step.review);
  }

  /// Without a note there is nothing to confirm.
  void _choose(StatementDecision decision, _Step confirmation) =>
      _cubit.state.hasNote
      ? _show(confirmation)
      : unawaited(_cubit.decide(decision));

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final state = context.watch<StatementActivityCubit>().state;
    final header = TenturaSheetHeader(
      title: _step == _Step.review
          ? l10n.statementReviewTitle
          : l10n.statementReviewNoteTitle(widget.author),
      titleFocusNode: _title,
      // The other steps lead back to the review.
      showClose: _step == _Step.review,
      closeEnabled: !state.isDeciding,
    );
    final content = TenturaSheetBody(
      // Each step starts at its top.
      key: ValueKey(_step),
      header: _step == _Step.note ? null : header,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: context.tt.rowGap,
        children: switch (_step) {
          _Step.review => _reviewStep(l10n, state),
          _Step.note => [header, ..._noteStep(l10n)],
          _Step.approve => _confirmStep(
            l10n,
            state,
            decision: StatementDecision.approved,
            effect: l10n.statementReviewApproveEffect,
            action: l10n.statementReviewApproveWithNote,
          ),
          _Step.decline => _confirmStep(
            l10n,
            state,
            decision: StatementDecision.declined,
            effect: l10n.statementReviewDeclineEffect,
            action: l10n.statementReviewDeclineWithNote,
          ),
        },
      ),
    );
    if (_step == _Step.review) {
      return TenturaSheetDismissGuard(
        isDirty: state.hasNote,
        // A decision on its way can no longer be taken back.
        canDismiss: !state.isDeciding,
        child: content,
      );
    }
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop || state.isDeciding) return;
        // Leaving the editor this way must not lose what was typed.
        _step == _Step.note ? _keepNote() : _show(_Step.review);
      },
      child: content,
    );
  }

  /// Who wrote it, and every word of it.
  Widget _statement(L10n l10n) {
    final tt = context.tt;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: tt.tightGap,
      children: [
        Text(widget.author, style: TenturaText.titleSmall(tt.text)),
        Text(
          l10n.activityStatementWroteAboutYou,
          style: TenturaText.meta(tt.textMuted),
        ),
        Text(widget.review.text, style: TenturaText.body(tt.text)),
      ],
    );
  }

  Widget _hint(String text) =>
      Text(text, style: TenturaText.bodySmall(context.tt.textMuted));

  Widget _error(String message) => Semantics(
    liveRegion: true,
    child: TenturaNotice(icon: Icons.error_outline, message: message),
  );

  List<Widget> _reviewStep(L10n l10n, StatementActivityState state) {
    final tt = context.tt;
    final isDeciding = state.isDeciding;
    return [
      if (state.decision == StatementDecisionStatus.changed)
        _error(
          const StatementRevisionStaleException().toL10n(l10n.localeName),
        ),
      _statement(l10n),
      if (widget.review.request case final request?)
        StatementRequestLink(
          request: request,
          onOpen: () =>
              unawaited(GetIt.I<AppNavigator>().openBeacon(request.id)),
        ),
      _hint(l10n.statementReviewAudience),
      TenturaListRow(
        inset: TenturaListRowInset.none,
        focusNode: _noteEntry,
        title: Text(
          state.hasNote
              ? l10n.statementReviewEditNote(widget.author)
              : l10n.statementReviewAddNote(widget.author),
        ),
        subtitle: state.hasNote
            ? Text(state.note, style: TenturaText.body(tt.text))
            : null,
        trailing: Icon(
          state.hasNote ? Icons.edit_outlined : Icons.add,
          size: tt.iconSize,
        ),
        onTap: isDeciding ? null : _editNote,
      ),
      if (state.decision == StatementDecisionStatus.failed)
        _error(l10n.statementReviewFailed),
      TenturaSheetActions(
        stackLargeText: true,
        primaryLabel: l10n.statementReviewApprove,
        onPrimary: isDeciding
            ? null
            : () => _choose(StatementDecision.approved, _Step.approve),
        cancelLabel: l10n.statementReviewDecline,
        onCancel: isDeciding
            ? null
            : () => _choose(StatementDecision.declined, _Step.decline),
      ),
      StatementReportAction(
        label: l10n.statementsReport,
        status: state.report,
        onReport: () => unawaited(_cubit.report()),
      ),
    ];
  }

  List<Widget> _noteStep(L10n l10n) => [
    TextFormField(
      controller: _noteText,
      focusNode: _noteField,
      minLines: 3,
      maxLines: 6,
      textCapitalization: TextCapitalization.sentences,
      decoration: tenturaFormFieldDecoration(
        context,
        labelText: l10n.statementReviewNoteField,
        alignLabelWithHint: true,
      ),
      style: tenturaFormFieldTextStyle(context),
    ),
    _hint(l10n.statementReviewNoteAudience(widget.author)),
    TenturaSheetActions(
      stackLargeText: true,
      primaryLabel: l10n.statementReviewNoteDone,
      onPrimary: _keepNote,
      cancelLabel: l10n.buttonCancel,
      onCancel: () => _show(_Step.review),
    ),
  ];

  List<Widget> _confirmStep(
    L10n l10n,
    StatementActivityState state, {
    required StatementDecision decision,
    required String effect,
    required String action,
  }) {
    final tt = context.tt;
    return [
      _statement(l10n),
      _hint(effect),
      Text(
        l10n.statementReviewNoteField,
        style: TenturaText.titleSmall(tt.text),
      ),
      Text(state.note, style: TenturaText.body(tt.text)),
      _hint(l10n.statementReviewNoteAudience(widget.author)),
      if (state.decision == StatementDecisionStatus.failed)
        _error(l10n.statementReviewFailed),
      TenturaSheetActions(
        stackLargeText: true,
        primaryLabel: action,
        onPrimary: state.isDeciding
            ? null
            : () => unawaited(_cubit.decide(decision)),
        cancelLabel: l10n.buttonBack,
        onCancel: state.isDeciding ? null : () => _show(_Step.review),
      ),
    ];
  }
}
