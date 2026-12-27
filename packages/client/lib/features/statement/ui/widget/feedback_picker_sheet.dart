import 'dart:async';

import 'package:flutter/material.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/attention/entity/feedback_prompt.dart';
import 'package:tentura/domain/contacts/contact_name_overlay.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../domain/entity/statement.dart';
import '../bloc/feedback_prompt_cubit.dart';
import 'statement_composer_sheet.dart';

/// Shows whom the card that [cubit] has open is about, until it is closed on
/// either side.
Future<void> showFeedbackPicker(
  BuildContext context,
  FeedbackPromptCubit cubit,
) => showTenturaAdaptiveSheet<void>(
  context: context,
  useRootNavigator: true,
  useBottomSafeArea: true,
  builder: (_) => BlocProvider.value(
    value: cubit,
    child: const _FeedbackPicker(),
  ),
);

/// Closes itself, and names nobody more, once the cubit drops the card.
class _FeedbackPicker extends StatelessWidget {
  const _FeedbackPicker();

  @override
  Widget build(BuildContext context) =>
      BlocConsumer<FeedbackPromptCubit, FeedbackPromptState>(
        listenWhen: (previous, current) =>
            previous.picker != null && current.picker == null,
        listener: (context, _) {
          final route = ModalRoute.of(context);
          if (route != null && route.isActive) {
            // A statement being written above keeps its text.
            Navigator.of(context).removeRoute(route);
          }
        },
        builder: (context, state) => switch (state.picker) {
          null => const SizedBox.shrink(),
          final prompt => _people(context, prompt, isSending: state.isSending),
        },
      );

  Widget _people(
    BuildContext context,
    FeedbackPrompt prompt, {
    required bool isSending,
  }) {
    final l10n = L10n.of(context)!;
    final cubit = context.read<FeedbackPromptCubit>();
    VoidCallback? putAway(FeedbackChoice choice) => isSending
        ? null
        : () => unawaited(cubit.putAway(prompt.cardId, choice));
    return TenturaSheetBody.form(
      header: TenturaSheetHeader(
        title: l10n.feedbackGive,
        subtitle: prompt.requestTitle,
      ),
      footer: prompt.hasProgress
          ? TenturaSheetActions(
              primaryLabel: l10n.feedbackDone,
              onPrimary: putAway(FeedbackChoice.dismiss),
              cancelLabel: l10n.feedbackLater,
              onCancel: putAway(FeedbackChoice.later),
            )
          : TenturaSheetActions(
              primaryLabel: l10n.buttonClose,
              onPrimary: () => Navigator.maybePop(context),
            ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (:person, :submitted) in prompt.collaborators)
            _row(context, prompt, person: person, submitted: submitted),
        ],
      ),
    );
  }

  Widget _row(
    BuildContext context,
    FeedbackPrompt prompt, {
    required Profile person,
    required bool submitted,
  }) {
    final l10n = L10n.of(context)!;
    final tt = context.tt;
    final shown = profileWithContactOverlay(person);
    return TenturaListRow(
      key: ValueKey(person.id),
      inset: TenturaListRowInset.none,
      leading: TenturaAvatar(
        profile: shown,
        sizeBucket: TenturaAvatarSize.small,
      ),
      title: Text(shown.shownName),
      trailing: submitted
          ? Text(
              l10n.statementsSubmitted,
              style: TenturaText.meta(tt.textMuted),
            )
          : TenturaTextAction(
              label: l10n.feedbackWrite,
              semanticsLabel: l10n.profileStatementWriteAbout(shown.shownName),
              flushEnd: true,
              onPressed: () => unawaited(
                showStatementComposer(
                  context,
                  subject: shown,
                  request: StatementRequest(
                    id: prompt.requestId,
                    title: prompt.requestTitle,
                  ),
                ),
              ),
            ),
    );
  }
}
