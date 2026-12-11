import 'package:flutter/material.dart';

import 'package:tentura/ui/l10n/l10n.dart';

import '../tentura_text.dart';
import '../tentura_tokens.dart';

/// The round search control shared by pickers and feeds. This evolves the
/// capability search's dedicated semantics boundary and the Updates search's
/// shape; the text prompt dialog is for form input and submission, not search.
class TenturaSearchField extends StatefulWidget {
  const TenturaSearchField({
    required this.hintText,
    required this.onChanged,
    this.controller,
    this.fieldKey,
    this.semanticsIdentifier,
    super.key,
  });

  final String hintText;
  final ValueChanged<String> onChanged;
  final TextEditingController? controller;
  final Key? fieldKey;
  final String? semanticsIdentifier;

  @override
  State<TenturaSearchField> createState() => _TenturaSearchFieldState();
}

class _TenturaSearchFieldState extends State<TenturaSearchField> {
  TextEditingController? _ownedController;
  late String _committedQuery;

  TextEditingController get _controller =>
      widget.controller ?? (_ownedController ??= TextEditingController());

  @override
  void initState() {
    super.initState();
    _listen();
  }

  @override
  void didUpdateWidget(TenturaSearchField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.controller != oldWidget.controller) {
      (oldWidget.controller ?? _ownedController)?.removeListener(_changed);
      _listen();
    }
  }

  void _listen() {
    _committedQuery = _controller.text;
    _controller.addListener(_changed);
  }

  @override
  void dispose() {
    _controller.removeListener(_changed);
    _ownedController?.dispose();
    super.dispose();
  }

  void _changed() {
    final value = _controller.value;
    // Listen to the full editing value: an IME can commit without changing
    // the text, which does not invoke TextField.onChanged.
    if ((value.isComposingRangeValid && !value.composing.isCollapsed) ||
        value.text == _committedQuery) {
      return;
    }
    _committedQuery = value.text;
    widget.onChanged(value.text);
  }

  void _clear() {
    final wasUncommitted = _committedQuery.isEmpty;
    _controller.clear();
    if (wasUncommitted) widget.onChanged('');
  }

  @override
  Widget build(BuildContext context) {
    final tt = context.tt;
    final radius = BorderRadius.circular(tt.searchBarRadius);
    OutlineInputBorder border(Color color) => OutlineInputBorder(
      borderRadius: radius,
      borderSide: BorderSide(color: color),
    );
    return SizedBox(
      height: tt.searchBarHeight,
      // Keep the editable and the suffix in their own semantics subtree so
      // the web input keeps its typing focus when the suffix changes (#741).
      child: Semantics(
        container: true,
        child: Semantics(
          identifier: widget.semanticsIdentifier,
          child: TextField(
            key: widget.fieldKey,
            controller: _controller,
            textInputAction: TextInputAction.search,
            style: TenturaText.body(tt.text),
            decoration: InputDecoration(
              labelText: widget.hintText,
              labelStyle: TenturaText.body(tt.textMuted),
              filled: true,
              fillColor: tt.surface,
              prefixIcon: Icon(Icons.search, color: tt.textMuted),
              suffixIcon: ValueListenableBuilder<TextEditingValue>(
                valueListenable: _controller,
                builder: (context, value, _) => IconButton(
                  tooltip: L10n.of(context)!.capabilitySearchClear,
                  onPressed: value.text.isEmpty ? null : _clear,
                  icon: const Icon(Icons.clear),
                ),
              ),
              contentPadding: EdgeInsets.symmetric(
                horizontal: tt.screenHPadding,
              ),
              border: border(tt.border),
              enabledBorder: border(tt.border),
              focusedBorder: border(tt.info),
            ),
          ),
        ),
      ),
    );
  }
}
