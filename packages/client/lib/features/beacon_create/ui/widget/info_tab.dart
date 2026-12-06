import 'dart:async' show unawaited;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get_it/get_it.dart';

import 'package:tentura/domain/entity/beacon_fact_card.dart';
import 'package:tentura/ui/widget/facts_to_bring_checklist.dart';
import 'package:tentura/env.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon_schedule.dart';
import 'package:tentura/domain/entity/coordinates.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/util/code_unit_length_formatter.dart';
import 'package:tentura/ui/util/schedule_date_format.dart';
import 'package:tentura/ui/util/string_input_validator.dart';
import 'package:tentura/ui/test_ids.dart';
import 'package:tentura/ui/widget/unfocus_sheet_body.dart';
import 'package:tentura/features/beacon/ui/widget/beacon_discoverability_control.dart';
import 'package:tentura/features/capability/ui/widget/capability_chip_set.dart';
import 'package:tentura/features/capability/ui/widget/capability_search_field.dart';
import 'package:tentura/features/context/ui/widget/context_drop_down.dart';
import 'package:tentura/features/geo/ui/dialog/choose_location_dialog.dart';

import 'package:tentura_root/domain/entity/beacon_cover_source.dart';
import 'package:tentura/domain/capability/capability_tag.dart';
import 'package:tentura/ui/util/capability_tag_presenter.dart';

import '../bloc/beacon_create_cubit.dart';
import 'brought_facts_section.dart';
import 'cover_block.dart';
import 'cover_symbol_sheet.dart';
import 'create_details_row.dart';
import 'image_tab.dart';
import 'post_bud_invite_step.dart';

class InfoTab extends StatefulWidget {
  const InfoTab({
    this.openImagesInitially = false,
    super.key,
  });

  /// When true (e.g. `?tab=image`), open/focus the Images editor after first frame.
  final bool openImagesInitially;

  /// «Child request of ‘…’» above a new child request's title (#735).
  static const childOfBannerKey = Key('BeaconCreate.ChildOfBanner');

  @override
  State<InfoTab> createState() => _InfoTabState();
}

class _InfoTabState extends State<InfoTab> with StringInputValidator {
  final _env = GetIt.I<Env>();
  final _titleFocus = FocusNode();
  final _descriptionFocus = FocusNode();
  bool _didOpenCoverInitially = false;
  bool _titleBlurred = false;
  bool _descriptionBlurred = false;
  bool _titleHadFocus = false;
  bool _descriptionHadFocus = false;

  // Set by the length formatter when the current edit was cut to fit; turned
  // into the "shortened" notice by the field's next onChanged (#397).
  bool _titleCutThisEdit = false;
  bool _descriptionCutThisEdit = false;
  bool _titleShortened = false;
  bool _descriptionShortened = false;

  late final _l10n = L10n.of(context)!;

  late final _theme = Theme.of(context);

  late final _cubit = context.read<BeaconCreateCubit>();

  /// Declared timing meaning (event / deadline / none). Held locally so the user
  /// can pick a mode before choosing a date; initialized from existing dates so
  /// editing preselects the right mode.
  late final ValueNotifier<BeaconScheduleKind> _timingKindNotifier =
      ValueNotifier(
        _deriveTimingKind(
          _cubit.state.startAt,
          _cubit.state.endAt,
        ),
      );

  late final _titleController = TextEditingController(
    text: _cubit.state.title,
  );

  late final _descriptionController = TextEditingController(
    text: _cubit.state.description,
  );

  late final _locationController = TextEditingController(
    text: _cubit.state.location,
  );

  /// Set while one of the editor's sheets or dialogs is opening or open.
  bool _overlayBusy = false;

  /// Runs [open] unless another row's overlay is already opening or open, so
  /// repeat taps cannot queue a second one behind it (GitHub #242). Overlays
  /// opened from inside a sheet bypass this and call the opener directly.
  Future<void> _openOverlay(Future<void> Function() open) async {
    if (_overlayBusy) return;
    _overlayBusy = true;
    try {
      await open();
    } finally {
      _overlayBusy = false;
    }
  }

  @override
  void initState() {
    super.initState();
    _titleFocus.addListener(_onTitleFocusChange);
    _descriptionFocus.addListener(_onDescriptionFocusChange);
    if (widget.openImagesInitially) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _didOpenCoverInitially) return;
        _didOpenCoverInitially = true;
        unawaited(_openOverlay(() => _showCoverSheet(context)));
      });
    }
  }

  // FocusNode listeners also fire on non-focus changes (e.g. canRequestFocus),
  // so latch "blurred" only on a real focused → unfocused transition.
  void _onTitleFocusChange() {
    final hadFocus = _titleHadFocus;
    _titleHadFocus = _titleFocus.hasFocus;
    if (hadFocus && !_titleFocus.hasFocus && mounted) {
      setState(() => _titleBlurred = true);
    }
  }

  void _onDescriptionFocusChange() {
    final hadFocus = _descriptionHadFocus;
    _descriptionHadFocus = _descriptionFocus.hasFocus;
    if (hadFocus && !_descriptionFocus.hasFocus && mounted) {
      setState(() => _descriptionBlurred = true);
    }
  }

  @override
  void dispose() {
    _titleFocus
      ..removeListener(_onTitleFocusChange)
      ..dispose();
    _descriptionFocus
      ..removeListener(_onDescriptionFocusChange)
      ..dispose();
    _timingKindNotifier.dispose();
    _titleController.dispose();
    _descriptionController.dispose();
    _locationController.dispose();
    super.dispose();
  }

  Future<void> _flushDraft() async {
    _commitFormFieldsToCubit();
    await _cubit.flushAutosave();
  }

  /// Clears primary focus after an overlay route pops so Navigator restoration
  /// cannot leave a non-editing target (e.g. picker InkWell) holding focus on web.
  void _clearFocusAfterOverlay() {
    FocusManager.instance.primaryFocus?.unfocus();
  }

  /// Copies in-flight [TextEditingController] text into the cubit so modal sheets
  /// cannot leave draft state behind if focus/IME did not flush
  /// [TextFormField.onChanged] before the overlay opened.
  void _commitFormFieldsToCubit() {
    final s = _cubit.state;
    if (_titleController.text != s.title) {
      _cubit.setTitle(_titleController.text);
    }
    if (_descriptionController.text != s.description) {
      _cubit.setDescription(_descriptionController.text);
    }
  }

  Future<void> _showRequirementsSheet(
    BuildContext context, {
    bool reopenSymbolAfterSave = false,
  }) async {
    // Open at once: waiting here for the draft save (the first one creates
    // the draft on the server) left the first tap looking dead, so it took a
    // second tap (#741). The sheet only edits needs, which the save does not
    // touch; the save runs alongside.
    _commitFormFieldsToCubit();
    unawaited(_cubit.flushAutosave());
    if (!context.mounted) return;
    final l10n = L10n.of(context)!;
    final baseline = Set<String>.from(_cubit.state.needs);
    var selected = Set<String>.from(baseline);
    var query = '';

    bool hasUnsavedChanges() =>
        baseline.length != selected.length || !baseline.containsAll(selected);

    Future<void> requestClose(BuildContext ctx) async {
      if (!hasUnsavedChanges()) {
        Navigator.of(ctx).pop();
        return;
      }
      final confirmed = await TenturaConfirmDialog.show(
        context: ctx,
        title: l10n.beaconRequirementsDiscardTitle,
        content: l10n.beaconRequirementsDiscardBody,
        confirmLabel: l10n.beaconRequirementsDiscardConfirm,
        cancelLabel: l10n.buttonCancel,
      );
      if ((confirmed ?? false) && ctx.mounted) {
        Navigator.of(ctx).pop();
      }
    }

    await showTenturaAdaptiveSheet<void>(
      context: context,
      showDragHandle: false,
      builder: (_) => UnfocusSheetBody(
        child: StatefulBuilder(
          builder: (ctx, setModalState) {
            final tt = ctx.tt;
            final scheme = Theme.of(ctx).colorScheme;

            void saveAndClose() {
              _commitFormFieldsToCubit();
              final saved = Set<String>.from(selected);
              _cubit.setNeeds(saved);
              Navigator.of(ctx).pop();
              if (reopenSymbolAfterSave && saved.isNotEmpty) {
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (!mounted) return;
                  unawaited(
                    CoverSymbolSheet.show(
                      context,
                      cubit: _cubit,
                      onManageCapabilities: () => unawaited(
                        _showRequirementsSheet(
                          context,
                          reopenSymbolAfterSave: true,
                        ),
                      ),
                    ),
                  );
                });
              }
            }

            return Focus(
              autofocus: true,
              child: Shortcuts(
                shortcuts: const {
                  SingleActivator(LogicalKeyboardKey.escape):
                      _DismissRequirementsSheetIntent(),
                },
                child: Actions(
                  actions: {
                    _DismissRequirementsSheetIntent:
                        CallbackAction<_DismissRequirementsSheetIntent>(
                          onInvoke: (_) {
                            unawaited(requestClose(ctx));
                            return null;
                          },
                        ),
                  },
                  child: PopScope(
                    canPop: !hasUnsavedChanges(),
                    onPopInvokedWithResult: (didPop, _) async {
                      if (didPop) return;
                      await requestClose(ctx);
                    },
                    child: DraggableScrollableSheet(
                      expand: false,
                      initialChildSize: 0.7,
                      minChildSize: 0.4,
                      maxChildSize: 0.95,
                      builder: (_, scrollController) => Column(
                        children: [
                          Padding(
                            padding: EdgeInsets.fromLTRB(
                              tt.screenHPadding,
                              tt.sectionGap,
                              tt.screenHPadding,
                              tt.tightGap * 2,
                            ),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    l10n.beaconRequirementsTitle,
                                    style: Theme.of(ctx).textTheme.titleMedium,
                                  ),
                                ),
                                FilledButton(
                                  onPressed: saveAndClose,
                                  child: Text(l10n.buttonSave),
                                ),
                                // Asks first when there are unsaved changes,
                                // like Escape and the scrim (#444).
                                IconButton(
                                  tooltip: l10n.buttonClose,
                                  onPressed: () => unawaited(requestClose(ctx)),
                                  icon: const Icon(Icons.close_rounded),
                                ),
                              ],
                            ),
                          ),
                          Expanded(
                            // The groups overflow the sheet on desktop zoom
                            // too, where nothing showed there is more below
                            // ("Other" clipped, #436): keep the thumb shown.
                            child: Scrollbar(
                              controller: scrollController,
                              thumbVisibility: true,
                              child: ScrollConfiguration(
                                // One thumb: no second, automatic desktop one.
                                behavior: ScrollConfiguration.of(
                                  ctx,
                                ).copyWith(scrollbars: false),
                                child: ListView(
                                  controller: scrollController,
                                  padding: EdgeInsets.only(
                                    left: tt.screenHPadding,
                                    right: tt.screenHPadding,
                                    // The compact sheet runs under the home
                                    // indicator; clear it so the last category
                                    // ("Other") scrolls fully into view (#436).
                                    bottom:
                                        tt.sectionGap * 2 +
                                        MediaQuery.paddingOf(ctx).bottom,
                                  ),
                                  children: [
                                    Text(
                                      l10n.beaconRequirementsSheetHint,
                                      style: TenturaText.bodySmall(
                                        scheme.onSurfaceVariant,
                                      ),
                                    ),
                                    SizedBox(height: tt.rowGap),
                                    CapabilitySearchField(
                                      onChanged: (q) =>
                                          setModalState(() => query = q),
                                    ),
                                    SizedBox(height: tt.rowGap),
                                    CapabilityChipSet(
                                      selectedSlugs: selected,
                                      query: query,
                                      onChanged: (s) =>
                                          setModalState(() => selected = s),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  Future<void> _showTimingSheet(BuildContext context) async {
    await _flushDraft();
    if (!context.mounted) return;
    final l10n = L10n.of(context)!;
    // Everything done in the sheet (segment switches and picked dates) is
    // provisional until OK: closing it any other way ((x), scrim, Escape,
    // back) puts the timing back as it was on open (UI review; #607).
    final kindOnOpen = _timingKindNotifier.value;
    final timingOnOpen = _cubit.state;
    final confirmed = await showTenturaAdaptiveSheet<bool>(
      context: context,
      builder: (_) => UnfocusSheetBody(
        child: SafeArea(
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              context.tt.screenHPadding,
              context.tt.sectionGap,
              context.tt.screenHPadding,
              context.tt.sectionGap,
            ),
            child: ValueListenableBuilder<BeaconScheduleKind>(
              valueListenable: _timingKindNotifier,
              builder: (ctx, timingKind, _) {
                final tt = ctx.tt;
                return Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            l10n.beaconTimingWhenTitle,
                            style: Theme.of(ctx).textTheme.titleMedium,
                          ),
                        ),
                        // A way out besides the scrim (#444).
                        IconButton(
                          tooltip: l10n.buttonClose,
                          onPressed: () => Navigator.of(ctx).pop(),
                          icon: const Icon(Icons.close_rounded),
                        ),
                      ],
                    ),
                    SizedBox(height: tt.rowGap),
                    SegmentedButton<BeaconScheduleKind>(
                      // Filled + checked so the choice in use is clear (#434).
                      style: SegmentedButton.styleFrom(
                        selectedBackgroundColor: Theme.of(
                          ctx,
                        ).colorScheme.primary,
                        selectedForegroundColor: Theme.of(
                          ctx,
                        ).colorScheme.onPrimary,
                      ),
                      segments: [
                        ButtonSegment(
                          value: BeaconScheduleKind.deadline,
                          label: Text(l10n.beaconTimingDeadline),
                        ),
                        ButtonSegment(
                          value: BeaconScheduleKind.event,
                          label: Text(l10n.beaconTimingEvent),
                        ),
                        ButtonSegment(
                          value: BeaconScheduleKind.none,
                          label: Text(l10n.beaconTimingNone),
                        ),
                      ],
                      selected: {timingKind},
                      onSelectionChanged: (s) => _onTimingKindChanged(s.first),
                    ),
                    SizedBox(height: tt.tightGap * 2),
                    Text(
                      _timingKindHint(timingKind),
                      style: TenturaText.bodySmall(
                        Theme.of(ctx).colorScheme.onSurfaceVariant,
                      ),
                    ),
                    if (timingKind != BeaconScheduleKind.none)
                      Padding(
                        padding: EdgeInsets.only(top: tt.rowGap),
                        child:
                            BlocSelector<
                              BeaconCreateCubit,
                              BeaconCreateState,
                              String
                            >(
                              bloc: _cubit,
                              selector: _timingSummary,
                              builder: (_, displayText) => _pickerField(
                                key: const Key('BeaconCreate.TimingField'),
                                hint: l10n.beaconTimingPickDate,
                                semanticsLabel:
                                    timingKind == BeaconScheduleKind.deadline
                                    ? l10n.beaconTimingDeadline
                                    : l10n.beaconTimingEvent,
                                displayText: displayText,
                                suffixIcon: const Icon(TenturaIcons.calendar),
                                onTap: () => unawaited(
                                  timingKind == BeaconScheduleKind.deadline
                                      ? _pickDeadline(context)
                                      : _pickEventDates(context),
                                ),
                              ),
                            ),
                      ),
                    SizedBox(height: tt.sectionGap),
                    Align(
                      alignment: AlignmentDirectional.centerEnd,
                      child: FilledButton(
                        onPressed: () => Navigator.of(ctx).pop(true),
                        child: Text(l10n.buttonOk),
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
    if (confirmed == true) return;
    final now = _cubit.state;
    if (now.startAt != timingOnOpen.startAt ||
        now.endAt != timingOnOpen.endAt ||
        now.deadlineDate != timingOnOpen.deadlineDate ||
        now.cachedDeadlineDate != timingOnOpen.cachedDeadlineDate ||
        now.cachedDeadlineAt != timingOnOpen.cachedDeadlineAt ||
        now.cachedEventStartAt != timingOnOpen.cachedEventStartAt ||
        now.cachedEventEndAt != timingOnOpen.cachedEventEndAt) {
      _cubit.restoreTiming(timingOnOpen);
    }
    if (mounted) _timingKindNotifier.value = kindOnOpen;
  }

  Future<void> _showCoverSheet(BuildContext context) async {
    await _flushDraft();
    if (!context.mounted) return;
    final l10n = L10n.of(context)!;
    final tt = context.tt;
    await showTenturaAdaptiveSheet<void>(
      context: context,
      builder: (_) => UnfocusSheetBody(
        child: DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.75,
          minChildSize: 0.4,
          maxChildSize: 0.95,
          builder: (ctx, _) => Column(
            children: [
              Padding(
                padding: EdgeInsets.fromLTRB(
                  tt.screenHPadding,
                  tt.sectionGap,
                  tt.screenHPadding,
                  tt.tightGap * 2,
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        l10n.beaconCreateCoverRow,
                        style: Theme.of(ctx).textTheme.titleMedium,
                      ),
                    ),
                    IconButton(
                      tooltip: l10n.buttonClose,
                      onPressed: () => Navigator.of(ctx).pop(),
                      icon: const Icon(Icons.close_rounded),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: EdgeInsets.symmetric(horizontal: tt.screenHPadding),
                child: BlocProvider<BeaconCreateCubit>.value(
                  value: _cubit,
                  child: CoverBlock(
                    onManageCapabilities: () => unawaited(
                      _showRequirementsSheet(
                        context,
                        reopenSymbolAfterSave: true,
                      ),
                    ),
                  ),
                ),
              ),
              SizedBox(height: tt.sectionGap),
              Expanded(
                child: BlocProvider<BeaconCreateCubit>.value(
                  value: _cubit,
                  child: const ImageTab(),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  InputDecoration _createFieldDecoration({
    String? hintText,
    String? labelText,
    String? helperText,
  }) {
    final tt = context.tt;
    return InputDecoration(
      hintText: hintText,
      labelText: labelText,
      helperText: helperText,
      hintStyle: TenturaText.bodyMedium(tt.textMuted),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tt = context.tt;
    return BlocListener<BeaconCreateCubit, BeaconCreateState>(
      bloc: _cubit,
      listenWhen: (prev, curr) =>
          prev.title != curr.title ||
          prev.description != curr.description ||
          prev.location != curr.location ||
          prev.startAt != curr.startAt ||
          prev.endAt != curr.endAt,
      listener: (context, state) {
        if (_titleController.text != state.title) {
          _titleController.text = state.title;
        }
        if (_descriptionController.text != state.description) {
          _descriptionController.text = state.description;
        }
        if (_locationController.text != state.location) {
          _locationController.text = state.location;
        }
        if (state.startAt != null || state.endAt != null) {
          final derived = _deriveTimingKind(state.startAt, state.endAt);
          if (_timingKindNotifier.value != derived) {
            _timingKindNotifier.value = derived;
          }
        }
      },
      child: BlocListener<BeaconCreateCubit, BeaconCreateState>(
        bloc: _cubit,
        listenWhen: (prev, curr) =>
            !prev.showValidationHints && curr.showValidationHints,
        listener: (context, state) {
          setState(() {
            _titleBlurred = true;
            _descriptionBlurred = true;
          });
          switch (state.publishBlocker) {
            case BeaconPublishBlocker.title:
              _titleFocus.requestFocus();
            case BeaconPublishBlocker.description:
              _descriptionFocus.requestFocus();
            case null:
              break;
          }
        },
        child: ListView(
          // Floating labels on the first field sit above the border (#339).
          clipBehavior: Clip.none,
          children: [
            _copiedFromBanner(tt),
            const BroughtFactsSection(),
            _childOfBanner(tt),
            // Room above the field for its floating label, which sits half
            // over the top border and was clipped by the list (#339).
            Padding(
              padding: EdgeInsets.only(top: tt.rowGap),
              child: _titleField(context, tt),
            ),
            SizedBox(height: tt.sectionGap + tt.rowGap),
            _descriptionField(context, tt),
            SizedBox(height: tt.sectionGap + tt.rowGap),
            _detailsCard(context, tt),
          ],
        ),
      ),
    );
  }

  /// One line naming the request a «Create from this request» copy came
  /// from (#493); nothing for any other editor.
  Widget _copiedFromBanner(TenturaTokens tt) =>
      BlocSelector<BeaconCreateCubit, BeaconCreateState, String>(
        bloc: _cubit,
        selector: (state) => state.forkSourceTitle,
        builder: (context, sourceTitle) => sourceTitle.isEmpty
            ? const SizedBox.shrink()
            : Padding(
                padding: EdgeInsets.only(bottom: tt.rowGap),
                child: Text(
                  _l10n.beaconCopiedFromBanner(sourceTitle),
                  key: const Key('BeaconCreate.CopiedFromBanner'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TenturaText.bodySmall(tt.textMuted),
                ),
              ),
      );

  /// One line naming the Request a new child request will belong to, e.g.
  /// one made from a discussion message (#735); nothing for any other editor
  /// or for a Post bud.
  Widget _childOfBanner(TenturaTokens tt) =>
      BlocSelector<BeaconCreateCubit, BeaconCreateState, String>(
        bloc: _cubit,
        selector: (state) =>
            state.isChildMode && !state.isPostBud && !state.isEditMode
            ? state.childParentTitle
            : '',
        builder: (context, parentTitle) => parentTitle.isEmpty
            ? const SizedBox.shrink()
            : Padding(
                padding: EdgeInsets.only(bottom: tt.rowGap),
                child: Text(
                  _l10n.beaconCreateChildOfBanner(parentTitle),
                  key: InfoTab.childOfBannerKey,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TenturaText.bodySmall(tt.textMuted),
                ),
              ),
      );

  static final _descriptionCounterFrom = (kBeaconDescriptionMaxLength * 0.8)
      .floor();

  /// When [BoxConstraints.maxHeight] is unbounded (a [ListView] child), the
  /// multiline description must not use `maxLines: null`; web text-input uses
  /// the editable render box size on every frame and can encode NaN/Infinity
  /// (#1395). Matches the capped-lines pattern in profile edit.
  static const _descriptionMaxLinesInScroll = 16;

  int _descriptionMaxLines(
    BoxConstraints constraints,
    TextStyle style,
    TextDirection textDirection,
  ) {
    const minLines = 4;
    if (!constraints.maxHeight.isFinite) {
      return _descriptionMaxLinesInScroll;
    }
    final painter = TextPainter(
      text: TextSpan(text: 'A', style: style),
      maxLines: 1,
      textDirection: textDirection,
    )..layout();
    final lineHeight = painter.height;
    if (lineHeight <= 0) {
      return _descriptionMaxLinesInScroll;
    }
    return (constraints.maxHeight / lineHeight).floor().clamp(minLines, 48);
  }

  String? _titleError({required bool show}) {
    if (!show) return null;
    return beaconTitleValidator(_l10n, _titleController.text.trim());
  }

  String? _descriptionError({required bool show}) {
    if (!show) return null;
    return beaconDescriptionValidator(_l10n, _descriptionController.text);
  }

  Widget _titleField(BuildContext context, TenturaTokens tt) {
    return BlocBuilder<BeaconCreateCubit, BeaconCreateState>(
      bloc: _cubit,
      buildWhen: (p, c) =>
          p.showValidationHints != c.showValidationHints ||
          p.isEditMode != c.isEditMode ||
          p.title != c.title,
      builder: (context, state) {
        final invalidTitle =
            beaconTitleValidator(_l10n, _titleController.text.trim()) != null;
        final show =
            _titleBlurred ||
            state.showValidationHints ||
            (state.isEditMode && invalidTitle);
        final error = _titleError(show: show);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Semantics(
              identifier: TestIds.requestTitle,
              textField: true,
              child: TextFormField(
                key: TestIds.key(TestIds.requestTitle),
                focusNode: _titleFocus,
                controller: _titleController,
                style: tenturaFormFieldTextStyle(context),
                keyboardType: TextInputType.text,
                maxLength: kBeaconTitleMaxLength,
                inputFormatters: [
                  CodeUnitLengthLimitingTextInputFormatter(
                    kBeaconTitleMaxLength,
                    onTruncated: () => _titleCutThisEdit = true,
                  ),
                ],
                onTapOutside: (_) => FocusScope.of(context).unfocus(),
                onChanged: (v) {
                  _cubit.setTitle(v);
                  setState(() {
                    _titleShortened = _titleCutThisEdit;
                    _titleCutThisEdit = false;
                  });
                },
                onSaved: (value) => _cubit.setTitle(value ?? ''),
                decoration: tenturaFormFieldDecoration(
                  context,
                  labelText: _l10n.beaconCreateTitleHint,
                  errorText: error,
                ).copyWith(counterText: ''),
              ),
            ),
            if (_titleShortened) _shortenedNotice(tt),
            ListenableBuilder(
              listenable: _titleController,
              builder: (context, _) {
                // Code units, as the validators and the server count them.
                final n = _titleController.text.length;
                return Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: Text(
                    '$n/$kBeaconTitleMaxLength',
                    style: TenturaText.withTabular(
                      TenturaText.bodySmall(tt.textMuted),
                    ),
                  ),
                );
              },
            ),
          ],
        );
      },
    );
  }

  /// Says a paste was cut to the field's limit, so the clamp is not silent.
  Widget _shortenedNotice(TenturaTokens tt) => Padding(
    padding: EdgeInsets.only(top: tt.rowGap),
    child: Text(
      _l10n.beaconCreateTextShortenedNotice,
      style: TenturaText.bodySmall(tt.textMuted),
    ),
  );

  Widget _descriptionField(BuildContext context, TenturaTokens tt) {
    return BlocBuilder<BeaconCreateCubit, BeaconCreateState>(
      bloc: _cubit,
      buildWhen: (p, c) => p.showValidationHints != c.showValidationHints,
      builder: (context, state) {
        final show = _descriptionBlurred || state.showValidationHints;
        final error = _descriptionError(show: show);
        return LayoutBuilder(
          builder: (context, constraints) {
            final fieldStyle = tenturaFormFieldTextStyle(context);
            final maxLines = _descriptionMaxLines(
              constraints,
              fieldStyle,
              Directionality.of(context),
            );
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Semantics(
                  identifier: TestIds.requestDescription,
                  textField: true,
                  child: TextFormField(
                    key: TestIds.key(TestIds.requestDescription),
                    focusNode: _descriptionFocus,
                    controller: _descriptionController,
                    style: fieldStyle,
                    keyboardType: TextInputType.multiline,
                    minLines: 4,
                    maxLines: maxLines,
                    maxLength: kBeaconDescriptionMaxLength,
                    inputFormatters: [
                      CodeUnitLengthLimitingTextInputFormatter(
                        kBeaconDescriptionMaxLength,
                        onTruncated: () => _descriptionCutThisEdit = true,
                      ),
                    ],
                    onTapOutside: (_) => FocusScope.of(context).unfocus(),
                    onChanged: (v) {
                      _cubit.setDescription(v);
                      setState(() {
                        _descriptionShortened = _descriptionCutThisEdit;
                        _descriptionCutThisEdit = false;
                      });
                    },
                    onSaved: (value) => _cubit.setDescription(value ?? ''),
                    decoration: tenturaFormFieldDecoration(
                      context,
                      labelText: _l10n.beaconCreateDescriptionHint,
                      errorText: error,
                      alignLabelWithHint: true,
                    ).copyWith(counterText: ''),
                  ),
                ),
                if (_descriptionShortened) _shortenedNotice(tt),
                ListenableBuilder(
                  listenable: _descriptionController,
                  builder: (context, _) {
                    // Code units, as the validators and the server count them.
                    final n = _descriptionController.text.length;
                    return Align(
                      alignment: AlignmentDirectional.centerEnd,
                      child: n >= _descriptionCounterFrom
                          ? Text(
                              '$n/$kBeaconDescriptionMaxLength',
                              style: TenturaText.withTabular(
                                TenturaText.bodySmall(
                                  error != null ? tt.danger : tt.textMuted,
                                ),
                              ),
                            )
                          : const SizedBox.shrink(),
                    );
                  },
                ),
              ],
            );
          },
        );
      },
    );
  }

  // Inset to the rows' text keyline (after the icon column).
  Widget _detailsHairline(TenturaTokens tt) => Padding(
    padding: EdgeInsets.only(
      left: tt.cardPadding.left + tt.iconSize + tt.avatarTextGap,
    ),
    child: const TenturaHairlineDivider(),
  );

  String _requirementsSummary(Set<String> needs) {
    final labels = [
      for (final slug in needs)
        CapabilityTag.fromSlug(slug)?.labelOf(_l10n) ?? slug,
    ];
    return labels.isEmpty
        ? _l10n.beaconRequirementsSelectedCount(needs.length)
        : labels.join(', ');
  }

  String _coverSubtitle(BeaconCreateState s) {
    final capability = s.primaryCapability?.labelOf(_l10n);
    final count = s.images.length;
    final countPart = count == 0 ? null : _l10n.beaconCreateImagesCount(count);
    if (s.coverSource == BeaconCoverSource.symbol) {
      final named = capability == null
          ? _l10n.beaconCoverStatusNeedCapability
          : _l10n.beaconCoverStatusSymbolNamed(capability);
      if (countPart == null) return named;
      return '$named · $countPart';
    }
    if (s.coverImage != null) {
      final photo = _l10n.beaconCoverStatusPhoto;
      if (countPart == null) return photo;
      return '$photo · $countPart';
    }
    // Without a photo the request shows its primary capability's symbol —
    // the row said "None" while the cover sheet previewed that symbol.
    if (capability != null) {
      final named = _l10n.beaconCoverStatusSymbolNamed(capability);
      return countPart == null ? named : '$named · $countPart';
    }
    return countPart ?? _l10n.beaconCreateImagesNone;
  }

  Widget _detailsCard(BuildContext context, TenturaTokens tt) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          _l10n.beaconCreateDetailsLabel,
          style: TenturaText.typeLabel(tt.textMuted),
        ),
        SizedBox(height: tt.rowGap),
        DecoratedBox(
          decoration: BoxDecoration(
            color: tt.surface,
            borderRadius: BorderRadius.circular(tt.cardRadius),
            border: Border.all(color: tt.borderSubtle),
          ),
          child: Column(
            children: [
              ValueListenableBuilder<BeaconScheduleKind>(
                valueListenable: _timingKindNotifier,
                builder: (context, timingKind, _) =>
                    BlocSelector<BeaconCreateCubit, BeaconCreateState, String>(
                      bloc: _cubit,
                      selector: _timingSummary,
                      builder: (context, summary) {
                        final empty = timingKind == BeaconScheduleKind.none;
                        final subtitle = empty
                            ? _l10n.beaconCreateTimingAnytime
                            : (summary.isEmpty
                                  ? _l10n.beaconTimingPickDate
                                  : summary);
                        return CreateDetailsRow(
                          keyId: const Key('BeaconCreate.TimingRow'),
                          icon: TenturaIcons.calendar,
                          title: _l10n.beaconTimingWhenTitle,
                          subtitle: subtitle,
                          filled: !empty && summary.isNotEmpty,
                          onTap: () => unawaited(
                            _openOverlay(() => _showTimingSheet(context)),
                          ),
                        );
                      },
                    ),
              ),
              _detailsHairline(tt),
              BlocSelector<BeaconCreateCubit, BeaconCreateState, Set<String>>(
                bloc: _cubit,
                selector: (s) => s.needs,
                builder: (context, needs) => CreateDetailsRow(
                  keyId: const Key('BeaconCreate.RequirementsRow'),
                  icon: Icons.checklist_outlined,
                  title: _l10n.beaconRequirementsTitle,
                  // Name the picks ("Calls, Translation") rather than
                  // "3 selected", so the form says what was chosen.
                  subtitle: needs.isEmpty
                      ? _l10n.beaconRequirementsNone
                      : _requirementsSummary(needs),
                  filled: needs.isNotEmpty,
                  onTap: () => unawaited(
                    _openOverlay(() => _showRequirementsSheet(context)),
                  ),
                ),
              ),
              // A bud takes no cover (plan D1): the pipeline never sets one.
              BlocBuilder<BeaconCreateCubit, BeaconCreateState>(
                bloc: _cubit,
                buildWhen: (p, c) =>
                    p.isPostBud != c.isPostBud ||
                    p.images != c.images ||
                    p.coverKey != c.coverKey ||
                    p.coverSource != c.coverSource ||
                    p.needs != c.needs ||
                    p.primaryNeedSlug != c.primaryNeedSlug,
                builder: (context, state) {
                  final subtitle = _coverSubtitle(state);
                  if (state.isPostBud) return const SizedBox.shrink();
                  final filled =
                      state.coverImage != null ||
                      state.coverSource == BeaconCoverSource.symbol ||
                      state.images.isNotEmpty;
                  return Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _detailsHairline(tt),
                      CreateDetailsRow(
                        keyId: const Key('BeaconCreate.CoverRow'),
                        icon: Icons.image_outlined,
                        title: _l10n.beaconCreateCoverRow,
                        subtitle: subtitle,
                        filled: filled,
                        onTap: () => unawaited(
                          _openOverlay(() => _showCoverSheet(context)),
                        ),
                      ),
                    ],
                  );
                },
              ),
              if (_env.isGoogleMapsConfigured) ...[
                _detailsHairline(tt),
                BlocSelector<
                  BeaconCreateCubit,
                  BeaconCreateState,
                  ({String location, Coordinates? coordinates})
                >(
                  bloc: _cubit,
                  selector: (s) =>
                      (location: s.location, coordinates: s.coordinates),
                  builder: (context, data) {
                    final hasCoordinates = data.coordinates != null;
                    final showsUnnamed =
                        hasCoordinates && data.location.trim().isEmpty;
                    final empty = !hasCoordinates && data.location.isEmpty;
                    final subtitle = empty
                        ? _l10n.beaconCreatePlaceNone
                        : (showsUnnamed
                              ? _l10n.locationNameUnavailable
                              : data.location);
                    return CreateDetailsRow(
                      keyId: const Key('BeaconCreate.LocationRow'),
                      icon: TenturaIcons.location,
                      title: _l10n.addLocation,
                      subtitle: subtitle,
                      filled: !empty,
                      trailing: hasCoordinates
                          ? IconButton(
                              key: const Key(
                                'BeaconCreate.LocationClearButton',
                              ),
                              icon: const Icon(Icons.cancel_rounded),
                              tooltip: _l10n.tooltipClearLocation,
                              onPressed: () {
                                _locationController.clear();
                                _cubit.setLocation(null, '');
                              },
                            )
                          : null,
                      onTap: () => unawaited(
                        _openOverlay(() => _pickLocation(context)),
                      ),
                    );
                  },
                ),
              ],
              if (kShowBeaconCreateContextSelector) ...[
                _detailsHairline(tt),
                Padding(
                  padding: tt.cardPadding,
                  child: const ContextDropDown(),
                ),
              ],
              _detailsHairline(tt),
              BlocSelector<BeaconCreateCubit, BeaconCreateState, bool>(
                bloc: _cubit,
                selector: (s) => s.isDiscoverable,
                builder: (context, isDiscoverable) =>
                    BeaconDiscoverabilityControl(
                      isAuthor: true,
                      isDiscoverable: isDiscoverable,
                      onChanged: _cubit.setDiscoverable,
                    ),
              ),
              BlocSelector<
                BeaconCreateCubit,
                BeaconCreateState,
                ({bool bud, bool discoverable, bool forwardingClosed})
              >(
                bloc: _cubit,
                selector: (s) => (
                  bud: s.isPostBud,
                  discoverable: s.isDiscoverable,
                  forwardingClosed: s.postBud?.postForwardingClosed ?? false,
                ),
                builder: (context, v) => v.bud
                    ? PostBudFormWarnings(
                        showDiscoverable: v.discoverable,
                        showForwarding: v.forwardingClosed,
                      )
                    : const SizedBox.shrink(),
              ),
            ],
          ),
        ),
        BlocSelector<
          BeaconCreateCubit,
          BeaconCreateState,
          List<BeaconFactCard>
        >(
          bloc: _cubit,
          selector: (s) => s.postBud?.facts ?? const [],
          builder: (context, facts) => facts.isEmpty
              ? const SizedBox.shrink()
              : Padding(
                  padding: EdgeInsets.only(top: tt.sectionGap),
                  child: FactsToBringChecklist(
                    facts: facts,
                    onChanged: _cubit.setBudFactIds,
                  ),
                ),
        ),
      ],
    );
  }

  /// Calendar date at local midnight — Material pickers compare dates only.
  static DateTime _calendarDate(DateTime value) =>
      DateTime(value.year, value.month, value.day);

  /// Picker row styled like a [TextFormField] but opened via [InkWell], not
  /// `readOnly` + `onTap` on a real text input.
  Widget _pickerField({
    required Key key,
    required String hint,
    required String displayText,
    required Widget? suffixIcon,
    required VoidCallback onTap,
    bool? isEmpty,
    String? semanticsLabel,
  }) {
    final tt = context.tt;
    // One button node naming the mode plus the shown date or hint (#434).
    return MergeSemantics(
      child: Semantics(
        button: true,
        label: semanticsLabel,
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            canRequestFocus: false,
            onTap: onTap,
            child: InputDecorator(
              key: key,
              decoration: _createFieldDecoration(hintText: hint).copyWith(
                suffixIcon: suffixIcon,
              ),
              isEmpty: isEmpty ?? displayText.isEmpty,
              child: SizedBox(
                width: double.infinity,
                height: tt.buttonHeight,
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    displayText,
                    style: _theme.textTheme.bodyLarge,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _pickDeadline(BuildContext context) async {
    final today = _calendarDate(DateTime.now());
    final lastDate = today.add(const Duration(days: 365));
    final rawInitial =
        _cubit.state.deadlineDate ?? _cubit.state.endAt?.toLocal();
    var initialDate = rawInitial != null ? _calendarDate(rawInitial) : today;
    if (initialDate.isBefore(today)) {
      initialDate = today;
    } else if (initialDate.isAfter(lastDate)) {
      initialDate = lastDate;
    }

    final picked = await showDatePicker(
      context: context,
      firstDate: today,
      currentDate: today,
      initialDate: initialDate,
      lastDate: lastDate,
      initialEntryMode: DatePickerEntryMode.calendarOnly,
    );
    _clearFocusAfterOverlay();
    if (picked != null) {
      _cubit.setDeadline(picked, dateOnly: true);
    }
  }

  Future<void> _pickEventDates(BuildContext context) async {
    final today = _calendarDate(DateTime.now());
    final lastDate = today.add(const Duration(days: 365));
    final startAt = _cubit.state.startAt;
    final endAt = _cubit.state.endAt;
    DateTimeRange? initialDateRange;
    if (startAt != null) {
      var start = _calendarDate(startAt);
      var end = _calendarDate(endAt ?? startAt);
      if (start.isBefore(today)) {
        start = today;
      }
      if (end.isAfter(lastDate)) {
        end = lastDate;
      }
      if (end.isBefore(start)) {
        end = start;
      }
      initialDateRange = DateTimeRange(start: start, end: end);
    }

    final dateRange = await showDateRangePicker(
      context: context,
      firstDate: today,
      currentDate: today,
      lastDate: lastDate,
      initialDateRange: initialDateRange,
      initialEntryMode: DatePickerEntryMode.calendarOnly,
      saveText: _l10n.buttonOk,
      // The calendar range picker is full-screen; on wide windows keep it
      // dialog-sized like our adaptive sheets, with the date picker dialog's
      // rounded shape (#435). Compact has no content max width.
      builder: (dialogContext, child) {
        final maxSide = dialogContext.tt.contentMaxWidth;
        if (maxSide == null) return child!;
        final theme = Theme.of(dialogContext);
        final pickerTheme = DatePickerTheme.of(dialogContext);
        return Theme(
          data: theme.copyWith(
            datePickerTheme: pickerTheme.copyWith(
              rangePickerShape:
                  pickerTheme.shape ??
                  DatePickerTheme.defaults(dialogContext).shape,
            ),
          ),
          child: Center(
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: maxSide,
                maxHeight: maxSide,
              ),
              child: child,
            ),
          ),
        );
      },
    );
    _clearFocusAfterOverlay();
    if (dateRange != null) {
      final sameDay =
          dateRange.start.year == dateRange.end.year &&
          dateRange.start.month == dateRange.end.month &&
          dateRange.start.day == dateRange.end.day;
      _cubit.setEventDates(
        startAt: dateRange.start,
        endAt: sameDay ? null : dateRange.end,
      );
    }
  }

  Future<void> _pickLocation(BuildContext context) async {
    await _flushDraft();
    if (!context.mounted) return;
    final location = await ChooseLocationDialog.show(
      context,
      center: _cubit.state.coordinates,
    );
    if (location != null) {
      final locationName = location.place?.toString() ?? '';

      _locationController.text = locationName;
      _cubit.setLocation(location.coords, locationName);
    }
  }

  static BeaconScheduleKind _deriveTimingKind(DateTime? start, DateTime? end) =>
      start != null
      ? BeaconScheduleKind.event
      : (end != null ? BeaconScheduleKind.deadline : BeaconScheduleKind.none);

  String _timingKindHint(BeaconScheduleKind kind) => switch (kind) {
    BeaconScheduleKind.deadline => _l10n.beaconTimingDeadlineHint,
    BeaconScheduleKind.event => _l10n.beaconTimingEventHint,
    BeaconScheduleKind.none => _l10n.beaconTimingNoneHint,
  };

  String _timingSummary(BeaconCreateState s) => formatScheduleSummary(
    s.startAt,
    s.endAt,
    deadlineDate: s.deadlineDate,
    l10n: _l10n,
    now: DateTime.now(),
  );

  void _onTimingKindChanged(BeaconScheduleKind kind) {
    _timingKindNotifier.value = kind;
    _cubit.setTimingKind(kind);
  }
}

class _DismissRequirementsSheetIntent extends Intent {
  const _DismissRequirementsSheetIntent();
}
