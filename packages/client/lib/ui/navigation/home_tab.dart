import 'package:tentura/consts.dart';

/// Stable identity for a Home branch. Display order is owned by [HomeTabSpec],
/// not by enum ordinal or ad-hoc router integers.
enum HomeTab { work, conversations, inbox, constellation, updates, network, me }

/// The single mapping between a semantic Home tab, its tab index and its
/// branch path.
///
/// Route-free on purpose (feature UI imports it); the branch shell and root
/// route of each tab live beside the router in `home_tab_branches.dart`.
/// Keep tab index and branch path together so adding a branch cannot
/// silently shift sibling tab behavior.
final class HomeTabSpec {
  const HomeTabSpec._({
    required this.tab,
    required this.index,
    required this.path,
  });

  final HomeTab tab;
  final int index;
  final String path;

  static const all = <HomeTabSpec>[
    HomeTabSpec._(
      tab: HomeTab.conversations,
      index: 0,
      path: kPathConversations,
    ),
    HomeTabSpec._(tab: HomeTab.work, index: 1, path: kPathMyWork),
    HomeTabSpec._(
      tab: HomeTab.constellation,
      index: 2,
      path: kPathConstellation,
    ),
    HomeTabSpec._(tab: HomeTab.inbox, index: 3, path: kPathInbox),
    HomeTabSpec._(tab: HomeTab.me, index: 4, path: kPathProfile),
  ];

  static const destinations = all;

  static const defaultTab = HomeTab.constellation;

  static HomeTabSpec get defaultSpec => forTab(defaultTab);

  static int? destinationIndexFor(int index) => fromIndex(index)?.index;

  static HomeTabSpec forTab(HomeTab tab) {
    final owner = switch (tab) {
      HomeTab.updates => HomeTab.inbox,
      HomeTab.network => HomeTab.me,
      _ => tab,
    };
    return all.singleWhere((spec) => spec.tab == owner);
  }

  static HomeTabSpec? fromIndex(int index) {
    for (final spec in all) {
      if (spec.index == index) return spec;
    }
    return null;
  }
}
