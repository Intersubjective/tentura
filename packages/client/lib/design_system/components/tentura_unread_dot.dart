import 'package:flutter/material.dart';

import '../tentura_tokens.dart';

/// Unread activity marker shared by rows and cards.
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
        color: tt.onNeutralCounter,
        shape: BoxShape.circle,
        border: ring == null
            ? null
            : Border.all(color: ring, width: tt.tightGap),
      ),
      child: SizedBox.square(dimension: tt.unreadDotSize),
    );
  }
}
