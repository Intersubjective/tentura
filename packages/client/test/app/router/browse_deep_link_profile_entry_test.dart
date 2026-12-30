import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/app/router/browse_deep_link.dart';
import 'package:tentura/app/router/root_router.dart';
import 'package:tentura/consts.dart';

void _expectPeople(HomeRoute home) {
  final owner = home.initialChildren!.single;
  expect(owner.routeName, meTabShell.name);
  expect(owner.initialChildren?.map((r) => r.routeName), [
    ProfileRoute.name,
    FriendsRoute.name,
  ]);
}

void main() {
  test('Profile navigation: profile link keeps its list-detail entry', () {
    final stack = buildBrowseDeepLinkStack(
      Uri.parse(
        '$kPathProfileView/U1?$kQueryProfileEntry=$kProfileEntryPeople',
      ),
    )!;
    _expectPeople(stack.home);
    final route = stack.detail as ProfileViewRoute;
    expect(route.args?.id, 'U1');
    expect(route.args?.entry, kProfileEntryPeople);
  });

  test('Profile navigation: profile link without entry has none', () {
    final stack = buildBrowseDeepLinkStack(
      Uri.parse('$kPathProfileView/U1'),
    )!;
    _expectPeople(stack.home);
    expect((stack.detail as ProfileViewRoute).args?.entry, isNull);
  });
}
