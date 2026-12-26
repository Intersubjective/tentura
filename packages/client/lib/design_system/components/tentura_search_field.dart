import 'package:flutter/material.dart';

import 'package:tentura/ui/l10n/l10n.dart';

import '../tentura_text.dart';
import '../tentura_tokens.dart';

/// Null during active IME composition; otherwise the full committed text.
/// Listen to controller values, not just text changes: an IME can commit
/// by collapsing its composing range without changing the text at all.
extension CommittedSearchText on TextEditingValue {
  String? get committedSearchText =>
      isComposingRangeValid && !composing.isCollapsed ? null : text;
}

/// The round search control shared by pickers and feeds. This evolves the
/// capability search's dedicated semantics boundary and the Updates search's
/// shape; the text prompt dialog is for form input and submission, not search.
class TenturaSearchField extends StatefulWidget {
  const TenturaSearchField({
    required this.hintText,
    required this.onChanged,
    this.controller,
    this.fieldKey,
    this.focusNode,
    this.leading,
    this.height,
    this.autofocus = false,
    this.enabled = true,
    this.semanticsIdentifier,
    super.key,
  });

  final String hintText;
  final ValueChanged<String> onChanged;
  final TextEditingController? controller;
  final Key? fieldKey;
  final FocusNode? focusNode;
  final Widget? leading;
  final double? height;
  final bool autofocus;
  final bool enabled;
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
    final query = _controller.value.committedSearchText;
    if (query == null || query == _committedQuery) return;
    _committedQuery = query;
    widget.onChanged(query);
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
      height: widget.height ?? tt.searchBarHeight,
      // Keep the editable and the suffix in their own semantics subtree so
      // the web input keeps its typing focus when the suffix changes (#741).
      child: Semantics(
        container: true,
        child: Semantics(
          identifier: widget.semanticsIdentifier,
          child: TextField(
            key: widget.fieldKey,
            controller: _controller,
            focusNode: widget.focusNode,
            autofocus: widget.autofocus,
            enabled: widget.enabled,
            textInputAction: TextInputAction.search,
            style: TenturaText.body(tt.text),
            decoration: InputDecoration(
              // A label that never floats: it looks like a hint, and unlike
              // one it stays the field's accessible name while text is typed.
              labelText: widget.hintText,
              labelStyle: TenturaText.body(tt.textMuted),
              floatingLabelBehavior: FloatingLabelBehavior.never,
              filled: true,
              fillColor: tt.surface,
              prefixIcon:
                  widget.leading ?? Icon(Icons.search, color: tt.textMuted),
              suffixIcon: ValueListenableBuilder<TextEditingValue>(
                valueListenable: _controller,
                builder: (context, value, _) {
                  final hasText = value.text.isNotEmpty;
                  // Stays mounted while empty (#741) but takes no width, so
                  // that the hint can use it.
                  return Align(
                    widthFactor: hasText ? 1 : 0,
                    heightFactor: 1,
                    child: Visibility(
                      visible: hasText,
                      maintainSize: true,
                      maintainState: true,
                      maintainAnimation: true,
                      child: ExcludeSemantics(
                        excluding: !hasText,
                        child: IconButton(
                          tooltip: L10n.of(context)!.capabilitySearchClear,
                          onPressed: hasText ? _clear : null,
                          icon: const Icon(Icons.clear),
                        ),
                      ),
                    ),
                  );
                },
              ),
              suffixIconConstraints: const BoxConstraints(),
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
