import 'package:flutter/material.dart';

/// Eases the content below into place when [child] loads late, grows or goes
/// away, so nothing the reader looks at jumps. Unlike `TenturaChangeHighlight`,
/// it adds no emphasis.
///
/// Prefer to reserve the slot when the height is known. Keep this widget in the
/// tree and pass it an empty [child] while there is nothing to show; the first
/// layout is not animated. It takes the full width of its parent.
class TenturaAnimatedHeight extends StatelessWidget {
  const TenturaAnimatedHeight({required this.child, super.key});

  static const duration = Duration(milliseconds: 180);

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final content = SizedBox(width: double.infinity, child: child);
    if (MediaQuery.disableAnimationsOf(context)) return content;
    return AnimatedSize(
      duration: duration,
      curve: Curves.easeOut,
      alignment: AlignmentDirectional.topStart,
      child: content,
    );
  }
}
