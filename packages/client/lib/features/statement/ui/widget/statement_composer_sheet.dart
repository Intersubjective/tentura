import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura_root/consts.dart';

import '../../domain/entity/statement.dart';
import '../bloc/statement_composer_cubit.dart';
import 'statement_request_picker_sheet.dart';

/// Lets the signed-in account write a statement about [subject] or, without
/// one, about itself. Whether the server accepted it.
Future<bool> showStatementComposer(
  BuildContext context, {
  Profile? subject,
}) async =>
    await showTenturaAdaptiveSheet<bool>(
      context: context,
      useBottomSafeArea: true,
      builder: (_) => BlocProvider(
        create: (_) => StatementComposerCubit(subjectId: subject?.id),
        child: _StatementComposer(subject: subject),
      ),
    ) ??
    false;

class _StatementComposer extends StatelessWidget {
  const _StatementComposer({required this.subject});

  final Profile? subject;

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final tt = context.tt;
    final cubit = context.read<StatementComposerCubit>();
    final subject = this.subject;
    return BlocConsumer<StatementComposerCubit, StatementComposerState>(
      listenWhen: (previous, current) => previous.stage != current.stage,
      listener: (context, state) {
        final sent = state.stage == StatementComposerStage.sent;
        if (!sent && state.stage != StatementComposerStage.abandoned) return;
        final route = ModalRoute.of(context);
        // The picker or the discard question may still be open above.
        Navigator.of(context)
          ..popUntil((other) => other == route)
          ..pop(sent);
      },
      builder: (context, state) {
        final error = switch (state.stage) {
          StatementComposerStage.failed => l10n.statementComposerFailed,
          StatementComposerStage.linkRefused =>
            l10n.statementComposerLinkRefused,
          _ => null,
        };
        return TenturaSheetDismissGuard(
          isDirty: state.text.isNotEmpty,
          // A text on its way can no longer be discarded.
          canDismiss: !state.isSending,
          child: TenturaSheetBody(
            header: TenturaSheetHeader(
              title: subject == null
                  ? l10n.statementComposerSelfTitle
                  : l10n.profileStatementWriteAbout(subject.shownName),
              closeEnabled: !state.isSending,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: tt.rowGap,
              children: [
                TextField(
                  autofocus: true,
                  readOnly: state.isSending,
                  minLines: 3,
                  maxLines: 6,
                  textCapitalization: TextCapitalization.sentences,
                  // Text over the limit is kept and only cannot be sent.
                  maxLength: kDescriptionMaxLength,
                  maxLengthEnforcement: MaxLengthEnforcement.none,
                  buildCounter: tenturaCounterNearLimit,
                  decoration: tenturaFormFieldDecoration(
                    context,
                    labelText: subject == null
                        ? l10n.statementComposerSelfField
                        : l10n.statementComposerNamedField(subject.shownName),
                    alignLabelWithHint: true,
                  ),
                  style: tenturaFormFieldTextStyle(context),
                  onChanged: cubit.setText,
                ),
                if (subject != null)
                  _RelatedRequest(subject: subject, request: state.request),
                if (error != null)
                  Semantics(
                    liveRegion: true,
                    child: TenturaNotice(
                      icon: Icons.error_outline,
                      message: error,
                    ),
                  ),
                Text(
                  subject == null
                      ? l10n.statementComposerSelfAudience
                      : l10n.statementComposerNamedAudience(subject.shownName),
                  style: TenturaText.bodySmall(tt.textMuted),
                ),
                // In the content, not a footer: a keyboard leaves no room to pin
                // them, and the audience stays next to them.
                TenturaSheetActions(
                  primaryLabel: subject == null
                      ? l10n.statementComposerPublish
                      : l10n.statementComposerSend,
                  onPrimary: state.canSend
                      ? () => unawaited(cubit.send())
                      : null,
                  cancelLabel: l10n.buttonCancel,
                  onCancel: state.isSending
                      ? null
                      : () => Navigator.maybePop(context),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// The row that opens the picker and the one Request chosen there.
class _RelatedRequest extends StatelessWidget {
  const _RelatedRequest({required this.subject, required this.request});

  final Profile subject;
  final StatementRequest? request;

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final tt = context.tt;
    final cubit = context.read<StatementComposerCubit>();
    final sending = context.select<StatementComposerCubit, bool>(
      (cubit) => cubit.state.isSending,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TenturaListRow(
          inset: TenturaListRowInset.none,
          title: Text(l10n.profileStatementRelatedRequests),
          trailing: Icon(Icons.chevron_right, size: tt.iconSize),
          onTap: sending
              ? null
              : () async {
                  final choice = await showStatementRequestPicker(
                    context,
                    subject: subject,
                  );
                  if (choice != null && !cubit.isClosed) {
                    cubit.setRequest(choice.request);
                  }
                },
        ),
        if (request case final request?) ...[
          TenturaListRow(
            inset: TenturaListRowInset.none,
            title: Text(request.title),
            trailing: TenturaTextAction(
              label: l10n.buttonRemove,
              flushEnd: true,
              onPressed: sending ? null : () => cubit.setRequest(null),
            ),
          ),
          Text(
            l10n.statementComposerLinkAudience,
            style: TenturaText.bodySmall(tt.textMuted),
          ),
        ],
      ],
    );
  }
}
