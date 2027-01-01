import 'dart:async';

import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/people_tags/domain/entity/people_tags_entities.dart';
import 'package:tentura/features/people_tags/domain/use_case/people_tags_case.dart';
import 'package:tentura/features/phantoms/domain/entity/phantom.dart';
import 'package:tentura/features/phantoms/domain/exception.dart';
import 'package:tentura/features/phantoms/ui/widget/phantom_invite_presentation.dart';
import 'package:tentura/features/phantoms/ui/widget/private_person_avatar.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/util/ui_utils.dart';
import 'package:tentura/ui/widget/relative_timestamp_ticker.dart';

import 'invite_copy_link_button.dart';

class PeopleWithoutAccounts extends StatelessWidget {
  const PeopleWithoutAccounts({
    required this.people,
    required this.onInviteChanged,
    required this.onOpenPerson,
    super.key,
  });

  final List<Phantom> people;
  final Future<void> Function() onInviteChanged;
  final ValueChanged<Phantom> onOpenPerson;

  @override
  Widget build(BuildContext context) {
    if (people.isEmpty) return const SizedBox.shrink();
    final tags = GetIt.I<PeopleTagsCase>();
    return StreamBuilder<void>(
      stream: tags.changes,
      builder: (context, _) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TenturaSectionHeader(
            spacing: SectionSpacing.separated,
            label: L10n.of(context)!.peopleWithoutAccounts,
            count: people.length,
          ),
          TenturaTechCard(
            padding: EdgeInsets.zero,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final (index, person) in people.indexed) ...[
                  if (index > 0) const Divider(height: 1),
                  _PersonRow(
                    key: ValueKey(person.id),
                    person: person,
                    tags: [
                      for (final tag in tags.tags)
                        if (person.ownTagIds.contains(tag.id)) tag,
                    ],
                    onInviteChanged: onInviteChanged,
                    onTap: () => onOpenPerson(person),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _PersonRow extends StatefulWidget {
  const _PersonRow({
    required this.person,
    required this.tags,
    required this.onInviteChanged,
    required this.onTap,
    super.key,
  });

  final Phantom person;
  final List<PersonTag> tags;
  final Future<void> Function() onInviteChanged;
  final VoidCallback onTap;

  @override
  State<_PersonRow> createState() => _PersonRowState();
}

class _PersonRowState extends State<_PersonRow> {
  bool _copying = false;

  Future<void> _copy() async {
    if (_copying) return;
    final person = widget.person;
    final onInviteChanged = widget.onInviteChanged;
    setState(() => _copying = true);
    try {
      await copyPhantomInviteLink(context, id: person.id);
      await onInviteChanged();
    } on Exception catch (error, trace) {
      if (!mounted) return;
      final l10n = L10n.of(context)!;
      final joining = error is PhantomJoiningException;
      showSnackBar(
        context,
        text: joining
            ? l10n.personPanelJoining(person.displayName)
            : l10n.errorGenericAction,
        isError: !joining,
        error: joining ? null : error,
        stackTrace: trace,
      );
    } finally {
      if (mounted) setState(() => _copying = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final tt = context.tt;
    final person = widget.person;
    return LayoutBuilder(
      builder: (context, constraints) => TenturaListRow(
        inset: TenturaListRowInset.card,
        minHeight: tt.listRowHeight,
        verticalPadding: tt.cardGap,
        onTap: widget.onTap,
        leading: ExcludeSemantics(
          child: PrivatePersonAvatar.phantom(
            size: tt.avatarSize,
            displayName: person.displayName,
            objectKey: person.privateAvatarObjectKey,
            emoji: person.emoji,
            backgroundColor: tt.neutralCounter,
            initialsSwatch: TenturaSwatch(
              container: tt.neutralCounter,
              onContainer: tt.onNeutralCounter,
            ),
          ),
        ),
        title: Text(
          person.displayName,
          style: TenturaText.titleSmall(
            Theme.of(context).colorScheme.onSurface,
          ),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        subtitle: RelativeTimestampTicker(
          builder: (_) => TenturaStatusText(
            phantomInviteAge(person, RelativeTimestampTicker.now(), l10n) ??
                l10n.personInviteNotSent,
            maxLines: null,
          ),
        ),
        supporting: widget.tags.isEmpty
            ? null
            : LayoutBuilder(
                builder: (context, constraints) =>
                    _tagLine(context, constraints.maxWidth),
              ),
        trailing: buildInviteCopyLinkButton(
          context,
          name: person.displayName,
          rowWidth: constraints.maxWidth,
          onPressed: _copying ? null : () => unawaited(_copy()),
        ),
      ),
    );
  }

  Widget _tagLine(BuildContext context, double width) {
    final tags = widget.tags;
    final tt = context.tt;
    final gap = tt.tightGap;
    final countStyle = TenturaText.labelSmall(tt.textMuted);
    double countWidth(int count) => count == 0
        ? 0
        : TenturaTopBarControl.textWidth(context, '+$count', countStyle);

    var visible = 0;
    var used = 0.0;
    for (final (index, tag) in tags.indexed) {
      used +=
          (index == 0 ? 0 : gap) +
          PersonTagChip.readOnlyWidth(context, tag.name);
      if (used > width) break;
      final remaining = tags.length - index - 1;
      if (remaining == 0 || used + gap + countWidth(remaining) <= width) {
        visible = index + 1;
      }
    }

    // Keep an ellipsized first tag if its natural width would hide all tags.
    if (visible == 0) {
      final remaining = tags.length - 1;
      final available =
          width - (remaining == 0 ? 0 : gap + countWidth(remaining));
      if (available > PersonTagChip.readOnlyWidth(context, '')) visible = 1;
    }
    final hidden = tags.length - visible;
    final chipLimit = width - (hidden == 0 ? 0 : gap + countWidth(hidden));
    return Row(
      mainAxisSize: MainAxisSize.min,
      spacing: gap,
      children: [
        for (final tag in tags.take(visible))
          PersonTagChip(
            glyph: tag.glyph,
            name: tag.name,
            colorIndex: tag.color,
            maxWidth: chipLimit,
          ),
        if (hidden > 0)
          Flexible(
            child: Text(
              '+$hidden',
              style: countStyle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
      ],
    );
  }
}
