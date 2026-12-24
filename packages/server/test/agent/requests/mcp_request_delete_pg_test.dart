@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';

import '../mcp/mcp_transport_fixture.dart';
import 'mcp_request_lifecycle_fixture.dart';

Future<void> main() async {
  final skip = await knowledgeHasuraSkipReason();
  await lifecycleTests('delete', (fixture) {
    for (final status in [...openFamily.values, BeaconStatus.cancelled]) {
      test(
        'deleting ${status.name} hides text from the author and earlier readers',
        () async {
          final f = fixture();
          final id = await f.seed(
            status: status == BeaconStatus.cancelled
                ? BeaconStatus.open
                : status,
          );
          final reader = await f.reader(id);
          final viewers = [f.author, reader];
          final row = await f.app(id);
          for (final v in viewers) {
            expect(
              (await v.read('tentura_request_get', {
                'request_id': id,
              }))['title'],
              anyOf(row.title, containsPair('text', row.title)),
            );
            expect(
              await v.graph(
                'beaconChildPreview',
                'beaconChildPreview(beaconId:"$id"){title description}',
              ),
              containsPair('title', row.title),
            );
          }
          if (status == BeaconStatus.cancelled) await f.apply(cancelTool, id);
          await f.apply(deleteTool, id);
          expect(
            (await f.data.row(id))['status'],
            BeaconStatus.deleted.smallintValue,
          );
          for (final v in viewers) {
            expect(
              await v.graph(
                'beaconChildPreview',
                'beaconChildPreview(beaconId:"$id"){title description}',
              ),
              isNull,
            );
            for (final tool in [
              'tentura_request_get',
              'tentura_request_state',
            ]) {
              final response = await v.call(tool, {'request_id': id});
              expectMcpError(response, -32602);
              expect(response.body, isNot(contains(row.title)));
              expect(response.body, isNot(contains(row.description)));
            }
          }
          await f.denied(deleteTool, id);
        },
      );
    }
    test(
      'BeaconFetchById no longer returns deleted text for either principal',
      () async {
        final f = fixture();
        final graph = await startKnowledgeHasura(f.api);
        for (final cancelled in [false, true]) {
          final id = await f.seed();
          final viewers = [f.author, await f.reader(id)];
          final app = await f.app(id);
          Future<Object?> fetch(KnowledgeViewer v) async => (await graph(
            v,
            '{ beacon_by_pk(id:"$id") {title description} }',
          ))['beacon_by_pk'];
          for (final v in viewers) {
            expect(await fetch(v), {
              'title': app.title,
              'description': app.description,
            });
          }
          if (cancelled) await f.apply(cancelTool, id);
          await f.apply(deleteTool, id);
          for (final v in viewers) {
            final result = await fetch(v);
            expect('$result', isNot(contains(app.title)));
            expect('$result', isNot(contains(app.description)));
          }
        }
      },
      skip: skip,
    );
    test(
      'current or past commitments and foreign callers protect media and history; drafts require discard',
      () async {
        final f = fixture();
        await f.denied(deleteTool, await f.seed(status: BeaconStatus.draft));
        for (final reason in ['current', 'former', 'foreign']) {
          final id = await f.seed();
          final a = await f.stage(id);
          await f.apply(mediaTool, id, fields: media([a], a));
          if (reason == 'current') await f.data.admitCommitters(id, count: 1);
          if (reason == 'former') await f.removedCommitter(id);
          await f.denied(
            deleteTool,
            id,
            caller: reason == 'foreign' ? await f.reader(id) : null,
          );
        }
      },
    );
  });
}
