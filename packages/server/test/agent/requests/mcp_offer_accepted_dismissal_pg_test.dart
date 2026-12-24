@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';

import '../attention/mcp_reconcile_fixture.dart';
import 'mcp_respond_pg_fixture.dart';

Future<void> main() => registerGrantTests('accepted_card', (fixture) {
  test(
    'only the helper can hide their accepted card; admission and the author view are unchanged',
    () async {
      final o = await AdmissionOffer.create(fixture(), admitted: true);
      final v = await actor(fixture(), o.helper);
      final author = await actor(fixture(), o.author);
      final before = await o.data.offers(o.id);
      final view = await author.read(stateTool, request(o.id));
      expect(await appDismissals(v), isEmpty);
      for (var n = 0; n < 2; n++) {
        await v.apply(dismissAccepted, request(o.id));
        final app = await appDismissals(v);
        expect(app, [o.id]);
        expect((await v.read(accepted))['requestIds'], app);
      }
      // The helper reads this Request too, but never offered to help on it.
      final other = await FactRoom.create(fixture());
      await other.invite(user: v.id);
      for (final (caller, room, kept) in [
        (v, other.id, [o.id]),
        (author, o.id, <String>[]),
      ]) {
        final list = await appDismissals(caller);
        expect(list, kept);
        await caller.refused(dismissAccepted, request(room));
        expect(await appDismissals(caller), list);
        expect((await caller.read(accepted))['requestIds'], list);
      }
      expect(await o.data.offers(o.id), before);
      expect(await o.isAdmitted(), isTrue);
      expect(await author.read(stateTool, request(o.id)), view);
    },
  );
});
