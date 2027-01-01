import 'dart:async';
import 'dart:math' as math;

import 'package:auto_route/auto_route.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import 'package:tentura/consts.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon.dart';
import 'package:tentura/domain/entity/beacon_kind.dart';
import 'package:tentura/domain/util/availability_presets.dart';
import 'package:tentura/features/beacon_create/ui/bloc/beacon_create_cubit.dart';
import 'package:tentura/features/constellation/domain/entity/constellation_field_search_result.dart';
import 'package:tentura/features/constellation/ui/widget/person_search_quote.dart';
import 'package:tentura/features/context/ui/bloc/context_cubit.dart';
import 'package:tentura/features/forward/domain/entity/candidate_involvement.dart';
import 'package:tentura/features/forward/domain/entity/forward_candidate.dart';
import 'package:tentura/features/forward/domain/entity/forward_reach.dart';
import 'package:tentura/features/forward/domain/invite_new_person_enabled.dart';
import 'package:tentura/features/forward/domain/forward_target_profile.dart';
import 'package:tentura/features/forward_candidate_context/ui/widget/forward_candidate_context_sheet.dart';
import 'package:tentura/features/invitation/ui/bloc/invitation_cubit.dart';
import 'package:tentura/features/people_tags/ui/widget/people_tag_filter_options.dart';
import 'package:tentura/features/phantoms/ui/widget/add_person_entry.dart';
import 'package:tentura/features/phantoms/ui/widget/phantom_context_sheet.dart';
import 'package:tentura/features/post_view/ui/post_remaining_label.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/navigation/app_navigator.dart';
import 'package:tentura/ui/test_ids.dart';
import 'package:tentura/ui/util/snack_bar_clearance.dart';
import 'package:tentura/ui/util/ui_utils.dart' show showSnackBar;
import 'package:tentura/ui/widget/screen_load_error_panel.dart';

import '../bloc/forward_avatar_hint_cubit.dart';
import '../bloc/forward_cubit.dart';
import 'beacon_invite_flow.dart';
import 'forward_attribution_dialog.dart';
import 'forward_bottom_composer.dart';
import 'forward_handover_links_sheet.dart';
import 'forward_input_decoration.dart';
import '../model/forward_recipient_row_host.dart';
import 'forward_recipient_picker_entry.dart';
import 'forward_recipient_row.dart';
import 'forward_recipient_wider_expander.dart';
import 'forward_pinned_tab_bar_delegate.dart';
import 'forward_send_form.dart';
import 'forward_tag_picker.dart';
import 'lineage_forward_section.dart';

/// Shared recipient picker body for the forward route and beacon-create tab.
class ForwardRecipientPicker extends StatefulWidget {
  const ForwardRecipientPicker({
    required this.beaconId,
    this.embedded = false,
    this.onToggle,
    this.onSendPressed,
    this.sendEnabled = false,
    this.externalActionLoading = false,
    this.isLive = false,
    this.sendLabel,
    this.recipientNoteHint,
    this.sendFormTitle,
    this.opensSendForm = true,
    this.copyProfile,
    this.debugOnRowBuild,
    this.header,
    this.showPreapproval = false,
    super.key,
  });

  final String beaconId;

  /// When true, omits route chrome (the top bar).
  ///
  /// Bottom send uses [onSendPressed] when provided (beacon-create tab).
  final bool embedded;

  /// Overrides what a row toggle does; defaults to
  /// [ForwardCubit.toggleSelection]. The graph composer routes it through its
  /// radius selection.
  final ValueChanged<String>? onToggle;

  /// Host-provided send action (beacon create publish + forward).
  final VoidCallback? onSendPressed;

  /// Whether [onSendPressed] is enabled (recipient + publish readiness).
  final bool sendEnabled;

  /// Loading overlay while the host runs publish before forward.
  final bool externalActionLoading;

  /// Create-session flag: the draft was made live in this screen.
  final bool isLive;

  /// Send button label for the selected count, in the send form and, where
  /// [opensSendForm] is off, here; defaults to «Forward (N)». A button that
  /// opens the form says «Next» instead: nothing is sent yet.
  final String Function(int count)? sendLabel;

  /// Hint of the per-person note under a picked recipient; defaults to
  /// «Note for {name}». The author's new-Request step sets it.
  final String? recipientNoteHint;

  /// Title of the send form; defaults to «Forward to … people».
  final String Function(int count)? sendFormTitle;

  /// Whether send first opens the form with the notes. Off for a new Post:
  /// its text already is the message.
  final bool opensSendForm;

  /// Whether the copy (title, invite row) speaks of a request or a post;
  /// defaults to [ForwardState.profile]. The Post composer sets it, as its
  /// draft is not a loaded beacon.
  final ForwardTargetProfile? copyProfile;

  /// Test hook (#807): called when a recipient row entry rebuilds.
  @visibleForTesting
  final void Function(String candidateId)? debugOnRowBuild;

  /// Optional block above the search field and recipient list (Post composer).
  final Widget? header;

  /// Lets the send form offer the pre-approval checkbox to the author.
  final bool showPreapproval;

  /// «Your connections» header (#440).
  static const directSectionKey = Key('ForwardRecipientPicker.directSection');

  /// «Through your connections» header (#440).
  static const throughSectionKey = Key('ForwardRecipientPicker.throughSection');

  /// «Wider network» header (#440).
  static const widerSectionKey = Key('ForwardRecipientPicker.widerSection');

  /// Collapsed wider-network expander (#440 mn5y.4).
  static const widerExpanderKey = Key('ForwardRecipientPicker.widerExpander');

  /// «New» mutual-trust-this-week header (#894).
  static const newSectionKey = Key('ForwardRecipientPicker.newSection');

  /// People who already offered help: last, as there is nothing to pick.
  static const offeredSectionKey = Key('ForwardRecipientPicker.offeredSection');

  /// Search results by where they matched.
  static const byNameSectionKey = Key('ForwardRecipientPicker.byNameSection');
  static const canHelpSectionKey = Key('ForwardRecipientPicker.canHelpSection');

  /// «Already in the chain»: opens only the people in it.
  static const chainRowKey = Key('ForwardRecipientPicker.chainRow');

  /// The invite in the header once the invite row has scrolled away.
  static const inviteIconKey = Key('ForwardRecipientPicker.inviteIcon');

  /// The bar shown while tags or the chain narrow the list.
  static const filterBarKey = Key('ForwardRecipientPicker.filterBar');
  static const selectAllKey = Key('ForwardRecipientPicker.selectAll');
  static const recipientsHeaderKey = Key('ForwardRecipientPicker.recipients');

  /// The tools and the send form, left of the list on a wide window.
  static const sidePaneKey = Key('ForwardRecipientPicker.sidePane');

  /// The people beside the tools.
  static const listKey = Key('ForwardRecipientPicker.list');

  /// «Tap a photo to open the profile».
  static const avatarHintKey = Key('ForwardRecipientPicker.avatarHint');
  static const showPathKey = Key('ForwardRecipientPicker.showPath');
  static const closeFilterKey = Key('ForwardRecipientPicker.closeFilter');

  @override
  State<ForwardRecipientPicker> createState() => _ForwardRecipientPickerState();
}

class _ForwardRecipientPickerState extends State<ForwardRecipientPicker>
    with SingleTickerProviderStateMixin {
  final _recipientNoteControllers = <String, TextEditingController>{};
  InvitationCubit? _invitation;

  /// Built on first use: most pickers never start an invite, and a host that
  /// has no invitation backend (a new Post) must still be able to show the
  /// recipient list.
  InvitationCubit get _invitationCubit => _invitation ??= InvitationCubit();
  final _avatarHint = ForwardAvatarHintCubit();
  final _editNoteController = TextEditingController();
  final _scrollController = ScrollController();

  /// The people fade in when a tag or the chain changes who is listed.
  late final _listFade = AnimationController(
    vsync: this,
    duration: TenturaAnimatedHeight.duration,
    value: 1,
  );

  final _searchController = TextEditingController();
  var _searchQuery = '';
  bool _widerNetworkExpanded = false;
  bool _inviteFlowActive = false;
  bool _hitTestReady = false;
  final _expandedPersonalNoteRecipientId = ValueNotifier<String?>(null);
  final _inviteRowKey = GlobalKey();
  final _inviteRowHidden = ValueNotifier(false);

  void _collapseExpandedPersonalNote() {
    if (_expandedPersonalNoteRecipientId.value != null) {
      _expandedPersonalNoteRecipientId.value = null;
    }
  }

  @override
  void initState() {
    super.initState();
    unawaited(_avatarHint.load());
    _scrollController.addListener(_updateInviteRowHidden);
    final cubit = context.read<ForwardCubit>()..startSearch();
    _syncRecipientNoteControllers(cubit.state);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() => _hitTestReady = true);
    });
  }

  void _updateInviteRowHidden() {
    final row = _inviteRowKey.currentContext?.findRenderObject();
    if (row is! RenderBox || !row.hasSize) {
      _inviteRowHidden.value = false;
      return;
    }
    // Where the row would sit right below the pinned search field.
    final top = RenderAbstractViewport.of(row).getOffsetToReveal(row, 0).offset;
    _inviteRowHidden.value = _scrollController.offset >= top + row.size.height;
  }

  /// Keeps [candidates] in their order, dropping those that do not match
  /// [query] (same match rule as [ForwardState.filterCandidatesByQuery]).
  static List<ForwardCandidate> _filterInPlace(
    List<ForwardCandidate> candidates,
    String query,
  ) {
    if (query.trim().isEmpty) return candidates;
    final matchIds = ForwardState.filterCandidatesByQuery(
      candidates,
      query,
    ).map((c) => c.id).toSet();
    return candidates.where((c) => matchIds.contains(c.id)).toList();
  }

  /// Whether the tags are a button beside the search field: a cloud of chips
  /// leaves no room for people on a narrow or a low window, nor, beside the
  /// list, for the send form.
  static bool _tagsAsButton(BuildContext context, {required bool sidePane}) =>
      context.windowClass == WindowClass.compact ||
      context.shortViewportHeight ||
      sidePane && MediaQuery.sizeOf(context).height < 840;

  /// Search and, where the cloud does not fit, the «Tags» button beside it.
  Widget _buildSearchRow({
    required L10n l10n,
    required ForwardCubit cubit,
    required ForwardState state,
    required List<PeopleTagFilterOption> tags,
    required ValueChanged<PeopleTagFilterOption> onToggleTag,
    required VoidCallback? onInvite,
    required bool inviteRowFits,
    required bool tagsAsButton,
    Widget? addPerson,
  }) {
    final tt = context.tt;
    return Row(
      children: [
        Expanded(
          child: TenturaSearchField(
            hintText: l10n.forwardOverlaySearchHint,
            controller: _searchController,
            onChanged: (query) {
              setState(() => _searchQuery = query);
              cubit.search(query);
            },
          ),
        ),
        if (tags.isNotEmpty && tagsAsButton) ...[
          SizedBox(width: tt.rowGap),
          ForwardTagsButton(
            activeCount: tags
                .where((tag) => state.tagFilter.containsKey(tag.id))
                .length,
            onPressed: () => unawaited(
              showForwardTagsDialog(
                context,
                cubit: cubit,
                onToggle: onToggleTag,
              ),
            ),
          ),
        ],
        if (addPerson != null) ...[
          SizedBox(width: tt.rowGap),
          SizedBox(height: tt.searchBarHeight, child: addPerson),
        ],
        // A host without a top bar keeps the invite here.
        if (widget.embedded)
          ?_inviteIcon(l10n, onInvite, replacesRow: !inviteRowFits),
      ],
    );
  }

  /// The invite as an icon: once its row has scrolled away, or, with
  /// [replacesRow], where a low window has no room for the row.
  Widget? _inviteIcon(
    L10n l10n,
    VoidCallback? onInvite, {
    required bool replacesRow,
  }) => onInvite == null
      ? null
      : ValueListenableBuilder(
          valueListenable: _inviteRowHidden,
          builder: (_, hidden, _) => hidden || replacesRow
              ? IconButton(
                  key: ForwardRecipientPicker.inviteIconKey,
                  tooltip: l10n.forwardInviteNewPerson,
                  icon: const Icon(Icons.person_add_alt_1_outlined),
                  onPressed: onInvite,
                )
              : const SizedBox.shrink(),
        );

  /// The first row, unless the window is low. Names the person when the search found no one.
  Widget _buildInviteRow({
    required Key? key,
    required L10n l10n,
    required ForwardState state,
    required String missingName,
    required VoidCallback onInvite,
    required TenturaListRowInset inset,
  }) {
    final tt = context.tt;
    return Column(
      key: key,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          identifier: TestIds.forwardInviteNewPerson,
          child: TenturaListRow(
            key: TestIds.key(TestIds.forwardInviteNewPerson),
            inset: inset,
            minHeight: ForwardRecipientRow.minHeight,
            verticalPadding: tt.tightGap,
            onTap: onInvite,
            leading: SizedBox.square(
              dimension: kMinInteractiveDimension,
              child: Icon(
                Icons.person_add_alt_1_outlined,
                size: tt.iconSize,
                color: tt.info,
              ),
            ),
            title: Text(
              missingName.isEmpty
                  ? l10n.forwardInviteNewPerson
                  : l10n.forwardInviteNamed(missingName),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TenturaText.titleSmall(tt.info),
            ),
            subtitle: Text(
              _isPost(state)
                  ? l10n.forwardInviteNewPersonHintPost
                  : l10n.forwardInviteNewPersonHint,
              style: TenturaText.bodySmall(tt.textMuted),
            ),
          ),
        ),
      ],
    );
  }

  /// Beside the list the row stays and shows that the chain is open.
  Widget _buildChainRow(
    L10n l10n,
    ForwardCubit cubit,
    ForwardState state, {
    TenturaListRowInset inset = TenturaListRowInset.screen,
  }) {
    final tt = context.tt;
    final chain = state.chainRecipients;
    return TenturaListRow(
      key: ForwardRecipientPicker.chainRowKey,
      inset: inset,
      selected: state.showsChain,
      minHeight: ForwardRecipientRow.minHeight,
      verticalPadding: tt.tightGap,
      onTap: () => cubit.showChain(show: !state.showsChain),
      leading: SizedBox.square(
        dimension: kMinInteractiveDimension,
        child: Center(
          child: TenturaBadgeDisc(icon: Icons.arrow_forward, color: tt.info),
        ),
      ),
      title: Text.rich(
        TextSpan(
          text: l10n.forwardChainRow,
          style: TenturaText.titleSmall(tt.text),
          children: [
            TextSpan(
              text: ' ${chain.length}',
              style: TenturaText.titleSmall(tt.textMuted),
            ),
          ],
        ),
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          ExcludeSemantics(
            child: TenturaAvatarStack(
              profiles: [for (final c in chain) c.profile],
              overflowCount: 0,
            ),
          ),
          SizedBox(width: tt.tightGap),
          Icon(Icons.chevron_right, size: tt.iconSize, color: tt.textMuted),
        ],
      ),
    );
  }

  /// Once on a phone: nothing on the row says that the photo is a button of its
  /// own. A mouse shows its tooltip instead.
  Widget _buildAvatarHint(L10n l10n) => TenturaAnimatedHeight(
    child: BlocBuilder<ForwardAvatarHintCubit, bool>(
      bloc: _avatarHint,
      builder: (context, shows) {
        if (!shows ||
            context.windowClass != WindowClass.compact ||
            RendererBinding.instance.mouseTracker.mouseIsConnected) {
          return const SizedBox.shrink();
        }
        final tt = context.tt;
        return Padding(
          padding: EdgeInsets.symmetric(
            horizontal: tt.screenHPadding,
            vertical: tt.tightGap,
          ),
          child: TenturaNotice.inset(
            key: ForwardRecipientPicker.avatarHintKey,
            message: l10n.forwardAvatarHint,
            trailing: TextButton(
              onPressed: () => unawaited(_avatarHint.dismiss()),
              child: Text(l10n.buttonOk),
            ),
          ),
        );
      },
    ),
  );

  /// Where the list's first header stands, whatever it says, so that the
  /// people below keep their place when a tag narrows the list.
  static double _headerHeight(BuildContext context) => math.max(
    kMinInteractiveDimension,
    _lineHeight(context, TenturaText.sectionTitle(context.tt.text)) * 2,
  );

  static double _lineHeight(BuildContext context, TextStyle style) =>
      MediaQuery.textScalerOf(context).scale(style.fontSize!) *
      (style.height ?? 1.5);

  static Duration _fadeDuration(BuildContext context) =>
      MediaQuery.disableAnimationsOf(context)
      ? Duration.zero
      : TenturaAnimatedHeight.duration;

  /// The list's first header: what narrows the list, or its first section.
  Widget _buildFirstHeader({
    required BuildContext context,
    required ForwardCubit cubit,
    required ForwardState state,
    required List<PeopleTagFilterOption> tags,
    required List<_RecipientListSlot> slots,
    required bool sidePane,
  }) {
    final isNarrowed = state.hasTagFilter || state.showsChain;
    return AnimatedSwitcher(
      duration: _fadeDuration(context),
      child: KeyedSubtree(
        key: ValueKey((isNarrowed, state.showsChain)),
        child: isNarrowed
            ? _buildFilterBar(
                cubit: cubit,
                state: state,
                tags: tags,
                people: [
                  for (final slot in slots)
                    if (slot is _RecipientListRow) slot.candidate,
                ],
                sidePane: sidePane,
              )
            : _buildSectionRow(
                slot: slots.first as _RecipientListHeader,
                cubit: cubit,
                checkboxFirst: sidePane,
                minHeight: _headerHeight(context),
              ),
      ),
    );
  }

  /// What narrows the list, how many people that leaves and, for tags, a
  /// checkbox for all of them. One line, however many tags there are.
  Widget _buildFilterBar({
    required ForwardCubit cubit,
    required ForwardState state,
    required List<PeopleTagFilterOption> tags,
    required List<ForwardCandidate> people,
    required bool sidePane,
  }) {
    final l10n = L10n.of(context)!;
    final tt = context.tt;
    final today = _today(cubit);
    final bulk = people.where((c) => c.canPickInBulkOn(today)).length;
    final count = Text(
      '${people.length}',
      style: TenturaText.titleSmall(tt.textMuted),
    );
    return Padding(
      padding: EdgeInsets.only(top: tt.rowGap),
      // Not a section header: its label cannot give way to the actions.
      child: TenturaListRow(
        key: ForwardRecipientPicker.filterBarKey,
        inset: sidePane ? TenturaListRowInset.none : TenturaListRowInset.screen,
        verticalPadding: 0,
        minHeight: _headerHeight(context),
        leading: state.showsChain
            ? sidePane
                  ? const SizedBox.square(dimension: kMinInteractiveDimension)
                  : null
            : _sectionCheckbox(
                key: ForwardRecipientPicker.selectAllKey,
                cubit: cubit,
                people: people,
                // «Select new» where some of them are already in the chain and
                // stay out.
                name: people.any((c) => c.canForwardToOn(today) && !c.isUnseen)
                    ? l10n.forwardSelectNewCount(bulk)
                    : l10n.forwardSelectAllCount(bulk),
              ),
        title: Semantics(
          header: true,
          child: state.showsChain
              ? Text.rich(
                  TextSpan(
                    text: l10n.forwardInChain,
                    style: TenturaText.titleSmall(tt.text),
                    children: [
                      TextSpan(
                        text: ' ${people.length}',
                        style: TenturaText.titleSmall(tt.textMuted),
                      ),
                    ],
                  ),
                )
              : Row(
                  children: [
                    Flexible(
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          spacing: tt.iconTextGap,
                          children: [
                            for (final tag in tags)
                              if (state.tagFilter.containsKey(tag.id))
                                PeopleTagFilterChip(option: tag),
                          ],
                        ),
                      ),
                    ),
                    SizedBox(width: tt.iconTextGap),
                    count,
                  ],
                ),
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (state.showsChain)
              Flexible(
                child: TextButton(
                  key: ForwardRecipientPicker.showPathKey,
                  onPressed: () =>
                      context.read<ScreenCubit>().showForwardsGraphFor(
                        state.beaconId,
                        kind: _isPost(state) ? BeaconKind.post : null,
                      ),
                  child: Text(l10n.forwardShowPath),
                ),
              ),
            IconButton(
              key: ForwardRecipientPicker.closeFilterKey,
              tooltip: l10n.forwardCloseFilter,
              icon: const Icon(Icons.close),
              onPressed: state.showsChain
                  ? () => cubit.showChain(show: false)
                  : cubit.clearTagFilter,
            ),
          ],
        ),
      ),
    );
  }

  void _syncRecipientNoteControllers(ForwardState state) {
    final selected = state.selectedIds;
    final draftCleared =
        state.selectedIds.isEmpty &&
        state.perRecipientNotes.isEmpty &&
        state.note.isEmpty;
    if (draftCleared) {
      for (final c in _recipientNoteControllers.values) {
        c.dispose();
      }
      _recipientNoteControllers.clear();
    }
    for (final id in selected) {
      final noteText = state.perRecipientNotes[id] ?? '';
      final existing = _recipientNoteControllers[id];
      if (existing == null) {
        _recipientNoteControllers[id] = TextEditingController(text: noteText);
      } else if (existing.text != noteText &&
          _expandedPersonalNoteRecipientId.value != id) {
        existing.text = noteText;
      }
    }
  }

  void _toggle(ForwardCubit cubit, String userId) {
    final expanded = _expandedPersonalNoteRecipientId.value;
    if (expanded != null) {
      if (expanded != userId || cubit.state.selectedIds.contains(userId)) {
        _expandedPersonalNoteRecipientId.value = null;
      }
    }
    final override = widget.onToggle;
    if (override != null) {
      override(userId);
    } else {
      cubit.toggleSelection(userId);
    }
  }

  /// What the send button does. Post composer hosts send at once
  /// ([ForwardRecipientPicker.opensSendForm]).
  Future<void> _handleForwardPressed(BuildContext context) async {
    if (widget.opensSendForm) {
      final cubit = context.read<ForwardCubit>();
      final profile = _profile(cubit.state);
      final send = await showForwardSendForm(
        context: context,
        cubit: cubit,
        profile: profile,
        showPreapproval: widget.showPreapproval,
        showVisibility: _showsVisibility(profile),
        noteHint: widget.recipientNoteHint,
        title: _sendFormTitle(context),
        sendLabel: _sendLabel(context),
      );
      if (!send || !context.mounted) return;
    }
    await _send(context);
  }

  Future<void> _send(BuildContext context) async {
    if (widget.onSendPressed case final send?) {
      send();
    } else {
      await _submitForward(context);
    }
  }

  bool _showsVisibility(ForwardTargetProfile profile) =>
      !widget.embedded && profile == ForwardTargetProfile.request;

  String Function(int count) _sendLabel(BuildContext context) =>
      widget.sendLabel ?? L10n.of(context)!.forwardToCount;

  String Function(int count) _sendFormTitle(BuildContext context) =>
      widget.sendFormTitle ?? L10n.of(context)!.forwardSendFormTitle;

  /// Between Send and the request going out nobody may be added or removed.
  bool _awaitingInboundSources = false;

  Future<void> _submitForward(BuildContext context) async {
    final cubit = context.read<ForwardCubit>();
    // A live refresh can drop recipients even while the picker is locked.
    // The viewer confirmed this set, not whichever subset survives attribution.
    final confirmedIds = cubit.state.selectedIds;
    bool stillConfirmed() => setEquals(confirmedIds, cubit.state.selectedIds);

    List<String>? attributionParentEdgeIds;
    if (_profile(cubit.state).showsAttribution &&
        !cubit.state.hasMyOutgoingForward &&
        cubit.state.selectedRecipients.any((c) => !c.isPlaceholder)) {
      setState(() => _awaitingInboundSources = true);
      try {
        // Off again before the dialog, which blocks the picker itself.
        final sources = await cubit.fetchInboundSources().whenComplete(() {
          if (mounted) setState(() => _awaitingInboundSources = false);
        });
        if (!context.mounted || !stillConfirmed()) return;
        if (sources.length > 1) {
          attributionParentEdgeIds = await showForwardAttributionDialog(
            context: context,
            sources: sources,
          );
        }
      } catch (_) {
        // Attribution is optional UX sugar; never block the forward.
      }
    }
    if (!context.mounted || !stillConfirmed()) return;
    await cubit.forward(attributionParentEdgeIds: attributionParentEdgeIds);
  }

  @override
  void dispose() {
    _expandedPersonalNoteRecipientId.dispose();
    _inviteRowHidden.dispose();
    for (final c in _recipientNoteControllers.values) {
      c.dispose();
    }
    _recipientNoteControllers.clear();
    _editNoteController.dispose();
    _scrollController.dispose();
    _listFade.dispose();
    _searchController.dispose();
    unawaited(_invitation?.close());
    unawaited(_avatarHint.close());
    super.dispose();
  }

  bool _canAddPerson(ForwardCubit cubit, ForwardTargetProfile profile) {
    if (!kPhantomsEnabled ||
        widget.beaconId.isEmpty ||
        !profile.offersAddPerson) {
      return false;
    }
    if (profile.canSelectNewContact(embedded: widget.embedded)) {
      return cubit.canAddOwnRecipient;
    }
    return widget.embedded || _allowsForwardAt(cubit.state, cubit);
  }

  Future<void> _addPerson(BuildContext context, ForwardCubit cubit) async {
    final accountId = context.read<ProfileCubit>().state.profile.id;
    final profile = _profile(cubit.state);
    if (accountId.isEmpty || !_canAddPerson(cubit, profile)) return;
    final select = profile.canSelectNewContact(embedded: widget.embedded);
    var savedOnly = false;
    await showNonMapAddPerson(
      context,
      accountId: accountId,
      friendNames: () => cubit.state.candidates
          .where((candidate) => !candidate.isPlaceholder)
          .map((candidate) => candidate.profile.shownName),
      onPersonCreated: (id) async {
        if (select) {
          await cubit.refreshAndSelectPlaceholder(
            id,
            expectedAccountId: accountId,
          );
        } else {
          savedOnly = true;
        }
      },
    );
    if (savedOnly && context.mounted) {
      showSnackBar(context, text: L10n.of(context)!.forwardContactSavedOnly);
    }
  }

  Future<void> _inviteNewPerson(
    BuildContext context, {
    String name = '',
  }) async {
    if (_inviteFlowActive) return;

    if (_needsMakeLiveBeforeInvite(context)) {
      final l10n = L10n.of(context)!;
      final isPost = _isPost(context.read<ForwardCubit>().state);
      final confirmed = await TenturaConfirmDialog.show(
        context: context,
        title: isPost
            ? l10n.beaconCreateInvitePostMakeLiveConfirmTitle
            : l10n.beaconCreateInviteMakeLiveConfirmTitle,
        content: isPost
            ? l10n.beaconCreateInvitePostMakeLiveConfirmBody
            : l10n.beaconCreateInviteMakeLiveConfirmBody,
        confirmLabel: l10n.beaconMakeLiveWithoutSending,
      );
      if (confirmed != true || !context.mounted) return;

      final createCubit = context.read<BeaconCreateCubit>();
      final contextName = context.read<ContextCubit>().state.selected;
      await createCubit.makeLive(context: contextName);
      if (!context.mounted) return;
      if (!createCubit.state.isLive) return;
    }

    _inviteFlowActive = true;
    try {
      await runBeaconInviteFlow(
        context,
        invitations: _invitationCubit,
        beaconId: widget.beaconId,
        isPost: _isPost(context.read<ForwardCubit>().state),
        addresseeName: name,
      );
    } finally {
      _inviteFlowActive = false;
    }
  }

  /// Whether the copy speaks of a Post (#501): the host's `copyProfile`
  /// wins, as a new Post's draft is not a loaded beacon.
  bool _isPost(ForwardState state) =>
      _profile(state) == ForwardTargetProfile.post;

  /// The profile the picker's affordances follow (#501): in the Post
  /// composer the forward state has no beacon and reads as a Request, so the
  /// host's `copyProfile` wins there too, not only for the copy.
  ForwardTargetProfile _profile(ForwardState state) =>
      widget.copyProfile ?? state.profile;

  /// Embedded new-Request recipients step: draft must go live before minting.
  bool _needsMakeLiveBeforeInvite(BuildContext context) =>
      _embeddedDraftInCreateFlow(context);

  BeaconCreateCubit? _readCreateCubit(BuildContext context) {
    try {
      return context.read<BeaconCreateCubit>();
    } catch (_) {
      return null;
    }
  }

  bool _embeddedDraftInCreateFlow(BuildContext context) {
    if (!widget.embedded || widget.isLive || widget.beaconId.isEmpty) {
      return false;
    }
    final createCubit = _readCreateCubit(context);
    return createCubit != null && !createCubit.state.isLive;
  }

  bool _allowsForwardAt(ForwardState state, ForwardCubit cubit) {
    final beacon = state.beacon;
    if (beacon == null) return false;
    return beacon.viewerCanForwardAt(cubit.now);
  }

  bool _inviteEnabled(BuildContext context, ForwardState state) {
    if (!_profile(state).showsInviteNewPersonBar) return false;
    final cubit = context.read<ForwardCubit>();
    return inviteNewPersonEnabled(
      beaconId: widget.beaconId,
      allowsForward: _allowsForwardAt(state, cubit),
      isLive: widget.isLive,
      embeddedDraftInCreateFlow: _embeddedDraftInCreateFlow(context),
    );
  }

  /// What the invite row does; null where no one can be invited to this
  /// Request or Post, so there is no row.
  VoidCallback? _inviteAction(
    BuildContext context,
    ForwardState state, {
    String name = '',
  }) => _inviteEnabled(context, state)
      ? () => unawaited(_inviteNewPerson(context, name: name))
      : null;

  /// The title, and how long a Post still lives.
  String _subtitle(L10n l10n, Beacon beacon) {
    final expiresAt = beacon.expiresAt;
    return [
      if (beacon.title.isNotEmpty) beacon.title,
      if (beacon.kind == BeaconKind.post && expiresAt != null)
        postRemainingLabel(
          l10n,
          expiresAt.difference(context.read<ForwardCubit>().now),
        ),
    ].join(' · ');
  }

  void _close(BuildContext context) {
    final router = context.router;
    if (router.canPop()) {
      unawaited(router.maybePop());
    } else if (widget.beaconId.isNotEmpty) {
      unawaited(
        GetIt.I<AppNavigator>().navigateToBeacon(
          widget.beaconId,
          entry: kBeaconEntryForward,
        ),
      );
    }
  }

  static const _columnGap = 32.0;

  /// The tools beside the people. The columns stand together in the middle: a
  /// name far from its checkbox is hard to follow.
  static const double _columnsMaxWidth =
      TenturaSpacing.supportingPaneWidth +
      _columnGap +
      TenturaSpacing.supportingPrimaryMinWidth;

  /// The top bar over the same columns as the body.
  Widget _buildTopBar(
    BuildContext context,
    ForwardState state, {
    List<Widget>? actions,
  }) => TenturaSupportingPaneScope.independent(
    splitContentMaxWidth: _columnsMaxWidth,
    builder: (context) => _topBar(context, state, actions: actions),
  );

  /// What is being forwarded, and the way out.
  Widget _topBar(
    BuildContext context,
    ForwardState state, {
    List<Widget>? actions,
  }) {
    final l10n = L10n.of(context)!;
    final tt = context.tt;
    final beacon = state.beacon;
    final titleStyle = TenturaText.title(tt.text);
    final subtitleStyle = TenturaText.bodySmall(tt.textMuted);
    return TenturaTopBar.of(
      context,
      leading: IconButton(
        padding: EdgeInsets.zero,
        constraints: BoxConstraints(
          minWidth: tt.buttonHeight,
          minHeight: tt.buttonHeight,
        ),
        icon: Icon(Icons.close, size: tt.iconSize),
        tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
        onPressed: () => _close(context),
      ),
      title: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            _isPost(state) ? l10n.forwardPostTitle : l10n.forwardBeaconTitle,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: titleStyle,
          ),
          // Holds its line while the title loads, not over a load error.
          if (beacon != null || state.candidatesLoad is! ForwardCandidatesError)
            Text(
              beacon == null ? '' : _subtitle(l10n, beacon),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: subtitleStyle,
            ),
        ],
      ),
      // Large text needs more than the usual bar.
      minimumToolbarHeight:
          _lineHeight(context, titleStyle) +
          _lineHeight(context, subtitleStyle),
      actions: actions,
    );
  }

  /// Whether there is room for the tools and the send form beside the list.
  bool _hasSidePane(BuildContext context, BoxConstraints constraints) =>
      !widget.embedded &&
      tenturaSupportingPanesFit(context.tt, constraints.maxWidth);

  /// The width of the screen's centred columns beside each other.
  double _columnsWidth(BuildContext context, BoxConstraints constraints) =>
      math.min(
        constraints.maxWidth - context.tt.screenHPadding * 2,
        _columnsMaxWidth,
      );

  /// The line under the top bar, as wide as what is below it.
  Widget _topBarDivider(BuildContext context, BoxConstraints constraints) =>
      Center(
        child: SizedBox(
          width: _hasSidePane(context, constraints)
              ? _columnsWidth(context, constraints)
              : null,
          child: const TenturaHairlineDivider(),
        ),
      );

  /// [body] in place of the list while there is none: the route keeps its way
  /// out, a host has one of its own.
  Widget _withTopBar(BuildContext context, ForwardState state, Widget body) =>
      widget.embedded
      ? body
      : LayoutBuilder(
          builder: (context, constraints) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _buildTopBar(context, state),
              _topBarDivider(context, constraints),
              Expanded(
                child: _hasSidePane(context, constraints)
                    ? Center(
                        child: SizedBox(
                          width: _columnsWidth(context, constraints),
                          child: body,
                        ),
                      )
                    : body,
              ),
            ],
          ),
        );

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final tt = context.tt;
    final cubit = context.read<ForwardCubit>();

    return BlocProvider(
      create: (_) => _invitationCubit,
      child: MultiBlocListener(
        listeners: [
          BlocListener<ForwardCubit, ForwardState>(
            listenWhen: (prev, next) =>
                prev.handoverLinks != next.handoverLinks &&
                next.handoverLinks.isNotEmpty,
            listener: (context, state) => unawaited(
              showForwardHandoverLinks(context, state.handoverLinks),
            ),
          ),
          BlocListener<ForwardCubit, ForwardState>(
            listenWhen: (prev, next) =>
                prev.selectedIds != next.selectedIds ||
                prev.perRecipientNotes != next.perRecipientNotes ||
                prev.note != next.note,
            listener: (context, state) {
              _syncRecipientNoteControllers(state);
            },
          ),
          BlocListener<ForwardCubit, ForwardState>(
            listenWhen: (prev, next) => prev.showsChain != next.showsChain,
            listener: (_, _) {
              if (_scrollController.hasClients) {
                _scrollController.jumpTo(0);
              }
            },
          ),
          BlocListener<ForwardCubit, ForwardState>(
            listenWhen: (prev, next) =>
                prev.showsChain != next.showsChain ||
                prev.tagFilter != next.tagFilter,
            listener: (context, state) {
              if (!MediaQuery.disableAnimationsOf(context)) {
                unawaited(_listFade.forward(from: 0));
              }
              if (_widerNetworkExpanded) {
                setState(() => _widerNetworkExpanded = false);
              }
            },
          ),
        ],
        child: BlocBuilder<ForwardCubit, ForwardState>(
          buildWhen: (prev, next) =>
              prev.candidatesLoad != next.candidatesLoad ||
              prev.candidates != next.candidates ||
              prev.lineageSuggestions != next.lineageSuggestions ||
              prev.suggestions != next.suggestions ||
              prev.showsChain != next.showsChain ||
              prev.beacon != next.beacon ||
              prev.status != next.status ||
              prev.viewerIsAuthor != next.viewerIsAuthor ||
              prev.preapprove != next.preapprove ||
              prev.targetProfile != next.targetProfile ||
              prev.tagFilter != next.tagFilter ||
              prev.editingRecipientId != next.editingRecipientId,
          builder: (_, _) {
            // Not the state of the last rebuild: opening the wider network
            // comes here without one.
            final state = cubit.state;
            switch (state.candidatesLoad) {
              case ForwardCandidatesLoading():
                return _withTopBar(
                  context,
                  state,
                  const Center(child: TenturaCircularProgress(adaptive: true)),
                );
              case ForwardCandidatesError(:final error):
                final details = describeScreenLoadError(
                  error: error,
                  l10n: l10n,
                );
                return _withTopBar(
                  context,
                  state,
                  ScreenLoadErrorPanel(
                    details: details,
                    onRetry: () => unawaited(cubit.retryLoadCandidates()),
                  ),
                );
              case ForwardCandidatesEmpty():
              case ForwardCandidatesReady():
                break;
            }

            final query = _searchQuery.trim();
            final profile = _profile(state);
            final isNarrowed = state.hasTagFilter || state.showsChain;
            final slots = _planSlots(
              state: state,
              query: query,
              now: cubit.now,
              l10n: l10n,
            );
            if (!isNarrowed && slots.firstOrNull is _RecipientListRow) {
              // The list always starts with a header.
              slots.insert(
                0,
                _RecipientListHeader(
                  ForwardRecipientPicker.recipientsHeaderKey,
                  l10n.beaconRecipients,
                  [
                    for (final slot in slots.takeWhile(
                      (slot) => slot is! _RecipientListHeader,
                    ))
                      if (slot is _RecipientListRow) slot.candidate,
                  ],
                ),
              );
            }
            final noOneListed = slots.isEmpty;
            // No one at all to send to: only the invite and what will be here.
            final onlyChain =
                noOneListed &&
                query.isEmpty &&
                !isNarrowed &&
                state.chainRecipients.isNotEmpty;
            final noConnections =
                noOneListed && query.isEmpty && !isNarrowed && !onlyChain;
            final onInvite = _inviteAction(
              context,
              state,
              name: noOneListed ? query : '',
            );
            // A low window keeps its height for people; with no one listed
            // the row is the way on.
            final inviteRowFits = noOneListed || !context.shortViewportHeight;
            final actionLoading =
                widget.externalActionLoading ||
                _awaitingInboundSources ||
                (state.isLoading && state.candidates.isNotEmpty);

            return LayoutBuilder(
              builder: (context, constraints) {
                // Room for the tools and the send form beside the list.
                final sidePane = _hasSidePane(context, constraints);
                final tagsAsButton = _tagsAsButton(context, sidePane: sidePane);
                // The field's label floats over its top edge while it is in
                // use.
                final searchPadding = tagsAsButton ? tt.iconTextGap : tt.rowGap;
                final columnsWidth = _columnsWidth(context, constraints);
                // The columns bring their own side margins.
                final sidePadding = sidePane ? 0.0 : tt.screenHPadding;
                final inset = sidePane
                    ? TenturaListRowInset.none
                    : TenturaListRowInset.screen;
                return IgnorePointer(
                  ignoring: !_hitTestReady,
                  child: Stack(
                    children: [
                      ExcludeFocus(
                        excluding: _awaitingInboundSources,
                        child: AbsorbPointer(
                          absorbing: actionLoading,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              if (!widget.embedded) ...[
                                _buildTopBar(
                                  context,
                                  state,
                                  actions: [
                                    // Beside the list the invite never scrolls
                                    // away.
                                    if (!sidePane)
                                      ?_inviteIcon(
                                        l10n,
                                        onInvite,
                                        replacesRow: !inviteRowFits,
                                      ),
                                  ],
                                ),
                                _topBarDivider(context, constraints),
                              ],
                              Expanded(
                                child: PeopleTagFilterOptions(
                                  activeIds: state.tagFilter.keys.toSet(),
                                  onToggle: cubit.toggleTagFilter,
                                  builder: (context, allTags, onToggleTag) {
                                    final tags =
                                        profile.showsTagChips && !noConnections
                                        ? allTags
                                        : const <PeopleTagFilterOption>[];
                                    // In short windows keep the list's height:
                                    // put Add person beside search, not above
                                    // the first recipient as another tool row.
                                    final addBesideSearch =
                                        context.shortViewportHeight &&
                                        !noConnections;
                                    final canAddPerson = _canAddPerson(
                                      cubit,
                                      profile,
                                    );
                                    void add() =>
                                        unawaited(_addPerson(context, cubit));
                                    final addPerson = !canAddPerson
                                        ? null
                                        : addBesideSearch &&
                                              context.windowClass ==
                                                  WindowClass.compact
                                        ? IconButton(
                                            tooltip: l10n.personCreateEntry,
                                            icon: const Icon(Icons.person_add),
                                            onPressed: add,
                                          )
                                        : TenturaTextAction(
                                            label: l10n.personCreateEntry,
                                            icon: const Icon(Icons.person_add),
                                            onPressed: add,
                                          );
                                    final search = noConnections
                                        ? null
                                        : Padding(
                                            padding: EdgeInsets.symmetric(
                                              horizontal: sidePadding,
                                              vertical: searchPadding,
                                            ),
                                            child: _buildSearchRow(
                                              l10n: l10n,
                                              cubit: cubit,
                                              state: state,
                                              tags: tags,
                                              onToggleTag: onToggleTag,
                                              onInvite: onInvite,
                                              inviteRowFits: inviteRowFits,
                                              tagsAsButton: tagsAsButton,
                                              addPerson: addBesideSearch
                                                  ? addPerson
                                                  : null,
                                            ),
                                          );
                                    final tools = [
                                      if (tags.isNotEmpty && !tagsAsButton)
                                        Padding(
                                          padding: EdgeInsets.symmetric(
                                            horizontal: sidePadding,
                                          ),
                                          child: ForwardTagCloud(
                                            options: tags,
                                            activeIds: state.tagFilter.keys
                                                .toSet(),
                                            onToggle: onToggleTag,
                                          ),
                                        ),
                                      if (onInvite != null &&
                                          (sidePane || inviteRowFits))
                                        _buildInviteRow(
                                          // Watched only in the list, where it
                                          // can scroll away.
                                          key: sidePane ? null : _inviteRowKey,
                                          l10n: l10n,
                                          state: state,
                                          missingName: noOneListed ? query : '',
                                          onInvite: onInvite,
                                          inset: inset,
                                        ),
                                      if (!addBesideSearch) ?addPerson,
                                      if (state.chainRecipients.isNotEmpty)
                                        _buildChainRow(
                                          l10n,
                                          cubit,
                                          state,
                                          inset: inset,
                                        ),
                                    ];
                                    final list = _buildList(
                                      context: context,
                                      cubit: cubit,
                                      state: state,
                                      checkboxFirst: sidePane,
                                      // The first section's header is above.
                                      slots: isNarrowed
                                          ? slots
                                          : slots.skip(1).toList(),
                                      above: [
                                        if (widget.header case final header?)
                                          _AnchoredPickerHeader(child: header),
                                        if (!sidePane) ...[
                                          if (search != null)
                                            SliverPersistentHeader(
                                              pinned: true,
                                              delegate:
                                                  ForwardPinnedSliverHeaderDelegate(
                                                    height:
                                                        tt.searchBarHeight +
                                                        searchPadding * 2,
                                                    child: search,
                                                  ),
                                            ),
                                          for (final tool in tools)
                                            SliverToBoxAdapter(child: tool),
                                        ],
                                        if (!noOneListed)
                                          SliverToBoxAdapter(
                                            child: _buildAvatarHint(l10n),
                                          ),
                                        if (isNarrowed || !noOneListed)
                                          SliverToBoxAdapter(
                                            child: _buildFirstHeader(
                                              context: context,
                                              cubit: cubit,
                                              state: state,
                                              tags: tags,
                                              slots: slots,
                                              sidePane: sidePane,
                                            ),
                                          ),
                                      ],
                                      empty: noOneListed && !onlyChain
                                          ? _ForwardPickerEmptyState(
                                              kind: !noConnections
                                                  ? _PickerEmptyKind
                                                        .searchNoMatches
                                                  : profile ==
                                                        ForwardTargetProfile
                                                            .postBudInvite
                                                  ? _PickerEmptyKind
                                                        .noOneToInvite
                                                  : _PickerEmptyKind
                                                        .noOneToSendTo,
                                              // Not inside a create flow:
                                              // leaving drops the draft.
                                              onInvite:
                                                  noConnections &&
                                                      onInvite == null &&
                                                      !widget.embedded
                                                  ? () => unawaited(
                                                      GetIt.I<AppNavigator>()
                                                          .openInvitations(),
                                                    )
                                                  : null,
                                            )
                                          : null,
                                    );
                                    if (!sidePane) return list;
                                    return Align(
                                      alignment: Alignment.topCenter,
                                      child: SizedBox(
                                        width: columnsWidth,
                                        child: Row(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.stretch,
                                          children: [
                                            SizedBox(
                                              width: TenturaSpacing
                                                  .supportingPaneWidth,
                                              // Tab goes through the tools, then the
                                              // people, not across the two columns.
                                              child: FocusTraversalGroup(
                                                child: _buildSidePane(
                                                  l10n: l10n,
                                                  cubit: cubit,
                                                  profile: profile,
                                                  tools: [?search, ...tools],
                                                ),
                                              ),
                                            ),
                                            const SizedBox(width: _columnGap),
                                            Expanded(
                                              key: ForwardRecipientPicker
                                                  .listKey,
                                              child: FocusTraversalGroup(
                                                child: list,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    );
                                  },
                                ),
                              ),
                              // An embedded picker without its host's send action has
                              // no send footer of its own (#720 keeps the count label
                              // on the disabled button, so it must not show here).
                              if (!sidePane &&
                                  profile.showsSharedComposer &&
                                  (!widget.embedded ||
                                      widget.onSendPressed != null)) ...[
                                TenturaAnimatedHeight(
                                  child: BlocBuilder<ForwardCubit, ForwardState>(
                                    buildWhen: (prev, next) =>
                                        prev.selectedIds != next.selectedIds,
                                    builder: (context, footerState) =>
                                        // The route shows it once someone is picked;
                                        // a host's own send button is always there.
                                        !widget.embedded &&
                                            footerState.selectedIds.isEmpty
                                        ? const SizedBox.shrink()
                                        : ForwardBottomComposer(
                                            onClear:
                                                footerState.selectedIds.isEmpty
                                                ? null
                                                : cubit.clearSelection,
                                            sendLabel: widget.opensSendForm
                                                ? l10n.forwardNextToCount
                                                : widget.sendLabel,
                                            opensSendForm: widget.opensSendForm,
                                            selectedIds:
                                                footerState.selectedIds,
                                            onForward:
                                                widget.onSendPressed != null
                                                ? (widget.sendEnabled
                                                      ? () => unawaited(
                                                          _handleForwardPressed(
                                                            context,
                                                          ),
                                                        )
                                                      : null)
                                                : (!widget.embedded &&
                                                          footerState
                                                                  .selectedCount >
                                                              0
                                                      ? () => unawaited(
                                                          _handleForwardPressed(
                                                            context,
                                                          ),
                                                        )
                                                      : null),
                                          ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                      if (actionLoading)
                        const Positioned.fill(
                          child: Center(
                            child: TenturaCircularProgress(adaptive: true),
                          ),
                        ),
                    ],
                  ),
                );
              },
            );
          },
        ),
      ),
    );
  }

  /// The people, below [above]; [empty] in their place when there is no one.
  Widget _buildList({
    required BuildContext context,
    required ForwardCubit cubit,
    required ForwardState state,
    required List<_RecipientListSlot> slots,
    required List<Widget> above,
    required Widget? empty,
    required bool checkboxFirst,
  }) => CustomScrollView(
    controller: _scrollController,
    slivers: [
      ...above,
      if (empty != null)
        SliverFillRemaining(hasScrollBody: false, child: empty)
      else ...[
        SliverFadeTransition(
          opacity: _listFade,
          sliver: SliverPadding(
            padding: EdgeInsets.only(bottom: context.tt.rowGap),
            sliver: SliverList.builder(
              itemCount: slots.length,
              itemBuilder: (context, index) => _buildSlot(
                context: context,
                cubit: cubit,
                state: state,
                slot: slots[index],
                checkboxFirst: checkboxFirst,
              ),
            ),
          ),
        ),
        const SliverFillRemaining(
          hasScrollBody: false,
          child: SizedBox.shrink(),
        ),
      ],
    ],
  );

  /// From here up, at the standard text size, the tools and the send form hold still and only the picked
  /// people scroll.
  static const _fixedPaneMinHeight = 600.0;

  /// The send form with two rows of picked people, at the standard text size.
  static const _sendFormMinHeight = 540.0;

  /// The search row and a first row of tags, whatever the form asks for.
  static const _toolsMinHeight = 112.0;

  /// The card in the form's place while no one is picked.
  static const _pickHintHeight = 96.0;

  /// Everything but the people on a wide window, like the filters of a shop:
  /// [tools] that find them and, below, who is picked, with the send button
  /// always in reach. On a low window and with large text both scroll.
  Widget _buildSidePane({
    required L10n l10n,
    required ForwardCubit cubit,
    required ForwardTargetProfile profile,
    required List<Widget> tools,
  }) {
    final tt = context.tt;
    final textScaler = MediaQuery.textScalerOf(context);
    final largeText = textScaler.scale(1) > 1.3;
    return LayoutBuilder(
      key: ForwardRecipientPicker.sidePaneKey,
      builder: (context, constraints) =>
          BlocSelector<ForwardCubit, ForwardState, int>(
            selector: (state) => state.selectedIds.length,
            builder: (context, picked) {
              final holdsStill =
                  !largeText &&
                  constraints.maxHeight >=
                      textScaler.scale(_fixedPaneMinHeight);
              final toolsColumn = Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: tools,
              );
              // The side pane has no snack bar host of its own.
              Widget send(int count) => SnackBarClearance.sidePane(
                child: ForwardSendFormActions(
                  label: _sendLabel(context)(count),
                  onSend: () => unawaited(_send(context)),
                ),
              );
              final card = Padding(
                padding: EdgeInsets.symmetric(vertical: tt.rowGap),
                child: TenturaTechCard(
                  padding: picked == 0 ? null : EdgeInsets.zero,
                  child: picked == 0
                      ? Text(
                          l10n.selectRecipients,
                          style: TenturaText.body(tt.textMuted),
                        )
                      : ForwardSendForm(
                          profile: profile,
                          showPreapproval: widget.showPreapproval,
                          showVisibility: _showsVisibility(profile),
                          noteHint: widget.recipientNoteHint,
                          title: _sendFormTitle(context),
                          onClear: cubit.clearSelection,
                          layout: holdsStill
                              ? ForwardSendFormLayout.fixedPanel
                              : ForwardSendFormLayout.scrollingPanel,
                          footer: holdsStill ? send : null,
                        ),
                ),
              );
              if (!holdsStill) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(
                      child: SingleChildScrollView(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [toolsColumn, card],
                        ),
                      ),
                    ),
                    if (picked > 0)
                      Padding(
                        padding: EdgeInsets.symmetric(vertical: tt.rowGap),
                        child: send(picked),
                      ),
                  ],
                );
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  ConstrainedBox(
                    // Many tags scroll rather than push the form out.
                    constraints: BoxConstraints(
                      maxHeight: math.max(
                        constraints.maxHeight -
                            (picked == 0
                                ? _pickHintHeight
                                : textScaler.scale(_sendFormMinHeight)),
                        textScaler.scale(_toolsMinHeight),
                      ),
                    ),
                    child: SingleChildScrollView(child: toolsColumn),
                  ),
                  Flexible(child: card),
                ],
              );
            },
          ),
    );
  }

  Widget _pickerEntry({
    required BuildContext context,
    required ForwardCubit cubit,
    required ForwardState state,
    required ForwardCandidate candidate,
    required ForwardRecipientRowHost host,
    required ConstellationFieldSearchPersonHit? hit,
    required bool checkboxFirst,
    VoidCallback? onBuild,
  }) {
    final profile = _profile(state);
    final id = candidate.id;
    return ForwardRecipientPickerEntry(
      key: ValueKey('forward-picker-entry-$id'),
      candidate: candidate,
      host: host,
      match: switch (hit?.quote) {
        null => null,
        final quote => PersonSearchQuote(
          quote: quote,
          isSelfDescription: hit!.isSelfDescription,
          name: candidate.profile.shownName,
          maxLines: 2,
        ),
      },
      profile: profile,
      checkboxFirst: checkboxFirst,
      expandedPersonalNoteRecipientId: _expandedPersonalNoteRecipientId,
      onToggle: () => _toggle(cubit, id),
      onOpenDetails: () {
        unawaited(_avatarHint.dismiss());
        unawaited(
          candidate.isPlaceholder
              ? showPhantomContextSheet(
                  context,
                  id: id,
                  displayName: candidate.displayName,
                )
              : showForwardCandidateContextSheet(
                  sourceContext: context,
                  forwardCubit: cubit,
                  candidate: candidate,
                  isPost: _isPost(state),
                  onEditForward: () => _startEditForward(cubit, id),
                ),
        );
      },
      // Beside the list the send form takes the notes.
      onOpenPersonalNote: checkboxFirst
          ? null
          : () => _expandedPersonalNoteRecipientId.value = id,
      onPersonalNoteCollapsed: _collapseExpandedPersonalNote,
      recipientNoteController: null,
      getRecipientNoteController: () => _recipientNoteControllers[id],
      onRecipientNoteChanged: (text) => cubit.setRecipientNote(id, text),
      recipientNoteHint: widget.recipientNoteHint,
      onBuild:
          onBuild ??
          (widget.debugOnRowBuild != null
              ? () => widget.debugOnRowBuild!(id)
              : null),
    );
  }

  void _startEditForward(ForwardCubit cubit, String id) {
    final candidate = cubit.state.candidates
        .where((c) => c.id == id)
        .firstOrNull;
    if (candidate == null) return;
    _editNoteController.text = candidate.myForwardNote ?? '';
    cubit.startEditForward(id);
  }

  /// The list below the invite row; empty when there is no one to show.
  List<_RecipientListSlot> _planSlots({
    required ForwardState state,
    required String query,
    required DateTime now,
    required L10n l10n,
  }) {
    final slots = <_RecipientListSlot>[];
    final profile = _profile(state);
    final today = availabilityTodayUtc(() => now);

    /// Those who can be picked first, each part in its own order. An invite
    /// from a Post keeps the order of its members.
    List<ForwardCandidate> availableFirst(Iterable<ForwardCandidate> people) =>
        profile == ForwardTargetProfile.postBudInvite
        ? people.toList()
        : [
            for (final c in people)
              if (c.canForwardToOn(today)) c,
            for (final c in people)
              if (!c.canForwardToOn(today)) c,
          ];

    final hits = {for (final hit in state.suggestions) hit.id: hit};
    void addRows(
      Iterable<ForwardCandidate> people, {
      bool canHelp = false,
      ForwardRecipientRowHost host = ForwardRecipientRowHost.pickerStandard,
    }) {
      for (final candidate in availableFirst(people)) {
        slots.add(
          _RecipientListRow(
            candidate,
            host,
            canHelp ? hits[candidate.id] : null,
          ),
        );
        if (state.editingRecipientId == candidate.id) {
          slots.add(const _RecipientListEditPanel());
        }
      }
    }

    void addSection(Key key, String label, List<ForwardCandidate> people) {
      if (people.isEmpty) return;
      slots.add(_RecipientListHeader(key, label, people));
      addRows(people, canHelp: key == ForwardRecipientPicker.canHelpSectionKey);
    }

    if (state.hasTagFilter || state.showsChain) {
      addRows(
        _filterInPlace(
          state.showsChain
              ? state.chainRecipients
              : state.tagFilteredRecipients,
          query,
        ),
      );
      return slots;
    }

    final visible = state.visibleRecipients;
    final suggested = profile.showsLineage
        ? state.suggestedRecipients
        : const <ForwardCandidate>[];

    if (query.isNotEmpty) {
      final matches = ForwardState.filterCandidatesByQuery(
        [...suggested, ...visible],
        query,
      );
      // Only a Request has the «Can help» section.
      if (!profile.showsLineage) {
        addRows(_filterInPlace(visible, query));
        return slots;
      }
      addSection(
        ForwardRecipientPicker.byNameSectionKey,
        l10n.forwardSectionByName,
        [
          for (final c in matches)
            if (ForwardState.matchesName(c, query)) c,
        ],
      );
      addSection(
        ForwardRecipientPicker.canHelpSectionKey,
        l10n.forwardSectionCanHelp,
        [
          for (final c in suggested)
            if (hits.containsKey(c.id) && !ForwardState.matchesName(c, query))
              c,
          for (final c in matches)
            if (!hits.containsKey(c.id) && !ForwardState.matchesName(c, query))
              c,
        ],
      );
      return slots;
    }

    if (suggested.isNotEmpty) {
      slots.add(
        _RecipientListHeader(
          ForwardRecipientPicker.canHelpSectionKey,
          l10n.forwardSectionCanHelp,
          suggested,
          canBeCleared: state.lineageSuggestions.isNotEmpty,
        ),
      );
      addRows(
        suggested,
        canHelp: true,
        host: ForwardRecipientRowHost.pickerLineage,
      );
    }

    final offered = [
      for (final c in visible)
        if (c.involvement == CandidateInvolvement.helpOffered) c,
    ];
    final offeredIds = {for (final c in offered) c.id};
    final newMutual =
        visible
            .where(
              (c) =>
                  !offeredIds.contains(c.id) &&
                  ForwardState.isNewMutualCandidate(c, now),
            )
            .toList()
          ..sort(ForwardState.compareNewMutualNewestFirst);
    if (newMutual.isNotEmpty) {
      slots.add(
        _RecipientListHeader(
          ForwardRecipientPicker.newSectionKey,
          l10n.forwardSectionNewMutual,
          newMutual,
          hint: l10n.forwardSectionNewMutualHint,
        ),
      );
      addRows(newMutual);
    }
    final placedIds = {...offeredIds, for (final c in newMutual) c.id};
    List<ForwardCandidate> reached(Set<ForwardReachKind> kinds) => [
      for (final c in visible)
        if (!placedIds.contains(c.id) && kinds.contains(c.effectiveReachKind))
          c,
    ];

    final direct = reached({ForwardReachKind.direct});
    addSection(
      ForwardRecipientPicker.directSectionKey,
      l10n.forwardSectionDirectContacts,
      direct,
    );

    final through = reached({
      ForwardReachKind.viaConnection,
      ForwardReachKind.sharedRequest,
    });
    if (profile != ForwardTargetProfile.postBudInvite) {
      through.sort((a, b) {
        final byVia = b.reachViaCount.compareTo(a.reachViaCount);
        return byVia != 0 ? byVia : b.mrScore.compareTo(a.mrScore);
      });
    }
    addSection(
      ForwardRecipientPicker.throughSectionKey,
      l10n.forwardSectionThroughConnections,
      through,
    );

    final wider = reached({ForwardReachKind.wider});
    final onlyWider = newMutual.isEmpty && direct.isEmpty && through.isEmpty;
    if (wider.isEmpty) {
      // No wider network, no row for it.
    } else if (onlyWider && suggested.isEmpty) {
      addRows(wider);
    } else if (onlyWider || _widerNetworkExpanded) {
      // Named below «Can help», which would seem to hold them too.
      addSection(
        ForwardRecipientPicker.widerSectionKey,
        l10n.forwardSectionWiderNetwork,
        wider,
      );
    } else {
      final selected = [
        for (final c in wider)
          if (state.selectedIds.contains(c.id)) c,
      ];
      addRows(selected);
      final hidden = wider.length - selected.length;
      if (hidden > 0) slots.add(_RecipientListWiderExpander(hidden));
    }
    addSection(
      ForwardRecipientPicker.offeredSectionKey,
      l10n.forwardSectionOfferedHelp,
      offered,
    );
    return slots;
  }

  void _expandWiderNetwork() {
    setState(() => _widerNetworkExpanded = true);
  }

  Widget _buildSlot({
    required BuildContext context,
    required ForwardCubit cubit,
    required ForwardState state,
    required _RecipientListSlot slot,
    required bool checkboxFirst,
  }) => switch (slot) {
    _RecipientListHeader() when checkboxFirst => _buildSectionRow(
      slot: slot,
      cubit: cubit,
      checkboxFirst: true,
    ),
    _RecipientListHeader(:final key, :final label, :final hint) =>
      TenturaSectionHeader(
        spacing: SectionSpacing.separated,
        key: key,
        label: label,
        count: slot.count,
        helperText: hint,
        inset: true,
        trailing: _sectionTrailing(slot, cubit, checkboxFirst: false),
      ),
    _RecipientListWiderExpander(:final hiddenCount) =>
      ForwardRecipientWiderExpander(
        checkboxFirst: checkboxFirst,
        key: ForwardRecipientPicker.widerExpanderKey,
        hiddenCount: hiddenCount,
        onExpand: _expandWiderNetwork,
      ),
    _RecipientListEditPanel() => ForwardEditPanel(
      sidePadding: checkboxFirst ? 0 : null,
      controller: _editNoteController,
      onNoteChanged: cubit.setEditNote,
      onSave: () => unawaited(cubit.saveForwardEdit()),
      onCancel: cubit.cancelEditForward,
    ),
    _RecipientListRow(:final candidate, :final host, :final hit) =>
      _pickerEntry(
        hit: hit,
        context: context,
        cubit: cubit,
        state: state,
        candidate: candidate,
        host: host,
        checkboxFirst: checkboxFirst,
      ),
  };

  static DateTime _today(ForwardCubit cubit) =>
      availabilityTodayUtc(() => cubit.now);

  Widget? _sectionTrailing(
    _RecipientListHeader slot,
    ForwardCubit cubit, {
    required bool checkboxFirst,
  }) => switch (slot.key) {
    ForwardRecipientPicker.canHelpSectionKey when slot.canBeCleared =>
      buildLineageForwardSectionActions(
        context,
        onClear: cubit.clearLineageSuggestions,
      ),
    ForwardRecipientPicker.newSectionKey
        when !checkboxFirst &&
            slot.people.any((c) => c.canPickInBulkOn(_today(cubit))) =>
      TextButton(
        key: const Key('ForwardRecipientPicker.newSelectAll'),
        onPressed: () => cubit.selectAllOf(slot.people),
        child: Text(L10n.of(context)!.forwardSectionNewMutualSelectAll),
      ),
    _ => null,
  };

  /// A section's header as a row of the list: the first one, which has a set
  /// height, and, where the checkboxes come first, all of them.
  Widget _buildSectionRow({
    required _RecipientListHeader slot,
    required ForwardCubit cubit,
    required bool checkboxFirst,
    double? minHeight,
  }) {
    final tt = context.tt;
    final hint = slot.hint;
    return Padding(
      key: slot.key,
      padding: EdgeInsets.only(top: tt.rowGap),
      // Not a section header: that one has no place before its label.
      child: TenturaListRow(
        inset: checkboxFirst
            ? TenturaListRowInset.none
            : TenturaListRowInset.screen,
        verticalPadding: 0,
        minHeight: minHeight,
        leading: checkboxFirst
            ? _sectionCheckbox(
                cubit: cubit,
                people: slot.people,
                name: L10n.of(context)!.forwardSelectSection(slot.label),
              )
            : null,
        title: Semantics(
          header: true,
          child: Wrap(
            spacing: tt.iconTextGap,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(slot.label, style: TenturaText.sectionTitle(tt.text)),
              TenturaCountBadge.neutral(count: slot.count),
            ],
          ),
        ),
        subtitle: hint == null
            ? null
            : Text(hint, style: TenturaText.bodySmall(tt.textMuted)),
        trailing: _sectionTrailing(slot, cubit, checkboxFirst: checkboxFirst),
      ),
    );
  }

  /// A checkbox over those of [people]. It picks everyone the Request has not
  /// reached yet ([ForwardCandidate.canPickInBulkOn]) and is ticked once they
  /// all are; unticking drops all of [people], those ticked one by one too.
  Widget _sectionCheckbox({
    required ForwardCubit cubit,
    required List<ForwardCandidate> people,
    required String name,
    Key? key,
  }) {
    final today = _today(cubit);
    final section = {for (final c in people) c.id};
    final bulk = {
      for (final c in people)
        if (c.canPickInBulkOn(today)) c.id,
    };
    if (bulk.isEmpty) {
      return const SizedBox.square(dimension: kMinInteractiveDimension);
    }
    return BlocSelector<ForwardCubit, ForwardState, bool?>(
      selector: (state) => state.selectedIds.containsAll(bulk)
          ? true
          : section.any(state.selectedIds.contains)
          ? null
          : false,
      builder: (context, value) => Tooltip(
        message: name,
        excludeFromSemantics: true,
        child: ForwardRowCheckbox(
          key: key,
          name: name,
          value: value,
          onTap: () {
            _collapseExpandedPersonalNote();
            if (value ?? false) {
              cubit.setSelection(cubit.state.selectedIds.difference(section));
            } else {
              cubit.selectAllOf(people);
            }
          },
        ),
      ),
    );
  }
}

/// Like [SliverToBoxAdapter], but keeps the people below a changing host
/// header in place once the user has scrolled into the list. A plain adapter
/// moves everything below it when the bud-invite warning changes height.
class _AnchoredPickerHeader extends SliverToBoxAdapter {
  const _AnchoredPickerHeader({required Widget super.child});

  @override
  RenderSliverToBoxAdapter createRenderObject(BuildContext context) =>
      _RenderAnchoredPickerHeader();
}

class _RenderAnchoredPickerHeader extends RenderSliverToBoxAdapter {
  double? _extent;

  @override
  void performLayout() {
    final before = _extent;
    super.performLayout();
    final extent = geometry?.scrollExtent ?? 0;
    _extent = extent;
    final offset = constraints.scrollOffset;
    if (before == null || offset == 0) return;

    // Correct in the same layout pass, including each animated height
    // change, so the viewport never paints a displaced recipient row.
    final correction = math.max(extent - before, -offset);
    if (correction != 0) {
      geometry = SliverGeometry(scrollOffsetCorrection: correction);
    }
  }
}

sealed class _RecipientListSlot {
  const _RecipientListSlot();
}

final class _RecipientListHeader extends _RecipientListSlot {
  const _RecipientListHeader(
    this.key,
    this.label,
    this.people, {
    this.hint,
    this.canBeCleared = false,
  });

  final Key key;
  final String label;
  final List<ForwardCandidate> people;

  /// What the section is, under its label.
  final String? hint;

  /// Suggestions that the viewer may drop.
  final bool canBeCleared;

  int get count => people.length;
}

final class _RecipientListWiderExpander extends _RecipientListSlot {
  const _RecipientListWiderExpander(this.hiddenCount);

  final int hiddenCount;
}

final class _RecipientListEditPanel extends _RecipientListSlot {
  const _RecipientListEditPanel();
}

final class _RecipientListRow extends _RecipientListSlot {
  const _RecipientListRow(this.candidate, this.host, this.hit);

  final ConstellationFieldSearchPersonHit? hit;

  final ForwardCandidate candidate;
  final ForwardRecipientRowHost host;
}

/// Why the recipient list is empty (#252): nobody can be picked at all, or the
/// search or a filter matched nobody.
enum _PickerEmptyKind {
  noOneToSendTo,

  /// The Post→Request invite step: every Post member is already listed.
  noOneToInvite,
  searchNoMatches,
}

class _ForwardPickerEmptyState extends StatelessWidget {
  const _ForwardPickerEmptyState({required this.kind, this.onInvite});

  final _PickerEmptyKind kind;

  /// The general invite, for a list with no invite row.
  final VoidCallback? onInvite;

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    return switch (kind) {
      // Never claims the viewer has no contacts: one-way trust leaves the
      // list empty too.
      _PickerEmptyKind.noOneToSendTo => TenturaEmptyState(
        icon: Icons.group_add_outlined,
        title: l10n.forwardEmptyNoContactsTitle,
        body: l10n.forwardEmptyNoContactsBody,
        actionLabel: onInvite == null ? null : l10n.emptyInviteSomeoneAction,
        onAction: onInvite,
      ),
      _PickerEmptyKind.noOneToInvite => TenturaEmptyState(
        icon: Icons.group_outlined,
        title: l10n.postBudInviteEmpty,
      ),
      _PickerEmptyKind.searchNoMatches => TenturaEmptyState(
        icon: Icons.search_off,
        title: l10n.forwardSearchNoMatches,
      ),
    };
  }
}

class ForwardEditPanel extends StatelessWidget {
  const ForwardEditPanel({
    required this.controller,
    required this.onNoteChanged,
    required this.onSave,
    required this.onCancel,
    this.sidePadding,
    super.key,
  });

  /// Defaults to the page's.
  final double? sidePadding;

  final TextEditingController controller;
  final ValueChanged<String> onNoteChanged;
  final VoidCallback onSave;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final tt = context.tt;
    final l10n = L10n.of(context)!;
    return Padding(
      padding: EdgeInsets.symmetric(
        horizontal: sidePadding ?? tt.screenHPadding,
      ).copyWith(bottom: tt.rowGap),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            controller: controller,
            onChanged: onNoteChanged,
            minLines: 2,
            maxLines: 5,
            decoration: forwardNoteInputDecoration(
              context,
              hintText: l10n.forwardNotePlaceholder,
            ),
          ),
          SizedBox(height: tt.rowGap),
          TenturaSheetActions(
            cancelLabel: l10n.buttonCancel,
            onCancel: onCancel,
            primaryLabel: l10n.buttonSave,
            onPrimary: onSave,
          ),
        ],
      ),
    );
  }
}
