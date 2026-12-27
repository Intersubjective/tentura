import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:tentura/app/di/phantom_actions.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../domain/entity/person_note.dart';
import '../bloc/person_notes_cubit.dart';

class PersonNotesBlock extends StatelessWidget {
  const PersonNotesBlock({required this.subject, super.key});

  final PersonNoteSubject subject;

  @override
  Widget build(BuildContext context) {
    if (!personNotesAvailable()) return const SizedBox.shrink();

    return BlocProvider(
      key: ValueKey((subject.runtimeType, subject.id)),
      create: (_) {
        final cubit = newPersonNotes(subject);
        unawaited(cubit.load());
        return cubit;
      },
      child: const _NoteSections(),
    );
  }
}

class _NoteSections extends StatelessWidget {
  const _NoteSections();

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final tt = context.tt;
    final cubit = context.read<PersonNotesCubit>();
    final state = context.watch<PersonNotesCubit>().state;
    final sections = state.sections;
    return Padding(
      padding: EdgeInsets.only(top: tt.sectionGap),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (sections == null && state.busy) const _NoteLoading(),
          if (sections != null)
            for (final section in sections)
              _NoteEditor(
                key: ValueKey(section.mergedFrom?.subject.id),
                section: section,
                busy: state.busy,
                deferEmptyDraft:
                    sections.length > 1 && section.mergedFrom == null,
              ),
          if (state.failed) ...[
            TenturaStatusText(l10n.errorGenericAction),
            if (sections == null)
              TenturaTextAction(
                label: l10n.personNoteRetry,
                onPressed: () => unawaited(cubit.load()),
              ),
          ],
        ],
      ),
    );
  }
}

/// The room of an empty [_NoteEditor], so the page below does not move when the
/// note arrives.
class _NoteLoading extends StatelessWidget {
  const _NoteLoading();

  @override
  Widget build(BuildContext context) => Stack(
    alignment: Alignment.center,
    children: [
      Visibility(
        visible: false,
        maintainSize: true,
        maintainAnimation: true,
        maintainState: true,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            InputDecorator(
              decoration: _noteDecoration(L10n.of(context)!),
              child: Text(
                '\n',
                style: Theme.of(context).textTheme.bodyLarge,
              ),
            ),
            TenturaTextAction(
              label: L10n.of(context)!.buttonSave,
              onPressed: null,
            ),
          ],
        ),
      ),
      const TenturaCircularProgress(),
    ],
  );
}

/// The look shared by the note field and [_NoteLoading].
InputDecoration _noteDecoration(L10n l10n, {bool tooLong = false}) =>
    InputDecoration(
      isDense: true,
      labelText: l10n.personNoteLabel,
      hintText: l10n.personNoteAddHint,
      floatingLabelBehavior: FloatingLabelBehavior.always,
      errorText: tooLong ? l10n.personNoteTooLong : null,
      errorMaxLines: 3,
    );

class _NoteEditor extends StatefulWidget {
  const _NoteEditor({
    required this.section,
    required this.busy,
    required this.deferEmptyDraft,
    super.key,
  });

  final PersonNoteSection section;
  final bool busy;
  final bool deferEmptyDraft;

  @override
  State<_NoteEditor> createState() => _NoteEditorState();
}

class _NoteEditorState extends State<_NoteEditor> {
  late final _controller = TextEditingController(text: widget.section.body);
  late final _focus = FocusNode()..addListener(_revealWithKeyboard);
  double _keyboardInset = 0;
  bool _draftOpened = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final inset = MediaQuery.viewInsetsOf(context).bottom;
    if (inset == _keyboardInset) return;
    _keyboardInset = inset;
    _revealWithKeyboard();
  }

  void _revealWithKeyboard() {
    if (_keyboardInset == 0 || !_focus.hasFocus) return;
    // TextField reveals its caret. Reveal the entire editor and Save together
    // once the keyboard has changed the sheet's available height.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _keyboardInset > 0 && _focus.hasFocus) {
        Scrollable.ensureVisible(
          context,
          alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
        );
      }
    });
  }

  @override
  void dispose() {
    _focus.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    if (widget.deferEmptyDraft &&
        widget.section.body.isEmpty &&
        !_draftOpened) {
      return Align(
        alignment: AlignmentDirectional.centerStart,
        child: TenturaTextAction(
          label: l10n.personNoteAddHint,
          onPressed: widget.busy
              ? null
              : () {
                  setState(() => _draftOpened = true);
                  _focus.requestFocus();
                },
        ),
      );
    }
    final tt = context.tt;
    final draft = _controller.text;
    // TextField counts graphemes. The server's limit counts code points.
    final tooLong = draft.runes.length > kPersonNoteMaxLength;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (widget.section.mergedFrom case (:final name, subject: _)) ...[
          Text('— «$name»', style: Theme.of(context).textTheme.titleSmall),
          SizedBox(height: tt.tightGap),
        ],
        TextField(
          controller: _controller,
          focusNode: _focus,
          readOnly: widget.busy,
          minLines: 2,
          maxLines: 4,
          maxLength: kPersonNoteMaxLength,
          maxLengthEnforcement: MaxLengthEnforcement.none,
          // The counter shares the Save row below.
          buildCounter:
              (
                _, {
                required currentLength,
                required isFocused,
                required maxLength,
              }) => null,
          decoration: _noteDecoration(l10n, tooLong: tooLong),
          onChanged: (_) {
            setState(() {});
            _revealWithKeyboard();
          },
        ),
        Row(
          children: [
            Expanded(
              child: TenturaMetaText(
                '${draft.characters.length}/$kPersonNoteMaxLength',
              ),
            ),
            TenturaTextAction(
              label: l10n.buttonSave,
              onPressed: widget.busy || tooLong || draft == widget.section.body
                  ? null
                  : () => unawaited(
                      context.read<PersonNotesCubit>().save(
                        widget.section,
                        draft,
                      ),
                    ),
            ),
          ],
        ),
      ],
    );
  }
}
