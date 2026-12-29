import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:tentura/app/di/phantom_actions.dart';
import 'package:tentura/app/sentry/report_user_facing_error.dart';
import 'package:tentura/consts.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/image_picked.dart';
import 'package:tentura/domain/exception/generic_exception.dart';
import 'package:tentura/features/emoji/ui/widget/emoji_picker_button.dart';
import 'package:tentura/features/people_tags/ui/widget/tag_editor_dialog.dart';
import 'package:tentura/features/phantoms/ui/widget/private_person_avatar.dart';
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

Future<void> showAddPerson(
  BuildContext context, {
  required ConstellationAnchorPosition? position,
  required Future<void> Function(BuildContext) onImportContacts,
  String? initialName,
  Future<void> Function()? onSaved,
  Future<void> Function(String createdId)? onPersonCreated,
}) {
  final create = newPhantomCreation();
  return showTenturaAdaptiveSheet<void>(
    context: context,
    showSnackBars: true,
    useRootNavigator: true,
    builder: (_) => _PhantomCreateSheet(
      create: create,
      position: position,
      initialName: initialName,
      onSaved: onSaved,
      onPersonCreated: onPersonCreated,
      onImportContacts: onImportContacts,
    ),
  );
}

enum _DraftAvatarAction { emoji, photo, remove }

enum _InviteAction { share, copy }

sealed class _InviteFeedback {
  const _InviteFeedback();
}

enum _InviteDelivered implements _InviteFeedback { sent, copied }

final class _InviteLinkFailed extends _InviteFeedback {
  const _InviteLinkFailed(this.action);

  final _InviteAction action;
}

final class _InviteClipboardDenied extends _InviteFeedback {
  const _InviteClipboardDenied(this.link);

  final String link;
}

class _InviteStep {
  _InviteStep(this.saved);

  PhantomCreationResult saved;
  _InviteFeedback? feedback;
  String? code;

  bool get delivered => feedback is _InviteDelivered;
}

class _PhantomCreateSheet extends StatefulWidget {
  const _PhantomCreateSheet({
    required this.create,
    required this.position,
    required this.onImportContacts,
    this.initialName,
    this.onSaved,
    this.onPersonCreated,
  });

  final PhantomCreationCase create;
  final ConstellationAnchorPosition? position;
  final String? initialName;
  final Future<void> Function()? onSaved;
  final Future<void> Function(String createdId)? onPersonCreated;
  final Future<void> Function(BuildContext) onImportContacts;

  @override
  State<_PhantomCreateSheet> createState() => _PhantomCreateSheetState();
}

class _PhantomCreateSheetState extends State<_PhantomCreateSheet> {
  final _invite = TextEditingController();
  final _scroll = ScrollController();
  final _savedHeading = FocusNode();
  final _tagIds = <String>{};
  late final _tagsLoaded = widget.create.loadTags();
  late final _nameController = TextEditingController(
    text: CodePointLengthLimitingTextInputFormatter.truncate(
      widget.initialName ?? '',
      kTitleMaxLength,
    ),
  );
  String _note = '';
  bool _noteExpanded = false;
  String? _emoji;
  ImagePicked? _photo;
  bool _busy = false;
  String? _saveError;
  _InviteStep? _inviteStep;

  String get _name => _nameController.text;

  String? get _validName {
    final name = _name.trim();
    return name.runes.length >= kTitleMinLength ? name : null;
  }

  bool get _canEditDraft => !_busy && !widget.create.hasStarted;

  bool get _noteTooLong => _note.runes.length > kPersonNoteMaxLength;

  bool get _isDirty =>
      _inviteStep == null &&
      (_name.isNotEmpty ||
          _note.isNotEmpty ||
          _emoji != null ||
          _photo != null ||
          _tagIds.isNotEmpty);

  @override
  void dispose() {
    _nameController.dispose();
    _invite.dispose();
    _scroll.dispose();
    _savedHeading.dispose();
    super.dispose();
  }

  Future<void> _close() => Navigator.of(context).maybePop();

  Future<void> _pickEmoji() async {
    final emoji = await showSingleEmojiPicker(context);
    if (mounted && emoji != null) setState(() => _emoji = emoji);
  }

  Future<void> _newTag() async {
    final tag = await showTagEditorDialog(
      context,
      onSave: widget.create.createTag,
    );
    if (tag != null && mounted) setState(() => _tagIds.add(tag.id));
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
    if (kIsWeb) {
      // Close the text-input connection before the chooser takes browser focus
      // and the busy state disables the fields. Keep the picker in this gesture.
      final focus = FocusManager.instance;
      focus.primaryFocus?.unfocus();
      focus.applyFocusChangesIfNeeded();
    }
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

  Future<void> _save() async {
    final name = _validName;
    if (_busy || name == null || _noteTooLong) return;
    final l10n = L10n.of(context)!;
    final previous = _inviteStep;
    setState(() {
      _busy = true;
      _saveError = null;
    });
    try {
      final result = await widget.create.save(
        name: name,
        position: widget.position,
        tagIds: Set.of(_tagIds),
        note: _note.trim().isEmpty ? null : _note,
        emoji: _emoji,
        photo: _photo,
      );
      for (final failure in result.failures.values) {
        reportUserFacingError(failure.error, stackTrace: failure.stackTrace);
      }
      try {
        if (previous == null) await widget.onPersonCreated?.call(result.id);
        await widget.onSaved?.call();
      } finally {
        if (mounted) {
          if (previous == null) {
            FocusManager.instance.primaryFocus?.unfocus();
            _scroll.jumpTo(0);
            _invite.text = l10n.personCreateInviteText(name);
            _inviteStep = _InviteStep(result);
            _savedHeading.requestFocus();
          } else {
            previous.saved = result;
          }
        }
      }
    } on Exception catch (error, trace) {
      if (mounted) {
        if (_inviteStep == null) {
          _saveError = switch (error) {
            PhantomCapReachedException() => l10n.contactImportCapReached,
            ConnectionUplinkException() when !widget.create.hasStarted =>
              l10n.connectivityOfflineBanner,
            PhantomWriteRefusedException() => l10n.errorGenericAction,
            _ => l10n.personCreateCheckField,
          };
          if (error is! PhantomCapReachedException) {
            reportUserFacingError(error, stackTrace: trace);
          }
        } else {
          showSnackBar(
            context,
            text: l10n.errorGenericAction,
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

  Future<void> _sendInvite(
    BuildContext actionContext,
    _InviteStep step,
    _InviteAction action,
  ) async {
    if (_busy) return;
    final l10n = L10n.of(context)!;
    final message = _invite.text;
    setState(() => _busy = true);
    try {
      final code = step.code ??= await widget.create.ensureInvite(
        step.saved.id,
      );
      if (!actionContext.mounted) return;
      final link = inviteShareUri(code).toString();
      final text = message.isEmpty ? link : '$message\n$link';
      final outcome = await switch (action) {
        _InviteAction.share => shareLinkWithOutcome(
          actionContext,
          link: link,
          subject: l10n.personCreateCanvasAction,
          text: text,
        ),
        _InviteAction.copy => copyShareLinkWithOutcome(
          actionContext,
          link: link,
          text: text,
        ),
      };
      step.feedback = switch (outcome) {
        ShareLinkOutcome.shared => _InviteDelivered.sent,
        ShareLinkOutcome.copied => _InviteDelivered.copied,
        ShareLinkOutcome.cancelled => step.feedback,
        ShareLinkOutcome.failed => _InviteClipboardDenied(link),
      };
    } on Exception catch (error, trace) {
      step.feedback = _InviteLinkFailed(action);
      reportUserFacingError(error, stackTrace: trace);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _editAvatar(_DraftAvatarAction action) async {
    if (!_canEditDraft) return;
    switch (action) {
      case _DraftAvatarAction.emoji:
        await _pickEmoji();
      case _DraftAvatarAction.photo:
        await _pickPhoto();
      case _DraftAvatarAction.remove:
        setState(() {
          _emoji = null;
          _photo = null;
        });
    }
  }

  List<Widget> _draftFields(
    L10n l10n,
    TenturaTokens tt,
    TextTheme textTheme,
  ) {
    final canEdit = _canEditDraft;
    final photo = _photo;
    final emoji = _emoji;
    return [
      Text(l10n.personCreateSubtitle),
      SizedBox(height: tt.sectionGap),
      Row(
        children: [
          PopupMenuButton<_DraftAvatarAction>(
            enabled: canEdit,
            padding: EdgeInsets.zero,
            iconSize: kMinInteractiveDimension,
            tooltip: l10n.personCreateAvatar,
            onSelected: _editAvatar,
            itemBuilder: (_) => [
              PopupMenuItem(
                value: _DraftAvatarAction.emoji,
                child: Text(l10n.composerEmojiButtonTooltip),
              ),
              PopupMenuItem(
                value: _DraftAvatarAction.photo,
                child: Text(
                  photo == null ? l10n.personPhotoAdd : l10n.personPhotoChange,
                ),
              ),
              if (photo != null || emoji != null)
                PopupMenuItem(
                  value: _DraftAvatarAction.remove,
                  child: Text(l10n.personCreateAvatarRemove),
                ),
            ],
            icon: photo == null
                ? PrivatePersonAvatar.phantom(
                    size: kMinInteractiveDimension,
                    displayName: _name,
                    emoji: emoji,
                  )
                : ClipOval(
                    child: Image.memory(
                      photo.bytes,
                      width: kMinInteractiveDimension,
                      height: kMinInteractiveDimension,
                      fit: BoxFit.cover,
                    ),
                  ),
          ),
          SizedBox(width: tt.avatarTextGap),
          Expanded(
            child: TextField(
              controller: _nameController,
              decoration: InputDecoration(labelText: l10n.personCreateName),
              enabled: canEdit,
              textCapitalization: TextCapitalization.words,
              inputFormatters: const [
                CodePointLengthLimitingTextInputFormatter(kTitleMaxLength),
              ],
              onChanged: (_) => setState(() {
                // Rebuild validation and discard state from the controller.
              }),
            ),
          ),
        ],
      ),
      SizedBox(height: tt.rowGap),
      TenturaAnimatedHeight(
        child: FutureBuilder<void>(
          future: _tagsLoaded,
          builder: (context, snapshot) {
            if (snapshot.hasError) {
              return Text(l10n.errorGenericAction);
            }
            final tags = widget.create.tags;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (tags.isNotEmpty)
                  Text(
                    l10n.constellationTagsSection,
                    style: textTheme.titleSmall,
                  ),
                Wrap(
                  spacing: tt.rowGap,
                  children: [
                    ActionChip(
                      label: Text(l10n.peopleTagsNewTag),
                      onPressed:
                          canEdit &&
                              snapshot.connectionState == ConnectionState.done
                          ? _newTag
                          : null,
                    ),
                    for (final tag in tags)
                      FilterChip(
                        avatar: TagGlyph(
                          glyph: tag.glyph,
                          colorIndex: tag.color,
                        ),
                        label: Text(tag.name),
                        selected: _tagIds.contains(tag.id),
                        onSelected: canEdit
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
                ),
              ],
            );
          },
        ),
      ),
      SizedBox(height: tt.rowGap),
      Align(
        alignment: AlignmentDirectional.centerStart,
        child: TextButton.icon(
          onPressed: canEdit && _note.isEmpty
              ? () => setState(() => _noteExpanded = !_noteExpanded)
              : null,
          icon: Icon(_noteExpanded ? Icons.expand_less : Icons.expand_more),
          label: Text(l10n.personCreateNote),
        ),
      ),
      if (_noteExpanded)
        TextField(
          readOnly: !canEdit,
          minLines: 2,
          maxLines: 4,
          decoration: InputDecoration(
            labelText: l10n.personNoteLabel,
            hintText: l10n.personNoteAddHint,
            errorText: _noteTooLong ? l10n.personNoteTooLong : null,
          ),
          onChanged: (note) => setState(() => _note = note),
        ),
    ];
  }

  List<Widget> _inviteFields(
    L10n l10n,
    TenturaTokens tt,
    _InviteStep step,
    TextTheme textTheme,
  ) {
    final warning = [
      for (final field in step.saved.failures.keys)
        switch (field) {
          PhantomCreationField.tags => l10n.personCreateTagsNotSaved,
          PhantomCreationField.note => l10n.personCreateNoteNotSaved,
          PhantomCreationField.photo => l10n.personCreatePhotoNotSaved,
        },
    ].join('\n');

    return [
      if (warning.isNotEmpty) ...[
        _status(warning, TenturaTone.warn),
        TextButton(
          onPressed: _busy ? null : _save,
          child: Text(l10n.personCreateRetry),
        ),
        SizedBox(height: tt.sectionGap),
      ],
      Text(l10n.personCreateInviteQuestion, style: textTheme.titleSmall),
      SizedBox(height: tt.tightGap),
      Text(l10n.personCreateInviteBody),
      SizedBox(height: tt.sectionGap),
      TextField(
        controller: _invite,
        enabled: !_busy,
        decoration: InputDecoration(labelText: l10n.personCreateInviteLabel),
        minLines: 2,
        maxLines: 3,
      ),
      if (step.feedback case final _InviteDelivered delivery) ...[
        SizedBox(height: tt.rowGap),
        _status(
          switch (delivery) {
            _InviteDelivered.sent => l10n.personCreateInviteSent,
            _InviteDelivered.copied => l10n.personCreateInviteCopied,
          },
          TenturaTone.good,
        ),
      ],
      if (step.feedback case _InviteClipboardDenied(:final link)) ...[
        SizedBox(height: tt.rowGap),
        _status(l10n.personCreateClipboardDenied, TenturaTone.danger),
        SizedBox(height: tt.tightGap),
        SelectableText(link),
      ],
      if (step.feedback case _InviteLinkFailed(:final action)) ...[
        SizedBox(height: tt.rowGap),
        _status(
          l10n.personCreateInviteFailed(_name.trim()),
          TenturaTone.danger,
        ),
        Builder(
          builder: (buttonContext) => TextButton(
            onPressed: _busy
                ? null
                : () => _sendInvite(buttonContext, step, action),
            child: Text(l10n.personCreateRetry),
          ),
        ),
      ],
    ];
  }

  Widget _status(String text, TenturaTone tone) => Semantics(
    liveRegion: true,
    child: TenturaStatusText(text, tone: tone, maxLines: null),
  );

  List<Widget> _inviteActions(L10n l10n, _InviteStep step) => [
    if (step.delivered)
      FilledButton(
        onPressed: _busy ? null : _close,
        child: Text(l10n.personCreateDone),
      )
    else
      Builder(
        builder: (buttonContext) => FilledButton(
          onPressed: _busy
              ? null
              : () => _sendInvite(buttonContext, step, _InviteAction.share),
          child: Text(l10n.personCreateSendInvite),
        ),
      ),
    if (step.delivered)
      Builder(
        builder: (buttonContext) => OutlinedButton(
          onPressed: _busy
              ? null
              : () => _sendInvite(buttonContext, step, _InviteAction.share),
          child: Text(l10n.personCreateSendAgain),
        ),
      )
    else
      OutlinedButton(
        onPressed: _busy
            ? null
            : () => _sendInvite(context, step, _InviteAction.copy),
        child: Text(l10n.personCopyLink),
      ),
    if (!step.delivered)
      TextButton(
        onPressed: _busy ? null : _close,
        child: Text(l10n.personCreateNotNow),
      ),
  ];

  List<Widget> _draftActions(L10n l10n) => [
    FilledButton(
      onPressed: !_busy && !_noteTooLong && _validName != null ? _save : null,
      child: Text(l10n.personCreateAddToMap),
    ),
    TextButton(
      onPressed: _canEditDraft ? _importContacts : null,
      child: Text(l10n.personCreateImportContacts),
    ),
  ];

  Widget _footer(L10n l10n, TenturaTokens tt, List<Widget> actions) =>
      SnackBarClearance(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_inviteStep == null)
              if (_saveError case final message?) ...[
                _status(message, TenturaTone.danger),
                SizedBox(height: tt.rowGap),
              ],
            TenturaActionGroup(alignment: WrapAlignment.end, children: actions),
          ],
        ),
      );

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final tt = context.tt;
    final textTheme = Theme.of(context).textTheme;
    final step = _inviteStep;
    final actions = step == null
        ? _draftActions(l10n)
        : _inviteActions(l10n, step);

    return TenturaSheetDismissGuard(
      isDirty: _isDirty,
      canDismiss: !_busy,
      child: Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: LayoutBuilder(
          builder: (context, constraints) {
            // A soft keyboard leaves little height: keep only the primary
            // action pinned, so the focused field has room above it.
            final pinPrimary = constraints.maxHeight >= _kPinPrimaryMinHeight;
            final pinAll = constraints.maxHeight >= _kPinAllMinHeight;
            final pinned = [
              actions.first,
              if (pinAll) ...actions.skip(1),
            ];
            return Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: SingleChildScrollView(
                    controller: _scroll,
                    padding: tt.cardPadding,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        TenturaSheetHeader(
                          title: step == null
                              ? l10n.personCreateTitle
                              : l10n.personAddedToMapHeading(_name.trim()),
                          titleFocusNode: step == null ? null : _savedHeading,
                          closeEnabled: !_busy,
                          onClose: _close,
                          padding: EdgeInsets.zero,
                        ),
                        SizedBox(height: tt.rowGap),
                        if (step == null)
                          ..._draftFields(l10n, tt, textTheme)
                        else
                          ..._inviteFields(l10n, tt, step, textTheme),
                        if (!pinPrimary) ...[
                          SizedBox(height: tt.sectionGap),
                          _footer(l10n, tt, pinned),
                        ],
                        if (!pinAll) ...actions.skip(1),
                      ],
                    ),
                  ),
                ),
                if (pinPrimary)
                  Padding(
                    padding: pinAll
                        ? tt.cardPadding
                        : tt.cardPadding.copyWith(
                            top: tt.tightGap,
                            bottom: tt.tightGap,
                          ),
                    child: _footer(l10n, tt, pinned),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// Sheet heights below which the footer gives room back to the fields.
const _kPinPrimaryMinHeight = kMinInteractiveDimension * 4;
const _kPinAllMinHeight = kMinInteractiveDimension * 9;
