@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';

import '../mcp/mcp_phantom_lifecycle_fixture.dart';
import 'mcp_request_review_fixture.dart' hide Lifecycle;

Future<void> main() => lifecycleTests('review_joiner', (fixture) {
  test(
    'dismissing one joiner proposal leaves the other joiner and their Request reviews untouched',
    () async {
      final r = await Review.open(fixture(), joiners: true);
      final actors = LifecycleActors();
      Future<String> propose(KnowledgeViewer to) async {
        final owner = await actors(r.f.api, 'Map owner');

        final person = await owner.people.createPhantom(owner.id, 'Desk mover');
        await owner.people.voteFor(owner.id, to.id);
        await owner.sees(to.id);
        return owner.proposeThroughApp(person, to);
      }

      final mine = await propose(r.a);
      final theirs = await propose(r.b);
      for (final (viewer, id) in [(r.a, mine), (r.b, theirs)]) {
        final inbox = await viewer.read(review);
        expect(inbox['acknowledged'], isFalse);
        expect(jsonRows(inbox['pendingProposals']).single['id'], id);
      }
      final before = await r.snapshot(r.a);
      await r.a.apply(acknowledge, 'seen', {
        'proposal_ids': [mine],
        'owner_ids': [],
      });
      final app = await r.a.appReview();
      expect(app['acknowledged'], isTrue);
      expect(app['pendingProposals'], isEmpty);
      final other = await r.b.appReview();
      expect(other['acknowledged'], isFalse);
      expect(jsonRows(other['pendingProposals']).single['id'], theirs);
      final after = await r.snapshot(r.a);
      expect(after['rows'], before['rows']);
      // Dismissing a joiner proposal is a private edit, not a Request write.
      expect(after['units'], before['units'], reason: 'private dismissal');
      for (final member in [r.a, r.b]) {
        final check = await r.read(member);
        expect(check['role'], 'voter');
        expect(check['inCalcText'], 'notCounted');
        expect(check['myMarks'], isEmpty);
      }
    },
  );
}, lastInclusiveVersion: '0436');
