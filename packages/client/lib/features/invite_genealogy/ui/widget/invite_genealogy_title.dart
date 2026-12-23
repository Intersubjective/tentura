import 'package:flutter/material.dart';

import 'package:tentura/design_system/tentura_design_system.dart';

/// Full-width invite-tree title for [TenturaTopBar] at its normal type size.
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
      overflow: TextOverflow.clip,
    );
  }
}