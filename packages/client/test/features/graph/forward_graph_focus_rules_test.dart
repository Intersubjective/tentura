import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/features/graph/domain/forward_graph_focus_rules.dart';

void main() {
  group('resolveHelpOffererViewerRole', () {
    test('author when viewer is beacon author', () {
      expect(
        resolveHelpOffererViewerRole(
          viewerId: 'A',
          authorId: 'A',
          helpOffererId: 'H',
        ),
        ForwardsGraphViewerRole.author,
      );
    });

    test('self when viewer is the help offerer', () {
      expect(
        resolveHelpOffererViewerRole(
          viewerId: 'H',
          authorId: 'A',
          helpOffererId: 'H',
        ),
        ForwardsGraphViewerRole.self,
      );
    });

    test('involvedOther for any other viewer on the chain', () {
      expect(
        resolveHelpOffererViewerRole(
          viewerId: 'V',
          authorId: 'A',
          helpOffererId: 'H',
        ),
        ForwardsGraphViewerRole.involvedOther,
      );
    });
  });

  group('deriveHelpOffererGraphFocus', () {
    test('focuses help offerer for author and involved viewers', () {
      expect(
        deriveHelpOffererGraphFocus(
          viewerIsHelpOfferer: false,
          authorId: 'A',
          helpOffererId: 'H',
        ),
        'H',
      );
    });

    test('focuses author when viewer is the help offerer', () {
      expect(
        deriveHelpOffererGraphFocus(
          viewerIsHelpOfferer: true,
          authorId: 'A',
          helpOffererId: 'H',
        ),
        'A',
      );
    });
  });
}
