@Tags(['pg'])
library;

import 'package:http/http.dart' as http;
import 'package:test/test.dart';

import 'package:tentura_root/domain/entity/beacon_status.dart';

import '../../../tool/mcp_conformance/probe.dart';
import '../mcp/mcp_confirmation_pg_fixture.dart';
import 'mcp_request_closure_pg_fixture.dart';
import 'mcp_request_pg_fixture.dart';

// The revision whose clients cannot answer a confirmation form.
const _revision = '2025-11-25';

Future<void> main() => RequestPgFixture.register('request_close_id', (fixture) {
  test(
    'a $_revision client without forms closes a Request once with the '
    'returned confirmation ID',
    () async {
      final data = fixture();
      final id = await data.seed(published: true);
      final arguments = {'request_id': id};
      Future<({BeaconStatus status, Object? messages})> trace() async {
        final rows = await data.mcp.oauth.query(
          '''
SELECT status,
       (SELECT count(*) FROM public.beacon_room_message WHERE beacon_id = b.id)
FROM public.beacon b WHERE id = @id
''',
          {'id': id},
        );
        return (
          status: BeaconStatus.fromSmallint(rows.single[0]! as int),
          messages: rows.single[1],
        );
      }

      Future<http.Response> confirm(String confirmation) => data.privacy.call(
        data.grant,
        via: data.mcp.probe,
        // Pinned: the fixture default may move.
        // ignore: avoid_redundant_argument_values
        revision: _revision,
        tool: closeTool,
        id: confirmation,
        arguments: arguments,
        confirm: true,
      );

      final open = await trace();
      expect(open.status, BeaconStatus.open);

      // No operation ID: the server issues the confirmation ID itself.
      final asked = await data.privacy.call(
        data.grant,
        via: data.mcp.probe,
        // Pinned: the fixture default may move.
        // ignore: avoid_redundant_argument_values
        revision: _revision,
        tool: closeTool,
        id: null,
        arguments: arguments,
      );
      final confirmation = expectConfirmationRequired(asked);
      expect(await trace(), open, reason: 'Nothing changes before approval');

      final closed = await confirm(confirmation);
      final after = await trace();
      expect(after.status.isOpenFamily, isFalse, reason: 'No longer open');
      expectReportedStatus(closed, after.status);

      final replayed = await confirm(confirmation);
      expect(
        requireResult(replayed),
        requireResult(closed),
        reason: 'The same call answers with the first result',
      );
      expect(await trace(), after, reason: 'No second change');
    },
  );

  test('confirming a close nobody asked for leaves the Request open', () async {
    final data = fixture();
    final id = await data.seed(published: true);

    final refusal = expectConfirmationRefused(
      await data.privacy.call(
        data.grant,
        via: data.mcp.probe,
        tool: closeTool,
        id: 'close-unasked',
        arguments: {'request_id': id},
        confirm: true,
      ),
    );
    expect(refusal['code'], 'confirmation_refused');

    final rows = await data.mcp.oauth.query(
      'SELECT status FROM public.beacon WHERE id = @id',
      {'id': id},
    );
    expect(
      BeaconStatus.fromSmallint(rows.single[0]! as int),
      BeaconStatus.open,
    );
  });
}, grouped: true);
