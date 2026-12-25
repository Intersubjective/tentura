import 'dart:async';

import 'package:auto_route/auto_route.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import 'package:tentura/consts.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon.dart';
import 'package:tentura/domain/entity/beacon_kind.dart';
import 'package:tentura/domain/util/availability_presets.dart';
import 'package:tentura/features/beacon_create/ui/bloc/beacon_create_cubit.dart';
import 'package:tentura/features/context/ui/bloc/context_cubit.dart';
import 'package:tentura/features/constellation/domain/port/constellation_repository_port.dart';
import 'package:tentura/features/forward/domain/entity/forward_candidate.dart';
import 'package:tentura/features/forward/domain/entity/forward_reach.dart';
import 'package:tentura/features/forward/domain/invite_new_person_enabled.dart';
import 'package:tentura/features/forward/domain/forward_draft_policy.dart';
import 'package:tentura/features/forward/domain/forward_target_profile.dart';
import 'package:tentura/features/forward_candidate_context/ui/widget/forward_candidate_context_sheet.dart';
import 'package:tentura/features/invitation/ui/bloc/invitation_cubit.dart';
import 'package:tentura/features/people_tags/ui/widget/people_tag_filter_menu.dart';
import 'package:tentura/features/people_tags/ui/widget/people_tag_filter_options.dart';
import 'package:tentura/features/phantoms/domain/port/phantom_repository_port.dart';
import 'package:tentura/features/phantoms/ui/widget/phantom_invite_presentation.dart';
import 'package:tentura/features/post_view/ui/post_remaining_label.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/navigation/app_navigator.dart';
import 'package:tentura/ui/test_ids.dart';
import 'package:tentura/ui/util/ui_utils.dart';
import 'package:tentura/ui/widget/help_tag_visibility_notice.dart';
import 'package:tentura/ui/widget/screen_load_error_panel.dart';
import 'package:tentura/ui/widget/tentura_info_hint_button.dart';
import 'package:tentura/ui/widget/unfocus_sheet_body.dart';

import '../bloc/forward_cubit.dart';
import 'beacon_invite_flow.dart';
import 'forward_attribution_dialog.dart';
import 'forward_bottom_composer.dart';
import 'forward_input_decoration.dart';
import '../model/forward_recipient_row_host.dart';
import 'forward_recipient_picker_entry.dart';
import 'forward_recipient_row.dart';
import 'forward_recipient_wider_expander.dart';
import 'forward_pinned_tab_bar_delegate.dart';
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
    this.promptUncoveredNotes = true,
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

  /// Send button label for the selected count (also on the shared-note
  /// sheet); defaults to «Forward to …».
  final String Function(int count)? sendLabel;

  /// Hint of the per-person note under a picked recipient; defaults to
  /// «Note for {name}». The author's new-Request step sets it.
  final String? recipientNoteHint;

  /// Whether send first offers a note for recipients who have none. Off for a
  /// new Post: its text already is the message.
  final bool promptUncoveredNotes;

  /// Whether the copy (title, invite row) speaks of a request or a post;
  /// defaults to [ForwardState.profile]. The Post composer sets it, as its
  /// draft is not a loaded beacon.
  final ForwardTargetProfile? copyProfile;

  /// Test hook (#807): called when a recipient row entry rebuilds.
  @visibleForTesting
  final void Function(String candidateId)? debugOnRowBuild;

  /// Optional block above the search field and recipient list (Post composer).
  final Widget? header;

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
  static const showPathKey = Key('ForwardRecipientPicker.showPath');
  static const closeFilterKey = Key('ForwardRecipientPicker.closeFilter');

  @override
  State<ForwardRecipientPicker> createState() => _ForwardRecipientPickerState();
}

class _ForwardRecipientPickerState extends State<ForwardRecipientPicker> {
  final _sharedNoteController = TextEditingController();
  final _recipientNoteControllers = <String, TextEditingController>{};
  InvitationCubit? _invitation;

  /// Built on first use: most pickers never start an invite, and a host that
  /// has no invitation backend (a new Post) must still be able to show the
  /// recipient list.
  InvitationCubit get _invitationCubit => _invitation ??= InvitationCubit();
  final _editNoteController = TextEditingController();
  final _scrollController = ScrollController();

  bool _noteExpanded = false;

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
    _scrollController.addListener(_updateInviteRowHidden);
    _syncRecipientNoteControllers(context.read<ForwardCubit>().state);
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

  /// Search and, on a phone with tags, the «Tags» menu beside it.
  Widget _buildSearchRow({
    required L10n l10n,
    required ForwardCubit cubit,
    required ForwardState state,
    required List<PeopleTagFilterOption> tags,
    required ValueChanged<PeopleTagFilterOption> onToggleTag,
    required VoidCallback? onInvite,
  }) {
    final tt = context.tt;
    return Row(
      children: [
        Expanded(
          child: TenturaSearchField(
            hintText: l10n.forwardOverlaySearchHint,
            controller: _searchController,
            onChanged: (query) => setState(() => _searchQuery = query),
          ),
        ),
        if (tags.isNotEmpty && context.windowClass == WindowClass.compact) ...[
          SizedBox(width: tt.rowGap),
          SizedBox(
            height: tt.searchBarHeight,
            child: PeopleTagFilterMenu(
              options: tags,
              activeIds: state.tagFilter.keys.toSet(),
              onToggle: onToggleTag,
              onClear: cubit.clearTagFilter,
            ),
          ),
        ],
        // A host without a top bar keeps the invite here.
        if (widget.embedded) ?_inviteIcon(l10n, onInvite),
      ],
    );
  }

  Widget? _inviteIcon(L10n l10n, VoidCallback? onInvite) => onInvite == null
      ? null
      : ValueListenableBuilder(
          valueListenable: _inviteRowHidden,
          builder: (_, hidden, _) => hidden
              ? IconButton(
                  key: ForwardRecipientPicker.inviteIconKey,
                  tooltip: l10n.forwardInviteNewPerson,
                  icon: const Icon(Icons.person_add_alt_1_outlined),
                  onPressed: onInvite,
                )
              : const SizedBox.shrink(),
        );

  /// Always the first row. Names the person when the search found no one.
  Widget _buildInviteRow({
    required L10n l10n,
    required ForwardState state,
    required String missingName,
    required VoidCallback onInvite,
  }) {
    final tt = context.tt;
    final showsPlaceholders = _canPickPlaceholder(context, state);
    return Column(
      key: _inviteRowKey,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          identifier: TestIds.forwardInviteNewPerson,
          child: TenturaListRow(
            key: TestIds.key(TestIds.forwardInviteNewPerson),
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
        if (showsPlaceholders)
          TextButton(
            onPressed: () => unawaited(_pickPlaceholder(context)),
            child: Text(l10n.forwardPickMyPlaceholders),
          ),
      ],
    );
  }

  Widget _buildChainRow(L10n l10n, ForwardCubit cubit, ForwardState state) {
    final tt = context.tt;
    final chain = state.chainRecipients;
    return TenturaListRow(
      key: ForwardRecipientPicker.chainRowKey,
      minHeight: ForwardRecipientRow.minHeight,
      verticalPadding: tt.tightGap,
      onTap: () => cubit.showChain(show: true),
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

  /// What narrows the list, how many people that leaves, and «Select all».
  Widget _buildFilterBar({
    required L10n l10n,
    required ForwardCubit cubit,
    required ForwardState state,
    required List<PeopleTagFilterOption> tags,
    required int count,
  }) {
    final selectable = state.selectableFromTagFilter(
      availabilityTodayUtc(() => cubit.now),
    );
    final leavesOutChain = state.tagFilteredRecipients.any(
      (c) => c.canForwardTo && !c.isUnseen,
    );
    final tt = context.tt;
    final label = state.showsChain
        ? l10n.forwardInChain
        : [
            for (final tag in tags)
              if (state.tagFilter.containsKey(tag.id)) tag.name,
          ].join(', ');
    // Not a section header: its label cannot give way to the actions.
    return TenturaListRow(
      key: ForwardRecipientPicker.filterBarKey,
      title: Semantics(
        header: true,
        child: Text.rich(
          TextSpan(
            text: label,
            style: TenturaText.titleSmall(tt.text),
            children: [
              TextSpan(
                text: ' $count',
                style: TenturaText.titleSmall(tt.textMuted),
              ),
            ],
          ),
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
          if (selectable.isNotEmpty)
            Flexible(
              child: TextButton(
                key: ForwardRecipientPicker.selectAllKey,
                onPressed: cubit.selectAllFromTagFilter,
                child: Text(
                  leavesOutChain
                      ? l10n.forwardSelectNewCount(selectable.length)
                      : l10n.forwardSelectAllCount(selectable.length),
                ),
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

    if (draftCleared) {
      _sharedNoteController.text = '';
    } else if (_sharedNoteController.text != state.note && !_noteExpanded) {
      _sharedNoteController.text = state.note;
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

  Future<void> _handleForwardPressed(BuildContext context) async {
    final cubit = context.read<ForwardCubit>();
    final uncovered = uncoveredRecipientIds(
      selectedIds: cubit.state.selectedIds,
      perRecipientNotes: cubit.state.perRecipientNotes,
    );
    if (widget.promptUncoveredNotes &&
        uncovered.isNotEmpty &&
        cubit.state.selectedIds.length == 1) {
      // With one person a «shared» note is just the personal note they
      // already left empty inline, so do not ask a second time (#669).
    } else if (widget.promptUncoveredNotes && uncovered.isNotEmpty) {
      final sent = await _showUncoveredRecipientsSheet(
        context: context,
        cubit: cubit,
        uncoveredIds: uncovered,
      );
      if (!sent || !context.mounted) return;
    }
    if (widget.onSendPressed != null) {
      widget.onSendPressed!();
    } else {
      await _submitForward(context);
    }
  }

  Future<bool> _showUncoveredRecipientsSheet({
    required BuildContext context,
    required ForwardCubit cubit,
    required Set<String> uncoveredIds,
  }) async {
    final names = <String>[];
    for (final id in uncoveredIds) {
      ForwardCandidate? match;
      for (final c in [
        ...cubit.state.candidates,
        ...cubit.state.lineageSuggestions,
      ]) {
        if (c.id == id) {
          match = c;
          break;
        }
      }
      names.add(match?.displayName ?? id);
    }

    final result = await showTenturaAdaptiveSheet<_UncoveredSheetResult>(
      context: context,
      useRootNavigator: true,
      builder: (ctx) => _UncoveredRecipientsSheet(
        recipientNames: names,
        selectedCount: cubit.state.selectedIds.length,
        sendLabel: widget.sendLabel,
        initialSharedNote: cubit.state.note,
        onForward: (sharedNote) {
          cubit.setNote(sharedNote);
        },
      ),
    );
    return result == _UncoveredSheetResult.sent;
  }

  Future<void> _submitForward(BuildContext context) async {
    final cubit = context.read<ForwardCubit>();
    List<String>? attributionParentEdgeIds;
    if (_profile(cubit.state).showsAttribution &&
        !cubit.state.hasMyOutgoingForward) {
      try {
        final sources = await cubit.fetchInboundSources();
        if (!context.mounted) return;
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
    if (!context.mounted) return;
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
    _sharedNoteController.dispose();
    _editNoteController.dispose();
    _scrollController.dispose();
    _searchController.dispose();
    unawaited(_invitation?.close());
    super.dispose();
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

  Future<void> _pickPlaceholder(BuildContext context) async {
    if (_inviteFlowActive) return;
    final state = context.read<ForwardCubit>().state;
    final ownerId = context.read<ProfileCubit>().state.profile.id;
    if (ownerId.isEmpty) return;
    _inviteFlowActive = true;
    try {
      final field = await GetIt.I<ConstellationRepositoryPort>().fetch();
      if (!context.mounted) return;
      final l10n = L10n.of(context)!;
      var note = state.note;
      final picked = await pickPlaceholderForwardItem(
        context,
        title: l10n.forwardPickMyPlaceholders,
        empty: l10n.forwardNoPlaceholders,
        items: [
          for (final person in field.phantoms)
            if (person.ownerId == ownerId)
              (id: person.id, name: person.displayName),
        ],
        input: TextFormField(
          initialValue: note,
          decoration: InputDecoration(labelText: l10n.forwardSharedNoteHint),
          onChanged: (value) => note = value,
        ),
      );
      if (picked == null || !context.mounted) return;
      await sharePlaceholderRequest(
        context,
        phantomId: picked,
        beaconId: state.beaconId,
        note: note.trim(),
      );
    } on Exception catch (error, stackTrace) {
      if (context.mounted) {
        showSnackBar(
          context,
          isError: true,
          text: L10n.of(context)!.errorGenericAction,
          error: error,
          stackTrace: stackTrace,
        );
      }
    } finally {
      _inviteFlowActive = false;
    }
  }

  bool _canPickPlaceholder(BuildContext context, ForwardState state) =>
      kPhantomsEnabled &&
      state.beacon?.isRequest == true &&
      !_needsMakeLiveBeforeInvite(context) &&
      GetIt.I.isRegistered<ConstellationRepositoryPort>() &&
      GetIt.I.isRegistered<PhantomRepositoryPort>();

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

  void _toggleNote() {
    setState(() {
      _noteExpanded = !_noteExpanded;
      if (_noteExpanded) {
        _sharedNoteController.text = context.read<ForwardCubit>().state.note;
      }
    });
  }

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
                prev.note != next.note &&
                next.lineageSuggestions.isNotEmpty &&
                next.note.trim().isNotEmpty,
            listener: (context, state) {
              if (_sharedNoteController.text != state.note && !_noteExpanded) {
                _sharedNoteController.text = state.note;
              }
              if (!_noteExpanded) {
                setState(() => _noteExpanded = true);
              }
            },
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
            listenWhen: (prev, next) =>
                prev.showsChain != next.showsChain ||
                prev.tagFilter != next.tagFilter,
            listener: (context, state) {
              if (_scrollController.hasClients) {
                _scrollController.jumpTo(0);
              }
              if (_widerNetworkExpanded) {
                setState(() => _widerNetworkExpanded = false);
              }
            },
          ),
        ],
        child: BlocBuilder<ForwardCubit, ForwardState>(
          key: ValueKey(_widerNetworkExpanded),
          buildWhen: (prev, next) =>
              prev.candidatesLoad != next.candidatesLoad ||
              prev.candidates != next.candidates ||
              prev.lineageSuggestions != next.lineageSuggestions ||
              prev.showsChain != next.showsChain ||
              prev.beacon != next.beacon ||
              prev.status != next.status ||
              prev.viewerIsAuthor != next.viewerIsAuthor ||
              prev.preapprove != next.preapprove ||
              prev.targetProfile != next.targetProfile ||
              prev.tagFilter != next.tagFilter ||
              prev.editingRecipientId != next.editingRecipientId,
          builder: (_, state) {
            switch (state.candidatesLoad) {
              case ForwardCandidatesLoading():
                return const Center(
                  child: TenturaCircularProgress(adaptive: true),
                );
              case ForwardCandidatesError(:final error):
                final details = describeScreenLoadError(
                  error: error,
                  l10n: l10n,
                );
                return ScreenLoadErrorPanel(
                  details: details,
                  onRetry: () => unawaited(cubit.retryLoadCandidates()),
                );
              case ForwardCandidatesEmpty():
              case ForwardCandidatesReady():
                break;
            }

            final beacon = state.beacon;
            final query = _searchQuery.trim();
            final profile = _profile(state);
            final isNarrowed = state.hasTagFilter || state.showsChain;
            final slots = _planSlots(
              state: state,
              query: query,
              now: cubit.now,
              l10n: l10n,
            );
            final noOneListed = slots.isEmpty;
            // No one at all to send to: only the invite and what will be here.
            final noConnections = noOneListed && query.isEmpty && !isNarrowed;
            final onInvite = _inviteAction(
              context,
              state,
              name: noOneListed ? query : '',
            );
            final compact = context.windowClass == WindowClass.compact;
            // The field's label floats over its top edge while it is in use.
            final searchPadding = compact || context.shortViewportHeight
                ? tt.iconTextGap
                : tt.rowGap;

            final actionLoading =
                widget.externalActionLoading ||
                (state.isLoading && state.candidates.isNotEmpty);

            final topBarLeading = IconButton(
              padding: EdgeInsets.zero,
              constraints: BoxConstraints(
                minWidth: tt.buttonHeight,
                minHeight: tt.buttonHeight,
              ),
              icon: Icon(Icons.close, size: tt.iconSize),
              tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
              onPressed: () {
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
              },
            );
            final textScaler = MediaQuery.textScalerOf(context);
            final titleStyle = TenturaText.title(tt.text);
            final subtitleStyle = TenturaText.bodySmall(tt.textMuted);
            double lineHeight(TextStyle style) =>
                textScaler.scale(style.fontSize!) * (style.height ?? 1.5);
            final topBarTitle = Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  profile == ForwardTargetProfile.post
                      ? l10n.forwardPostTitle
                      : l10n.forwardBeaconTitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: titleStyle,
                ),
                Text(
                  beacon == null ? '' : _subtitle(l10n, beacon),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: subtitleStyle,
                ),
              ],
            );

            return IgnorePointer(
              ignoring: !_hitTestReady,
              child: Stack(
                children: [
                  AbsorbPointer(
                    absorbing: actionLoading,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (!widget.embedded) ...[
                          TenturaTopBar.of(
                            context,
                            leading: topBarLeading,
                            title: topBarTitle,
                            // Large text needs more than the usual bar.
                            minimumToolbarHeight:
                                lineHeight(titleStyle) +
                                lineHeight(subtitleStyle),
                            actions: [?_inviteIcon(l10n, onInvite)],
                          ),
                          const TenturaHairlineDivider(),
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
                              return CustomScrollView(
                                controller: _scrollController,
                                slivers: [
                                  if (!widget.embedded &&
                                      profile == ForwardTargetProfile.request)
                                    SliverToBoxAdapter(
                                      child: Padding(
                                        padding: EdgeInsets.symmetric(
                                          horizontal: tt.screenHPadding,
                                        ),
                                        child: helpTagVisibilityNotice(
                                          context,
                                          message:
                                              l10n.helpTagVisibilityForward,
                                        ),
                                      ),
                                    ),
                                  if (widget.showPreapproval &&
                                      cubit.canPreapprove)
                                    SliverToBoxAdapter(
                                      child: CheckboxListTile(
                                        title: Text(
                                          l10n.forwardPreapproveOption,
                                        ),
                                        value: state.preapprove,
                                        onChanged: (value) =>
                                            cubit.setPreapprove(value ?? false),
                                      ),
                                    ),
                                  if (widget.header case final header?)
                                    SliverToBoxAdapter(child: header),
                                  if (!noConnections)
                                    SliverPersistentHeader(
                                      pinned: true,
                                      delegate:
                                          ForwardPinnedSliverHeaderDelegate(
                                            height:
                                                tt.searchBarHeight +
                                                searchPadding * 2,
                                            child: Padding(
                                              padding: EdgeInsets.symmetric(
                                                horizontal: tt.screenHPadding,
                                                vertical: searchPadding,
                                              ),
                                              child: _buildSearchRow(
                                                l10n: l10n,
                                                cubit: cubit,
                                                state: state,
                                                tags: tags,
                                                onToggleTag: onToggleTag,
                                                onInvite: onInvite,
                                              ),
                                            ),
                                          ),
                                    ),
                                  if (tags.isNotEmpty && !compact)
                                    SliverToBoxAdapter(
                                      child: Padding(
                                        padding: EdgeInsets.symmetric(
                                          horizontal: tt.screenHPadding,
                                          vertical: tt.rowGap,
                                        ),
                                        child: ForwardTagCloud(
                                          options: tags,
                                          activeIds: state.tagFilter.keys
                                              .toSet(),
                                          onToggle: onToggleTag,
                                        ),
                                      ),
                                    ),
                                  if (onInvite != null)
                                    SliverToBoxAdapter(
                                      child: _buildInviteRow(
                                        l10n: l10n,
                                        state: state,
                                        missingName: noOneListed ? query : '',
                                        onInvite: onInvite,
                                      ),
                                    ),
                                  if (isNarrowed)
                                    SliverToBoxAdapter(
                                      child: _buildFilterBar(
                                        l10n: l10n,
                                        cubit: cubit,
                                        state: state,
                                        tags: tags,
                                        count: slots
                                            .whereType<_RecipientListRow>()
                                            .length,
                                      ),
                                    ),
                                  if (noOneListed)
                                    SliverFillRemaining(
                                      hasScrollBody: false,
                                      child: _ForwardPickerEmptyState(
                                        kind: !noConnections
                                            ? _PickerEmptyKind.searchNoMatches
                                            : profile ==
                                                  ForwardTargetProfile
                                                      .postBudInvite
                                            ? _PickerEmptyKind.noOneToInvite
                                            : _PickerEmptyKind.noOneToSendTo,
                                      ),
                                    )
                                  else ...[
                                    SliverPadding(
                                      padding: EdgeInsets.only(
                                        bottom: tt.rowGap,
                                      ),
                                      sliver: SliverList.builder(
                                        itemCount: slots.length,
                                        itemBuilder: (context, index) =>
                                            _buildSlot(
                                              context: context,
                                              cubit: cubit,
                                              state: state,
                                              slot: slots[index],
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
                            },
                          ),
                        ),
                        // An embedded picker without its host's send action has
                        // no send footer of its own (#720 keeps the count label
                        // on the disabled button, so it must not show here).
                        if (profile.showsSharedComposer &&
                            (!widget.embedded ||
                                widget.onSendPressed != null)) ...[
                          BlocBuilder<ForwardCubit, ForwardState>(
                            buildWhen: (prev, next) =>
                                prev.selectedIds != next.selectedIds ||
                                prev.lineageSuggestions !=
                                    next.lineageSuggestions ||
                                prev.note != next.note,
                            builder: (context, footerState) =>
                                // The route shows it once someone is picked;
                                // a host's own send button is always there.
                                !widget.embedded &&
                                    footerState.selectedIds.isEmpty
                                ? const SizedBox.shrink()
                                : ForwardBottomComposer(
                                    onClear: footerState.selectedIds.isEmpty
                                        ? null
                                        : cubit.clearSelection,
                                    sendLabel: widget.sendLabel,
                                    selectedIds: footerState.selectedIds,
                                    noteExpanded: _noteExpanded,
                                    onToggleNoteExpanded: _toggleNote,
                                    sharedNoteController: _sharedNoteController,
                                    onSharedNoteChanged: cubit.setNote,
                                    showSuggestedNoteHelper:
                                        footerState
                                            .lineageSuggestions
                                            .isNotEmpty &&
                                        footerState.note.trim().isNotEmpty &&
                                        _noteExpanded,
                                    onForward: widget.onSendPressed != null
                                        ? (widget.sendEnabled
                                              ? () => unawaited(
                                                  _handleForwardPressed(
                                                    context,
                                                  ),
                                                )
                                              : null)
                                        : (!widget.embedded &&
                                                  footerState.selectedCount > 0
                                              ? () => unawaited(
                                                  _handleForwardPressed(
                                                    context,
                                                  ),
                                                )
                                              : null),
                                  ),
                          ),
                        ],
                      ],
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
        ),
      ),
    );
  }

  Widget _pickerEntry({
    required BuildContext context,
    required ForwardCubit cubit,
    required ForwardState state,
    required ForwardCandidate candidate,
    required ForwardRecipientRowHost host,
    VoidCallback? onBuild,
  }) {
    final profile = _profile(state);
    final id = candidate.id;
    return ForwardRecipientPickerEntry(
      key: ValueKey('forward-picker-entry-$id'),
      candidate: candidate,
      host: host,
      profile: profile,
      expandedPersonalNoteRecipientId: _expandedPersonalNoteRecipientId,
      onToggle: () => _toggle(cubit, id),
      onOpenDetails: () => unawaited(
        showForwardCandidateContextSheet(
          sourceContext: context,
          forwardCubit: cubit,
          candidate: candidate,
          isPost: _isPost(state),
          onEditForward: () => _startEditForward(cubit, id),
        ),
      ),
      onOpenPersonalNote: () => _expandedPersonalNoteRecipientId.value = id,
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

    void addRows(
      Iterable<ForwardCandidate> people, {
      ForwardRecipientRowHost host = ForwardRecipientRowHost.pickerStandard,
    }) {
      for (final candidate in people) {
        slots.add(_RecipientListRow(candidate, host));
        if (state.editingRecipientId == candidate.id) {
          slots.add(const _RecipientListEditPanel());
        }
      }
    }

    void addSection(Key key, String label, List<ForwardCandidate> people) {
      if (people.isEmpty) return;
      slots.add(_RecipientListHeader(key, label, people.length));
      addRows(people);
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

    final profile = _profile(state);
    final visible = state.visibleRecipients;
    final suggested = profile.showsLineage
        ? state.lineageSuggestions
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
          for (final c in matches)
            if (!ForwardState.matchesName(c, query)) c,
        ],
      );
      return slots;
    }

    if (state.chainRecipients.isNotEmpty)
      slots.add(const _RecipientListChain());
    if (suggested.isNotEmpty) {
      slots.add(_RecipientListCanHelpHeader(suggested.length));
      addRows(suggested, host: ForwardRecipientRowHost.pickerLineage);
    }

    final newMutual =
        visible.where((c) => ForwardState.isNewMutualCandidate(c, now)).toList()
          ..sort(ForwardState.compareNewMutualNewestFirst);
    if (newMutual.isNotEmpty) {
      slots.add(const _RecipientListNewMutualHeader());
      addRows(newMutual);
    }
    final newIds = {for (final c in newMutual) c.id};
    List<ForwardCandidate> reached(Set<ForwardReachKind> kinds) => [
      for (final c in visible)
        if (!newIds.contains(c.id) && kinds.contains(c.effectiveReachKind)) c,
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
    if (wider.isEmpty) return slots;
    if (newMutual.isEmpty && direct.isEmpty && through.isEmpty) {
      addRows(wider);
    } else if (_widerNetworkExpanded) {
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
    return slots;
  }

  void _expandWiderNetwork() {
    setState(() => _widerNetworkExpanded = true);
  }

  Widget _buildNewMutualSectionHeader({
    required BuildContext context,
    required ForwardCubit cubit,
  }) {
    final tt = context.tt;
    final l10n = L10n.of(context)!;
    return Padding(
      key: ForwardRecipientPicker.newSectionKey,
      padding: EdgeInsets.symmetric(horizontal: tt.screenHPadding),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: TenturaSectionHeader(
              label: l10n.forwardSectionNewMutual,
              helperText: l10n.forwardSectionNewMutualHint,
            ),
          ),
          Padding(
            padding: EdgeInsets.only(top: tt.sectionGap),
            child: TextButton(
              key: const Key('ForwardRecipientPicker.newSelectAll'),
              onPressed: cubit.selectNewMutualCandidates,
              child: Text(l10n.forwardSectionNewMutualSelectAll),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSlot({
    required BuildContext context,
    required ForwardCubit cubit,
    required ForwardState state,
    required _RecipientListSlot slot,
  }) => switch (slot) {
    _RecipientListChain() => _buildChainRow(L10n.of(context)!, cubit, state),
    _RecipientListCanHelpHeader(:final count) => KeyedSubtree(
      key: ForwardRecipientPicker.canHelpSectionKey,
      child: buildLineageForwardSection(
        context,
        count: count,
        onClear: cubit.clearLineageSuggestions,
      ),
    ),
    _RecipientListNewMutualHeader() => _buildNewMutualSectionHeader(
      context: context,
      cubit: cubit,
    ),
    _RecipientListHeader(:final key, :final label, :final count) =>
      TenturaSectionHeader(key: key, label: label, count: count, inset: true),
    _RecipientListWiderExpander(:final hiddenCount) =>
      ForwardRecipientWiderExpander(
        key: ForwardRecipientPicker.widerExpanderKey,
        hiddenCount: hiddenCount,
        onExpand: _expandWiderNetwork,
      ),
    _RecipientListEditPanel() => ForwardEditPanel(
      controller: _editNoteController,
      onNoteChanged: cubit.setEditNote,
      onSave: () => unawaited(cubit.saveForwardEdit()),
      onCancel: cubit.cancelEditForward,
    ),
    _RecipientListRow(:final candidate, :final host) => _pickerEntry(
      context: context,
      cubit: cubit,
      state: state,
      candidate: candidate,
      host: host,
    ),
  };
}

sealed class _RecipientListSlot {
  const _RecipientListSlot();
}

final class _RecipientListChain extends _RecipientListSlot {
  const _RecipientListChain();
}

final class _RecipientListCanHelpHeader extends _RecipientListSlot {
  const _RecipientListCanHelpHeader(this.count);

  final int count;
}

final class _RecipientListNewMutualHeader extends _RecipientListSlot {
  const _RecipientListNewMutualHeader();
}

final class _RecipientListHeader extends _RecipientListSlot {
  const _RecipientListHeader(this.key, this.label, this.count);

  final Key key;
  final String label;
  final int count;
}

final class _RecipientListWiderExpander extends _RecipientListSlot {
  const _RecipientListWiderExpander(this.hiddenCount);

  final int hiddenCount;
}

final class _RecipientListEditPanel extends _RecipientListSlot {
  const _RecipientListEditPanel();
}

final class _RecipientListRow extends _RecipientListSlot {
  const _RecipientListRow(this.candidate, this.host);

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
    super.key,
  });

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
        horizontal: tt.screenHPadding,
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

enum _UncoveredSheetResult { sent }

class _UncoveredRecipientsSheet extends StatefulWidget {
  const _UncoveredRecipientsSheet({
    required this.recipientNames,
    required this.selectedCount,
    required this.initialSharedNote,
    required this.onForward,
    this.sendLabel,
  });

  final List<String> recipientNames;
  final int selectedCount;

  /// Confirm button label; defaults to «Forward to …».
  final String Function(int count)? sendLabel;
  final String initialSharedNote;
  final void Function(String sharedNote) onForward;

  @override
  State<_UncoveredRecipientsSheet> createState() =>
      _UncoveredRecipientsSheetState();
}

class _UncoveredRecipientsSheetState extends State<_UncoveredRecipientsSheet> {
  late final TextEditingController _sharedNoteController;
  late final String _initialSnapshot;

  @override
  void initState() {
    super.initState();
    _initialSnapshot = widget.initialSharedNote;
    _sharedNoteController = TextEditingController(text: _initialSnapshot);
  }

  @override
  void dispose() {
    _sharedNoteController.dispose();
    super.dispose();
  }

  bool get _isDirty =>
      _sharedNoteController.text.trim() != _initialSnapshot.trim();

  Future<void> _requestClose() => TenturaSheetDismissGuard.requestClose(
    context,
    isDirty: _isDirty,
    useRootNavigator: true,
  );

  void _forward() {
    widget.onForward(_sharedNoteController.text.trim());
    Navigator.of(context).pop(_UncoveredSheetResult.sent);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final tt = context.tt;

    return UnfocusSheetBody(
      child: TenturaSheetDismissGuard(
        isDirty: _isDirty,
        useRootNavigator: true,
        child: TenturaSheetBody.form(
          header: TenturaSheetHeader(
            title: l10n.forwardUncoveredRecipientsTitle,
            onClose: () => unawaited(_requestClose()),
            leading: TenturaInfoHintButton(
              fullText: l10n.forwardUncoveredSharedNoteInfo,
              semanticsLabel: l10n.forwardUncoveredSharedNoteInfo,
            ),
          ),
          footer: TenturaSheetActions(
            cancelLabel: l10n.buttonCancel,
            onCancel: _requestClose,
            primaryLabel: (widget.sendLabel ?? l10n.forwardToCount)(
              widget.selectedCount,
            ),
            onPrimary: _forward,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                l10n.forwardUncoveredSharedNoteInfo,
                style: TenturaText.bodySmall(tt.textMuted),
              ),
              SizedBox(height: tt.rowGap),
              Text(
                l10n.forwardUncoveredRecipientsListCaption,
                style: TenturaText.bodySmall(tt.textMuted),
              ),
              SizedBox(height: tt.tightGap),
              for (final name in widget.recipientNames)
                Padding(
                  padding: EdgeInsets.only(bottom: tt.tightGap),
                  child: Text(name, style: TenturaText.body(tt.text)),
                ),
              SizedBox(height: tt.rowGap),
              TextField(
                controller: _sharedNoteController,
                onChanged: (_) => setState(() {}),
                minLines: 2,
                maxLines: 4,
                decoration: forwardNoteInputDecoration(
                  context,
                  hintText: l10n.forwardUncoveredSharedNoteFieldHint,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
