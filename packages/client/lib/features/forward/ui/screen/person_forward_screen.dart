import 'dart:async' show unawaited;

import 'package:flutter/material.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import 'package:tentura/app/router/root_router.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/features/profile/ui/widget/profile_unavailable.dart';
import 'package:tentura/features/profile_view/ui/widget/mutual_friends_button.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/util/availability_line.dart';
import 'package:tentura/ui/util/snack_bar_clearance.dart';
import 'package:tentura/ui/widget/beacon_card_primitives.dart';
import 'package:tentura/ui/widget/beacon_identity_tile.dart';
import 'package:tentura/ui/widget/focus_flash_highlight.dart';
import 'package:tentura/ui/widget/help_tag_visibility_notice.dart';
import 'package:tentura/ui/widget/self_user_highlight.dart';

import '../../domain/entity/person_forward_row.dart';
import '../bloc/person_forward_cubit.dart';

@RoutePage()
class PersonForwardScreen extends StatelessWidget implements AutoRouteWrapper {
  const PersonForwardScreen({
    @PathParam('id') this.personId = '',
    super.key,
  });

  final String personId;

  @override
  Widget wrappedRoute(BuildContext context) => BlocProvider(
    create: (_) => PersonForwardCubit(personId: personId),
    child: this,
  );

  @override
  Widget build(BuildContext context) {
    return const PersonForwardPage();
  }
}

class PersonForwardPage extends StatelessWidget {
  const PersonForwardPage({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final tt = context.tt;
    return BlocBuilder<PersonForwardCubit, PersonForwardState>(
      builder: (context, state) {
        final person = state.person;
        final title = person == null
            ? l10n.labelForward
            : l10n.beaconForwardToPersonTitle(person.shownName);
        return Scaffold(
          backgroundColor: tt.bg,
          appBar: TenturaTopBar.of(
            context,
            leading: const AutoLeadingButton(),
            title: Text(title),
            progress: TenturaTopBar.loadingBar(context, state.isLoading),
          ),
          body: SafeArea(
            child: TenturaContentColumn(
              child: personForwardBodyForTest(state: state),
            ),
          ),
        );
      },
    );
  }
}

@visibleForTesting
Widget personForwardBodyForTest({required PersonForwardState state}) =>
    _PersonForwardBody(state: state);

class _PersonForwardBody extends StatelessWidget {
  const _PersonForwardBody({required this.state});

  /// Below this height the note and the create actions scroll with the list.
  static const _pinnedFormMinHeight = 600.0;

  final PersonForwardState state;

  @override
  Widget build(BuildContext context) {
    final tt = context.tt;
    if (state.person == null && state.isLoading) {
      return const Center(child: TenturaCircularProgress(adaptive: true));
    }
    if (state case PersonForwardState(person: null, loadError: final error?)) {
      return buildProfileUnavailable(
        context,
        error: error,
        onRetry: context.read<PersonForwardCubit>().load,
      );
    }

    final person = state.person;
    if (person == null) {
      return const SizedBox.shrink();
    }

    final l10n = L10n.of(context)!;
    final todayUtc = context.select<PersonForwardCubit, DateTime>(
      (cubit) => cubit.todayUtc,
    );
    final availability = person.availability;
    final isPaused = availability.blocksNewRequestsOn(todayUtc);
    final limitedLine = otherAvailabilityStatusLine(
      l10n,
      availability,
      todayUtc,
    );

    final canPick = state.rows.any((row) => row.isEligible);
    // Large text or a low window needs the height for the Requests: there only
    // Send stays pinned and the rest scrolls with them.
    final pinsForm =
        MediaQuery.sizeOf(context).height >= _pinnedFormMinHeight &&
        MediaQuery.textScalerOf(context).scale(1) < 1.3;
    final noteAndNotice = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Note(state: state, enabled: state.canSendOn(todayUtc)),
        SizedBox(height: tt.tightGap),
        helpTagVisibilityNotice(
          context,
          message: l10n.helpTagVisibilityForward,
        ),
      ],
    );
    final createActions = _CreateActions(
      personName: person.shownName,
      personId: person.id,
      enabled: !isPaused,
    );

    final list = ListView(
      padding: EdgeInsets.fromLTRB(
        tt.screenHPadding,
        tt.sectionGap,
        tt.screenHPadding,
        tt.sectionGap,
      ),
      children: [
        if (!state.isPersonReachable) ...[
          TenturaNotice.inset(
            message: l10n.beaconForwardPersonUnreachable(person.shownName),
            child: MutualFriendsButton.onDemand(userId: person.id),
          ),
          SizedBox(height: tt.sectionGap),
        ],
        if (availability.resumeOn case final resumeOn?
            when isPaused && state.isPersonReachable) ...[
          TenturaNotice.inset(
            message: personForwardPausedBanner(
              l10n,
              name: person.shownName,
              resumeOn: resumeOn,
              todayUtc: todayUtc,
            ),
          ),
          SizedBox(height: tt.sectionGap),
        ],
        if (limitedLine != null && !isPaused) ...[
          TenturaStatusText(
            limitedLine,
            tone: TenturaTone.neutral,
            maxLines: null,
            softWrap: true,
          ),
          SizedBox(height: tt.sectionGap),
        ],
        if (state.rows.isNotEmpty) ...[
          TenturaSectionHeader(label: l10n.beaconForwardPersonChoose),
          for (final row in state.rows)
            Padding(
              padding: EdgeInsets.only(bottom: tt.rowGap),
              child: _PersonForwardRowTile(row: row, state: state),
            ),
        ],
        // No form to fill where nothing can be sent: say so, and leave the
        // way on.
        if (!canPick) ...[
          Text(
            l10n.beaconForwardPersonEmpty(person.shownName),
            style: TenturaText.bodySmall(tt.textMuted),
            textAlign: TextAlign.center,
          ),
          SizedBox(height: tt.rowGap),
          createActions,
        ] else if (!pinsForm) ...[
          noteAndNotice,
          SizedBox(height: tt.rowGap),
          createActions,
        ],
      ],
    );
    if (!canPick) return list;

    // #605 (#406): Send and the create actions are pinned under the list in a
    // SnackBarClearance, so the «Request sent» bar (or a taller error bar)
    // floats above them instead of covering the end of a list that cannot
    // scroll it clear.
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(child: list),
        SnackBarClearance(
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              tt.screenHPadding,
              tt.rowGap,
              tt.screenHPadding,
              tt.rowGap,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (pinsForm) ...[
                  noteAndNotice,
                  SizedBox(height: tt.rowGap),
                ],
                TenturaSheetActions(
                  primaryLabel: l10n.beaconForwardPersonSend,
                  onPrimary: state.canSendOn(todayUtc) && !state.isLoading
                      ? () => unawaited(
                          context.read<PersonForwardCubit>().send(),
                        )
                      : null,
                ),
                if (pinsForm) createActions,
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _PersonForwardRowTile extends StatelessWidget {
  const _PersonForwardRowTile({
    required this.row,
    required this.state,
  });

  final PersonForwardRow row;
  final PersonForwardState state;

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final tt = context.tt;
    final enabled = row.isEligible && state.isPersonReachable;
    final alreadySent = row.block == PersonForwardBlock.alreadySent;
    final showForwardEdgeActions = alreadySent && row.isForwardEdgeCancellable;
    final muted = !enabled;
    final subtitle = _rowSubtitle(l10n, row);
    final beacon = row.beacon;
    final title = beacon.title.isEmpty ? l10n.beaconUntitled : beacon.title;
    final author = _authorLine(context, l10n, beacon.author);
    final selected = state.selectedBeaconId == beacon.id;

    void selectBeacon() =>
        context.read<PersonForwardCubit>().selectBeacon(beacon.id);

    void openForward() => unawaited(
      context.router.push(ForwardBeaconRoute(beaconId: beacon.id)),
    );

    final controls = <Widget>[
      if (showForwardEdgeActions) ...[
        IconButton(
          tooltip: l10n.forwardEditAction,
          icon: Icon(
            Icons.edit_outlined,
            size: tt.iconSize,
            color: tt.textMuted,
          ),
          onPressed: openForward,
        ),
        IconButton(
          tooltip: l10n.forwardCancelAction,
          style: IconButton.styleFrom(foregroundColor: tt.warn),
          icon: Icon(Icons.cancel_outlined, size: tt.iconSize),
          onPressed: () => unawaited(
            context.read<PersonForwardCubit>().cancelSelectedOr(beacon.id),
          ),
        ),
      ] else if (row.block == PersonForwardBlock.involvementUnavailable)
        TextButton(
          onPressed: () => unawaited(context.read<PersonForwardCubit>().load()),
          child: Text(l10n.beaconForwardPersonRetry),
        )
      else
        IconButton(
          tooltip: enabled ? title : subtitle,
          onPressed: enabled ? selectBeacon : null,
          icon: Icon(
            selected
                ? Icons.radio_button_checked
                : Icons.radio_button_unchecked,
            color: enabled ? Theme.of(context).colorScheme.primary : null,
          ),
        ),
    ];

    return FocusFlashHighlight(
      active: state.lastDeliveredBeaconId == beacon.id,
      borderRadius: BorderRadius.circular(tt.cardRadius),
      child: BeaconCardShell(
        muted: muted,
        selected: selected,
        onTap: enabled
            ? selectBeacon
            : alreadySent
            ? openForward
            : null,
        tapSemanticsLabel: '',
        bodyMinHeight: 0,
        padding: EdgeInsetsDirectional.only(
          start: tt.cardPadding.left,
          end: tt.tightGap,
          top: tt.tightGap,
          bottom: tt.tightGap,
        ),
        child: Row(
          children: [
            BeaconIdentityTile(
              beacon: beacon,
              size: kBeaconCardHeaderIconSize,
              semanticsIncludeTitle: false,
            ),
            SizedBox(width: tt.avatarTextGap),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TenturaText.titleSmall(
                      muted ? tt.textMuted : tt.text,
                    ),
                  ),
                  // Two texts, so a long reason wraps as a whole under the
                  // author.
                  Wrap(
                    children: [
                      if (author != null)
                        Text(
                          '$author · ',
                          style: TenturaText.bodySmall(tt.textMuted),
                        ),
                      Text(
                        subtitle,
                        style: TenturaText.bodySmall(tt.textMuted),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            ...controls,
          ],
        ),
      ),
    );
  }
}

/// «Author: …», or null while the name is not known.
String? _authorLine(BuildContext context, L10n l10n, Profile author) {
  final viewerId = context.select<ProfileCubit, String>(
    (cubit) => cubit.state.profile.id,
  );
  if (SelfUserHighlight.profileIsSelf(author, viewerId)) {
    return l10n.beaconViewAuthorLineYou;
  }
  final name = author.shownName;
  return name.isEmpty ? null : l10n.beaconViewAuthorLine(name);
}

class _Note extends StatefulWidget {
  const _Note({required this.state, required this.enabled});

  final PersonForwardState state;
  final bool enabled;

  @override
  State<_Note> createState() => _NoteState();
}

class _NoteState extends State<_Note> {
  late final _note = TextEditingController(text: widget.state.note);

  @override
  void didUpdateWidget(covariant _Note oldWidget) {
    super.didUpdateWidget(oldWidget);
    // The field shows the cubit's note: a reset (e.g. after a send) clears it.
    if (_note.text != widget.state.note) {
      _note.text = widget.state.note;
    }
  }

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => TextField(
    controller: _note,
    enabled: widget.enabled,
    onChanged: context.read<PersonForwardCubit>().setNote,
    decoration: InputDecoration(
      hintText: L10n.of(context)!.beaconForwardPersonNoteHint,
    ),
    minLines: 1,
    maxLines: 3,
  );
}

/// A new Request or Post, with this person already picked.
class _CreateActions extends StatelessWidget {
  const _CreateActions({
    required this.personName,
    required this.personId,
    required this.enabled,
  });

  final String personName;
  final String personId;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final canCreate =
        enabled &&
        context.select<PersonForwardCubit, bool>(
          (cubit) => cubit.state.isPersonReachable,
        );
    final screen = context.read<ScreenCubit>();
    return Wrap(
      alignment: WrapAlignment.center,
      children: [
        TextButton.icon(
          onPressed: canCreate
              ? () => screen.showBeaconCreateFor(personId)
              : null,
          icon: const Icon(Icons.add),
          label: Text(l10n.beaconForwardPersonNewRequest(personName)),
        ),
        TextButton.icon(
          onPressed: canCreate
              ? () => screen.showPostCreateFor(personId)
              : null,
          icon: const Icon(Icons.add),
          label: Text(l10n.beaconForwardPersonNewPost(personName)),
        ),
      ],
    );
  }
}

String _rowSubtitle(L10n l10n, PersonForwardRow row) => switch (row.block) {
  PersonForwardBlock.none => _lifecycleLabel(l10n, row.beacon),
  PersonForwardBlock.notOpen => l10n.beaconForwardPersonReasonNotOpen,
  PersonForwardBlock.alreadySent => l10n.beaconForwardPersonReasonAlreadySent,
  PersonForwardBlock.alreadyHelping =>
    l10n.beaconForwardPersonReasonAlreadyHelping,
  PersonForwardBlock.declined => l10n.beaconForwardPersonReasonDeclined,
  PersonForwardBlock.withdrawn => l10n.beaconForwardPersonReasonWithdrawn,
  PersonForwardBlock.theirOwn => l10n.beaconForwardPersonReasonTheirOwn,
  PersonForwardBlock.involvementUnavailable =>
    l10n.beaconForwardPersonReasonUnavailable,
};

String _lifecycleLabel(L10n l10n, Beacon beacon) => switch (beacon.status) {
  BeaconStatus.open => l10n.beaconLifecycleOpen,
  BeaconStatus.needsMoreHelp => l10n.coordinationMoreHelpNeeded,
  BeaconStatus.enoughHelp => l10n.coordinationEnoughHelp,
  BeaconStatus.cancelled => l10n.beaconLifecycleCancelled,
  BeaconStatus.closed => l10n.beaconLifecycleClosed,
  BeaconStatus.deleted => l10n.beaconLifecycleDeleted,
  BeaconStatus.draft => l10n.beaconLifecycleDraft,
  BeaconStatus.reviewOpen => l10n.beaconLifecycleReviewOpen,
};
