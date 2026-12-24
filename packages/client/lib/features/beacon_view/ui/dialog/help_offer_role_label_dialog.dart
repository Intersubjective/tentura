import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:tentura/consts.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';

/// Single-line editor for `TimelineHelpOffer.roleLabel` / chat role under avatar.
class HelpOfferRoleLabelDialog extends StatefulWidget {
  const HelpOfferRoleLabelDialog({
    this.initialText = '',
    super.key,
  });

  static Future<String?> show(
    BuildContext context, {
    String initialText = '',
  }) => showTenturaAdaptiveSheet<String>(
    context: context,
    useRootNavigator: true,
    enableDrag: false,
    builder: (_) => HelpOfferRoleLabelDialog(initialText: initialText),
  );

  final String initialText;

  @override
  State<HelpOfferRoleLabelDialog> createState() =>
      _HelpOfferRoleLabelDialogState();
}

class _HelpOfferRoleLabelDialogState extends State<HelpOfferRoleLabelDialog> {
  late final TextEditingController _controller;
  String? _errorText;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialText);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  bool get _isDirty => _controller.text != widget.initialText;

  Future<void> _requestClose() => TenturaSheetDismissGuard.requestClose(
    context,
    isDirty: _isDirty,
    useRootNavigator: true,
  );

  void _submit() {
    final trimmed = _controller.text.trim();
    if (trimmed.contains('\n') || trimmed.contains('\r')) {
      setState(() => _errorText = L10n.of(context)!.helpOfferRoleLabelTooLong);
      return;
    }
    if (trimmed.length > kMaxHelpOfferRoleLabelLength) {
      setState(() => _errorText = L10n.of(context)!.helpOfferRoleLabelTooLong);
      return;
    }
    Navigator.of(context).pop<String>(trimmed);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    return TenturaSheetDismissGuard(
      isDirty: _isDirty,
      useRootNavigator: true,
      child: TenturaSheetBody.form(
        header: TenturaSheetHeader(
          title: l10n.helpOfferRoleLabelField,
          onClose: _requestClose,
        ),
        footer: TenturaSheetActions(
          cancelLabel: l10n.buttonCancel,
          onCancel: _requestClose,
          primaryKey: TestIds.key(TestIds.helpOfferRoleLabelSubmit),
          primaryLabel: l10n.buttonSave,
          onPrimary: _submit,
        ),
        child: TextField(
          key: TestIds.key(TestIds.helpOfferRoleLabelInput),
          autofocus: true,
          controller: _controller,
          maxLength: kMaxHelpOfferRoleLabelLength,
          inputFormatters: [
            FilteringTextInputFormatter.deny(RegExp(r'[\r\n]')),
          ],
          decoration: tenturaNoteInputDecoration(
            context,
            hintText: l10n.helpOfferRoleLabelPlaceholder,
          ).copyWith(errorText: _errorText),
          onChanged: (_) => setState(() => _errorText = null),
          onSubmitted: (_) => _submit(),
          onTapOutside: (_) => FocusManager.instance.primaryFocus?.unfocus(),
        ),
      ),
    );
  }
}
