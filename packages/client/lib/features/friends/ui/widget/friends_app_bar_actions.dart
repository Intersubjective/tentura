import 'dart:async';

import 'package:flutter/material.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';
import 'package:tentura/ui/widget/show_anchored_popup_menu.dart';
import 'package:tentura/ui/widget/trust_info_sheet.dart';

/// People top-bar actions: Search, Add person, and More.
class FriendsAppBarActions extends StatelessWidget {
  const FriendsAppBarActions({
    required this.onCreateInvitation,
    required this.onScanInvitationQr,
    required this.onBlockedPeople,
    this.onSearch,
    this.searchOpen = false,
    super.key,
  });

  final bool searchOpen;

  /// Omitted when search already has a permanent place in the list.
  final VoidCallback? onSearch;
  final VoidCallback onCreateInvitation;
  final VoidCallback onScanInvitationQr;
  final VoidCallback onBlockedPeople;

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final tt = context.tt;
    final touchTarget = BoxConstraints(
      minWidth: tt.buttonHeight,
      minHeight: tt.buttonHeight,
    );

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (onSearch != null)
          IconButton(
            key: TestIds.key(TestIds.friendsPeopleSearch),
            tooltip: l10n.friendsPeopleSearch,
            isSelected: searchOpen,
            onPressed: onSearch,
            icon: const Icon(Icons.search),
            padding: EdgeInsets.zero,
            constraints: touchTarget,
          ),
        IconButton(
          key: TestIds.key(TestIds.friendsAddPerson),
          tooltip: l10n.personCreateEntry,
          onPressed: onCreateInvitation,
          icon: const Icon(Icons.person_add_alt_1),
          padding: EdgeInsets.zero,
          constraints: touchTarget,
        ),
        Builder(
          builder: (anchor) => IconButton(
            key: TestIds.key(TestIds.friendsMore),
            icon: const Icon(Icons.more_vert),
            tooltip: l10n.friendsPeopleMore,
            padding: EdgeInsets.zero,
            constraints: touchTarget,
            onPressed: () async {
              final selected = await showAnchoredPopupMenu<String>(
                anchorContext: anchor,
                sheetTitle: l10n.friendsPeopleMore,
                items: [
                  for (final (value, label, icon, key) in [
                    (
                      'scan',
                      l10n.friendsScanInviteCode,
                      Icons.qr_code_scanner,
                      const Key('friends.app_bar.scan_invite'),
                    ),
                    (
                      'trust',
                      l10n.friendsHowTrustWorks,
                      Icons.info_outline,
                      TestIds.key(TestIds.friendsTrustInfo),
                    ),
                    (
                      'blocked',
                      l10n.friendsBlockedPeople,
                      Icons.block_outlined,
                      null,
                    ),
                  ])
                    PopupMenuItem<String>(
                      key: key,
                      value: value,
                      child: Row(
                        children: [
                          Icon(
                            icon,
                            size: tt.iconSize,
                            color: Theme.of(context).colorScheme.onSurface,
                          ),
                          SizedBox(width: tt.rowGap),
                          Flexible(child: Text(label)),
                        ],
                      ),
                    ),
                ],
              );
              if (selected == null) return;
              if (!context.mounted) return;
              switch (selected) {
                case 'scan':
                  onScanInvitationQr();
                case 'blocked':
                  onBlockedPeople();
                case 'trust':
                  unawaited(showTrustInfoSheet(context));
              }
            },
          ),
        ),
      ],
    );
  }
}
