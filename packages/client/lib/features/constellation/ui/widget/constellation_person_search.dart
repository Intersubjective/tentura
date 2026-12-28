import 'dart:async';

import 'package:flutter/material.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/widget/semantics_free_tooltip.dart';

import '../bloc/constellation_cubit.dart';

/// Opens the search beside or over the Field, and takes the keyboard back when
/// it closes.
class ConstellationPersonSearchButton extends StatefulWidget {
  const ConstellationPersonSearchButton({this.anchorBuilder, super.key});

  /// While arranging, More opens the search instead of a separate button.
  final IconButton Function(VoidCallback open, FocusNode focus)? anchorBuilder;

  @override
  State<ConstellationPersonSearchButton> createState() =>
      _ConstellationPersonSearchButtonState();
}

class _ConstellationPersonSearchButtonState
    extends State<ConstellationPersonSearchButton> {
  late final _session = context.read<ConstellationCubit>().fieldSearch;
  final _opener = FocusNode();
  var _opened = false;

  @override
  void initState() {
    super.initState();
    _session.addListener(_onSession);
  }

  @override
  void dispose() {
    _session.removeListener(_onSession);
    _opener.dispose();
    super.dispose();
  }

  void _open() {
    _session.open();
    _opened = true;
  }

  void _onSession() {
    if (!_opened || _session.isOpen) return;
    _opened = false;
    unawaited(
      WidgetsBinding.instance.endOfFrame.then((_) {
        if (mounted) _opener.requestFocus();
      }),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (widget.anchorBuilder case final anchor?) return anchor(_open, _opener);
    final tt = context.tt;
    final label = L10n.of(context)!.constellationSearchPeople;
    // The icon names the button; the hover tooltip adds no second name (#678).
    return SemanticsFreeTooltip(
      message: label,
      child: IconButton(
        key: const Key('constellation.app_bar.search'),
        focusNode: _opener,
        icon: Icon(
          Icons.person_search_outlined,
          color: tt.icon,
          semanticLabel: label,
        ),
        constraints: BoxConstraints(
          minWidth: tt.buttonHeight,
          minHeight: tt.buttonHeight,
        ),
        onPressed: _open,
      ),
    );
  }
}
