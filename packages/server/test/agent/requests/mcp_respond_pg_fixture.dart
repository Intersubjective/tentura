import 'package:test/test.dart';

import '../mcp/mcp_people_read_pg_fixture.dart';
import 'mcp_request_pg_fixture.dart';

const offerHelpTool = 'tentura_offer_help';
const withdrawOfferTool = 'tentura_offer_withdraw';
const cantHelpTool = 'tentura_cant_help';

const activeOffer = 0;
const withdrawnOffer = 1;
const unansweredInboxItem = 0;
const rejectedInboxItem = 2;

extension RespondPgFixture on RequestPgFixture {
  // Forwarding gives the caller read access and creates their inbox entry.
  Future<String> seedResponseRequest({bool forwarded = true}) async {
    final id = await seed(published: true, foreign: true);
    await mcp.oauth.query(
      'UPDATE public.beacon SET is_discoverable = false WHERE id = @id',
      {'id': id},
    );
    if (forwarded) {
      await mcp.oauth.query(
        '''
INSERT INTO public.beacon_forward_edge (beacon_id, sender_id, recipient_id)
SELECT id, user_id, @recipient FROM public.beacon WHERE id = @id
''',
        {'id': id, 'recipient': owner},
      );
    }
    return id;
  }

  Future<String> seedActiveOffer() async {
    final id = await seedResponseRequest();
    await mcp.oauth.query(
      '''
INSERT INTO public.beacon_help_offer (beacon_id, user_id, status, message)
VALUES (@id, @owner, @status, 'I can bring moving blankets.')
''',
      {'id': id, 'owner': owner, 'status': activeOffer},
    );
    return id;
  }

  Future<List<JsonObject>> offers(String id) async => [
    for (final row in await mcp.oauth.query(
      '''
SELECT * FROM public.beacon_help_offer WHERE beacon_id = @id
''',
      {'id': id},
    ))
      row.toColumnMap(),
  ];

  Future<JsonObject> inboxItem(String id) async {
    final rows = await mcp.oauth.query(
      '''
SELECT * FROM public.inbox_item WHERE beacon_id = @id AND user_id = @owner
''',
      {'id': id, 'owner': owner},
    );
    return rows.single.toColumnMap();
  }

  Future<void> expectWriteScopeRequired(
    String tool,
    JsonObject arguments,
  ) async {
    // Same user and same Request access, but a grant without requests.write.
    final token = await PeopleReadPgFixture(mcp).token(owner);
    final response = await mcp.probe.post(
      'tools/call',
      token: token,
      revision: '2025-11-25',
      params: {
        'name': tool,
        'arguments': {...arguments, 'operation_id': 'read-grant-response'},
      },
    );
    expect(response.statusCode, 403, reason: response.body);
    expect(
      response.headers['www-authenticate'],
      allOf(
        contains('error="insufficient_scope"'),
        contains('scope="requests.write"'),
      ),
    );
  }
}
