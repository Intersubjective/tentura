import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/app/router/browse_deep_link.dart';
import 'package:tentura/app/router/root_router.gr.dart';
import 'package:tentura/consts.dart';

void main() {
  test('legacy trust graph URL rewrites to the Field tab', () {
    final uri = Uri.parse('$kPathGraph/U_person');
    final rewritten = transformLegacyTrustGraphDeepLink(uri);
    expect(rewritten.path, kPathConstellation);
    expect(
      buildBrowseDeepLinkStack(rewritten),
      isNull,
      reason: 'Field is a Home tab, not a root browse detail',
    );
  });

  test('forwards graph URL is not rewritten', () {
    final uri = Uri.parse('$kPathForwardsGraph/B1');
    expect(transformLegacyTrustGraphDeepLink(uri), uri);
    final stack = buildBrowseDeepLinkStack(uri);
    expect(stack, isNotNull);
    expect(stack!.detail.routeName, ForwardsGraphRoute.name);
  });
}
