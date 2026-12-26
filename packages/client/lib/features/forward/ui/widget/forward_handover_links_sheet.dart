import 'dart:async';

import 'package:flutter/material.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/friends/ui/widget/invite_copy_link_button.dart';
import 'package:tentura/ui/dialog/share_code_dialog.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/util/share_link.dart';

import '../../domain/entity/forward_handover_link.dart';

Key forwardHandoverRowKey(String phantomId) =>
    ValueKey('forward-handover-$phantomId');

/// One link per person without an account, after sending to them. A row opens
/// the link with its QR code (`ShareCodeDialog`), its button copies it.
Future<void> showForwardHandoverLinks(
  BuildContext context,
  List<ForwardHandoverLink> links,
) => showTenturaAdaptiveSheet<void>(
  context: context,
  useRootNavigator: true,
  showSnackBars: true,
  builder: (context) {
    final l10n = L10n.of(context)!;
    final tt = context.tt;
    return TenturaSheetBody(
      header: TenturaSheetHeader(
        title: l10n.forwardHandOverTitle(links.length),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            l10n.forwardHandOverBody(links.length),
            style: TenturaText.bodySmall(tt.textMuted),
          ),
          SizedBox(height: tt.rowGap),
          for (final (:phantomId, :name, :link) in links)
            LayoutBuilder(
              key: forwardHandoverRowKey(phantomId),
              builder: (context, constraints) => TenturaListRow(
                inset: TenturaListRowInset.none,
                minHeight: tt.listRowHeight,
                verticalPadding: tt.tightGap,
                onTap: () => unawaited(
                  ShareCodeDialog.show(context, header: name, link: link),
                ),
                title: Text(name, style: TenturaText.titleSmall(tt.text)),
                trailing: buildInviteCopyLinkButton(
                  context,
                  name: name,
                  rowWidth: constraints.maxWidth,
                  onPressed: () => unawaited(
                    copyShareLink(context, link: link.toString()),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  },
);
