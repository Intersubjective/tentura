import 'package:flutter/material.dart';

import '../tentura_tokens.dart';

/// Unread activity marker shared by rows and cards, in the colour of their
/// «N new»; beside a title it is placed by TenturaUnreadTitle.
/// The ring paints inside the dot's bounds so it fits the same slot.
class TenturaUnreadDot extends StatelessWidget {
  const TenturaUnreadDot({this.ringColor, super.key});

  final Color? ringColor;

  @override
  Widget build(BuildContext context) {
    final tt = context.tt;
    final ring = ringColor;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.primary,
        shape: BoxShape.circle,
        border: ring == null
            ? null
            : Border.all(color: ring, width: tt.tightGap),
      ),
      child: SizedBox.square(dimension: tt.unreadDotSize),
    );
  }
}
