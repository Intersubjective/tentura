import 'package:flutter/material.dart';

import 'package:tentura/ui/navigation/home_tab.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import 'constellation_navbar_item.dart';
import 'conversations_navbar_item.dart';
import 'friends_navbar_item.dart';
import 'inbox_navbar_item.dart';
import 'my_work_navbar_item.dart';

/// One Home navigation destination, shared by the rail, the bottom bar and
/// `HomeRailFrame` so their lists cannot drift apart.
typedef HomeNavDestinationData = ({
  Widget icon,
  Widget selectedIcon,
  String label,
  bool commandChrome,
});

/// Home's destinations in [HomeTabSpec.destinations] order; position equals
/// the tab index. Me is not among them: the account avatar opens it.
///
/// [badged] items read Home's attention state; without it (a route rendered
/// outside Home's providers, isolated tests) they fall back to plain glyphs.
List<HomeNavDestinationData> homeNavDestinations(
  L10n l10n, {
  bool badged = true,
}) => [
  for (final spec in HomeTabSpec.destinations)
    switch (spec.tab) {
      HomeTab.work => (
        icon: badged
            ? const MyWorkNavbarItem()
            : const Icon(Icons.work_outline),
        selectedIcon: badged
            ? const MyWorkNavbarItem(selected: true)
            : const Icon(Icons.work),
        label: l10n.myWork,
        commandChrome: false,
      ),
      HomeTab.conversations => (
        icon: const ConversationsNavbarItem(),
        selectedIcon: const ConversationsNavbarItem(selected: true),
        label: l10n.activityTabConversations,
        commandChrome: false,
      ),
      HomeTab.inbox => (
        icon: badged
            ? const InboxNavbarItem()
            : const Icon(Icons.notifications_outlined),
        selectedIcon: badged
            ? const InboxNavbarItem(selected: true)
            : const Icon(Icons.notifications),
        label: l10n.inbox,
        commandChrome: false,
      ),
      HomeTab.constellation => (
        icon: badged
            ? const ConstellationNavbarItem()
            : const Icon(TenturaIcons.graph),
        selectedIcon: badged
            ? const ConstellationNavbarItem()
            : const Icon(TenturaIcons.graph),
        label: l10n.constellationNavLabel,
        commandChrome: true,
      ),
      HomeTab.network => (
        icon: badged
            ? const FriendsNavbarItem()
            : const Icon(Icons.people_outline),
        selectedIcon: badged
            ? const FriendsNavbarItem(selected: true)
            : const Icon(Icons.people),
        label: l10n.network,
        commandChrome: false,
      ),
      // Not destinations: Updates is an Inbox alias, Me sits on the avatar.
      HomeTab.updates || HomeTab.me => throw StateError('${spec.tab}'),
    },
];

/// [homeNavDestinations] as [NavigationRailDestination]s, for Home's rail and
/// the rail frame of routes pushed above Home alike.
///
/// Every destination is announced as a button (#338). The rail's own
/// destination node carries no role: a browser reads it as a button only
/// while it has no child nodes, and an icon with a semantics identifier (the
/// Field glyph, the unread dots) is always a child node of its own, which
/// turned Activity and Field into unnamed groups. The bottom bar already
/// marks its destinations as buttons.
List<NavigationRailDestination> homeRailDestinations(
  L10n l10n, {
  EdgeInsetsGeometry? padding,
  bool badged = true,
}) => [
  for (final d in homeNavDestinations(l10n, badged: badged))
    NavigationRailDestination(
      padding: padding,
      icon: _railIcon(d, selected: false),
      selectedIcon: _railIcon(d, selected: true),
      label: Text(d.label),
    ),
];

Widget _railIcon(HomeNavDestinationData destination, {required bool selected}) {
  final icon = selected ? destination.selectedIcon : destination.icon;
  return Semantics(
    button: true,
    child: destination.commandChrome
        ? CommandNavDisk(selected: selected, child: icon)
        : icon,
  );
}
