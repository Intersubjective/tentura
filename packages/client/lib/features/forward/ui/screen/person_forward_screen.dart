import 'dart:async' show unawaited;

import 'package:flutter/material.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import 'package:tentura/app/router/root_router.dart';
import 'package:tentura/design_system/components/tentura_modal_keyboard.dart';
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
import 'package:tentura/ui/widget/help_tag_visibility_notice.dart';
import 'package:tentura/ui/widget/linear_pi_active.dart';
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

/// A dialog over the page it was opened from; over the whole screen on a phone.
class PersonForwardPage extends StatelessWidget {
  const PersonForwardPage({super.key});

  static const _maxWidth = 480.0;
  static const _maxHeightFraction = 0.8;

  @override
  Widget build(BuildContext context) {
    final fullScreen = context.windowClass == WindowClass.compact;
    final body = _PersonForwardBody(
      // Turning the phone rebuilds the dialog around it.
      key: GlobalObjectKey(context.read<PersonForwardCubit>()),
      fullScreen: fullScreen,
    );
    if (fullScreen) {
      return Dialog.fullscreen(child: SafeArea(child: body));
    }
    return Dialog(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: _maxWidth,
          maxHeight: MediaQuery.sizeOf(context).height * _maxHeightFraction,
        ),
        child: TenturaAnimatedHeight(child: body),
      ),
    );
  }
}

class _PersonForwardBody extends StatelessWidget {
  const _PersonForwardBody({required this.fullScreen, super.key});

  final bool fullScreen;

  /// The other pages above the dialog, a confirmation say, close with it.
  static void _closeSent(BuildContext context) {
    final dialog = ModalRoute.of(context);
    Navigator.of(context)
      ..popUntil((route) => route == dialog)
      ..pop();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    return BlocConsumer<PersonForwardCubit, PersonForwardState>(
      listenWhen: (previous, current) =>
          current.lastDeliveredBeaconId != null &&
          current.lastDeliveredBeaconId != previous.lastDeliveredBeaconId,
      listener: (context, _) => _closeSent(context),
      builder: (context, state) {
        final person = state.person;
        return TenturaModalKeyboard(
          focusOnOpen: true,
          child: TenturaSheetDismissGuard(
            isDirty: state.hasNote,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TenturaSheetHeader(
                  title: person == null
                      ? l10n.labelForward
                      : l10n.beaconForwardToPersonTitle(person.shownName),
                ),
                if (person != null)
                  LinearPiActive.builder(context, state.isLoading),
                Flexible(
                  fit: fullScreen ? FlexFit.tight : FlexFit.loose,
                  child: switch (state) {
                    PersonForwardState(person: final person?) =>
                      _PersonForwardForm(
                        person: person,
                        state: state,
                        fullScreen: fullScreen,
                      ),
                    PersonForwardState(loadError: final error?) =>
                      buildProfileUnavailable(
                        context,
                        error: error,
                        onRetry: context.read<PersonForwardCubit>().load,
                      ),
                    _ => Padding(
                      padding: EdgeInsets.all(context.tt.sectionGap),
                      child: const Center(
                        heightFactor: 1,
                        child: TenturaCircularProgress(adaptive: true),
                      ),
                    ),
                  },
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// What to forward, from the top: a new Request or Post, warnings about the
/// person, the Requests, and the note with Send.
class _PersonForwardForm extends StatelessWidget {
  const _PersonForwardForm({
    required this.person,
    required this.state,
    required this.fullScreen,
  });

  /// Below this window height the note scrolls with the Requests. The window,
  /// not what the keyboard leaves of it: the field must not move while typed in.
  static const _pinnedNoteMinHeight = 600.0;

  /// Below this height what stands above the Requests scrolls with them.
  static const _pinnedTopMinHeight = 440.0;

  final Profile person;
  final PersonForwardState state;
  final bool fullScreen;

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final tt = context.tt;
    final todayUtc = context.select<PersonForwardCubit, DateTime>(
      (cubit) => cubit.todayUtc,
    );
    final isPaused = person.availability.blocksNewRequestsOn(todayUtc);
    final canPick = state.rows.any((row) => row.isEligible);
    final normalText = MediaQuery.textScalerOf(context).scale(1) < 1.3;
    final pinsNote =
        normalText && MediaQuery.sizeOf(context).height >= _pinnedNoteMinHeight;
    final inset = EdgeInsets.symmetric(horizontal: tt.screenHPadding);

    final note = Column(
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
      personId: person.id,
      enabled: !isPaused && state.isPersonReachable,
    );
    final top = [
      if (state.rows.isNotEmpty) createActions,
      ..._warnings(context, l10n, todayUtc, isPaused: isPaused),
    ];

    return LayoutBuilder(
      builder: (context, constraints) {
        final pinsTop =
            normalText && constraints.maxHeight >= _pinnedTopMinHeight;
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (pinsTop)
              for (final part in top) Padding(padding: inset, child: part),
            Flexible(
              fit: fullScreen ? FlexFit.tight : FlexFit.loose,
              child: ListView(
                shrinkWrap: !fullScreen,
                padding: inset.copyWith(top: tt.rowGap, bottom: tt.rowGap),
                children: [
                  if (!pinsTop) ...top,
                  for (final row in state.rows)
                    Padding(
                      padding: EdgeInsets.only(bottom: tt.rowGap),
                      child: _PersonForwardRowTile(row: row, state: state),
                    ),
                  // No form to fill where nothing can be sent: say so.
                  if (!canPick)
                    Text(
                      l10n.beaconForwardPersonEmpty(person.shownName),
                      style: TenturaText.body(tt.textMuted),
                    ),
                  if (state.rows.isEmpty) createActions,
                  if (canPick && !pinsNote) note,
                ],
              ),
            ),
            if (canPick)
              _sendBar(
                context,
                l10n,
                todayUtc,
                pinsNote
                    ? ConstrainedBox(
                        // A long text never pushes the Requests out.
                        constraints: BoxConstraints(
                          maxHeight: constraints.maxHeight / 2,
                        ),
                        child: SingleChildScrollView(child: note),
                      )
                    : null,
              ),
          ],
        );
      },
    );
  }

  /// Why the person may not get it, or may take longer than usual.
  List<Widget> _warnings(
    BuildContext context,
    L10n l10n,
    DateTime todayUtc, {
    required bool isPaused,
  }) {
    final availability = person.availability;
    final limitedLine = otherAvailabilityStatusLine(
      l10n,
      availability,
      todayUtc,
    );
    return [
      if (!state.isPersonReachable)
        TenturaNotice.inset(
          message: l10n.beaconForwardPersonUnreachable(person.shownName),
          child: MutualFriendsButton.onDemand(userId: person.id),
        ),
      if (availability.resumeOn case final resumeOn?
          when isPaused && state.isPersonReachable)
        TenturaNotice.inset(
          message: personForwardPausedBanner(
            l10n,
            name: person.shownName,
            resumeOn: resumeOn,
            todayUtc: todayUtc,
          ),
        ),
      if (limitedLine != null && !isPaused)
        TenturaStatusText(
          limitedLine,
          tone: TenturaTone.neutral,
          maxLines: null,
          softWrap: true,
        ),
    ];
  }

  Widget _sendBar(
    BuildContext context,
    L10n l10n,
    DateTime todayUtc,
    Widget? note,
  ) {
    final tt = context.tt;
    final bar = Padding(
      padding: EdgeInsets.symmetric(
        horizontal: tt.screenHPadding,
        vertical: tt.rowGap,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (note != null) ...[note, SizedBox(height: tt.rowGap)],
          TenturaSheetActions(
            primaryLabel: l10n.beaconForwardPersonSend,
            onPrimary: state.canSendOn(todayUtc) && !state.isLoading
                ? () => unawaited(context.read<PersonForwardCubit>().send())
                : null,
            // A phone has the cross.
            cancelLabel: fullScreen ? null : l10n.buttonCancel,
            onCancel: () => unawaited(Navigator.of(context).maybePop()),
          ),
        ],
      ),
    );
    // #605 (#406): an error bar floats above Send instead of covering it.
    return fullScreen
        ? SnackBarClearance(child: bar)
        : SnackBarClearance.sidePane(child: bar);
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

    return BeaconCardShell(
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
  const _CreateActions({required this.personId, required this.enabled});

  final String personId;
  final bool enabled;

  /// Leaves the dialog first, so that Back from the composer does not return
  /// to it. A note already typed is worth asking about.
  Future<void> _leaveTo(BuildContext context, VoidCallback open) async {
    final dialog = ModalRoute.of(context);
    await TenturaSheetDismissGuard.requestClose(
      context,
      isDirty: context.read<PersonForwardCubit>().state.hasNote,
    );
    if (!(dialog?.isActive ?? false)) open();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final screen = context.read<ScreenCubit>();
    return Wrap(
      children: [
        for (final (label, open) in [
          (l10n.newBeacon, screen.showBeaconCreateFor),
          (l10n.postsTabNewPost, screen.showPostCreateFor),
        ])
          TextButton.icon(
            onPressed: enabled
                ? () => unawaited(_leaveTo(context, () => open(personId)))
                : null,
            icon: const Icon(Icons.add),
            label: Text(label),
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
