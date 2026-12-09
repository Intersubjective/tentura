import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:tentura_root/domain/entity/localizable.dart';

import 'package:tentura/app/sentry/report_user_facing_error.dart';
import 'package:tentura/domain/exception/generic_exception.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/util/code_unit_length_formatter.dart';

import '../tentura_form_field_decoration.dart';
import '../tentura_text.dart';
import '../tentura_tokens.dart';

/// Prompts for text and returns a result only when an action succeeds.
/// TenturaConfirmDialog has no input or asynchronous submission to reuse.
class TenturaTextPromptDialog<T extends Object> extends StatefulWidget {
  const TenturaTextPromptDialog._({
    required this.title,
    required this.introLines,
    required this.fieldLabel,
    required this.helper,
    required this.initialValue,
    required this.decoration,
    required this.maxLength,
    required this.countCodeUnits,
    required this.maxLines,
    required this.validator,
    required this.errorBuilder,
    required this.confirmLabel,
    required this.adaptive,
    required this.submitOnDone,
    required this.onTapOutside,
    required this.secondaryAction,
    required this.onSubmit,
  });

  final String title;
  final List<String> introLines;
  final String? fieldLabel;
  final String? helper;
  final String initialValue;
  final InputDecoration decoration;
  final int? maxLength;
  final bool countCodeUnits;
  final int maxLines;
  final FormFieldValidator<String>? validator;
  final FormFieldErrorBuilder? errorBuilder;
  final String confirmLabel;
  final bool adaptive;
  final bool submitOnDone;
  final TapRegionCallback? onTapOutside;
  final ({String label, Future<T?> Function() run})? secondaryAction;
  final Future<T?> Function(String) onSubmit;

  /// Omitting [maxLength] leaves length validation to [validator].
  /// Set [countCodeUnits] to false to use Flutter's grapheme limit and counter.
  static Future<T?> show<T extends Object>({
    required BuildContext context,
    required String title,
    required String confirmLabel,
    required Future<T?> Function(String) onSubmit,
    List<String> introLines = const [],
    String? fieldLabel,
    String? helper,
    String initialValue = '',
    InputDecoration decoration = const InputDecoration(errorMaxLines: 3),
    int? maxLength,
    bool countCodeUnits = true,
    int maxLines = 1,
    FormFieldValidator<String>? validator,
    FormFieldErrorBuilder? errorBuilder,
    bool adaptive = false,
    bool submitOnDone = true,
    TapRegionCallback? onTapOutside,
    String? secondaryLabel,
    Future<T?> Function()? onSecondary,
  }) {
    assert(maxLength == null || maxLength > 0, 'maxLength must be positive.');
    assert(maxLines > 0, 'maxLines must be positive.');
    assert(
      (secondaryLabel == null) == (onSecondary == null),
      'A secondary action requires both a label and a callback.',
    );
    final showPrompt = adaptive ? showAdaptiveDialog<T> : showDialog<T>;
    return showPrompt(
      context: context,
      builder: (_) => TenturaTextPromptDialog<T>._(
        title: title,
        introLines: introLines,
        fieldLabel: fieldLabel,
        helper: helper,
        initialValue: initialValue,
        decoration: decoration,
        maxLength: maxLength,
        countCodeUnits: countCodeUnits,
        maxLines: maxLines,
        validator: validator,
        errorBuilder: errorBuilder,
        confirmLabel: confirmLabel,
        adaptive: adaptive,
        submitOnDone: submitOnDone,
        onTapOutside: onTapOutside,
        secondaryAction: secondaryLabel != null && onSecondary != null
            ? (label: secondaryLabel, run: onSecondary)
            : null,
        onSubmit: onSubmit,
      ),
    );
  }

  @override
  State<TenturaTextPromptDialog<T>> createState() =>
      _TenturaTextPromptDialogState<T>();
}

class _TenturaTextPromptDialogState<T extends Object>
    extends State<TenturaTextPromptDialog<T>> {
  final _formKey = GlobalKey<FormState>();
  late final _controller = TextEditingController(text: widget.initialValue);
  bool _busy = false;
  Object? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    if (_busy || _formKey.currentState?.validate() != true) return;
    unawaited(_run(() => widget.onSubmit(_controller.text)));
  }

  Future<void> _run(Future<T?> Function() action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });

    try {
      final result = await action();
      if (!mounted) return;
      if (result != null) {
        Navigator.of(context).pop(result);
        return;
      }
      _showError(const UnknownException());
    } catch (error, stackTrace) {
      reportUserFacingError(error, stackTrace: stackTrace);
      if (mounted) _showError(error);
    }
  }

  void _showError(Object error) => setState(() {
    _busy = false;
    _error = error;
  });

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    final theme = Theme.of(context);
    final tt = context.tt;
    final muted = TenturaText.bodySmall(theme.colorScheme.onSurfaceVariant);
    final singleLine = widget.maxLines == 1;
    final codeUnitLimit = widget.countCodeUnits ? widget.maxLength : null;
    final field = TextFormField(
      controller: _controller,
      autofocus: true,
      decoration: widget.decoration,
      maxLength: widget.maxLength,
      maxLines: widget.maxLines,
      textInputAction: singleLine
          ? TextInputAction.done
          : TextInputAction.newline,
      inputFormatters: [
        if (codeUnitLimit != null)
          CodeUnitLengthLimitingTextInputFormatter(codeUnitLimit),
      ],
      buildCounter: codeUnitLimit == null
          ? null
          : tenturaCodeUnitCounter(() => _controller.text),
      validator: widget.validator,
      errorBuilder: widget.errorBuilder,
      onFieldSubmitted: singleLine && widget.submitOnDone
          ? (_) => _submit()
          : null,
      onTapOutside: widget.onTapOutside,
    );
    final error = _error;

    final dialog = widget.adaptive ? AlertDialog.adaptive : AlertDialog.new;
    return PopScope(
      canPop: !_busy,
      child: dialog(
        scrollable: true,
        insetPadding: EdgeInsets.symmetric(
          horizontal: tt.screenHPadding,
          vertical: tt.sectionGap,
        ),
        title: Text(widget.title),
        content: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final line in widget.introLines) Text(line, style: muted),
              if (widget.introLines.isNotEmpty) SizedBox(height: tt.sectionGap),
              if (widget.fieldLabel case final label?)
                Text(label, style: theme.textTheme.bodyMedium),
              if (widget.helper case final helper?) ...[
                if (widget.fieldLabel != null) SizedBox(height: tt.tightGap),
                Text(helper, style: muted),
              ],
              if (widget.fieldLabel != null || widget.helper != null)
                SizedBox(height: tt.rowGap),
              if (singleLine || !widget.submitOnDone)
                field
              else
                CallbackShortcuts(
                  bindings: {
                    const SingleActivator(
                      LogicalKeyboardKey.enter,
                      control: true,
                    ): _submit,
                    const SingleActivator(LogicalKeyboardKey.enter, meta: true):
                        _submit,
                  },
                  child: field,
                ),
              if (error != null) ...[
                SizedBox(height: tt.tightGap),
                Semantics(
                  liveRegion: true,
                  child: Text(
                    error is Localizable
                        ? error.toL10n(
                            l10n?.localeName ??
                                Localizations.localeOf(context).languageCode,
                          )
                        : error.toString(),
                    style: TenturaText.bodySmall(theme.colorScheme.error),
                  ),
                ),
              ],
            ],
          ),
        ),
        actions: [
          if (widget.secondaryAction case final action?)
            TextButton(
              onPressed: _busy ? null : () => unawaited(_run(action.run)),
              child: Text(action.label),
            ),
          TextButton(
            onPressed: _busy ? null : () => Navigator.of(context).pop(),
            child: Text(
              l10n?.buttonCancel ??
                  MaterialLocalizations.of(context).cancelButtonLabel,
            ),
          ),
          FilledButton(
            onPressed: _busy ? null : _submit,
            child: Text(widget.confirmLabel),
          ),
        ],
      ),
    );
  }
}
