import 'dart:async';

import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';
import 'package:logging/logging.dart';

import 'package:tentura/consts.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/capability/invite_seed_prompt_state.dart';
import 'package:tentura/domain/capability/prompt_state_value.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/statement/ui/widget/statement_composer_sheet.dart';
import 'package:tentura/features/updates/domain/use_case/invite_accepted_setup_case.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';
import 'package:tentura/ui/util/code_unit_length_formatter.dart';
import 'package:tentura/ui/util/string_input_validator.dart';

enum InviteAcceptedSetupAction { saved, skipped }

class InviteAcceptedSetupResult {
  const InviteAcceptedSetupResult({
    required this.action,
    required this.profile,
    required this.prompt,
  });

  final InviteAcceptedSetupAction action;
  final Profile profile;

  /// The prompt as it was settled.
  final InviteSeedPromptState prompt;
}

/// Asks the inviter about a newcomer: write a statement about them or skip.
/// Shown only for pending new-account invite receipts.
class InviteAcceptedSetupSheet extends StatefulWidget {
  const InviteAcceptedSetupSheet({
    required this.subjectId,
    required this.profile,
    required this.prompt,
    required this.setupCase,
    super.key,
  });

  static Future<InviteAcceptedSetupResult?> show({
    required BuildContext context,
    required String subjectId,
    required Profile profile,
    required InviteSeedPromptState prompt,
    required InviteAcceptedSetupPort setupCase,
  }) => showTenturaAdaptiveSheet<InviteAcceptedSetupResult>(
    context: context,
    useRootNavigator: true,
    showDragHandle: false,
    enableDrag: false,
    builder: (_) => InviteAcceptedSetupSheet(
      subjectId: subjectId,
      profile: profile,
      prompt: prompt,
      setupCase: setupCase,
    ),
  );

  final String subjectId;
  final Profile profile;
  final InviteSeedPromptState prompt;
  final InviteAcceptedSetupPort setupCase;

  @override
  State<InviteAcceptedSetupSheet> createState() =>
      _InviteAcceptedSetupSheetState();
}

class _InviteAcceptedSetupSheetState extends State<InviteAcceptedSetupSheet>
    with StringInputValidator {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _privateNameController;
  late String _privateNameBaseline;
  late Profile _profile;

  bool _editPrivateName = false;
  bool _busy = false;
  bool _completed = false;
  double _headerDragDistance = 0;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    _profile = widget.profile;
    _privateNameBaseline = _initialPrivateName(widget.profile);
    _privateNameController = TextEditingController(
      text: _privateNameBaseline,
    );
  }

  @override
  void dispose() {
    _privateNameController.dispose();
    super.dispose();
  }

  static String _initialPrivateName(Profile profile) {
    final privateName = profile.contactName.trim();
    if (privateName.isNotEmpty) return privateName;
    final publicName = profile.displayName.trim();
    return publicName.isNotEmpty ? publicName : profile.canonicalPublicLabel;
  }

  /// A typed private name that was not saved yet.
  bool get _isDirty =>
      _editPrivateName &&
      _privateNameController.text.trim() != _privateNameBaseline;

  TenturaSheetDiscardCopy _discardCopy(L10n l10n) => TenturaSheetDiscardCopy(
    title: l10n.inviteAcceptedSetupDiscardTitle,
    body: l10n.inviteAcceptedSetupDiscardBody,
    confirmLabel: l10n.inviteAcceptedSetupDiscardConfirm,
    cancelLabel: l10n.inviteAcceptedSetupDiscardKeepEditing,
  );

  Future<void> _requestClose() => TenturaSheetDismissGuard.requestClose(
    context,
    isDirty: _isDirty,
    canDismiss: !_busy,
    discardCopy: _discardCopy(L10n.of(context)!),
  );

  void _toggleNameEditing() => setState(() {
    _editPrivateName = !_editPrivateName;
    _privateNameController.text = _privateNameBaseline;
    _errorMessage = null;
  });

  Future<void> _saveName() async {
    if (_busy || !(_formKey.currentState?.validate() ?? false)) return;
    if (!_isDirty) {
      _toggleNameEditing();
      return;
    }
    final l10n = L10n.of(context)!;
    final privateName = _privateNameController.text.trim();
    setState(() {
      _busy = true;
      _errorMessage = null;
    });
    try {
      await widget.setupCase.rename(
        subjectId: widget.subjectId,
        privateName: privateName,
      );
    } on Object {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _errorMessage = l10n.inviteAcceptedSetupRenameError;
      });
      return;
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _editPrivateName = false;
      _privateNameBaseline = privateName;
      _profile = _profile.copyWith(contactName: privateName);
    });
  }

  /// The prompt is settled only once the server has accepted the statement.
  Future<void> _write() async {
    if (_busy) return;
    final setupCase = widget.setupCase;
    final subjectId = widget.subjectId;
    setState(() {
      _busy = true;
      _errorMessage = null;
    });
    if (!await showStatementComposer(context, subject: _profile)) {
      if (mounted) setState(() => _busy = false);
      return;
    }
    try {
      await setupCase.answer(subjectId);
    } on Object catch (error, stackTrace) {
      // The statement is sent and confirmed; it must not be offered for
      // resending here. The prompt stays pending and can still be skipped.
      GetIt.I<Logger>().warning(
        'Invite prompt was not settled',
        error,
        stackTrace,
      );
      if (mounted) Navigator.of(context).pop();
      return;
    }
    if (!mounted) return;
    _finish(InviteAcceptedSetupAction.saved);
  }

  Future<void> _skip() async {
    if (_busy) return;
    final l10n = L10n.of(context)!;
    setState(() {
      _busy = true;
      _errorMessage = null;
    });
    try {
      await widget.setupCase.skip(widget.subjectId);
    } on Object {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _errorMessage = l10n.inviteAcceptedSetupSkipError;
      });
      return;
    }
    if (!mounted) return;
    _finish(InviteAcceptedSetupAction.skipped);
  }

  void _finish(InviteAcceptedSetupAction action) {
    if (_completed) return;
    setState(() {
      _completed = true;
      _busy = false;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      Navigator.of(context).pop(
        InviteAcceptedSetupResult(
          action: action,
          profile: _profile,
          prompt: widget.prompt.copyWith(
            state: action == InviteAcceptedSetupAction.saved
                ? PromptStateValue.answered
                : PromptStateValue.skipped,
          ),
        ),
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final tt = context.tt;
    final colors = Theme.of(context).colorScheme;
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    final availableHeight = MediaQuery.sizeOf(context).height - bottomInset;
    final displayName = _profile.displayLabel(l10n.unknownPerson);

    return Semantics(
      identifier: TestIds.inviteAcceptedSetupModal,
      child: TenturaSheetDismissGuard(
        isDirty: _isDirty,
        canDismiss: !_busy,
        discardCopy: _discardCopy(l10n),
        child: AnimatedPadding(
          duration: const Duration(milliseconds: 150),
          curve: Curves.easeOut,
          padding: EdgeInsets.only(bottom: bottomInset),
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: availableHeight * 0.9),
            child: SafeArea(
              top: false,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  GestureDetector(
                    key: TestIds.key(TestIds.inviteAcceptedSetupDragHandle),
                    behavior: HitTestBehavior.opaque,
                    onVerticalDragStart: (_) => _headerDragDistance = 0,
                    onVerticalDragUpdate: (details) {
                      _headerDragDistance += details.delta.dy;
                    },
                    onVerticalDragEnd: (_) {
                      if (_headerDragDistance > kMinInteractiveDimension) {
                        unawaited(_requestClose());
                      }
                      _headerDragDistance = 0;
                    },
                    child: TenturaSheetHeader(
                      title: l10n.inviteAcceptedSetupTitle(displayName),
                      leading: Icon(
                        Icons.drag_handle_outlined,
                        color: tt.textMuted,
                      ),
                      closeKey: TestIds.key(TestIds.inviteAcceptedSetupClose),
                      closeEnabled: !_busy,
                      onClose: _requestClose,
                    ),
                  ),
                  Flexible(
                    child: SingleChildScrollView(
                      padding: EdgeInsets.symmetric(
                        horizontal: tt.screenHPadding,
                        vertical: tt.rowGap,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          TenturaListRow(
                            inset: TenturaListRowInset.none,
                            leading: TenturaAvatar.medium(profile: _profile),
                            title: Text(displayName),
                            subtitle: Text(
                              l10n.inviteAcceptedSetupReceipt,
                              style: TenturaText.bodySmall(tt.textMuted),
                            ),
                          ),
                          Align(
                            alignment: AlignmentDirectional.centerStart,
                            child: TenturaTextAction(
                              key: TestIds.key(
                                TestIds.inviteAcceptedSetupChangePrivateName,
                              ),
                              label: l10n.inviteAcceptedSetupChangePrivateName,
                              flushStart: true,
                              inActionRow: true,
                              onPressed: _busy ? null : _toggleNameEditing,
                            ),
                          ),
                          AnimatedSize(
                            duration: const Duration(milliseconds: 150),
                            alignment: Alignment.topCenter,
                            child: !_editPrivateName
                                ? const SizedBox.shrink()
                                : Form(
                                    key: _formKey,
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.end,
                                      children: [
                                        TextFormField(
                                          key: TestIds.key(
                                            TestIds
                                                .inviteAcceptedSetupPrivateName,
                                          ),
                                          controller: _privateNameController,
                                          enabled: !_busy,
                                          maxLength: kTitleMaxLength,
                                          // Code units, as the validator and the
                                          // server count the name (#356, #603).
                                          inputFormatters: const [
                                            CodeUnitLengthLimitingTextInputFormatter(
                                              kTitleMaxLength,
                                            ),
                                          ],
                                          buildCounter: tenturaCodeUnitCounter(
                                            () => _privateNameController.text,
                                          ),
                                          textInputAction: TextInputAction.done,
                                          decoration: InputDecoration(
                                            labelText: l10n
                                                .inviteAcceptedSetupPrivateNameLabel,
                                            helperText: l10n
                                                .inviteAcceptedSetupPrivateNameHelper,
                                            // Both wrap beside the counter (#1221).
                                            helperMaxLines: 3,
                                            errorMaxLines: 3,
                                          ),
                                          validator: (value) =>
                                              displayNameValidator(
                                                l10n,
                                                value?.trim(),
                                              ),
                                          onChanged: (_) => setState(
                                            () => _errorMessage = null,
                                          ),
                                          onFieldSubmitted: (_) =>
                                              unawaited(_saveName()),
                                        ),
                                        TenturaTextAction(
                                          label: l10n.inviteAcceptedSetupSave,
                                          flushEnd: true,
                                          onPressed: _busy ? null : _saveName,
                                        ),
                                      ],
                                    ),
                                  ),
                          ),
                          SizedBox(height: tt.rowGap),
                          Text(
                            l10n.inviteSeedPromptQuestion(displayName),
                            style: TenturaText.body(colors.onSurface),
                          ),
                          SizedBox(height: tt.tightGap),
                          Text(
                            l10n.inviteAcceptedSetupHint(displayName),
                            style: TenturaText.bodySmall(
                              colors.onSurfaceVariant,
                            ),
                          ),
                          if (_errorMessage case final error?) ...[
                            SizedBox(height: tt.rowGap),
                            Semantics(
                              identifier: TestIds.inviteAcceptedSetupError,
                              liveRegion: true,
                              child: Text(
                                error,
                                style: TenturaText.bodySmall(colors.error),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                  const TenturaHairlineDivider(),
                  Padding(
                    padding: EdgeInsets.fromLTRB(
                      tt.screenHPadding,
                      tt.rowGap,
                      tt.screenHPadding,
                      tt.rowGap,
                    ),
                    // Stacks when the labels do not fit side by side.
                    child: OverflowBar(
                      alignment: MainAxisAlignment.spaceBetween,
                      overflowAlignment: OverflowBarAlignment.end,
                      children: [
                        TextButton(
                          key: TestIds.key(TestIds.inviteAcceptedSetupSkip),
                          onPressed: _busy ? null : _skip,
                          child: Text(l10n.inviteAcceptedSetupSkip),
                        ),
                        FilledButton(
                          onPressed: _busy ? null : _write,
                          child: Text(
                            l10n.profileStatementWriteAbout(displayName),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
