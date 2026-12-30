import 'dart:async';

import 'package:flutter/material.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/contacts/contact_name_overlay.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';
import 'package:tentura/ui/widget/unfocus_sheet_body.dart';

import '../../domain/entity/forward_candidate.dart';
import '../../domain/forward_target_profile.dart';
import '../bloc/forward_cubit.dart';
import '../model/forward_recipient_row_host.dart';
import 'forward_input_decoration.dart';
import 'forward_person_avatar.dart';
import 'forward_recipient_row.dart';
import 'per_recipient_note_input.dart';

/// Asks who gets the Request and with what note; true when the viewer
/// pressed the send button. Every change goes straight to [cubit], so closing
/// the sheet loses nothing.
Future<bool> showForwardSendForm({
  required BuildContext context,
  required ForwardCubit cubit,
  required ForwardTargetProfile profile,
  required bool showPreapproval,
  required bool showVisibility,
  required String Function(int count) title,
  required String Function(int count) sendLabel,
  String? noteHint,
}) async {
  final sent = await showTenturaAdaptiveSheet<bool>(
    context: context,
    useRootNavigator: true,
    builder: (sheetContext) => BlocProvider.value(
      value: cubit,
      child: BlocListener<ForwardCubit, ForwardState>(
        listenWhen: (prev, next) =>
            prev.selectedIds.isNotEmpty && next.selectedIds.isEmpty,
        listener: (context, _) {
          // Sending empties the selection while this sheet still slides out:
          // by then the route on top is another one.
          if (ModalRoute.of(context)?.isCurrent ?? false) {
            Navigator.of(context).pop(false);
          }
        },
        child: UnfocusSheetBody(
          child: ForwardSendForm(
            profile: profile,
            showPreapproval: showPreapproval,
            showVisibility: showVisibility,
            noteHint: noteHint,
            title: title,
            footer: (count) => ForwardSendFormActions(
              label: sendLabel(count),
              onSend: count == 0
                  ? null
                  : () => Navigator.of(sheetContext).pop(true),
            ),
            onClose: () => Navigator.of(sheetContext).pop(false),
          ),
        ),
      ),
    ),
  );
  return sent ?? false;
}

enum ForwardSendFormLayout {
  /// Scrolls between its header and footer ([showForwardSendForm]).
  sheet,

  /// In the panel beside the list, which gives it a height: only the picked
  /// people scroll, the shared note and the footer hold still.
  fixedPanel,

  /// In the same panel on a low window, which scrolls all of it and pins
  /// [ForwardSendFormActions] itself.
  scrollingPanel,
}

/// The last step of a forward: the picked people with a note each, the shared
/// note, and what sending means.
class ForwardSendForm extends StatefulWidget {
  const ForwardSendForm({
    required this.profile,
    required this.showPreapproval,
    required this.showVisibility,
    required this.title,
    this.layout = ForwardSendFormLayout.sheet,
    this.footer,
    this.noteHint,
    this.onClose,
    this.onClear,
    super.key,
  });

  static const sharedNoteKey = Key('ForwardSendForm.sharedNote');
  static const preapproveKey = Key('ForwardSendForm.preapprove');

  static Key recipientKey(String userId) =>
      ValueKey('ForwardSendForm.recipient.$userId');

  static Key noteButtonKey(String userId) =>
      ValueKey('ForwardSendForm.note.$userId');

  static Key removeKey(String userId) =>
      ValueKey('ForwardSendForm.remove.$userId');

  final ForwardTargetProfile profile;

  /// Offers the author to let the picked people in when they offer help.
  final bool showPreapproval;

  /// Says who will see that the viewer forwarded the Request.
  final bool showVisibility;

  final String Function(int count) title;

  final ForwardSendFormLayout layout;

  /// The pinned actions for the picked count; null in
  /// [ForwardSendFormLayout.scrollingPanel].
  final Widget Function(int count)? footer;

  /// Hint of a person's note; defaults to one with their name.
  final String? noteHint;

  /// Closes the sheet; null in the side panel, which has nothing to close.
  final VoidCallback? onClose;

  /// Unpicks everyone; null in the sheet, whose footer below has that button.
  final VoidCallback? onClear;

  @override
  State<ForwardSendForm> createState() => _ForwardSendFormState();
}

class _ForwardSendFormState extends State<ForwardSendForm> {
  late final TextEditingController _sharedNote;
  final _peopleScroll = ScrollController();

  @override
  void initState() {
    super.initState();
    _sharedNote = TextEditingController(
      text: context.read<ForwardCubit>().state.note,
    );
  }

  @override
  void dispose() {
    _sharedNote.dispose();
    _peopleScroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final tt = context.tt;
    final cubit = context.read<ForwardCubit>();
    return BlocConsumer<ForwardCubit, ForwardState>(
      listenWhen: (prev, next) => prev.note != next.note,
      listener: (_, state) {
        if (_sharedNote.text.trim() != state.note.trim()) {
          _sharedNote.text = state.note;
        }
      },
      builder: (context, state) {
        final recipients = state.selectedRecipients;
        final noAccount = [
          for (final c in recipients)
            if (c.isPlaceholder) c.displayName,
        ];
        final personalNotes = widget.profile.showsPersonalNotes;
        // One person already has a note of their own to write (#669).
        final showsSharedNote =
            !personalNotes || recipients.length > 1 || state.note.isNotEmpty;
        final inPanel = widget.layout != ForwardSendFormLayout.sheet;
        final sidePadding = inPanel ? tt.cardPadding.left : tt.screenHPadding;
        final header = TenturaSheetHeader(
          padding: inPanel
              ? EdgeInsetsDirectional.only(
                  start: sidePadding,
                  top: tt.tightGap,
                  end: tt.tightGap,
                )
              : null,
          title: widget.title(recipients.length),
          showClose: widget.onClose != null,
          onClose: widget.onClose,
          trailing: widget.onClear == null
              ? null
              : TextButton(
                  key: TestIds.key(TestIds.forwardClearSelection),
                  onPressed: widget.onClear,
                  child: Text(l10n.forwardClearSelection),
                ),
        );
        final people = Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final candidate in recipients)
              _SendFormRecipient(
                key: ForwardSendForm.recipientKey(candidate.id),
                candidate: candidate,
                isPost: widget.profile == ForwardTargetProfile.post,
                takesNote: personalNotes,
                noteHint: widget.noteHint,
              ),
            if (noAccount.isNotEmpty) ...[
              SizedBox(height: tt.rowGap),
              TenturaNotice(
                message: l10n.forwardNoAccountNotice(
                  noAccount.length,
                  noAccount.join(', '),
                ),
              ),
            ],
          ],
        );
        final notes = Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (showsSharedNote) ...[
              SizedBox(height: tt.rowGap),
              if (state.lineageSuggestions.isNotEmpty &&
                  state.note.trim().isNotEmpty) ...[
                Text(
                  l10n.beaconLineageSuggestedNoteHelper,
                  style: TenturaText.bodySmall(tt.textMuted),
                ),
                SizedBox(height: tt.tightGap),
              ],
              Semantics(
                identifier: TestIds.forwardNote,
                child: TextField(
                  key: ForwardSendForm.sharedNoteKey,
                  controller: _sharedNote,
                  onChanged: cubit.setNote,
                  minLines: 2,
                  maxLines: 4,
                  style: TenturaText.body(tt.text),
                  cursorColor: tt.info,
                  decoration: forwardNoteInputDecoration(
                    context,
                    hintText: l10n.forwardSharedNoteHint,
                  ),
                ),
              ),
              if (personalNotes) ...[
                SizedBox(height: tt.tightGap),
                Text(
                  l10n.forwardSharedNoteInfo,
                  style: TenturaText.bodySmall(tt.textMuted),
                ),
              ],
            ],
            if (widget.showPreapproval && cubit.canPreapprove)
              CheckboxListTile(
                key: ForwardSendForm.preapproveKey,
                contentPadding: EdgeInsets.zero,
                // The box starts on the text's edge: its touch margin goes,
                // the whole row still takes the tap.
                visualDensity: const VisualDensity(
                  horizontal: VisualDensity.minimumDensity,
                ),
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                controlAffinity: ListTileControlAffinity.leading,
                title: Text(l10n.forwardPreapproveOption),
                value: state.preapprove,
                onChanged: (value) => cubit.setPreapprove(value ?? false),
              ),
            if (widget.showVisibility) ...[
              SizedBox(height: tt.rowGap),
              Text(
                l10n.helpTagVisibilityForward,
                style: TenturaText.bodySmall(tt.textMuted),
              ),
            ],
          ],
        );
        final footer = widget.footer?.call(recipients.length);
        final side = EdgeInsets.symmetric(horizontal: sidePadding);
        return switch (widget.layout) {
          ForwardSendFormLayout.sheet => TenturaSheetBody.form(
            header: header,
            footer: footer,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [people, notes],
            ),
          ),
          ForwardSendFormLayout.fixedPanel => Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              header,
              Flexible(
                child: Scrollbar(
                  controller: _peopleScroll,
                  thumbVisibility: true,
                  child: SingleChildScrollView(
                    controller: _peopleScroll,
                    padding: side,
                    child: people,
                  ),
                ),
              ),
              Padding(padding: side, child: notes),
              Padding(
                padding: side.copyWith(top: tt.rowGap, bottom: tt.rowGap),
                child: footer,
              ),
            ],
          ),
          ForwardSendFormLayout.scrollingPanel => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              header,
              Padding(padding: side, child: people),
              Padding(
                padding: side.copyWith(bottom: tt.rowGap),
                child: notes,
              ),
            ],
          ),
        };
      },
    );
  }
}

/// The send button of [ForwardSendForm], pinned under it.
class ForwardSendFormActions extends StatelessWidget {
  const ForwardSendFormActions({
    required this.label,
    required this.onSend,
    super.key,
  });

  final String label;

  /// Null while sending is not possible.
  final VoidCallback? onSend;

  @override
  Widget build(BuildContext context) => TenturaSheetActions(
    primaryKey: TestIds.key(TestIds.forwardSendFormSubmit),
    primaryIdentifier: TestIds.forwardSendFormSubmit,
    primaryLabel: label,
    onPrimary: onSend,
    outlined: true,
  );
}

/// One picked person. Not a [ForwardRecipientRow]: that one selects, this one
/// takes a note and lets the person go.
class _SendFormRecipient extends StatefulWidget {
  const _SendFormRecipient({
    required this.candidate,
    required this.isPost,
    required this.takesNote,
    required this.noteHint,
    super.key,
  });

  final ForwardCandidate candidate;
  final bool isPost;
  final bool takesNote;
  final String? noteHint;

  @override
  State<_SendFormRecipient> createState() => _SendFormRecipientState();
}

class _SendFormRecipientState extends State<_SendFormRecipient> {
  late final TextEditingController _note;

  // The cubit keeps the live draft even on sheet dismissal. Only an explicit
  // Cancel rolls back this person's changes to the value at editor open.
  String? _noteBeforeEdit;

  String get _id => widget.candidate.id;

  @override
  void initState() {
    super.initState();
    _note = TextEditingController(
      text: context.read<ForwardCubit>().state.perRecipientNotes[_id],
    );
  }

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final tt = context.tt;
    final cubit = context.read<ForwardCubit>();
    final name = profileWithContactOverlay(widget.candidate.profile).shownName;
    final note = context.select<ForwardCubit, String>(
      (cubit) => cubit.state.perRecipientNotes[_id]?.trim() ?? '',
    );
    final chain = forwardRecipientChainStatus(
      l10n,
      widget.candidate,
      isPost: widget.isPost,
    );
    final largeText = MediaQuery.textScalerOf(context).scale(1) > 1.3;
    final beforeEdit = _noteBeforeEdit;
    final noteButton = widget.takesNote && beforeEdit == null
        ? TextButton(
            key: ForwardSendForm.noteButtonKey(_id),
            style: TextButton.styleFrom(
              padding: EdgeInsets.symmetric(
                horizontal: tt.buttonHPaddingCompact,
              ),
            ),
            onPressed: () => setState(() => _noteBeforeEdit = _note.text),
            child: Text(
              note.isEmpty
                  ? l10n.forwardNoteAction
                  : l10n.forwardNoteEditAction,
              semanticsLabel: note.isEmpty
                  ? l10n.forwardAddPersonalNoteForName(name)
                  : null,
            ),
          )
        : null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TenturaListRow(
          inset: TenturaListRowInset.none,
          verticalPadding: 0,
          minHeight: kMinInteractiveDimension,
          leading: buildForwardPersonAvatar(
            context,
            widget.candidate,
            small: true,
          ),
          // The name has the row's width: the note button goes below it
          // where the two do not fit side by side.
          title: SizedBox(
            width: double.infinity,
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: tt.rowGap,
              children: [
                Text(name, style: TenturaText.titleSmall(tt.text)),
                ?noteButton,
              ],
            ),
          ),
          subtitle: chain == null
              ? null
              : ForwardRecipientCaptionText(chain, wrap: largeText),
          trailing: IconButton(
            key: ForwardSendForm.removeKey(_id),
            tooltip: l10n.forwardRemoveRecipientName(name),
            icon: Icon(Icons.close, size: tt.iconSize, color: tt.textMuted),
            onPressed: () => cubit.toggleSelection(_id),
          ),
        ),
        if (note.isNotEmpty && beforeEdit == null)
          Padding(
            // Under the name.
            padding: EdgeInsetsDirectional.only(
              start: tt.avatarSizeSmall + tt.avatarTextGap,
              bottom: tt.tightGap,
            ),
            child: Text(
              note,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TenturaText.bodySmall(tt.textMuted),
            ),
          ),
        if (beforeEdit != null) ...[
          PerRecipientNoteInput(
            profile: widget.candidate.profile,
            controller: _note,
            onChanged: (text) => cubit.setRecipientNote(_id, text),
            hintText: widget.noteHint,
          ),
          Wrap(
            alignment: WrapAlignment.end,
            spacing: tt.rowGap,
            children: [
              TextButton(
                onPressed: () {
                  _note.text = beforeEdit;
                  cubit.setRecipientNote(_id, beforeEdit);
                  setState(() => _noteBeforeEdit = null);
                },
                child: Text(l10n.buttonCancel),
              ),
              TextButton(
                onPressed: () => setState(() => _noteBeforeEdit = null),
                child: Text(l10n.buttonSave),
              ),
            ],
          ),
        ],
      ],
    );
  }
}
