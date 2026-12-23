import 'package:flutter/material.dart';

import 'package:tentura/design_system/tentura_design_system.dart';

/// Full-width invite-tree title for [TenturaTopBar]: scales down before ellipsizing.
class InviteGenealogyTitle extends StatelessWidget {
  const InviteGenealogyTitle({required this.text, super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    final style = TenturaText.titleLarge(
      Theme.of(context).colorScheme.onSurface,
    );
    return FittedBox(
      fit: BoxFit.scaleDown,
      alignment: AlignmentDirectional.centerStart,
      child: Text(
        text,
        style: style,
        maxLines: 1,
      ),
    );
  }
}
