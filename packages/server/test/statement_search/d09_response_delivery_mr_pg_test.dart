@Tags(['pg', 'mr'])
@Timeout(Duration(minutes: 2))
library;

import 'package:test/test.dart';

import '../support/statement_visibility_fixture.dart';
import 'response_delivery_fixture.dart';
import 'review_delivery_fixture.dart';

void main() {
  late ReviewDeliveryFixture f;
  late ResponseDelivery notes;
  setUpAll(() async {
    f = await ReviewDeliveryFixture.provision(scores: true);
    notes = ResponseDelivery(f);
  });

  test(
    'a due graph sweep hides and restores one return note without reads, a second push or repeated hints',
    () async {
      await notes.reset();
      addTearDown(() => f.publishScores(visible: false));
      await f.publishScores(visible: true);
      final r = await f.send();
      await notes.decide(r);
      final stored = await notes.stored();
      expect(stored, hasLength(1), reason: 'The note reaches its author');
      await f.drain();

      var now = DateTime.timestamp();
      Future<void> sweep() {
        now = now.add(const Duration(hours: 6));
        return f.sweepAt(now);
      }

      Future<void> unchanged({required bool visible}) async {
        await sweep();
        expect(await notes.stored(), visible ? stored : isEmpty);
        expect(await notes.alerts(), hasLength(1));
        await notes.expectInvalidation(r, {});
        expect(f.devices.sentTo(a), hasLength(1));
        expect(f.devices.emails, 0);
      }

      // The push queue is one of the worker's jobs. Whichever of them comes
      // first, the alert is out by the second pass.
      await sweep();
      await unchanged(visible: true);
      await f.publishScores(visible: false);
      await sweep();
      expect(await notes.stored(), isEmpty);
      await notes.expectInvalidation(r, {a});
      await unchanged(visible: false);
      await f.publishScores(visible: true);
      await sweep();
      expect(await notes.stored(), stored);
      await notes.expectInvalidation(r, {a});
      await unchanged(visible: true);
      // Only now consult the user-facing readers, which can reconcile on read.
      expect(await notes.item(r), stored.single);
    },
  );
}
