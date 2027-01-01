import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import 'package:tentura/consts.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/contacts/contact_name_overlay.dart';
import 'package:tentura/domain/util/availability_presets.dart';
import 'package:tentura/features/people_tags/ui/widget/person_menu.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';
import 'package:tentura/ui/widget/self_user_highlight.dart';

import '../../domain/entity/candidate_involvement.dart';
import '../../domain/entity/forward_candidate.dart';
import '../model/forward_recipient_row_host.dart';
import 'forward_person_avatar.dart';
import 'forward_recipient_personal_note_slot.dart';

/// One recipient: avatar, name, optional caption, checkbox. On a wide
/// window the checkbox comes first ([checkboxFirst]). The avatar opens the
/// person card, the rest of the row selects. A control that does not
/// apply is absent and takes no width.
class ForwardRecipientRow extends StatelessWidget {
  const ForwardRecipientRow({
    required this.candidate,
    required this.host,
    required this.isSelected,
    required this.onToggle,
    this.onOpenDetails,
    this.personalNotePreview,
    this.isPersonalNoteExpanded = false,
    this.onOpenPersonalNote,
    this.todayUtc,
    this.isPost = false,
    this.match,
    this.checkboxFirst = false,
    this.peopleTagsEnabled = kPeopleTagsEnabled,
    super.key,
  });

  static const double minHeight = 56;
  static const double _slot = kMinInteractiveDimension;

  /// Offers the person menu ("Add to tag…") on other people's rows; off with
  /// the feature gate.
  final bool peopleTagsEnabled;

  /// The forwarded beacon is a Post: its author is the Post's author (#501).
  final bool isPost;

  /// The checkbox before the avatar, in one column with those of the section
  /// headers; a row without a checkbox keeps its place.
  final bool checkboxFirst;
  final Widget? match;

  final ForwardCandidate candidate;
  final ForwardRecipientRowHost host;
  final bool isSelected;
  final VoidCallback? onToggle;
  final VoidCallback? onOpenDetails;

  final String? personalNotePreview;
  final bool isPersonalNoteExpanded;

  /// Opens this recipient's note; null where the row takes no note.
  final VoidCallback? onOpenPersonalNote;

  /// UTC calendar date for availability; defaults to [availabilityTodayUtc].
  final DateTime? todayUtc;

  @override
  Widget build(BuildContext context) {
    final tt = context.tt;
    final l10n = L10n.of(context)!;
    final today = todayUtc ?? availabilityTodayUtc();
    final canSelectNew = candidate.canForwardToOn(today);
    final selectable =
        onToggle != null &&
        forwardRecipientCheckboxEnabled(
          candidate: candidate,
          todayUtc: today,
          isSelected: isSelected,
        );
    final caption = forwardRecipientCaption(
      candidate: candidate,
      host: host,
      todayUtc: today,
      l10n: l10n,
      isPost: isPost,
    );
    final profile = profileWithContactOverlay(candidate.profile);
    final hasPersonMenu =
        peopleTagsEnabled &&
        !candidate.isPlaceholder &&
        !SelfUserHighlight.profileIsSelf(
          candidate.profile,
          context.read<ProfileCubit>().state.profile.id,
        );
    // Large text wraps instead of hiding words behind an ellipsis.
    final largeText = MediaQuery.textScalerOf(context).scale(1) > 1.3;
    final muted =
        !canSelectNew && candidate.involvement == CandidateInvolvement.unseen;

    final name = BlocBuilder<ProfileCubit, ProfileState>(
      buildWhen: (p, c) => p.profile.id != c.profile.id,
      builder: (context, state) => Text(
        SelfUserHighlight.displayName(l10n, profile, state.profile.id),
        maxLines: largeText ? null : 2,
        overflow: largeText ? null : TextOverflow.ellipsis,
        style: SelfUserHighlight.nameStyle(
          Theme.of(context),
          TenturaText.titleSmall(muted ? tt.textMuted : tt.text),
          SelfUserHighlight.profileIsSelf(candidate.profile, state.profile.id),
        ),
      ),
    );

    final showsNote =
        onOpenPersonalNote != null &&
        isSelected &&
        canSelectNew &&
        !isPersonalNoteExpanded;

    final checkbox = !selectable
        ? null
        : ForwardRowCheckbox(
            key: TestIds.key(TestIds.forwardRecipientCheckbox(candidate.id)),
            identifier: TestIds.forwardRecipientCheckbox(candidate.id),
            name: profile.shownName,
            value: isSelected,
            onTap: onToggle!,
          );
    final note = showsNote
        ? ForwardRecipientPersonalNoteSlot(
            recipientName: profile.shownName,
            notePreview: personalNotePreview,
            onOpenNote: onOpenPersonalNote!,
          )
        : null;
    final avatar = _avatar(context, l10n, profile.shownName);

    Widget row = TenturaListRow(
      key: TestIds.key(TestIds.forwardRecipient(candidate.id)),
      inset: checkboxFirst
          ? TenturaListRowInset.none
          : TenturaListRowInset.screen,
      minHeight: minHeight,
      verticalPadding: tt.tightGap,
      selected: isSelected,
      onTap: selectable ? onToggle : null,
      leading: checkboxFirst
          ? Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                checkbox ?? const SizedBox.square(dimension: _slot),
                avatar,
              ],
            )
          : avatar,
      title: name,
      subtitle: caption == null
          ? match
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ForwardRecipientCaptionText(
                  caption,
                  wrap: caption.wrap || largeText,
                ),
                ?match,
              ],
            ),
      trailing: checkboxFirst
          ? note
          : checkbox == null
          ? null
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (note != null) Flexible(child: note),
                checkbox,
              ],
            ),
    );

    // The person menu owns the secondary tap; without it a secondary click
    // opens the card.
    row = hasPersonMenu
        ? PersonMenuGestures(
            enabled: true,
            personId: candidate.id,
            child: row,
          )
        : Listener(
            onPointerDown: (event) {
              if (event.buttons == kSecondaryMouseButton) {
                onOpenDetails?.call();
              }
            },
            child: row,
          );

    return RepaintBoundary(
      child: Semantics(
        identifier: TestIds.forwardRecipient(candidate.id),
        child: row,
      ),
    );
  }

  Widget _avatar(BuildContext context, L10n l10n, String name) {
    var face = buildForwardPersonAvatar(context, candidate);
    if (forwardRecipientBadge(candidate) case final badge?) {
      face = TenturaAvatarBadge(
        icon: badge.icon,
        color: tenturaToneColor(context.tt, badge.tone),
        child: face,
      );
    }
    final open = onOpenDetails;
    if (open == null) return face;
    final details = l10n.forwardPickerCandidateDetailsTooltip;
    return Semantics(
      container: true,
      button: true,
      label: name.isEmpty ? details : '$name: $details',
      excludeSemantics: true,
      onTap: open,
      child: Tooltip(
        message: details,
        // Hover only: a long press on the row opens the person menu.
        triggerMode: TooltipTriggerMode.manual,
        child: SizedBox.square(
          dimension: _slot,
          child: InkWell(
            key: TestIds.key(TestIds.forwardRecipientDetails(candidate.id)),
            onTap: open,
            customBorder: const CircleBorder(),
            child: Center(child: face),
          ),
        ),
      ),
    );
  }
}

/// A [ForwardRecipientCaption] as text: the status in its tone, the rest
/// muted. [TenturaStatusText] paints one tone, so it cannot show both.
class ForwardRecipientCaptionText extends StatelessWidget {
  const ForwardRecipientCaptionText(
    this.caption, {
    this.wrap = false,
    super.key,
  });

  final ForwardRecipientCaption caption;

  /// Shows every line instead of cutting the text at one.
  final bool wrap;

  @override
  Widget build(BuildContext context) {
    final tt = context.tt;
    final status = caption.status;
    final detail = caption.detail;
    return Text.rich(
      TextSpan(
        style: TenturaText.bodySmall(tt.textMuted),
        children: [
          if (status != null)
            TextSpan(
              text: status,
              style: TenturaText.status(tenturaToneColor(tt, caption.tone)),
            ),
          if (detail != null)
            TextSpan(text: status == null ? detail : ' · $detail'),
        ],
      ),
      maxLines: wrap ? null : 1,
      overflow: wrap ? null : TextOverflow.ellipsis,
    );
  }
}

/// The picker's checkbox: of one person, or of a whole section, which can be
/// picked in part.
class ForwardRowCheckbox extends StatelessWidget {
  const ForwardRowCheckbox({
    required this.name,
    required this.value,
    required this.onTap,
    this.identifier,
    super.key,
  });

  final String? identifier;

  /// Whom it picks: every row's checkbox used to read just "Select".
  final String name;

  /// Null when only some of the section are picked.
  final bool? value;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tt = context.tt;
    final l10n = L10n.of(context)!;
    // Named after the person, as a checkbox: "Vadim, checkbox, checked".
    // The action word (Select / Remove) rides `onTapHint`, which only
    // Android TalkBack speaks; web and iOS read the checkbox state alone.
    // A profile with no name falls back to the action word, so the box is
    // never announced as a bare "checkbox".
    final isSelected = value ?? true;
    final actionWord = value ?? false
        ? l10n.forwardCandidateRemove
        : l10n.forwardCandidateSelect;
    return Semantics(
      container: true,
      identifier: identifier,
      label: name.isNotEmpty ? name : actionWord,
      checked: value ?? false,
      mixed: value == null,
      enabled: true,
      onTapHint: actionWord,
      child: InkWell(
        onTap: onTap,
        customBorder: const CircleBorder(),
        child: SizedBox.square(
          dimension: kMinInteractiveDimension,
          child: Center(
            child: Container(
              width: 20,
              height: 20,
              decoration: BoxDecoration(
                color: isSelected ? tt.info : Colors.transparent,
                borderRadius: BorderRadius.circular(TenturaRadii.accentBar),
                // The hairline border colour (~1.3:1) left rows looking
                // unselectable; an empty box uses the Material 3
                // unselected-control weight.
                border: Border.all(
                  color: isSelected ? tt.info : tt.textMuted,
                  width: isSelected ? 1 : 2,
                ),
              ),
              child: isSelected
                  ? Icon(
                      value == null ? Icons.remove : Icons.check,
                      size: 14,
                      color: tt.surface,
                    )
                  : null,
            ),
          ),
        ),
      ),
    );
  }
}
