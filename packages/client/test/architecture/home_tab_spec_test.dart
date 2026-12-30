import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/app/router/home_tab_branches.dart';

void main() {
  for (final (name, specs) in [
    ('branches', HomeTabSpec.all),
    ('destinations', HomeTabSpec.destinations),
  ]) {
    test('Profile navigation: five $name with one index per destination', () {
      expect(
        [for (final spec in specs) (spec.tab, spec.index, spec.path)],
        const [
          (HomeTab.conversations, 0, '/home/conversations'),
          (HomeTab.work, 1, '/home/work'),
          (HomeTab.constellation, 2, '/home/constellation'),
          (HomeTab.inbox, 3, '/home/inbox'),
          (HomeTab.me, 4, '/home/profile'),
        ],
      );
      for (final (i, spec) in specs.indexed) {
        expect(HomeTabSpec.destinationIndexFor(i), i);
        expect(HomeTabSpec.fromIndex(i)?.tab, spec.tab);
      }
      expect(HomeTabSpec.fromIndex(5), isNull);
      expect(HomeTabSpec.forTab(HomeTab.network).index, 4);
      expect(HomeTabSpec.forTab(HomeTab.updates).tab, HomeTab.inbox);
    });
  }

  test('folded Updates tab alias resolves to Inbox branch index', () {
    expect(
      HomeTabSpec.forTab(HomeTab.updates).tab,
      HomeTab.inbox,
    );
    expect(
      HomeTabSpec.forTab(HomeTab.updates).index,
      HomeTabSpec.forTab(HomeTab.inbox).index,
    );
  });

  test('home tab consumers do not compare active indexes to literals', () {
    const files = [
      'lib/app/router/home_tab_branches.dart',
      'lib/features/home/ui/screen/home_screen.dart',
      'lib/features/home/ui/widget/home_bottom_nav_listener.dart',
      'lib/features/home/ui/bloc/home_attention_cubit.dart',
      'lib/features/inbox/ui/screen/inbox_screen.dart',
      'lib/features/home/ui/widget/home_post_join_listener.dart',
      'lib/features/home/ui/widget/home_rail_frame.dart',
      'lib/features/home/ui/widget/home_account_avatar_button.dart',
      'lib/features/my_work/ui/screen/my_work_screen.dart',
    ];
    final positionalComparison = RegExp(
      r'(active(Index|HomeTabIndex)|setActiveIndex)\s*[=!<>]=?\s*\d+',
    );

    for (final path in files) {
      expect(
        positionalComparison.hasMatch(File(path).readAsStringSync()),
        isFalse,
        reason: path,
      );
    }
  });
}
