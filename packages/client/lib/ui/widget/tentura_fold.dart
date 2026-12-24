import 'package:flutter/widgets.dart';

/// Content folded in place: owns whether it is open, [builder] draws either
/// state and calls `toggle` to switch.
class TenturaFold extends StatefulWidget {
  const TenturaFold({
    required this.builder,
    this.storageId,
    super.key,
  });

  final Widget Function(
    BuildContext context,
    bool expanded,
    VoidCallback toggle,
  )
  builder;

  /// When set, the open state is kept in the route's [PageStorage] under this
  /// id, so it survives a lazy list dropping and rebuilding the row.
  final Object? storageId;

  @override
  State<TenturaFold> createState() => _TenturaFoldState();
}

class _TenturaFoldState extends State<TenturaFold> {
  var _expanded = false;

  @override
  void initState() {
    super.initState();
    final id = widget.storageId;
    if (id != null) {
      _expanded =
          PageStorage.maybeOf(context)?.readState(context, identifier: id) ==
          true;
    }
  }

  void _toggle() {
    setState(() => _expanded = !_expanded);
    final id = widget.storageId;
    if (id != null) {
      PageStorage.maybeOf(
        context,
      )?.writeState(context, _expanded, identifier: id);
    }
  }

  @override
  Widget build(BuildContext context) =>
      widget.builder(context, _expanded, _toggle);
}
