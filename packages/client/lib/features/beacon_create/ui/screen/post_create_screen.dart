import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:tentura/app/router/root_router.dart';
import 'package:tentura/consts.dart';
import 'package:tentura/domain/port/unsaved_changes_guard_port.dart';
import 'package:tentura/data/repository/clipboard_image_repository.dart';
import 'package:tentura/data/repository/image_repository.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon_kind.dart';
import 'package:tentura/domain/entity/room_pending_upload.dart';
import 'package:tentura/features/beacon_threads/domain/room_host.dart';
import 'package:tentura/features/forward/domain/forward_target_profile.dart';
import 'package:tentura/features/forward/ui/bloc/forward_cubit.dart';
import 'package:tentura/features/forward/ui/widget/forward_recipient_picker.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/widget/pending_attachments.dart';

import '../bloc/beacon_create_cubit.dart';
import '../widget/composer_columns.dart';
import '../widget/cover_block.dart';
import '../widget/copy_existing_action.dart';
import 'beacon_create_screen.dart'
    show popCreateAndOpenLiveBeacon, syncDraftIdToBrowserUrl;

import 'package:tentura/features/beacon_threads/ui/widget/post_root_pin_card.dart';
import 'package:tentura/features/post_view/ui/post_remaining_label.dart';
import 'package:tentura/ui/widget/show_anchored_popup_menu.dart';

/// «Новый пост» (a new Post, #248, #720): a short form in two steps, like a
/// simplified Request form.
/// First the Post itself — text, photos and files, whether it may be
/// forwarded; then «Получатели», where «Отправить» publishes it to the people
/// chosen.
@RoutePage()
class PostCreateScreen extends StatefulWidget implements AutoRouteWrapper {
  const PostCreateScreen({
    @QueryParam(kQueryBeaconDraftId) this.draftId = '',
    @QueryParam(kQueryBeaconForwardTo) this.forwardToUserId = '',
    this.initialRecipientIds = const <String>{},
    this.onRecipientsChanged,
    this.onPublished,
    @QueryParam(kQueryBeaconForkFrom) this.forkSourceId = '',
    super.key,
  });

  /// Server draft id when reopening after reload (#1117).
  final String draftId;

  /// The Post this composer copies (#493); the server copy is made only at
  /// the first edit or save.
  final String forkSourceId;

  /// Optional profile-route recipient to preselect.
  final String forwardToUserId;

  /// Recipients explicitly picked in the map composer.
  final Set<String> initialRecipientIds;

  final void Function(Set<String>, Map<String, String>)? onRecipientsChanged;
  final VoidCallback? onPublished;

  /// The Post text field on the first step.
  static const textFieldKey = Key('PostCreate.Text');

  /// «Далее: получатели» on the first step.
  static const nextButtonKey = Key('PostCreate.Next');

  /// The row that opens the lifetime choice.
  static const lifetimeRowKey = Key('PostCreate.Lifetime');

  /// The chosen lifetime shown on that row.
  static const lifetimeValueKey = Key('PostCreate.LifetimeValue');

  @override
  State<PostCreateScreen> createState() => _PostCreateScreenState();

  @override
  Widget wrappedRoute(BuildContext context) => MultiBlocProvider(
    // The router reuses this page when the screen is pushed over itself to
    // copy a source; the key gives that copy its own cubits and state.
    key: ValueKey(forkSourceId),
    providers: [
      BlocProvider(
        create: (_) => BeaconCreateCubit(
          kind: BeaconKind.post,
          draftBeaconIdToLoad: draftId.isEmpty ? null : draftId,
          forkSourceIdToLoad: forkSourceId.isEmpty ? null : forkSourceId,
        ),
      ),
      BlocProvider(
        create: (_) => ForwardCubit(
          beaconId: '',
          embedded: true,
          targetProfile: ForwardTargetProfile.post,
          initialSelectedIds: {
            ...initialRecipientIds,
            if (forwardToUserId.isNotEmpty) forwardToUserId,
          },
        ),
      ),
    ],
    child: this,
  );
}

class _PostCreateScreenState extends State<PostCreateScreen>
    with PendingAttachmentsMixin, WidgetsBindingObserver {
  late final BeaconCreateCubit _createCubit;

  static final _bodyCounterFrom = (kBeaconDescriptionMaxLength * 0.8).ceil();

  final _text = TextEditingController();
  late final _textFocus = FocusNode(onKeyEvent: _onTextKey);
  // Keeps the field and its focus when a resize moves it between layouts.
  final _editorKey = GlobalKey();

  var _onRecipientsStep = false;
  var _draftEnsuring = false;
  bool _leaveInProgress = false;
  bool get _forwardable =>
      _createCubit.state.postForwardPolicy == BeaconForwardPolicyValue.open;
  int get _lifetimeHours => _createCubit.state.postLifetimeHours;
  bool _syncingComposer = false;
  var _hasContent = false;

  @override
  ImageRepository get attachmentImageRepository => GetIt.I<ImageRepository>();

  @override
  ClipboardImageRepository get attachmentClipboardRepository =>
      GetIt.I<ClipboardImageRepository>();

  @override
  void onPendingUploadsChanged() => _reportContent();

  @override
  void addPendingUpload(RoomPendingUpload upload) =>
      unawaited(_createCubit.addPostAttachment(upload));

  @override
  void removePendingUpload(int index) =>
      unawaited(_createCubit.removePostAttachment(pendingUploads[index]));

  void _syncComposer(BeaconCreateState state) {
    _syncingComposer = true;
    if (_text.text != state.description) _text.text = state.description;
    pendingUploads
      ..clear()
      ..addAll(state.postAttachments);
    _syncingComposer = false;
    _reportContent();
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _createCubit = context.read<BeaconCreateCubit>();
    _text.text = _createCubit.state.description;
    pendingUploads.addAll(_createCubit.state.postAttachments);
    _text.addListener(_onTextOrAttachmentChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _onTextOrAttachmentChanged();
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    if (GetIt.I.isRegistered<UnsavedChangesGuardPort>()) {
      final guard = GetIt.I<UnsavedChangesGuardPort>()..setDirty(this, false);
      if (guard case final DraftRouteLeaveGuard draftGuard) {
        draftGuard.setDraftRouteSave(this, null);
      }
    }
    _text.removeListener(_onTextOrAttachmentChanged);
    _text.dispose();
    _textFocus.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Only real edits: hiding an untouched copy must not create its draft.
    if (state == AppLifecycleState.hidden && _createCubit.hasUnpersistedEdits) {
      unawaited(_createCubit.flushPostDraft());
    }
  }

  void _onTextOrAttachmentChanged() {
    if (_syncingComposer) return;
    _createCubit.setPostBody(_text.text);
    _reportContent();
  }

  void _updateUnsavedLeaveGuard() {
    if (!GetIt.I.isRegistered<UnsavedChangesGuardPort>()) return;
    final guard = GetIt.I<UnsavedChangesGuardPort>()
      ..setDirty(this, _createCubit.hasUnpersistedEdits);
    if (guard case final DraftRouteLeaveGuard draftGuard) {
      draftGuard.setDraftRouteSave(
        this,
        _createCubit.hasUnpersistedEdits
            ? () async {
                await _createCubit.flushPostDraft();
                return !_createCubit.hasUnpersistedEdits;
              }
            : null,
      );
    }
  }

  void _reportContent() {
    final hasContent =
        _text.text.trim().isNotEmpty || pendingUploads.isNotEmpty;
    if (hasContent == _hasContent || !mounted) return;
    setState(() => _hasContent = hasContent);
    _updateUnsavedLeaveGuard();
  }

  /// Ctrl/Cmd+V also attaches a copied image; the field still pastes text.
  KeyEventResult _onTextKey(FocusNode node, KeyEvent event) {
    if (event is KeyDownEvent &&
        event.logicalKey == LogicalKeyboardKey.keyV &&
        isPasteShortcutPressed() &&
        !_createCubit.state.isLoading) {
      unawaited(pasteImageAttachment(fromKeyboard: true));
    }
    return KeyEventResult.ignored;
  }

  void _showRecipients() {
    if (!_hasContent) return;
    _textFocus.unfocus();
    setState(() => _onRecipientsStep = true);
    unawaited(_prepareRecipients());
  }

  /// The picker needs the server draft's id: save now, and let a late answer
  /// still open the picker.
  Future<void> _prepareRecipients() async {
    if (_draftEnsuring) return;
    setState(() => _draftEnsuring = true);
    try {
      await _createCubit.flushPostDraft();
    } finally {
      if (mounted) setState(() => _draftEnsuring = false);
    }
  }

  void _showForm() => setState(() => _onRecipientsStep = false);

  Future<void> _close() async {
    if (_leaveInProgress) return;
    _leaveInProgress = true;
    try {
      if (_createCubit.hasUnpersistedEdits) {
        if (_hasContent) {
          final l10n = L10n.of(context)!;
          final discard = await TenturaConfirmDialog.show(
            context: context,
            title: l10n.beaconCreateLeaveTitle,
            content: l10n.beaconCreateLeaveBody,
            confirmLabel: l10n.beaconCreateLeaveDiscard,
            cancelLabel: l10n.beaconCreateLeaveKeepDraft,
            emphasizeCancel: true,
          );
          if (discard == null || !mounted) return;
          if (discard) {
            await _createCubit.discardPost();
            if (_createCubit.hasPostDraft) return;
          } else {
            await _createCubit.flushPostDraft();
            if (_createCubit.hasUnpersistedEdits) return;
          }
        } else if (_createCubit.hasPostDraft) {
          await _createCubit.discardPost();
          if (_createCubit.hasPostDraft) return;
        }
      }
      if (!mounted) return;
      final forward = context.read<ForwardCubit>();
      // The picker applies the preselection only once its people load.
      widget.onRecipientsChanged?.call(
        {
          ...forward.state.candidatesLoad.isLoaded
              ? forward.state.selectedIds
              : forward.initialSelectedIds,
        },
        {...forward.state.perRecipientNotes},
      );
      // PopScope.canPop is false, so maybePop would re-enter this method.
      final route = ModalRoute.of(context);
      if (route != null && !route.isFirst) {
        Navigator.of(context).pop();
      } else {
        await context.router.navigatePath(kPathConversations);
      }
    } finally {
      _leaveInProgress = false;
    }
  }

  Future<void> _send() async {
    final cubit = _createCubit;
    final sent = await cubit.publishPost(
      body: _text.text,
      mentions: const [],
      forwardCubit: context.read<ForwardCubit>(),
      forwardPolicy: _forwardable
          ? BeaconForwardPolicyValue.open
          : BeaconForwardPolicyValue.closed,
      attachments: List.of(pendingUploads),
      lifetimeHours: _lifetimeHours,
    );
    final id = cubit.state.draftId;
    if (sent && mounted && id != null) {
      widget.onPublished?.call();
      await popCreateAndOpenLiveBeacon(context.router, beaconId: id);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final onRecipients = _onRecipientsStep;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_onRecipientsStep) {
          _showForm();
        } else {
          unawaited(_close());
        }
      },
      child: MultiBlocListener(
        listeners: [
          BlocListener<BeaconCreateCubit, BeaconCreateState>(
            bloc: _createCubit,
            listenWhen: (previous, current) {
              final prev = previous.draftId;
              final next = current.draftId;
              return widget.draftId.isEmpty &&
                  (prev == null || prev.isEmpty) &&
                  next != null &&
                  next.isNotEmpty;
            },
            listener: (context, state) {
              final id = state.draftId;
              if (id != null && id.isNotEmpty) {
                syncDraftIdToBrowserUrl(context.router, id);
              }
              _syncComposer(state);
            },
          ),
          BlocListener<BeaconCreateCubit, BeaconCreateState>(
            bloc: _createCubit,
            listenWhen: (previous, current) =>
                previous.draftId != current.draftId,
            listener: (context, state) {
              final id = state.draftId;
              if (id != null && id.isNotEmpty) {
                context.read<ForwardCubit>().bindBeacon(id);
              }
            },
          ),
          BlocListener<BeaconCreateCubit, BeaconCreateState>(
            bloc: _createCubit,
            listener: (_, state) {
              setState(() => _syncComposer(state));
              _updateUnsavedLeaveGuard();
            },
          ),
        ],
        child: ComposerColumns(
          twoColumns: !onRecipients,
          builder: (context, {required split}) => Scaffold(
            appBar: TenturaTopBar.of(
              context,
              title: Text(
                onRecipients ? l10n.beaconRecipients : l10n.postsTabNewPost,
              ),
              leading: onRecipients
                  ? IconButton(
                      icon: const Icon(Icons.arrow_back),
                      tooltip: MaterialLocalizations.of(
                        context,
                      ).backButtonTooltip,
                      onPressed: _showForm,
                    )
                  : IconButton(
                      icon: const Icon(Icons.close),
                      tooltip: MaterialLocalizations.of(
                        context,
                      ).closeButtonTooltip,
                      onPressed: () => unawaited(_close()),
                    ),
              actions: [
                if (onRecipients)
                  IconButton(
                    icon: const Icon(Icons.close),
                    tooltip: MaterialLocalizations.of(
                      context,
                    ).closeButtonTooltip,
                    onPressed: () => unawaited(_close()),
                  )
                else
                  Builder(
                    builder: (anchor) => IconButton(
                      icon: const Icon(Icons.more_vert),
                      tooltip: MaterialLocalizations.of(
                        context,
                      ).showMenuTooltip,
                      onPressed: () => unawaited(
                        showAnchoredPopupMenu<void>(
                          anchorContext: anchor,
                          sheetTitle: l10n.beaconHudOverflowMore,
                          items: [
                            if (_createCubit.state.isBlankNew)
                              PopupMenuItem<void>(
                                onTap: () => unawaited(_copyExisting()),
                                child: Text(l10n.copyExistingAction),
                              ),
                            PopupMenuItem<void>(
                              onTap: () => context
                                  .read<ScreenCubit>()
                                  .showBeaconCreate(),
                              child: Text(l10n.postCreateNeedHelp),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
              ],
              progress:
                  BlocSelector<BeaconCreateCubit, BeaconCreateState, bool>(
                    selector: (state) => state.isLoading,
                    builder: TenturaTopBar.loadingBar,
                  ),
            ),
            bottomNavigationBar: onRecipients || split
                ? null
                : _nextBar(context, l10n),
            body: SafeArea(
              child: BlocSelector<BeaconCreateCubit, BeaconCreateState, bool>(
                selector: (state) => state.isLoading,
                builder: (context, busy) => onRecipients
                    ? TenturaContentColumn(
                        child: _recipientsStep(context, l10n, busy: busy),
                      )
                    : _formStep(context, l10n, busy: busy, split: split),
              ),
            ),
          ),
        ),
      ),
    );
  }

  static const _lifetimeChoices = [6, 24, 72];

  String _lifetimeLabel(L10n l10n, int hours) => switch (hours) {
    6 => l10n.postCreateLifetime6h,
    24 => l10n.postCreateLifetime24h,
    _ => l10n.postCreateLifetime3d,
  };

  String _draftLifetimeVisibleLabel(L10n l10n) {
    final duration = Duration(hours: _lifetimeHours);
    return postRemainingVisibleLabel(l10n, duration);
  }

  Future<void> _copyExisting() => pickCopySource(
    context,
    kind: BeaconKind.post,
    onSelected: (context, sourceId) => context.router.root.push(
      PostCreateRoute(
        forkSourceId: sourceId,
        forwardToUserId: widget.forwardToUserId,
        initialRecipientIds: widget.initialRecipientIds,
        onRecipientsChanged: widget.onRecipientsChanged,
        onPublished: widget.onPublished,
      ),
    ),
  );

  /// The lifetime segments and what they mean: in the phone's sheet, or right
  /// in the settings column.
  List<Widget> _lifetimeChoice(
    TenturaTokens tt,
    L10n l10n, {
    required ValueChanged<int>? onChanged,
  }) => [
    SegmentedButton<int>(
      showSelectedIcon: false,
      segments: [
        for (final hours in _lifetimeChoices)
          ButtonSegment(value: hours, label: Text(_lifetimeLabel(l10n, hours))),
      ],
      selected: {_lifetimeHours},
      onSelectionChanged: onChanged == null
          ? null
          : (selected) => onChanged(selected.single),
    ),
    SizedBox(height: tt.rowGap),
    Text(
      l10n.postCreateLifetimeHint,
      style: TenturaText.bodySmall(tt.textMuted),
    ),
  ];

  /// Picking a lifetime applies it and closes the sheet; closing it any other
  /// way keeps the current one.
  Future<void> _pickLifetime(L10n l10n) async {
    final hours = await showTenturaAdaptiveSheet<int>(
      context: context,
      useBottomSafeArea: true,
      builder: (sheetContext) {
        final tt = sheetContext.tt;
        return TenturaSheetBody(
          header: TenturaSheetHeader(title: l10n.postCreateLifetimeLabel),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(height: tt.tightGap),
              ..._lifetimeChoice(
                tt,
                l10n,
                onChanged: (hours) => Navigator.of(sheetContext).pop(hours),
              ),
              SizedBox(height: tt.rowGap),
            ],
          ),
        );
      },
    );
    if (hours == null || !mounted) return;
    _createCubit.setPostLifetime(hours);
  }

  /// What the reader has to know before sending: how long the Post stays open
  /// and whether others may pass it on. The cover follows them.
  Widget _conditions(
    TenturaTokens tt,
    L10n l10n, {
    required bool busy,
    required bool inlineLifetime,
  }) => TenturaMenuGroup(
    children: [
      if (inlineLifetime)
        Padding(
          padding: tt.cardPadding,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                l10n.postCreateLifetimeLabel,
                style: TenturaText.bodyMedium(tt.text),
              ),
              SizedBox(height: tt.rowGap),
              ..._lifetimeChoice(
                tt,
                l10n,
                onChanged: busy ? null : _createCubit.setPostLifetime,
              ),
            ],
          ),
        )
      else
        // Its own node: otherwise a screen reader's tap target for the
        // lifetime also covers the switch below.
        MergeSemantics(
          child: TenturaMenuTile(
            key: PostCreateScreen.lifetimeRowKey,
            icon: TenturaLifetimePill.glyph,
            title: l10n.postCreateLifetimeLabel,
            subtitle: l10n.postCreateLifetimeHint,
            trailing: Text(
              _lifetimeLabel(l10n, _lifetimeHours),
              key: PostCreateScreen.lifetimeValueKey,
              style: TenturaText.bodyMedium(tt.info),
            ),
            keepChevron: true,
            onTap: busy ? null : () => unawaited(_pickLifetime(l10n)),
          ),
        ),
      SwitchListTile(
        contentPadding: EdgeInsets.only(
          left: tt.menuIconStart,
          right: tt.rowGap,
        ),
        minLeadingWidth: tt.iconSize,
        horizontalTitleGap: tt.avatarTextGap,
        // Same keylines as the row above on desktop density too.
        visualDensity: VisualDensity.standard,
        secondary: Icon(
          Icons.north_east,
          size: tt.iconSize,
          color: tt.textMuted,
        ),
        title: Text(
          l10n.postCreateAllowForwarding,
          style: TenturaText.bodyMedium(tt.text),
        ),
        subtitle: ExcludeSemantics(
          child: Text(
            _forwardable
                ? l10n.postCreateForwardingOnHint
                : l10n.postCreateForwardingOffHint,
            style: TenturaText.bodySmall(tt.textMuted),
          ),
        ),
        value: _forwardable,
        onChanged: busy
            ? null
            : (value) => _createCubit.setPostForwardPolicy(
                value
                    ? BeaconForwardPolicyValue.open
                    : BeaconForwardPolicyValue.closed,
              ),
      ),
      // Last, so that on a phone the conditions stay in view while typing.
      Padding(padding: tt.cardPadding, child: const CoverBlock()),
    ],
  );

  Widget _formStep(
    BuildContext context,
    L10n l10n, {
    required bool busy,
    required bool split,
  }) {
    final tt = context.tt;
    final compact = context.windowClass == WindowClass.compact;
    final canAttach = !busy && remainingAttachmentSlots > 0;
    final canPaste = supportsImagePaste;
    // Icons start on the text above them, not inset by the button's padding.
    final attachStyle = TextButton.styleFrom(
      padding: EdgeInsetsDirectional.only(end: tt.rowGap),
      alignment: AlignmentDirectional.centerStart,
    );
    final count = BeaconCreateCubit.postBodyLength(_text.text);
    final profile = context.read<ProfileCubit>().state.profile;
    final pin = RoomPostRootPin(messageId: '', excerpt: _text.text.trim());
    final replyHint = Text(
      l10n.postCreateReplyLifetimeHint(_lifetimeLabel(l10n, _lifetimeHours)),
      style: TenturaText.bodySmall(tt.textMuted),
    );
    return ComposerPanes(
      split: split,
      primary: [
        PostRootPinCard(
          pin: pin,
          collapsed: false,
          onTap: null,
          now: DateTime.now(),
          author: profile,
          editorLifetimeLabel: _draftLifetimeVisibleLabel(l10n),
          editorBody: KeyedSubtree(
            key: _editorKey,
            child: TextField(
              key: PostCreateScreen.textFieldKey,
              controller: _text,
              focusNode: _textFocus,
              enabled: !busy,
              autofocus: true,
              // Leaves room on a phone for what the Post does once sent.
              minLines: compact ? 3 : 6,
              maxLines: null,
              keyboardType: TextInputType.multiline,
              textCapitalization: TextCapitalization.sentences,
              decoration:
                  tenturaFormFieldDecoration(
                    context,
                    hintText: l10n.postCreateTextHint,
                  ).copyWith(
                    counterText: count >= _bodyCounterFrom
                        ? '$count/$kBeaconDescriptionMaxLength'
                        : '',
                  ),
            ),
          ),
        ),
        if (!split) ...[SizedBox(height: tt.rowGap), replyHint],
        TenturaAnimatedHeight(
          child: pendingUploads.isEmpty
              ? const SizedBox.shrink()
              : Padding(
                  padding: EdgeInsets.only(top: tt.rowGap),
                  child: Wrap(
                    spacing: tt.rowGap,
                    runSpacing: tt.rowGap,
                    children: [
                      for (var i = 0; i < pendingUploads.length; i++)
                        PendingAttachmentPreview(
                          upload: pendingUploads[i],
                          onRemove:
                              busy ||
                                  (_createCubit.state.draftId == null &&
                                      pendingUploads[i] is SavedRoomUpload)
                              ? null
                              : () => removePendingUpload(i),
                        ),
                    ],
                  ),
                ),
        ),
        SizedBox(height: tt.tightGap),
        Wrap(
          spacing: tt.tightGap,
          children: [
            TextButton.icon(
              style: attachStyle,
              onPressed: canAttach
                  ? () => unawaited(pickImageAttachments())
                  : null,
              icon: const Icon(Icons.photo_outlined),
              label: Text(l10n.beaconRoomAttachPickImages),
            ),
            TextButton.icon(
              style: attachStyle,
              onPressed: canAttach
                  ? () => unawaited(pickFileAttachments())
                  : null,
              icon: const Icon(Icons.attach_file_rounded),
              label: Text(l10n.beaconRoomAttachPickFiles),
            ),
            Tooltip(
              message: !canPaste
                  ? l10n.beaconRoomAttachPasteImageUnsupported
                  : compact
                  ? l10n.beaconRoomAttachPasteImage
                  : '',
              child: TextButton.icon(
                style: attachStyle,
                onPressed: canAttach && canPaste
                    ? () => unawaited(pasteImageAttachment())
                    : null,
                icon: const Icon(Icons.content_paste_rounded),
                // The short word keeps the three in one row on a phone.
                label: Text(
                  compact
                      ? l10n.postCreatePasteShort
                      : l10n.beaconRoomAttachPasteImage,
                  semanticsLabel: l10n.beaconRoomAttachPasteImage,
                ),
              ),
            ),
          ],
        ),
      ],
      supporting: [
        if (!split) SizedBox(height: tt.tightGap),
        _conditions(tt, l10n, busy: busy, inlineLifetime: split),
        if (split) ...[
          SizedBox(height: tt.rowGap),
          replyHint,
          SizedBox(height: tt.rowGap),
          _nextButton(l10n),
        ],
      ],
    );
  }

  Widget _recipientsStep(
    BuildContext context,
    L10n l10n, {
    required bool busy,
  }) {
    final draftId = _createCubit.state.draftId;
    if (draftId == null || draftId.isEmpty) {
      final muted = TenturaText.bodySmall(context.tt.textMuted);
      return Center(
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: context.tt.screenHPadding),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: _draftEnsuring
                ? [
                    const TenturaCircularProgress(adaptive: true),
                    SizedBox(height: context.tt.rowGap),
                    Text(l10n.beaconRecipientsPreparing, style: muted),
                  ]
                : [
                    Text(
                      l10n.beaconRecipientsPrepareFailed,
                      style: muted,
                      textAlign: TextAlign.center,
                    ),
                    SizedBox(height: context.tt.rowGap),
                    TenturaCommandButton(
                      label: l10n.myWorkRetry,
                      onPressed: () => unawaited(_prepareRecipients()),
                    ),
                  ],
          ),
        ),
      );
    }
    // The picker and the Post preview inset their own rows.
    return BlocSelector<ForwardCubit, ForwardState, bool>(
      selector: (state) => state.selectedIds.isNotEmpty,
      builder: (context, hasRecipients) => ForwardRecipientPicker(
        beaconId: draftId,
        isLive: _createCubit.state.isLive,
        embedded: true,
        sendEnabled: hasRecipients && !busy,
        externalActionLoading: busy,
        sendLabel: l10n.postCreateSendToCount,
        opensSendForm: false,
        copyProfile: ForwardTargetProfile.post,
        onSendPressed: () => unawaited(_send()),
        header: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            PostRootDraftPreviewCard(
              excerpt: _text.text.trim(),
              onTap: _showForm,
            ),
            if (_createCubit.descriptionTooLong)
              Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: context.tt.screenHPadding,
                ),
                child: InputDecorator(
                  decoration: tenturaFormFieldDecoration(
                    context,
                    errorText: l10n.beaconDescriptionTooLong(
                      kBeaconDescriptionMaxLength,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  /// «Далее: получатели», sitting in the form's column like the Request form.
  Widget _nextBar(BuildContext context, L10n l10n) {
    final tt = context.tt;
    return Material(
      color: tt.surface,
      child: SafeArea(
        child: Center(
          heightFactor: 1,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: tt.contentMaxWidth ?? double.infinity,
            ),
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                tt.screenHPadding,
                tt.rowGap,
                tt.screenHPadding,
                tt.rowGap,
              ),
              child: _nextButton(l10n),
            ),
          ),
        ),
      ),
    );
  }

  Widget _nextButton(L10n l10n) => TenturaSheetActions(
    primaryKey: PostCreateScreen.nextButtonKey,
    primaryLabel: l10n.beaconCreateNextRecipients,
    onPrimary: _hasContent ? _showRecipients : null,
  );
}
