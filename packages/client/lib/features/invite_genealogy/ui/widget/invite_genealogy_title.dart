import 'package:flutter/material.dart';

import 'package:tentura/design_system/tentura_design_system.dart';

/// Full-width invite-tree title for [TenturaTopBar] at its normal type size.
///
/// Not TenturaPageTitle (scrolls with page content, and the graph has none) or
/// ProfileAppBarTitle (profile identity): this is a wrapping bar title.
class InviteGenealogyTitle extends StatelessWidget {
  const InviteGenealogyTitle({required this.text, super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    final style = TenturaText.titleLarge(
      Theme.of(context).colorScheme.onSurface,
    );
    final compact = context.windowClass == WindowClass.compact;
    return Text(
      text,
      style: style,
      maxLines: compact ? 2 : 1,
      // AppBar turns soft wrap off for its whole title subtree.
      softWrap: true,
      overflow: TextOverflow.ellipsis,
    );
  }
}
