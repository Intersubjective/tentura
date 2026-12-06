import 'package:flutter/foundation.dart' show AsyncCallback;
import 'package:flutter/material.dart';
import 'package:tentura/app/di/phantom_actions.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/util/ui_utils.dart';

import '../../domain/entity/person_note.dart';
import 'private_avatar_error.dart';

enum _AvatarAction { chooseEmoji, removeEmoji, changePhoto, removePhoto }

class PrivateAvatarActions extends StatefulWidget {
  const PrivateAvatarActions({
    required this.subject,
    required this.hasPhoto,
    required this.onChanged,
    this.enabled = true,
    this.emojiActions,
    super.key,
  });

  final PersonNoteSubject subject;
  final bool hasPhoto;
  final Future<void> Function() onChanged;
  final bool enabled;
  final ({AsyncCallback choose, AsyncCallback? remove})? emojiActions;

  @override
  State<PrivateAvatarActions> createState() => _PrivateAvatarActionsState();
}

class _PrivateAvatarActionsState extends State<PrivateAvatarActions> {
  bool _busy = false;

  Future<void> _change({required bool remove}) async {
    if (_busy) return;
    final subject = widget.subject;
    final onChanged = widget.onChanged;
    setState(() => _busy = true);
    try {
      if (remove) {
        await removePrivatePersonAvatar(subject);
      } else {
        final photo = await pickPhantomImage();
        if (photo == null || !mounted) return;
        await uploadPrivatePersonAvatar(subject, photo);
      }
      await onChanged();
    } on Exception catch (error, trace) {
      if (mounted) {
        final l10n = L10n.of(context)!;
        showSnackBar(
          context,
          text: privateAvatarErrorMessage(l10n, error),
          isError: true,
          error: error,
          stackTrace: trace,
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final changePhoto = widget.hasPhoto
        ? l10n.personPhotoChange
        : l10n.personPhotoAdd;
    final photoIcon = widget.hasPhoto
        ? Icons.image_outlined
        : Icons.add_a_photo_outlined;
    final enabled = widget.enabled && !_busy;
    final emojiActions = widget.emojiActions;
    if (emojiActions != null) {
      return PopupMenuButton<_AvatarAction>(
        tooltip: l10n.personCreateAvatar,
        icon: Icon(photoIcon),
        enabled: enabled,
        onSelected: (action) async {
          switch (action) {
            case _AvatarAction.chooseEmoji:
              await emojiActions.choose();
            case _AvatarAction.removeEmoji:
              await emojiActions.remove?.call();
            case _AvatarAction.changePhoto:
              await _change(remove: false);
            case _AvatarAction.removePhoto:
              await _change(remove: true);
          }
        },
        itemBuilder: (_) => [
          PopupMenuItem(
            value: _AvatarAction.chooseEmoji,
            child: Text(l10n.personEmojiChoose),
          ),
          if (emojiActions.remove != null)
            PopupMenuItem(
              value: _AvatarAction.removeEmoji,
              child: Text(l10n.personEmojiRemove),
            ),
          PopupMenuItem(
            value: _AvatarAction.changePhoto,
            child: Text(changePhoto),
          ),
          if (widget.hasPhoto)
            PopupMenuItem(
              value: _AvatarAction.removePhoto,
              child: Text(l10n.personPhotoRemove),
            ),
        ],
      );
    }
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          tooltip: changePhoto,
          onPressed: enabled ? () => _change(remove: false) : null,
          icon: Icon(photoIcon),
        ),
        if (widget.hasPhoto)
          IconButton(
            tooltip: l10n.personPhotoRemove,
            onPressed: enabled ? () => _change(remove: true) : null,
            icon: const Icon(Icons.delete_outline),
          ),
      ],
    );
  }
}
