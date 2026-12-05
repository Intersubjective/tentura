import 'package:flutter/material.dart';
import 'package:tentura/app/di/phantom_actions.dart';
import 'package:tentura/app/sentry/report_user_facing_error.dart';
import 'package:tentura/consts.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/image_picked.dart';
import 'package:tentura/features/emoji/ui/widget/emoji_picker_button.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/util/code_unit_length_formatter.dart';
import 'package:tentura/ui/util/share_link.dart';
import 'package:tentura/ui/util/snack_bar_clearance.dart';
import 'package:tentura/ui/util/ui_utils.dart';
import 'package:tentura_root/domain/constellation/constellation_anchor.dart';

import '../../domain/entity/person_note.dart';
import '../../domain/exception.dart';
import '../../domain/use_case/phantom_creation_case.dart';
import 'private_avatar_error.dart';

Future<void> showPhantomCreateSheet(
  BuildContext context, {
  required ConstellationAnchorPosition position,
  required Future<void> Function(BuildContext) onImportContacts,
  Future<void> Function()? onSaved,
  Future<void> Function(String createdId)? onPersonCreated,
}) {
  final create = newPhantomCreation();
  return showTenturaAdaptiveSheet<void>(
    context: context,
    showSnackBars: true,
    builder: (_) => _PhantomCreateSheet(
      create: create,
      position: position,
      onSaved: onSaved,
      onPersonCreated: onPersonCreated,
      onImportContacts: onImportContacts,
    ),
  );
}

enum _CreateAction { save, copy, share }

class _PhantomCreateSheet extends StatefulWidget {
  const _PhantomCreateSheet({
    required this.create,
    required this.position,
    required this.onImportContacts,
    this.onSaved,
    this.onPersonCreated,
  });

  final PhantomCreationCase create;
  final ConstellationAnchorPosition position;
  final Future<void> Function()? onSaved;
  final Future<void> Function(String createdId)? onPersonCreated;
  final Future<void> Function(BuildContext) onImportContacts;

  @override
  State<_PhantomCreateSheet> createState() => _PhantomCreateSheetState();
}

class _PhantomCreateSheetState extends State<_PhantomCreateSheet> {
  final _invite = TextEditingController();
  final _tagIds = <String>{};
  late final _tagsLoaded = widget.create.loadTags();
  String _name = '';
  String _note = '';
  String? _emoji;
  ImagePicked? _photo;
  bool _inviteEdited = false;
  bool _busy = false;
  String? _saveError;

  String? get _validName =>
      _name.runes.length >= kTitleMinLength ? _name : null;
  bool get _noteTooLong => _note.runes.length > kPersonNoteMaxLength;

  @override
  void dispose() {
    _invite.dispose();
    super.dispose();
  }

  void _changeName(String name, L10n l10n) {
    setState(() {
      _name = name.trim();
      if (!_inviteEdited) {
        _invite.text = _name.isEmpty ? '' : l10n.personCreateInviteText(_name);
      }
    });
  }

  Future<void> _pickEmoji() async {
    final emoji = await showSingleEmojiPicker(context);
    if (mounted && emoji != null) setState(() => _emoji = emoji);
  }

  Future<void> _importContacts() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await widget.onImportContacts(context);
    } on Exception {
      if (mounted) {
        showSnackBar(context, text: L10n.of(context)!.contactImportReadFailed);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pickPhoto() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final photo = await pickPhantomImage();
      if (mounted && photo != null) setState(() => _photo = photo);
    } on Exception catch (error, trace) {
      if (mounted) {
        showSnackBar(
          context,
          text: privateAvatarErrorMessage(L10n.of(context)!, error),
          isError: true,
          error: error,
          stackTrace: trace,
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _submit(BuildContext actionContext, _CreateAction action) async {
    final name = _validName;
    if (_busy || name == null || _noteTooLong) return;
    final message = _invite.text;
    final l10n = L10n.of(context)!;
    setState(() {
      _busy = true;
      _saveError = null;
    });
    try {
      final create = widget.create;
      final onSaved = widget.onSaved;
      final onPersonCreated = widget.onPersonCreated;
      final id = await create.save(
        name: name,
        position: widget.position,
        tagIds: Set.of(_tagIds),
        note: _note.trim().isEmpty ? null : _note,
        emoji: _emoji,
        photo: _photo,
      );
      await onPersonCreated?.call(id);
      await onSaved?.call();
      if (!actionContext.mounted) return;
      if (action == _CreateAction.save) {
        Navigator.of(actionContext).pop();
        return;
      }
      final link = inviteShareUri(
        await create.ensureInvite(id),
      ).toString();
      if (!actionContext.mounted) return;
      final text = message.isEmpty ? link : '$message\n$link';
      if (action == _CreateAction.copy) {
        await copyShareLink(actionContext, link: link, text: text);
      } else {
        await shareLink(
          actionContext,
          link: link,
          subject: l10n.personCreateCanvasAction,
          text: text,
        );
      }
    } on Exception catch (error, trace) {
      if (actionContext.mounted) {
        final inlineError = switch (error) {
          PhantomCapReachedException() => l10n.contactImportCapReached,
          PhantomWriteRefusedException() => l10n.errorGenericAction,
          _ when widget.create.hasCreatedPerson => l10n.errorGenericAction,
          _ => null,
        };
        if (inlineError != null) {
          // Keep retries tappable on a compact sheet while the error is visible.
          _saveError = inlineError;
          reportUserFacingError(error, stackTrace: trace);
        } else {
          showSnackBar(
            actionContext,
            text: l10n.personCreateCheckField,
            isError: true,
            error: error,
            stackTrace: trace,
          );
        }
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final tt = context.tt;
    final theme = Theme.of(context);
    final create = widget.create;
    final canEditPerson = !_busy && !create.hasStarted;
    final canEditPhoto =
        !_busy &&
        (!create.hasStarted ||
            (create.hasCreatedPerson && !create.hasUploadedPhoto));
    final canSubmit =
        !_busy &&
        !_noteTooLong &&
        _validName != null &&
        (!create.hasStarted || create.hasCreatedPerson);

    return TenturaSheetDismissGuard(
      isDirty: false,
      canDismiss: !_busy,
      child: Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: SingleChildScrollView(
                padding: tt.cardPadding,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      l10n.personCreateCanvasAction,
                      style: theme.textTheme.titleLarge,
                    ),
                    SizedBox(height: tt.rowGap),
                    OutlinedButton(
                      onPressed: canEditPerson ? _importContacts : null,
                      child: Text(l10n.contactImportEntry),
                    ),
                    SizedBox(height: tt.sectionGap),
                    TextField(
                      decoration: InputDecoration(
                        labelText: l10n.personCreateName,
                      ),
                      enabled: canEditPerson,
                      textCapitalization: TextCapitalization.words,
                      inputFormatters: const [
                        CodePointLengthLimitingTextInputFormatter(
                          kTitleMaxLength,
                        ),
                      ],
                      onChanged: (name) => _changeName(name, l10n),
                    ),
                    SizedBox(height: tt.rowGap),
                    Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: OutlinedButton.icon(
                        onPressed: canEditPerson ? _pickEmoji : null,
                        icon: switch (_emoji) {
                          final emoji? => Text(emoji),
                          null => const Icon(Icons.emoji_emotions_outlined),
                        },
                        label: Text(l10n.composerEmojiButtonTooltip),
                      ),
                    ),
                    SizedBox(height: tt.rowGap),
                    Wrap(
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: tt.tightGap,
                      children: [
                        if (_photo case final photo?)
                          ClipOval(
                            child: Image.memory(
                              photo.bytes,
                              width: tt.avatarSize,
                              height: tt.avatarSize,
                              fit: BoxFit.cover,
                            ),
                          ),
                        OutlinedButton.icon(
                          onPressed: canEditPhoto ? _pickPhoto : null,
                          icon: const Icon(Icons.add_a_photo_outlined),
                          label: Text(
                            _photo == null
                                ? l10n.personPhotoAdd
                                : l10n.personPhotoChange,
                          ),
                        ),
                        if (_photo != null)
                          IconButton(
                            tooltip: l10n.personPhotoRemove,
                            onPressed: canEditPhoto
                                ? () => setState(() => _photo = null)
                                : null,
                            icon: const Icon(Icons.delete_outline),
                          ),
                      ],
                    ),
                    SizedBox(height: tt.rowGap),
                    Text(
                      l10n.constellationTagsSection,
                      style: theme.textTheme.titleSmall,
                    ),
                    FutureBuilder<void>(
                      future: _tagsLoaded,
                      builder: (context, snapshot) {
                        if (snapshot.hasError) {
                          return Text(l10n.errorGenericAction);
                        }
                        return Wrap(
                          spacing: tt.rowGap,
                          children: [
                            for (final tag in widget.create.tags)
                              FilterChip(
                                label: Text(tag.name),
                                selected: _tagIds.contains(tag.id),
                                onSelected: canEditPerson
                                    ? (selected) => setState(() {
                                        if (selected) {
                                          _tagIds.add(tag.id);
                                        } else {
                                          _tagIds.remove(tag.id);
                                        }
                                      })
                                    : null,
                              ),
                          ],
                        );
                      },
                    ),
                    SizedBox(height: tt.sectionGap),
                    TextField(
                      readOnly: _busy || create.hasSavedNote,
                      minLines: 2,
                      maxLines: 4,
                      decoration: InputDecoration(
                        labelText: l10n.personNoteLabel,
                        hintText: l10n.personNoteAddHint,
                        errorText: _noteTooLong ? l10n.personNoteTooLong : null,
                      ),
                      onChanged: (note) => setState(() => _note = note),
                    ),
                    SizedBox(height: tt.sectionGap),
                    TextField(
                      controller: _invite,
                      enabled: !_busy,
                      decoration: InputDecoration(
                        labelText: l10n.personCreateInviteLabel,
                      ),
                      minLines: 2,
                      maxLines: 3,
                      onChanged: (_) => _inviteEdited = true,
                    ),
                    SizedBox(height: tt.sectionGap),
                    OutlinedButton(
                      onPressed: canSubmit
                          ? () => _submit(context, _CreateAction.copy)
                          : null,
                      child: Text(l10n.personCreateCopyInvite),
                    ),
                    Builder(
                      builder: (buttonContext) => OutlinedButton(
                        onPressed: canSubmit
                            ? () => _submit(buttonContext, _CreateAction.share)
                            : null,
                        child: Text(l10n.personCreateShare),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            Padding(
              padding: tt.cardPadding,
              child: SnackBarClearance(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (_saveError case final message?) ...[
                      Semantics(
                        liveRegion: true,
                        child: TenturaStatusText(
                          message,
                          tone: TenturaTone.danger,
                          maxLines: null,
                        ),
                      ),
                      SizedBox(height: tt.rowGap),
                    ],
                    FilledButton(
                      onPressed: canSubmit
                          ? () => _submit(context, _CreateAction.save)
                          : null,
                      child: Text(l10n.personCreateSave),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
