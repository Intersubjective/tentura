import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/app/router/browse_deep_link.dart';
import 'package:tentura/app/router/root_router.dart';
import 'package:tentura/consts.dart';
import 'package:tentura/features/auth/ui/screen/auth_register_screen.dart';
import 'package:tentura/features/beacon_view/ui/screen/beacon_view_host_screen.dart';

void main() {
  test('post view deep link opens under Conversations home tab', () {
    final stack = buildBrowseDeepLinkStack(
      Uri.parse('$kPathPostView/post-42'),
    )!;
    expect(stack.detail.routeName, PostViewRoute.name);
    final spec = HomeTabSpec.forTab(HomeTab.conversations);
    expect(
      stack.home,
      HomeRoute(
        children: [
          spec.shell(children: [spec.rootRoute()]),
        ],
      ),
    );
  });

  test('markBrowseStackDetailColdStart sets is_deep_link on browse detail', () {
    final stack = buildBrowseDeepLinkStack(
      Uri.parse('$kPathPostView/post-42'),
    )!;
    final marked = markBrowseStackDetailColdStart(stack.detail);
    expect(marked, isA<PostViewRoute>());
    final args = (marked as PostViewRoute).args!;
    expect(args.deepLinkQuery, 'true');
  });

  test('beacon view deep link stays under Requests home tab', () {
    final stack = buildBrowseDeepLinkStack(
      Uri.parse('$kPathBeaconView/beacon-9'),
    )!;
    expect(stack.detail.routeName, BeaconViewRoute.name);
    final spec = HomeTabSpec.forTab(HomeTab.work);
    expect(
      stack.home,
      HomeRoute(
        children: [
          spec.shell(children: [spec.rootRoute()]),
        ],
      ),
    );
  });

  test('screen boundary decodes deepLinkQuery into bool isDeepLink', () {
    expect(const BeaconViewHostScreen(id: 'b1').isDeepLink, isFalse);
    expect(
      const BeaconViewHostScreen(id: 'b1', deepLinkQuery: 'false').isDeepLink,
      isFalse,
    );
    expect(
      const BeaconViewHostScreen(id: 'b1', deepLinkQuery: 'true').isDeepLink,
      isTrue,
    );
    expect(
      const BeaconViewHostScreen(id: 'b1', deepLinkQuery: '1').isDeepLink,
      isTrue,
    );
    expect(
      const PostViewHostScreen(id: 'p1', deepLinkQuery: 'TRUE').isDeepLink,
      isTrue,
    );
    expect(
      const BeaconViewOperationalScreen(deepLinkQuery: 'true').isDeepLink,
      isTrue,
    );
    expect(
      const BeaconViewOperationalScreen(deepLinkQuery: '0').isDeepLink,
      isFalse,
    );
    expect(
      const AuthRegisterScreen(deepLinkQuery: 'true').isDeepLink,
      isTrue,
    );
    expect(const AuthRegisterScreen().isDeepLink, isFalse);
  });
}
