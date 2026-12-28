import 'package:flutter/material.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/withdraw_reason.dart';
import 'package:tentura/features/beacon_view/domain/help_offer_submission.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';

/// Result of [HelpOfferMessageDialog.show].
typedef HelpOfferDialogOutcome = ({
  String message,
  String? withdrawReasonWire,
});

typedef HelpOfferSubmit =
    Future<HelpOfferSubmission> Function(
      HelpOfferDialogOutcome outcome,
    );

class HelpOfferMessageDialog extends StatefulWidget {
  const HelpOfferMessageDialog({
    required this.title,
    required this.hintText,
    this.initialText = '',
    this.allowEmptyMessage = false,
    this.requireWithdrawReason = false,
    this.onSubmit,
    this.canWrite = true,
    super.key,
  });

  static Future<HelpOfferDialogOutcome?> show(
    BuildContext context, {
    required String title,
    required String hintText,
    String initialText = '',
    bool allowEmptyMessage = false,
    bool requireWithdrawReason = false,
    HelpOfferSubmit? onSubmit,
    Stream<bool>? writeAvailability,
  }) => showTenturaAdaptiveSheet<HelpOfferDialogOutcome>(
    context: context,
    useRootNavigator: true,
    enableDrag: false,
    builder: (_) {
      HelpOfferMessageDialog dialog(bool canWrite) => HelpOfferMessageDialog(
        title: title,
        hintText: hintText,
        initialText: initialText,
        allowEmptyMessage: allowEmptyMessage,
        requireWithdrawReason: requireWithdrawReason,
        onSubmit: onSubmit,
        canWrite: canWrite,
      );
      if (writeAvailability == null) return dialog(true);
      return StreamBuilder<bool>(
        stream: writeAvailability,
        initialData: true,
        builder: (_, snapshot) => dialog(snapshot.data == true),
      );
    },
  );

  final String title;
  final String hintText;
  final String initialText;
  final bool allowEmptyMessage;
  final bool requireWithdrawReason;

  /// When provided, keep the draft open until the write is accepted.
  final HelpOfferSubmit? onSubmit;
  final bool canWrite;

  @override
  State<HelpOfferMessageDialog> createState() => _HelpOfferMessageDialogState();
}

class _HelpOfferMessageDialogState extends State<HelpOfferMessageDialog> {
  late final TextEditingController _controller;
  late final ScrollController _scrollController;
  WithdrawReason? _withdrawReason;
  bool _submitting = false;
  HelpOfferRefused? _refusal;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialText);
    _scrollController = ScrollController();
  }

  @override
  void dispose() {
    _controller.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  bool get _isDirty =>
      _controller.text.trim() != widget.initialText.trim() ||
      _withdrawReason != null;

  Future<void> _requestClose() => TenturaSheetDismissGuard.requestClose(
    context,
    isDirty: _isDirty,
    useRootNavigator: true,
    canDismiss: !_submitting,
  );

  Future<void> _submit() async {
    if (!_canSubmit) return;
    final outcome = (
      message: _controller.text.trim(),
      withdrawReasonWire: _withdrawReason?.wireKey,
    );
    final submit = widget.onSubmit;
    if (submit != null) {
      setState(() {
        _submitting = true;
        _refusal = null;
      });
      final result = await submit(outcome);
      if (!mounted) return;
      if (result case final HelpOfferRefused refusal) {
        setState(() {
          _submitting = false;
          _refusal = refusal;
        });
        return;
      }
    }
    Navigator.of(context).pop(outcome);
  }

  bool get _canSubmit {
    if (_submitting || !widget.canWrite || _refusal?.canRetry == false) {
      return false;
    }
    if (widget.requireWithdrawReason && _withdrawReason == null) {
      return false;
    }
    if (!widget.allowEmptyMessage && _controller.text.trim().isEmpty) {
      return false;
    }
    return true;
  }

  Widget _buildFields(L10n l10n, ThemeData theme, TenturaTokens tt) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (widget.requireWithdrawReason) ...[
        Text(
          l10n.labelWithdrawReasonRequired,
          style: theme.textTheme.labelLarge,
        ),
        SizedBox(height: tt.rowGap),
        Wrap(
          spacing: tt.rowGap,
          runSpacing: tt.rowGap,
          children: [
            for (final r in WithdrawReason.values)
              FilterChip(
                label: Text(_withdrawReasonLabel(l10n, r)),
                selected: _withdrawReason == r,
                onSelected: (_) {
                  setState(() {
                    _withdrawReason = _withdrawReason == r ? null : r;
                  });
                },
              ),
          ],
        ),
        SizedBox(height: tt.sectionGap),
      ],
      // Identifier only: a `textField` flag here would conflict with
      // the field's own text-field node and split it in two, leaving
      // an unlabelled text field in front of the real one (#360).
      Semantics(
        identifier: TestIds.helpOfferMessage,
        child: TextField(
          key: TestIds.key(TestIds.helpOfferMessage),
          autofocus: !widget.requireWithdrawReason,
          controller: _controller,
          readOnly: _submitting,
          maxLines: 3,
          decoration: tenturaNoteInputDecoration(
            context,
            labelText: widget.hintText,
          ),
          onChanged: (_) => setState(() {}),
          onTapOutside: (_) => FocusManager.instance.primaryFocus?.unfocus(),
        ),
      ),
      if (!widget.requireWithdrawReason) ...[
        SizedBox(height: tt.rowGap),
        Text(l10n.helpOfferProfileHint, style: theme.textTheme.bodySmall),
      ],
    ],
  );

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final theme = Theme.of(context);
    final tt = context.tt;
    final refusal = widget.canWrite ? _refusal : HelpOfferRefused.closed;
    return TenturaSheetDismissGuard(
      isDirty: _isDirty,
      canDismiss: !_submitting,
      useRootNavigator: true,
      child: TenturaSheetBody.form(
        header: TenturaSheetHeader(
          title: widget.title,
          onClose: _requestClose,
        ),
        scrollController: _scrollController,
        footer: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (refusal != null) ...[
              Semantics(
                liveRegion: true,
                child: TenturaNotice(
                  tone: TenturaTone.danger,
                  message:
                      refusal.error?.toL10n(l10n.localeName) ??
                      l10n.errorGenericAction,
                ),
              ),
              SizedBox(height: tt.rowGap),
            ],
            TenturaSheetActions(
              cancelLabel: l10n.buttonCancel,
              onCancel: _submitting ? null : _requestClose,
              primaryKey: TestIds.key(TestIds.helpOfferSubmit),
              primaryIdentifier: TestIds.helpOfferSubmit,
              primaryLabel: widget.requireWithdrawReason
                  ? l10n.buttonOk
                  : l10n.helpOfferSubmitAction,
              onPrimary: _canSubmit ? _submit : null,
            ),
          ],
        ),
        child: IgnorePointer(
          ignoring: _submitting,
          child: _buildFields(l10n, theme, tt),
        ),
      ),
    );
  }

  static String _withdrawReasonLabel(L10n l10n, WithdrawReason r) =>
      switch (r) {
        WithdrawReason.cannotDoIt => l10n.withdrawCantDoIt,
        WithdrawReason.timing => l10n.withdrawTimingChanged,
        WithdrawReason.wrongFit => l10n.withdrawWrongFit,
        WithdrawReason.someoneElse => l10n.withdrawSomeoneElseTookOver,
        WithdrawReason.other => l10n.withdrawOther,
      };
}
