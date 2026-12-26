import 'package:flutter/material.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/app/di/phantom_actions.dart';
import 'package:tentura/domain/capability/person_capability_cues.dart';
import 'package:tentura/features/emoji/ui/widget/emoji_picker_button.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/features/profile_view/ui/dialog/edit_capabilities_dialog.dart';
import 'package:tentura/features/people_tags/domain/entity/people_tags_entities.dart';
import 'package:tentura/features/people_tags/domain/use_case/people_tags_case.dart';
import 'package:tentura/features/people_tags/ui/widget/person_tags_block.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/util/string_input_validator.dart';
import 'package:tentura/ui/util/ui_utils.dart';

import '../../domain/entity/person_note.dart';
import '../../domain/entity/phantom.dart';
import '../../domain/exception.dart';
import 'phantom_invite_presentation.dart';
import 'person_notes_block.dart';
import 'private_avatar_actions.dart';
import 'private_person_avatar.dart';

typedef _EditablePhantom = ({
  Phantom person,
  List<PersonTag> tags,
  DateTime nowUtc,
  List<({String id, String name})> Function() linkCandidates,
  Future<void> Function() onChanged,
  VoidCallback? onSuggestTie,
});

class PhantomContextPanel extends StatefulWidget {
  const PhantomContextPanel({
    required Phantom person,
    required List<PersonTag> tags,
    required DateTime nowUtc,
    required List<({String id, String name})> Function() linkCandidates,
    required Future<void> Function() onChanged,
    required this.onClose,
    this.ties,
    this.onUnlink,
    VoidCallback? onSuggestTie,
    super.key,
  }) : _editable = (
         person: person,
         tags: tags,
         nowUtc: nowUtc,
         linkCandidates: linkCandidates,
         onChanged: onChanged,
         onSuggestTie: onSuggestTie,
       ),
       _summary = null;

  /// A forward can still refer to a linked entry after it leaves the Field.
  const PhantomContextPanel.summary({
    required String displayName,
    required String status,
    required this.onClose,
    super.key,
  }) : ties = null,
       onUnlink = null,
       _editable = null,
       _summary = (displayName, status);

  final _EditablePhantom? _editable;
  final (String, String)? _summary;
  final VoidCallback onClose;
  final VoidCallback? onUnlink;
  final Widget? ties;

  @override
  State<PhantomContextPanel> createState() => _PhantomContextPanelState();
}

class _PhantomContextPanelState extends State<PhantomContextPanel>
    with StringInputValidator {
  bool _busy = false;

  Future<void> _run(
    _EditablePhantom entry,
    Future<bool> Function() action,
  ) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      if (await action()) await entry.onChanged();
    } on Exception catch (error, trace) {
      if (mounted) {
        final l10n = L10n.of(context)!;
        final joining = error is PhantomJoiningException;
        showSnackBar(
          context,
          text: joining
              ? l10n.personPanelJoining(entry.person.displayName)
              : l10n.errorGenericAction,
          // The joining status includes a private name. Error bars log copy.
          isError: !joining,
          isFloating: joining,
          error: joining ? null : error,
          stackTrace: trace,
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<bool> _copy(String id, {required bool rotate}) async {
    if (rotate) {
      final l10n = L10n.of(context)!;
      final confirmed = await TenturaConfirmDialog.show(
        context: context,
        title: l10n.personPanelNewLink,
        content: l10n.personPanelNewLinkWarning,
        cancelLabel: l10n.buttonCancel,
        confirmLabel: l10n.personPanelNewLink,
      );
      if (!mounted || confirmed != true) return false;
    }
    await copyPhantomInviteLink(context, id: id, rotate: rotate);
    return true;
  }

  Future<bool> _rename(Phantom person) async {
    final l10n = L10n.of(context)!;
    final name = await TenturaTextPromptDialog.show<String>(
      context: context,
      title: l10n.renameContactMenuItem,
      initialValue: person.displayName,
      decoration: InputDecoration(
        labelText: l10n.renameContactFieldLabel,
        errorMaxLines: 3,
      ),
      validator: (value) => displayNameValidator(l10n, value?.trim()),
      confirmLabel: l10n.buttonSave,
      onSubmit: (value) async => value.trim(),
    );
    if (!mounted || name == null) return false;
    return _saveIdentity(person, name: name, emoji: person.emoji);
  }

  Future<bool> _editCapabilities(Phantom person) async {
    final labels = await PhantomActions.fetchCapabilityLabels(person.id);
    if (!mounted || widget._editable?.person.id != person.id) return false;

    var saved = false;
    await EditCapabilitiesDialog.show(
      context,
      subjectId: person.id,
      subjectName: person.displayName,
      currentVisible: [
        for (final slug in labels)
          CapabilityWithSource(slug: slug, hasManualLabel: true),
      ],
      disclosure: L10n.of(context)!.phantomCapabilityTagsDisclosure,
      onSave: (slugs) => PhantomActions.setCapabilityLabels(
        phantomId: person.id,
        slugs: slugs,
      ),
      onSaved: (_, _) => saved = true,
    );
    return saved;
  }

  Future<bool> _chooseEmoji(Phantom person) async {
    final emoji = await showSingleEmojiPicker(context);
    if (!mounted || emoji == null) return false;
    final current = widget._editable?.person;
    if (current == null || current.id != person.id) return false;
    return _saveIdentity(current, name: current.displayName, emoji: emoji);
  }

  Future<bool> _saveIdentity(
    Phantom person, {
    required String name,
    required String? emoji,
  }) async {
    await PhantomActions().rename(
      id: person.id,
      name: name,
      emoji: emoji,
    );
    return true;
  }

  Future<bool> _link(_EditablePhantom entry) async {
    final userId = await pickPersonToLink(context, entry.linkCandidates());
    if (!mounted || userId == null) return false;
    await PhantomActions().link(phantomId: entry.person.id, userId: userId);
    return true;
  }

  Future<bool> _attachRequest(_EditablePhantom entry) async {
    final viewer = context.read<ProfileCubit>().state.profile;
    final candidates = await PhantomActions.forwardableRequests(
      viewer.id,
      entry.nowUtc,
    );
    if (!mounted) return false;
    final l10n = L10n.of(context)!;
    final personId = entry.person.id;
    final requestId = await pickPlaceholderForwardItem(
      context,
      title: l10n.personAttachRequest,
      empty: l10n.personNoForwardableRequests,
      items: candidates,
    );
    if (!mounted || requestId == null) return false;
    await sharePlaceholderRequest(
      context,
      phantomId: personId,
      beaconId: requestId,
    );
    return true;
  }

  Future<bool> _remove(Phantom person) async {
    final l10n = L10n.of(context)!;
    final confirmed = await TenturaConfirmDialog.show(
      context: context,
      title: l10n.personPanelRemoveTitle,
      content: l10n.personPanelRemoveBody(person.displayName),
      cancelLabel: l10n.buttonCancel,
      confirmLabel: l10n.buttonRemove,
    );
    if (!mounted || confirmed != true) return false;
    await PhantomActions().delete(id: person.id);
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final theme = Theme.of(context);
    final tt = context.tt;
    final editable = widget._editable;
    final person = editable?.person;
    final (displayName, status) = switch ((editable, widget._summary)) {
      (final entry?, _) => (
        entry.person.displayName,
        [
          l10n.constellationPhantomStatus,
          ?phantomInviteAge(entry.person, entry.nowUtc, l10n),
        ].join(' · '),
      ),
      (_, final summary?) => summary,
      _ => throw StateError('A person panel needs an entry or a summary'),
    };

    return Material(
      color: theme.colorScheme.surfaceContainerHigh,
      borderRadius: BorderRadius.circular(tt.cardRadius),
      child: SingleChildScrollView(
        padding: tt.cardPadding,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TenturaSheetHeader(
              title: displayName,
              padding: EdgeInsets.zero,
              leadingGap: tt.avatarTextGap,
              leading: PrivatePersonAvatar.phantom(
                objectKey: person?.privateAvatarObjectKey,
                size: tt.avatarSize,
                displayName: displayName,
                emoji: person?.emoji,
                backgroundColor: theme.colorScheme.surfaceContainer,
              ),
              trailingGap: 0,
              trailing: editable != null && person != null
                  ? PrivateAvatarActions(
                      subject: PhantomNoteSubject(person.id),
                      hasPhoto: person.hasPrivateAvatar,
                      onChanged: editable.onChanged,
                      enabled: !_busy,
                      emojiActions: (
                        choose: () =>
                            _run(editable, () => _chooseEmoji(person)),
                        remove: person.emoji?.isNotEmpty ?? false
                            ? () => _run(
                                editable,
                                () => _saveIdentity(
                                  person,
                                  name: person.displayName,
                                  emoji: null,
                                ),
                              )
                            : null,
                      ),
                    )
                  : null,
              onClose: widget.onClose,
            ),
            TenturaStatusText(status, maxLines: null),
            if (person?.inviteState == PhantomInviteState.none)
              TenturaStatusText(l10n.personInviteNotSent, maxLines: null),
            if (editable != null) ..._details(context, editable),
          ],
        ),
      ),
    );
  }

  List<Widget> _details(BuildContext context, _EditablePhantom entry) {
    final person = entry.person;
    final l10n = L10n.of(context)!;
    final theme = Theme.of(context);
    final tt = context.tt;
    return [
      for (final detail in [...person.emails, ...person.phones])
        TenturaStatusText(detail, maxLines: null),
      if (person.removalRequested)
        TenturaStatusText(
          l10n.personPanelRemovalRequested,
          maxLines: null,
        ),
      for (final request in person.removalRequests)
        TenturaStatusText(
          l10n.personPanelNamedRemovalRequest(
            request.askerDisplayName,
            person.displayName,
          ),
          maxLines: null,
        ),
      if (GetIt.I.isRegistered<PeopleTagsCase>()) ...[
        SizedBox(height: tt.rowGap),
        PersonTagsBlock.forPlaceholder(
          key: ValueKey(person.id),
          personId: person.id,
          onChanged: entry.onChanged,
        ),
      ] else if (entry.tags.isNotEmpty) ...[
        SizedBox(height: tt.rowGap),
        Wrap(
          spacing: tt.tightGap,
          runSpacing: tt.tightGap,
          children: [
            for (final tag in entry.tags)
              PersonTagChip(
                glyph: tag.glyph,
                name: tag.name,
                colorIndex: tag.color,
              ),
          ],
        ),
      ],
      ?widget.ties,
      PersonNotesBlock(subject: PhantomNoteSubject(person.id)),
      SizedBox(height: tt.sectionGap),
      TenturaActionGroup(
        children: [
          OutlinedButton(
            onPressed: _busy ? null : () => _run(entry, () => _rename(person)),
            child: Text(l10n.renameContactMenuItem),
          ),
        ],
      ),
      Row(
        children: [
          Expanded(child: Text(l10n.phantomCapabilityTagsHeading)),
          TextButton(
            onPressed: _busy
                ? null
                : () => _run(entry, () => _editCapabilities(person)),
            child: Text(l10n.profileEditLabels),
          ),
        ],
      ),
      TenturaActionGroup(
        children: [
          if (entry.onSuggestTie != null)
            OutlinedButton(
              onPressed: _busy ? null : entry.onSuggestTie,
              child: Text(l10n.suggestedTieAction),
            ),
          OutlinedButton(
            onPressed: _busy
                ? null
                : () => _run(entry, () => _copy(person.id, rotate: false)),
            child: Text(l10n.personCreateCopyInvite),
          ),
          OutlinedButton(
            onPressed: _busy || person.inviteState != PhantomInviteState.live
                ? null
                : () => _run(entry, () => _copy(person.id, rotate: true)),
            child: Text(l10n.personPanelNewLink),
          ),
          if (PhantomActions.hasForwardableRequestSource)
            OutlinedButton(
              onPressed: _busy
                  ? null
                  : () => _run(entry, () => _attachRequest(entry)),
              child: Text(l10n.personAttachRequest),
            ),
          TextButton(
            onPressed: _busy ? null : () => _run(entry, () => _link(entry)),
            child: Text(l10n.personPanelLinkExisting),
          ),
          if (widget.onUnlink case final onUnlink?)
            TextButton(
              onPressed: _busy ? null : onUnlink,
              child: Text(l10n.personLinkUnlink),
            ),
          TextButton(
            onPressed: _busy ? null : () => _run(entry, () => _remove(person)),
            style: TextButton.styleFrom(
              foregroundColor: theme.colorScheme.error,
            ),
            child: Text(l10n.personPanelRemove),
          ),
        ],
      ),
    ];
  }
}

Future<String?> pickPersonToLink(
  BuildContext context,
  List<({String id, String name})> people,
) {
  final l10n = L10n.of(context)!;
  return pickPlaceholderForwardItem(
    context,
    title: l10n.personPanelPickExisting,
    empty: l10n.personPanelNoPeople,
    searchHint: l10n.peopleTagsSearchPeople,
    items: people,
  );
}
