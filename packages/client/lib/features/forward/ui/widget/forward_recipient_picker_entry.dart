import 'package:flutter/material.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/forward/domain/entity/forward_candidate.dart';
import 'package:tentura/features/forward/domain/forward_target_profile.dart';

import '../bloc/forward_cubit.dart';
import '../model/forward_recipient_row_host.dart';
import 'forward_recipient_personal_note_slot.dart';
import 'forward_recipient_row.dart';
import 'per_recipient_note_input.dart';

/// One forward picker row: selection and note preview scoped with [BlocSelector].
///
/// Rebuild scope for #807: toggling a recipient rebuilds only this entry.
class ForwardRecipientPickerEntry extends StatelessWidget {
  const ForwardRecipientPickerEntry({
    required this.candidate,
    required this.host,
    required this.profile,
    required this.expandedPersonalNoteRecipientId,
    required this.onToggle,
    required this.onOpenDetails,
    required this.onOpenPersonalNote,
    required this.onPersonalNoteCollapsed,
    required this.recipientNoteController,
    required this.onRecipientNoteChanged,
    this.getRecipientNoteController,
    this.recipientNoteHint,
    this.match,
    this.checkboxFirst = false,
    this.onBuild,
    super.key,
  });

  final ForwardCandidate candidate;
  final ForwardRecipientRowHost host;
  final ForwardTargetProfile profile;
  final ValueNotifier<String?> expandedPersonalNoteRecipientId;
  final VoidCallback onToggle;
  final VoidCallback? onOpenDetails;
  final VoidCallback? onOpenPersonalNote;
  final VoidCallback onPersonalNoteCollapsed;
  final TextEditingController? recipientNoteController;

  /// Resolves the controller created on selection without rebuilding peers.
  final TextEditingController? Function()? getRecipientNoteController;
  final void Function(String text) onRecipientNoteChanged;
  final String? recipientNoteHint;

  /// See [ForwardRecipientRow.checkboxFirst].
  final bool checkboxFirst;
  final Widget? match;

  /// Test hook: called on every row build.
  final VoidCallback? onBuild;

  @override
  Widget build(BuildContext context) {
    final id = candidate.id;
    final showsNotes = profile.showsNotesOnRows;

    return BlocSelector<ForwardCubit, ForwardState, _ForwardPickerRowView>(
      selector: (state) => _ForwardPickerRowView(
        isSelected: state.selectedIds.contains(id),
        personalNotePreview: state.perRecipientNotes[id],
      ),
      builder: (context, view) {
        onBuild?.call();
        Widget row({required bool isPersonalNoteExpanded}) =>
            ForwardRecipientRow(
              host: host,
              match: match,
              isPost: profile == ForwardTargetProfile.post,
              candidate: candidate,
              isSelected: view.isSelected,
              checkboxFirst: checkboxFirst,
              onToggle: onToggle,
              onOpenDetails: onOpenDetails,
              personalNotePreview: view.personalNotePreview,
              isPersonalNoteExpanded: isPersonalNoteExpanded,
              onOpenPersonalNote: showsNotes && view.isSelected
                  ? onOpenPersonalNote
                  : null,
            );

        if (!showsNotes || !view.isSelected) {
          return row(isPersonalNoteExpanded: false);
        }

        return ListenableBuilder(
          listenable: expandedPersonalNoteRecipientId,
          builder: (context, _) {
            final expandedId = expandedPersonalNoteRecipientId.value;
            if (expandedId != id) {
              return row(isPersonalNoteExpanded: false);
            }
            final noteController =
                getRecipientNoteController?.call() ?? recipientNoteController;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                row(isPersonalNoteExpanded: true),
                if (noteController != null)
                  Padding(
                    padding: EdgeInsets.symmetric(
                      horizontal: context.tt.screenHPadding,
                    ),
                    child: ForwardRecipientExpandedPersonalNote(
                      onCollapsed: onPersonalNoteCollapsed,
                      child: PerRecipientNoteInput(
                        profile: candidate.profile,
                        controller: noteController,
                        onChanged: onRecipientNoteChanged,
                        hintText: recipientNoteHint,
                      ),
                    ),
                  ),
              ],
            );
          },
        );
      },
    );
  }
}

@immutable
class _ForwardPickerRowView {
  const _ForwardPickerRowView({
    required this.isSelected,
    required this.personalNotePreview,
  });

  final bool isSelected;
  final String? personalNotePreview;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is _ForwardPickerRowView &&
          isSelected == other.isSelected &&
          personalNotePreview == other.personalNotePreview;

  @override
  int get hashCode => Object.hash(isSelected, personalNotePreview);
}
